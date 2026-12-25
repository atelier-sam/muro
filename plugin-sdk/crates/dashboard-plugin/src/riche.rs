//! Les COMMANDES RICHES (contrat v2, phase V1.7) : une lampe qui se règle, un interrupteur, une scène, un thermostat,
//! un volet. La réponse d'un plugin DIT l'état de ces objets ; le Dashboard les DESSINE (composants fermés, ci-dessous)
//! et c'est lui qui envoie les commandes du manifeste quand la personne touche ou glisse.
//!
//! Ce que la réponse peut écrire (`commandes_riches`, schéma 2 seulement, facultatif ; `donnees` reste obligatoire :
//! c'est la carte de repli quand rien de riche ne se dessine) :
//!
//! ```json
//! {"composant": "variateur", "id": "salon", "libelle": "Salon", "piece": "Séjour",
//!  "variantes": ["remplissage", "interrupteur"],
//!  "etat": {"allume": true, "niveau": 63, "rgb": [255, 180, 80]},
//!  "basculer": "basculer", "regler": "regler"}
//! ```
//!
//! - composants FERMÉS : `variateur`, `interrupteur`, `scene`, `thermostat`, `volet`, `accessoire`. Un autre nom
//!   n'est pas un trou : la carte le dit en phrase (`Genre::Inconnu`) ;
//! - `accessoire` est le composant universel (capteur, serrure, ventilateur, aspirateur, sélecteur, lecteur
//!   multimédia…) : une icône d'une liste fermée, un état (une phrase courte ou une mesure et son unité), une teinte
//!   (`ok`, `alerte`, `danger`, `actif`, `inactif`) et zéro à deux contrôles d'une liste fermée : une bascule, une valeur
//!   bornée (le geste du variateur), un choix de deux à six commandes, un bouton d'action (avec confirmation facultative
//!   pour un geste sensible : la serrure). Un contrôle CITE des commandes du manifeste, comme tout le reste ;
//! - `entite` (facultatif, tout composant) : l'entité du serveur que l'élément montre. Elle sert à l'abonnement
//!   (`abonnement` du manifeste : l'hôte n'écoute que les entités des éléments affichés) et aux commandes sur l'élément
//!   touché (`domaine`), qui l'exigent ;
//! - un bouton de scène peut aussi déclarer ses `membres` (les éléments qu'elle règle) et ses `couleurs` : le bouton
//!   se peint alors aux couleurs de la scène ;
//! - la réponse CITE des commandes par leur identifiant (`basculer`, `regler`, les `boutons` d'une scène) ; elle n'écrit
//!   ni adresse, ni corps, ni texte de bouton (celui du manifeste). Chaque citation est confrontée au manifeste
//!   (`resoudre`) : une commande inconnue, ou qui n'a pas la forme attendue, ne désactive que SON élément, avec sa
//!   phrase ;
//! - la VALEUR d'un réglage ne vient jamais de la réponse : elle vient du geste, bornée par l'hôte (`parametre`). La
//!   réponse ne dit que l'ÉTAT présent (niveau, consigne, mesure), jamais ce qu'il faut envoyer ;
//! - un élément mal écrit est ÉCARTÉ seul (même règle que les lignes d'une liste) ; vingt-quatre éléments au plus ;
//!   un identifiant se répète : le premier garde la place.
//!
//! Formes attendues des commandes citées : `basculer` et les boutons d'une scène sont des commandes SANS valeur ;
//! `regler` d'un variateur ou d'un volet est une commande à valeur ENTIÈRE de 0 à 100 ; `regler` d'un thermostat est
//! une commande à valeur (entière ou décimale) dont les bornes et le pas sont CEUX DU MANIFESTE (la réponse ne les
//! dit pas : une réponse ne règle pas ses propres bornes).
//!
//! Variantes d'un variateur (`remplissage`, `detaillee`, `interrupteur`) : le plugin dit lesquelles il accepte, dans
//! son ordre de préférence ; `resoudre` retire celles que les commandes citées ne permettent pas (les deux premières
//! demandent `regler`, la troisième `basculer`). Le Dashboard choisit ensuite la première qui tient dans la forme de
//! la tuile (et le réglage de l'exemplaire). Aucune variante possible = l'élément est montré, sans geste.

use std::collections::BTreeSet;

use schemars::JsonSchema;
use serde::{Serialize, Serializer};
use serde_json::{Map, Value, json};

use crate::accesseurs::{chaine, entier, nombre, objet, tableau};
use crate::commande::Commande;
use crate::reglage::cle_valide;
use crate::texte::{self, borne};

/// Éléments riches permis dans une réponse.
pub const MAX_ELEMENTS: usize = 24;
/// Boutons d'une scène : au moins deux, six au plus.
pub const MIN_BOUTONS: usize = 2;
/// Boutons d'une scène : six au plus.
pub const MAX_BOUTONS: usize = 6;
/// Le plus petit kelvin d'une lampe (flamme de bougie).
pub const KELVIN_MIN: i64 = 1000;
/// Le plus grand kelvin d'une lampe (ciel bleu).
pub const KELVIN_MAX: i64 = 10_000;

/// La couleur d'une lampe allumée : rouge-vert-bleu, ou une température de blanc.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Couleur {
    /// Rouge, vert, bleu, de 0 à 255.
    Rgb([u8; 3]),
    /// Température de couleur, de 1 000 à 10 000 K.
    Kelvin(u16),
}

/// Les façons de dessiner un variateur.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Variante {
    /// La tuile se remplit comme un niveau, du bas vers le haut.
    Remplissage,
    /// Remplissage, chiffre, couleur et nom, pour une tuile haute.
    Detaillee,
    /// Un simple interrupteur (la lampe n'a pas de réglage, ou la tuile est petite).
    Interrupteur,
}

impl Variante {
    /// Toutes, dans l'ordre par défaut.
    pub const TOUTES: [Variante; 3] = [Variante::Remplissage, Variante::Detaillee, Variante::Interrupteur];

    /// L'écriture de la variante dans le contrat.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Variante::Remplissage => "remplissage",
            Variante::Detaillee => "detaillee",
            Variante::Interrupteur => "interrupteur",
        }
    }

    /// Retrouve une variante depuis son écriture exacte.
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<Variante> {
        Variante::TOUTES.into_iter().find(|v| v.as_str() == s)
    }
}

