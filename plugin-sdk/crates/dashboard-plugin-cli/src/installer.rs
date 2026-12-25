//! `install` : vérifier un plugin, puis le copier dans le dossier des plugins de Muro. Rien de plus : le registre des
//! approbations n'est ni lu ni écrit. Un plugin installé ici n'est ni lancé ni lu tant que la personne ne l'a pas approuvé
//! dans l'app, et remplacer un plugin approuvé change son empreinte, donc le suspend.
//!
//! La copie n'écrit que dans ce dossier : un lien symbolique, à la source ou à l'arrivée, est refusé (il ferait lire ou
//! écrire ailleurs). Elle se prépare dans un dossier caché voisin, que l'app ignore, puis prend sa place d'un seul geste :
//! Muro ne voit jamais un plugin à moitié copié.

use std::path::{Path, PathBuf};

use dashboard_plugin::manifeste::{JETON_DOSSIER, Manifeste, Transport};

use crate::chemins::{self, Plugin};
use crate::dit;
use crate::erreur::{ErreurCli, Resultat};
use crate::{boite, lecture};

/// Le dossier des plugins de Muro, depuis le dossier de la personne.
const DOSSIER_DES_PLUGINS: &str = "Library/Application Support/Muro/plugins";
/// La marque d'un plugin posé par le catalogue de l'app (`InstallationCatalogue.swift`) : lui seul le remplace.
const MARQUE_CATALOGUE: &str = ".catalogue";
/// Ce qui ne sert pas au plugin installé, et pèse.
const IGNORES: [&str; 3] = ["target", "node_modules", "__pycache__"];
const FICHIERS_MAX: usize = 2_000;
const OCTETS_MAX: u64 = 64 << 20;

/// Le dossier des plugins de Muro de la personne qui lance l'outil.
///
/// # Errors
/// `HOME` n'est pas posé.
pub fn dossier_des_plugins() -> Resultat<PathBuf> {
    std::env::var_os("HOME")
        .filter(|h| !h.is_empty())
        .map(|h| PathBuf::from(h).join(DOSSIER_DES_PLUGINS))
        .ok_or_else(|| ErreurCli::appel(dit!("La variable HOME n'est pas posée.", "The HOME variable isn't set.")))
}

/// Ce qu'une installation a fait.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Installation {
    /// Où le plugin est maintenant.
    pub dossier: PathBuf,
    /// L'identifiant du plugin.
    pub id: String,
    /// Une version précédente a été remplacée.
    pub remplace: bool,
    /// Ce que l'app refusera sans doute d'approuver, en phrases.
    pub avertissements: Vec<String>,
}

/// Vérifie `source` puis le copie dans `racine` (le dossier des plugins), sous son identifiant.
///
/// # Errors
/// Le plugin est refusé, un lien symbolique est en cause, il est déjà installé (sans `remplacer`), ou le disque refuse.
pub fn installer(source: &Path, racine: &Path, remplacer: bool) -> Resultat<Installation> {
    let plugin = chemins::localiser(source)?;
    let manifeste = lecture::manifeste(&plugin)?;
    let avertissements = verifier_les_fichiers(&plugin, &manifeste)?;

    // Un lien à la place du dossier des plugins (ou de celui de Muro) enverrait la copie ailleurs.
    for d in [racine.parent(), Some(racine)].into_iter().flatten() {
        if est_un_lien(d) {
            return Err(refus_de_lien(d));
        }
    }
    std::fs::create_dir_all(racine).map_err(|e| ErreurCli::ecriture(racine, &e))?;
    let racine = racine.canonicalize().map_err(|e| ErreurCli::lecture(racine, &e))?;
    // L'identifiant est déjà jugé (minuscules, chiffres, tirets) : il ne peut pas sortir du dossier.
    let arrivee = racine.join(&manifeste.id);
    if est_un_lien(&arrivee) {
        return Err(refus_de_lien(&arrivee));
    }
    let depart = plugin.dossier.canonicalize().map_err(|e| ErreurCli::lecture(&plugin.dossier, &e))?;
    if racine.starts_with(&depart) || depart.starts_with(&racine) {
        return Err(ErreurCli::appel(dit!(
            "« {} » est déjà dans le dossier des plugins : il n'y a rien à copier.",
            "\"{}\" is already in the plugins folder: there is nothing to copy.",
            depart.display()
        )));
    }
    let remplace = arrivee.exists();
    if remplace {
        if arrivee.join(MARQUE_CATALOGUE).exists() {
            return Err(ErreurCli::appel(dit!(
                "« {} » vient du catalogue : retire-le d'abord dans l'app.",
                "\"{}\" comes from the catalogue: remove it in the app first.",
                manifeste.id
            )));
        }
        if !remplacer {
            return Err(ErreurCli::appel(dit!(
                "« {} » est déjà installé : --forcer (ou `replace`) le remplace.",
                "\"{}\" is already installed: --force (or `replace`) replaces it.",
                manifeste.id
            )));
        }
    }

    let prepare = racine.join(format!(".{}.installation-{}", manifeste.id, std::process::id()));
    let ancien = racine.join(format!(".{}.ancien-{}", manifeste.id, std::process::id()));
    let _ = std::fs::remove_dir_all(&prepare);
    let pose = copier(&depart, &prepare, &mut Compte::default()).and_then(|()| {
        if remplace {
            std::fs::rename(&arrivee, &ancien).map_err(|e| ErreurCli::ecriture(&arrivee, &e))?;
        }
        std::fs::rename(&prepare, &arrivee).map_err(|e| {
            // L'ancienne version reprend sa place : un échec ne désinstalle rien.
            let _ = std::fs::rename(&ancien, &arrivee);
            ErreurCli::ecriture(&arrivee, &e)
        })
    });
    let _ = std::fs::remove_dir_all(&prepare);
    pose?;
    let _ = std::fs::remove_dir_all(&ancien);
    Ok(Installation { dossier: arrivee, id: manifeste.id, remplace, avertissements })
}

