//! Les énumérations du contrat : ce qu'un plugin dessine, dans quelles formes, avec quel statut.
//!
//! Mêmes noms, même ordre que `ContratPlugin.swift` côté hôte. Un plugin ne choisit NI sa place NI son
//! importance (décision D7) : il déclare les formes qu'il sait remplir (la préférée d'abord), la personne
//! range le mur.

use schemars::JsonSchema;
use serde::Serialize;

/// Ce qu'un plugin dessine. L'hôte définit le rendu de chaque composant dans chaque forme (`docs/plugins.md`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, JsonSchema)]
#[serde(rename_all = "lowercase")]
pub enum Composant {
    /// Un chiffre, avec son libellé et sa tendance.
    Stat,
    /// Une liste de lignes (douze au plus).
    List,
    /// Un état : un titre et un message.
    Status,
    /// Une jauge entre deux bornes.
    Gauge,
    /// Un texte.
    Text,
}

impl Composant {
    /// Tous les composants, dans l'ordre du contrat.
    pub const TOUS: [Composant; 5] =
        [Composant::Stat, Composant::List, Composant::Status, Composant::Gauge, Composant::Text];

    /// L'écriture du contrat (`"stat"`).
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Composant::Stat => "stat",
            Composant::List => "list",
            Composant::Status => "status",
            Composant::Gauge => "gauge",
            Composant::Text => "text",
        }
    }

    /// Retrouve un composant depuis son écriture ; `None` pour tout autre texte (casse comprise).
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<Composant> {
        Self::TOUS.into_iter().find(|c| c.as_str() == s)
    }

    /// Les formes que l'hôte sait dessiner pour ce composant : un manifeste qui en déclare une autre est
    /// refusé. `list` et `text` n'ont pas de rendu dans une case seule (une ligne n'y tient pas).
    #[must_use]
    pub const fn formes_supportees(self) -> &'static [Forme] {
        match self {
            Composant::Stat | Composant::Gauge | Composant::Status => &Forme::TOUTES,
            Composant::List | Composant::Text => &[Forme::Medium, Forme::Wide, Forme::Tall, Forme::Large, Forme::Full],
        }
    }
}

/// Les six formes du mur : cases de la grille (5 colonnes, 2 lignes).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, JsonSchema)]
#[serde(rename_all = "lowercase")]
pub enum Forme {
    /// Une case.
    Small,
    /// Deux cases de large, une de haut.
    Medium,
    /// Trois cases de large, une de haut.
    Wide,
    /// Deux cases de large, deux de haut.
    Tall,
    /// Trois cases de large, deux de haut.
    Large,
    /// Le mur entier : cinq cases de large, deux de haut.
    Full,
}

impl Forme {
    /// Toutes les formes, dans l'ordre du contrat.
    pub const TOUTES: [Forme; 6] = [Forme::Small, Forme::Medium, Forme::Wide, Forme::Tall, Forme::Large, Forme::Full];

    /// L'écriture du contrat (`"medium"`).
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Forme::Small => "small",
            Forme::Medium => "medium",
            Forme::Wide => "wide",
            Forme::Tall => "tall",
            Forme::Large => "large",
            Forme::Full => "full",
        }
    }

    /// Retrouve une forme depuis son écriture ; `None` pour tout autre texte.
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<Forme> {
        Self::TOUTES.into_iter().find(|f| f.as_str() == s)
    }
}

/// Le statut qu'un plugin donne à sa réponse. Un plugin muet n'est jamais `ok` à l'écran (fraîcheur).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, JsonSchema)]
#[serde(rename_all = "lowercase")]
pub enum Statut {
    /// Tout va bien.
    Ok,
    /// À surveiller.
    Warn,
    /// En échec : le plugin ne passe devant le reste du mur que si la personne l'a permis à l'approbation.
    Fail,
    /// Inconnu.
    Unknown,
}

impl Statut {
    /// Tous les statuts, dans l'ordre du contrat.
    pub const TOUS: [Statut; 4] = [Statut::Ok, Statut::Warn, Statut::Fail, Statut::Unknown];

    /// L'écriture du contrat (`"warn"`).
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Statut::Ok => "ok",
            Statut::Warn => "warn",
            Statut::Fail => "fail",
            Statut::Unknown => "unknown",
        }
    }

    /// Retrouve un statut depuis son écriture.
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<Statut> {
        Self::TOUS.into_iter().find(|t| t.as_str() == s)
    }
}

/// Le sens d'un chiffre (composant `stat`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, JsonSchema)]
#[serde(rename_all = "lowercase")]
pub enum Tendance {
    /// En hausse.
    Hausse,
    /// En baisse.
    Baisse,
    /// Stable.
    Stable,
}

impl Tendance {
    /// L'écriture du contrat (`"hausse"`).
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Tendance::Hausse => "hausse",
            Tendance::Baisse => "baisse",
            Tendance::Stable => "stable",
        }
    }

    /// Retrouve une tendance depuis son écriture.
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<Tendance> {
        [Tendance::Hausse, Tendance::Baisse, Tendance::Stable].into_iter().find(|t| t.as_str() == s)
    }
}