/// Membres d'un bouton de scène (tuiles dont le Dashboard relève les couleurs) : douze au plus.
pub const MAX_MEMBRES: usize = 12;
/// Couleurs qu'un bouton de scène peut déclarer : six au plus.
pub const MAX_COULEURS: usize = 6;
/// Contrôles d'un accessoire : deux au plus.
pub const MAX_CONTROLES: usize = 2;
/// Options d'un choix : deux au moins.
pub const MIN_OPTIONS: usize = 2;
/// Options d'un choix : six au plus.
pub const MAX_OPTIONS: usize = 6;
/// Une entité du serveur (`light.salon`) : cent vingt-huit scalaires au plus, comme celle qu'une commande envoie. Il y en
/// avait soixante-quatre : Home Assistant forme des identifiants plus longs avec le nom de la pièce et de l'appareil.
pub const MAX_ENTITE: usize = crate::domaine::MAX_ENTITE_ENVOYEE;

/// Un bouton de scène : une commande du manifeste, le libellé venant du manifeste (rempli par `resoudre`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BoutonScene {
    /// L'identifiant de la commande citée.
    pub commande: String,
    /// Le texte du bouton : celui du manifeste. `None` tant que la réponse n'a pas été confrontée à lui.
    pub libelle: Option<String>,
    /// Les tuiles que la scène règle : des identifiants d'ÉLÉMENTS de la réponse (pas des entités du serveur). Le
    /// Dashboard s'en sert pour relever leurs couleurs après l'activation.
    pub membres: Vec<String>,
    /// Les couleurs que la scène donne aux lampes, quand le plugin les connaît (six au plus). Vide : le Dashboard
    /// utilise celles qu'il a mémorisées, sinon un bouton neutre.
    pub couleurs: Vec<[u8; 3]>,
}

impl BoutonScene {
    /// Un bouton qui ne cite qu'une commande (la forme d'avant).
    #[must_use]
    pub fn simple(commande: impl Into<String>) -> Self {
        Self { commande: commande.into(), libelle: None, membres: Vec::new(), couleurs: Vec::new() }
    }
}

/// Les icônes que la réponse peut demander à un accessoire : une liste FERMÉE de SF Symbols. Même liste que
/// `IconeAccessoire.permises` côté hôte (le vecteur `accessoires-icones.json` la compare des deux côtés).
pub const ICONES_PERMISES: [&str; 29] = [
    "thermometer.medium",
    "humidity.fill",
    "drop.fill",
    "bolt.fill",
    "sun.max.fill",
    "wind",
    "flame.fill",
    "snowflake",
    "lock.fill",
    "lock.open.fill",
    "door.left.hand.closed",
    "shield.fill",
    "bell.fill",
    "video.fill",
    "figure.walk",
    "fan.fill",
    "fanblades.fill",
    "washer.fill",
    "powerplug.fill",
    "house.fill",
    "leaf.fill",
    "hifispeaker.fill",
    "tv.fill",
    "play.circle.fill",
    "speaker.wave.2.fill",
    "music.note",
    "sparkles",
    "car.fill",
    "antenna.radiowaves.left.and.right",
];

/// L'icône générique : celle d'un nom que la liste ne connaît pas.
pub const ICONE_GENERIQUE: &str = "generique";

/// Le nom du contrat pour l'icône qu'une réponse a écrite : le nom lui-même s'il est permis, sinon `generique`.
#[must_use]
pub fn nom_icone(brut: Option<&str>) -> &str {
    match brut {
        Some(n) if ICONES_PERMISES.contains(&n) => n,
        _ => ICONE_GENERIQUE,
    }
}

/// La teinte d'état d'un accessoire : du calme (`ok`) à l'urgence (`danger`), ou de l'éteint à l'allumé.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Teinte {
    /// Tout va bien.
    Ok,
    /// À regarder.
    Alerte,
    /// À traiter.
    Danger,
    /// Allumé, en marche.
    Actif,
    /// Éteint, au repos.
    Inactif,
}

impl Teinte {
    /// Toutes, dans l'ordre du contrat.
    pub const TOUTES: [Teinte; 5] = [Teinte::Ok, Teinte::Alerte, Teinte::Danger, Teinte::Actif, Teinte::Inactif];

    /// L'écriture de la teinte dans le contrat.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Teinte::Ok => "ok",
            Teinte::Alerte => "alerte",
            Teinte::Danger => "danger",
            Teinte::Actif => "actif",
            Teinte::Inactif => "inactif",
        }
    }

    /// Retrouve une teinte depuis son écriture exacte.
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<Teinte> {
        Teinte::TOUTES.into_iter().find(|t| t.as_str() == s)
    }
}

/// Ce que l'accessoire dit de lui : une phrase courte, ou une mesure.
#[derive(Debug, Clone, PartialEq)]
pub enum EtatAccessoire {
    /// Une phrase courte (24 scalaires au plus).
    Texte(String),
    /// Une mesure et son unité (8 scalaires au plus).
    Valeur {
        /// La mesure.
        valeur: f64,
        /// L'unité (`°C`, `%`).
        unite: Option<String>,
    },
}

/// Un contrôle d'accessoire : pris dans une liste FERMÉE, chacun cite des commandes du manifeste (jamais une adresse ni
/// un texte de bouton).
#[derive(Debug, Clone, PartialEq)]
pub enum Controle {
    /// Une bascule : une commande sans valeur, et l'état présent.
    Bascule {
        /// La commande citée.
        commande: String,
        /// L'état présent.
        actif: bool,
    },
    /// Une valeur bornée (même geste que le variateur) : sa commande à valeur et la valeur présente.
    Valeur {
        /// La commande citée.
        commande: String,
        /// La valeur présente.
        valeur: f64,
        /// Les bornes du MANIFESTE (`None` tant que la réponse n'a pas été confrontée à lui).
        bornes: Option<Bornes>,
    },
    /// Un choix dans une liste de deux à six commandes sans valeur (le texte de chacune vient du manifeste).
    Choix {
        /// Les options, dans l'ordre de la réponse.
        options: Vec<BoutonScene>,
        /// L'option présente, parmi les options.
        choisi: Option<String>,
    },
    /// Un bouton d'action : une commande sans valeur. `confirmer` : le Dashboard demande confirmation avant l'envoi
    /// (la serrure). Le texte vient du manifeste.
    Action {
        /// La commande citée.
        commande: String,
        /// Le texte du bouton : celui du manifeste.
        libelle: Option<String>,
        /// Confirmation avant l'envoi.
        confirmer: bool,
    },
}

