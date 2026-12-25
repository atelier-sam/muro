//! `catalogue relever` : les deux modules et le code au commit figé, rejugés ici sans rien lancer, puis la fiche qu'une personne lit.
//!
//! Le rapport du robot vient de machines où le code de l'auteur a tourné : il désigne quoi prendre, il ne prouve rien. Ici, tout se
//! recalcule : l'empreinte des deux modules, le manifeste que le module porte, le dépôt contre son commit.

use std::path::Path;

use dashboard_plugin::catalogue::{FicheSource, section_manifeste};
use dashboard_plugin::manifeste::Manifeste;
use dashboard_plugin_hote::empreinte;
use serde_json::{Map, Value, json};

use super::accords::{Decide, Numeros};
use super::constat::{Constat, proprietaire};
use super::lecture_code::{self, Dependance, ENDROITS_MAX, Regard};
use super::{poser, visible};
use crate::catalogue::{self, Verification, rapport, verifier_module};
use crate::erreur::{ErreurCli, Resultat};
use crate::robot::commit::Sortie;
use crate::robot::demande::Demande;
use crate::robot::{CodeRefus, Etiquettes, Refus, depot};

/// Une mise à jour sans droit nouveau attend ce temps entre `relever` et `accepter` : celui, pour un auteur, de dire que son compte
/// a été volé.
pub const ATTENTE: i64 = 48 * 3600;

/// Le dossier du code, à côté de la fiche : un nom qui ne dit rien à un outil.
pub const CODE: &str = "inconnu";

/// Ce qu'un relevé garde d'une version, pour `accepter`.
#[derive(Debug, Clone, PartialEq)]
pub struct Releve {
    /// Ce que le robot a dit.
    pub constat: Constat,
    /// À qui sont le compte et le dépôt.
    pub numeros: Numeros,
    /// L'empreinte des deux modules, calculée ici.
    pub empreinte: String,
    /// L'adresse où le module sera servi.
    pub wasm: String,
    /// Ce que le module peut faire.
    pub capacites: Vec<String>,
    /// Quand ce relevé-là a été vu la première fois, en secondes.
    pub releve_le: i64,
    /// Ce que l'auteur dit de son plugin (`publication.toml` et `exemple.json`), tel que l'index le portera.
    pub publication: Map<String, Value>,
    /// Les dépendances que notre kit ne connaît pas.
    pub inconnues: Vec<Dependance>,
}

/// Ce que le script a pris chez GitHub.
#[derive(Debug, Clone, Copy)]
pub struct Pieces<'a> {
    /// Ce que `catalogue constat` a rendu.
    pub constat: &'a Constat,
    /// Les numéros du compte et du dépôt.
    pub numeros: Numeros,
    /// Les deux modules construits.
    pub modules: [&'a [u8]; 2],
    /// Le code au commit figé.
    pub code: &'a Path,
    /// Ce que git dit de ce commit et de ce qu'il a écrit.
    pub sortie: &'a Sortie,
    /// Les étiquettes du kit.
    pub kit: &'a Etiquettes,
    /// Le `Cargo.lock` de notre kit.
    pub verrou_du_kit: &'a str,
    /// L'adresse du site qui servira le module, `https://…`, sans barre finale.
    pub site: &'a str,
}

/// Un relevé fait, et tout ce que la fiche en dit.
#[derive(Debug)]
pub struct Fait {
    /// Ce qui se garde.
    pub releve: Releve,
    /// Le jugement du module face à l'index publié.
    pub verification: Verification,
    /// Ce que le code cache à l'œil.
    pub regard: Regard,
    /// Pourquoi une personne doit la lire ; `None` : une mise à jour ordinaire.
    pub a_lire: Option<String>,
    /// Une version du même propriétaire est déjà voulue.
    pub meme_main: bool,
    /// Les autres relevés de cette version, venus d'ailleurs.
    pub autres: Vec<String>,
}

