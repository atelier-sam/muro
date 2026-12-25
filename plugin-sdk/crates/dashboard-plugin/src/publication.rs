//! Ce qu'une fiche de la bibliothèque dit de plus que le manifeste (index 2) : sa présentation en deux langues, sa réponse
//! d'exemple, le résultat des contrôles ; et les RETRAITS, les versions que l'app doit arrêter. Mêmes règles que l'hôte
//! Swift (`PublicationCatalogue`), prouvées par les mêmes vecteurs (`vecteurs/catalogue.json`, `vecteurs/liens.json`).
//!
//! Un texte n'est jamais réparé ici : signé, il est montré tel quel sur le site et dans l'app. Trop long, ou écrit avec de
//! quoi mettre en forme, il est refusé.

use std::collections::BTreeSet;

use serde_json::{Map, Value};

use crate::accesseurs::{chaine, entier, objet, tableau};
use crate::catalogue::{CodeCatalogue, ErreurCatalogue, champs_connus};
use crate::contrat::Forme;
use crate::manifeste::{Manifeste, id_valide};
use crate::reponse::{Donnees, Reponse};
use crate::semver::VersionSemVer;
use crate::texte::assainir_ligne;

/// Scalaires d'un nom, par langue : ce qui tient sur une carte de la bibliothèque sans couper un mot.
pub const NOM_MAX: usize = 30;
/// Scalaires d'une description, par langue.
pub const DESCRIPTION_MAX: usize = 80;
/// Scalaires de la ligne de nouveautés, par langue.
pub const NOUVEAUTES_MAX: usize = 120;
/// Caractères d'un compte GitHub.
pub const COMPTE_MAX: usize = 39;
/// Scalaires d'un mot clé.
pub const MOT_CLE_MAX: usize = 24;
/// Mots clés au moins, par langue.
pub const MOTS_CLES_MIN: usize = 3;
/// Mots clés au plus, par langue.
pub const MOTS_CLES_MAX: usize = 6;
/// Scalaires de la raison d'un retrait, par langue.
pub const RAISON_MAX: usize = 280;
/// Retraits au plus.
pub const RETRAITS_MAX: usize = 1000;
/// Versions nommées par un retrait, au plus.
pub const VERSIONS_MAX: usize = 100;
/// Empreintes portées par un retrait, au plus. Bien plus que de versions nommées : « toutes » porte chaque module connu du plugin.
pub const MODULES_MAX: usize = 1000;
/// Le début d'un lien vers une fiche ; suivi de l'identifiant, et de rien d'autre.
pub const LIEN: &str = "muro://plugin/";

/// Un texte dans les deux langues de l'app, toutes deux obligatoires.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Textes {
    /// En français.
    pub fr: String,
    /// En anglais.
    pub en: String,
}

impl Textes {
    fn lire(v: Option<&Value>, max: usize) -> Option<Self> {
        let o = deux_langues(v)?;
        let texte = |cle: &str| chaine(o.get(cle)).filter(|s| texte_simple(s, max)).map(str::to_owned);
        Some(Self { fr: texte("fr")?, en: texte("en")? })
    }

    fn en_json(&self) -> Value {
        serde_json::json!({ "fr": self.fr, "en": self.en })
    }
}

/// Les mots clés, dans les deux langues.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MotsCles {
    /// En français.
    pub fr: Vec<String>,
    /// En anglais.
    pub en: Vec<String>,
}

impl MotsCles {
    fn lire(v: Option<&Value>) -> Option<Self> {
        let o = deux_langues(v)?;
        let liste = |cle: &str| -> Option<Vec<String>> {
            let brute = tableau(o.get(cle)).filter(|l| (MOTS_CLES_MIN..=MOTS_CLES_MAX).contains(&l.len()))?;
            let mots: Option<Vec<String>> = brute
                .iter()
                .map(|m| chaine(Some(m)).filter(|s| texte_simple(s, MOT_CLE_MAX)).map(str::to_owned))
                .collect();
            mots.filter(|m| m.iter().collect::<BTreeSet<_>>().len() == m.len())
        };
        Some(Self { fr: liste("fr")?, en: liste("en")? })
    }
}

