//! Le catalogue public des plugins (PLAN §5, V5) : la lecture STRICTE de `index.json`, la section du manifeste qu'un
//! module publié porte en lui, et la liste des CAPACITÉS d'un manifeste (ce que la personne relit d'une version à
//! l'autre). Mêmes règles que l'hôte Swift (`IndexCatalogue`, `SectionManifesteWasm`, `CapacitesPlugin`), prouvées par
//! les mêmes vecteurs (`vecteurs/catalogue.json`, `vecteurs/capacites.json`).
//!
//! Ce module ne fait ni réseau ni signature : la CLI (`dashboard-plugin catalogue …`) télécharge et signe, l'app vérifie.
//!
//! ```json
//! { "schema": 2, "genere": 1764670000,
//!   "plugins": [ { "type", "id", "version", "auteur", "source", "commit", "wasm", "sha256", "publie_le",
//!                  "nom": { "fr", "en" }, "description": { "fr", "en" }, "mots_cles": { "fr": [], "en": [] },
//!                  "categorie", "nouveautes": { "fr", "en" }, "exemple": { …une réponse… }, "controles": { "reconstruit", "failles", "relu" }, "manifeste": { … } } ],
//!   "retraits": [ { "id", "versions": [] ou "toutes", "modules": [ des SHA-256 ], "modules_inconnus": true ou absent,
//!                   "raison": { "fr", "en" }, "le" } ] }
//! ```
//!
//! L'app passe une fiche dont elle ne lit pas le `type`. Elle refuse tout index d'un autre schéma, et tout champ qu'elle ne connaît pas : un index 3 se publiera à une AUTRE
//! adresse, sinon les apps d'avant ne verraient plus les retraits.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;

use serde_json::{Map, Value};

use crate::accesseurs::{chaine, entier, objet, tableau};
use crate::commande::cite;
use crate::json;
use crate::manifeste::{ActionAutorisee, Manifeste, Transport, id_valide};
use crate::publication::{self, Controles, Presentation, Retrait, TypePublie};
use crate::reglage::{PREFIXE_JETON, TypeReglage};
use crate::secret::HotesSecret;
use crate::semver::VersionSemVer;
use crate::texte::extrait;

/// Le format d'index que ce SDK comprend.
pub const SCHEMA_INDEX: i64 = 2;
/// 8 Mio.
pub const TAILLE_MAX_INDEX: usize = 8 * 1024 * 1024;
/// Fiches au plus.
pub const FICHES_MAX: usize = 1000;
/// Le nom de la section personnalisée qui porte le `plugin.json` dans le module.
pub const NOM_SECTION: &str = "dashboard-plugin/manifeste";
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
    TypeInvalide,
    TypeFerme,
    NomInvalide,
    DescriptionInvalide,
    MotsClesInvalides,
    CategorieInvalide,
    NouveautesInvalides,
    ExempleInvalide,
    ExempleIncomplet,
    DateInvalide,
    ControlesInvalides,
    RetraitsInvalides,
    RetraitInvalide,
    RetraitEnDouble,
    FicheRetiree,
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
            Self::TypeInvalide => "type_invalide",
            Self::TypeFerme => "type_ferme",
            Self::NomInvalide => "nom_invalide",
            Self::DescriptionInvalide => "description_invalide",
            Self::MotsClesInvalides => "mots_cles_invalides",
            Self::CategorieInvalide => "categorie_invalide",
            Self::NouveautesInvalides => "nouveautes_invalides",
            Self::ExempleInvalide => "exemple_invalide",
            Self::ExempleIncomplet => "exemple_incomplet",
            Self::DateInvalide => "date_invalide",
            Self::ControlesInvalides => "controles_invalides",
            Self::RetraitsInvalides => "retraits_invalides",
            Self::RetraitInvalide => "retrait_invalide",
            Self::RetraitEnDouble => "retrait_en_double",
            Self::FicheRetiree => "fiche_retiree",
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
    /// Ce qu'elle apporte.
    pub type_publie: TypePublie,
    /// L'identifiant du plugin.
    pub id: String,
    /// Sa version (SemVer 2.0).
    pub version: String,
    /// Le compte GitHub qui le publie.
    pub auteur: String,
    /// L'adresse `https` du dépôt du code source.
    pub source: String,
    /// Le commit d'où le module a été construit.
    pub commit: String,
    /// L'adresse `https` du `.wasm`.
    pub wasm: String,
    /// Le SHA-256 du `.wasm`, en minuscules.
    pub sha256: String,
    /// L'instant de sa publication, en secondes.
    pub publie_le: i64,
    /// Ce que l'auteur en dit.
    pub presentation: Presentation,
    /// Ce que les contrôles ont établi.
    pub controles: Controles,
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
    /// Les versions que l'app doit arrêter.
    pub retraits: Vec<Retrait>,
}