/// L'accessoire universel : icône, état, teinte et zéro à deux contrôles d'une liste fermée.
#[derive(Debug, Clone, PartialEq)]
pub struct Accessoire {
    /// Le nom du contrat de l'icône (`ICONES_PERMISES`, ou `generique`).
    pub icone: String,
    /// L'état dit.
    pub etat: EtatAccessoire,
    /// La teinte.
    pub teinte: Teinte,
    /// Les contrôles (deux au plus).
    pub controles: Vec<Controle>,
}

/// Les bornes d'un thermostat : celles du paramètre de sa commande `regler`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Bornes {
    /// La plus petite consigne.
    pub min: f64,
    /// La plus grande consigne.
    pub max: f64,
    /// Le pas des boutons − et +.
    pub pas: f64,
}

/// Le composant et son état.
#[derive(Debug, Clone, PartialEq)]
pub enum Genre {
    /// Une lampe réglable.
    Variateur {
        /// Les façons de la dessiner que le plugin accepte, par préférence.
        variantes: Vec<Variante>,
        /// Allumée ou éteinte.
        allume: bool,
        /// Luminosité, de 0 à 100.
        niveau: u8,
        /// La couleur de la lampe, si elle en a une.
        couleur: Option<Couleur>,
    },
    /// Un interrupteur.
    Interrupteur {
        /// Allumé ou éteint.
        allume: bool,
    },
    /// Un groupe de deux à six boutons.
    Scene {
        /// Les boutons, dans l'ordre de la réponse.
        boutons: Vec<BoutonScene>,
        /// Le bouton de la scène en cours, parmi les boutons.
        active: Option<String>,
    },
    /// Un thermostat.
    Thermostat {
        /// La consigne présente.
        consigne: f64,
        /// La température mesurée.
        mesure: Option<f64>,
        /// Les bornes du manifeste (`None` tant que la réponse n'a pas été confrontée à lui).
        bornes: Option<Bornes>,
    },
    /// Un volet.
    Volet {
        /// Ouverture, de 0 (fermé) à 100 (ouvert).
        ouverture: u8,
    },
    /// L'accessoire universel (capteur, serrure, ventilateur, aspirateur, sélecteur, lecteur multimédia…).
    Accessoire(Accessoire),
    /// Un composant que ce Dashboard ne connaît pas.
    Inconnu {
        /// Son nom, assaini.
        composant: String,
    },
}

/// Pourquoi une citation de commande est refusée : un code stable et une phrase.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CodeRiche {
    /// Le manifeste ne déclare aucune commande de cet identifiant.
    CommandeHorsManifeste,
    /// Une commande à valeur citée là où il faut un simple bouton.
    CommandeAvecValeur,
    /// Une commande qui ne règle pas la valeur que le composant attend.
    CommandeSansValeur,
    /// Le composant a besoin d'une commande de réglage que la réponse ne cite pas.
    CommandeManquante,
    /// Une commande sur l'élément touché, citée par un élément qui ne dit pas son entité.
    EntiteManquante,
    /// Une commande sur l'élément touché, dont les familles ne couvrent pas l'entité de l'élément.
    EntiteHorsDomaines,
}

impl CodeRiche {
    /// Tous les codes (les vecteurs d'or doivent tous les couvrir).
    pub const TOUS: [CodeRiche; 6] = [
        CodeRiche::CommandeHorsManifeste,
        CodeRiche::CommandeAvecValeur,
        CodeRiche::CommandeSansValeur,
        CodeRiche::CommandeManquante,
        CodeRiche::EntiteManquante,
        CodeRiche::EntiteHorsDomaines,
    ];

    /// Le code stable, tel qu'il est écrit dans les vecteurs d'or.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            CodeRiche::CommandeHorsManifeste => "commande_hors_manifeste",
            CodeRiche::CommandeAvecValeur => "commande_riche_avec_valeur",
            CodeRiche::CommandeSansValeur => "commande_riche_sans_valeur",
            CodeRiche::CommandeManquante => "commande_riche_manquante",
            CodeRiche::EntiteManquante => "commande_riche_sans_entite",
            CodeRiche::EntiteHorsDomaines => "commande_riche_hors_domaines",
        }
    }
}

/// Un refus : le code et l'identifiant de la commande en cause.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RefusRiche {
    /// Le code stable.
    pub code: CodeRiche,
    /// L'identifiant cité (ou le champ manquant).
    pub detail: String,
}

impl RefusRiche {
    /// La phrase dite à la personne, sous l'élément.
    #[must_use]
    pub fn phrase(&self) -> String {
        let d = &self.detail;
        match self.code {
            CodeRiche::CommandeHorsManifeste => format!("Le manifeste du plugin ne déclare pas la commande « {d} »."),
            CodeRiche::CommandeAvecValeur => {
                format!("La commande « {d} » attend une valeur : ce n'est pas un simple bouton.")
            }
            CodeRiche::CommandeSansValeur => {
                format!("La commande « {d} » du manifeste ne règle pas la valeur que ce composant attend.")
            }
            CodeRiche::CommandeManquante => {
                "Ce composant a besoin d'une commande de réglage que la réponse ne cite pas.".to_owned()
            }
            CodeRiche::EntiteManquante => {
                format!("La commande « {d} » pilote l'appareil touché, et le plugin ne dit pas lequel c'est.")
            }
            CodeRiche::EntiteHorsDomaines => {
                format!("La commande « {d} » du manifeste ne pilote pas cette famille d'appareils.")
            }
        }
    }
}

/// Un élément riche lu.
#[derive(Debug, Clone, PartialEq)]
pub struct ElementRiche {
    /// Son identifiant dans la réponse (même alphabet qu'une clé de réglage) : unique.
    pub id: String,
    /// Son nom (32 caractères au plus ; vide pour un composant inconnu qui n'en écrit pas).
    pub libelle: String,
    /// La pièce où il se range (24 au plus).
    pub piece: Option<String>,
    /// Le composant et son état.
    pub genre: Genre,
    /// La commande sans valeur qui le bascule.
    pub basculer: Option<String>,
    /// La commande à valeur qui le règle.
    pub regler: Option<String>,
    /// L'entité du serveur que l'élément montre (`light.salon`) : la liste fermée de ce que l'abonnement écoute. Sans
    /// elle l'élément se lit comme avant, et reste hors du flux.
    pub entite: Option<String>,
    /// Ce que la confrontation au manifeste a refusé (l'élément reste, sans geste, avec sa phrase).
    pub refus: Option<RefusRiche>,
}