/// Ce qu'une fiche apporte à Muro. Liste fermée : l'app IGNORE une fiche d'un type qu'elle ne lit pas (la bibliothèque peut en
/// ouvrir un nouveau sans changer d'index), la publication la refuse.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[allow(missing_docs)]
pub enum TypePublie {
    Carte,
    Connecteur,
    Theme,
    PresentationMusique,
    SourceMusique,
}

impl TypePublie {
    /// Tous.
    pub const TOUS: [Self; 5] =
        [Self::Carte, Self::Connecteur, Self::Theme, Self::PresentationMusique, Self::SourceMusique];

    /// L'écriture stable.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Carte => "carte",
            Self::Connecteur => "connecteur",
            Self::Theme => "theme",
            Self::PresentationMusique => "presentation_musique",
            Self::SourceMusique => "source_musique",
        }
    }

    /// Se publie-t-il déjà ? Les deux ouverts sont des modules WebAssembly.
    #[must_use]
    pub const fn ouvert(self) -> bool {
        matches!(self, Self::Carte | Self::SourceMusique)
    }

    /// Le type qu'une fiche écrit, s'il est de la liste.
    #[must_use]
    pub fn lire(v: Option<&Value>) -> Option<Self> {
        let s = chaine(v)?;
        Self::TOUS.into_iter().find(|t| t.as_str() == s)
    }

    /// Le type que ce manifeste a, parmi les ouverts : une source de musique remplit le point de la musique, une carte non.
    #[must_use]
    pub fn du_manifeste(m: &Manifeste) -> Self {
        if m.points.remplit.iter().any(|p| p == "musique.source@1") { Self::SourceMusique } else { Self::Carte }
    }
}

/// La liste fermée des rayons de la bibliothèque.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[allow(missing_docs)]
pub enum Categorie {
    Maison,
    Musique,
    Infos,
    Mac,
    Travail,
    Autre,
}

impl Categorie {
    /// Toutes, dans l'ordre où elles se montrent.
    pub const TOUTES: [Self; 6] = [Self::Maison, Self::Musique, Self::Infos, Self::Mac, Self::Travail, Self::Autre];

    /// L'écriture stable.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Maison => "maison",
            Self::Musique => "musique",
            Self::Infos => "infos",
            Self::Mac => "mac",
            Self::Travail => "travail",
            Self::Autre => "autre",
        }
    }

    fn lire(v: Option<&Value>) -> Option<Self> {
        let s = chaine(v)?;
        Self::TOUTES.into_iter().find(|c| c.as_str() == s)
    }
}

/// Le résultat des contrôles d'une version, tel qu'il se montre sur sa fiche.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Controles {
    /// Le module reconstruit depuis le code, au commit de la fiche, a la même empreinte.
    pub reconstruit: bool,
    /// Le nombre de failles connues dans ses dépendances.
    pub failles: i64,
    /// Une personne a relu cette version.
    pub relu: bool,
}

impl Controles {
    fn lire(v: Option<&Value>) -> Option<Self> {
        let o = objet(v)?;
        if champs_connus(o, &["reconstruit", "failles", "relu"], "controles").is_err() {
            return None;
        }
        Some(Self {
            reconstruit: o.get("reconstruit")?.as_bool()?,
            failles: entier(o.get("failles")).filter(|&n| n >= 0)?,
            relu: o.get("relu")?.as_bool()?,
        })
    }
}

/// Ce que l'AUTEUR écrit pour la bibliothèque, à côté de son manifeste.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Presentation {
    /// Son nom, tel que l'app le montre, avant et après l'installation. Ce sont exactement ceux du manifeste (`nom`, et
    /// `nom_traduit` s'il change d'une langue à l'autre) : aucun des deux ne change sans changer le module.
    pub nom: Textes,
    /// Ce que la carte montre, en une phrase.
    pub description: Textes,
    /// Les mots par lesquels on la cherche.
    pub mots_cles: MotsCles,
    /// Son rayon.
    pub categorie: Categorie,
    /// Ce que cette version apporte, en une ligne.
    pub nouveautes: Textes,
    /// Une réponse du plugin (objet JSON), valable pour son manifeste et assez pleine pour chacune de ses tailles : le site
    /// et l'app en dessinent la vraie carte. Aucune image de l'auteur n'est acceptée.
    pub exemple: Map<String, Value>,
}

