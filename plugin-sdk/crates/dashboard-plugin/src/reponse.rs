//! Ce qu'un plugin RÉPOND à chaque lecture. Une réponse est lue, jamais exécutée : chaque champ est typé, borné
//! et assaini (`texte`) avant d'atteindre une vue. Règles de tolérance (les mêmes côté hôte, prouvées par
//! `vecteurs/reponses.json`) :
//!
//!  - un champ INCONNU est ignoré (le contrat grandit sans casser les plugins d'hier) ;
//!  - une version majeure SUPÉRIEURE est refusée avec sa phrase ;
//!  - un champ OBLIGATOIRE absent ou mal typé refuse la réponse entière : la fraîcheur (`generated_at_epoch`),
//!    le statut, les données du composant ;
//!  - un ÉLÉMENT de liste mal écrit (une ligne, une action) est ÉCARTÉ seul : un plugin qui se trompe sur une
//!    ligne ne perd pas les onze autres ;
//!  - la réponse ne dit PAS où elle se place ni combien elle compte (plus d'`importance`, décision D7) : c'est
//!    la personne qui range le mur. Un ancien plugin qui écrit encore `importance` n'est pas refusé : le champ
//!    est inconnu, donc ignoré.

use schemars::JsonSchema;
use serde::Serialize;
use serde_json::{Map, Value};

use crate::accesseurs::{self, chaine, entier, nombre, objet, tableau};
use crate::adresse;
use crate::carte::{self, Carte, SchemaCarte};
use crate::commande::Commande;
use crate::contrat::{Composant, Statut, Tendance};
use crate::equivalences;
use crate::erreur::{CodeErreur, ErreurContrat, Resultat, VERSION_CONTRAT_MIN};
use crate::manifeste::{Manifeste, Transport};
use crate::reglage::cle_valide;
use crate::riche::{self, ElementRiche, SchemaElementRiche};
use crate::texte::{self, borne, extrait};

/// Plafond d'une réponse, le même que celui que l'exécuteur impose au flux (256 Ko).
pub const TAILLE_MAX: usize = 262_144;

/// Une action demandée par la réponse. Elle n'est que SYNTAXIQUEMENT valide ici : c'est le `filtre` qui la
/// confronte au manifeste.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum ActionDemandee {
    /// Ouvrir une adresse.
    Url {
        /// Le texte du bouton (24 caractères au plus).
        label: String,
        /// L'adresse, qui doit être permise par `actions_autorisees` du manifeste.
        url: String,
    },
    /// Ouvrir une application.
    App {
        /// Le texte du bouton (24 caractères au plus).
        label: String,
        /// L'identifiant de paquet, qui doit être permis par `actions_autorisees` du manifeste.
        id: String,
    },
    /// Lancer une commande que le manifeste déclare (contrat v2). La réponse ne dit ni l'adresse, ni le corps, ni le
    /// texte du bouton : tout cela est écrit dans le manifeste, que la personne a approuvé.
    Commande {
        /// L'identifiant d'une commande déclarée dans `commandes` du manifeste.
        #[schemars(length(min = 1, max = 32), regex(pattern = r"^[a-z][a-z0-9_]*$"))]
        id: String,
    },
    /// Demander un geste à la musique en cours, quelle que soit sa source (point `musique.source@1`, rôle `commande` du
    /// manifeste). Au toucher de la personne seulement ; le bouton porte le nom du geste, écrit par le Dashboard.
    Musique {
        /// Le geste.
        geste: GesteMusique,
    },
}

impl ActionDemandee {
    /// Le texte du bouton que la réponse écrit. Une commande n'en a pas : son bouton porte le libellé du manifeste. Un
    /// geste de musique non plus : son bouton porte le nom du geste.
    #[must_use]
    pub fn label(&self) -> Option<&str> {
        match self {
            ActionDemandee::Url { label, .. } | ActionDemandee::App { label, .. } => Some(label),
            ActionDemandee::Commande { .. } | ActionDemandee::Musique { .. } => None,
        }
    }
}

/// Les quatre gestes que toute source de musique peut accepter (le contrat `SourceMusique` de l'hôte). Une source plugin
/// accepte ceux qu'elle déclare comme commandes du même nom.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, JsonSchema)]
#[serde(rename_all = "lowercase")]
pub enum GesteMusique {
    /// Reprendre la lecture.
    Lecture,
    /// Mettre en pause.
    Pause,
    /// Morceau suivant.
    Suivant,
    /// Morceau précédent.
    Precedent,
}