/// `light.salon` : un domaine, un point, un objet ; chacun de minuscules, chiffres et tirets bas, sans être vide, et
/// cent vingt-huit scalaires au plus. Plus large que ce qu'une commande peut ENVOYER (`Domaine::de_l_entite`) : un capteur
/// s'affiche et s'écoute sans pouvoir être piloté.
#[must_use]
pub fn entite_valide(s: &str) -> bool {
    if s.chars().count() > MAX_ENTITE {
        return false;
    }
    let mut parties = s.split('.');
    let (Some(domaine), Some(objet), None) = (parties.next(), parties.next(), parties.next()) else {
        return false;
    };
    [domaine, objet]
        .iter()
        .all(|p| !p.is_empty() && p.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_'))
}

impl ElementRiche {
    /// Le nom du composant tel que le contrat l'écrit (`variateur`, `scene`…), ou celui d'un composant inconnu.
    #[must_use]
    pub fn composant(&self) -> &str {
        match &self.genre {
            Genre::Variateur { .. } => "variateur",
            Genre::Interrupteur { .. } => "interrupteur",
            Genre::Scene { .. } => "scene",
            Genre::Thermostat { .. } => "thermostat",
            Genre::Volet { .. } => "volet",
            Genre::Accessoire(_) => "accessoire",
            Genre::Inconnu { composant } => composant.as_str(),
        }
    }

    /// Les commandes que l'élément cite : bascule, réglage, boutons de scène, puis contrôles d'un accessoire, dans
    /// cet ordre. Vide pour un élément refusé : la confrontation au manifeste lui retire tous ses gestes.
    #[must_use]
    pub fn commandes_citees(&self) -> Vec<&str> {
        let mut citees: Vec<&str> = self.basculer.iter().chain(&self.regler).map(String::as_str).collect();
        match &self.genre {
            Genre::Scene { boutons, .. } => citees.extend(boutons.iter().map(|b| b.commande.as_str())),
            Genre::Accessoire(a) => {
                for c in &a.controles {
                    match c {
                        Controle::Bascule { commande, .. }
                        | Controle::Valeur { commande, .. }
                        | Controle::Action { commande, .. } => citees.push(commande),
                        Controle::Choix { options, .. } => citees.extend(options.iter().map(|o| o.commande.as_str())),
                    }
                }
            }
            _ => {}
        }
        citees
    }

    /// L'arbre JSON canonique de l'élément : ce que les vecteurs d'or comparent, et ce qu'un plugin Rust écrit.
    #[must_use]
    pub fn en_json(&self) -> Value {
        let mut o = Map::new();
        let composant = self.composant();
        o.insert("composant".to_owned(), json!(composant));
        o.insert("id".to_owned(), json!(self.id));
        o.insert("libelle".to_owned(), json!(self.libelle));
        if let Some(p) = &self.piece {
            o.insert("piece".to_owned(), json!(p));
        }
        match &self.genre {
            Genre::Variateur { variantes, allume, niveau, couleur } => {
                let v: Vec<&str> = variantes.iter().map(|v| v.as_str()).collect();
                o.insert("variantes".to_owned(), json!(v));
                let mut etat = Map::new();
                etat.insert("allume".to_owned(), json!(allume));
                etat.insert("niveau".to_owned(), json!(niveau));
                match couleur {
                    Some(Couleur::Rgb(c)) => etat.insert("rgb".to_owned(), json!(c)),
                    Some(Couleur::Kelvin(k)) => etat.insert("kelvin".to_owned(), json!(k)),
                    None => None,
                };
                o.insert("etat".to_owned(), Value::Object(etat));
            }
            Genre::Interrupteur { allume } => {
                o.insert("etat".to_owned(), json!({"allume": allume}));
            }
            Genre::Scene { boutons, active } => {
                let b: Vec<Value> = boutons
                    .iter()
                    .map(|b| {
                        let mut x = Map::new();
                        x.insert("commande".to_owned(), json!(b.commande));
                        if let Some(l) = &b.libelle {
                            x.insert("libelle".to_owned(), json!(l));
                        }
                        if !b.membres.is_empty() {
                            x.insert("membres".to_owned(), json!(b.membres));
                        }
                        if !b.couleurs.is_empty() {
                            x.insert("couleurs".to_owned(), json!(b.couleurs));
                        }
                        Value::Object(x)
                    })
                    .collect();
                o.insert("boutons".to_owned(), json!(b));
                o.insert("etat".to_owned(), active.as_ref().map_or_else(|| json!({}), |a| json!({"active": a})));
            }
            Genre::Accessoire(a) => {
                o.insert("icone".to_owned(), json!(a.icone));
                let mut etat = Map::new();
                etat.insert("teinte".to_owned(), json!(a.teinte.as_str()));
                match &a.etat {
                    EtatAccessoire::Texte(t) => {
                        etat.insert("texte".to_owned(), json!(t));
                    }
                    EtatAccessoire::Valeur { valeur, unite } => {
                        etat.insert("valeur".to_owned(), json!(valeur));
                        if let Some(u) = unite {
                            etat.insert("unite".to_owned(), json!(u));
                        }
                    }
                }
                o.insert("etat".to_owned(), Value::Object(etat));
                let controles: Vec<Value> = a.controles.iter().map(controle_en_json).collect();
                o.insert("controles".to_owned(), json!(controles));
            }
            Genre::Thermostat { consigne, mesure, bornes } => {
                let mut etat = Map::new();
                etat.insert("consigne".to_owned(), json!(consigne));
                if let Some(m) = mesure {
                    etat.insert("mesure".to_owned(), json!(m));
                }
                o.insert("etat".to_owned(), Value::Object(etat));
                if let Some(b) = bornes {
                    o.insert("bornes".to_owned(), json!({"min": b.min, "max": b.max, "pas": b.pas}));
                }
            }
            Genre::Volet { ouverture } => {
                o.insert("etat".to_owned(), json!({"ouverture": ouverture}));
            }
            Genre::Inconnu { .. } => {
                o.insert("inconnu".to_owned(), json!(true));
            }
        }
        if let Some(b) = &self.basculer {
            o.insert("basculer".to_owned(), json!(b));
        }
        if let Some(r) = &self.regler {
            o.insert("regler".to_owned(), json!(r));
        }
        if let Some(e) = &self.entite {
            o.insert("entite".to_owned(), json!(e));
        }
        if let Some(r) = &self.refus {
            o.insert("refus".to_owned(), json!({"code": r.code.as_str(), "detail": r.detail}));
        }
        Value::Object(o)
    }
}

/// Un contrôle d'accessoire, en forme canonique.
fn controle_en_json(c: &Controle) -> Value {
    match c {
        Controle::Bascule { commande, actif } => json!({"type": "bascule", "commande": commande, "actif": actif}),
        Controle::Valeur { commande, valeur, bornes } => {
            let mut x = Map::new();
            x.insert("type".to_owned(), json!("valeur"));
            x.insert("commande".to_owned(), json!(commande));
            x.insert("valeur".to_owned(), json!(valeur));
            if let Some(b) = bornes {
                x.insert("bornes".to_owned(), json!({"min": b.min, "max": b.max, "pas": b.pas}));
            }
            Value::Object(x)
        }
        Controle::Choix { options, choisi } => {
            let options: Vec<Value> = options
                .iter()
                .map(|b| {
                    let mut y = Map::new();
                    y.insert("commande".to_owned(), json!(b.commande));
                    if let Some(l) = &b.libelle {
                        y.insert("libelle".to_owned(), json!(l));
                    }
                    Value::Object(y)
                })
                .collect();
            let mut x = Map::new();
            x.insert("type".to_owned(), json!("choix"));
            x.insert("options".to_owned(), json!(options));
            if let Some(c) = choisi {
                x.insert("choisi".to_owned(), json!(c));
            }
            Value::Object(x)
        }
        Controle::Action { commande, libelle, confirmer } => {
            let mut x = Map::new();
            x.insert("type".to_owned(), json!("action"));
            x.insert("commande".to_owned(), json!(commande));
            x.insert("confirmer".to_owned(), json!(confirmer));
            if let Some(l) = libelle {
                x.insert("libelle".to_owned(), json!(l));
            }
            Value::Object(x)
        }
    }
}

impl ElementRiche {
    /// Ce qu'un PLUGIN écrit : la forme canonique, moins ce que seul l'hôte sait après avoir confronté la réponse au
    /// manifeste (`bornes`, `refus`, libellés des boutons), avec les boutons d'une scène réduits à leurs identifiants
    /// (sauf s'ils portent des `membres` ou des `couleurs` : alors ils restent des objets) et les options d'un choix de
    /// même.
    #[must_use]
    pub fn en_json_ecrit(&self) -> Value {
        let mut v = self.en_json();
        if let Value::Object(o) = &mut v {
            for cle in ["bornes", "refus", "inconnu"] {
                o.remove(cle);
            }
            if let Some(Value::Array(boutons)) = o.get_mut("boutons") {
                *boutons = boutons.iter().map(bouton_ecrit).collect();
            }
            if let Some(Value::Array(controles)) = o.get_mut("controles") {
                for c in controles.iter_mut() {
                    if let Value::Object(x) = c {
                        x.remove("bornes");
                        x.remove("libelle");
                        if let Some(Value::Array(options)) = x.get_mut("options") {
                            *options = options.iter().filter_map(|b| b.get("commande").cloned()).collect();
                        }
                    }
                }
            }
        }
        v
    }
}

/// Un bouton de scène tel qu'un plugin l'écrit : l'identifiant seul, ou un objet s'il déclare ses membres ou couleurs.
fn bouton_ecrit(b: &Value) -> Value {
    let Value::Object(x) = b else { return b.clone() };
    let mut x = x.clone();
    x.remove("libelle");
    if x.contains_key("membres") || x.contains_key("couleurs") {
        Value::Object(x)
    } else {
        x.get("commande").cloned().unwrap_or(Value::Null)
    }
}

impl Serialize for ElementRiche {
    /// La forme écrite par un plugin (`en_json_ecrit`) : celle que `lire` relit.
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        self.en_json_ecrit().serialize(s)
    }
}

