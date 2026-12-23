//! Le catalogue public des plugins (PLAN §5, V5) : la lecture STRICTE de `index.json`, la section du manifeste qu'un
//! module publié porte en lui, et la liste des CAPACITÉS d'un manifeste (ce que la personne relit d'une version à
//! l'autre). Mêmes règles que l'hôte Swift (`IndexCatalogue`, `SectionManifesteWasm`, `CapacitesPlugin`), prouvées par
//! les mêmes vecteurs (`vecteurs/catalogue.json`, `vecteurs/capacites.json`).
//!
//! Ce module ne fait ni réseau ni signature : la CLI (`dashboard-plugin catalogue …`) télécharge et signe, l'app vérifie.
//!
//! ```json
//! { "schema": 1, "genere": 1764670000,
//!   "plugins": [ { "id", "version", "auteur", "source", "commit", "wasm", "sha256", "manifeste": { … } } ] }
//! ```

use std::collections::BTreeSet;
use std::fmt;

use serde_json::{Map, Value};

use crate::accesseurs::{chaine, entier, objet, tableau};
use crate::json;
use crate::manifeste::{ActionAutorisee, Manifeste, Transport, id_valide};
use crate::reglage::TypeReglage;
use crate::secret::HotesSecret;
use crate::semver::VersionSemVer;
use crate::texte::{assainir_ligne, extrait};

/// Le format d'index que ce SDK comprend.
pub const SCHEMA_INDEX: i64 = 1;
/// 8 Mio.
pub const TAILLE_MAX_INDEX: usize = 8 * 1024 * 1024;
/// Fiches au plus.
pub const FICHES_MAX: usize = 1000;
/// Le nom de la section personnalisée qui porte le `plugin.json` dans le module.
pub const NOM_SECTION: &str = "dashboard-plugin/manifeste";
const AUTEUR_MAX: usize = 80;
const ADRESSE_MAX: usize = 500;

/// Les refus du catalogue, codes stables partagés avec l'hôte.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[allow(missing_docs)]
pub enum CodeCatalogue {
    JsonIllisible,
    TailleExcessive,
    ChampInconnu,
    SchemaInvalide,
    SchemaTropRecent,
    GenereInvalide,
    PluginsInvalides,
    FicheInvalide,
    IdInvalide,
    IdEnDouble,
    VersionInvalide,
    AuteurInvalide,
    SourceInvalide,
    CommitInvalide,
    WasmInvalide,
    Sha256Invalide,
    ManifesteInvalide,
    ManifesteDifferent,
    TransportNonWasm,
    Archive,
    PasUnModule,
    EmpreinteDifferente,
    SectionManifesteAbsente,
    SectionManifesteEnDouble,
}

impl CodeCatalogue {
    /// L'écriture stable du code (celle des vecteurs et de l'hôte).
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::JsonIllisible => "json_illisible",
            Self::TailleExcessive => "taille_excessive",
            Self::ChampInconnu => "champ_inconnu",
            Self::SchemaInvalide => "schema_invalide",
            Self::SchemaTropRecent => "schema_trop_recent",
            Self::GenereInvalide => "genere_invalide",
            Self::PluginsInvalides => "plugins_invalides",
            Self::FicheInvalide => "fiche_invalide",
            Self::IdInvalide => "id_invalide",
            Self::IdEnDouble => "id_en_double",
            Self::VersionInvalide => "version_invalide",
            Self::AuteurInvalide => "auteur_invalide",
            Self::SourceInvalide => "source_invalide",
            Self::CommitInvalide => "commit_invalide",
            Self::WasmInvalide => "wasm_invalide",
            Self::Sha256Invalide => "sha256_invalide",
            Self::ManifesteInvalide => "manifeste_invalide",
            Self::ManifesteDifferent => "manifeste_different",
            Self::TransportNonWasm => "transport_non_wasm",
            Self::Archive => "archive",
            Self::PasUnModule => "pas_un_module",
            Self::EmpreinteDifferente => "empreinte_differente",
            Self::SectionManifesteAbsente => "section_manifeste_absente",
            Self::SectionManifesteEnDouble => "section_manifeste_en_double",
        }
    }
}

/// Un refus, avec ce qui est en cause.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ErreurCatalogue {
    /// Le code stable.
    pub code: CodeCatalogue,
    /// Le champ ou la valeur en cause, borné.
    pub detail: Option<String>,
}

