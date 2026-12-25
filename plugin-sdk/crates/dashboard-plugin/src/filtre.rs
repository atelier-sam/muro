//! Une réponse de plugin peut DEMANDER d'ouvrir une adresse ou une application ; elle ne peut jamais l'obtenir
//! d'elle-même. Une action n'est ouverte que si, ensemble :
//!
//!  1. le plugin est APPROUVÉ (l'état d'approbation est celui du Dashboard, il n'existe pas ici) ;
//!  2. le MANIFESTE — dont l'empreinte a été approuvée — la déclare : le type, le schéma et le site pour une
//!     adresse, l'identifiant de paquet pour une application ;
//!  3. l'adresse est lue sans ambiguïté : l'analyseur étroit de `adresse` ET le système qui ouvrira vraiment
//!     doivent s'accorder. Cette dernière vérification (`url_ambigue`) est celle du Dashboard.
//!
//! `file:` est refusé quel que soit le manifeste : il ouvrirait n'importe quel fichier du Mac. Fonction PURE,
//! partagée avec l'hôte par `vecteurs/filtre-actions.json` (mêmes codes de refus). Aucun port n'est déclaré dans
//! un manifeste : le site est l'unité de confiance.

use crate::adresse;
use crate::commande::Commande;
use crate::manifeste::ActionAutorisee;
use crate::point::{MUSIQUE_SOURCE, Points};
use crate::reponse::{ActionDemandee, GesteMusique};
use crate::texte::{self, extrait};

/// Pourquoi une action est refusée. Les codes sont stables, partagés avec l'hôte.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum CodeRefus {
    /// `file:`, `javascript:`… : jamais, quel que soit le manifeste.
    SchemaInterdit,
    /// L'adresse n'est pas lisible sans ambiguïté.
    UrlInvalide,
    /// Le manifeste ne déclare aucune action de ce genre.
    ActionNonDeclaree,
    /// Le manifeste ne permet pas ce schéma.
    SchemaHorsManifeste,
    /// Le manifeste ne permet pas ce site.
    HoteHorsManifeste,
    /// L'identifiant d'application n'est pas valable.
    AppInvalide,
    /// Le manifeste ne permet pas cette application.
    AppHorsManifeste,
    /// Le manifeste ne déclare aucune commande de cet identifiant.
    CommandeHorsManifeste,
    /// La commande pilote l'élément touché, et un simple bouton n'en montre aucun.
    CommandeSurElement,
}

impl CodeRefus {
    /// Le code stable, tel qu'il est écrit dans les vecteurs d'or.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            CodeRefus::SchemaInterdit => "schema_interdit",
            CodeRefus::UrlInvalide => "url_invalide",
            CodeRefus::ActionNonDeclaree => "action_non_declaree",
            CodeRefus::SchemaHorsManifeste => "schema_hors_manifeste",
            CodeRefus::HoteHorsManifeste => "hote_hors_manifeste",
            CodeRefus::AppInvalide => "app_invalide",
            CodeRefus::AppHorsManifeste => "app_hors_manifeste",
            CodeRefus::CommandeHorsManifeste => "commande_hors_manifeste",
            CodeRefus::CommandeSurElement => "commande_sur_element",
        }
    }
}

/// Un refus du filtre : un code et ce que le plugin a écrit d'en cause.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Refus {
    /// Le code stable.
    pub code: CodeRefus,
    /// Un morceau de ce que le plugin a écrit, borné et sans retour à la ligne.
    pub detail: Option<String>,
}

impl Refus {
    fn nouveau(code: CodeRefus, detail: Option<String>) -> Self {
        Self { code, detail }
    }

    /// La phrase dite à la personne.
    #[must_use]
    pub fn phrase(&self) -> String {
        let d = self.detail.as_ref().map(|d| format!(" (« {d} »)")).unwrap_or_default();
        match self.code {
            CodeRefus::SchemaInterdit => format!("Ce type d'adresse n'est jamais ouvert par un plugin{d}."),
            CodeRefus::UrlInvalide => format!("L'adresse demandée n'est pas lisible sans ambiguïté{d}."),
            CodeRefus::ActionNonDeclaree => "Le manifeste du plugin ne déclare pas ce genre d'action.".to_owned(),
            CodeRefus::SchemaHorsManifeste => format!("Le manifeste du plugin n'autorise pas ce type d'adresse{d}."),
            CodeRefus::HoteHorsManifeste => format!("Le manifeste du plugin n'autorise pas ce site{d}."),
            CodeRefus::AppInvalide => format!("L'identifiant d'application demandé n'est pas valable{d}."),
            CodeRefus::AppHorsManifeste => format!("Le manifeste du plugin n'autorise pas cette application{d}."),
            CodeRefus::CommandeHorsManifeste => format!("Le manifeste du plugin ne déclare pas cette commande{d}."),
            CodeRefus::CommandeSurElement => {
                format!("Cette commande pilote l'appareil touché, et ce bouton n'en montre aucun{d}.")
            }
        }
    }
}

impl std::fmt::Display for Refus {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}", self.phrase())
    }
}

impl std::error::Error for Refus {}

/// Ce que l'hôte peut ouvrir, une fois le filtre passé.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Ouverture {
    /// Une adresse.
    Url(String),
    /// Une application, par identifiant de paquet.
    App(String),
    /// Une commande du manifeste, par identifiant : l'hôte l'exécute au toucher.
    Commande(String),
    /// Un geste à la musique en cours : l'hôte le passe à la source choisie, au toucher.
    Musique(GesteMusique),
}