/// La forme publiée d'un élément riche (documentaire : `ElementRiche` se sérialise à la main).
#[derive(JsonSchema)]
#[allow(dead_code, reason = "type de schéma seulement : il décrit la forme que `ElementRiche` sérialise à la main")]
pub(crate) struct SchemaElementRiche {
    /// `variateur`, `interrupteur`, `scene`, `thermostat`, `volet` ou `accessoire`. Un autre nom est dit en phrase par
    /// la carte.
    composant: String,
    /// Un identifiant (minuscules, chiffres, tiret bas), unique dans la réponse.
    #[schemars(length(min = 1, max = 32), regex(pattern = r"^[a-z][a-z0-9_]*$"))]
    id: String,
    /// Le nom de l'objet (32 caractères au plus) : obligatoire pour un composant que le Dashboard connaît.
    libelle: Option<String>,
    /// La pièce (24 caractères au plus).
    piece: Option<String>,
    /// Variateur seulement : `remplissage`, `detaillee`, `interrupteur`, par préférence.
    variantes: Option<Vec<String>>,
    /// L'état : variateur `{allume, niveau?, rgb? | kelvin?}`, interrupteur `{allume}`, scène `{active?}`, thermostat
    /// `{consigne, mesure?}`, volet `{ouverture}`, accessoire `{texte | valeur, unite?, teinte?}` (`teinte` : `ok`,
    /// `alerte`, `danger`, `actif` ou `inactif`).
    etat: Option<Value>,
    /// L'entité du serveur que l'élément montre (`light.salon`) : ce que l'abonnement écoute. Sans elle, l'élément
    /// reste hors du flux.
    #[schemars(length(min = 3, max = 64), regex(pattern = r"^[a-z0-9_]+\.[a-z0-9_]+$"))]
    entite: Option<String>,
    /// Accessoire seulement : une icône de la liste fermée (`ICONES_PERMISES`) ; sinon l'icône générique.
    icone: Option<String>,
    /// Accessoire seulement : zéro à deux contrôles, `{type: bascule | valeur | choix | action, …}`, qui citent des
    /// commandes du manifeste.
    #[schemars(length(max = 2))]
    controles: Option<Vec<Value>>,
    /// Une commande du manifeste, sans valeur, qui bascule l'objet.
    #[schemars(length(min = 1, max = 32), regex(pattern = r"^[a-z][a-z0-9_]*$"))]
    basculer: Option<String>,
    /// Une commande du manifeste, à valeur, qui règle l'objet.
    #[schemars(length(min = 1, max = 32), regex(pattern = r"^[a-z][a-z0-9_]*$"))]
    regler: Option<String>,
    /// Scène seulement : de deux à six commandes du manifeste, sans valeur. Chaque bouton est un identifiant, ou un
    /// objet `{commande, membres?, couleurs?}` : les tuiles que la scène règle et les couleurs (`[r, g, b]`, six au
    /// plus) qu'elle leur donne.
    boutons: Option<Vec<Value>>,
}

