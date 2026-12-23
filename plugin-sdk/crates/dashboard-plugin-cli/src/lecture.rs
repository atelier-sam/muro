//! Lire le manifeste et les réponses comme l'hôte : le même lecteur de contrat, les mêmes phrases, les mêmes codes.

use std::io::Read;
use std::path::Path;

use dashboard_plugin::ErreurContrat;
use dashboard_plugin::manifeste::Manifeste;
use dashboard_plugin::reponse::{self, Reponse};

use crate::chemins::Plugin;
use crate::erreur::{ErreurCli, Resultat};

/// La phrase d'un refus du contrat, avec son code stable entre crochets (celui des vecteurs d'or).
#[must_use]
pub fn phrase_refus(e: &ErreurContrat) -> String {
    format!("{} [{}]", e.phrase(), e.code.as_str())
}

/// Lit et vérifie le manifeste d'un plugin.
///
/// # Errors
/// Le fichier est illisible (code 2), ou le contrat le refuse (code 1).
pub fn manifeste(plugin: &Plugin) -> Resultat<Manifeste> {
    let octets = std::fs::read(&plugin.manifeste).map_err(|e| ErreurCli::lecture(&plugin.manifeste, &e))?;
    Manifeste::depuis_json(&octets).map_err(|e| ErreurCli::plugin(format!("Manifeste refusé : {}", phrase_refus(&e))))
}

/// Lit des octets depuis un fichier, ou depuis l'entrée standard si le chemin est `-`. Plafonné : un fichier de plus
/// de `reponse::TAILLE_MAX` octets est lu d'un octet de trop pour que le contrat le refuse (`taille_excessive`).
///
/// # Errors
/// Le fichier est illisible.
pub fn octets_de(chemin: &Path) -> Resultat<Vec<u8>> {
    let limite = u64::try_from(reponse::TAILLE_MAX).unwrap_or(u64::MAX).saturating_add(1);
    let mut tampon = Vec::new();
    if chemin.as_os_str() == "-" {
        std::io::stdin().lock().take(limite).read_to_end(&mut tampon).map_err(|e| ErreurCli::lecture(chemin, &e))?;
    } else {
        std::fs::File::open(chemin)
            .and_then(|f| f.take(limite).read_to_end(&mut tampon))
            .map_err(|e| ErreurCli::lecture(chemin, &e))?;
    }
    Ok(tampon)
}

/// Lit et vérifie un thème : le refus porte sa phrase et son code stable (celui des vecteurs d'or).
///
/// # Errors
/// Le thème est refusé (code 1).
pub fn theme(octets: &[u8]) -> Resultat<dashboard_plugin::theme::Theme> {
    dashboard_plugin::theme::lire(octets)
        .map_err(|e| ErreurCli::plugin(format!("Thème refusé : {} [{}]", e.phrase(), e.code())))
}

/// Lit et vérifie un gabarit de musique : le refus porte sa phrase et son code stable (celui des vecteurs d'or).
///
/// # Errors
/// Le gabarit est refusé (code 1).
pub fn gabarit(octets: &[u8]) -> Resultat<dashboard_plugin::gabarit_musique::Gabarit> {
    dashboard_plugin::gabarit_musique::lire(octets)
        .map_err(|e| ErreurCli::plugin(format!("Gabarit refusé : {} [{}]", e.phrase(), e.code())))
}

/// Lit une réponse confrontée au composant du manifeste, puis ses objets riches à ses commandes : ce que le Dashboard
/// fait avant de dessiner (un objet qui cite une commande absente ou de la mauvaise forme garde son refus).
///
/// # Errors
/// Le contrat refuse la réponse (code 1).
pub fn reponse(octets: &[u8], manifeste: &Manifeste) -> Resultat<Reponse> {
    Reponse::depuis_json(octets, manifeste.composant)
        .map(|r| r.resoudre_commandes_riches(&manifeste.commandes))
        .map_err(|e| ErreurCli::plugin(format!("Réponse refusée : {}", phrase_refus(&e))))
}