impl ErreurCatalogue {
    fn nouvelle(code: CodeCatalogue) -> Self {
        Self { code, detail: None }
    }
    fn avec(code: CodeCatalogue, detail: impl Into<String>) -> Self {
        Self { code, detail: Some(detail.into()) }
    }
}

impl fmt::Display for ErreurCatalogue {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match &self.detail {
            Some(d) => write!(f, "{} ({d})", self.code.as_str()),
            None => f.write_str(self.code.as_str()),
        }
    }
}

impl std::error::Error for ErreurCatalogue {}

/// Une fiche de l'index : un plugin, une version.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Fiche {
    /// L'identifiant du plugin.
    pub id: String,
    /// Sa version (SemVer 2.0).
    pub version: String,
    /// Qui le publie.
    pub auteur: String,
    /// L'adresse `https` du dépôt du code source.
    pub source: String,
    /// Le commit d'où le module a été construit.
    pub commit: String,
    /// L'adresse `https` du `.wasm`.
    pub wasm: String,
    /// Le SHA-256 du `.wasm`, en minuscules.
    pub sha256: String,
    /// Le manifeste lu.
    pub manifeste: Manifeste,
    /// Le manifeste tel que l'index l'écrit (objet JSON).
    pub manifeste_brut: Map<String, Value>,
}

/// L'index lu.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Index {
    /// Le format.
    pub schema: i64,
    /// L'instant de génération, en secondes.
    pub genere: i64,
    /// Les fiches, dans l'ordre de l'index.
    pub fiches: Vec<Fiche>,
}

impl Index {
    /// La fiche d'un plugin.
    #[must_use]
    pub fn fiche(&self, id: &str) -> Option<&Fiche> {
        self.fiches.iter().find(|f| f.id == id)
    }

    /// Lit un `index.json`.
    ///
    /// # Errors
    /// Le premier refus, avec son code stable.
    pub fn depuis_json(octets: &[u8]) -> Result<Index, ErreurCatalogue> {
        if octets.len() > TAILLE_MAX_INDEX {
            return Err(ErreurCatalogue::avec(CodeCatalogue::TailleExcessive, format!("{} octets", octets.len())));
        }
        let arbre = json::lire(octets, TAILLE_MAX_INDEX).map_err(|e| {
            ErreurCatalogue { code: CodeCatalogue::JsonIllisible, detail: e.detail }
        })?;
        let Value::Object(o) = arbre else {
            return Err(ErreurCatalogue::avec(CodeCatalogue::JsonIllisible, "la racine n'est pas un objet"));
        };
        champs_connus(&o, &["schema", "genere", "plugins"], "racine")?;
        let Some(schema) = entier(o.get("schema")).filter(|&n| n >= 1) else {
            return Err(ErreurCatalogue::nouvelle(CodeCatalogue::SchemaInvalide));
        };
        if schema > SCHEMA_INDEX {
            return Err(ErreurCatalogue::avec(CodeCatalogue::SchemaTropRecent, format!("schéma {schema}")));
        }
        let Some(genere) = entier(o.get("genere")).filter(|&n| n >= 0) else {
            return Err(ErreurCatalogue::nouvelle(CodeCatalogue::GenereInvalide));
        };
        let Some(liste) = tableau(o.get("plugins")) else {
            return Err(ErreurCatalogue::nouvelle(CodeCatalogue::PluginsInvalides));
        };
        if liste.len() > FICHES_MAX {
            return Err(ErreurCatalogue::avec(
                CodeCatalogue::PluginsInvalides,
                format!("{} fiches, {FICHES_MAX} au plus", liste.len()),
            ));
        }
        let mut fiches = Vec::with_capacity(liste.len());
        let mut vus = BTreeSet::new();
        for (i, brute) in liste.iter().enumerate() {
            let f = lire_fiche(brute, i)?;
            if !vus.insert(f.id.clone()) {
                return Err(ErreurCatalogue::avec(CodeCatalogue::IdEnDouble, f.id));
            }
            fiches.push(f);
        }
        Ok(Index { schema, genere, fiches })
    }

