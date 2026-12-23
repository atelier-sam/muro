//! Dessiner un plugin avec le moteur de dessin du MUR. Le SDK n'a aucun moteur de dessin : il demande au Dashboard
//! (`AtelierDashboard --render-plugin`), qui dessine la carte avec les mêmes composants, polices et couleurs que
//! l'écran, et qui écrit un PNG.
//!
//! Le piège que cette porte garde : un Dashboard installé AVANT ce mode ne connaît pas `--render-plugin`, et le
//! lancer ouvrirait toute l'application (fenêtre, moteur de surveillance, réseau) au lieu d'écrire une image. On
//! cherche donc l'identifiant du protocole DANS le binaire avant de le lancer ; absent, on refuse sans rien lancer.

use std::ffi::OsString;
use std::fs::OpenOptions;
use std::io::{Read, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::AtomicBool;
use std::time::{Duration, Instant};

use dashboard_plugin::Forme;

use crate::erreur::{ErreurCli, Resultat};
use crate::run::lecteur;

/// L'identifiant du protocole, en deux exemplaires : ici et dans `RenduPlugin.swift` (un test compare les deux).
pub const PROTOCOLE: &str = "atelier-dashboard-render-plugin/1";
/// Où l'app installée vit sur ce Mac.
pub const HOTE_PAR_DEFAUT: &str = "/Applications/AtelierDashboard.app/Contents/MacOS/AtelierDashboard";
/// La variable qui désigne un autre binaire (une compilation en cours de travail, par exemple).
pub const VARIABLE_HOTE: &str = "ATELIER_DASHBOARD_BIN";
/// Le dessin d'une carte prend une fraction de seconde ; au-delà, l'hôte est arrêté.
const DELAI_HOTE: Duration = Duration::from_secs(60);
/// Ce qu'on garde de ce que l'hôte écrit sur sa sortie d'erreur.
const ERREUR_GARDEE: usize = 8 * 1024;

/// Le thème de la carte.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Theme {
    /// Le jour (défaut du mur).
    Clair,
    /// La nuit.
    Sombre,
}

impl Theme {
    /// L'écriture attendue par l'hôte.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Theme::Clair => "clair",
            Theme::Sombre => "sombre",
        }
    }
}

/// Le binaire à lancer : l'option, sinon la variable `ATELIER_DASHBOARD_BIN`, sinon l'app installée.
#[must_use]
pub fn choisir_hote(option: Option<&Path>, variable: Option<OsString>) -> PathBuf {
    if let Some(o) = option {
        return o.to_path_buf();
    }
    match variable.filter(|v| !v.is_empty()) {
        Some(v) => PathBuf::from(v),
        None => PathBuf::from(HOTE_PAR_DEFAUT),
    }
}

/// Le binaire sait-il dessiner un plugin ? Cherche `PROTOCOLE` dans ses octets, par blocs (un exécutable fait des
/// dizaines de Mo) avec le recouvrement qu'il faut pour ne pas rater un identifiant à cheval sur deux blocs.
///
/// # Errors
/// Le binaire n'existe pas ou ne se lit pas.
pub fn hote_sait_dessiner(hote: &Path) -> Resultat<bool> {
    let mut f = std::fs::File::open(hote).map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            ErreurCli::appel(format!(
                "Dashboard introuvable : « {} ». Installe l'app, ou désigne un binaire avec --hote ou {VARIABLE_HOTE}.",
                hote.display()
            ))
        } else {
            ErreurCli::lecture(hote, &e)
        }
    })?;
    let cherche = PROTOCOLE.as_bytes();
    let mut vu: Vec<u8> = Vec::with_capacity(1 << 20);
    let mut bloc = vec![0u8; 1 << 20];
    loop {
        let n = f.read(&mut bloc).map_err(|e| ErreurCli::lecture(hote, &e))?;
        if n == 0 {
            return Ok(false);
        }
        vu.extend(bloc.iter().take(n));
        if vu.windows(cherche.len()).any(|fenetre| fenetre == cherche) {
            return Ok(true);
        }
        // Les derniers octets peuvent être le début de l'identifiant : on les garde pour le bloc suivant.
        let garde = cherche.len().saturating_sub(1);
        if vu.len() > garde {
            vu.drain(..vu.len() - garde);
        }
    }
}

/// Un fichier temporaire qui disparaît avec lui, même sur une erreur : la réponse d'un plugin n'a pas à rester dans
/// `/tmp`.
#[derive(Debug)]
pub struct Temporaire {
    chemin: PathBuf,
}