impl GesteMusique {
    /// Les quatre, dans l'ordre du contrat.
    pub const TOUS: [GesteMusique; 4] =
        [GesteMusique::Lecture, GesteMusique::Pause, GesteMusique::Suivant, GesteMusique::Precedent];

    /// Le nom du geste, qui est aussi l'identifiant de la commande d'une source plugin.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            GesteMusique::Lecture => "lecture",
            GesteMusique::Pause => "pause",
            GesteMusique::Suivant => "suivant",
            GesteMusique::Precedent => "precedent",
        }
    }

    /// Retrouve un geste depuis son nom.
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<GesteMusique> {
        Self::TOUS.into_iter().find(|g| g.as_str() == s)
    }
}

/// Ce qu'une SOURCE de musique rend (manifeste : `points.remplit` porte `musique.source@1`). Schéma 2 seulement.
#[derive(Debug, Clone, PartialEq, Serialize, JsonSchema)]
pub struct Musique {
    /// Ce qui joue, ou `null` quand rien ne joue. Le champ est obligatoire : son absence n'est pas un silence.
    pub lecture: Option<LectureMusique>,
}

/// Un instant de lecture. Le Dashboard fait avancer la position entre deux lectures du plugin.
#[derive(Debug, Clone, PartialEq, Serialize, JsonSchema)]
pub struct LectureMusique {
    /// Le titre du morceau (obligatoire, 200 caractères au plus).
    pub titre: String,
    /// L'artiste (vide s'il n'est pas dit).
    pub artiste: String,
    /// L'album (vide s'il n'est pas dit).
    pub album: String,
    /// Le morceau joue-t-il (faux : en pause) ?
    pub en_lecture: bool,
    /// La position à l'instant de la réponse, en secondes (0 si elle n'est pas dite).
    #[schemars(range(min = 0.0, max = 1_000_000_000.0))]
    pub position_s: f64,
    /// La durée du morceau en secondes ; 0 = inconnue (un flux).
    #[schemars(range(min = 0.0, max = 1_000_000_000.0))]
    pub duree_s: f64,
    /// L'image de la pochette (https). Une adresse illisible est écartée seule : le morceau reste.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pochette: Option<String>,
    /// L'identité du morceau, qui change quand le morceau change (absente : le Dashboard la tire du titre, de l'artiste
    /// et de l'album).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cle: Option<String>,
}

/// Une position ou une durée de lecture ne dépasse pas un milliard de secondes (absente : 0).
const BORNE_SECONDES: f64 = 1_000_000_000.0;

/// Données du composant `stat`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct DonneesStat {
    /// Le chiffre, tel quel (12 caractères au plus).
    pub valeur: String,
    /// L'unité (8 au plus).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub unite: Option<String>,
    /// Ce que mesure le chiffre (32 au plus).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub libelle: Option<String>,
    /// Une précision (64 au plus).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
    /// Le sens du chiffre.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tendance: Option<Tendance>,
}

/// Données du composant `gauge`.
#[derive(Debug, Clone, PartialEq, Serialize, JsonSchema)]
pub struct DonneesJauge {
    /// La valeur, ramenée entre `min` et `max`.
    pub valeur: f64,
    /// La borne basse (0 par défaut).
    #[serde(default = "borne_basse_par_defaut")]
    pub min: f64,
    /// La borne haute (100 par défaut), strictement supérieure à `min`.
    #[serde(default = "borne_haute_par_defaut")]
    pub max: f64,
    /// Ce que mesure la jauge (32 au plus).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub libelle: Option<String>,
    /// L'unité (8 au plus).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub unite: Option<String>,
    /// Un texte dans la jauge (16 au plus).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub texte: Option<String>,
}

/// Les bornes d'une jauge qui n'en déclare pas : 0 à 100. Les mêmes valeurs que `borne_de_jauge` pose à la lecture ;
/// le schéma publié les annonce par ces deux fonctions.
fn borne_basse_par_defaut() -> f64 {
    0.0
}

fn borne_haute_par_defaut() -> f64 {
    100.0
}

