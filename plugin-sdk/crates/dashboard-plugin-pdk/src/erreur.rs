//! Ce qu'un plugin dit quand il ne peut pas rendre : les trois genres du contrat (`erreur` du WIT). Le Dashboard en fait
//! la phrase de la carte (« Le plugin dit que ses réglages ne vont pas : « … » ») ; le texte est borné par la boîte.

use crate::http::EchecLecture;
use crate::liaisons::dashboard::plugin::types::Erreur as ErreurContrat;

/// Pourquoi le rendu n'a pas de réponse. Le texte est lu par la personne : une phrase, jamais un jeton ni une donnée
/// privée.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Erreur {
    /// La configuration de l'exemplaire ne convient pas (un réglage vide, une valeur hors de ce que le plugin sait lire).
    Configuration(String),
    /// Le service interrogé a mal répondu, ou n'a pas répondu.
    Service(String),
    /// Autre chose : une défaillance du plugin lui-même.
    Interne(String),
}

impl Erreur {
    /// Le genre du contrat, pour l'export.
    pub(crate) fn vers_contrat(self) -> ErreurContrat {
        match self {
            Erreur::Configuration(t) => ErreurContrat::Configuration(t),
            Erreur::Service(t) => ErreurContrat::Service(t),
            Erreur::Interne(t) => ErreurContrat::Interne(t),
        }
    }
}

/// Une lecture qui n'a pas abouti est une faute du SERVICE (ou du chemin vers lui) : `?` sur [`crate::http::get`] la
/// rend telle quelle, avec la phrase de la boîte.
impl From<EchecLecture> for Erreur {
    fn from(e: EchecLecture) -> Self {
        Erreur::Service(e.phrase())
    }
}

impl std::fmt::Display for Erreur {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Erreur::Configuration(t) => write!(f, "configuration : {t}"),
            Erreur::Service(t) => write!(f, "service : {t}"),
            Erreur::Interne(t) => write!(f, "interne : {t}"),
        }
    }
}

impl std::error::Error for Erreur {}
