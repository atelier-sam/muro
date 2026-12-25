//! Une commande sur l'ÉLÉMENT TOUCHÉ (contrat v2) : `{element.entite}` dans le corps, `domaines` dans la commande.
//!
//! Sans elle, une commande ne cite que des réglages : piloter vingt lampes demande vingt réglages et vingt commandes. Avec
//! elle, UNE commande pilote l'élément que la personne touche, et seulement s'il est d'une famille déclarée :
//!
//! ```json
//! {"id": "basculer", "libelle": "Basculer", "methode": "POST", "domaines": ["light", "switch"],
//!  "url": "{reglage.serveur.origine}/api/services/light/toggle", "corps": {"entity_id": "{element.entite}"}}
//! ```
//!
//! C'est la SEULE donnée venue d'une réponse qui entre dans une commande. Elle est donc tenue de tous les côtés :
//!
//! - dans le corps seulement, comme tout le texte d'une chaîne : jamais dans l'adresse ni un en-tête ;
//! - la commande déclare ses `domaines` (1 à 8, dans une liste FERMÉE), que la personne approuve ; un domaine de plus est
//!   une capacité de plus ;
//! - au toucher, l'hôte prend l'entité de l'élément AFFICHÉ, vérifie sa forme et son domaine ([`Domaine::de_l_entite`]),
//!   et n'envoie rien sinon.

use schemars::JsonSchema;
use serde::Serialize;
use serde_json::Value;

use crate::accesseurs::{chaine, tableau};
use crate::texte::extrait;

/// Le gabarit de l'entité de l'élément touché, dans le corps d'une commande.
pub const GABARIT_ELEMENT: &str = "{element.entite}";
/// Domaines permis dans une commande.
pub const MAX_DOMAINES: usize = 8;
/// Longueur d'une entité envoyée, en caractères.
pub const MAX_ENTITE_ENVOYEE: usize = 128;

macro_rules! domaines {
    ($($variante:ident => $nom:literal, $doc:literal);+ $(;)?) => {
        /// Une famille d'appareils qu'une commande peut piloter. Liste FERMÉE : ce sont les domaines de Home Assistant dont
        /// un geste a un sens sur un mur. Ni `automation`, ni `shell_command`, ni `homeassistant`, ni `alarm_control_panel`.
        #[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, JsonSchema)]
        pub enum Domaine {
            $(#[doc = $doc] #[serde(rename = $nom)] $variante,)+
        }

        impl Domaine {
            /// Tous, dans l'ordre du contrat.
            pub const TOUS: &'static [Domaine] = &[$(Domaine::$variante),+];

            /// L'écriture du contrat, celle de Home Assistant.
            #[must_use]
            pub const fn as_str(self) -> &'static str {
                match self { $(Domaine::$variante => $nom),+ }
            }
        }
    };
}

domaines! {
    Light => "light", "Les lampes.";
    Switch => "switch", "Les prises et interrupteurs.";
    InputBoolean => "input_boolean", "Les interrupteurs virtuels.";
    Cover => "cover", "Les volets, stores et portails.";
    Climate => "climate", "Les thermostats et climatisations.";
    Fan => "fan", "Les ventilateurs.";
    Lock => "lock", "Les serrures.";
    MediaPlayer => "media_player", "Les lecteurs multimédias.";
    Scene => "scene", "Les ambiances.";
    Script => "script", "Les scripts.";
    Vacuum => "vacuum", "Les aspirateurs.";
    InputSelect => "input_select", "Les listes de choix virtuelles.";
    Select => "select", "Les listes de choix.";
}

impl Domaine {
    /// Retrouve un domaine depuis son écriture exacte (casse comprise).
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<Domaine> {
        Domaine::TOUS.iter().copied().find(|d| d.as_str() == s)
    }

    /// Le domaine d'une entité BIEN FORMÉE : `^[a-z_]+\.[a-z0-9_]+$`, 128 caractères au plus, d'un domaine de la liste.
    /// `None` : l'entité n'entre dans aucune commande. Rien n'est corrigé : `Light.salon` est refusée, pas mise en
    /// minuscules, car ce qui part doit être ce que l'élément affiché portait.
    #[must_use]
    pub fn de_l_entite(entite: &str) -> Option<Domaine> {
        if entite.len() > MAX_ENTITE_ENVOYEE {
            return None;
        }
        let (domaine, objet) = entite.split_once('.')?;
        let objet_valide =
            !objet.is_empty() && objet.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_');
        if !objet_valide {
            return None;
        }
        Domaine::depuis_str(domaine)
    }
}

/// Lit `domaines` d'une commande (absent = aucun). `Err` : la raison, que la commande place dans son refus.
pub(crate) fn lire_domaines(brut: Option<&Value>) -> Result<Vec<Domaine>, String> {
    let Some(brut) = brut else { return Ok(Vec::new()) };
    let Some(liste) = tableau(Some(brut)).filter(|l| (1..=MAX_DOMAINES).contains(&l.len())) else {
        return Err(format!("domaines : une liste de 1 à {MAX_DOMAINES}"));
    };
    let mut domaines: Vec<Domaine> = Vec::with_capacity(liste.len());
    for d in liste {
        let Some(domaine) = chaine(Some(d)).and_then(Domaine::depuis_str) else {
            return Err(format!("domaines : « {} »", chaine(Some(d)).map(|c| extrait(c, 40)).unwrap_or_default()));
        };
        if domaines.contains(&domaine) {
            return Err(format!("domaines : « {} » en double", domaine.as_str()));
        }
        domaines.push(domaine);
    }
    Ok(domaines)
}
