//! Lancer un plugin comme le Dashboard le lancerait : argv exact (jamais un shell), environnement réduit à PATH et
//! HOME, entrée vide, dossier du plugin comme répertoire de travail, 256 Ko de sortie au plus, 10 s au plus.
//!
//! Comme l'hôte, le plugin a son groupe de processus et le groupe entier est frappé à CHAQUE sortie, normale ou non
//! (un `sleep 600 &` laissé derrière lui ne survit pas à son JSON), et le plugin n'est réapé qu'APRÈS le dernier
//! coup : tant qu'il ne l'est pas, son PID est à nous (aucun autre processus ne peut le reprendre), donc frapper
//! `-pid` ne peut pas toucher un inconnu. On attend sa fin par `waitid(WEXITED | WNOWAIT)`, pas par `try_wait`, qui
//! réape. Aucun code `unsafe` dans ce SDK : c'est `rustix` qui parle au système.
//!
//! La lecture d'un fichier ouvre UNE fois, juge le descripteur (pas le chemin) et lit 256 Ko + 1 au plus.

use std::fs::OpenOptions;
use std::io::Read;
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;
use std::process::{Child, Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc;
use std::time::{Duration, Instant};

use dashboard_plugin::manifeste::{Manifeste, Transport};
use dashboard_plugin::reponse;
use dashboard_plugin::texte;
use std::os::unix::process::CommandExt;

use rustix::fs::OFlags;
use rustix::process::{Pid, Signal, WaitId, WaitIdOptions, kill_process_group, waitid};

use crate::dit;
use crate::erreur::{ErreurCli, Resultat};
use crate::langue::programme;

/// Le délai de l'hôte.
pub const DELAI_PAR_DEFAUT: Duration = Duration::from_secs(10);
/// Le PATH que l'hôte donne aux plugins, et rien d'autre que HOME en plus.
pub const PATH_FIXE: &str = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin";
/// Ce qu'on garde de la sortie d'erreur d'un plugin pour la dire.
const ERREUR_GARDEE: usize = 16 * 1024;
/// Au-delà, le plugin est arrêté : il noierait le tube.
const ERREUR_MAX: usize = 1024 * 1024;

/// Ce qu'une lecture a rendu.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Lecture {
    /// Les octets bruts de la réponse.
    pub octets: Vec<u8>,
    /// Combien de temps la lecture a pris.
    pub duree: Duration,
}

/// Lit la réponse d'un plugin par son transport.
///
/// # Errors
/// Le programme ne se lance pas, dépasse son délai ou sa taille, quitte en échec ; le fichier est absent ou trop
/// gros ; le transport est `http` (le SDK ne fait aucun accès réseau).
pub fn lire_transport(m: &Manifeste, dossier: &str, delai: Duration) -> Resultat<Lecture> {
    let debut = Instant::now();
    let octets = match m.transport_resolu(dossier) {
        Transport::Exec { argv } => lancer(&argv, Path::new(dossier), delai)?,
        Transport::File { chemin } => lire_fichier(Path::new(&chemin))?,
        Transport::Http { url, .. } => {
            return Err(ErreurCli::appel(dit!(
                "Ce plugin lit « {url} » : le SDK ne fait aucun accès réseau. Enregistre la réponse dans un fichier et \
                 passe-la avec --reponse (`validate`, `render`).",
                "This plugin reads \"{url}\": this tool makes no network request. Save the answer to a file and pass it \
                 with --response (`validate`, `render`)."
            )));
        }
        Transport::Wasm { module, .. } => {
            // `run` et `render` passent un module par la boîte (`boite::rendre_dans_la_boite`) avant d'arriver ici.
            return Err(ErreurCli::appel(dit!(
                "Ce plugin est un module WebAssembly ({module}) : il ne se lance pas, la boîte le rend (`{} run`).",
                "This plugin is a WebAssembly module ({module}): it isn't launched, the sandbox runs it (`{} run`).",
                programme()
            )));
        }
    };
    Ok(Lecture { octets, duree: debut.elapsed() })
}

