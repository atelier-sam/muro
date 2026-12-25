//! # dashboard-plugin
//!
//! Le contrat v1 des **plugins de données** du Dashboard (écran mural 5", 1280×720). Un plugin est un petit
//! programme (ou un fichier, ou une adresse) qui répond un JSON ; le Dashboard le lit, jamais l'inverse. Ce
//! crate est le MÊME contrat que celui de l'hôte, écrit en Rust : les deux lisent les mêmes vecteurs d'or
//! (`plugin-sdk/vecteurs/*.json`) et doivent y rendre le même arbre, le même code de refus, la même phrase de
//! sens.
//!
//! - [`equivalences`] : les clés anglaises du contrat, ramenées aux françaises avant toute lecture.
//! - [`manifeste`] : `plugin.json`, ce que la personne approuve (formes, transport, actions permises).
//! - [`reponse`] : ce qu'un plugin répond à chaque lecture (un composant, des données bornées et assainies).
//! - [`domaine`] : une commande sur l'élément que la personne touche (`{element.entite}`), par familles d'appareils.
//! - [`filtre`] : une action demandée par une réponse n'est ouverte que si le manifeste la déclare.
//! - [`carte`] : la carte détaillée qu'un plugin décrit (pièces fermées : places, liste, frise, barres, chiffres), que
//!   le Dashboard ouvre en plein écran au toucher de la tuile.
//! - [`riche`] : les commandes riches (lampe réglable, interrupteur, scène, thermostat, volet, accessoire) que la réponse décrit.
//! - [`abonnement`] : le temps réel d'un plugin, une connexion que l'hôte ouvre (jamais le plugin) vers un serveur déclaré.
//! - [`lecture_declaree`] : une lecture (`GET` ou `POST` au corps fixe) que le manifeste écrit et que le module demande.
//! - [`point`] : les points d'extension qu'un plugin remplit, lit ou commande (`musique.source@1`).
//! - [`parametre`] : la valeur d'un geste, bornée et arrondie au pas par l'hôte.
//! - [`fraicheur`] : un plugin « vert » doit avoir répondu récemment.
//! - [`theme`] : un thème (couleurs et deux familles de police embarquées) en JSON DTCG restreint, contraste vérifié.
//! - [`gabarit_musique`] : un gabarit de musique (la composition déclarative des blocs de la tuile et de l'ambient), vérifié.
//! - [`catalogue`], [`publication`] : l'index signé de la bibliothèque, ses fiches et ses retraits.
//! - [`semver`] : la version d'une unité livrée (plugin, gabarit, thème), du SemVer 2.0 lu strictement ; distincte de
//!   la version du contrat.
//! - [`schema`] : les schémas JSON publiés.
//!
//! Le SDK ne lance rien, ne lit aucun réseau et n'ouvre aucune adresse : il lit et vérifie. Aucune coercition,
//! aucun `unwrap`, aucun code `unsafe`.

pub mod abonnement;
pub(crate) mod accesseurs;
pub mod adresse;
pub mod carte;
pub mod catalogue;
pub mod choregraphie;
pub mod cible;
pub mod commande;
pub mod contrat;
pub mod domaine;
pub mod equivalences;
pub mod erreur;
pub mod filtre;
pub mod fraicheur;
pub mod gabarit_musique;
pub mod json;
pub mod lecture_declaree;
pub mod manifeste;
pub mod parametre;
pub mod point;
pub mod publication;
pub mod reglage;
pub mod reponse;
pub mod riche;
pub mod schema;
pub mod secret;
pub mod semver;
pub mod texte;
pub mod theme;

pub use carte::Carte;
pub use commande::{Commande, Methode};
pub use contrat::{Composant, Forme, Statut, Tendance};
pub use domaine::Domaine;
pub use erreur::{CodeErreur, ErreurContrat, VERSION_CONTRAT, VERSION_CONTRAT_MIN};
pub use lecture_declaree::{LectureDeclaree, MethodeLecture};
pub use manifeste::{ActionAutorisee, Manifeste, Transport};
pub use parametre::{Parametre, TypeParametre, Valeur};
pub use point::Points;
pub use reglage::{Reglage, TypeReglage};
pub use reponse::{ActionDemandee, Donnees, Entete, GesteMusique, LectureMusique, Musique, Reponse};
pub use riche::ElementRiche;
pub use secret::{HotesSecret, OAuth2, Secret};