impl Temporaire {
    /// Écrit `octets` dans un fichier neuf (création exclusive, lisible par la personne seule).
    ///
    /// # Errors
    /// Le fichier ne peut pas être créé.
    pub fn ecrire(octets: &[u8]) -> Resultat<Self> {
        let nanos = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.subsec_nanos());
        let chemin = std::env::temp_dir().join(format!("dashboard-plugin-{}-{nanos}.json", std::process::id()));
        let mut f = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&chemin)
            .map_err(|e| ErreurCli::ecriture(&chemin, &e))?;
        // Le fichier existe : il est à nous, `Drop` le retirera même si l'écriture échoue.
        let temporaire = Self { chemin };
        f.write_all(octets).map_err(|e| ErreurCli::ecriture(&temporaire.chemin, &e))?;
        Ok(temporaire)
    }

    /// Son chemin.
    #[must_use]
    pub fn chemin(&self) -> &Path {
        &self.chemin
    }
}

impl Drop for Temporaire {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.chemin);
    }
}

/// Ce qu'on demande à l'hôte de dessiner.
#[derive(Debug)]
pub struct DemandeRendu<'a> {
    /// Le `plugin.json`.
    pub manifeste: &'a Path,
    /// Une réponse déjà vérifiée par le contrat.
    pub reponse: &'a Path,
    /// La forme à dessiner ; absente, la première du manifeste.
    pub forme: Option<Forme>,
    /// Le thème.
    pub theme: Theme,
    /// L'instant jugé (secondes depuis 1970) ; absent, celui de la réponse (donc fraîche).
    pub maintenant: Option<i64>,
    /// Le PNG à écrire.
    pub sortie: &'a Path,
    /// Le binaire du Dashboard.
    pub hote: &'a Path,
}

/// Les arguments exacts passés à l'hôte (purs, testés : c'est le contrat de ligne de commande de `RenduPlugin.swift`).
#[must_use]
pub fn arguments_hote(d: &DemandeRendu<'_>) -> Vec<OsString> {
    let mut a: Vec<OsString> = vec!["--render-plugin".into(), d.manifeste.into(), "--reponse".into(), d.reponse.into()];
    if let Some(f) = d.forme {
        a.extend(["--forme".into(), f.as_str().into()]);
    }
    a.extend(["--theme".into(), d.theme.as_str().into()]);
    if let Some(m) = d.maintenant {
        a.extend(["--maintenant".into(), m.to_string().into()]);
    }
    a.extend(["--sortie".into(), d.sortie.into()]);
    a
}

/// Fait dessiner la carte par l'hôte. Ne lance l'hôte que s'il porte l'identifiant du protocole.
///
/// # Errors
/// L'hôte est absent ou trop ancien (code 2) ; il refuse le manifeste ou la réponse (code 1) ; il ne dessine pas,
/// n'écrit pas, ou dépasse son délai (code 2).
pub fn rendre(d: &DemandeRendu<'_>) -> Resultat<()> {
    if !hote_sait_dessiner(d.hote)? {
        return Err(ErreurCli::appel(format!(
            "Le Dashboard « {} » ne sait pas dessiner un plugin (il ne porte pas « {PROTOCOLE} ») : le lancer ouvrirait \
             toute l'application. Installe une version plus récente, ou désigne un binaire à jour avec --hote.",
            d.hote.display()
        )));
    }
    let mut enfant = Command::new(d.hote)
        .args(arguments_hote(d))
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| ErreurCli::appel(format!("Le Dashboard « {} » n'a pas pu être lancé : {e}.", d.hote.display())))?;
    let erreur = enfant.stderr.take().map(|f| lecteur(f, usize::MAX, ERREUR_GARDEE, Arc::new(AtomicBool::new(false))));

    let echeance = Instant::now() + DELAI_HOTE;
    let statut = loop {
        match enfant.try_wait() {
            Ok(Some(s)) => break s,
            Ok(None) => {}
            Err(e) => {
                let _ = enfant.kill();
                let _ = enfant.wait();
                return Err(ErreurCli::appel(format!("Le Dashboard n'a pas pu être attendu : {e}.")));
            }
        }
        if Instant::now() >= echeance {
            let _ = enfant.kill();
            let _ = enfant.wait();
            return Err(ErreurCli::appel(format!(
                "Le Dashboard n'a pas dessiné en {} s : il a été arrêté.",
                DELAI_HOTE.as_secs()
            )));
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    let dit = erreur.and_then(|r| r.recv_timeout(Duration::from_secs(2)).ok()).unwrap_or_default();
    let dit = String::from_utf8_lossy(&dit);
    let dit = dit.trim();
    match statut.code() {
        Some(0) => Ok(()),
        // 65 : l'hôte refuse le manifeste, la réponse ou la forme ; il en dit la phrase, c'est le travail de l'auteur.
        Some(65) => Err(ErreurCli::plugin(if dit.is_empty() {
            "Le Dashboard refuse ce plugin.".to_owned()
        } else {
            dit.to_owned()
        })),
        autre => {
            let code = autre.map_or_else(|| "un signal".to_owned(), |c| format!("le code {c}"));
            Err(ErreurCli::appel(if dit.is_empty() {
                format!("Le Dashboard s'est arrêté avec {code} sans rien dire.")
            } else {
                format!("Le Dashboard s'est arrêté avec {code} : {dit}")
            }))
        }
    }
}