impl Presentation {
    /// Lit `nom`, `description`, `mots_cles`, `categorie`, `nouveautes` et `exemple` d'un objet, pour le plugin de ce
    /// manifeste.
    ///
    /// # Errors
    /// Le premier refus, dans cet ordre.
    pub fn lire(o: &Map<String, Value>, manifeste: &Manifeste) -> Result<Self, ErreurCatalogue> {
        let refus = |code| ErreurCatalogue { code, detail: Some(manifeste.id.clone()) };
        // Le caractère fautif se nomme d'abord : à l'œil, l'auteur ne le trouverait pas.
        let noms = deux_langues(o.get("nom"));
        if let Some(c) =
            ["fr", "en"].iter().find_map(|l| chaine(noms.and_then(|n| n.get(*l))).and_then(caractere_refuse))
        {
            return Err(ErreurCatalogue {
                code: CodeCatalogue::NomInvalide,
                detail: Some(format!("{} : {}", manifeste.id, nommer(c))),
            });
        }
        let nom = Textes::lire(o.get("nom"), NOM_MAX)
            .filter(|n| noms_du_manifeste(n, manifeste))
            .ok_or_else(|| refus(CodeCatalogue::NomInvalide))?;
        let description = Textes::lire(o.get("description"), DESCRIPTION_MAX)
            .filter(|d| une_phrase(&d.fr) && une_phrase(&d.en))
            .ok_or_else(|| refus(CodeCatalogue::DescriptionInvalide))?;
        let mots_cles = MotsCles::lire(o.get("mots_cles")).ok_or_else(|| refus(CodeCatalogue::MotsClesInvalides))?;
        let categorie = Categorie::lire(o.get("categorie")).ok_or_else(|| refus(CodeCatalogue::CategorieInvalide))?;
        let nouveautes = Textes::lire(o.get("nouveautes"), NOUVEAUTES_MAX)
            .ok_or_else(|| refus(CodeCatalogue::NouveautesInvalides))?;
        let exemple = objet(o.get("exemple")).ok_or_else(|| refus(CodeCatalogue::ExempleInvalide))?;
        let reponse = Reponse::depuis_objet(exemple, manifeste).map_err(|e| ErreurCatalogue {
            code: CodeCatalogue::ExempleInvalide,
            detail: Some(format!("{} : {}", manifeste.id, e.code.as_str())),
        })?;
        if reponse.musique.as_ref().and_then(|m| m.lecture.as_ref()).is_some_and(|l| l.pochette.is_some()) {
            return Err(ErreurCatalogue {
                code: CodeCatalogue::ExempleInvalide,
                detail: Some(format!("{} : pochette", manifeste.id)),
            });
        }
        // Le mur écarte une pièce mal écrite de la grande carte, ou la carte entière ; un exemple, lui, est écrit pour être montré.
        if reponse.carte.as_ref().is_none_or(|c| !c.ecartees.is_empty())
            && (exemple.contains_key("carte") || exemple.contains_key("card"))
        {
            return Err(ErreurCatalogue {
                code: CodeCatalogue::ExempleInvalide,
                detail: Some(format!("{} : carte", manifeste.id)),
            });
        }
        if let Some((forme, champ)) = manifeste.formes.iter().find_map(|&f| manque(&reponse.donnees, f).map(|c| (f, c)))
        {
            return Err(ErreurCatalogue {
                code: CodeCatalogue::ExempleIncomplet,
                detail: Some(format!("{} : {} : {champ}", manifeste.id, forme.as_str())),
            });
        }
        Ok(Self { nom, description, mots_cles, categorie, nouveautes, exemple: exemple.clone() })
    }

    pub(crate) fn ecrire(&self, m: &mut Map<String, Value>) {
        m.insert("nom".into(), self.nom.en_json());
        m.insert("nouveautes".into(), self.nouveautes.en_json());
        m.insert("description".into(), self.description.en_json());
        m.insert("mots_cles".into(), serde_json::json!({ "fr": self.mots_cles.fr, "en": self.mots_cles.en }));
        m.insert("categorie".into(), Value::from(self.categorie.as_str()));
        m.insert("exemple".into(), Value::Object(self.exemple.clone()));
    }
}

