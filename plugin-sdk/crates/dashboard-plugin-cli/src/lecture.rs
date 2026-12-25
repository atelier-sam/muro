//! Lire le manifeste et les réponses comme l'hôte : le même lecteur de contrat, les mêmes phrases, les mêmes codes.

use std::io::Read;
use std::path::Path;

use dashboard_plugin::ErreurContrat;
use dashboard_plugin::manifeste::Manifeste;
use dashboard_plugin::reponse::{self, Reponse};

use crate::chemins::Plugin;
use crate::dit;
use crate::erreur::{ErreurCli, Resultat};
use crate::langue;

/// La phrase d'un refus du contrat, avec son code stable entre crochets (celui des vecteurs d'or).
#[must_use]
pub fn phrase_refus(e: &ErreurContrat) -> String {
    let phrase = if langue::anglais() { e.phrase_anglaise() } else { e.phrase() };
    format!("{phrase} [{}]", e.code.as_str())
}

/// Lit et vérifie le manifeste d'un plugin.
///
/// # Errors
/// Le fichier est illisible (code 2), ou le contrat le refuse (code 1).
pub fn manifeste(plugin: &Plugin) -> Resultat<Manifeste> {
    let octets = std::fs::read(&plugin.manifeste).map_err(|e| ErreurCli::lecture(&plugin.manifeste, &e))?;
    Manifeste::depuis_json(&octets).map_err(|e| ErreurCli::plugin(dit!("Manifeste refusé : {}", "Manifest refused: {}", phrase_refus(&e))))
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

/// Les octets d'une réponse, avec sa date si elle n'en portait pas : l'app qui dessine l'image lit un fichier, elle ne peut
/// pas savoir que le programme vient d'être lancé.
#[must_use]
pub fn datee(octets: Vec<u8>, epoch: i64) -> Vec<u8> {
    match serde_json::from_slice(&octets) {
        Ok(serde_json::Value::Object(mut o)) if !o.contains_key("generated_at_epoch") => {
            o.insert("generated_at_epoch".to_owned(), epoch.into());
            serde_json::Value::Object(o).to_string().into_bytes()
        }
        _ => octets,
    }
}

/// Les champs de la version 2 qu'un document de version 1 écrit pour rien : le contrat les ignore, comme tout champ inconnu,
/// et son auteur chercherait longtemps pourquoi ses réglages n'apparaissent pas.
#[must_use]
pub fn champs_ignores(octets: &[u8]) -> Vec<String> {
    const V2: [&str; 19] = [
        "nom_traduit", "translated_name", "reglages", "settings", "secrets", "commandes", "commands", "abonnement", "subscription", "points", "connecteurs",
        "connectors", "choregraphie", "choreography", "commandes_riches", "rich_controls", "musique", "music", "carte",
    ];
    let Ok(serde_json::Value::Object(o)) = serde_json::from_slice(octets) else { return Vec::new() };
    if o.get("schema").is_some_and(|s| s.as_i64() != Some(1)) {
        return Vec::new();
    }
    o.keys()
        .filter(|k| V2.contains(&k.as_str()) || *k == "card")
        .map(|k| {
            dit!(
                "Attention   « {k} » est ignoré : il demande \"schema\": 2.",
                "Warning     \"{k}\" is ignored: it needs \"schema\": 2."
            )
        })
        .collect()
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

/// Lit à l'instant `lue_a` une réponse confrontée au manifeste, puis ses objets riches à ses commandes : ce que le Dashboard
/// fait avant de dessiner (un objet qui cite une commande absente ou de la mauvaise forme garde son refus).
///
/// # Errors
/// Le contrat refuse la réponse (code 1).
pub fn reponse(octets: &[u8], manifeste: &Manifeste, lue_a: i64) -> Resultat<Reponse> {
    Reponse::depuis_plugin(octets, manifeste, lue_a)
        .map(|r| r.resoudre_commandes_riches(&manifeste.commandes))
        .map_err(|e| ErreurCli::plugin(dit!("Réponse refusée : {}", "Answer refused: {}", phrase_refus(&e))))
}