impl DonneesJauge {
    /// La part remplie, de 0 à 1. Jamais NaN ni infinie, même avec des bornes extrêmes.
    #[must_use]
    pub fn fraction(&self) -> f64 {
        if self.max <= self.min {
            return 0.0;
        }
        let f = (self.valeur - self.min) / (self.max - self.min);
        if f.is_finite() { f.clamp(0.0, 1.0) } else { 0.0 }
    }
}

/// Données du composant `status`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct DonneesEtat {
    /// Le titre (40 au plus).
    pub titre: String,
    /// Le message (80 au plus).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub message: Option<String>,
}

/// Données du composant `text`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct DonneesTexte {
    /// Le titre (40 au plus).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub titre: Option<String>,
    /// Le texte (280 au plus, sauts de ligne gardés).
    pub texte: String,
}

/// Une ligne du composant `list`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct Ligne {
    /// Le texte (48 au plus).
    pub texte: String,
    /// La valeur à droite (16 au plus).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub valeur: Option<String>,
    /// Le statut de la ligne.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub statut: Option<Statut>,
    /// (Schéma 2, tâche #82) Des places, dessinées en ronds entre le texte et la valeur (plein = prise, terracotta = à
    /// surveiller, carré = place courte) : « Mac ●○■ libre ». Huit au plus ; mal écrites, elles sont absentes et la
    /// ligne reste (comme une valeur mal typée). Le Dashboard choisit le dessin, jamais le plugin.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[schemars(with = "Vec<SchemaPlaceLigne>")]
    pub places: Vec<PlaceLigne>,
}

/// Une place d'une ligne de liste : son état (le vocabulaire des places de la carte) et si elle est courte.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PlaceLigne {
    /// L'état de la place.
    pub etat: crate::carte::EtatPlace,
    /// Une place courte (dessinée en carré).
    pub courte: bool,
}

impl Serialize for PlaceLigne {
    fn serialize<S: serde::Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        let mut o = Map::new();
        o.insert("etat".to_owned(), Value::String(self.etat.as_str().to_owned()));
        if self.courte {
            o.insert("courte".to_owned(), Value::Bool(true));
        }
        Value::Object(o).serialize(s)
    }
}

/// La forme publiée d'une place de ligne (documentaire : `PlaceLigne` se sérialise à la main).
#[derive(JsonSchema)]
#[allow(dead_code, reason = "type de schéma seulement : il décrit la forme que `PlaceLigne` sérialise à la main")]
struct SchemaPlaceLigne {
    /// `libre`, `prise`, `surveiller`, `panne`, `suspendue` ou `inconnue`.
    etat: String,
    /// Une place courte (carré) ; absent = faux.
    courte: Option<bool>,
}

/// Données du composant `list`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct DonneesListe {
    /// Le titre (40 au plus).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub titre: Option<String>,
    /// Les lignes (douze au plus ; une ligne mal écrite est écartée seule).
    pub lignes: Vec<Ligne>,
}

/// Les données, par composant.
#[derive(Debug, Clone, PartialEq, Serialize, JsonSchema)]
#[serde(untagged)]
pub enum Donnees {
    /// Un chiffre.
    Stat(DonneesStat),
    /// Une liste.
    List(DonneesListe),
    /// Un état.
    Status(DonneesEtat),
    /// Une jauge.
    Gauge(DonneesJauge),
    /// Un texte.
    Text(DonneesTexte),
}

impl Donnees {
    /// Le composant que ces données remplissent.
    #[must_use]
    pub const fn composant(&self) -> Composant {
        match self {
            Donnees::Stat(_) => Composant::Stat,
            Donnees::List(_) => Composant::List,
            Donnees::Status(_) => Composant::Status,
            Donnees::Gauge(_) => Composant::Gauge,
            Donnees::Text(_) => Composant::Text,
        }
    }
}

/// L'en-tête d'une réponse : sa date, son statut, et le message que le plugin y joint. C'est ce qu'un check
/// d'alerte (`json`) lit ; les MÊMES règles que `Reponse` (schéma, date, statut).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entete {
    /// Secondes depuis 1970, telles que le plugin les écrit.
    pub generated_at_epoch: i64,
    /// Le statut.
    pub statut: Statut,
    /// `donnees.message`, `donnees.titre` ou `donnees.detail`, assaini.
    pub message: Option<String>,
}