    /// L'index écrit pour `index.json` : clés triées, compact, une fin de ligne. Ce sont CES octets que l'on signe.
    #[must_use]
    pub fn en_json(&self) -> Vec<u8> {
        let plugins: Vec<Value> = self
            .fiches
            .iter()
            .map(|f| {
                let mut m = Map::new();
                m.insert("id".into(), Value::String(f.id.clone()));
                m.insert("version".into(), Value::String(f.version.clone()));
                m.insert("auteur".into(), Value::String(f.auteur.clone()));
                m.insert("source".into(), Value::String(f.source.clone()));
                m.insert("commit".into(), Value::String(f.commit.clone()));
                m.insert("wasm".into(), Value::String(f.wasm.clone()));
                m.insert("sha256".into(), Value::String(f.sha256.clone()));
                m.insert("manifeste".into(), Value::Object(f.manifeste_brut.clone()));
                Value::Object(m)
            })
            .collect();
        let mut racine = Map::new();
        racine.insert("schema".into(), Value::from(self.schema));
        racine.insert("genere".into(), Value::from(self.genere));
        racine.insert("plugins".into(), Value::Array(plugins));
        // `serde_json::Map` est un arbre trié (sans `preserve_order`) : l'écriture est stable d'une construction à l'autre.
        let mut octets = serde_json::to_vec(&Value::Object(racine)).unwrap_or_default();
        octets.push(b'\n');
        octets
    }
}

/// Construit une fiche à partir de ce que la CLI a vérifié (module téléchargé, manifeste porté).
///
/// # Errors
/// Les mêmes refus que la lecture d'un index : une fiche que l'index refuserait n'est jamais produite.
pub fn fiche_verifiee(
    champs: &FicheSource,
    sha256: &str,
    manifeste_octets: &[u8],
) -> Result<Fiche, ErreurCatalogue> {
    let Ok(Value::Object(brut)) = json::lire(manifeste_octets, crate::manifeste::TAILLE_MAX) else {
        return Err(ErreurCatalogue::avec(CodeCatalogue::ManifesteInvalide, "le manifeste du module n'est pas un objet JSON"));
    };
    let mut o = Map::new();
    o.insert("id".into(), Value::String(champs.id.clone()));
    o.insert("version".into(), Value::String(champs.version.clone()));
    o.insert("auteur".into(), Value::String(champs.auteur.clone()));
    o.insert("source".into(), Value::String(champs.source.clone()));
    o.insert("commit".into(), Value::String(champs.commit.clone()));
    o.insert("wasm".into(), Value::String(champs.wasm.clone()));
    o.insert("sha256".into(), Value::String(sha256.to_owned()));
    o.insert("manifeste".into(), Value::Object(brut));
    lire_fiche(&Value::Object(o), 0)
}

/// Ce qu'une fiche source (`plugins/<id>.toml`) écrit : tout sauf le manifeste, que le module porte.
#[derive(Debug, Clone, PartialEq, Eq)]
#[allow(missing_docs)]
pub struct FicheSource {
    pub id: String,
    pub version: String,
    pub auteur: String,
    pub source: String,
    pub commit: String,
    pub wasm: String,
    pub sha256: String,
}

