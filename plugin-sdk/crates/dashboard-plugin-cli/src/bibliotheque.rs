//! Tenir la bibliothèque : du plugin que le robot a contrôlé jusqu'à l'index servi. Toute DÉCISION est ici, essayée ; le script qui
//! appelle ces commandes ne fait que chercher des fichiers et les poser.
//!
//! - `constat` : ce que la dernière réponse du robot dit d'une demande ;
//! - `releve` : les deux modules et le code au commit figé, rejugés ici, et la fiche qu'une personne lit ;
//! - `accord` : accepter un relevé (son empreinte, la lecture, les 48 heures) ;
//! - `accords` : la mémoire de ce qui a été accepté ici, et à qui était chaque identifiant ;
//! - `modules` : l'empreinte de chaque module accepté ou signé d'ici, pour qu'un retrait arrête aussi le fichier ;
//! - `voulu` : l'index décidé ici, seule source de tout ce qui se signe ; retirer, redater, reprendre ;
//! - `servi` : la valeur envoyée au site, et ce qu'il sert vraiment.
//!
//! On ne signe que ce qui a été décidé ici : le site et la forge sont des sorties, jamais des sources.
//!
//! Rien ici ne lance le code d'un auteur : un module se lit, se compile pour être jugé, et ne s'instancie jamais.

pub mod accord;
pub mod accords;
pub mod constat;
pub mod lecture_code;
pub mod modules;
pub mod releve;
pub mod servi;
pub mod voulu;

use std::path::Path;

use crate::erreur::{ErreurCli, Resultat};

/// Écrit un fichier d'un seul coup : une interruption laisse l'ancien, jamais une moitié.
pub(crate) fn poser(chemin: &Path, octets: &[u8]) -> Resultat<()> {
    let mut voisin = chemin.as_os_str().to_owned();
    voisin.push(".neuf");
    let voisin = Path::new(&voisin);
    std::fs::write(voisin, octets).map_err(|e| ErreurCli::ecriture(voisin, &e))?;
    std::fs::rename(voisin, chemin).map_err(|e| ErreurCli::ecriture(chemin, &e))
}

/// Un texte d'inconnu tel qu'il s'écrit sans effet : tout ce qui n'est pas de l'ASCII visible, et le guillemet oblique, devient
/// son numéro. Un caractère qui inverse le sens du texte doit se VOIR dans la fiche, pas y agir.
pub(crate) fn visible(s: &str) -> String {
    let mut r = String::with_capacity(s.len());
    for c in s.chars() {
        if (c.is_ascii_graphic() && c != '`') || c == ' ' {
            r.push(c);
        } else {
            r.push_str(&format!("<U+{:04X}>", u32::from(c)));
        }
    }
    r
}
