//! La CARTE DÉTAILLÉE d'un plugin (contrat v2, tâche #82, 15/12) : ce que le Dashboard ouvre en plein écran quand la
//! personne touche la tuile. Comme les commandes riches, la carte est faite de PIÈCES FERMÉES que le Dashboard dessine
//! lui-même ; la réponse n'envoie que des données bornées. Aucune mise en page libre, aucun code, aucune couleur
//! choisie par le plugin.
//!
//! Pourquoi des pièces fermées et pas un document libre (HTML, Markdown, SVG envoyé par le plugin) : un document libre
//! est une surface d'attaque (liens, images distantes, texte qui imite l'interface) et se dessine hors de la charte du
//! mur (polices, couleurs, « jamais de défilement »). Une pièce fermée se borne, se teste, et se dessine comme le reste.
//!
//! ```json
//! {"phrase": {"texte": "Tout attend la sauvegarde : reprise à", "accent": "04:41"},
//!  "frise": {"debut": 1797289200, "fin": 1797332400, "maintenant": 1797296700,
//!            "rails": [{"plages": [{"debut": 1797294600, "fin": 1797303660, "nature": "pause"}]}]},
//!  "colonnes": [{"titre": "Mac", "sous_titre": "libre", "icone": "desktopcomputer",
//!                "pieces": [{"type": "places", "places": [{"etat": "libre", "titre": "place 1"}]},
//!                           {"type": "phrase", "texte": "Personne n'attend."}]}],
//!  "pied": [{"type": "barres", "valeurs": [12, 40, null], "libelles": ["lun", "mar", "auj"], "surlignee": 2},
//!           {"type": "chiffres", "chiffres": [{"valeur": "225", "libelle": "tâches aujourd'hui"}]}]}
//! ```
//!
//! Quatre zones, chacune facultative : `phrase` (en-tête : un texte, un fragment accentué, une suite), `frise` (une
//! échelle de temps avec ses plages et l'instant présent, un ou deux rails), `colonnes` (trois au plus : titre,
//! sous-titre, icône, et jusqu'à six pièces `places`, `liste` ou `phrase`) et `pied` (trois pièces au plus : `barres`,
//! `chiffres` ou `phrase`).
//!
//! Règles de tolérance (les mêmes côté hôte, `CartePlugin.swift`, prouvées par `vecteurs/cartes.json`) :
//! - `carte` n'existe qu'à partir du schéma 2 ; absente, `null` ou d'un autre type que l'objet : pas de carte (la tuile
//!   ne s'ouvre pas), jamais un refus de la réponse ;
//! - une pièce MAL ÉCRITE (champ obligatoire absent, champ mal typé, valeur hors de sa liste fermée, élément mal écrit
//!   dans une rangée ou une liste, pièce hors de sa zone) est ÉCARTÉE seule et notée dans `ecartees`, que la carte dit
//!   en phrase. Un élément mal écrit écarte TOUTE sa pièce : une rangée de places qui en perdrait une dirait un faux
//!   nombre de places ;
//! - une pièce d'un `type` inconnu est écartée de même, notée `inconnue` (« ce Dashboard ne sait pas la dessiner ») ;
//! - un champ inconnu est ignoré ; un texte trop long est coupé (`texte::assainir`), jamais refusé ;
//! - au-delà des plafonds (deux colonnes, six pièces par colonne, trois pièces au pied, huit places, cinquante lignes),
//!   le surplus est ignoré ; les lignes d'une liste au-delà de cinquante s'ajoutent à `autres` (« + N autres ») ;
//! - une carte où rien ne se lit ni ne s'écarte n'existe pas ;
//! - `details` (une place, une ligne : 1 à 6 paires libellé/valeur montrées au toucher) se lit comme `cle` : mal écrit,
//!   il tombe SEUL (une paire mal écrite tombe seule, la place et la pièce restent), jamais un refus de la pièce ;
//! - `details` d'une pièce `barres` (17/12) : une liste parallèle aux valeurs, une entrée de paires par barre (`null` =
//!   cette barre sans détail), même tolérance ; les barres sont vingt-quatre au plus (une par heure d'une journée).

use schemars::JsonSchema;
use serde::{Serialize, Serializer};
use serde_json::{Map, Value, json};

use crate::accesseurs::{chaine, entier, nombre, objet, tableau};
use crate::texte;