fn lire_fiche(brute: &Value, i: usize) -> Result<Fiche, ErreurCatalogue> {
    let Some(o) = brute.as_object() else {
        return Err(ErreurCatalogue::avec(CodeCatalogue::FicheInvalide, format!("fiche {i}")));
    };
    champs_connus(o, &["id", "version", "auteur", "source", "commit", "wasm", "sha256", "manifeste"], &format!("fiche {i}"))?;
    let Some(id) = chaine(o.get("id")).filter(|s| id_valide(s)) else {
        let vu = chaine(o.get("id")).map_or_else(|| format!("fiche {i}"), |s| extrait(s, 60));
        return Err(ErreurCatalogue::avec(CodeCatalogue::IdInvalide, vu));
    };
    let Some(version) = chaine(o.get("version")).filter(|s| VersionSemVer::lire(s).is_ok()) else {
        let vu = chaine(o.get("version")).map_or_else(|| "absente".to_owned(), |s| extrait(s, 60));
        return Err(ErreurCatalogue::avec(CodeCatalogue::VersionInvalide, format!("{id} : {vu}")));
    };
    let auteur = chaine(o.get("auteur")).map(|s| assainir_ligne(s, AUTEUR_MAX)).unwrap_or_default();
    if auteur.is_empty() {
        return Err(ErreurCatalogue::avec(CodeCatalogue::AuteurInvalide, id));
    }
    let Some(source) = chaine(o.get("source")).filter(|s| adresse_https(s)) else {
        let vu = chaine(o.get("source")).map_or_else(|| "absente".to_owned(), |s| extrait(s, 60));
        return Err(ErreurCatalogue::avec(CodeCatalogue::SourceInvalide, format!("{id} : {vu}")));
    };
    let Some(commit) = chaine(o.get("commit")).filter(|s| (s.len() == 40 || s.len() == 64) && hex_minuscule(s)) else {
        return Err(ErreurCatalogue::avec(CodeCatalogue::CommitInvalide, id));
    };
    let Some(wasm) = chaine(o.get("wasm")).filter(|s| adresse_https(s) && chemin_wasm(s)) else {
        let vu = chaine(o.get("wasm")).map_or_else(|| "absente".to_owned(), |s| extrait(s, 60));
        return Err(ErreurCatalogue::avec(CodeCatalogue::WasmInvalide, format!("{id} : {vu}")));
    };
    let Some(sha256) = chaine(o.get("sha256")).filter(|s| s.len() == 64 && hex_minuscule(s)) else {
        return Err(ErreurCatalogue::avec(CodeCatalogue::Sha256Invalide, id));
    };
    let Some(brut) = objet(o.get("manifeste")) else {
        return Err(ErreurCatalogue::avec(CodeCatalogue::ManifesteInvalide, format!("{id} : absent")));
    };
    let manifeste = Manifeste::depuis_objet(brut)
        .map_err(|e| ErreurCatalogue::avec(CodeCatalogue::ManifesteInvalide, format!("{id} : {}", e.code.as_str())))?;
    if manifeste.id != id {
        return Err(ErreurCatalogue::avec(
            CodeCatalogue::ManifesteDifferent,
            format!("{id} : le manifeste dit « {} »", manifeste.id),
        ));
    }
    if manifeste.version != version {
        return Err(ErreurCatalogue::avec(
            CodeCatalogue::ManifesteDifferent,
            format!("{id} : la fiche dit {}, le manifeste {}", extrait(version, 60), extrait(&manifeste.version, 60)),
        ));
    }
    if !matches!(manifeste.transport, Transport::Wasm { .. }) {
        return Err(ErreurCatalogue::avec(CodeCatalogue::TransportNonWasm, format!("{id} : {}", manifeste.transport.nom())));
    }
    Ok(Fiche {
        id: id.to_owned(),
        version: version.to_owned(),
        auteur,
        source: source.to_owned(),
        commit: commit.to_owned(),
        wasm: wasm.to_owned(),
        sha256: sha256.to_owned(),
        manifeste,
        manifeste_brut: brut.clone(),
    })
}

fn champs_connus(o: &Map<String, Value>, permis: &[&str], lieu: &str) -> Result<(), ErreurCatalogue> {
    // `Map` est trié : le premier inconnu est le même que celui de l'hôte (qui trie aussi).
    if let Some(inconnu) = o.keys().find(|k| !permis.contains(&k.as_str())) {
        return Err(ErreurCatalogue::avec(CodeCatalogue::ChampInconnu, format!("{lieu} : {}", extrait(inconnu, 60))));
    }
    Ok(())
}

/// Une adresse `https://site/…` : ASCII visible seulement (ni espace, ni contrôle, ni `#`, ni `\`), 500 octets au plus,
/// un site non vide et sans identifiants. Règle octet par octet, identique à celle de l'hôte (`adresseHttps`).
#[must_use]
pub fn adresse_https(s: &str) -> bool {
    let o = s.as_bytes();
    if o.len() > ADRESSE_MAX || !s.starts_with("https://") {
        return false;
    }
    if !o.iter().all(|&b| (0x21..=0x7E).contains(&b) && b != b'#' && b != b'\\') {
        return false;
    }
    let reste = o.get("https://".len()..).unwrap_or_default();
    let site: Vec<u8> = reste.iter().copied().take_while(|&b| b != b'/' && b != b'?').collect();
    !site.is_empty() && !site.contains(&b'@')
}

/// Le chemin (avant `?`) finit par `.wasm`, casse ignorée.
#[must_use]
pub fn chemin_wasm(s: &str) -> bool {
    let avant = s.split('?').next().unwrap_or(s);
    avant.to_ascii_lowercase().ends_with(".wasm")
}