/// Un fichier ordinaire (les liens sont suivis), de 256 Ko au plus : les règles de l'hôte.
///
/// Le fichier est ouvert UNE fois et c'est le descripteur qu'on juge (`fstat`), puis qu'on lit : un chemin dont le
/// contenu change entre le contrôle et la lecture ne peut plus faire allouer plus que 256 Ko + 1 (revue Codex du
/// 09/11, MED 7). L'ouverture est non bloquante : un tube nommé sans écrivain bloquerait pour toujours, il est
/// refusé plus bas comme « pas un fichier ordinaire ».
fn lire_fichier(chemin: &Path) -> Resultat<Vec<u8>> {
    let impossible = |e: std::io::Error| {
        if e.kind() == std::io::ErrorKind::NotFound {
            ErreurCli::plugin(dit!("Le fichier « {} » n'existe pas.", "The file \"{}\" doesn't exist.", chemin.display()))
        } else {
            ErreurCli::plugin(dit!("Le fichier « {} » ne peut pas être lu : {e}.", "The file \"{}\" can't be read: {e}.", chemin.display()))
        }
    };
    let drapeau = i32::try_from(OFlags::NONBLOCK.bits()).unwrap_or(0);
    let fichier = OpenOptions::new().read(true).custom_flags(drapeau).open(chemin).map_err(impossible)?;
    let meta = fichier
        .metadata()
        .map_err(|e| ErreurCli::plugin(dit!("Le fichier « {} » ne peut pas être lu : {e}.", "The file \"{}\" can't be read: {e}.", chemin.display())))?;
    if !meta.is_file() {
        return Err(ErreurCli::plugin(dit!("« {} » n'est pas un fichier ordinaire.", "\"{}\" isn't a regular file.", chemin.display())));
    }
    let trop_gros =
        || ErreurCli::plugin(dit!("Le fichier « {} » dépasse {} Ko.", "The file \"{}\" is larger than {} KB.", chemin.display(), reponse::TAILLE_MAX / 1024));
    if meta.len() > reponse::TAILLE_MAX as u64 {
        return Err(trop_gros());
    }
    match lire_borne(fichier, reponse::TAILLE_MAX) {
        Ok(Some(octets)) => Ok(octets),
        Ok(None) => Err(trop_gros()),
        Err(e) => Err(ErreurCli::plugin(dit!("Le fichier « {} » ne peut pas être lu : {e}.", "The file \"{}\" can't be read: {e}.", chemin.display()))),
    }
}

/// Lit `plafond` octets au plus, plus UN pour savoir si le flux en a davantage : `None` s'il dépasse. La mémoire est
/// bornée par `plafond + 1` quel que soit le flux.
pub(crate) fn lire_borne(flux: impl Read, plafond: usize) -> std::io::Result<Option<Vec<u8>>> {
    let mut octets = Vec::new();
    flux.take(plafond as u64 + 1).read_to_end(&mut octets)?;
    Ok((octets.len() <= plafond).then_some(octets))
}

/// Lit jusqu'à `plafond` octets (un de trop signale le dépassement) ; au-delà du plafond de conservation, vide.
pub(crate) fn lecteur(
    mut flux: impl Read + Send + 'static,
    plafond: usize,
    garde: usize,
    depasse: Arc<AtomicBool>,
) -> mpsc::Receiver<Vec<u8>> {
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let mut gardes: Vec<u8> = Vec::new();
        let mut total = 0usize;
        let mut bloc = [0u8; 8192];
        while let Ok(n) = flux.read(&mut bloc) {
            if n == 0 {
                break;
            }
            total += n;
            if gardes.len() < garde {
                let reste = garde - gardes.len();
                gardes.extend(bloc.iter().take(n.min(reste)));
            }
            if total > plafond {
                depasse.store(true, Ordering::SeqCst);
                break;
            }
        }
        let _ = tx.send(gardes);
    });
    rx
}

/// Le plugin a-t-il quitté ? SANS le réaper : tant que `Child::wait` n'a pas été appelé, son PID est à nous et le
/// groupe `-pid` ne peut pas être celui d'un inconnu. `try_wait` réaperait, c'est pourquoi on passe par `waitid`.
pub(crate) fn a_quitte(pid: Pid) -> std::io::Result<bool> {
    let options = WaitIdOptions::EXITED | WaitIdOptions::NOHANG | WaitIdOptions::NOWAIT;
    Ok(waitid(WaitId::Pid(pid), options)?.is_some())
}