impl Entete {
    /// Lit l'en-tête d'une réponse, sans connaître son composant.
    ///
    /// # Errors
    /// Le premier refus du contrat.
    pub fn depuis_json(octets: &[u8]) -> Resultat<Entete> {
        let o = accesseurs::racine(octets, TAILLE_MAX)?;
        accesseurs::verifier_schema(&o, None)?;
        let o = equivalences::en_francais(&o, equivalences::REPONSE)?;
        let generated_at_epoch = lire_epoch(&o, None)?;
        let statut = lire_statut(&o)?;
        let message = objet(o.get("donnees")).and_then(|d| {
            ["message", "titre", "detail"].iter().find_map(|cle| {
                chaine(d.get(*cle)).map(|s| texte::assainir_ligne(s, borne::MESSAGE)).filter(|p| !p.is_empty())
            })
        });
        Ok(Entete { generated_at_epoch, statut, message })
    }
}

/// `absent` : la date d'une réponse qui n'en porte pas (`None` : elle est obligatoire).
fn lire_epoch(o: &Map<String, Value>, absent: Option<i64>) -> Resultat<i64> {
    let Some(brut) = o.get("generated_at_epoch") else {
        return absent.ok_or_else(|| ErreurContrat::nouvelle(CodeErreur::EpochManquant));
    };
    entier(Some(brut)).filter(|&e| e >= 0).ok_or_else(|| ErreurContrat::nouvelle(CodeErreur::EpochIllisible))
}

fn lire_statut(o: &Map<String, Value>) -> Resultat<Statut> {
    let Some(brut) = o.get("status") else {
        return Err(ErreurContrat::nouvelle(CodeErreur::StatutManquant));
    };
    chaine(Some(brut)).and_then(Statut::depuis_str).ok_or_else(|| ErreurContrat {
        code: CodeErreur::StatutInconnu,
        detail: chaine(Some(brut)).map(|s| extrait(s, 40)),
    })
}

/// Une réponse lue.
#[derive(Debug, Clone, PartialEq, Serialize, JsonSchema)]
pub struct Reponse {
    /// Version du contrat (1).
    pub schema: i64,
    /// Secondes depuis 1970 : la date à laquelle le plugin a écrit cette réponse. Sans elle, la fraîcheur est
    /// invérifiable, et la réponse est refusée.
    pub generated_at_epoch: i64,
    /// Le statut : ce que le plugin dit de lui-même tant que sa réponse est fraîche.
    #[serde(rename = "status")]
    pub statut: Statut,
    /// Les données, au format du composant déclaré par le manifeste.
    pub donnees: Donnees,
    /// Ce que le plugin demande d'ouvrir (cinq au plus ; une action mal écrite est écartée seule). Facultatif.
    #[serde(default)]
    pub actions: Vec<ActionDemandee>,
    /// Les objets que la réponse décrit et que le Dashboard dessine (lampes réglables, interrupteurs, scènes,
    /// thermostats, volets), vingt-quatre au plus ; un élément mal écrit est écarté seul. Schéma 2 seulement, facultatif :
    /// `donnees` reste obligatoire, c'est la carte de repli. Règles : module `riche` du SDK.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[schemars(with = "Vec<SchemaElementRiche>")]
    pub commandes_riches: Vec<ElementRiche>,
    /// La lecture de musique d'une SOURCE (point `musique.source@1`). Schéma 2 seulement, facultatif ; écrit et mal
    /// formé, il refuse la réponse (`musique_invalide`) : une source qui se trompe ne doit pas passer pour un silence.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub musique: Option<Musique>,
    /// La carte détaillée que le Dashboard ouvre au toucher de la tuile (tâche #82) : des pièces fermées, que le
    /// Dashboard dessine. Schéma 2 seulement, facultative ; une pièce mal écrite est écartée seule. Règles : module
    /// `carte` du SDK.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[schemars(with = "Option<SchemaCarte>")]
    pub carte: Option<Carte>,
}

impl Reponse {
    /// Une réponse à écrire : un plugin Rust la construit avec ces types, la sérialise (`en_json`) et la rend sur sa
    /// sortie. Elle est valide par construction pour l'hôte à ceci près des bornes de texte, que l'hôte applique à la
    /// lecture (`texte`) : un texte trop long est coupé, pas refusé.
    #[must_use]
    pub fn nouvelle(generated_at_epoch: i64, statut: Statut, donnees: Donnees) -> Self {
        Self {
            schema: VERSION_CONTRAT_MIN,
            generated_at_epoch,
            statut,
            donnees,
            actions: Vec::new(),
            commandes_riches: Vec::new(),
            musique: None,
            carte: None,
        }
    }