/// Bornes de la carte, en scalaires Unicode pour les textes.
pub mod borne {
    /// Texte de la phrase d'en-tête ou d'une phrase simple.
    pub const PHRASE: usize = 120;
    /// Fragment accentué d'une phrase.
    pub const ACCENT: usize = 24;
    /// Suite d'une phrase, après le fragment accentué.
    pub const SUITE: usize = 60;
    /// Titre d'une colonne, d'une rangée de places, d'une liste, d'une place.
    pub const TITRE: usize = 24;
    /// Sous-titre d'une colonne.
    pub const SOUS_TITRE: usize = 48;
    /// Précision d'une place.
    pub const PRECISION_PLACE: usize = 24;
    /// Titre et précision d'une ligne de liste.
    pub const LIGNE: usize = 40;
    /// Clé d'une place ou d'une ligne : son identité d'une relecture à l'autre.
    pub const CLE: usize = 64;
    /// Durée (« 35 min », « 1 h 05 »).
    pub const DUREE: usize = 12;
    /// Pied d'une liste (« voie longue : 3 en attente »), légende des barres.
    pub const PIED: usize = 60;
    /// Libellé d'une barre (« lun », « auj »).
    pub const LIBELLE_BARRE: usize = 6;
    /// Valeur d'un chiffre.
    pub const VALEUR_CHIFFRE: usize = 12;
    /// Libellé d'un chiffre.
    pub const LIBELLE_CHIFFRE: usize = 32;
    /// Libellé d'un rail de la frise.
    pub const LIBELLE_RAIL: usize = 16;
    /// Libellé d'une plage de la frise.
    pub const LIBELLE_PLAGE: usize = 24;
    /// Nom d'une pièce inconnue, tel que la carte le répète.
    pub const PIECE_INCONNUE: usize = 24;
    /// Colonnes.
    pub const COLONNES: usize = 3;
    /// Pièces d'une colonne.
    pub const PIECES_COLONNE: usize = 6;
    /// Pièces du pied.
    pub const PIECES_PIED: usize = 3;
    /// Places d'une rangée.
    pub const PLACES: usize = 8;
    /// Lignes d'une liste gardées ; les suivantes s'ajoutent à `autres`.
    pub const LIGNES: usize = 50;
    /// Étiquettes d'une ligne.
    pub const ETIQUETTES: usize = 3;
    /// Barres : vingt-quatre (17/12), pour une barre par heure des dernières 24 h ; au-delà de quatorze, l'hôte les dessine
    /// plus étroites.
    pub const BARRES: usize = 24;
    /// Chiffres.
    pub const CHIFFRES: usize = 4;
    /// Rails de la frise.
    pub const RAILS: usize = 2;
    /// Plages d'un rail.
    pub const PLAGES: usize = 6;
    /// Pièces écartées notées (au-delà, elles ne sont plus nommées).
    pub const ECARTEES: usize = 8;
    /// Étendue de la frise : quarante-huit heures au plus.
    pub const FRISE_S: i64 = 172_800;
    /// Rang d'une ligne : de 1 à 9 999.
    pub const RANG_MAX: i64 = 9_999;
    /// `autres` d'une liste : un million au plus.
    pub const AUTRES_MAX: i64 = 1_000_000;
    /// Paires de détail d'une place ou d'une ligne (les suivantes sont ignorées).
    pub const DETAILS: usize = 6;
    /// Libellé d'une paire de détail (« mémoire »).
    pub const LIBELLE_DETAIL: usize = 16;
    /// Valeur d'une paire de détail (« pic 3,1 Go (mesuré) »).
    pub const VALEUR_DETAIL: usize = 40;
}

/// Les icônes qu'une colonne, une place ou une ligne peut demander : une liste FERMÉE de SF Symbols. Un autre nom n'est
/// pas une faute : l'élément se dessine sans icône. Même liste que `CartePlugin.icones` côté hôte (le vecteur
/// `cartes.json` la compare des deux côtés, et l'app vérifie que chacune existe sur ce Mac).
pub const ICONES: [&str; 20] = [
    "desktopcomputer",
    "server.rack",
    "laptopcomputer",
    "externaldrive.fill",
    "cpu",
    "memorychip",
    "clock",
    "hourglass",
    "bolt.fill",
    "shippingbox.fill",
    "hammer.fill",
    "testtube.2",
    "terminal.fill",
    "gearshape.fill",
    "cube.fill",
    "folder.fill",
    "network",
    "pause.circle.fill",
    "moon.fill",
    "photo.fill",
];

/// L'état d'une place : du libre à la panne. Le Dashboard choisit le dessin (pointillé, plein, cerné, grisé).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EtatPlace {
    /// Personne ne la tient.
    Libre,
    /// Tenue, rien à signaler.
    Prise,
    /// Tenue, à regarder (une détention longue).
    Surveiller,
    /// Tenue par quelque chose qui ne répond plus (un processus arrêté).
    Panne,
    /// Tenue par quelque chose de suspendu (Ctrl-Z) : ne compte pas comme bloquant.
    Suspendue,
    /// On ne sait pas (une fiche illisible) : jamais dessinée comme libre.
    Inconnue,
}

impl EtatPlace {
    /// Tous, dans l'ordre du contrat.
    pub const TOUS: [EtatPlace; 6] = [
        EtatPlace::Libre,
        EtatPlace::Prise,
        EtatPlace::Surveiller,
        EtatPlace::Panne,
        EtatPlace::Suspendue,
        EtatPlace::Inconnue,
    ];

    /// L'écriture de l'état dans le contrat.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            EtatPlace::Libre => "libre",
            EtatPlace::Prise => "prise",
            EtatPlace::Surveiller => "surveiller",
            EtatPlace::Panne => "panne",
            EtatPlace::Suspendue => "suspendue",
            EtatPlace::Inconnue => "inconnue",
        }
    }

    /// Retrouve un état depuis son écriture exacte.
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<EtatPlace> {
        Self::TOUS.into_iter().find(|e| e.as_str() == s)
    }
}

/// Les étiquettes qu'une ligne de liste peut porter : une liste FERMÉE dont le Dashboard écrit le texte et le symbole.
/// Une étiquette d'un autre nom est ignorée (une version future du contrat), jamais une faute.
pub const ETIQUETTES: [&str; 7] = ["priorite", "court", "suspendu", "longue", "a_vide", "pret", "equite"];

/// Le statut d'une ligne ou d'une phrase : le vocabulaire des statuts du contrat.
pub const STATUTS: [&str; 4] = ["ok", "warn", "fail", "unknown"];

/// La nature d'une plage de la frise : certaine, ou peut-être prolongée (dessinée plus pâle).
pub const NATURES: [&str; 2] = ["pause", "incertaine"];

/// Une phrase : un texte, un fragment accentué, une suite. Le Dashboard les joint par une espace (sauf devant une
/// ponctuation fermante) : le plugin n'a pas à compter sur une espace de bord, que l'assainissement retire.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Phrase {
    /// Le texte (obligatoire, non vide).
    pub texte: String,
    /// Le fragment accentué (en terracotta), après le texte.
    pub accent: Option<String>,
    /// La suite, après le fragment.
    pub suite: Option<String>,
    /// Le statut que la phrase porte (son pictogramme) ; seulement pour une phrase simple.
    pub statut: Option<String>,
}

/// Une plage de la frise.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Plage {
    /// Début (epoch, secondes).
    pub debut: i64,
    /// Fin (epoch), strictement après le début.
    pub fin: i64,
    /// `pause` ou `incertaine`.
    pub nature: String,
    /// Un libellé (« sauvegarde »).
    pub libelle: Option<String>,
}

/// Un rail de la frise : un libellé facultatif (quand il y en a deux) et ses plages.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Rail {
    /// « Mac », « Serveur ».
    pub libelle: Option<String>,
    /// Les plages, dans l'ordre de la réponse.
    pub plages: Vec<Plage>,
}

