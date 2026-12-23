//! Le moteur : wasmtime sur l'interpréteur Pulley, une horloge des époques, et les composants déjà compilés.
//!
//! Charger un module, c'est : lire au plus 16 Mo, vérifier que les octets ont l'EMPREINTE approuvée (SHA-256 recalculée
//! ici, jamais crue), vérifier que le composant ne demande RIEN d'autre que le contrat, puis le préparer
//! (`PluginPre`) une fois pour tous ses rendus. La clé du cache est l'empreinte : deux exemplaires du même plugin
//! partagent la même compilation, un module modifié sur disque n'est jamais confondu avec l'ancien.

use std::collections::{HashMap, VecDeque};
use std::fs::File;
use std::io::Read;
use std::path::Path;
use std::sync::{Arc, Mutex, PoisonError};
use std::thread;

use sha2::{Digest, Sha256};
use wasmtime::component::{Component, HasSelf, Linker};
use wasmtime::{Config, Engine};

use crate::bornes;
use crate::liaisons::{Plugin, PluginPre};
use crate::rendu::{Echec, Etat};

/// Les interfaces que la boîte donne, à la version exacte du contrat. Rien d'autre ne s'importe.
pub const IMPORTS_DONNES: [&str; 2] = ["dashboard:plugin/hote", "dashboard:plugin/types"];
/// La version du contrat que cet hôte parle.
pub const VERSION_CONTRAT: &str = "2.0.0";
/// Le paquet du contrat.
pub const PAQUET: &str = "dashboard:plugin@2.0.0";

/// Un composant prêt à rendre, et l'empreinte de ses octets.
pub struct ModuleCharge {
    empreinte: String,
    pre: PluginPre<Etat>,
}

impl ModuleCharge {
    /// L'empreinte SHA-256 des octets compilés, en hexadécimal minuscule.
    #[must_use]
    pub fn empreinte(&self) -> &str {
        &self.empreinte
    }

    pub(crate) const fn pre(&self) -> &PluginPre<Etat> {
        &self.pre
    }
}

/// Les composants gardés, du plus ancien au plus récent servi.
#[derive(Default)]
struct Cache {
    composants: HashMap<String, Arc<ModuleCharge>>,
    ordre: VecDeque<String>,
}

impl Cache {
    fn servir(&mut self, empreinte: &str) -> Option<Arc<ModuleCharge>> {
        let module = self.composants.get(empreinte).cloned()?;
        self.ordre.retain(|e| e != empreinte);
        self.ordre.push_back(empreinte.to_owned());
        Some(module)
    }

    fn garder(&mut self, module: Arc<ModuleCharge>) {
        let empreinte = module.empreinte.clone();
        if self.composants.insert(empreinte.clone(), module).is_none() {
            self.ordre.push_back(empreinte);
        }
        while self.ordre.len() > bornes::COMPOSANTS_GARDES {
            if let Some(vieux) = self.ordre.pop_front() {
                self.composants.remove(&vieux);
            }
        }
    }
}

/// Le moteur d'un hôte. Partagé entre les rendus (`Send + Sync`).
pub struct Moteur {
    engine: Engine,
    linker: Linker<Etat>,
    cache: Mutex<Cache>,
}

/// L'empreinte SHA-256 d'octets, en hexadécimal minuscule (la forme du manifeste et de l'instantané).
#[must_use]
pub fn empreinte(octets: &[u8]) -> String {
    use std::fmt::Write as _;
    let condensat = Sha256::digest(octets);
    let mut hex = String::with_capacity(64);
    for octet in condensat {
        // Écrire dans une String n'échoue jamais.
        let _ = write!(hex, "{octet:02x}");
    }
    hex
}

/// Ce qu'un nom d'import veut dire pour la boîte.
#[derive(Debug, PartialEq, Eq)]
pub(crate) enum Import {
    /// Une interface du contrat, à sa version.
    Donne,
    /// Une interface du contrat, à une autre version (un plugin écrit pour un hôte plus récent).
    AutreVersion,
    /// Tout le reste (WASI, une interface inventée…).
    Refuse,
}

pub(crate) fn juger_import(nom: &str) -> Import {
    let (interface, version) = nom.split_once('@').unwrap_or((nom, ""));
    if !IMPORTS_DONNES.contains(&interface) {
        return Import::Refuse;
    }
    if version == VERSION_CONTRAT { Import::Donne } else { Import::AutreVersion }
}