fn hex_minuscule(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

// MARK: Capacités

/// Ce qu'un manifeste demande de pouvoir faire, trié, sans doublon (ordre des octets). Identique à `CapacitesPlugin`.
#[must_use]
pub fn capacites(m: &Manifeste) -> Vec<String> {
    let mut e: Vec<String> = Vec::new();
    match &m.transport {
        Transport::Exec { argv } => e.push(format!("lance:{}", argv.first().map_or("", String::as_str))),
        Transport::Http { url, .. } => e.push(format!("lit:{url}")),
        Transport::File { chemin } => e.push(format!("lit:fichier:{chemin}")),
        Transport::Wasm { module, hotes, .. } => {
            e.push(format!("boite:{module}"));
            for h in hotes {
                e.push(format!("lit:site:{h}"));
            }
            for r in m.reglages.iter().filter(|r| r.type_ == TypeReglage::Adresse) {
                e.push(format!("lit:adresse:{}", r.cle));
            }
        }
    }
    for a in &m.actions_autorisees {
        match a {
            ActionAutorisee::Url { schemas, hotes } => {
                for s in schemas {
                    for h in hotes {
                        e.push(format!("ouvre:{s}://{h}"));
                    }
                }
            }
            ActionAutorisee::App { ids } => {
                for i in ids {
                    e.push(format!("ouvre:app:{i}"));
                }
            }
        }
    }
    for s in &m.secrets {
        match &s.hotes {
            HotesSecret::Liste(sites) => {
                for site in sites {
                    e.push(format!("jeton:{}->{site}", s.nom));
                }
            }
            HotesSecret::Adresse(cle) => e.push(format!("jeton:{}->adresse:{cle}", s.nom)),
        }
    }
    for c in &m.commandes {
        e.push(format!("commande:{} {} {}", c.id, c.methode.as_str(), c.url));
    }
    if let Some(a) = &m.abonnement {
        e.push(format!("ecoute:{}:{}:{}", a.type_, a.hote.ecriture(), if a.securise { "wss" } else { "ws" }));
    }
    for p in &m.points.remplit {
        e.push(format!("remplit:{p}"));
    }
    for p in &m.points.lit {
        e.push(format!("lit:point:{p}"));
    }
    for p in &m.points.commande {
        e.push(format!("commande:point:{p}"));
    }
    for c in &m.connecteurs {
        e.push(format!("connecteur:{c}"));
    }
    for s in &m.secrets {
        let Some(o) = &s.oauth2 else { continue };
        e.push(format!("connexion:{}:autorisation:{}", s.nom, o.autorisation));
        e.push(format!("connexion:{}:jeton:{}", s.nom, o.jeton));
        e.push(format!("connexion:{}:client:{}", s.nom, o.client_id));
        for p in &o.portees {
            e.push(format!("connexion:{}:portee:{p}", s.nom));
        }
    }
    let triees: BTreeSet<String> = e.into_iter().collect();
    triees.into_iter().collect()
}

/// Ce que devient la liste d'une version à l'autre.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Evolution {
    /// Les mêmes.
    Egales,
    /// Au moins une de plus (même si une autre a disparu).
    EnHausse {
        /// Ce qui s'ajoute.
        ajouts: Vec<String>,
        /// Ce qui disparaît.
        retirees: Vec<String>,
    },
    /// Rien de plus, au moins une de moins.
    EnBaisse {
        /// Ce qui disparaît.
        retirees: Vec<String>,
    },
}

/// `avant` : la version précédente (ce qui a été relu) ; `apres` : la nouvelle.
#[must_use]
pub fn evolution(avant: &[String], apres: &[String]) -> Evolution {
    let a: BTreeSet<&String> = avant.iter().collect();
    let c: BTreeSet<&String> = apres.iter().collect();
    let ajouts: Vec<String> = c.difference(&a).map(|s| (*s).clone()).collect();
    let retirees: Vec<String> = a.difference(&c).map(|s| (*s).clone()).collect();
    if !ajouts.is_empty() {
        Evolution::EnHausse { ajouts, retirees }
    } else if !retirees.is_empty() {
        Evolution::EnBaisse { retirees }
    } else {
        Evolution::Egales
    }
}

// MARK: La section du manifeste