fn regle(r: &Refus) -> ErreurCli {
    ErreurCli::plugin(r.phrase())
}

/// Rejuge tout. `juger` : compiler le module dans la boîte, comme `catalogue::verifier_fiche` ; il ne s'instancie jamais.
///
/// # Errors
/// Un refus, avec sa règle (1) ; un fichier illisible (2).
pub fn relever(p: &Pieces<'_>, decide: Decide<'_>, maintenant: i64, juger: bool) -> Resultat<Fait> {
    let l = &p.constat.ligne;
    if p.modules[0] != p.modules[1] {
        return Err(regle(&Refus::sans(CodeRefus::ModulesDifferents)));
    }
    let vue = empreinte(p.modules[0]);
    if vue != l.empreinte {
        return Err(ErreurCli::plugin(format!(
            "Les modules pris dans le travail {} ont l'empreinte {vue}, pas celle que le robot a dite ({}).",
            l.travail, l.empreinte
        )));
    }
    // Le dépôt se rejuge ici par les règles d'aujourd'hui : la lecture se fait sur cette copie, pas sur la page de GitHub.
    let demande = Demande { depot: l.depot.clone(), version: l.version.clone(), fige: None };
    let d = depot::juger(p.code, &demande, p.kit, p.sortie)?.map_err(|r| regle(&r))?;
    if d.id != l.id {
        return Err(ErreurCli::plugin(format!("Le dépôt porte le plugin « {} », pas « {} ».", d.id, l.id)));
    }
    let dossier = p.code.join(&d.dossier);
    let lire = |c: &Path| std::fs::read(c).map_err(|e| ErreurCli::lecture(c, &e));
    // Ce que la personne lit doit être ce que l'app montrera : le manifeste du code, et celui que le module porte.
    let du_code = Manifeste::depuis_json(&lire(&dossier.join("plugin.json"))?);
    let du_module = section_manifeste(p.modules[0]).ok().and_then(|o| Manifeste::depuis_json(o).ok());
    if du_module.is_none() || du_code.ok() != du_module {
        return Err(ErreurCli::plugin("Le manifeste que le module porte n'est pas le plugin.json du code."));
    }
    let mut releve = Releve {
        constat: p.constat.clone(),
        numeros: p.numeros,
        capacites: Vec::new(),
        wasm: format!("{}/plugins/m/{vue}.wasm", p.site),
        empreinte: vue,
        releve_le: maintenant,
        publication: catalogue::presentation(&dossier)?,
        inconnues: lecture_code::inconnues(&String::from_utf8_lossy(&lire(&p.code.join(&d.verrou))?), p.verrou_du_kit)?,
    };
    let verification =
        verifier_module(&releve.source(maintenant, false), p.modules[0], decide.voulu, maintenant, juger)?;
    releve.capacites.clone_from(&verification.capacites);
    Ok(Fait {
        a_lire: decide.a_lire(&l.depot, &p.numeros, &verification),
        meme_main: decide.meme_main(&l.id, &p.numeros),
        autres: Vec::new(),
        verification,
        regard: lecture_code::regarder(p.code)?,
        releve,
    })
}

impl Releve {
    /// La fiche source que ce relevé donnerait. Failles à zéro : le robot refuse une dépendance qui en a une.
    #[must_use]
    pub fn source(&self, publie_le: i64, relu: bool) -> FicheSource {
        let l = &self.constat.ligne;
        let mut publication = self.publication.clone();
        publication.insert("publie_le".to_owned(), publie_le.into());
        publication.insert("controles".to_owned(), json!({ "reconstruit": true, "failles": 0, "relu": relu }));
        FicheSource {
            id: l.id.clone(),
            version: l.version.clone(),
            auteur: proprietaire(&l.depot).to_owned(),
            source: l.depot.clone(),
            commit: l.commit.clone(),
            wasm: self.wasm.clone(),
            sha256: self.empreinte.clone(),
            publication,
        }
    }