// --- la lecture ----------------------------------------------------------------------------------------------

/// Lit `commandes_riches` : chaque élément mal écrit est écarté seul, le premier d'un identifiant répété garde la
/// place, vingt-quatre au plus. Une valeur qui n'est pas une liste ne donne rien.
#[must_use]
pub fn lire(brut: Option<&Value>) -> Vec<ElementRiche> {
    let Some(liste) = tableau(brut) else {
        return Vec::new();
    };
    let mut vus = BTreeSet::new();
    let mut sortie = Vec::new();
    for e in liste {
        if sortie.len() >= MAX_ELEMENTS {
            break;
        }
        if let Some(el) = lire_element(e)
            && vus.insert(el.id.clone())
        {
            sortie.push(el);
        }
    }
    sortie
}

/// Un texte facultatif : absent ou `null` = `Some(None)` ; mal typé = `None` (l'élément est écarté).
fn texte_facultatif(o: &Map<String, Value>, cle: &str, max: usize) -> Option<Option<String>> {
    match o.get(cle) {
        None | Some(Value::Null) => Some(None),
        Some(brut) => {
            let propre = texte::assainir_ligne(chaine(Some(brut))?, max);
            Some(if propre.is_empty() { None } else { Some(propre) })
        }
    }
}

/// Une commande citée : absente ou `null` = `Some(None)` ; un identifiant invalide = `None` (l'élément est écarté).
fn citation(o: &Map<String, Value>, cle: &str) -> Option<Option<String>> {
    match o.get(cle) {
        None | Some(Value::Null) => Some(None),
        Some(brut) => chaine(Some(brut)).filter(|i| cle_valide(i)).map(|i| Some(i.to_owned())),
    }
}

fn pourcentage(v: Option<&Value>) -> Option<u8> {
    entier(v).filter(|n| (0..=100).contains(n)).and_then(|n| u8::try_from(n).ok())
}

fn lire_rgb(v: &Value) -> Option<[u8; 3]> {
    let l = tableau(Some(v))?;
    if l.len() != 3 {
        return None;
    }
    let mut octets = l.iter().map(|c| entier(Some(c)).and_then(|n| u8::try_from(n).ok()));
    // Trois composantes, chacune un entier de 0 à 255 : une seule hors borne et la couleur entière est refusée.
    Some([octets.next()??, octets.next()??, octets.next()??])
}

fn lire_couleur(etat: &Map<String, Value>) -> Option<Option<Couleur>> {
    let rgb = match etat.get("rgb") {
        None | Some(Value::Null) => None,
        Some(v) => Some(lire_rgb(v)?),
    };
    let kelvin = match etat.get("kelvin") {
        None | Some(Value::Null) => None,
        Some(v) => Some(
            entier(Some(v)).filter(|k| (KELVIN_MIN..=KELVIN_MAX).contains(k)).and_then(|k| u16::try_from(k).ok())?,
        ),
    };
    match (rgb, kelvin) {
        // La réponse se contredit : deux couleurs pour une lampe.
        (Some(_), Some(_)) => None,
        (Some(c), None) => Some(Some(Couleur::Rgb(c))),
        (None, Some(k)) => Some(Some(Couleur::Kelvin(k))),
        (None, None) => Some(None),
    }
}

fn lire_variantes(brut: Option<&Value>) -> Option<Vec<Variante>> {
    match brut {
        None | Some(Value::Null) => Some(Variante::TOUTES.to_vec()),
        Some(Value::Array(l)) => {
            let mut sortie: Vec<Variante> = Vec::new();
            for v in l.iter().filter_map(|x| chaine(Some(x)).and_then(Variante::depuis_str)) {
                if !sortie.contains(&v) {
                    sortie.push(v);
                }
            }
            Some(sortie)
        }
        Some(_) => None,
    }
}

fn lire_genre(composant: &str, o: &Map<String, Value>) -> Option<Genre> {
    let etat = objet(o.get("etat"));
    match composant {
        "variateur" => {
            let etat = etat?;
            let allume = etat.get("allume").and_then(Value::as_bool)?;
            let niveau = match etat.get("niveau") {
                None | Some(Value::Null) => {
                    if allume {
                        100
                    } else {
                        0
                    }
                }
                v => pourcentage(v)?,
            };
            Some(Genre::Variateur {
                variantes: lire_variantes(o.get("variantes"))?,
                allume,
                niveau,
                couleur: lire_couleur(etat)?,
            })
        }
        "interrupteur" => Some(Genre::Interrupteur { allume: etat?.get("allume").and_then(Value::as_bool)? }),
        "scene" => {
            let liste = tableau(o.get("boutons"))?;
            let mut boutons: Vec<BoutonScene> = Vec::new();
            for b in liste {
                let bouton = lire_bouton_scene(b)?;
                if boutons.iter().any(|x| x.commande == bouton.commande) {
                    return None;
                }
                boutons.push(bouton);
            }
            if !(MIN_BOUTONS..=MAX_BOUTONS).contains(&boutons.len()) {
                return None;
            }
            let active = match etat.and_then(|e| e.get("active")) {
                None | Some(Value::Null) => None,
                Some(v) => {
                    let a = chaine(Some(v))?;
                    if !boutons.iter().any(|b| b.commande == a) {
                        return None;
                    }
                    Some(a.to_owned())
                }
            };
            Some(Genre::Scene { boutons, active })
        }
        "thermostat" => {
            let etat = etat?;
            let mesure = match etat.get("mesure") {
                None | Some(Value::Null) => None,
                v => Some(nombre(v)?),
            };
            Some(Genre::Thermostat { consigne: nombre(etat.get("consigne"))?, mesure, bornes: None })
        }
        "volet" => Some(Genre::Volet { ouverture: pourcentage(etat?.get("ouverture"))? }),
        "accessoire" => {
            let (etat_lu, teinte) = lire_etat_accessoire(etat?)?;
            Some(Genre::Accessoire(Accessoire {
                icone: lire_icone(o.get("icone"))?,
                etat: etat_lu,
                teinte,
                controles: lire_controles(o.get("controles"))?,
            }))
        }
        autre => Some(Genre::Inconnu { composant: texte::assainir_ligne(autre, borne::RICHE_COMPOSANT_INCONNU) }),
    }
}

// --- scène : membres et couleurs ------------------------------------------------------------------------------

