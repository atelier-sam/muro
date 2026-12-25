//! Où est le plugin : un dossier (qui contient `plugin.json`) ou le `plugin.json` lui-même. Le dossier du plugin
//! est celui qui REMPLACE le jeton `{dossier}` du manifeste, comme sur le Dashboard.

use std::path::{Path, PathBuf};

use crate::dit;
use crate::erreur::{ErreurCli, Resultat};
use crate::langue::programme;

/// Un plugin sur le disque.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Plugin {
    /// Le `plugin.json`.
    pub manifeste: PathBuf,
    /// Son dossier, en chemin ABSOLU (le jeton `{dossier}` est remplacé par lui).
    pub dossier: PathBuf,
}

/// Trouve le manifeste et le dossier d'un plugin désigné par l'argument de la ligne de commande.
///
/// # Errors
/// Le chemin n'existe pas, ou le dossier ne contient pas de `plugin.json`.
pub fn localiser(arg: &Path) -> Resultat<Plugin> {
    let absolu = std::path::absolute(arg).map_err(|e| ErreurCli::lecture(arg, &e))?;
    let meta = std::fs::metadata(&absolu).map_err(|e| ErreurCli::lecture(&absolu, &e))?;
    if meta.is_dir() {
        let manifeste = absolu.join("plugin.json");
        if !manifeste.is_file() {
            return Err(ErreurCli::appel(dit!(
                "Pas de plugin.json dans « {} » : `{} init` en crée un.",
                "No plugin.json in \"{}\": `{} init` creates one.",
                absolu.display(),
                programme()
            )));
        }
        return Ok(Plugin { manifeste, dossier: absolu });
    }
    let dossier = absolu.parent().map_or_else(|| PathBuf::from("/"), Path::to_path_buf);
    Ok(Plugin { manifeste: absolu, dossier })
}

/// Le dossier du plugin, en texte (le contrat parle en `str`).
///
/// # Errors
/// Le chemin n'est pas de l'UTF-8 : un manifeste ne peut pas le nommer.
pub fn dossier_en_texte(plugin: &Plugin) -> Resultat<String> {
    plugin.dossier.to_str().map(str::to_owned).ok_or_else(|| {
        ErreurCli::appel(dit!(
            "Le dossier « {} » n'est pas de l'UTF-8 : un plugin ne peut pas y vivre.", "The folder \"{}\" isn't UTF-8: a plugin can't live there.",
            plugin.dossier.display()
        ))
    })
}