impl Index {
    /// La fiche d'un plugin.
    #[must_use]
    pub fn fiche(&self, id: &str) -> Option<&Fiche> {
        self.fiches.iter().find(|f| f.id == id)
    }

    /// Le retrait qui vise cette version, s'il y en a un.
    #[must_use]
    pub fn retrait(&self, id: &str, version: &str) -> Option<&Retrait> {
        self.retraits.iter().find(|r| r.vise(id, version))
    }

    /// Lit un `index.json`. Une seule fiche refusée refuse l'index : l'outil ne publie rien de bancal. L'app, elle, n'écarte que
    /// cette fiche, pour que les retraits lui arrivent toujours.
    ///
    /// # Errors
    /// Le premier refus, avec son code stable.
    pub fn depuis_json(octets: &[u8]) -> Result<Index, ErreurCatalogue> {
        if octets.len() > TAILLE_MAX_INDEX {
            return Err(ErreurCatalogue::avec(CodeCatalogue::TailleExcessive, format!("{} octets", octets.len())));
        }
        let arbre = json::lire(octets, TAILLE_MAX_INDEX)
            .map_err(|e| ErreurCatalogue { code: CodeCatalogue::JsonIllisible, detail: e.detail })?;
        let Value::Object(o) = arbre else {
            return Err(ErreurCatalogue::avec(CodeCatalogue::JsonIllisible, "la racine n'est pas un objet"));
        };
        champs_connus(&o, &["schema", "genere", "plugins", "retraits"], "racine")?;
        let Some(schema) = entier(o.get("schema")).filter(|&n| n >= SCHEMA_INDEX) else {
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
        // Les retraits d'abord, comme l'app : elle écarte une fiche illisible, jamais un retrait.
        let retraits = publication::lire_retraits(o.get("retraits"), genere)?;
        let mut fiches = Vec::with_capacity(liste.len());
        let mut vus = BTreeSet::new();
        for (i, brute) in liste.iter().enumerate() {
            // Un type que ce SDK ne lit pas a d'autres champs, d'autres règles : la fiche est passée, le reste de l'index vaut.
            if let Some(t) =
                brute.as_object().and_then(|o| chaine(o.get("type")).map(|_| TypePublie::lire(o.get("type"))))
                && !t.is_some_and(TypePublie::ouvert)
            {
                continue;
            }
            let f = lire_fiche(brute, i, genere)?;
            if !vus.insert(f.id.clone()) {
                return Err(ErreurCatalogue::avec(CodeCatalogue::IdEnDouble, f.id));
            }
            fiches.push(f);
        }
        let index = Index { schema, genere, fiches, retraits };
        // Proposer une version, ou un module, que le même index retire : laquelle des deux paroles croire ?
        let retiree =
            |f: &&Fiche| index.retraits.iter().any(|r| r.vise(&f.id, &f.version) || r.arrete_module(&f.sha256));
        if let Some(f) = index.fiches.iter().find(retiree) {
            return Err(ErreurCatalogue::avec(
                CodeCatalogue::FicheRetiree,
                format!("{} {}", f.id, extrait(&f.version, 60)),
            ));
        }
        Ok(index)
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
                m.insert("type".into(), Value::from(f.type_publie.as_str()));
                m.insert("publie_le".into(), Value::from(f.publie_le));
                f.presentation.ecrire(&mut m);
                m.insert(
                    "controles".into(),
                    serde_json::json!({
                        "reconstruit": f.controles.reconstruit, "failles": f.controles.failles, "relu": f.controles.relu
                    }),
                );
                m.insert("manifeste".into(), Value::Object(f.manifeste_brut.clone()));
                Value::Object(m)
            })
            .collect();
        let mut racine = Map::new();
        racine.insert("schema".into(), Value::from(self.schema));
        racine.insert("genere".into(), Value::from(self.genere));
        racine.insert("plugins".into(), Value::Array(plugins));
        racine.insert("retraits".into(), Value::Array(self.retraits.iter().map(Retrait::en_json).collect()));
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
    genere: i64,
) -> Result<Fiche, ErreurCatalogue> {
    let Ok(Value::Object(brut)) = json::lire(manifeste_octets, crate::manifeste::TAILLE_MAX) else {
        return Err(ErreurCatalogue::avec(
            CodeCatalogue::ManifesteInvalide,
            "le manifeste du module n'est pas un objet JSON",
        ));
    };
    let mut o = champs.publication.clone();
    publication::type_publiable(&o, &champs.id)?;
    o.insert("id".into(), Value::String(champs.id.clone()));
    o.insert("version".into(), Value::String(champs.version.clone()));
    o.insert("auteur".into(), Value::String(champs.auteur.clone()));
    o.insert("source".into(), Value::String(champs.source.clone()));
    o.insert("commit".into(), Value::String(champs.commit.clone()));
    o.insert("wasm".into(), Value::String(champs.wasm.clone()));
    o.insert("sha256".into(), Value::String(sha256.to_owned()));
    o.insert("manifeste".into(), Value::Object(brut));
    lire_fiche(&Value::Object(o), 0, genere)
}