/// Frappe le groupe entier du plugin (lui, ses enfants, ses petits-enfants qui n'ont pas quitté le groupe). Au mieux :
/// un groupe déjà vide répond « aucun processus », ce n'est pas une erreur.
fn frapper_le_groupe(pid: Pid) {
    let _ = kill_process_group(pid, Signal::KILL);
}

/// Tue le plugin et son groupe, puis le réape (jamais avant le coup : voir `a_quitte`).
fn tuer(enfant: &mut Child, pid: Pid) {
    frapper_le_groupe(pid);
    let _ = enfant.kill();
    let _ = enfant.wait();
}

fn lancer(argv: &[String], dossier: &Path, delai: Duration) -> Resultat<Vec<u8>> {
    let Some((programme, arguments)) = argv.split_first() else {
        return Err(ErreurCli::plugin(dit!("Le manifeste ne dit aucun programme à lancer.", "The manifest names no program to run.")));
    };
    let maison = std::env::var_os("HOME").unwrap_or_else(|| "/var/empty".into());
    let mut enfant = Command::new(programme)
        .args(arguments)
        .current_dir(dossier)
        .env_clear()
        .env("PATH", PATH_FIXE)
        .env("HOME", maison)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .spawn()
        .map_err(|e| ErreurCli::plugin(dit!("Le programme « {programme} » n'a pas pu être lancé : {e}.", "The program \"{programme}\" couldn't be launched: {e}.")))?;

    let Some(pid) = i32::try_from(enfant.id()).ok().and_then(Pid::from_raw) else {
        let _ = enfant.kill();
        let _ = enfant.wait();
        return Err(ErreurCli::plugin(dit!("Le numéro de processus du plugin est illisible : il a été arrêté.", "The plugin's process number can't be read: it was stopped.")));
    };

    let trop_gros = Arc::new(AtomicBool::new(false));
    let trop_bavard = Arc::new(AtomicBool::new(false));
    let sortie =
        enfant.stdout.take().map(|f| lecteur(f, reponse::TAILLE_MAX, reponse::TAILLE_MAX + 1, Arc::clone(&trop_gros)));
    let erreur = enfant.stderr.take().map(|f| lecteur(f, ERREUR_MAX, ERREUR_GARDEE, Arc::clone(&trop_bavard)));

    let echeance = Instant::now() + delai;
    loop {
        match a_quitte(pid) {
            Ok(true) => break,
            Ok(false) => {}
            Err(e) => {
                tuer(&mut enfant, pid);
                return Err(ErreurCli::plugin(dit!("Le plugin n'a pas pu être attendu : {e}.", "The plugin couldn't be waited for: {e}.")));
            }
        }
        if trop_gros.load(Ordering::SeqCst) || trop_bavard.load(Ordering::SeqCst) {
            tuer(&mut enfant, pid);
            return Err(ErreurCli::plugin(if trop_gros.load(Ordering::SeqCst) {
                dit!(
                    "Le plugin a répondu plus de {} Ko : il a été arrêté.",
                    "The plugin answered more than {} KB: it was stopped.",
                    reponse::TAILLE_MAX / 1024
                )
            } else {
                dit!(
                    "Le plugin a écrit plus d'un Mo d'erreurs : il a été arrêté.",
                    "The plugin wrote more than 1 MB of errors: it was stopped."
                )
            }));
        }
        if Instant::now() >= echeance {
            tuer(&mut enfant, pid);
            return Err(ErreurCli::plugin(dit!(
                "Le plugin n'a pas répondu en {} s : il a été arrêté.", "The plugin didn't answer within {} s: it was stopped.",
                delai.as_secs()
            )));
        }
        std::thread::sleep(Duration::from_millis(10));
    }

    // Le plugin a quitté mais n'est pas encore réapé : son PID est à nous. On frappe le groupe AVANT de le réaper, pour
    // qu'un enfant laissé derrière lui (un `sleep 600 &` aux sorties redirigées) ne lui survive pas (MED 6).
    frapper_le_groupe(pid);
    let statut = match enfant.wait() {
        Ok(s) => s,
        Err(e) => return Err(ErreurCli::plugin(dit!("Le plugin n'a pas pu être attendu : {e}.", "The plugin couldn't be waited for: {e}."))),
    };

    // Le plugin a fini : ses tubes se ferment, sauf s'il a laissé un enfant qui les tient. Deux secondes de grâce.
    let attendre = |rx: Option<mpsc::Receiver<Vec<u8>>>| {
        rx.and_then(|r| r.recv_timeout(Duration::from_secs(2)).ok()).unwrap_or_default()
    };
    let octets = attendre(sortie);
    let diagnostic = attendre(erreur);
    if trop_gros.load(Ordering::SeqCst) {
        return Err(ErreurCli::plugin(dit!("Le plugin a répondu plus de {} Ko.", "The plugin answered more than {} KB.", reponse::TAILLE_MAX / 1024)));
    }
    if !statut.success() {
        let suite = String::from_utf8_lossy(&diagnostic);
        let mut lignes = suite.lines().filter(|l| !l.trim().is_empty());
        // Une trace Python commence par une ligne qui ne dit rien et finit par l'erreur elle-même.
        let premiere = match lignes.next() {
            Some(l) if l.starts_with("Traceback") => lignes.next_back().or(Some(l)),
            l => l,
        }
        .map(|l| texte::assainir_ligne(l, 200));
        let code = statut.code().map_or_else(|| dit!("un signal", "a signal"), |c| dit!("le code {c}", "code {c}"));
        return Err(ErreurCli::plugin(match premiere {
            Some(p) => dit!("Le plugin a quitté avec {code} : {p}", "The plugin exited with {code}: {p}"),
            None => dit!("Le plugin a quitté avec {code}.", "The plugin exited with {code}."),
        }));
    }
    Ok(octets)
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing)]

    use super::*;
    use std::sync::atomic::AtomicUsize;

    /// Un flux fini qui compte ce qu'on lui a pris : la preuve que la lecture est bornée, sans risquer la mémoire.
    struct Compte<R> {
        flux: R,
        pris: Arc<AtomicUsize>,
    }

    impl<R: Read> Read for Compte<R> {
        fn read(&mut self, tampon: &mut [u8]) -> std::io::Result<usize> {
            let n = self.flux.read(tampon)?;
            self.pris.fetch_add(n, Ordering::SeqCst);
            Ok(n)
        }
    }

    #[test]
    fn la_lecture_borne_prend_au_plus_un_octet_de_trop() {
        let pris = Arc::new(AtomicUsize::new(0));
        // 64 Mo disponibles, 256 Ko de plafond : on n'en prend que 256 Ko + 1.
        let flux = Compte { flux: std::io::repeat(b'x').take(64 * 1024 * 1024), pris: Arc::clone(&pris) };
        assert_eq!(lire_borne(flux, 262_144).unwrap(), None, "plus que le plafond : refusé");
        assert_eq!(pris.load(Ordering::SeqCst), 262_145, "un octet de trop, jamais davantage");
    }

    #[test]
    fn la_lecture_borne_rend_tout_jusqu_au_plafond_exact() {
        let exact = vec![b'a'; 1000];
        assert_eq!(lire_borne(&exact[..], 1000).unwrap(), Some(exact.clone()), "exactement le plafond passe");
        assert_eq!(lire_borne(&exact[..], 999).unwrap(), None, "un octet de plus est refusé");
        assert_eq!(lire_borne(&b""[..], 10).unwrap(), Some(Vec::new()), "un flux vide est vide");
    }

    /// `a_quitte` ne réape pas : appelée deux fois sur un plugin fini elle répond deux fois « fini », et le statut
    /// reste à prendre. Un `try_wait` réaperait à la première : la seconde échouerait (plus d'enfant), et le PID serait
    /// libre pour un autre processus, donc `kill(-pid)` pourrait frapper un inconnu.
    #[test]
    fn a_quitte_ne_reape_pas_le_plugin() {
        let mut enfant = Command::new("/usr/bin/true").spawn().unwrap();
        let pid = Pid::from_raw(i32::try_from(enfant.id()).unwrap()).unwrap();
        let debut = Instant::now();
        while !a_quitte(pid).unwrap() {
            assert!(debut.elapsed() < Duration::from_secs(5), "le plugin n'a jamais quitté");
            std::thread::sleep(Duration::from_millis(5));
        }
        assert!(a_quitte(pid).unwrap(), "toujours là, non réapé : une seconde question répond pareil");
        assert!(a_quitte(pid).unwrap());
        let statut = enfant.wait().unwrap();
        assert!(statut.success(), "le statut était encore à prendre");
    }
}