/// Le nom de l'archive que ces octets commencent, s'il y en a une.
#[must_use]
pub fn archive(o: &[u8]) -> Option<&'static str> {
    let commence = |p: &[u8], a: usize| o.get(a..a + p.len()) == Some(p);
    if commence(b"PK\x03\x04", 0) || commence(b"PK\x05\x06", 0) {
        Some("zip")
    } else if commence(&[0x1F, 0x8B], 0) {
        Some("gzip")
    } else if commence(&[0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00], 0) {
        Some("xz")
    } else if commence(b"BZh", 0) {
        Some("bzip2")
    } else if commence(&[0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C], 0) {
        Some("7z")
    } else if commence(&[0x28, 0xB5, 0x2F, 0xFD], 0) {
        Some("zstd")
    } else if commence(b"ustar", 257) {
        Some("tar")
    } else {
        None
    }
}

/// Un entier LEB128 non signé de 32 bits au plus, et la position qui le suit.
fn leb128(o: &[u8], debut: usize) -> Option<(u32, usize)> {
    let mut valeur: u64 = 0;
    let mut decalage = 0u32;
    let mut i = debut;
    while i < o.len() && i - debut < 5 {
        let b = *o.get(i)?;
        i += 1;
        valeur |= u64::from(b & 0x7F) << decalage;
        if b & 0x80 == 0 {
            return u32::try_from(valeur).ok().map(|v| (v, i));
        }
        decalage += 7;
    }
    None
}

/// Le contenu de la section `dashboard-plugin/manifeste` d'un module (ou d'un composant), au niveau supérieur.
///
/// # Errors
/// Archive, pas un module, section absente ou en double.
pub fn section_manifeste(o: &[u8]) -> Result<&[u8], ErreurCatalogue> {
    if let Some(a) = archive(o) {
        return Err(ErreurCatalogue::avec(CodeCatalogue::Archive, a));
    }
    if o.len() < 8 || o.get(0..4) != Some(b"\0asm".as_slice()) {
        return Err(ErreurCatalogue::avec(CodeCatalogue::PasUnModule, "en-tête absent"));
    }
    let mut i = 8;
    let mut trouvee: Option<&[u8]> = None;
    while i < o.len() {
        let id = *o.get(i).ok_or_else(|| ErreurCatalogue::nouvelle(CodeCatalogue::PasUnModule))?;
        i += 1;
        let tronquee = || ErreurCatalogue::avec(CodeCatalogue::PasUnModule, "section tronquée");
        let (taille, apres_taille) = leb128(o, i).ok_or_else(tronquee)?;
        let fin = apres_taille.checked_add(taille as usize).filter(|&f| f <= o.len()).ok_or_else(tronquee)?;
        if id == 0 {
            let nom_tronque = || ErreurCatalogue::avec(CodeCatalogue::PasUnModule, "nom de section tronqué");
            let (longueur, apres_nom) = leb128(o, apres_taille).ok_or_else(nom_tronque)?;
            let fin_nom = apres_nom.checked_add(longueur as usize).filter(|&f| f <= fin).ok_or_else(nom_tronque)?;
            if o.get(apres_nom..fin_nom) == Some(NOM_SECTION.as_bytes()) {
                if trouvee.is_some() {
                    return Err(ErreurCatalogue::nouvelle(CodeCatalogue::SectionManifesteEnDouble));
                }
                trouvee = o.get(fin_nom..fin);
            }
        }
        i = fin;
    }
    trouvee.ok_or_else(|| ErreurCatalogue::nouvelle(CodeCatalogue::SectionManifesteAbsente))
}

/// Ajoute la section du manifeste à la fin d'un module ou d'un composant (une section personnalisée peut se placer
/// n'importe où au niveau supérieur ; WebAssembly l'ignore à l'exécution).
#[must_use]
pub fn avec_section_manifeste(module: &[u8], manifeste: &[u8]) -> Vec<u8> {
    fn leb(mut v: usize, sortie: &mut Vec<u8>) {
        loop {
            let octet = u8::try_from(v & 0x7F).unwrap_or(0);
            v >>= 7;
            if v == 0 {
                sortie.push(octet);
                return;
            }
            sortie.push(octet | 0x80);
        }
    }
    let mut contenu = Vec::with_capacity(NOM_SECTION.len() + manifeste.len() + 5);
    leb(NOM_SECTION.len(), &mut contenu);
    contenu.extend_from_slice(NOM_SECTION.as_bytes());
    contenu.extend_from_slice(manifeste);
    let mut sortie = module.to_vec();
    sortie.push(0);
    leb(contenu.len(), &mut sortie);
    sortie.extend_from_slice(&contenu);
    sortie
}