/// La fiche déjà publiée, telle quelle, avec les contrôles du jour : une faille découverte depuis se montre. Rien d'autre ne change
/// sans une version neuve, et son module n'est pas retéléchargé : un hébergement disparu n'empêche pas de publier un retrait.
///
/// # Errors
/// Des contrôles illisibles.
pub fn fiche_reprise(ancienne: &Fiche, champs: &FicheSource) -> Result<Fiche, ErreurCatalogue> {
    let controles = publication::lire_controles(&champs.publication, &ancienne.id)?;
    Ok(Fiche { controles, ..ancienne.clone() })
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
    /// Ce que l'auteur (`Presentation`) et les contrôles y ajoutent, tel que l'index le portera ; `fiche_verifiee` les juge avec le manifeste du module.
    pub publication: Map<String, Value>,
}

/// Les champs d'une fiche de l'index, le manifeste compris.
const CHAMPS_FICHE: [&str; 17] = [
    "type",
    "id",
    "version",
    "auteur",
    "source",
    "commit",
    "wasm",
    "sha256",
    "publie_le",
    "nom",
    "description",
    "mots_cles",
    "categorie",
    "nouveautes",
    "exemple",
    "controles",
    "manifeste",
];

fn lire_fiche(brute: &Value, i: usize, genere: i64) -> Result<Fiche, ErreurCatalogue> {
    let Some(o) = brute.as_object() else {
        return Err(ErreurCatalogue::avec(CodeCatalogue::FicheInvalide, format!("fiche {i}")));
    };
    let type_publie = publication::type_publiable(o, &format!("fiche {i}"))?;
    champs_connus(o, &CHAMPS_FICHE, &format!("fiche {i}"))?;
    let Some(id) = chaine(o.get("id")).filter(|s| id_valide(s)) else {
        let vu = chaine(o.get("id")).map_or_else(|| format!("fiche {i}"), |s| extrait(s, 60));
        return Err(ErreurCatalogue::avec(CodeCatalogue::IdInvalide, vu));
    };
    let Some(version) = chaine(o.get("version")).filter(|s| VersionSemVer::lire(s).is_ok()) else {
        let vu = chaine(o.get("version")).map_or_else(|| "absente".to_owned(), |s| extrait(s, 60));
        return Err(ErreurCatalogue::avec(CodeCatalogue::VersionInvalide, format!("{id} : {vu}")));
    };
    let Some(auteur) = chaine(o.get("auteur")).filter(|s| publication::compte_github(s)).map(str::to_owned) else {
        return Err(ErreurCatalogue::avec(CodeCatalogue::AuteurInvalide, id));
    };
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
        return Err(ErreurCatalogue::avec(
            CodeCatalogue::TransportNonWasm,
            format!("{id} : {}", manifeste.transport.nom()),
        ));
    }
    if TypePublie::du_manifeste(&manifeste) != type_publie {
        return Err(ErreurCatalogue::avec(CodeCatalogue::TypeInvalide, format!("{id} : {}", type_publie.as_str())));
    }
    let presentation = Presentation::lire(o, &manifeste)?;
    let Some(publie_le) = publication::lire_date(o.get("publie_le"), genere) else {
        return Err(ErreurCatalogue::avec(CodeCatalogue::DateInvalide, id));
    };
    let controles = publication::lire_controles(o, id)?;
    Ok(Fiche {
        type_publie,
        id: id.to_owned(),
        version: version.to_owned(),
        auteur,
        source: source.to_owned(),
        commit: commit.to_owned(),
        wasm: wasm.to_owned(),
        sha256: sha256.to_owned(),
        publie_le,
        presentation,
        controles,
        manifeste,
        manifeste_brut: brut.clone(),
    })
}