    /// Pose la carte détaillée (le plugin passe en schéma 2, la version qui connaît ce champ).
    #[must_use]
    pub fn avec_carte(mut self, carte: Carte) -> Self {
        self.schema = self.schema.max(crate::erreur::VERSION_CONTRAT);
        self.carte = Some(carte);
        self
    }

    /// Pose la lecture de musique d'une source (le plugin passe en schéma 2, la version qui connaît ce champ).
    #[must_use]
    pub fn avec_musique(mut self, musique: Musique) -> Self {
        self.schema = self.schema.max(crate::erreur::VERSION_CONTRAT);
        self.musique = Some(musique);
        self
    }

    /// Ajoute un objet riche (le plugin passe en schéma 2 : `schema` monte à la version qui connaît ce champ).
    #[must_use]
    pub fn avec_commande_riche(mut self, element: ElementRiche) -> Self {
        self.schema = self.schema.max(crate::erreur::VERSION_CONTRAT);
        self.commandes_riches.push(element);
        self
    }

    /// Confronte les citations des commandes riches aux commandes du manifeste (`riche::resoudre`) : à faire une fois
    /// la réponse lue, avant de la dessiner.
    #[must_use]
    pub fn resoudre_commandes_riches(mut self, commandes: &[Commande]) -> Self {
        self.commandes_riches = riche::resoudre(std::mem::take(&mut self.commandes_riches), commandes);
        self
    }

    /// Ajoute une action demandée (le manifeste doit la déclarer, sinon l'hôte la refuse : `filtre`).
    #[must_use]
    pub fn avec_action(mut self, action: ActionDemandee) -> Self {
        self.actions.push(action);
        self
    }

    /// Le JSON du contrat, sur une ligne, prêt à être écrit sur la sortie standard ou dans le fichier d'état.
    #[must_use]
    pub fn en_json(&self) -> String {
        serde_json::to_string(self).unwrap_or_default()
    }

    /// Lit une réponse, confrontée au `composant` de son manifeste.
    ///
    /// # Errors
    /// Le premier refus du contrat, avec son code stable.
    pub fn depuis_json(octets: &[u8], composant: Composant) -> Resultat<Reponse> {
        Self::lire(octets, composant, None)
    }

    /// Lit la réponse d'un plugin à l'instant `lue_a` (secondes depuis 1970). Un programme (`exec`) vient d'être lancé : sa
    /// réponse sans date est de maintenant. Un fichier ou une adresse peut servir une vieille réponse : sans date elle est
    /// refusée, sinon une valeur d'hier passerait pour neuve.
    ///
    /// # Errors
    /// Le premier refus du contrat, avec son code stable.
    pub fn depuis_plugin(octets: &[u8], manifeste: &Manifeste, lue_a: i64) -> Resultat<Reponse> {
        let absent = matches!(manifeste.transport, Transport::Exec { .. }).then_some(lue_a);
        Self::lire(octets, manifeste.composant, absent)
    }

    /// La réponse d'exemple d'une fiche de la bibliothèque, déjà lue comme un objet : datée, comme le contrat le demande à
    /// tout plugin qui n'est pas un programme.
    pub(crate) fn depuis_objet(o: &Map<String, Value>, manifeste: &Manifeste) -> Resultat<Reponse> {
        Self::lire_objet(o, manifeste.composant, None)
    }

    fn lire(octets: &[u8], composant: Composant, epoch_absent: Option<i64>) -> Resultat<Reponse> {
        Self::lire_objet(&accesseurs::racine(octets, TAILLE_MAX)?, composant, epoch_absent)
    }