/// Le filtre, sans l'état d'approbation : la partie partagée avec l'hôte. `commandes` est le champ du même nom du
/// manifeste : une commande n'est accordée que si le manifeste la déclare. `points` aussi : un geste de musique n'est
/// accordé que si le manifeste COMMANDE `musique.source@1` (lire ne suffit pas).
///
/// # Errors
/// Le premier refus, avec son code stable.
pub fn evaluer(
    action: &ActionDemandee,
    autorisees: &[ActionAutorisee],
    commandes: &[Commande],
    points: &Points,
) -> Result<Ouverture, Refus> {
    match action {
        ActionDemandee::Url { url, .. } => evaluer_url(url, autorisees).map(Ouverture::Url),
        ActionDemandee::App { id, .. } => evaluer_app(id, autorisees).map(Ouverture::App),
        ActionDemandee::Commande { id } => evaluer_commande(id, commandes).map(Ouverture::Commande),
        ActionDemandee::Musique { geste } => {
            if points.commande(MUSIQUE_SOURCE) {
                Ok(Ouverture::Musique(*geste))
            } else {
                Err(Refus::nouveau(CodeRefus::ActionNonDeclaree, None))
            }
        }
    }
}

fn evaluer_commande(id: &str, commandes: &[Commande]) -> Result<String, Refus> {
    if commandes.is_empty() {
        return Err(Refus::nouveau(CodeRefus::ActionNonDeclaree, None));
    }
    let Some(commande) = commandes.iter().find(|c| c.id == id) else {
        return Err(Refus::nouveau(CodeRefus::CommandeHorsManifeste, Some(extrait(id, 60))));
    };
    // Un bouton d'action n'est pas un élément affiché : il n'a pas d'entité à envoyer. Seuls les éléments riches
    // pilotent (`riche::resoudre`).
    if commande.sur_element() {
        return Err(Refus::nouveau(CodeRefus::CommandeSurElement, Some(extrait(id, 60))));
    }
    Ok(id.to_owned())
}

fn evaluer_url(brut: &str, autorisees: &[ActionAutorisee]) -> Result<String, Refus> {
    // 1. `file:` & co. d'abord, sur le schéma APPARENT : « file:///etc/hosts » n'a pas de site, l'analyseur étroit
    //    le refuserait pour une autre raison, et la phrase serait trompeuse.
    if let Some(apparent) = schema_apparent(brut)
        && adresse::SCHEMAS_INTERDITS.contains(&apparent.as_str())
    {
        return Err(Refus::nouveau(CodeRefus::SchemaInterdit, Some(apparent)));
    }
    let Some(a) = adresse::analyser(brut) else {
        return Err(Refus::nouveau(CodeRefus::UrlInvalide, Some(texte::assainir_ligne(brut, 60))));
    };
    // 2. Le manifeste : au moins une déclaration d'adresses, dont une avec ce schéma, et parmi celles-là une avec
    //    ce site.
    let declarations: Vec<(&[String], &[String])> = autorisees
        .iter()
        .filter_map(|d| match d {
            ActionAutorisee::Url { schemas, hotes } => Some((schemas.as_slice(), hotes.as_slice())),
            ActionAutorisee::App { .. } => None,
        })
        .collect();
    if declarations.is_empty() {
        return Err(Refus::nouveau(CodeRefus::ActionNonDeclaree, None));
    }
    let meme_schema: Vec<&(&[String], &[String])> =
        declarations.iter().filter(|(s, _)| s.contains(&a.schema)).collect();
    if meme_schema.is_empty() {
        return Err(Refus::nouveau(CodeRefus::SchemaHorsManifeste, Some(a.schema)));
    }
    if !meme_schema.iter().any(|(_, hotes)| hotes.iter().any(|m| adresse::correspond(&a.hote, m))) {
        return Err(Refus::nouveau(CodeRefus::HoteHorsManifeste, Some(a.hote)));
    }
    Ok(brut.to_owned())
}

/// Le schéma écrit avant le premier « : », en minuscules ASCII, s'il a la forme d'un schéma.
fn schema_apparent(brut: &str) -> Option<String> {
    let (avant, _) = brut.split_once(':')?;
    let candidat = adresse::minuscules_ascii(avant);
    adresse::schema_valide(&candidat).then_some(candidat)
}

fn evaluer_app(id: &str, autorisees: &[ActionAutorisee]) -> Result<String, Refus> {
    if !adresse::identifiant_application_valide(id) {
        return Err(Refus::nouveau(CodeRefus::AppInvalide, Some(texte::assainir_ligne(id, 60))));
    }
    let declarations: Vec<&[String]> = autorisees
        .iter()
        .filter_map(|d| match d {
            ActionAutorisee::App { ids } => Some(ids.as_slice()),
            ActionAutorisee::Url { .. } => None,
        })
        .collect();
    if declarations.is_empty() {
        return Err(Refus::nouveau(CodeRefus::ActionNonDeclaree, None));
    }
    if !declarations.iter().any(|ids| ids.iter().any(|i| i == id)) {
        return Err(Refus::nouveau(CodeRefus::AppHorsManifeste, Some(extrait(id, 60))));
    }
    Ok(id.to_owned())
}