/// Une échelle de temps.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Frise {
    /// Début de l'échelle (epoch).
    pub debut: i64,
    /// Fin de l'échelle (epoch), de 1 s à 48 h après le début.
    pub fin: i64,
    /// L'instant présent, dessiné s'il tombe dans l'échelle.
    pub maintenant: Option<i64>,
    /// Un ou deux rails.
    pub rails: Vec<Rail>,
}

/// Une paire du DÉTAIL d'une place ou d'une ligne : ce que le Dashboard montre dans un petit panneau quand la personne
/// touche l'élément (« projet : Atlas », « mémoire : pic 3,1 Go »). Le plugin n'écrit que des données ; le panneau, sa
/// place, son mouvement et sa fermeture sont ceux de l'hôte.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Detail {
    /// Ce que la valeur mesure (16 caractères au plus).
    pub libelle: String,
    /// La valeur, telle quelle (40 caractères au plus).
    pub valeur: String,
}

impl Detail {
    /// Une paire.
    #[must_use]
    pub fn nouveau(libelle: impl Into<String>, valeur: impl Into<String>) -> Self {
        Self { libelle: libelle.into(), valeur: valeur.into() }
    }
}

/// Une place d'une rangée.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Place {
    /// Son identité d'une relecture à l'autre (facultative, 64 caractères au plus) : l'hôte la suit pour faire
    /// glisser, arriver ou partir CETTE place (un travail, une session), jamais celle qui prend son rang.
    pub cle: Option<String>,
    /// Son état.
    pub etat: EtatPlace,
    /// Qui la tient (« Atlas ») ou son nom (« place 1 »).
    pub titre: Option<String>,
    /// Une précision (« cargo », « prêtée »).
    pub precision: Option<String>,
    /// Depuis combien de temps (« 12 min »).
    pub duree: Option<String>,
    /// Une icône de la liste fermée.
    pub icone: Option<String>,
    /// Une place courte (dessinée plus étroite).
    pub courte: bool,
    /// Ce que le panneau de détail montre au toucher (0 à 6 paires) ; vide : la place ne se touche pas.
    pub details: Vec<Detail>,
}

/// Une ligne d'une liste.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Ligne {
    /// Son identité d'une relecture à l'autre (facultative, 64 caractères au plus), comme `Place::cle`.
    pub cle: Option<String>,
    /// Son rang (1 à 9 999).
    pub rang: Option<i64>,
    /// Une icône de la liste fermée.
    pub icone: Option<String>,
    /// Le titre (obligatoire).
    pub titre: String,
    /// La précision, après le titre.
    pub precision: Option<String>,
    /// Les étiquettes reconnues, dans l'ordre de la réponse, sans doublon.
    pub etiquettes: Vec<String>,
    /// Depuis combien de temps.
    pub duree: Option<String>,
    /// Le statut de la ligne.
    pub statut: Option<String>,
    /// Ce que le panneau de détail montre au toucher (0 à 6 paires) ; vide : la ligne ne se touche pas.
    pub details: Vec<Detail>,
}

/// Un chiffre du pied.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Chiffre {
    /// La valeur, telle quelle (« 1 h 00 »).
    pub valeur: String,
    /// Ce qu'elle mesure.
    pub libelle: String,
}

/// Une pièce, d'une liste fermée.
#[derive(Debug, Clone, PartialEq)]
pub enum Piece {
    /// Une rangée de places (colonne).
    Places {
        /// Un titre de groupe (« voie longue »).
        titre: Option<String>,
        /// De une à huit places.
        places: Vec<Place>,
    },
    /// Une liste ordonnée (colonne).
    Liste {
        /// Un titre de groupe.
        titre: Option<String>,
        /// Jusqu'à cinquante lignes.
        lignes: Vec<Ligne>,
        /// Combien d'autres lignes la réponse n'écrit pas (plus celles au-delà de cinquante).
        autres: i64,
        /// Une phrase sous la liste.
        pied: Option<String>,
    },
    /// Une phrase simple (colonne ou pied).
    Phrase(Phrase),
    /// Des barres (pied) : `None` = non mesuré, jamais dessiné comme zéro.
    Barres {
        /// Une à vingt-quatre valeurs, chacune positive ou `null`.
        valeurs: Vec<Option<f64>>,
        /// Leurs libellés (autant que de valeurs), s'il y en a.
        libelles: Option<Vec<String>>,
        /// L'indice de la barre surlignée.
        surlignee: Option<i64>,
        /// Une légende.
        legende: Option<String>,
        /// (17/12) Le détail de chaque barre, montré au survol et au toucher : vide = aucune barre n'en porte ; sinon
        /// exactement une entrée par valeur, vide pour une barre sans détail.
        details: Vec<Vec<Detail>>,
    },
    /// Des chiffres (pied).
    Chiffres(Vec<Chiffre>),
}

impl Piece {
    /// Le nom du type dans le contrat.
    #[must_use]
    pub const fn type_(&self) -> &'static str {
        match self {
            Piece::Places { .. } => "places",
            Piece::Liste { .. } => "liste",
            Piece::Phrase(_) => "phrase",
            Piece::Barres { .. } => "barres",
            Piece::Chiffres(_) => "chiffres",
        }
    }
}

/// Une colonne.
#[derive(Debug, Clone, PartialEq)]
pub struct Colonne {
    /// Le titre (obligatoire).
    pub titre: String,
    /// Le sous-titre, à côté du titre.
    pub sous_titre: Option<String>,
    /// Une icône de la liste fermée.
    pub icone: Option<String>,
    /// Les pièces gardées (`places`, `liste`, `phrase`).
    pub pieces: Vec<Piece>,
}

/// Une pièce écartée : sa zone, son nom, et si elle est inconnue (sinon : mal écrite).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Ecartee {
    /// `phrase`, `frise`, `colonne` ou `pied`.
    pub zone: String,
    /// Le type de la pièce (assaini, borné), ou le nom de la zone pour une phrase, une frise ou une colonne.
    pub piece: String,
    /// Vrai : un type que ce Dashboard ne connaît pas ; faux : une pièce mal écrite ou hors de sa zone.
    pub inconnue: bool,
}