impl Moteur {
    /// Le moteur : Pulley, horloge des époques, pile bornée, toutes les propositions qui ouvrent des portes fermées
    /// (fils, GC, exceptions, pile commutable, composants asynchrones, mémoire 64 bits).
    ///
    /// Fils, exceptions et composants asynchrones sont fermés par CONSTRUCTION : les fonctions `threads`, `gc` et
    /// `component-model-async` de wasmtime ne sont pas compilées (Cargo.toml), et wasmtime retire alors ces
    /// propositions de son jeu (`Config::features`) ; leurs réglages n'existent même pas. Les autres se ferment ici.
    /// `les_propositions_qui_ouvrent_des_portes_sont_refusees` le prouve sur des modules réels (fils, exceptions, GC,
    /// mémoire 64 bits) : ajouter `threads` ou `gc` au Cargo.toml le fait rougir. Les composants asynchrones n'ont pas
    /// de témoin binaire ici : leur fermeture tient à la seule absence de `component-model-async`.
    ///
    /// # Errors
    /// Le moteur ne se construit pas (cible Pulley absente de ce binaire : il a été compilé sans la fonction `pulley`).
    pub fn nouveau() -> wasmtime::Result<Self> {
        let mut config = Config::new();
        config.target("pulley64")?;
        config
            .epoch_interruption(true)
            .max_wasm_stack(bornes::PILE)
            .wasm_component_model(true)
            .wasm_gc(false)
            .wasm_stack_switching(false)
            .wasm_memory64(false);
        let engine = Engine::new(&config)?;

        // L'horloge : un fil qui avance l'époque toutes les 10 ms, et s'arrête avec le moteur (référence faible).
        let faible = engine.weak();
        thread::Builder::new().name("horloge-epoques".to_owned()).spawn(move || {
            loop {
                thread::sleep(bornes::TIC);
                match faible.upgrade() {
                    Some(engine) => engine.increment_epoch(),
                    None => return,
                }
            }
        })?;

        let mut linker: Linker<Etat> = Linker::new(&engine);
        Plugin::add_to_linker::<_, HasSelf<_>>(&mut linker, |etat: &mut Etat| etat)?;
        Ok(Self { engine, linker, cache: Mutex::new(Cache::default()) })
    }

    pub(crate) const fn engine(&self) -> &Engine {
        &self.engine
    }

    /// Charge le module de `chemin`, qui doit avoir l'empreinte `attendue` (hexadécimal, casse indifférente).
    ///
    /// Un module déjà compilé avec cette empreinte est resservi SANS relire le fichier : ses octets ont déjà été vérifiés,
    /// et l'empreinte en est la clé.
    ///
    /// # Errors
    /// `ModuleIllisible`, `Empreinte`, `ModuleInvalide`, `AccesRefuse`, `VersionPlusRecente`.
    pub fn charger(&self, chemin: &Path, attendue: &str) -> Result<Arc<ModuleCharge>, Echec> {
        let attendue = attendue.to_ascii_lowercase();
        if attendue.len() != 64 || !attendue.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err(Echec::Empreinte);
        }
        if let Some(module) = self.cache.lock().unwrap_or_else(PoisonError::into_inner).servir(&attendue) {
            return Ok(module);
        }
        let octets = lire_borne(chemin)?;
        if empreinte(&octets) != attendue {
            return Err(Echec::Empreinte);
        }
        let module = Arc::new(self.preparer(&octets, attendue)?);
        self.cache.lock().unwrap_or_else(PoisonError::into_inner).garder(Arc::clone(&module));
        Ok(module)
    }

    /// Compile et prépare des octets DÉJÀ vérifiés. La compilation se fait hors du verrou : deux modules différents se
    /// compilent en même temps.
    fn preparer(&self, octets: &[u8], empreinte: String) -> Result<ModuleCharge, Echec> {
        let composant =
            Component::from_binary(&self.engine, octets).map_err(|e| Echec::ModuleInvalide(premiere_ligne(&e)))?;
        juger_imports(&self.engine, &composant)?;
        let instance_pre =
            self.linker.instantiate_pre(&composant).map_err(|e| Echec::ModuleInvalide(premiere_ligne(&e)))?;
        let pre = PluginPre::new(instance_pre).map_err(|e| Echec::ModuleInvalide(premiere_ligne(&e)))?;
        Ok(ModuleCharge { empreinte, pre })
    }
}

/// Le premier motif d'une erreur, sur une ligne bornée.
fn premiere_ligne(e: &wasmtime::Error) -> String {
    crate::rendu::borner(e.to_string().lines().next().unwrap_or("erreur inconnue"), bornes::LIGNE_JOURNAL)
}