/// Un bouton de scène : un identifiant seul (la forme d'avant), ou un objet `{commande, membres?, couleurs?}`.
fn lire_bouton_scene(brut: &Value) -> Option<BoutonScene> {
    if let Value::String(id) = brut {
        return cle_valide(id).then(|| BoutonScene::simple(id.as_str()));
    }
    let o = objet(Some(brut))?;
    let id = chaine(o.get("commande")).filter(|i| cle_valide(i))?;
    let mut membres: Vec<String> = Vec::new();
    match o.get("membres") {
        None | Some(Value::Null) => {}
        Some(v) => {
            let l = tableau(Some(v)).filter(|l| l.len() <= MAX_MEMBRES)?;
            for x in l {
                let m = chaine(Some(x)).filter(|m| cle_valide(m))?;
                if !membres.iter().any(|d| d == m) {
                    membres.push(m.to_owned());
                }
            }
        }
    }
    let mut couleurs: Vec<[u8; 3]> = Vec::new();
    match o.get("couleurs") {
        None | Some(Value::Null) => {}
        Some(v) => {
            let l = tableau(Some(v)).filter(|l| l.len() <= MAX_COULEURS)?;
            for x in l {
                couleurs.push(lire_rgb(x)?);
            }
        }
    }
    Some(BoutonScene { commande: id.to_owned(), libelle: None, membres, couleurs })
}

// --- accessoire -----------------------------------------------------------------------------------------------

/// L'état et la teinte : `{texte | valeur+unite?, teinte?}`, exactement l'un des deux premiers.
fn lire_etat_accessoire(etat: &Map<String, Value>) -> Option<(EtatAccessoire, Teinte)> {
    let teinte = match etat.get("teinte") {
        None | Some(Value::Null) => Teinte::Inactif,
        Some(v) => Teinte::depuis_str(chaine(Some(v))?)?,
    };
    let a_texte = !matches!(etat.get("texte"), None | Some(Value::Null));
    let a_valeur = !matches!(etat.get("valeur"), None | Some(Value::Null));
    if a_texte == a_valeur {
        return None;
    }
    if a_texte {
        let propre = texte::assainir_ligne(chaine(etat.get("texte"))?, borne::RICHE_ETAT);
        return if propre.is_empty() { None } else { Some((EtatAccessoire::Texte(propre), teinte)) };
    }
    let valeur = nombre(etat.get("valeur"))?;
    let unite = texte_facultatif(etat, "unite", borne::UNITE)?;
    Some((EtatAccessoire::Valeur { valeur, unite }, teinte))
}

/// L'icône : absente ou hors de la liste fermée = l'icône générique ; mal typée = l'élément est écarté.
fn lire_icone(v: Option<&Value>) -> Option<String> {
    match v {
        None | Some(Value::Null) => Some(ICONE_GENERIQUE.to_owned()),
        Some(v) => Some(nom_icone(Some(chaine(Some(v))?)).to_owned()),
    }
}

fn lire_controles(v: Option<&Value>) -> Option<Vec<Controle>> {
    match v {
        None | Some(Value::Null) => Some(Vec::new()),
        Some(v) => {
            let l = tableau(Some(v)).filter(|l| l.len() <= MAX_CONTROLES)?;
            l.iter().map(lire_controle).collect()
        }
    }
}

fn commande_citee(v: Option<&Value>) -> Option<String> {
    chaine(v).filter(|i| cle_valide(i)).map(str::to_owned)
}

fn lire_controle(brut: &Value) -> Option<Controle> {
    let o = objet(Some(brut))?;
    match chaine(o.get("type"))? {
        "bascule" => {
            Some(Controle::Bascule { commande: commande_citee(o.get("commande"))?, actif: o.get("actif")?.as_bool()? })
        }
        "valeur" => Some(Controle::Valeur {
            commande: commande_citee(o.get("commande"))?,
            valeur: nombre(o.get("valeur"))?,
            bornes: None,
        }),
        "choix" => {
            let l = tableau(o.get("options")).filter(|l| (MIN_OPTIONS..=MAX_OPTIONS).contains(&l.len()))?;
            let mut options: Vec<BoutonScene> = Vec::new();
            for x in l {
                let id = commande_citee(Some(x))?;
                if options.iter().any(|b| b.commande == id) {
                    return None;
                }
                options.push(BoutonScene::simple(id));
            }
            let choisi = match o.get("choisi") {
                None | Some(Value::Null) => None,
                Some(v) => {
                    let a = chaine(Some(v))?;
                    if !options.iter().any(|b| b.commande == a) {
                        return None;
                    }
                    Some(a.to_owned())
                }
            };
            Some(Controle::Choix { options, choisi })
        }
        "action" => {
            let confirmer = match o.get("confirmer") {
                None | Some(Value::Null) => false,
                Some(v) => v.as_bool()?,
            };
            Some(Controle::Action { commande: commande_citee(o.get("commande"))?, libelle: None, confirmer })
        }
        _ => None,
    }
}

fn lire_entite(v: Option<&Value>) -> Option<Option<String>> {
    match v {
        None | Some(Value::Null) => Some(None),
        Some(v) => chaine(Some(v)).filter(|s| entite_valide(s)).map(|s| Some(s.to_owned())),
    }
}

fn lire_element(brut: &Value) -> Option<ElementRiche> {
    let o = objet(Some(brut))?;
    let composant = chaine(o.get("composant"))?;
    let id = chaine(o.get("id")).filter(|i| cle_valide(i))?.to_owned();
    let libelle = texte_facultatif(o, "libelle", borne::RICHE_LIBELLE)?;
    let piece = texte_facultatif(o, "piece", borne::RICHE_PIECE)?;
    let basculer = citation(o, "basculer")?;
    let regler = citation(o, "regler")?;
    let entite = lire_entite(o.get("entite"))?;
    let genre = lire_genre(composant, o)?;
    // Un composant connu a un nom ; un composant inconnu n'en a pas besoin pour que la carte le dise.
    let libelle = match (&genre, libelle) {
        (_, Some(l)) => l,
        (Genre::Inconnu { .. }, None) => String::new(),
        (_, None) => return None,
    };
    Some(ElementRiche { id, libelle, piece, genre, basculer, regler, entite, refus: None })
}

// --- la confrontation au manifeste ---------------------------------------------------------------------------