impl Ecartee {
    /// La phrase dite à la personne, au pied de la carte.
    #[must_use]
    pub fn phrase(&self) -> String {
        if self.inconnue {
            format!("Une pièce « {} » est inconnue de ce Dashboard : elle n'est pas dessinée.", self.piece)
        } else {
            format!("Une pièce « {} » est mal écrite par le plugin : elle est écartée.", self.piece)
        }
    }
}

/// La carte lue.
#[derive(Debug, Clone, PartialEq)]
pub struct Carte {
    /// La phrase d'en-tête.
    pub phrase: Option<Phrase>,
    /// La frise.
    pub frise: Option<Frise>,
    /// Zéro à deux colonnes.
    pub colonnes: Vec<Colonne>,
    /// Zéro à trois pièces de pied.
    pub pied: Vec<Piece>,
    /// Les pièces écartées, dans l'ordre de lecture (huit au plus).
    pub ecartees: Vec<Ecartee>,
}

impl Carte {
    /// Une carte vide, à remplir par un plugin Rust.
    #[must_use]
    pub fn nouvelle() -> Self {
        Self { phrase: None, frise: None, colonnes: Vec::new(), pied: Vec::new(), ecartees: Vec::new() }
    }

    /// L'arbre JSON canonique : ce que les vecteurs d'or comparent (`ecartees`, `colonnes`, `pied`, `etiquettes`,
    /// `courte` et `autres` toujours écrits).
    #[must_use]
    pub fn en_json(&self) -> Value {
        let mut o = Map::new();
        if let Some(p) = &self.phrase {
            o.insert("phrase".to_owned(), phrase_en_json(p, false));
        }
        if let Some(f) = &self.frise {
            o.insert("frise".to_owned(), frise_en_json(f));
        }
        o.insert("colonnes".to_owned(), Value::Array(self.colonnes.iter().map(colonne_en_json).collect()));
        o.insert("pied".to_owned(), Value::Array(self.pied.iter().map(piece_en_json).collect()));
        o.insert(
            "ecartees".to_owned(),
            Value::Array(
                self.ecartees
                    .iter()
                    .map(|e| json!({"zone": e.zone, "piece": e.piece, "inconnue": e.inconnue}))
                    .collect(),
            ),
        );
        Value::Object(o)
    }

    /// Ce qu'un PLUGIN écrit : la forme canonique, moins ce que seul l'hôte note (`ecartees`) et moins les valeurs par
    /// défaut (listes vides, `courte: false`, `autres: 0`). `lire` la relit à l'identique.
    #[must_use]
    pub fn en_json_ecrit(&self) -> Value {
        let mut v = self.en_json();
        if let Value::Object(o) = &mut v {
            o.remove("ecartees");
            for cle in ["colonnes", "pied"] {
                if o.get(cle).and_then(Value::as_array).is_some_and(Vec::is_empty) {
                    o.remove(cle);
                }
            }
            if let Some(Value::Array(colonnes)) = o.get_mut("colonnes") {
                for c in colonnes {
                    if let Some(Value::Array(pieces)) = c.get_mut("pieces") {
                        pieces.iter_mut().for_each(piece_ecrite);
                    }
                }
            }
            if let Some(Value::Array(pieces)) = o.get_mut("pied") {
                pieces.iter_mut().for_each(piece_ecrite);
            }
        }
        v
    }
}

impl Default for Carte {
    fn default() -> Self {
        Self::nouvelle()
    }
}

impl Serialize for Carte {
    /// La forme écrite par un plugin (`en_json_ecrit`) : celle que `lire` relit.
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        self.en_json_ecrit().serialize(s)
    }
}

fn inserer(o: &mut Map<String, Value>, cle: &str, v: Option<&String>) {
    if let Some(v) = v {
        o.insert(cle.to_owned(), json!(v));
    }
}

/// `details` n'est écrit que s'il a des paires : une carte d'avant le champ garde exactement sa forme canonique.
fn inserer_details(o: &mut Map<String, Value>, details: &[Detail]) {
    if !details.is_empty() {
        let paires: Vec<Value> = details.iter().map(|d| json!({"libelle": d.libelle, "valeur": d.valeur})).collect();
        o.insert("details".to_owned(), Value::Array(paires));
    }
}

fn phrase_en_json(p: &Phrase, piece: bool) -> Value {
    let mut o = Map::new();
    if piece {
        o.insert("type".to_owned(), json!("phrase"));
    }
    o.insert("texte".to_owned(), json!(p.texte));
    inserer(&mut o, "accent", p.accent.as_ref());
    inserer(&mut o, "suite", p.suite.as_ref());
    inserer(&mut o, "statut", p.statut.as_ref());
    Value::Object(o)
}

fn frise_en_json(f: &Frise) -> Value {
    let mut o = Map::new();
    o.insert("debut".to_owned(), json!(f.debut));
    o.insert("fin".to_owned(), json!(f.fin));
    if let Some(m) = f.maintenant {
        o.insert("maintenant".to_owned(), json!(m));
    }
    let rails: Vec<Value> = f
        .rails
        .iter()
        .map(|r| {
            let mut x = Map::new();
            inserer(&mut x, "libelle", r.libelle.as_ref());
            let plages: Vec<Value> = r
                .plages
                .iter()
                .map(|p| {
                    let mut y = Map::new();
                    y.insert("debut".to_owned(), json!(p.debut));
                    y.insert("fin".to_owned(), json!(p.fin));
                    y.insert("nature".to_owned(), json!(p.nature));
                    inserer(&mut y, "libelle", p.libelle.as_ref());
                    Value::Object(y)
                })
                .collect();
            x.insert("plages".to_owned(), Value::Array(plages));
            Value::Object(x)
        })
        .collect();
    o.insert("rails".to_owned(), Value::Array(rails));
    Value::Object(o)
}