pub(crate) fn champs_connus(o: &Map<String, Value>, permis: &[&str], lieu: &str) -> Result<(), ErreurCatalogue> {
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
        Transport::Http { url, entetes } => {
            e.push(format!("lit:{url}"));
            noter_requete(&mut e, "transport", url, None, entetes, m);
        }
        Transport::File { chemin } => e.push(format!("lit:fichier:{chemin}")),
        Transport::Wasm { module, hotes, entetes } => {
            e.push(format!("boite:{module}"));
            noter_requete(&mut e, "transport", "", None, entetes, m);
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
        // Son corps aussi est ce que la personne approuve : un corps qui change est une capacité qui change.
        let contenu = c.corps.as_ref().map(|corps| format!(" sha256:{}", json::empreinte(corps))).unwrap_or_default();
        e.push(format!("commande:{} {} {}{contenu}", c.id, c.methode.as_str(), c.url));
        // Le texte du bouton aussi : « Portail » devenu « Lampe du salon » ouvrirait le portail avec un accord inchangé.
        e.push(format!("libelle:{} {}", c.id, c.libelle));
        noter_requete(&mut e, &format!("commande:{}", c.id), &c.url, c.corps.as_ref(), &c.entetes, m);
        for (nom, p) in &c.parametres {
            let [min, max, pas] = [p.min(), p.max(), p.pas()].map(ecrire_nombre);
            e.push(format!("borne:{}:{nom} {} {min} {max} {pas}", c.id, p.type_.as_str()));
        }
        // Une famille de plus, sur une commande déjà approuvée, est un pouvoir de plus : chacune est une capacité.
        for d in &c.domaines {
            e.push(format!("pilote:{}:{}", c.id, d.as_str()));
        }
    }
    // Une lecture part sans toucher : son adresse ET son contenu sont ce que la personne approuve.
    for l in &m.lectures {
        let contenu = l.empreinte_du_corps().map(|h| format!(" sha256:{h}")).unwrap_or_default();
        e.push(format!("lecture:{} {} {}{contenu}", l.id, l.methode.as_str(), l.url));
        noter_requete(&mut e, &format!("lecture:{}", l.id), &l.url, None, &l.entetes, m);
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

/// Ce qu'une requête envoie sans que son adresse ni son corps ne le disent : le DÉFAUT de chaque réglage qu'elle cite (un champ
/// laissé vide suit celui du manifeste du jour : `light.salon` devenu `switch.portail` ouvrirait le portail) et chacun de ses
/// en-têtes, tel que le manifeste l'écrit (un jeton y est cité par son nom, sa valeur n'y est pas).
fn noter_requete(
    e: &mut Vec<String>,
    qui: &str,
    url: &str,
    corps: Option<&Value>,
    entetes: &BTreeMap<String, String>,
    m: &Manifeste,
) {
    for r in &m.reglages {
        let Some(defaut) = &r.defaut else { continue };
        let gabarit = format!("{PREFIXE_JETON}{}}}", r.cle);
        if url.contains(&gabarit)
            || corps.is_some_and(|c| cite(c, &gabarit))
            || entetes.values().any(|v| v.contains(&gabarit))
        {
            let valeur = defaut.as_f64().map_or_else(|| json::canonique(defaut), ecrire_nombre);
            e.push(format!("defaut:{} {valeur}", r.cle));
        }
    }
    for (nom, valeur) in entetes {
        e.push(format!("entete:{qui} {nom}: {valeur}"));
    }
}

/// Un nombre en chiffres, sans exposant : les deux langages n'écrivent pas un petit ou un très grand nombre pareil.
#[allow(clippy::cast_possible_truncation, reason = "borné à 10^15 juste avant")]
fn ecrire_nombre(n: f64) -> String {
    if n.fract() == 0.0 && n.abs() < 1e15 { (n as i64).to_string() } else { format!("{n}") }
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