/// Confronte les citations de chaque élément aux commandes du manifeste. Un élément dont une citation est refusée
/// reste (avec `refus`) mais perd ses commandes : il se montre, sans geste, avec sa phrase. Ordre des vérifications :
/// `basculer`, boutons de la scène, `regler`, puis la commande de réglage qu'un thermostat exige.
#[must_use]
pub fn resoudre(elements: Vec<ElementRiche>, commandes: &[Commande]) -> Vec<ElementRiche> {
    elements.into_iter().map(|e| resoudre_un(e, commandes)).collect()
}

fn refuse(mut e: ElementRiche, code: CodeRiche, detail: &str) -> ElementRiche {
    e.refus = Some(RefusRiche { code, detail: detail.to_owned() });
    e.basculer = None;
    e.regler = None;
    match &mut e.genre {
        Genre::Variateur { variantes, .. } => variantes.clear(),
        Genre::Scene { boutons, active } => {
            boutons.clear();
            *active = None;
        }
        Genre::Thermostat { bornes, .. } => *bornes = None,
        Genre::Accessoire(a) => a.controles.clear(),
        _ => {}
    }
    e
}

/// Les contrôles d'un accessoire confrontés au manifeste : chaque commande citée doit exister et avoir la forme du
/// contrôle (sans valeur pour une bascule, un choix, une action ; à valeur pour un réglage, dont les bornes sont celles
/// du manifeste). Rend le premier refus.
fn resoudre_controles(controles: &mut [Controle], commandes: &[Commande]) -> Result<(), (CodeRiche, String)> {
    for c in controles.iter_mut() {
        match c {
            Controle::Bascule { commande, .. } => {
                verifier_bouton(commande, commandes).map_err(|code| (code, commande.clone()))?;
            }
            Controle::Valeur { commande, bornes, .. } => {
                let cmd = commandes
                    .iter()
                    .find(|k| k.id == *commande)
                    .ok_or_else(|| (CodeRiche::CommandeHorsManifeste, commande.clone()))?;
                let p =
                    cmd.parametres.values().next().ok_or_else(|| (CodeRiche::CommandeSansValeur, commande.clone()))?;
                *bornes = Some(Bornes { min: p.min(), max: p.max(), pas: p.pas() });
            }
            Controle::Choix { options, .. } => {
                for b in options.iter_mut() {
                    let cmd = verifier_bouton(&b.commande, commandes).map_err(|code| (code, b.commande.clone()))?;
                    b.libelle = Some(cmd.libelle.clone());
                }
            }
            Controle::Action { commande, libelle, .. } => {
                let cmd = verifier_bouton(commande, commandes).map_err(|code| (code, commande.clone()))?;
                *libelle = Some(cmd.libelle.clone());
            }
        }
    }
    Ok(())
}

/// Un bouton : une commande déclarée et sans valeur.
fn verifier_bouton<'a>(id: &str, commandes: &'a [Commande]) -> Result<&'a Commande, CodeRiche> {
    let c = commandes.iter().find(|c| c.id == id).ok_or(CodeRiche::CommandeHorsManifeste)?;
    if c.parametres.is_empty() { Ok(c) } else { Err(CodeRiche::CommandeAvecValeur) }
}

/// Une commande qui cite `{element.entite}` ne vaut que pour un élément qui dit une entité d'une famille déclarée. Jugé
/// ici pour que l'élément se montre sans geste, avec sa phrase, plutôt que d'échouer au toucher ; l'hôte le rejuge à
/// l'envoi, sur l'entité que la personne a vue. Premier refus dans l'ordre des citations.
fn refus_de_l_entite(e: &ElementRiche, commandes: &[Commande]) -> Option<(CodeRiche, String)> {
    let citees = e.commandes_citees();
    let sur_element =
        citees.iter().filter_map(|id| commandes.iter().find(|c| c.id == **id)).filter(|c| c.sur_element());
    for c in sur_element {
        let Some(entite) = &e.entite else { return Some((CodeRiche::EntiteManquante, c.id.clone())) };
        if !c.pilote(entite) {
            return Some((CodeRiche::EntiteHorsDomaines, c.id.clone()));
        }
    }
    None
}

fn resoudre_un(mut e: ElementRiche, commandes: &[Commande]) -> ElementRiche {
    if let Some(id) = e.basculer.clone()
        && let Err(code) = verifier_bouton(&id, commandes)
    {
        return refuse(e, code, &id);
    }
    if let Genre::Scene { boutons, .. } = &mut e.genre {
        let mut refus = None;
        for b in boutons.iter_mut() {
            match verifier_bouton(&b.commande, commandes) {
                Ok(c) => b.libelle = Some(c.libelle.clone()),
                Err(code) => {
                    refus = Some((code, b.commande.clone()));
                    break;
                }
            }
        }
        if let Some((code, id)) = refus {
            return refuse(e, code, &id);
        }
    }
    if let Genre::Accessoire(a) = &mut e.genre
        && let Err((code, id)) = resoudre_controles(&mut a.controles, commandes)
    {
        return refuse(e, code, &id);
    }
    let attendu_entier_0_100 = matches!(e.genre, Genre::Variateur { .. } | Genre::Volet { .. });
    let mut bornes_lues = None;
    if let Some(id) = e.regler.clone() {
        let Some(c) = commandes.iter().find(|c| c.id == id) else {
            return refuse(e, CodeRiche::CommandeHorsManifeste, &id);
        };
        // Une commande a un paramètre au plus (`MAX_PARAMETRES`) : `next()` est LE paramètre, ou rien.
        let Some(p) = c.parametres.values().next() else {
            return refuse(e, CodeRiche::CommandeSansValeur, &id);
        };
        if attendu_entier_0_100 && !p.est_un_pourcentage_entier() {
            return refuse(e, CodeRiche::CommandeSansValeur, &id);
        }
        bornes_lues = Some(Bornes { min: p.min(), max: p.max(), pas: p.pas() });
    }
    if let Genre::Thermostat { bornes, .. } = &mut e.genre {
        if bornes_lues.is_none() {
            return refuse(e, CodeRiche::CommandeManquante, "regler");
        }
        *bornes = bornes_lues;
    }
    if let Some((code, id)) = refus_de_l_entite(&e, commandes) {
        return refuse(e, code, &id);
    }
    // Les variantes que les commandes citées permettent.
    let (a_regler, a_basculer) = (e.regler.is_some(), e.basculer.is_some());
    if let Genre::Variateur { variantes, .. } = &mut e.genre {
        variantes.retain(|v| match v {
            Variante::Remplissage | Variante::Detaillee => a_regler,
            Variante::Interrupteur => a_basculer,
        });
    }
    e
}
