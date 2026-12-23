//! La boîte WebAssembly des plugins du Dashboard (PLAN V2 § 2.1).
//!
//! Un plugin `wasm` est un composant qui exporte `rendre` et n'importe que `dashboard:plugin/hote@2.0.0`
//! (`plugin-sdk/wit/dashboard-plugin.wit`). Il tourne ici, dans une instance neuve par rendu, sous des bornes fixes
//! (`bornes`) : 2 s de calcul, 30 s en tout, 32 Mo de mémoire, 512 Ko de pile, 16 lectures, 256 Ko de réponse. Il n'a
//! ni fichiers, ni sockets, ni environnement, ni horloge fine. Ce qu'il demande au monde passe par `Reseau`.
//!
//! Deux usages, le même code :
//! - le binaire `dashboard-plugin-hote`, que l'application lance et à qui elle parle en JSON lines (`protocole`,
//!   `service`) : les lectures HTTP sont RELAYÉES à l'application, qui les juge et y met les jetons ;
//! - le kit des auteurs (`dashboard-plugin run`, § 2.2), qui appelle `rendu::rendre` avec un client HTTP direct.

pub mod bornes;
pub mod fuseau;
pub mod moteur;
pub mod protocole;
pub mod rendu;
pub mod service;

// Le code généré par `wasmtime::component::bindgen!` n'est pas le nôtre : wasmtime y dérive `ComponentType` et `Lower`
// par des `unsafe impl` (disposition mémoire des types du contrat), sans documentation. Le reste du crate reste sous
// `unsafe_code = deny` ; ce module n'est pas public, ses types sont convertis dans `rendu`.
#[allow(unsafe_code, missing_docs, clippy::all, clippy::pedantic)]
mod liaisons;

pub use fuseau::{Changement, ErreurFuseau, Fuseau};
pub use moteur::{ModuleCharge, Moteur, empreinte};
pub use rendu::{
    Abandon, Echec, EchecHttp, ErreurPlugin, FinRendu, Horloge, Rendu, ReponseHttp, Reseau, rendre, rendre_a,
};
