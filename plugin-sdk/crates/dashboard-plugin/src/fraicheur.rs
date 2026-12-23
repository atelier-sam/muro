//! Un plugin « vert » doit avoir RÉPONDU récemment. Un fichier statique ne peut pas signaler sa propre mort : le
//! programme qui l'écrit tombe, le fichier reste, et montrerait « tout va bien » indéfiniment. La fraîcheur se
//! mesure donc sur `generated_at_epoch`, écrit par le plugin à chaque réponse, contre l'heure de CE Mac.
//!
//!  - frais    : réponse d'au plus 3 × `relecture_s` (deux lectures ratées sont tolérées) ;
//!  - périmé   : plus vieille — « muet depuis X », jamais vert ;
//!  - horloge en avance : `generated_at_epoch` dans le futur au-delà de la tolérance. Sans cette règle, un
//!    fichier écrit une fois avec une date lointaine resterait « frais » pour toujours ;
//!  - jamais répondu : aucune réponse valable depuis le lancement.
//!
//! Pure : l'heure est un argument.

use crate::contrat::Statut;

/// Nombre de relectures sans réponse fraîche avant « muet ».
pub const RELECTURES_TOLEREES: i64 = 3;
/// Avance d'horloge tolérée entre le plugin et ce Mac (secondes) : deux horloges ne sont jamais accordées.
pub const TOLERANCE_AVANCE: i64 = 120;

/// La fraîcheur d'une réponse.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Fraicheur {
    /// Répondu à temps.
    Frais {
        /// Âge de la réponse (secondes).
        age_s: i64,
    },
    /// Trop vieux : muet.
    Perime {
        /// Âge de la réponse (secondes).
        age_s: i64,
    },
    /// La date de la réponse est dans le futur au-delà de la tolérance.
    HorlogeEnAvance {
        /// L'avance (secondes).
        ecart_s: i64,
    },
    /// Aucune réponse valable.
    JamaisRepondu,
}

impl Fraicheur {
    /// La réponse est-elle fraîche ?
    #[must_use]
    pub const fn est_frais(self) -> bool {
        matches!(self, Fraicheur::Frais { .. })
    }

    /// La phrase de l'état muet, ou `None` si le plugin est frais.
    #[must_use]
    pub fn phrase(self) -> Option<String> {
        match self {
            Fraicheur::Frais { .. } => None,
            Fraicheur::Perime { age_s } => Some(format!("Muet depuis {}", duree_en_phrase(age_s))),
            Fraicheur::HorlogeEnAvance { ecart_s } => {
                Some(format!("L'horloge du plugin avance de {}", duree_en_phrase(ecart_s)))
            }
            Fraicheur::JamaisRepondu => Some("N'a pas encore répondu".to_owned()),
        }
    }
}

/// Âge maximal d'une réponse fraîche.
#[must_use]
pub fn seuil(relecture_s: i64) -> i64 {
    RELECTURES_TOLEREES.saturating_mul(relecture_s.max(1))
}

/// Évalue la fraîcheur d'une réponse datée de `generated_at_epoch` (`None` = jamais répondu).
#[must_use]
pub fn evaluer(generated_at_epoch: Option<i64>, relecture_s: i64, maintenant: i64) -> Fraicheur {
    evaluer_avec_seuil(generated_at_epoch, seuil(relecture_s), maintenant)
}

/// Même règle avec un seuil donné directement (le check `json` porte son `max_age_seconds`).
#[must_use]
pub fn evaluer_avec_seuil(generated_at_epoch: Option<i64>, seuil_s: i64, maintenant: i64) -> Fraicheur {
    let Some(g) = generated_at_epoch else { return Fraicheur::JamaisRepondu };
    let age = maintenant.saturating_sub(g);
    if age < -TOLERANCE_AVANCE {
        return Fraicheur::HorlogeEnAvance { ecart_s: age.saturating_neg() };
    }
    let borne = age.max(0);
    if borne <= seuil_s { Fraicheur::Frais { age_s: borne } } else { Fraicheur::Perime { age_s: borne } }
}

/// Le statut qu'on AFFICHE : celui du plugin tant que sa réponse est fraîche, sinon `unknown` — jamais `ok`,
/// jamais `warn` hérité d'une réponse d'hier.
#[must_use]
pub fn statut_affiche(reponse: Option<Statut>, fraicheur: Fraicheur) -> Statut {
    match (fraicheur.est_frais(), reponse) {
        (true, Some(s)) => s,
        _ => Statut::Unknown,
    }
}

/// « 4 min », « 2 h », « 3 j » — toujours un nombre entier d'une seule unité.
#[must_use]
pub fn duree_en_phrase(secondes: i64) -> String {
    let s = secondes.max(0);
    // Les valeurs sont petites (une durée en secondes) : la conversion en flottant est exacte.
    #[allow(clippy::cast_precision_loss, clippy::cast_possible_truncation)]
    let arrondi = |diviseur: f64| ((s as f64) / diviseur).round() as i64;
    if s < 90 {
        format!("{s} s")
    } else if s < 90 * 60 {
        format!("{} min", arrondi(60.0))
    } else if s < 36 * 3600 {
        format!("{} h", arrondi(3600.0))
    } else {
        format!("{} j", arrondi(86_400.0))
    }
}