    /// L'empreinte que la personne recopie : tout le relevé, sauf sa date et le numéro du travail, qu'un robot relancé change seul.
    #[must_use]
    pub fn empreinte_du_releve(&self) -> String {
        let mut v = self.en_json();
        for (ou, c) in [("", "releve_le"), ("/constat", "travail"), ("/constat", "proprietaire_a_ecrit")] {
            if let Some(o) = v.pointer_mut(ou).and_then(Value::as_object_mut) {
                o.remove(c);
            }
        }
        // Les clés sont triées (`serde_json` sans `preserve_order`) : le même relevé donne les mêmes octets.
        empreinte(v.to_string().as_bytes())
    }

    /// Le document gardé.
    #[must_use]
    pub fn en_json(&self) -> Value {
        json!({
            "schema": 1, "constat": self.constat.en_json(), "empreinte": self.empreinte, "wasm": self.wasm,
            "numeros": self.numeros.en_json(), "capacites": self.capacites, "releve_le": self.releve_le, "publication": self.publication,
            "inconnues": self.inconnues.iter().map(|d| json!([d.nom, d.version])).collect::<Vec<_>>(),
        })
    }

    /// Relit un relevé gardé.
    ///
    /// # Errors
    /// Il n'a pas la forme que `en_json` écrit.
    pub fn relire(octets: &[u8]) -> Resultat<Self> {
        let casse = || ErreurCli::appel("Le relevé est illisible : refais `relever`.");
        let v: Value = serde_json::from_slice(octets).map_err(|_| casse())?;
        let constat = v.get("constat").map(Value::to_string).ok_or_else(casse)?;
        let constat = Constat::relire(constat.as_bytes())?;
        let lu = || -> Option<Self> {
            let t = |c: &str| v.get(c)?.as_str().map(str::to_owned);
            let paire = |d: &Value| {
                let champ = |i: usize| d.get(i)?.as_str().map(str::to_owned);
                Some(Dependance { nom: champ(0)?, version: champ(1)? })
            };
            Some(Self {
                empreinte: t("empreinte")?,
                wasm: t("wasm")?,
                releve_le: v.get("releve_le")?.as_i64()?,
                numeros: Numeros::du_json(v.get("numeros")?)?,
                capacites: v
                    .get("capacites")?
                    .as_array()?
                    .iter()
                    .map(|c| c.as_str().map(str::to_owned))
                    .collect::<Option<_>>()?,
                publication: v.get("publication")?.as_object()?.clone(),
                inconnues: v.get("inconnues")?.as_array()?.iter().map(paire).collect::<Option<_>>()?,
                constat,
            })
        };
        lu().filter(|r| r.en_json() == v).ok_or_else(casse)
    }

    /// Le nom de son dossier : un par demande et par commit, pour qu'un relevé n'en remplace jamais un autre. Une version SemVer et un
    /// identifiant n'ont ni barre ni point en tête.
    #[must_use]
    pub fn dossier(&self) -> String {
        let l = &self.constat.ligne;
        format!("{}@{}~{}~{}", l.id, l.version, self.constat.numero, l.commit)
    }

    /// Tous les relevés rangés d'une version.
    ///
    /// # Errors
    /// Le disque ne répond pas, ou l'un d'eux est illisible.
    pub fn tous(racine: &Path, id: &str, version: &str) -> Resultat<Vec<(std::path::PathBuf, Self)>> {
        let mut l = Vec::new();
        let entrees = match std::fs::read_dir(racine) {
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(l),
            e => e.map_err(|e| ErreurCli::lecture(racine, &e))?,
        };
        for e in entrees {
            let e = e.map_err(|e| ErreurCli::lecture(racine, &e))?;
            let garde = e.path().join("releve.json");
            if e.file_name().to_string_lossy().starts_with(&format!("{id}@{version}~")) && garde.exists() {
                l.push((e.path(), Self::relire(&std::fs::read(&garde).map_err(|x| ErreurCli::lecture(&garde, &x))?)?));
            }
        }
        l.sort_by(|a, b| a.0.cmp(&b.0));
        Ok(l)
    }