/// Tous les imports du composant, jugés AVANT toute instanciation : la boîte nomme ce qu'il demande et qu'elle ne
/// donne pas (« wasi:filesystem/types@0.2.6 »), plutôt que l'erreur de liaison de wasmtime.
fn juger_imports(engine: &Engine, composant: &Component) -> Result<(), Echec> {
    let genre = composant.component_type();
    let mut refuses = Vec::new();
    let mut plus_recent = None;
    for (nom, _) in genre.imports(engine) {
        match juger_import(nom) {
            Import::Donne => {}
            Import::AutreVersion => plus_recent = plus_recent.or_else(|| Some(nom.to_owned())),
            Import::Refuse => refuses.push(crate::rendu::borner(nom, 120)),
        }
    }
    if !refuses.is_empty() {
        refuses.sort();
        refuses.dedup();
        refuses.truncate(8);
        return Err(Echec::AccesRefuse(refuses));
    }
    if let Some(nom) = plus_recent {
        return Err(Echec::VersionPlusRecente(nom));
    }
    Ok(())
}

/// Lit au plus `bornes::MODULE` octets ; au-delà, refuse sans tout lire.
fn lire_borne(chemin: &Path) -> Result<Vec<u8>, Echec> {
    let fichier = File::open(chemin).map_err(|e| Echec::ModuleIllisible(e.kind().to_string()))?;
    let mut octets = Vec::new();
    fichier
        .take(bornes::MODULE + 1)
        .read_to_end(&mut octets)
        .map_err(|e| Echec::ModuleIllisible(e.kind().to_string()))?;
    if u64::try_from(octets.len()).unwrap_or(u64::MAX) > bornes::MODULE {
        return Err(Echec::ModuleIllisible("le module dépasse 16 Mo".to_owned()));
    }
    Ok(octets)
}

#[cfg(test)]
#[allow(clippy::expect_used, reason = "un test qui échoue doit dire pourquoi, en paniquant")]
mod tests {
    use super::*;

    #[test]
    fn un_import_du_contrat_a_sa_version_est_donne() {
        assert_eq!(juger_import("dashboard:plugin/hote@2.0.0"), Import::Donne);
        assert_eq!(juger_import("dashboard:plugin/types@2.0.0"), Import::Donne);
    }

    #[test]
    fn une_autre_version_du_contrat_est_dite() {
        assert_eq!(juger_import("dashboard:plugin/hote@2.1.0"), Import::AutreVersion);
        assert_eq!(juger_import("dashboard:plugin/hote"), Import::AutreVersion);
    }

    #[test]
    fn tout_le_reste_est_refuse() {
        for nom in
            ["wasi:filesystem/types@0.2.6", "wasi:cli/environment@0.2.6", "dashboard:plugin/fichiers@2.0.0", "hote"]
        {
            assert_eq!(juger_import(nom), Import::Refuse, "{nom}");
        }
    }

    /// Un module minimal : en-tête, puis les sections données (identifiant, contenu), tailles en un octet.
    fn module(sections: &[(u8, &[u8])]) -> Vec<u8> {
        let mut octets = b"\0asm\x01\0\0\0".to_vec();
        for (id, contenu) in sections {
            octets.push(*id);
            octets.push(
                u8::try_from(contenu.len()).expect("une section d'essai tient sous 256 octets (taille en un octet)"),
            );
            octets.extend_from_slice(contenu);
        }
        octets
    }

    #[test]
    fn les_propositions_qui_ouvrent_des_portes_sont_refusees() {
        let moteur = Moteur::nouveau().expect("le moteur Pulley se construit");
        // Contrôle positif : une mémoire ordinaire (1 page) passe. Sans lui, un validateur qui refuse tout passerait.
        assert!(wasmtime::Module::validate(&moteur.engine, &module(&[(5, &[1, 0, 1])])).is_ok());
        for (nom, octets) in [
            // Section mémoire (5), drapeau 0x03 : maximum + PARTAGÉE (fils).
            ("mémoire partagée", module(&[(5, &[1, 3, 1, 1])])),
            // Section mémoire, drapeau 0x04 : mémoire 64 bits.
            ("mémoire 64 bits", module(&[(5, &[1, 4, 1])])),
            // Section des types (1) : un type de fonction vide, puis section des étiquettes (13) : exceptions.
            ("exceptions", module(&[(1, &[1, 0x60, 0, 0]), (13, &[1, 0, 0])])),
            // Section des types : un type structure (0x5f), le GC.
            ("GC", module(&[(1, &[1, 0x5f, 0])])),
        ] {
            assert!(wasmtime::Module::validate(&moteur.engine, &octets).is_err(), "{nom} doit être refusé");
        }
    }

    #[test]
    fn l_empreinte_est_le_sha256_en_hexadecimal_minuscule() {
        // SHA-256 de la chaîne vide (FIPS 180-2).
        assert_eq!(empreinte(b""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    }
}