fn colonne_en_json(c: &Colonne) -> Value {
    let mut o = Map::new();
    o.insert("titre".to_owned(), json!(c.titre));
    inserer(&mut o, "sous_titre", c.sous_titre.as_ref());
    inserer(&mut o, "icone", c.icone.as_ref());
    o.insert("pieces".to_owned(), Value::Array(c.pieces.iter().map(piece_en_json).collect()));
    Value::Object(o)
}

fn piece_en_json(p: &Piece) -> Value {
    match p {
        Piece::Phrase(ph) => phrase_en_json(ph, true),
        Piece::Places { titre, places } => {
            let mut o = Map::new();
            o.insert("type".to_owned(), json!("places"));
            inserer(&mut o, "titre", titre.as_ref());
            let places: Vec<Value> = places
                .iter()
                .map(|pl| {
                    let mut x = Map::new();
                    inserer(&mut x, "cle", pl.cle.as_ref());
                    x.insert("etat".to_owned(), json!(pl.etat.as_str()));
                    inserer(&mut x, "titre", pl.titre.as_ref());
                    inserer(&mut x, "precision", pl.precision.as_ref());
                    inserer(&mut x, "duree", pl.duree.as_ref());
                    inserer(&mut x, "icone", pl.icone.as_ref());
                    x.insert("courte".to_owned(), json!(pl.courte));
                    inserer_details(&mut x, &pl.details);
                    Value::Object(x)
                })
                .collect();
            o.insert("places".to_owned(), Value::Array(places));
            Value::Object(o)
        }
        Piece::Liste { titre, lignes, autres, pied } => {
            let mut o = Map::new();
            o.insert("type".to_owned(), json!("liste"));
            inserer(&mut o, "titre", titre.as_ref());
            let lignes: Vec<Value> = lignes
                .iter()
                .map(|l| {
                    let mut x = Map::new();
                    inserer(&mut x, "cle", l.cle.as_ref());
                    if let Some(r) = l.rang {
                        x.insert("rang".to_owned(), json!(r));
                    }
                    inserer(&mut x, "icone", l.icone.as_ref());
                    x.insert("titre".to_owned(), json!(l.titre));
                    inserer(&mut x, "precision", l.precision.as_ref());
                    x.insert("etiquettes".to_owned(), json!(l.etiquettes));
                    inserer(&mut x, "duree", l.duree.as_ref());
                    inserer(&mut x, "statut", l.statut.as_ref());
                    inserer_details(&mut x, &l.details);
                    Value::Object(x)
                })
                .collect();
            o.insert("lignes".to_owned(), Value::Array(lignes));
            o.insert("autres".to_owned(), json!(autres));
            inserer(&mut o, "pied", pied.as_ref());
            Value::Object(o)
        }
        Piece::Barres { valeurs, libelles, surlignee, legende, details } => {
            let mut o = Map::new();
            o.insert("type".to_owned(), json!("barres"));
            o.insert("valeurs".to_owned(), json!(valeurs));
            if let Some(l) = libelles {
                o.insert("libelles".to_owned(), json!(l));
            }
            if let Some(s) = surlignee {
                o.insert("surlignee".to_owned(), json!(s));
            }
            inserer(&mut o, "legende", legende.as_ref());
            // Écrit seulement si une barre en porte : une carte d'avant le champ garde exactement sa forme canonique.
            if details.iter().any(|d| !d.is_empty()) {
                let par_barre: Vec<Value> = details
                    .iter()
                    .map(|d| {
                        if d.is_empty() {
                            Value::Null
                        } else {
                            Value::Array(d.iter().map(|p| json!({"libelle": p.libelle, "valeur": p.valeur})).collect())
                        }
                    })
                    .collect();
                o.insert("details".to_owned(), Value::Array(par_barre));
            }
            Value::Object(o)
        }
        Piece::Chiffres(chiffres) => {
            let c: Vec<Value> = chiffres.iter().map(|c| json!({"valeur": c.valeur, "libelle": c.libelle})).collect();
            json!({"type": "chiffres", "chiffres": c})
        }
    }
}

/// Une pièce canonique ramenée à ce qu'un plugin écrit (valeurs par défaut retirées).
fn piece_ecrite(p: &mut Value) {
    let Value::Object(o) = p else { return };
    if o.get("autres") == Some(&json!(0)) {
        o.remove("autres");
    }
    for cle in ["places", "lignes"] {
        if let Some(Value::Array(elements)) = o.get_mut(cle) {
            for e in elements {
                if let Value::Object(x) = e {
                    if x.get("courte") == Some(&json!(false)) {
                        x.remove("courte");
                    }
                    if x.get("etiquettes").and_then(Value::as_array).is_some_and(Vec::is_empty) {
                        x.remove("etiquettes");
                    }
                }
            }
        }
    }
}

// --- la lecture ----------------------------------------------------------------------------------------------

/// Un texte facultatif : absent ou `null` = `Some(None)` ; mal typé = `None` (la pièce est écartée) ; vide une fois
/// assaini = `Some(None)`.
fn texte_facultatif(o: &Map<String, Value>, cle: &str, max: usize) -> Option<Option<String>> {
    match o.get(cle) {
        None | Some(Value::Null) => Some(None),
        Some(brut) => {
            let propre = texte::assainir_ligne(chaine(Some(brut))?, max);
            Some(if propre.is_empty() { None } else { Some(propre) })
        }
    }
}

/// Un texte obligatoire : absent, mal typé ou vide une fois assaini = `None`.
fn texte_requis(o: &Map<String, Value>, cle: &str, max: usize) -> Option<String> {
    texte_facultatif(o, cle, max)?
}

/// Une valeur d'une liste fermée : absente ou `null` = `Some(None)` ; mal typée ou hors de la liste = `None`.
fn ferme(o: &Map<String, Value>, cle: &str, liste: &[&str]) -> Option<Option<String>> {
    match o.get(cle) {
        None | Some(Value::Null) => Some(None),
        Some(v) => {
            let s = chaine(Some(v))?;
            liste.contains(&s).then(|| Some(s.to_owned()))
        }
    }
}

