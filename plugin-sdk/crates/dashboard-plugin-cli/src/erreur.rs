//! Les échecs de la ligne de commande : une phrase (`langue`), et un code de sortie qui distingue « ton plugin est
//! refusé » (1, le travail de l'auteur) de « la commande est mal appelée ou le disque ne répond pas » (2).

use std::fmt;

use crate::dit;

/// Un échec, avec le code de sortie du processus.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ErreurCli {
    /// 1 = le plugin (manifeste, réponse, lancement) est refusé ; 2 = mauvais appel ou entrée-sortie.
    pub code: i32,
    /// La phrase dite à la personne.
    pub message: String,
}

impl ErreurCli {
    /// Le plugin est refusé : manifeste, réponse, lancement ou fraîcheur.
    #[must_use]
    pub fn plugin(message: impl Into<String>) -> Self {
        Self { code: 1, message: message.into() }
    }

    /// La commande est mal appelée, ou un fichier ne se lit pas ou ne s'écrit pas.
    #[must_use]
    pub fn appel(message: impl Into<String>) -> Self {
        Self { code: 2, message: message.into() }
    }

    /// Un fichier illisible.
    #[must_use]
    pub fn lecture(chemin: &std::path::Path, raison: &std::io::Error) -> Self {
        Self::appel(dit!("Impossible de lire « {} » : {raison}.", "Can't read \"{}\": {raison}.", chemin.display()))
    }

    /// Un fichier qu'on ne peut pas écrire.
    #[must_use]
    pub fn ecriture(chemin: &std::path::Path, raison: &std::io::Error) -> Self {
        Self::appel(dit!("Impossible d'écrire « {} » : {raison}.", "Can't write \"{}\": {raison}.", chemin.display()))
    }
}

impl fmt::Display for ErreurCli {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

impl std::error::Error for ErreurCli {}

/// Le résultat d'une commande.
pub type Resultat<T> = Result<T, ErreurCli>;
