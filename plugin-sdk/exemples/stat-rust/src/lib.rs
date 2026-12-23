//! Un plugin `stat` en Rust : la charge du Mac.
//!
//! Il montre le plan complet d'un plugin `exec` : lire une mesure, la mettre dans les types du SDK, écrire UNE
//! réponse JSON sur la sortie standard. Toute la logique est ici, sans entrée-sortie, pour être testée ; `main.rs`
//! ne fait que lire le système et écrire.
//!
//! Le Dashboard lance ce programme sans shell, avec un `PATH` réduit et une entrée vide : les programmes qu'il appelle
//! (ici `sysctl`) sont donc désignés par leur chemin absolu.

use dashboard_plugin::reponse::{DonneesStat, Reponse};
use dashboard_plugin::{Donnees, Statut, Tendance};

/// Les trois moyennes de charge du système (1, 5 et 15 minutes).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Charge {
    /// Sur la dernière minute.
    pub une_minute: f64,
    /// Sur les cinq dernières minutes.
    pub cinq_minutes: f64,
    /// Sur les quinze dernières minutes.
    pub quinze_minutes: f64,
}

/// Lit la sortie de `sysctl -n vm.loadavg` : `{ 2.35 2.50 2.60 }`.
#[must_use]
pub fn lire_charge(sortie: &str) -> Option<Charge> {
    let mut nombres =
        sortie.split_whitespace().filter(|m| *m != "{" && *m != "}").map(|m| m.replace(',', ".").parse::<f64>());
    let (a, b, c) = (nombres.next()?.ok()?, nombres.next()?.ok()?, nombres.next()?.ok()?);
    [a, b, c].iter().all(|n| n.is_finite() && *n >= 0.0).then_some(Charge {
        une_minute: a,
        cinq_minutes: b,
        quinze_minutes: c,
    })
}

/// Le sens de la charge : plus haute d'un cinquième que sur quinze minutes, elle monte ; plus basse, elle descend.
#[must_use]
pub fn tendance(c: Charge) -> Tendance {
    if c.une_minute > c.quinze_minutes * 1.2 + 0.05 {
        Tendance::Hausse
    } else if c.une_minute < c.quinze_minutes * 0.8 - 0.05 {
        Tendance::Baisse
    } else {
        Tendance::Stable
    }
}

/// Le statut : la charge PAR CŒUR dit si le Mac est à l'aise (moins de 0,8), chargé (jusqu'à 2) ou saturé.
#[must_use]
pub fn statut(c: Charge, coeurs: usize) -> Statut {
    let par_coeur = c.une_minute / coeurs.max(1) as f64;
    if par_coeur >= 2.0 {
        Statut::Fail
    } else if par_coeur >= 0.8 {
        Statut::Warn
    } else {
        Statut::Ok
    }
}

/// La réponse du plugin, datée de `maintenant` (secondes depuis 1970).
#[must_use]
pub fn reponse(c: Charge, coeurs: usize, maintenant: i64) -> Reponse {
    let donnees = DonneesStat {
        valeur: format!("{:.1}", c.une_minute),
        unite: None,
        libelle: Some("sur 1 minute".to_owned()),
        detail: Some(format!("{coeurs} cœurs, 15 min : {:.1}", c.quinze_minutes)),
        tendance: Some(tendance(c)),
    };
    Reponse::nouvelle(maintenant, statut(c, coeurs), Donnees::Stat(donnees))
}