fn est_un_lien(c: &Path) -> bool {
    std::fs::symlink_metadata(c).is_ok_and(|m| m.file_type().is_symlink())
}

fn refus_de_lien(c: &Path) -> ErreurCli {
    ErreurCli::appel(dit!(
        "« {} » est un lien symbolique : rien n'est copié à travers lui.",
        "\"{}\" is a symbolic link: nothing is copied through it.",
        c.display()
    ))
}

/// Les fichiers que le manifeste nomme dans son dossier sont-ils là ? Mieux vaut le dire ici que sur le mur.
fn verifier_les_fichiers(plugin: &Plugin, m: &Manifeste) -> Resultat<Vec<String>> {
    let dossier = chemins::dossier_en_texte(plugin)?;
    let absent = |c: &str| {
        ErreurCli::plugin(dit!("Le fichier « {c} » n'existe pas.", "The file \"{c}\" doesn't exist."))
    };
    let mut avertissements = Vec::new();
    match (&m.transport, m.transport_resolu(&dossier)) {
        (Transport::Exec { argv: ecrits }, Transport::Exec { argv }) => {
            let du_dossier = |e: &String| e.starts_with(JETON_DOSSIER);
            for (_, resolu) in ecrits.iter().zip(&argv).filter(|(e, _)| du_dossier(e)) {
                if !Path::new(resolu).exists() {
                    return Err(absent(resolu));
                }
            }
            if !ecrits.iter().any(du_dossier) {
                avertissements.push(dit!(
                    "« argv » ne nomme aucun fichier du dossier du plugin ({{dossier}}/…) : l'app refusera de l'approuver.",
                    "\"argv\" names no file from the plugin's folder ({{folder}}/…): the app will refuse to approve it."
                ));
            }
        }
        (Transport::File { chemin: ecrit }, Transport::File { chemin }) if ecrit.starts_with(JETON_DOSSIER) => {
            if !Path::new(&chemin).exists() {
                return Err(absent(&chemin));
            }
        }
        (Transport::Wasm { .. }, _) => {
            if let Some(chemin) = m.chemin_module(&dossier) {
                if !Path::new(&chemin).exists() {
                    return Err(absent(&chemin));
                }
                boite::verifier_module(Path::new(&chemin))?;
            }
        }
        _ => {}
    }
    Ok(avertissements)
}

#[derive(Default)]
struct Compte {
    fichiers: usize,
    octets: u64,
}

/// Copie un dossier : fichiers ordinaires et dossiers seulement, sans les fichiers cachés ni ce que la construction laisse.
fn copier(de: &Path, vers: &Path, compte: &mut Compte) -> Resultat<()> {
    std::fs::create_dir(vers).map_err(|e| ErreurCli::ecriture(vers, &e))?;
    for entree in std::fs::read_dir(de).map_err(|e| ErreurCli::lecture(de, &e))? {
        let entree = entree.map_err(|e| ErreurCli::lecture(de, &e))?;
        let (nom, chemin) = (entree.file_name(), entree.path());
        let texte = nom.to_string_lossy();
        if texte.starts_with('.') || IGNORES.contains(&texte.as_ref()) {
            continue;
        }
        // `DirEntry::metadata` ne suit pas les liens : c'est le lien lui-même qu'on juge.
        let meta = entree.metadata().map_err(|e| ErreurCli::lecture(&chemin, &e))?;
        if meta.is_dir() {
            copier(&chemin, &vers.join(&nom), compte)?;
            continue;
        }
        if meta.file_type().is_symlink() {
            return Err(refus_de_lien(&chemin));
        }
        if !meta.is_file() {
            return Err(ErreurCli::plugin(dit!(
                "« {} » n'est pas un fichier ordinaire.",
                "\"{}\" isn't a regular file.",
                chemin.display()
            )));
        }
        compte.fichiers += 1;
        compte.octets = compte.octets.saturating_add(meta.len());
        if compte.fichiers > FICHIERS_MAX || compte.octets > OCTETS_MAX {
            return Err(ErreurCli::plugin(dit!(
                "Le dossier du plugin est trop gros : {FICHIERS_MAX} fichiers et {} Mo au plus.",
                "The plugin's folder is too large: at most {FICHIERS_MAX} files and {} MB.",
                OCTETS_MAX >> 20
            )));
        }
        // `fs::copy` garde les droits : un programme reste exécutable.
        std::fs::copy(&chemin, vers.join(&nom)).map_err(|e| ErreurCli::ecriture(&vers.join(&nom), &e))?;
    }
    Ok(())
}
