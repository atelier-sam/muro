//! Les POINTS D'EXTENSION (contrat v2, PLAN V2 §2.4) : un module du Dashboard OUVRE un point nommé et versionné, un
//! plugin le REMPLIT ou le LIT, sans jamais toucher au code du module.
//!
//! Le seul point de cette version est `musique.source@1`, le contrat de `SourceMusique` côté hôte :
//!
//! - `remplit` : le plugin EST une source de musique. Sa réponse porte `musique` ([`crate::reponse::Musique`]) ; les
//!   gestes qu'il accepte sont ses commandes déclarées nommées `lecture`, `pause`, `suivant`, `precedent`. La source
//!   apparaît dans le choix de fournisseur du module Musique.
//! - `lit` : le plugin reçoit la lecture EN COURS, quelle que soit la source choisie (Spotify, le Mac, une autre source
//!   plugin), sur son entrée (`musique`), pour dessiner son propre affichage. Il ne joint jamais le fournisseur et ne voit
//!   aucun jeton : c'est l'hôte qui lit. Seuls `exec` et `wasm` ont une entrée.
//! - `commande` : le plugin qui lit peut aussi DEMANDER un geste (`{"type": "musique", "geste": "pause"}`), au toucher
//!   de la personne seulement (`filtre`). Lire et commander sont deux capacités distinctes à l'approbation : un afficheur
//!   n'obtient pas la pause.
//!
//! Règles (les mêmes côté hôte, `PointsPlugin.swift`, prouvées par `vecteurs/manifestes-v2.json`), dans l'ordre :
//! `points` est un objet ; chaque rôle, une liste de quatre noms au plus (doublons retirés) ; un nom mal formé est
//! `point_invalide`, un nom bien formé que ce Dashboard ne connaît pas est `point_inconnu` ; `lit` demande un transport
//! `exec` ou `wasm` ; `commande` ne porte qu'un point que le plugin lit ; un plugin ne remplit pas un point qu'il lit
//! (il lirait sa propre lecture).

use schemars::JsonSchema;
use serde::Serialize;
use serde_json::Value;

use crate::accesseurs::{chaine, objet, tableau};
use crate::erreur::{CodeErreur, ErreurContrat, Resultat};
use crate::manifeste::Transport;
use crate::texte::extrait;

/// Le point de la source de musique.
pub const MUSIQUE_SOURCE: &str = "musique.source@1";
/// Les points que ce Dashboard ouvre.
pub const POINTS_CONNUS: [&str; 1] = [MUSIQUE_SOURCE];
/// Noms permis par rôle.
pub const MAX_PAR_ROLE: usize = 4;
/// Longueur d'un nom de point.
pub const BORNE_NOM: usize = 64;

/// Les points qu'un plugin remplit, lit et commande. Vide : le plugin n'en touche aucun.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, JsonSchema)]
pub struct Points {
    /// Les points dont le plugin est une source.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[schemars(length(max = 4))]
    pub remplit: Vec<String>,
    /// Les points dont le plugin reçoit l'état sur son entrée.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[schemars(length(max = 4))]
    pub lit: Vec<String>,
    /// Les points dont le plugin peut demander un geste (chacun est aussi dans `lit`).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[schemars(length(max = 4))]
    pub commande: Vec<String>,
}

impl Points {
    /// Aucun point touché.
    #[must_use]
    pub fn est_vide(&self) -> bool {
        self.remplit.is_empty() && self.lit.is_empty() && self.commande.is_empty()
    }

    /// Le plugin est-il une source de `point` ?
    #[must_use]
    pub fn remplit(&self, point: &str) -> bool {
        self.remplit.iter().any(|p| p == point)
    }

    /// Le plugin reçoit-il l'état de `point` ?
    #[must_use]
    pub fn lit(&self, point: &str) -> bool {
        self.lit.iter().any(|p| p == point)
    }

    /// Le plugin peut-il demander un geste de `point` ?
    #[must_use]
    pub fn commande(&self, point: &str) -> bool {
        self.commande.iter().any(|p| p == point)
    }
}

fn refus(detail: impl Into<String>) -> ErreurContrat {
    ErreurContrat::avec(CodeErreur::PointInvalide, detail)
}

/// `domaine.nom@version` : des segments de minuscules et chiffres (une lettre en tête) séparés par des points, au moins
/// deux, puis `@` et une version majeure de 1 à 9999 sans zéro en tête.
#[must_use]
pub fn nom_bien_forme(s: &str) -> bool {
    if s.is_empty() || s.len() > BORNE_NOM {
        return false;
    }
    let Some((nom, version)) = s.split_once('@') else { return false };
    let segment = |g: &str| {
        let mut it = g.chars();
        it.next().is_some_and(|c| c.is_ascii_lowercase()) && it.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit())
    };
    let segments: Vec<&str> = nom.split('.').collect();
    let version_valide =
        (1..=4).contains(&version.len()) && version.chars().all(|c| c.is_ascii_digit()) && !version.starts_with('0');
    segments.len() >= 2 && segments.iter().all(|g| segment(g)) && version_valide
}

fn lire_role(o: &serde_json::Map<String, Value>, role: &str) -> Resultat<Vec<String>> {
    let Some(brut) = o.get(role) else { return Ok(Vec::new()) };
    let Some(liste) = tableau(Some(brut)) else { return Err(refus(format!("points.{role}"))) };
    if liste.len() > MAX_PAR_ROLE {
        return Err(refus(format!("points.{role} : {} noms", liste.len())));
    }
    let mut noms: Vec<String> = Vec::with_capacity(liste.len());
    for element in liste {
        let Some(nom) = chaine(Some(element)).filter(|n| nom_bien_forme(n)) else {
            let ecrit = chaine(Some(element)).map(|c| extrait(c, 40)).unwrap_or_default();
            return Err(refus(format!("points.{role} : « {ecrit} »")));
        };
        if !POINTS_CONNUS.contains(&nom) {
            return Err(ErreurContrat::avec(CodeErreur::PointInconnu, extrait(nom, 40)));
        }
        if !noms.iter().any(|d| d == nom) {
            noms.push(nom.to_owned());
        }
    }
    Ok(noms)
}

/// Lit `points` d'un manifeste de schéma 2 (absent = aucun point), une fois le transport jugé.
pub(crate) fn lire_points(brut: Option<&Value>, transport: &Transport) -> Resultat<Points> {
    let Some(brut) = brut else { return Ok(Points::default()) };
    let Some(o) = objet(Some(brut)) else { return Err(refus("points")) };
    let points =
        Points { remplit: lire_role(o, "remplit")?, lit: lire_role(o, "lit")?, commande: lire_role(o, "commande")? };
    if !points.lit.is_empty() && !matches!(transport, Transport::Exec { .. } | Transport::Wasm { .. }) {
        return Err(refus(format!("lit demande un transport exec ou wasm, pas {}", transport.nom())));
    }
    if let Some(p) = points.commande.iter().find(|p| !points.lit(p)) {
        return Err(refus(format!("{p} : commande sans lit")));
    }
    if let Some(p) = points.remplit.iter().find(|p| points.lit(p)) {
        return Err(refus(format!("{p} : remplit et lit")));
    }
    Ok(points)
}
