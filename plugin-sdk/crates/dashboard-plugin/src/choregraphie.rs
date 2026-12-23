//! La CHORÉGRAPHIE de la musique (tâche #73) : à chaque moment de la musique, l'effet que le Dashboard joue, choisi dans
//! un CATALOGUE FERMÉ. Un thème (`$extensions` → `fr.atelier-sam.dashboard` → `choregraphie`), un gabarit de musique
//! (`choregraphie` à la racine) ou un plugin source de musique (manifeste, pour SON widget : la lecture et la pause) le
//! déclare ; il ne dessine rien.
//!
//! POURQUOI un catalogue et jamais du dessin : une extension qui dessinerait son effet pourrait peindre n'importe quoi
//! sur le mur, et ramènerait le coût processeur que le Dashboard a chassé (chaque effet du catalogue est joué par Core
//! Animation et mesuré une fois).
//!
//! La lecture est TOLÉRANTE, jamais un refus : un moment ou un effet inconnu, ou un effet qui ne se joue pas à ce moment,
//! est ignoré et sa raison dite. C'est le MÊME contrat que `Sources/MonitorEngine/Musique/ChoregraphieMusique.swift` :
//! les deux lisent `plugin-sdk/vecteurs/choregraphies.json` et rendent les mêmes effets, les mêmes phrases.

use std::collections::BTreeMap;

use serde_json::Value;

use crate::texte;

/// Un moment de la musique. Le nom est celui du document : ne jamais le renommer.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Moment {
    /// Rien ne jouait, un morceau joue.
    Apparition,
    /// La lecture reprend.
    Lecture,
    /// La lecture s'arrête un instant (le morceau reste).
    Pause,
    /// Plus rien ne joue.
    Arret,
    /// Un autre morceau prend la place.
    Changement,
}

impl Moment {
    /// Les cinq moments, dans l'ordre du contrat.
    pub const TOUS: [Moment; 5] =
        [Moment::Apparition, Moment::Lecture, Moment::Pause, Moment::Arret, Moment::Changement];

    /// Le nom dans le document.
    #[must_use]
    pub fn nom(self) -> &'static str {
        match self {
            Moment::Apparition => "apparition",
            Moment::Lecture => "lecture",
            Moment::Pause => "pause",
            Moment::Arret => "arret",
            Moment::Changement => "changement",
        }
    }

    /// Le moment de ce nom.
    #[must_use]
    pub fn depuis(nom: &str) -> Option<Moment> {
        Moment::TOUS.into_iter().find(|m| m.nom() == nom)
    }

    /// Les effets permis à ce moment, dans l'ordre où les phrases les citent. La SEULE table.
    #[must_use]
    pub fn effets_permis(self) -> &'static [Effet] {
        match self {
            Moment::Apparition => &[Effet::Fondu, Effet::Montee, Effet::Balayage, Effet::Aucun],
            Moment::Lecture => &[Effet::Eveil, Effet::Releve, Effet::Aucun],
            Moment::Pause => &[Effet::Assoupissement, Effet::Figer, Effet::Effacer],
            Moment::Arret => &[Effet::Descente, Effet::Fondu, Effet::Aucun],
            Moment::Changement => &[Effet::Balayage, Effet::Fondu, Effet::Aucun],
        }
    }
}

/// Un effet du catalogue. Le nom est celui du document : ne jamais le renommer.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Effet {
    /// Un anneau part du bouton de lecture, puis la relève. Au catalogue, mais plus le défaut de l'app depuis le 02/12.
    Eveil,
    /// La pochette revient avec un léger rebond, le fond reprend ses couleurs, l'onde se relève. Le défaut de l'app à la
    /// lecture (`ChoregraphieMusique.defaut`) : un document qui ne choisit rien obtient celui-ci, sans anneau.
    Releve,
    /// Le fond se décolore et ralentit, l'onde se couche en une ligne qui respire.
    Assoupissement,
    /// Tout s'arrête net.
    Figer,
    /// L'onde et le halo s'effacent en fondu.
    Effacer,
    /// L'onde descend sous le bord et s'efface.
    Descente,
    /// Un fondu simple.
    Fondu,
    /// Une montée depuis le bas.
    Montee,
    /// Une lumière passe de gauche à droite sur l'onde.
    Balayage,
    /// Rien.
    Aucun,
}

