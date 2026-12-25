//! Outils des tests : un dossier jetable, des plugins faits à la main, la commande jouée en mémoire.
#![allow(dead_code, clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

pub mod depot;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Mutex, MutexGuard, PoisonError};

static VERROU: Mutex<()> = Mutex::new(());
static COMPTEUR: AtomicU32 = AtomicU32::new(0);

/// Les tests écrivent des scripts puis les lancent : deux threads qui forkent pendant qu'un fichier est ouvert en
/// écriture donnent « Text file busy ». On les joue donc l'un après l'autre.
pub fn serie() -> MutexGuard<'static, ()> {
    VERROU.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Un dossier qui disparaît avec lui.
pub struct Jetable {
    pub chemin: PathBuf,
}

impl Jetable {
    pub fn nouveau() -> Self {
        let n = COMPTEUR.fetch_add(1, Ordering::SeqCst);
        let chemin = std::fs::canonicalize(std::env::temp_dir())
            .unwrap()
            .join(format!("dashboard-plugin-test-{}-{n}", std::process::id()));
        std::fs::create_dir_all(&chemin).unwrap();
        Self { chemin }
    }

    pub fn fichier(&self, nom: &str, contenu: &str) -> PathBuf {
        let p = self.chemin.join(nom);
        std::fs::write(&p, contenu).unwrap();
        p
    }

    pub fn script(&self, nom: &str, contenu: &str) -> PathBuf {
        let p = self.fichier(nom, contenu);
        std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o755)).unwrap();
        p
    }

    pub fn sous(&self, nom: &str) -> PathBuf {
        let p = self.chemin.join(nom);
        std::fs::create_dir_all(&p).unwrap();
        p
    }
}

impl Drop for Jetable {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.chemin);
    }
}

/// Joue la commande en mémoire, messages en français : (code, sortie standard, sortie d'erreur).
pub fn lancer(args: &[&str]) -> (i32, String, String) {
    lancer_en("fr", args)
}

/// La même, dans une langue : jamais celle de la machine qui joue les épreuves.
pub fn lancer_en(langue: &str, args: &[&str]) -> (i32, String, String) {
    let mut out = Vec::new();
    let mut err = Vec::new();
    let mut tout = vec!["dashboard-plugin", "--lang", langue];
    tout.extend_from_slice(args);
    let code = dashboard_plugin_cli::cli::executer(tout, &mut out, &mut err);
    (code, String::from_utf8_lossy(&out).into_owned(), String::from_utf8_lossy(&err).into_owned())
}

pub fn texte(p: &Path) -> &str {
    p.to_str().unwrap()
}

/// Un manifeste `exec` minimal.
pub fn manifeste_exec(composant: &str, formes: &str, extra: &str) -> String {
    format!(
        r#"{{"schema":1,"id":"essai","nom":"Essai","version":"1.0.0","composant":"{composant}","formes":{formes},
        "transport":{{"type":"exec","argv":["{{dossier}}/lire.sh"]}}{extra}}}"#
    )
}

/// Une réponse `stat` datée de `epoch`.
pub fn reponse_stat(epoch: i64, actions: &str) -> String {
    format!(
        r#"{{"schema":1,"generated_at_epoch":{epoch},"status":"ok","donnees":{{"valeur":"7"}},"actions":{actions}}}"#
    )
}

pub fn maintenant() -> i64 {
    i64::try_from(std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs()).unwrap()
}