/// Ce qui manque à ces données pour remplir cette taille : un champ que la carte y montre, ou des lignes. Une carte à moitié
/// vide dans la bibliothèque ne dit pas ce que le plugin sait faire.
#[must_use]
pub fn manque(d: &Donnees, forme: Forme) -> Option<&'static str> {
    let haute = matches!(forme, Forme::Tall | Forme::Large | Forme::Full);
    if forme == Forme::Small {
        return None;
    }
    match d {
        Donnees::Stat(s) if s.libelle.is_none() => Some("libelle"),
        Donnees::Stat(s) if forme != Forme::Medium && s.detail.is_none() => Some("detail"),
        Donnees::Gauge(g) if g.libelle.is_none() => Some("libelle"),
        Donnees::Gauge(g) if haute && g.texte.is_none() => Some("texte"),
        Donnees::Status(s) if s.message.is_none() => Some("message"),
        Donnees::Text(t) if haute && t.titre.is_none() => Some("titre"),
        Donnees::List(l) => {
            let (min, dit) = match forme {
                Forme::Small | Forme::Medium => (3, "3 lignes"),
                Forme::Wide => (4, "4 lignes"),
                Forme::Tall | Forme::Large => (6, "6 lignes"),
                Forme::Full => (8, "8 lignes"),
            };
            (l.lignes.len() < min).then_some(dit)
        }
        _ => None,
    }
}

/// Un compte GitHub : lettres, chiffres et traits d'union simples, jamais au bord.
#[must_use]
pub fn compte_github(s: &str) -> bool {
    s.len() <= COMPTE_MAX && s.split('-').all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_alphanumeric()))
}

/// Les deux noms de la fiche sont exactement les deux du manifeste, dans un ordre ou dans l'autre (`nom` peut être l'anglais). Un
/// `nom_traduit` que la fiche n'emploie pas ne serait vu par aucun contrôle.
fn noms_du_manifeste(n: &Textes, m: &Manifeste) -> bool {
    let traduit = m.nom_traduit.as_ref().unwrap_or(&m.nom);
    (n.fr == m.nom && n.en == *traduit) || (n.en == m.nom && n.fr == *traduit)
}

/// La ponctuation qu'un nom publié peut porter, espaces compris (les deux insécables du français aussi).
const PONCTUATION_DU_NOM: &str = " \u{A0}\u{202F}!\"$%&'()+,-./:;=?@«»‘’“”–—…·°€";

/// Le premier caractère qu'un nom publié ne peut pas porter. Permis : lettres latines, accents compris, chiffres, ponctuation
/// courante. Une liste de ce qui est permis : un « А » cyrillique, une lettre de travers ou un caractère invisible se lisent comme
/// un autre nom, à la relecture aussi. Même liste que l'hôte (`PublicationCatalogue.caractereRefuse`).
#[must_use]
pub fn caractere_refuse(s: &str) -> Option<char> {
    s.chars().find(|&c| {
        !(c.is_ascii_alphanumeric()
            || matches!(c,
                '\u{C0}'..='\u{D6}' | '\u{D8}'..='\u{F6}' | '\u{F8}'..='\u{17F}' | '\u{1A0}'..='\u{1A1}' | '\u{1AF}'..='\u{1B0}'
                | '\u{218}'..='\u{21B}' | '\u{1E00}'..='\u{1EFF}')
            || PONCTUATION_DU_NOM.contains(c))
    })
}

/// « А » (U+0410) ; le code seul pour un caractère qui ne se voit pas, ou qui dérangerait la ligne.
fn nommer(c: char) -> String {
    let code = format!("U+{:04X}", u32::from(c));
    if c.is_alphanumeric() || c.is_ascii_graphic() { format!("« {c} » ({code})") } else { code }
}

/// Une seule phrase : rien ne suit un point final.
fn une_phrase(s: &str) -> bool {
    ![". ", "! ", "? ", "… "].iter().any(|fin| s.contains(fin))
}

/// Le type d'une fiche à publier : de la liste, et ouvert.
///
/// # Errors
/// `type_invalide`, ou `type_ferme` pour un type prévu qui ne se publie pas encore.
pub fn type_publiable(o: &Map<String, Value>, id: &str) -> Result<TypePublie, ErreurCatalogue> {
    let refus = |code, detail: String| ErreurCatalogue { code, detail: Some(detail) };
    let t = TypePublie::lire(o.get("type")).ok_or_else(|| refus(CodeCatalogue::TypeInvalide, id.to_owned()))?;
    if t.ouvert() { Ok(t) } else { Err(refus(CodeCatalogue::TypeFerme, format!("{id} : {}", t.as_str()))) }
}

