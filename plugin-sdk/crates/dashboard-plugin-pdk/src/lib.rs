//! Écrire un plugin WebAssembly pour le Dashboard (PLAN V2 § 2.2).
//!
//! Un plugin `wasm` est une bibliothèque `cdylib` : une fonction qui reçoit la configuration de son exemplaire et rend
//! la réponse du contrat. Elle tourne dans la BOÎTE du Dashboard (`dashboard-plugin-hote`) : ni fichiers, ni réseau, ni
//! environnement, ni horloge fine. Ce qu'elle demande au monde passe par quatre imports, que ce crate présente en Rust :
//!
//! - [`http::get`] : une lecture GET, faite par le Dashboard (jamais par le module), vers un site que le manifeste
//!   déclare (`hotes`) ou que la personne a choisi (réglage de type adresse), sans redirection, sans cookie ;
//! - [`maintenant`] : l'heure du Mac, en secondes depuis 1970 (`generated_at_epoch`) ;
//! - [`fuseau`] : le fuseau du Mac, changements d'heure compris, pour découper des dates en jours
//!   ([`temps::jour_local`], [`temps::Jour::debut`]) ;
//! - [`journal`] : une ligne pour l'auteur du plugin (`dashboard-plugin run` l'imprime ; l'application ne la montre
//!   jamais).
//!
//! ```ignore
//! use dashboard_plugin_pdk::prelude::*;
//!
//! fn rendre(entree: &Entree) -> Result<Reponse, Erreur> {
//!     let site = entree.site("serveur")?;
//!     let etat = http::get(&format!("http://{site}/etat"))?.reussie()?.texte()?.to_owned();
//!     Ok(Reponse::nouvelle(maintenant(), Statut::Ok, Donnees::Text(DonneesTexte { titre: None, texte: etat })))
//! }
//!
//! dashboard_plugin_pdk::exporter!(rendre);
//! ```
//!
//! Puis `dashboard-plugin build <dossier>` (compile pour `wasm32-unknown-unknown`, emballe en composant, vérifie que la
//! boîte l'accepte) et `dashboard-plugin run <dossier>` (le rend dans la MÊME boîte que l'app).
//!
//! Hors de la cible `wasm32`, les imports n'existent pas : appeler [`http::get`], [`maintenant`], [`journal`] ou une
//! fonction du [`FuseauDuMac`] dans un test natif s'arrête net. Les tests d'un plugin éprouvent ce qui ne lit rien (la
//! lecture d'une réponse enregistrée, la mise en forme, le découpage par jours avec un fuseau d'essai : [`temps::Fixe`]
//! ou une fonction `Fn(i64) -> i32`), et `dashboard-plugin run --reponses` éprouve le reste, dans la boîte.

mod entree;
mod erreur;
pub mod http;
pub mod temps;

pub use dashboard_plugin as contrat;
pub use entree::Entree;
pub use erreur::Erreur;

/// Les liaisons générées depuis LE fichier du contrat (`plugin-sdk/wit/dashboard-plugin.wit`). Elles ne sont pas une
/// interface pour l'auteur : [`exporter!`] et les modules de ce crate la portent.
///
/// Le code généré par `wit_bindgen::generate!` n'est pas le nôtre (appels `unsafe` à travers la frontière du
/// composant, sans documentation) : il est mis à part ici, le reste du crate reste sous `unsafe_code = deny`.
#[doc(hidden)]
#[allow(
    unsafe_code,
    missing_docs,
    clippy::all,
    clippy::pedantic,
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::panic,
    clippy::indexing_slicing
)]
pub mod liaisons {
    wit_bindgen::generate!({
        path: "../../wit/dashboard-plugin.wit",
        world: "plugin",
        // `exporter!` vit dans ce crate et s'étend dans celui de l'auteur : la macro d'export doit en sortir.
        pub_export_macro: true,
        default_bindings_module: "dashboard_plugin_pdk::liaisons",
    });
}

use liaisons::dashboard::plugin::hote;

/// L'heure du Mac, en secondes depuis 1970 : ce que `generated_at_epoch` attend. La boîte n'a pas d'horloge à elle ;
/// c'est le Dashboard qui la donne, à la seconde.
#[must_use]
pub fn maintenant() -> i64 {
    hote::heure_murale().epoque_s
}

/// L'écart du fuseau du Mac avec UTC, en minutes, AU MOMENT du rendu (Paris : 60 l'hiver, 120 l'été) : pour écrire une
/// heure murale (« mis à jour à 14 h 05 ») sans fichier de fuseaux. Pour découper des dates en jours, jamais ce nombre :
/// un jour d'avant un changement d'heure se découpe avec le décalage de ce jour-là, voir [`fuseau`].
#[must_use]
pub fn decalage_minutes() -> i32 {
    hote::heure_murale().decalage_minutes
}

/// Le fuseau du Mac, tel que la boîte le sait : le décalage à N'IMPORTE QUEL instant, changements d'heure compris. Exact
/// sur 400 jours de part et d'autre du rendu ; au-delà, le décalage de la borne la plus proche. Chaque appel de
/// [`minutes_a`](temps::Fuseau::minutes_a) est une demande à la boîte : on le passe aux fonctions de [`temps`], qui
/// l'interrogent juste ce qu'il faut.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct FuseauDuMac;

impl temps::Fuseau for FuseauDuMac {
    fn minutes_a(&self, epoque_s: i64) -> i32 {
        hote::decalage_a(epoque_s)
    }
}