    fn lire_objet(o: &Map<String, Value>, composant: Composant, epoch_absent: Option<i64>) -> Resultat<Reponse> {
        let schema = accesseurs::verifier_schema(o, None)?;
        let o = equivalences::en_francais(o, equivalences::REPONSE)?;
        let generated_at_epoch = lire_epoch(&o, epoch_absent)?;
        let statut = lire_statut(&o)?;

        let Some(brutes) = o.get("donnees") else {
            return Err(ErreurContrat::nouvelle(CodeErreur::DonneesManquantes));
        };
        let Some(d) = objet(Some(brutes)) else {
            return Err(ErreurContrat::avec(CodeErreur::DonneesInvalides, "donnees"));
        };
        let donnees = lire_donnees(d, composant, schema)?;

        let mut actions: Vec<ActionDemandee> = Vec::new();
        if let Some(liste) = tableau(o.get("actions")) {
            for element in liste {
                if actions.len() >= borne::ACTIONS {
                    break;
                }
                if let Some(a) = lire_action(element) {
                    actions.push(a);
                }
            }
        }
        // Les objets riches n'existent qu'à partir du schéma 2 : un plugin qui déclare 1 et en écrit quand même les
        // voit ignorés, comme tout champ inconnu de sa version.
        let commandes_riches =
            if schema >= crate::erreur::VERSION_CONTRAT { riche::lire(o.get("commandes_riches")) } else { Vec::new() };
        // La musique aussi (une réponse de schéma 1 qui l'écrirait la verrait ignorée).
        let musique = match o.get("musique") {
            Some(brut) if schema >= crate::erreur::VERSION_CONTRAT => Some(lire_musique(brut)?),
            _ => None,
        };
        // La carte aussi ; absente, mal typée ou vide, il n'y en a pas (la tuile ne s'ouvre pas) : jamais un refus.
        let carte = if schema >= crate::erreur::VERSION_CONTRAT { carte::lire(o.get("carte")) } else { None };
        // La version DÉCLARÉE : une réponse en `schema: 1` reste lue, et rendue, comme elle l'a toujours été.
        Ok(Reponse { schema, generated_at_epoch, statut, donnees, actions, commandes_riches, musique, carte })
    }

    /// L'arbre JSON canonique de la réponse lue : ce que les vecteurs d'or comparent.
    #[must_use]
    pub fn normalise(&self) -> Value {
        serde_json::to_value(self).unwrap_or(Value::Null)
    }
}

/// Un texte OPTIONNEL : absent ou `null` = `None` ; mal typé = refus ; vide une fois assaini = `None`.
fn texte_optionnel(o: &Map<String, Value>, cle: &str, max: usize, multiligne: bool) -> Resultat<Option<String>> {
    match o.get(cle) {
        None | Some(Value::Null) => Ok(None),
        Some(brut) => {
            let Some(s) = chaine(Some(brut)) else {
                return Err(ErreurContrat::avec(CodeErreur::DonneesInvalides, cle));
            };
            let propre = texte::assainir(s, max, multiligne);
            Ok(if propre.is_empty() { None } else { Some(propre) })
        }
    }
}

/// Un texte OBLIGATOIRE : absent, mal typé ou vide une fois assaini = refus.
fn texte_requis(o: &Map<String, Value>, cle: &str, max: usize, multiligne: bool) -> Resultat<String> {
    texte_optionnel(o, cle, max, multiligne)?.ok_or_else(|| ErreurContrat::avec(CodeErreur::DonneesInvalides, cle))
}