/// Lit les contrôles d'une fiche.
pub(crate) fn lire_controles(o: &Map<String, Value>, id: &str) -> Result<Controles, ErreurCatalogue> {
    Controles::lire(o.get("controles"))
        .ok_or_else(|| ErreurCatalogue { code: CodeCatalogue::ControlesInvalides, detail: Some(id.to_owned()) })
}

/// Lit un instant (secondes depuis 1970), jamais après `genere` : l'index ne parle pas du futur.
pub(crate) fn lire_date(v: Option<&Value>, genere: i64) -> Option<i64> {
    entier(v).filter(|&n| n > 0 && n <= genere)
}

// MARK: Retraits

/// Les versions qu'un retrait vise.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum VersionsRetirees {
    /// Toutes, passées et à venir.
    Toutes,
    /// Celles-ci, comparées mot pour mot.
    Liste(Vec<String>),
}

/// Des versions que l'app arrête, avec la raison qu'elle dit à la personne.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Retrait {
    /// Le plugin.
    pub id: String,
    /// Ses versions.
    pub versions: VersionsRetirees,
    /// Les SHA-256 des modules arrêtés. Le nom et la version d'un dossier se changent à la main ; l'empreinte du fichier, non.
    pub modules: Vec<String>,
    /// Une version visée au moins n'a pas d'empreinte connue, et la personne l'a retirée quand même. Sans ce champ, une liste
    /// vide est un oubli, et l'index est refusé.
    pub modules_inconnus: bool,
    /// Pourquoi.
    pub raison: Textes,
    /// L'instant du retrait.
    pub le: i64,
}

impl Retrait {
    /// Ce retrait vise-t-il cette version ?
    #[must_use]
    pub fn vise(&self, id: &str, version: &str) -> bool {
        self.id == id
            && match &self.versions {
                VersionsRetirees::Toutes => true,
                VersionsRetirees::Liste(l) => l.iter().any(|v| v == version),
            }
    }

    /// Ce retrait arrête-t-il ce module, quels que soient son nom et sa version ?
    #[must_use]
    pub fn arrete_module(&self, sha256: &str) -> bool {
        self.modules.iter().any(|m| m == sha256)
    }

    fn lire(v: &Value, i: usize, genere: i64) -> Result<Self, ErreurCatalogue> {
        let refus = |detail: String| ErreurCatalogue { code: CodeCatalogue::RetraitInvalide, detail: Some(detail) };
        let o = v.as_object().ok_or_else(|| refus(format!("retrait {i}")))?;
        champs_connus(o, &["id", "versions", "modules", "modules_inconnus", "raison", "le"], &format!("retrait {i}"))?;
        let id = chaine(o.get("id"))
            .filter(|s| id_valide(s))
            .ok_or_else(|| ErreurCatalogue { code: CodeCatalogue::IdInvalide, detail: Some(format!("retrait {i}")) })?;
        let versions = match o.get("versions") {
            Some(Value::String(s)) if s == "toutes" => VersionsRetirees::Toutes,
            Some(Value::Array(l)) if (1..=VERSIONS_MAX).contains(&l.len()) => {
                let lues: Option<Vec<String>> = l
                    .iter()
                    .map(|v| chaine(Some(v)).filter(|s| VersionSemVer::lire(s).is_ok()).map(str::to_owned))
                    .collect();
                VersionsRetirees::Liste(lues.ok_or_else(|| refus(format!("{id} : versions")))?)
            }
            _ => return Err(refus(format!("{id} : versions"))),
        };
        // Une seule écriture : vrai, ou absent.
        let modules_inconnus = match o.get("modules_inconnus") {
            None => false,
            Some(Value::Bool(true)) => true,
            Some(_) => return Err(refus(format!("{id} : modules_inconnus"))),
        };
        let modules = lire_modules(o.get("modules"))
            .filter(|m| !m.is_empty() || modules_inconnus)
            .ok_or_else(|| refus(format!("{id} : modules")))?;
        let raison = Textes::lire(o.get("raison"), RAISON_MAX).ok_or_else(|| refus(format!("{id} : raison")))?;
        let le = lire_date(o.get("le"), genere).ok_or_else(|| refus(format!("{id} : le")))?;
        Ok(Self { id: id.to_owned(), versions, modules, modules_inconnus, raison, le })
    }