/// Une icône : absente, `null` ou hors de la liste fermée = pas d'icône ; mal typée = `None` (pièce écartée).
fn icone(o: &Map<String, Value>) -> Option<Option<String>> {
    match o.get("icone") {
        None | Some(Value::Null) => Some(None),
        Some(v) => {
            let s = chaine(Some(v))?;
            Some(ICONES.contains(&s).then(|| s.to_owned()))
        }
    }
}

/// La clé d'une place ou d'une ligne : une chaîne de 64 caractères au plus (assainie). Une clé absente, mal typée,
/// vide ou TROP LONGUE est écartée SEULE : la pièce reste, la place ou la ligne n'a simplement pas d'identité écrite
/// (l'hôte en calcule une de repli). Jamais tronquée : deux clés longues qui ne diffèrent qu'après la borne se
/// confondraient et un travail en prendrait un autre.
fn cle(o: &Map<String, Value>) -> Option<String> {
    let brut = chaine(o.get("cle"))?;
    if brut.chars().count() > borne::CLE {
        return None;
    }
    let propre = texte::assainir_ligne(brut, borne::CLE);
    (!propre.is_empty()).then_some(propre)
}

/// Le détail d'une place ou d'une ligne, lu comme `cle` : absent, `null` ou d'un autre type que la liste = aucun détail ;
/// une paire mal écrite (pas un objet, libellé ou valeur absent, mal typé ou vide une fois assaini) tombe SEULE ; six
/// paires au plus, les suivantes ignorées. Jamais un refus de la pièce : un détail est un supplément, la place reste vraie
/// sans lui.
fn details(o: &Map<String, Value>) -> Vec<Detail> {
    paires(o.get("details"))
}

/// Une liste de paires de détail (voir [`details`]) : autre chose qu'une liste = aucune paire.
fn paires(v: Option<&Value>) -> Vec<Detail> {
    let Some(l) = tableau(v) else { return Vec::new() };
    l.iter()
        .filter_map(|p| {
            let p = objet(Some(p))?;
            Some(Detail {
                libelle: texte_requis(p, "libelle", borne::LIBELLE_DETAIL)?,
                valeur: texte_requis(p, "valeur", borne::VALEUR_DETAIL)?,
            })
        })
        .take(borne::DETAILS)
        .collect()
}

/// Une même clé deux fois dans une pièce : les suivantes perdent la leur (l'hôte ne reçoit jamais deux éléments de
/// même identité, qui feraient glisser l'un pour l'autre).
fn sans_doublons<'a>(cles: impl Iterator<Item = &'a mut Option<String>>) {
    let mut vues: Vec<String> = Vec::new();
    for c in cles {
        match c {
            Some(v) if vues.contains(v) => *c = None,
            Some(v) => vues.push(v.clone()),
            None => {}
        }
    }
}

/// Un booléen facultatif (absent ou `null` = faux) ; mal typé = `None`.
fn booleen(o: &Map<String, Value>, cle: &str) -> Option<bool> {
    match o.get(cle) {
        None | Some(Value::Null) => Some(false),
        Some(v) => v.as_bool(),
    }
}

/// Un instant : un entier positif ou nul.
fn instant(v: Option<&Value>) -> Option<i64> {
    entier(v).filter(|n| *n >= 0)
}

fn lire_phrase(o: &Map<String, Value>, avec_statut: bool) -> Option<Phrase> {
    let statut = if avec_statut { ferme(o, "statut", &STATUTS)? } else { None };
    Some(Phrase {
        texte: texte_requis(o, "texte", borne::PHRASE)?,
        accent: texte_facultatif(o, "accent", borne::ACCENT)?,
        suite: texte_facultatif(o, "suite", borne::SUITE)?,
        statut,
    })
}

fn lire_frise(o: &Map<String, Value>) -> Option<Frise> {
    let debut = instant(o.get("debut"))?;
    let fin = instant(o.get("fin"))?;
    if fin <= debut || fin - debut > borne::FRISE_S {
        return None;
    }
    let maintenant = match o.get("maintenant") {
        None | Some(Value::Null) => None,
        v => Some(instant(v)?),
    };
    let liste = tableau(o.get("rails")).filter(|l| (1..=borne::RAILS).contains(&l.len()))?;
    let mut rails = Vec::new();
    for r in liste {
        let r = objet(Some(r))?;
        let plages_brutes = tableau(r.get("plages")).filter(|l| l.len() <= borne::PLAGES)?;
        let mut plages = Vec::new();
        for p in plages_brutes {
            let p = objet(Some(p))?;
            let (d, f) = (instant(p.get("debut"))?, instant(p.get("fin"))?);
            if f <= d {
                return None;
            }
            plages.push(Plage {
                debut: d,
                fin: f,
                nature: ferme(p, "nature", &NATURES)?.unwrap_or_else(|| "pause".to_owned()),
                libelle: texte_facultatif(p, "libelle", borne::LIBELLE_PLAGE)?,
            });
        }
        rails.push(Rail { libelle: texte_facultatif(r, "libelle", borne::LIBELLE_RAIL)?, plages });
    }
    Some(Frise { debut, fin, maintenant, rails })
}

fn lire_place(v: &Value) -> Option<Place> {
    let o = objet(Some(v))?;
    Some(Place {
        cle: cle(o),
        etat: EtatPlace::depuis_str(chaine(o.get("etat"))?)?,
        titre: texte_facultatif(o, "titre", borne::TITRE)?,
        precision: texte_facultatif(o, "precision", borne::PRECISION_PLACE)?,
        duree: texte_facultatif(o, "duree", borne::DUREE)?,
        icone: icone(o)?,
        courte: booleen(o, "courte")?,
        details: details(o),
    })
}