/// Le fuseau du Mac (voir [`FuseauDuMac`]) : `jour_local(t, &fuseau())`, `jour.debut(&fuseau())`.
#[must_use]
pub fn fuseau() -> FuseauDuMac {
    FuseauDuMac
}

/// Une ligne de journal, pour l'auteur : `dashboard-plugin run` l'imprime, jetons masqués. L'application la garde dans ses
/// mesures et ne la montre JAMAIS (un service peut y avoir fait revenir un jeton) ; ce que la personne doit lire passe
/// par l'erreur du rendu. La boîte en garde cent de deux cents caractères par rendu. Jamais un jeton ni une donnée privée
/// non plus : c'est un fichier de journal, pas un stockage de secrets.
pub fn journal(message: &str) {
    hote::journal(message);
}

/// Ce qu'un auteur importe d'un coup : la configuration, l'erreur, les lectures, l'heure et le fuseau, et les types de la
/// réponse.
pub mod prelude {
    pub use crate::contrat::reponse::{
        ActionDemandee, Donnees, DonneesEtat, DonneesJauge, DonneesListe, DonneesStat, DonneesTexte, GesteMusique,
        LectureMusique, Ligne, Musique, Reponse,
    };
    pub use crate::contrat::riche::{
        Accessoire, Bornes, BoutonScene, Controle, Couleur, ElementRiche, EtatAccessoire, Genre, Teinte, Variante,
    };
    pub use crate::contrat::{Statut, Tendance};
    pub use crate::http::{self, EchecLecture, ReponseHttp};
    pub use crate::{Entree, Erreur, FuseauDuMac, decalage_minutes, fuseau, journal, maintenant};
}

/// Le pont entre l'export `rendre` du contrat et la fonction de l'auteur : la configuration est lue une fois, la réponse
/// est écrite en JSON. Public pour [`exporter!`] seulement.
#[doc(hidden)]
pub fn __rendre<F>(config: &str, rendre: F) -> Result<String, liaisons::dashboard::plugin::types::Erreur>
where
    F: FnOnce(&Entree) -> Result<contrat::reponse::Reponse, Erreur>,
{
    let entree = Entree::depuis_json(config).map_err(Erreur::vers_contrat)?;
    rendre(&entree).map(|r| r.en_json()).map_err(Erreur::vers_contrat)
}

/// Branche une fonction `fn(&Entree) -> Result<Reponse, Erreur>` sur l'export `rendre` du contrat. Une seule fois par
/// plugin, à la racine du crate.
///
/// Le code d'export (fonctions `extern "C"` et section qui décrit le composant) est généré par wit-bindgen et contient
/// des blocs `unsafe` : il est enfermé dans un bloc `const` où seul lui est permis, le crate de l'auteur garde sa règle.
#[macro_export]
macro_rules! exporter {
    ($rendre:path) => {
        #[allow(unsafe_code)]
        const _: () = {
            struct PluginDuDashboard;

            impl $crate::liaisons::Guest for PluginDuDashboard {
                fn rendre(
                    config: ::std::string::String,
                ) -> ::std::result::Result<::std::string::String, $crate::liaisons::dashboard::plugin::types::Erreur>
                {
                    $crate::__rendre(&config, $rendre)
                }
            }

    $crate::liaisons::export!(PluginDuDashboard with_types_in $crate::liaisons);
        };
    };
}

#[cfg(test)]
mod tests {
    use super::*;
    use contrat::reponse::{Donnees, DonneesTexte, Reponse};

    fn texte(t: &str) -> Reponse {
        Reponse::nouvelle(
            1_788_960_000,
            contrat::Statut::Ok,
            Donnees::Text(DonneesTexte { titre: None, texte: t.to_owned() }),
        )
    }

    #[test]
    fn la_reponse_de_l_auteur_part_en_json_du_contrat() {
        let sortie = __rendre(r#"{"exemplaire":"salon","reglages":{"ville":"Lyon"},"schema":2}"#, |e| {
            Ok(texte(e.texte("ville").unwrap_or("?")))
        });
        let Ok(json) = sortie else { unreachable!("le rendu devait réussir : {sortie:?}") };
        let relue = Reponse::depuis_json(json.as_bytes(), contrat::Composant::Text);
        assert_eq!(
            relue.ok().map(|r| r.donnees),
            Some(Donnees::Text(DonneesTexte { titre: None, texte: "Lyon".to_owned() }))
        );
    }

    #[test]
    fn une_erreur_de_l_auteur_garde_son_genre() {
        use liaisons::dashboard::plugin::types::Erreur as Wit;
        let sortie = __rendre("{}", |_| Err(Erreur::Service("le serveur a répondu 503".to_owned())));
        assert!(matches!(sortie, Err(Wit::Service(ref m)) if m == "le serveur a répondu 503"), "{sortie:?}");
        let sortie = __rendre("{}", |_| Err(Erreur::Configuration("la ville est vide".to_owned())));
        assert!(matches!(sortie, Err(Wit::Configuration(_))), "{sortie:?}");
    }

    #[test]
    fn une_configuration_illisible_ne_lance_pas_la_fonction() {
        use liaisons::dashboard::plugin::types::Erreur as Wit;
        let sortie = __rendre("[1, 2]", |_| unreachable!("la fonction ne devait pas être appelée"));
        assert!(matches!(sortie, Err(Wit::Interne(_))), "{sortie:?}");
    }
}