fn lire_donnees(d: &Map<String, Value>, composant: Composant, schema: i64) -> Resultat<Donnees> {
    match composant {
        Composant::Stat => {
            let tendance = match d.get("tendance") {
                None | Some(Value::Null) => None,
                Some(brute) => Some(
                    chaine(Some(brute))
                        .and_then(Tendance::depuis_str)
                        .ok_or_else(|| ErreurContrat::avec(CodeErreur::DonneesInvalides, "tendance"))?,
                ),
            };
            Ok(Donnees::Stat(DonneesStat {
                valeur: texte_requis(d, "valeur", borne::VALEUR, false)?,
                unite: texte_optionnel(d, "unite", borne::UNITE, false)?,
                libelle: texte_optionnel(d, "libelle", borne::LIBELLE, false)?,
                detail: texte_optionnel(d, "detail", borne::DETAIL, false)?,
                tendance,
            }))
        }
        Composant::Gauge => {
            let Some(valeur_brute) = nombre(d.get("valeur")) else {
                return Err(ErreurContrat::avec(CodeErreur::DonneesInvalides, "valeur"));
            };
            let mini = borne_de_jauge(d, "min", borne_basse_par_defaut())?;
            let maxi = borne_de_jauge(d, "max", borne_haute_par_defaut())?;
            if maxi <= mini {
                return Err(ErreurContrat::avec(CodeErreur::DonneesInvalides, "max"));
            }
            Ok(Donnees::Gauge(DonneesJauge {
                valeur: valeur_brute.max(mini).min(maxi),
                min: mini,
                max: maxi,
                libelle: texte_optionnel(d, "libelle", borne::LIBELLE, false)?,
                unite: texte_optionnel(d, "unite", borne::UNITE, false)?,
                texte: texte_optionnel(d, "texte", borne::LIGNE_VALEUR, false)?,
            }))
        }
        Composant::Status => Ok(Donnees::Status(DonneesEtat {
            titre: texte_requis(d, "titre", borne::TITRE, false)?,
            message: texte_optionnel(d, "message", borne::MESSAGE, false)?,
        })),
        Composant::Text => Ok(Donnees::Text(DonneesTexte {
            titre: texte_optionnel(d, "titre", borne::TITRE, false)?,
            texte: texte_requis(d, "texte", borne::TEXTE, true)?,
        })),
        Composant::List => {
            let Some(liste) = tableau(d.get("lignes")) else {
                return Err(ErreurContrat::avec(CodeErreur::DonneesInvalides, "lignes"));
            };
            let mut lignes: Vec<Ligne> = Vec::new();
            for element in liste {
                if lignes.len() >= borne::LIGNES {
                    break;
                }
                if let Some(l) = lire_ligne(element, schema) {
                    lignes.push(l);
                }
            }
            Ok(Donnees::List(DonneesListe { titre: texte_optionnel(d, "titre", borne::TITRE, false)?, lignes }))
        }
    }
}

fn borne_de_jauge(d: &Map<String, Value>, cle: &str, defaut: f64) -> Resultat<f64> {
    match d.get(cle) {
        None | Some(Value::Null) => Ok(defaut),
        Some(brut) => nombre(Some(brut)).ok_or_else(|| ErreurContrat::avec(CodeErreur::DonneesInvalides, cle)),
    }
}

/// Une ligne de liste, ou `None` (écartée seule).
fn lire_ligne(element: &Value, schema: i64) -> Option<Ligne> {
    let l = objet(Some(element))?;
    let texte = texte_requis(l, "texte", borne::LIGNE_TEXTE, false).ok()?;
    // Une valeur mal typée n'écarte pas la ligne : elle est simplement absente.
    let valeur = texte_optionnel(l, "valeur", borne::LIGNE_VALEUR, false).ok().flatten();
    let statut = match l.get("statut") {
        None | Some(Value::Null) => None,
        Some(brut) => Some(chaine(Some(brut)).and_then(Statut::depuis_str)?),
    };
    let places = if schema >= crate::erreur::VERSION_CONTRAT { lire_places_de_ligne(l.get("places")) } else { Vec::new() };
    Some(Ligne { texte, valeur, statut, places })
}

/// Les places d'une ligne (schéma 2) : un tableau de une à huit places bien écrites, sinon aucune (la ligne reste). Au-delà
/// de huit, le surplus est ignoré.
fn lire_places_de_ligne(brut: Option<&Value>) -> Vec<PlaceLigne> {
    let lire = || -> Option<Vec<PlaceLigne>> {
        tableau(brut)?
            .iter()
            .take(crate::carte::borne::PLACES)
            .map(|p| {
                let o = objet(Some(p))?;
                let courte = match o.get("courte") {
                    None | Some(Value::Null) => false,
                    Some(v) => v.as_bool()?,
                };
                Some(PlaceLigne { etat: crate::carte::EtatPlace::depuis_str(chaine(o.get("etat"))?)?, courte })
            })
            .collect()
    };
    lire().unwrap_or_default()
}