fn lire_ligne(v: &Value) -> Option<Ligne> {
    let o = objet(Some(v))?;
    let rang = match o.get("rang") {
        None | Some(Value::Null) => None,
        v => Some(entier(v).filter(|r| (1..=borne::RANG_MAX).contains(r))?),
    };
    let mut etiquettes: Vec<String> = Vec::new();
    match o.get("etiquettes") {
        None | Some(Value::Null) => {}
        Some(v) => {
            let l = tableau(Some(v))?;
            for e in l {
                let e = chaine(Some(e))?;
                if ETIQUETTES.contains(&e) && !etiquettes.iter().any(|x| x == e) && etiquettes.len() < borne::ETIQUETTES {
                    etiquettes.push(e.to_owned());
                }
            }
        }
    }
    Some(Ligne {
        cle: cle(o),
        rang,
        icone: icone(o)?,
        titre: texte_requis(o, "titre", borne::LIGNE)?,
        precision: texte_facultatif(o, "precision", borne::LIGNE)?,
        etiquettes,
        duree: texte_facultatif(o, "duree", borne::DUREE)?,
        statut: ferme(o, "statut", &STATUTS)?,
        details: details(o),
    })
}

/// Ce qu'une pièce lue est devenue.
enum Lue {
    Piece(Piece),
    /// Mal écrite (son type est connu).
    MalEcrite(String),
    /// D'un type inconnu.
    Inconnue(String),
}

fn lire_piece(v: &Value) -> Lue {
    let Some(o) = objet(Some(v)) else { return Lue::MalEcrite("?".to_owned()) };
    let Some(type_) = chaine(o.get("type")) else { return Lue::MalEcrite("?".to_owned()) };
    let lue = match type_ {
        "places" => lire_places(o),
        "liste" => lire_liste(o),
        "phrase" => lire_phrase(o, true).map(Piece::Phrase),
        "barres" => lire_barres(o),
        "chiffres" => lire_chiffres(o),
        autre => return Lue::Inconnue(nom_de_piece(autre)),
    };
    lue.map_or_else(|| Lue::MalEcrite(type_.to_owned()), Lue::Piece)
}

fn nom_de_piece(brut: &str) -> String {
    let n = texte::assainir_ligne(brut, borne::PIECE_INCONNUE);
    if n.is_empty() { "?".to_owned() } else { n }
}

fn lire_places(o: &Map<String, Value>) -> Option<Piece> {
    let l = tableau(o.get("places")).filter(|l| !l.is_empty())?;
    let mut places = l.iter().take(borne::PLACES).map(lire_place).collect::<Option<Vec<_>>>()?;
    sans_doublons(places.iter_mut().map(|p| &mut p.cle));
    Some(Piece::Places { titre: texte_facultatif(o, "titre", borne::TITRE)?, places })
}

fn lire_liste(o: &Map<String, Value>) -> Option<Piece> {
    let l = tableau(o.get("lignes"))?;
    let mut lignes = l.iter().take(borne::LIGNES).map(lire_ligne).collect::<Option<Vec<_>>>()?;
    sans_doublons(lignes.iter_mut().map(|l| &mut l.cle));
    let autres_ecrits = match o.get("autres") {
        None | Some(Value::Null) => 0,
        v => entier(v).filter(|n| (0..=borne::AUTRES_MAX).contains(n))?,
    };
    // Les lignes au-delà de cinquante ne sont pas dessinées, mais elles existent : « + N autres » les compte.
    let au_dela = i64::try_from(l.len().saturating_sub(borne::LIGNES)).unwrap_or(borne::AUTRES_MAX);
    Some(Piece::Liste {
        titre: texte_facultatif(o, "titre", borne::TITRE)?,
        lignes,
        autres: (autres_ecrits + au_dela).min(borne::AUTRES_MAX),
        pied: texte_facultatif(o, "pied", borne::PIED)?,
    })
}

fn lire_barres(o: &Map<String, Value>) -> Option<Piece> {
    let l = tableau(o.get("valeurs")).filter(|l| (1..=borne::BARRES).contains(&l.len()))?;
    let mut valeurs = Vec::new();
    for v in l {
        valeurs.push(match v {
            Value::Null => None,
            v => Some(nombre(Some(v)).filter(|n| n.is_finite() && *n >= 0.0)?),
        });
    }
    let libelles = match o.get("libelles") {
        None | Some(Value::Null) => None,
        Some(v) => {
            let l = tableau(Some(v)).filter(|l| l.len() == valeurs.len())?;
            Some(
                l.iter()
                    .map(|x| chaine(Some(x)).map(|s| texte::assainir_ligne(s, borne::LIBELLE_BARRE)))
                    .collect::<Option<Vec<_>>>()?,
            )
        }
    };
    let surlignee = match o.get("surlignee") {
        None | Some(Value::Null) => None,
        v => Some(entier(v).filter(|i| *i >= 0 && usize::try_from(*i).is_ok_and(|i| i < valeurs.len()))?),
    };
    let details = details_barres(o.get("details"), valeurs.len());
    Some(Piece::Barres { valeurs, libelles, surlignee, legende: texte_facultatif(o, "legende", borne::PIED)?, details })
}

/// Le détail des barres (17/12), lu comme celui d'une place : jamais un refus de la pièce. Une liste parallèle aux
/// valeurs : chaque entrée est la liste des paires d'UNE barre (`null`, autre type ou mal écrite = cette barre sans
/// détail, ses paires mal écrites tombent seules) ; les entrées au-delà des valeurs sont ignorées, celles qui manquent sont
/// des barres sans détail. Autre chose qu'une liste, ou aucune paire lue : aucun détail (vide).
fn details_barres(v: Option<&Value>, n: usize) -> Vec<Vec<Detail>> {
    let Some(l) = tableau(v) else { return Vec::new() };
    let mut lus: Vec<Vec<Detail>> = l.iter().take(n).map(|x| paires(Some(x))).collect();
    if lus.iter().all(Vec::is_empty) {
        return Vec::new();
    }
    lus.resize(n, Vec::new());
    lus
}

fn lire_chiffres(o: &Map<String, Value>) -> Option<Piece> {
    let l = tableau(o.get("chiffres")).filter(|l| (1..=borne::CHIFFRES).contains(&l.len()))?;
    let chiffres = l
        .iter()
        .map(|c| {
            let c = objet(Some(c))?;
            Some(Chiffre {
                valeur: texte_requis(c, "valeur", borne::VALEUR_CHIFFRE)?,
                libelle: texte_requis(c, "libelle", borne::LIBELLE_CHIFFRE)?,
            })
        })
        .collect::<Option<Vec<_>>>()?;
    Some(Piece::Chiffres(chiffres))
}