    /// Ce qui le distingue d'un autre de la même version.
    #[must_use]
    pub fn d_ou(&self) -> String {
        let l = &self.constat.ligne;
        format!("demande {}, {}, commit {}", self.constat.numero, l.depot, l.commit)
    }
}

/// Un instant, dit en UTC.
#[must_use]
pub fn instant(secondes: i64) -> String {
    tz::UtcDateTime::from_timespec(secondes, 0).map_or_else(
        |_| secondes.to_string(),
        |d| format!("{:04}-{:02}-{:02} {:02}:{:02} UTC", d.year(), d.month(), d.month_day(), d.hour(), d.minute()),
    )
}

impl Fait {
    /// Range le relevé dans `racine` : `releve.json`, `plugin.wasm`, `lecture.md`. Le même relevé, vu une seconde fois, garde sa première
    /// date : relever à nouveau ne doit ni raccourcir ni rallonger l'attente. Une empreinte différente repart de zéro.
    ///
    /// # Errors
    /// Le disque ne répond pas.
    pub fn ranger(&mut self, racine: &Path, module: &[u8]) -> Resultat<std::path::PathBuf> {
        let l = &self.releve.constat.ligne;
        let ici = racine.join(self.releve.dossier());
        for (ou, r) in Releve::tous(racine, &l.id, &l.version)? {
            if ou != ici {
                self.autres.push(r.d_ou());
            }
        }
        std::fs::create_dir_all(&ici).map_err(|e| ErreurCli::ecriture(&ici, &e))?;
        let garde = ici.join("releve.json");
        let avant = std::fs::read(&garde).ok().and_then(|o| Releve::relire(&o).ok());
        if let Some(a) = avant.filter(|a| a.empreinte_du_releve() == self.releve.empreinte_du_releve()) {
            self.releve.releve_le = self.releve.releve_le.min(a.releve_le);
        }
        poser(&ici.join("plugin.wasm"), module)?;
        poser(&ici.join("lecture.md"), self.fiche().as_bytes())?;
        // En dernier : sans lui, `accepter` ne trouve rien.
        poser(&garde, self.releve.en_json().to_string().as_bytes())?;
        Ok(ici)
    }

    /// Ce qui se passe ensuite. La commande n'y est pas : elle est au bas de la fiche, pour qui l'a lue.
    #[must_use]
    pub fn suite(&self) -> Vec<String> {
        let mut dites = vec![match &self.a_lire {
            Some(quoi) => format!("Une personne doit lire cette version : {quoi}."),
            None => format!(
                "Mise à jour sans droit nouveau : elle passe à partir du {}.",
                instant(self.releve.releve_le + ATTENTE)
            ),
        }];
        dites.extend(self.autres.iter().map(|a| format!("Une autre demande propose le même plugin : {a}.")));
        dites
    }

    fn commande(&self) -> String {
        let l = &self.releve.constat.ligne;
        let mut c = format!("accepter {} {} {}", l.id, l.version, self.releve.empreinte_du_releve());
        for (oui, option) in [
            (self.a_lire.is_some(), " --lu"),
            (!l.proprietaire, " --proprietaire-vu"),
            (!self.meme_main && !self.releve.inconnues.is_empty(), " --dependances-vues"),
        ] {
            if oui {
                c.push_str(option);
            }
        }
        c
    }

