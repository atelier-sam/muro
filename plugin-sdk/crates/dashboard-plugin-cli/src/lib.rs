//! La ligne de commande des plugins du Dashboard : `init`, `validate`, `run`, `render`, `install`, et `mcp` pour un agent.
//!
//! Elle lit le MÊME contrat que l'app (la crate `dashboard-plugin`, prouvée par les vecteurs d'or partagés avec le
//! code Swift) : ce qu'elle accepte, le Dashboard l'accepte ; ce qu'elle refuse, il le refuse, avec les mêmes codes.
//! Un plugin qui passe `validate` et `run` ici n'attend plus que l'accord de la personne dans Réglages > Plugins.

pub mod aide;
pub mod bibliotheque;
pub mod boite;
pub mod catalogue;
pub mod chemins;
pub mod cli;
pub mod collecte;
pub mod construire;
pub mod erreur;
pub mod fuseau;
pub mod init;
pub mod installer;
pub mod langue;
pub mod lecture;
pub mod lectures;
pub mod mcp;
pub mod rapport;
pub mod render;
pub mod robot;
pub mod run;