/// Lit le champ `carte` d'une réponse de schéma 2. Voir les règles en tête du module.
#[must_use]
pub fn lire(brut: Option<&Value>) -> Option<Carte> {
    fn ecarter(carte: &mut Carte, zone: &str, piece: String, inconnue: bool) {
        if carte.ecartees.len() < borne::ECARTEES {
            carte.ecartees.push(Ecartee { zone: zone.to_owned(), piece, inconnue });
        }
    }
    let o = objet(brut)?;
    let mut carte = Carte::nouvelle();
    match o.get("phrase") {
        None | Some(Value::Null) => {}
        Some(v) => match objet(Some(v)).and_then(|p| lire_phrase(p, false)) {
            Some(p) => carte.phrase = Some(p),
            None => ecarter(&mut carte, "phrase", "phrase".to_owned(), false),
        },
    }
    match o.get("frise") {
        None | Some(Value::Null) => {}
        Some(v) => match objet(Some(v)).and_then(lire_frise) {
            Some(f) => carte.frise = Some(f),
            None => ecarter(&mut carte, "frise", "frise".to_owned(), false),
        },
    }
    if let Some(colonnes) = tableau(o.get("colonnes")) {
        for c in colonnes.iter().take(borne::COLONNES) {
            let Some(c) = objet(Some(c)) else {
                ecarter(&mut carte, "colonne", "colonne".to_owned(), false);
                continue;
            };
            let entete = (|| {
                Some((texte_requis(c, "titre", borne::TITRE)?, texte_facultatif(c, "sous_titre", borne::SOUS_TITRE)?, icone(c)?))
            })();
            let (Some((titre, sous_titre, icone)), Some(brutes)) = (entete, tableau(c.get("pieces"))) else {
                ecarter(&mut carte, "colonne", "colonne".to_owned(), false);
                continue;
            };
            let mut pieces = Vec::new();
            for p in brutes.iter().take(borne::PIECES_COLONNE) {
                match lire_piece(p) {
                    Lue::Piece(piece @ (Piece::Places { .. } | Piece::Liste { .. } | Piece::Phrase(_))) => pieces.push(piece),
                    // Des barres ou des chiffres dans une colonne : hors de leur zone, écartés.
                    Lue::Piece(autre) => ecarter(&mut carte, "colonne", autre.type_().to_owned(), false),
                    Lue::MalEcrite(t) => ecarter(&mut carte, "colonne", nom_de_piece(&t), false),
                    Lue::Inconnue(t) => ecarter(&mut carte, "colonne", t, true),
                }
            }
            carte.colonnes.push(Colonne { titre, sous_titre, icone, pieces });
        }
    }
    if let Some(pied) = tableau(o.get("pied")) {
        for p in pied.iter().take(borne::PIECES_PIED) {
            match lire_piece(p) {
                Lue::Piece(piece @ (Piece::Barres { .. } | Piece::Chiffres(_) | Piece::Phrase(_))) => carte.pied.push(piece),
                Lue::Piece(autre) => ecarter(&mut carte, "pied", autre.type_().to_owned(), false),
                Lue::MalEcrite(t) => ecarter(&mut carte, "pied", nom_de_piece(&t), false),
                Lue::Inconnue(t) => ecarter(&mut carte, "pied", t, true),
            }
        }
    }
    let vide = carte.phrase.is_none()
        && carte.frise.is_none()
        && carte.colonnes.is_empty()
        && carte.pied.is_empty()
        && carte.ecartees.is_empty();
    (!vide).then_some(carte)
}

// --- la forme publiée ----------------------------------------------------------------------------------------

/// La forme publiée d'une carte (documentaire : `Carte` se sérialise à la main).
#[derive(JsonSchema)]
#[allow(dead_code, reason = "type de schéma seulement : il décrit la forme que `Carte` sérialise à la main")]
pub(crate) struct SchemaCarte {
    /// La phrase d'en-tête : `{texte (120), accent? (24), suite? (60)}`. Le fragment accentué est dessiné en terracotta.
    phrase: Option<Value>,
    /// Une échelle de temps : `{debut, fin (48 h au plus après debut), maintenant?, rails: [{libelle? (16), plages:
    /// [{debut, fin, nature: pause | incertaine, libelle? (24)}] (6 au plus)}] (1 ou 2)}`. Instants en secondes depuis 1970.
    frise: Option<Value>,
    /// Trois colonnes au plus : `{titre (24), sous_titre? (48), icone?, pieces: [...] (6 au plus : places, liste, phrase)}`.
    #[schemars(length(max = 3))]
    colonnes: Option<Vec<Value>>,
    /// Trois pièces au plus : `barres`, `chiffres`, `phrase`. Pièces : `places {titre?, places: [{etat: libre | prise |
    /// surveiller | panne | suspendue | inconnue, cle? (64), titre?, precision?, duree?, icone?, courte?, details?}] (1 à 8)}` ;
    /// `liste {titre?, lignes: [{cle? (64), rang?, icone?, titre (40), precision?, etiquettes? (priorite, court, suspendu, longue,
    /// a_vide, pret, equite), duree?, statut?, details?}] (50 dessinables), autres?, pied?}`. `details` : `[{libelle (16), valeur
    /// (40)}]` (6 au plus), montré au toucher dans un petit panneau ; mal écrit, il tombe seul ; `phrase {texte, accent?, suite?, statut?}` ;
    /// `barres {valeurs: [nombre ≥ 0 | null] (1 à 24), libelles?, surlignee?, legende?, details? ([details | null], une entrée
    /// par barre, montrée au survol et au toucher)}` ; `chiffres {chiffres:
    /// [{valeur (12), libelle (32)}] (1 à 4)}`.
    #[schemars(length(max = 3))]
    pied: Option<Vec<Value>>,
}