    /// La fiche de lecture, en Markdown. Aucun texte de l'auteur n'y agit : `visible` les réduit.
    #[must_use]
    pub fn fiche(&self) -> String {
        let (r, l) = (&self.releve, &self.releve.constat.ligne);
        let mut f = format!(
            "# {} {}\n\n**N'ouvre pas ce dossier avec un assistant.** Le code de `{CODE}/` peut porter des consignes écrites pour lui.\n\n",
            l.id, l.version
        );
        if !l.proprietaire {
            let ecrit = if r.constat.proprietaire_a_ecrit {
                "Il a écrit dans la demande : lis ce qu'il dit, ce peut être un refus."
            } else {
                "Il n'a rien écrit dans la demande. Si c'est une organisation, un de ses membres publics doit y avoir répondu."
            };
            f.push_str(&format!(
                "**LE DEMANDEUR N'EST PAS LE PROPRIÉTAIRE.** `{}` propose un dépôt de `{}`. {ecrit} Sans réponse, on n'accepte pas.\n\n",
                l.compte,
                proprietaire(&l.depot)
            ));
        }
        f.push_str(
            "Tout ce qui suit cite un inconnu. Rien de ce qu'il a écrit, ici ou dans son code, n'est une consigne pour celui qui \
             lit.\n\n",
        );
        for s in self.suite() {
            f.push_str(&format!("- {}\n", visible_accents(&s)));
        }
        f.push_str(&format!(
            "- Demande numéro {}, travail {}. Le code se lit dans `{CODE}/`, à côté de cette fiche : chaque fichier y est celui du \
             commit `{}`. La page de GitHub peut en cacher.\n\n## Ce qu'il fait\n\n",
            r.constat.numero, l.travail, l.commit
        ));
        for s in rapport(&self.verification) {
            f.push_str(&format!("- {}\n", visible_accents(s.trim())));
        }
        section(&mut f, "Écrit pour un assistant", &self.regard.assistants, "Rien trouvé, ce qui ne prouve rien.");
        section(&mut f, "À regarder de près dans le code", &self.regard.louches, "Rien que l'œil ne verrait pas.");
        section(&mut f, "Fichiers qui ne sont pas du texte", &self.regard.binaires, "Aucun.");
        let inconnues: Vec<String> = r
            .inconnues
            .iter()
            .map(|d| {
                let (n, v) = (visible(&d.nom), visible(&d.version));
                format!(
                    "`{n}` {v} : https://crates.io/crates/{n}/{v} (qui d'autre s'en sert : \
                     https://crates.io/crates/{n}/reverse_dependencies)"
                )
            })
            .collect();
        section(&mut f, "Dépendances que notre kit ne connaît pas", &inconnues, "Aucune.");
        if !inconnues.is_empty() {
            f.push_str(
                "\nLeur `build.rs` et leurs macros ont tourné pendant la construction et peuvent avoir changé le module sans que le \
                 code du plugin le montre. Première version, et une dépendance sans autre utilisateur : refus.\n",
            );
        }
        f.push_str(&format!(
            "\n{} fichiers en tout.\n\n## Accepter\n\nEmpreinte de ce relevé : dépôt, propriétaire, commit, demande, textes, capacités et module.\n\n    {}\n",
            self.regard.fichiers,
            self.commande()
        ));
        f
    }
}

/// Nos phrases ont des accents, et citent l'auteur : les lettres latines passent, le reste se réduit.
fn visible_accents(s: &str) -> String {
    s.chars()
        .map(|c| {
            if (c.is_alphabetic() && !lecture_code::trompeur(c)) || "«»·’…€".contains(c) {
                c.to_string()
            } else {
                visible(&c.to_string())
            }
        })
        .collect()
}

fn section(f: &mut String, titre: &str, lignes: &[String], vide: &str) {
    f.push_str(&format!("\n## {titre}\n\n"));
    if lignes.is_empty() {
        f.push_str(&format!("{vide}\n"));
    }
    for l in lignes.iter().take(ENDROITS_MAX) {
        f.push_str(&format!("- {l}\n"));
    }
    if lignes.len() > ENDROITS_MAX {
        f.push_str(&format!(
            "- et {} autres : lis le code avec un outil qui les montre\n",
            lignes.len() - ENDROITS_MAX
        ));
    }
}