impl Effet {
    /// Les dix effets du catalogue.
    pub const TOUS: [Effet; 10] = [
        Effet::Eveil,
        Effet::Releve,
        Effet::Assoupissement,
        Effet::Figer,
        Effet::Effacer,
        Effet::Descente,
        Effet::Fondu,
        Effet::Montee,
        Effet::Balayage,
        Effet::Aucun,
    ];

    /// Le nom dans le document.
    #[must_use]
    pub fn nom(self) -> &'static str {
        match self {
            Effet::Eveil => "eveil",
            Effet::Releve => "releve",
            Effet::Assoupissement => "assoupissement",
            Effet::Figer => "figer",
            Effet::Effacer => "effacer",
            Effet::Descente => "descente",
            Effet::Fondu => "fondu",
            Effet::Montee => "montee",
            Effet::Balayage => "balayage",
            Effet::Aucun => "aucun",
        }
    }

    /// L'effet de ce nom.
    #[must_use]
    pub fn depuis(nom: &str) -> Option<Effet> {
        Effet::TOUS.into_iter().find(|e| e.nom() == nom)
    }
}

/// D'où vient une chorégraphie : un plugin n'habille que SON widget (la lecture et la pause).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Source {
    /// Le manifeste d'un plugin source de musique.
    Plugin,
    /// Un gabarit de musique.
    Gabarit,
    /// Un thème.
    Theme,
}

impl Source {
    /// La source de ce nom (`plugin`, `gabarit`, `theme`).
    #[must_use]
    pub fn depuis(nom: &str) -> Option<Source> {
        match nom {
            "plugin" => Some(Source::Plugin),
            "gabarit" => Some(Source::Gabarit),
            "theme" => Some(Source::Theme),
            _ => None,
        }
    }

    fn permet(self, moment: Moment) -> bool {
        match self {
            Source::Plugin => matches!(moment, Moment::Lecture | Moment::Pause),
            Source::Gabarit | Source::Theme => true,
        }
    }
}

/// Une chorégraphie déclarée : les effets retenus (permis au moment ET à la source) et les raisons de ce qui a été ignoré.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Choregraphie {
    /// Les effets retenus, par moment.
    pub effets: BTreeMap<Moment, Effet>,
    /// Une phrase par entrée ignorée, dans l'ordre des clés (octets UTF-8).
    pub raisons: Vec<String>,
}

/// Une clé ou un nom d'effet cité dans une phrase : ses 40 premiers scalaires.
fn cite(s: &str) -> String {
    texte::extrait(s, 40)
}

/// Lit la valeur de la clé `choregraphie` ; `None` = la clé est absente. Jamais une erreur.
#[must_use]
pub fn lire(brut: Option<&Value>, source: Source) -> Choregraphie {
    let Some(brut) = brut else { return Choregraphie::default() };
    let Some(objet) = brut.as_object() else {
        return Choregraphie {
            effets: BTreeMap::new(),
            raisons: vec!["« choregraphie » doit être un objet { moment: effet } : elle est ignorée.".to_owned()],
        };
    };
    let mut r = Choregraphie::default();
    let mut cles: Vec<&String> = objet.keys().collect();
    cles.sort_by(|a, b| a.as_bytes().cmp(b.as_bytes()));
    for cle in cles {
        let Some(moment) = Moment::depuis(cle) else {
            let liste: Vec<&str> = Moment::TOUS.iter().map(|m| m.nom()).collect();
            r.raisons.push(format!("Le moment « {} » n'existe pas ({}) : il est ignoré.", cite(cle), liste.join(", ")));
            continue;
        };
        if !source.permet(moment) {
            r.raisons.push(format!(
                "Un plugin ne choisit que la lecture et la pause de son widget : « {cle} » garde le sien."
            ));
            continue;
        }
        let Some(nom) = objet[cle].as_str() else {
            r.raisons.push(format!("L'effet de « {cle} » doit être un nom : « {cle} » garde le sien."));
            continue;
        };
        let Some(effet) = Effet::depuis(nom) else {
            r.raisons.push(format!("L'effet « {} » n'existe pas : « {cle} » garde le sien.", cite(nom)));
            continue;
        };
        if !moment.effets_permis().contains(&effet) {
            let liste: Vec<&str> = moment.effets_permis().iter().map(|e| e.nom()).collect();
            r.raisons.push(format!(
                "L'effet « {nom} » ne se joue pas à « {cle} » ({}) : « {cle} » garde le sien.",
                liste.join(", ")
            ));
            continue;
        }
        r.effets.insert(moment, effet);
    }
    r
}