    /// Le retrait tel que l'index le porte.
    #[must_use]
    pub fn en_json(&self) -> Value {
        let versions = match &self.versions {
            VersionsRetirees::Toutes => Value::from("toutes"),
            VersionsRetirees::Liste(l) => Value::from(l.clone()),
        };
        let mut o = Map::new();
        o.insert("id".into(), Value::from(self.id.as_str()));
        o.insert("versions".into(), versions);
        o.insert("modules".into(), Value::from(self.modules.clone()));
        if self.modules_inconnus {
            o.insert("modules_inconnus".into(), Value::Bool(true));
        }
        o.insert("raison".into(), self.raison.en_json());
        o.insert("le".into(), Value::from(self.le));
        Value::Object(o)
    }
}

/// L'empreinte d'un module : 64 caractères hexadécimaux minuscules.
#[must_use]
pub fn empreinte_valide(s: &str) -> bool {
    s.len() == 64 && s.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

/// La liste des empreintes d'un retrait, chacune une seule fois.
fn lire_modules(v: Option<&Value>) -> Option<Vec<String>> {
    let l = tableau(v).filter(|l| l.len() <= MODULES_MAX)?;
    let lus: Vec<String> =
        l.iter().map(|m| chaine(Some(m)).filter(|s| empreinte_valide(s)).map(str::to_owned)).collect::<Option<_>>()?;
    (lus.iter().collect::<BTreeSet<_>>().len() == lus.len()).then_some(lus)
}

/// Lit la liste des retraits d'un index. Le champ est obligatoire, même vide : un index ne peut pas l'oublier en silence.
/// Une version n'est visée qu'une fois, sinon la raison dite dépendrait de l'ordre.
///
/// # Errors
/// Le premier refus.
pub fn lire_retraits(v: Option<&Value>, genere: i64) -> Result<Vec<Retrait>, ErreurCatalogue> {
    let liste = tableau(v)
        .filter(|l| l.len() <= RETRAITS_MAX)
        .ok_or(ErreurCatalogue { code: CodeCatalogue::RetraitsInvalides, detail: None })?;
    let mut retraits: Vec<Retrait> = Vec::with_capacity(liste.len());
    for (i, brut) in liste.iter().enumerate() {
        let r = Retrait::lire(brut, i, genere)?;
        let en_double = match &r.versions {
            VersionsRetirees::Toutes => retraits.iter().any(|a| a.id == r.id),
            VersionsRetirees::Liste(l) => {
                l.iter().any(|v| retraits.iter().any(|a| a.vise(&r.id, v)))
                    || l.iter().collect::<BTreeSet<_>>().len() != l.len()
            }
        };
        if en_double {
            return Err(ErreurCatalogue { code: CodeCatalogue::RetraitEnDouble, detail: Some(r.id) });
        }
        retraits.push(r);
    }
    Ok(retraits)
}

// MARK: Lien

/// Le lien qui ouvre la fiche d'un plugin dans l'app.
#[must_use]
pub fn lien(id: &str) -> String {
    format!("{LIEN}{id}")
}

/// L'identifiant que porte un lien : exactement `muro://plugin/<id>`, sans rien avant, après, ni échappement.
#[must_use]
pub fn id_du_lien(s: &str) -> Option<&str> {
    s.strip_prefix(LIEN).filter(|id| id_valide(id))
}

// MARK: Texte

/// Un texte nu : non vide, tel que l'assainissement le laisserait, dans sa borne, sans signe de mise en forme (HTML,
/// Markdown) ni adresse.
#[must_use]
pub fn texte_simple(s: &str, max: usize) -> bool {
    const INTERDITS: &[char] = &['<', '>', '`', '*', '_', '[', ']', '{', '}', '\\', '|', '~', '#'];
    !s.is_empty() && !s.contains(INTERDITS) && !s.contains("://") && assainir_ligne(s, max) == s
}

fn deux_langues(v: Option<&Value>) -> Option<&Map<String, Value>> {
    objet(v).filter(|o| champs_connus(o, &["fr", "en"], "langues").is_ok())
}