/// Une action SYNTAXIQUEMENT valide, ou `None` (écartée).
fn lire_action(brut: &Value) -> Option<ActionDemandee> {
    let a = objet(Some(brut))?;
    let type_ = chaine(a.get("type"))?;
    // Une commande ne porte que son identifiant : le texte du bouton est celui du manifeste, jamais celui de la
    // réponse (un « label » écrit ici est un champ inconnu, ignoré).
    if type_ == "commande" {
        let id = chaine(a.get("id")).filter(|i| cle_valide(i))?;
        return Some(ActionDemandee::Commande { id: id.to_owned() });
    }
    // Un geste de musique ne porte que le geste : le bouton est nommé par le Dashboard.
    if type_ == "musique" {
        let geste = chaine(a.get("geste")).and_then(GesteMusique::depuis_str)?;
        return Some(ActionDemandee::Musique { geste });
    }
    let label = texte::assainir_ligne(chaine(a.get("label"))?, borne::ACTION_LABEL);
    if label.is_empty() {
        return None;
    }
    match type_ {
        "url" => {
            let url = chaine(a.get("url"))?;
            adresse::analyser(url)?;
            Some(ActionDemandee::Url { label, url: url.to_owned() })
        }
        "app" => {
            let id = chaine(a.get("id")).filter(|i| adresse::identifiant_application_valide(i))?;
            Some(ActionDemandee::App { label, id: id.to_owned() })
        }
        _ => None,
    }
}

fn refus_musique(detail: &str) -> ErreurContrat {
    ErreurContrat::avec(CodeErreur::MusiqueInvalide, detail)
}

/// Le champ `musique` d'une source. Règles, dans l'ordre (les mêmes côté hôte, `ReponsePlugin.swift`) : un objet ;
/// `lecture` présente, `null` ou un objet ; `titre` texte non vide une fois assaini ; `artiste` et `album` textes ou
/// absents ; `en_lecture` booléen ; `position_s` et `duree_s` nombres de 0 à 10⁹ ou absents (0) ; `pochette` gardée
/// seulement en https lue par l'analyseur strict ; `cle` texte ou absente.
fn lire_musique(brut: &Value) -> Resultat<Musique> {
    let Some(m) = objet(Some(brut)) else { return Err(refus_musique("musique")) };
    let lecture = match m.get("lecture") {
        None => return Err(refus_musique("musique.lecture manque")),
        Some(Value::Null) => None,
        Some(l) => Some(lire_lecture(l)?),
    };
    Ok(Musique { lecture })
}

/// Un instant de lecture, avec les règles de `lire_musique`. Public : c'est aussi ce que l'hôte passe à un plugin qui LIT
/// `musique.source@1` (V2 §2.4e, `Entree::musique` du PDK), sans `pochette` ni `cle`, qui restent dans le Dashboard.
///
/// # Errors
/// `musique_invalide`, avec le champ fautif.
pub fn lire_lecture(brut: &Value) -> Resultat<LectureMusique> {
    let Some(l) = objet(Some(brut)) else { return Err(refus_musique("musique.lecture")) };
    let texte = |cle: &str, requis: bool, max: usize| -> Resultat<String> {
        match l.get(cle) {
            None | Some(Value::Null) if !requis => Ok(String::new()),
            Some(Value::String(s)) => {
                let propre = texte::assainir_ligne(s, max);
                if propre.is_empty() && requis { Err(refus_musique(cle)) } else { Ok(propre) }
            }
            _ => Err(refus_musique(cle)),
        }
    };
    let secondes = |cle: &str| -> Resultat<f64> {
        match l.get(cle) {
            None | Some(Value::Null) => Ok(0.0),
            Some(v) => nombre(Some(v))
                .filter(|n| n.is_finite() && (0.0..=BORNE_SECONDES).contains(n))
                .ok_or_else(|| refus_musique(cle)),
        }
    };
    let titre = texte("titre", true, borne::MUSIQUE_TEXTE)?;
    let artiste = texte("artiste", false, borne::MUSIQUE_TEXTE)?;
    let album = texte("album", false, borne::MUSIQUE_TEXTE)?;
    let Some(Value::Bool(en_lecture)) = l.get("en_lecture") else { return Err(refus_musique("en_lecture")) };
    let position_s = secondes("position_s")?;
    let duree_s = secondes("duree_s")?;
    let pochette = chaine(l.get("pochette"))
        .filter(|u| adresse::analyser(u).is_some_and(|a| a.schema == "https"))
        .map(str::to_owned);
    let cle = texte("cle", false, borne::MUSIQUE_CLE)?;
    Ok(LectureMusique {
        titre,
        artiste,
        album,
        en_lecture: *en_lecture,
        position_s,
        duree_s,
        pochette,
        cle: if cle.is_empty() { None } else { Some(cle) },
    })
}
