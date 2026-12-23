//! Le catalogue public (PLAN §5, V5) : `catalogue verifier`, `catalogue indexer`, `catalogue signer`.
//!
//! - `verifier <fiche.toml|url>` : ce que l'auteur lance avant sa demande de fusion, et la personne qui tient le catalogue avant de fusionner. La fiche
//!   source (`plugins/<id>.toml`) dit où est le `.wasm` et son SHA-256 ; la commande le télécharge, refuse une archive,
//!   compare l'empreinte, lit le manifeste que le module PORTE (section `dashboard-plugin/manifeste`, ajoutée par
//!   `dashboard-plugin build`) par les règles de l'app, juge le module dans la boîte, et dit le DIFF DES CAPACITÉS avec la
//!   version de l'index précédent (`--precedent`). Pas de GitHub Actions : un humain lance, un humain lit.
//! - `indexer <dossier>` : toutes les fiches du dossier, vérifiées comme ci-dessus, deviennent `index.json` (octets
//!   stables : clés triées, une fin de ligne).
//! - `signer <index.json> --cle <fichier|->` : signature ed25519 détachée (`index.json.sig`, base64). La clé privée vient
//!   d'un FICHIER ou de l'entrée standard, jamais d'un argument (visible de tous les processus par `ps`) ; c'est une
//!   graine de 32 octets en base64 (`openssl rand -base64 32` en fait une). La commande imprime la clé PUBLIQUE à poser
//!   dans l'app (`ConfigurationCatalogue.officielle`).
//!
//! Le téléchargement passe par `/usr/bin/curl` (comme `run`) : `https` seulement, redirections suivies vers `https`
//! seulement, 16 Mio au plus, aucun cookie ni fichier de configuration. Injecté (`Telechargeur`) : les épreuves n'ouvrent
//! aucune connexion.

use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use dashboard_plugin::catalogue::{
    self, Evolution, Fiche, FicheSource, Index, capacites, evolution, fiche_verifiee, section_manifeste,
};
use dashboard_plugin::manifeste::Manifeste;
use dashboard_plugin::semver::VersionSemVer;
use dashboard_plugin_hote::{bornes, empreinte};
use ed25519_dalek::{Signature, Signer, SigningKey, VerifyingKey};

use crate::erreur::{ErreurCli, Resultat};
use crate::lectures::{Temporaire, citer, curl};

/// Ce qui télécharge une adresse, `plafond` octets au plus.
pub trait Telechargeur {
    /// Les octets, ou la raison de l'échec en une phrase.
    ///
    /// # Errors
    /// Adresse injoignable, réponse non 200, fichier trop gros.
    fn telecharger(&self, url: &str, plafond: u64) -> Result<Vec<u8>, String>;
}

/// Le vrai : `/usr/bin/curl`, adresse sur son entrée standard.
pub struct ParCurl;

impl Telechargeur for ParCurl {
    fn telecharger(&self, url: &str, plafond: u64) -> Result<Vec<u8>, String> {
        let dossier = Temporaire::nouveau().map_err(|e| format!("dossier temporaire : {e}"))?;
        let corps = dossier.chemin.join("corps");
        let config = format!("url = {}\n", citer(url));
        let enfant = Command::new(curl())
            .arg("-q")
            .args(["--silent", "--show-error", "--fail", "--globoff", "--location"])
            .args(["--proto", "=https", "--proto-redir", "=https", "--max-redirs", "5", "--max-time", "120"])
            .args(["--max-filesize", &plafond.to_string()])
            .arg("--output")
            .arg(&corps)
            .args(["--config", "-"])
            .env_clear()
            .env("PATH", crate::run::PATH_FIXE)
            .env("HOME", std::env::var_os("HOME").unwrap_or_default())
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn();
        let mut enfant = enfant.map_err(|e| format!("curl ne se lance pas : {e}"))?;
        if let Some(mut entree) = enfant.stdin.take() {
            let _ = entree.write_all(config.as_bytes());
        }
        let mut erreur = String::new();
        if let Some(mut e) = enfant.stderr.take() {
            let _ = e.by_ref().take(16 * 1024).read_to_string(&mut erreur);
        }
        let statut = enfant.wait().map_err(|e| format!("curl : {e}"))?;
        match statut.code() {
            Some(0) => {}
            Some(63) => return Err(format!("le fichier dépasse {} Mio", plafond >> 20)),
            _ => {
                let raison = erreur.lines().next().unwrap_or("raison inconnue").trim_start_matches("curl: ");
                return Err(raison.chars().take(200).collect());
            }
        }
        let octets = std::fs::read(&corps).map_err(|e| format!("lecture du téléchargement : {e}"))?;
        if octets.len() as u64 > plafond {
            return Err(format!("le fichier dépasse {} Mio", plafond >> 20));
        }
        Ok(octets)
    }
}

// MARK: - Fiche source

/// Lit une fiche source TOML. Champs inconnus refusés.
///
/// # Errors
/// TOML illisible, champ manquant ou inconnu (code 1 : c'est la fiche de l'auteur).
pub fn lire_fiche_source(texte: &str) -> Resultat<FicheSource> {
    let table: toml::Table =
        texte.parse().map_err(|e| ErreurCli::plugin(format!("La fiche n'est pas du TOML lisible : {e}")))?;
    const CHAMPS: [&str; 7] = ["id", "version", "auteur", "source", "commit", "wasm", "sha256"];
    if let Some(inconnu) = table.keys().find(|k| !CHAMPS.contains(&k.as_str())) {
        return Err(ErreurCli::plugin(format!(
            "La fiche porte un champ inconnu : « {inconnu} » (permis : {}).",
            CHAMPS.join(", ")
        )));
    }
    let champ = |nom: &str| -> Resultat<String> {
        table
            .get(nom)
            .and_then(toml::Value::as_str)
            .map(str::to_owned)
            .ok_or_else(|| ErreurCli::plugin(format!("La fiche n'a pas de champ « {nom} » (texte).")))
    };
    Ok(FicheSource {
        id: champ("id")?,
        version: champ("version")?,
        auteur: champ("auteur")?,
        source: champ("source")?,
        commit: champ("commit")?,
        wasm: champ("wasm")?,
        sha256: champ("sha256")?,
    })
}

// MARK: - Vérifier

/// Ce que la vérification d'une fiche établit.
#[derive(Debug, Clone)]
pub struct Verification {
    /// La fiche de l'index, telle qu'elle sera écrite.
    pub fiche: Fiche,
    /// La taille du module.
    pub taille: usize,
    /// Les capacités du manifeste porté.
    pub capacites: Vec<String>,
    /// La fiche de l'index précédent, s'il y en avait une pour ce plugin.
    pub precedente: Option<(String, Vec<String>)>,
}

/// Télécharge et juge une fiche source. `juger` : charger le module dans la boîte (toujours vrai pour la commande ; les
/// épreuves sur des modules fabriqués à la main, qui ne sont pas des composants, le coupent).
///
/// # Errors
/// Code 1 : archive, empreinte, manifeste, boîte, version qui ne monte pas ; code 2 : réseau.
pub fn verifier_fiche(
    source: &FicheSource,
    telechargeur: &dyn Telechargeur,
    precedent: Option<&Index>,
    juger: bool,
) -> Resultat<Verification> {
    if !catalogue::adresse_https(&source.wasm) || !catalogue::chemin_wasm(&source.wasm) {
        return Err(ErreurCli::plugin(format!(
            "« {} » n'est pas l'adresse https d'un fichier .wasm : le catalogue ne publie que des modules (pas d'archive).",
            source.wasm
        )));
    }
    let octets = telechargeur
        .telecharger(&source.wasm, bornes::MODULE)
        .map_err(|r| ErreurCli::appel(format!("Le module n'a pas pu être téléchargé : {r}.")))?;
    if let Some(a) = catalogue::archive(&octets) {
        return Err(ErreurCli::plugin(format!(
            "Le fichier téléchargé est une archive {a} : le catalogue n'accepte qu'un fichier .wasm et son plugin.json."
        )));
    }
    let sha = empreinte(&octets);
    if sha != source.sha256 {
        return Err(ErreurCli::plugin(format!(
            "L'empreinte du module ({sha}) n'est pas celle de la fiche ({}) : rien n'est publié.",
            source.sha256
        )));
    }
    let porte = section_manifeste(&octets).map_err(|e| {
        ErreurCli::plugin(format!(
            "Le module ne porte pas un manifeste lisible ({e}) : construis-le avec `dashboard-plugin build`, qui l'y ajoute."
        ))
    })?;
    // Le manifeste se lit d'abord SEUL, pour que son refus soit celui du contrat (même code que `validate`).
    Manifeste::depuis_json(porte)
        .map_err(|e| ErreurCli::plugin(format!("Le manifeste du module est refusé : {}.", e.phrase())))?;
    let fiche = fiche_verifiee(source, &sha, porte)
        .map_err(|e| ErreurCli::plugin(format!("La fiche est refusée : {e}.")))?;
    if juger {
        let tmp = Temporaire::nouveau().map_err(|e| ErreurCli::appel(format!("dossier temporaire : {e}")))?;
        let chemin = tmp.chemin.join("plugin.wasm");
        std::fs::write(&chemin, &octets).map_err(|e| ErreurCli::ecriture(&chemin, &e))?;
        crate::boite::verifier_module(&chemin)?;
    }
    let precedente = precedent.and_then(|i| i.fiche(&fiche.id)).map(|p| (p.version.clone(), capacites(&p.manifeste)));
    if let Some((v, _)) = &precedente {
        let monte = match (VersionSemVer::lire(&fiche.version), VersionSemVer::lire(v)) {
            (Ok(n), Ok(a)) => n.est_plus_recente_que(&a),
            _ => false,
        };
        if !monte {
            return Err(ErreurCli::plugin(format!(
                "La version {} ne monte pas : l'index précédent publie déjà la {v}.",
                fiche.version
            )));
        }
    }
    Ok(Verification { capacites: capacites(&fiche.manifeste), taille: octets.len(), fiche, precedente })
}

/// Le rapport d'une vérification, ligne par ligne.
#[must_use]
pub fn rapport(v: &Verification) -> Vec<String> {
    let f = &v.fiche;
    let mut l = vec![
        format!("Fiche : {} {} par {}", f.id, f.version, f.auteur),
        format!("Source : {} (commit {})", f.source, f.commit),
        format!("Module : {} ({} octets), empreinte {} conforme.", f.wasm, v.taille, f.sha256),
        "Manifeste : porté par le module, valide, identique à la fiche.".to_owned(),
    ];
    match &v.precedente {
        None => {
            l.push(format!("Nouveau plugin : toutes ses capacités sont à relire ({}).", v.capacites.len()));
            l.extend(v.capacites.iter().map(|c| format!("  + {c}")));
        }
        Some((version, avant)) => match evolution(avant, &v.capacites) {
            Evolution::Egales => l.push(format!("Capacités : les mêmes que la {version} (confirmation simple dans l'app).")),
            Evolution::EnBaisse { retirees } => {
                l.push(format!("Capacités : en baisse depuis la {version} (confirmation simple dans l'app)."));
                l.extend(retirees.iter().map(|c| format!("  - {c}")));
            }
            Evolution::EnHausse { ajouts, retirees } => {
                l.push(format!(
                    "Capacités : EN HAUSSE depuis la {version} : approbation complète dans l'app, ce qui s'ajoute en rouge."
                ));
                l.extend(ajouts.iter().map(|c| format!("  + {c}")));
                l.extend(retirees.iter().map(|c| format!("  - {c}")));
            }
        },
    }
    l
}

/// Lit une fiche source d'un chemin, ou d'une adresse `https`.
///
/// # Errors
/// Fichier illisible ou adresse injoignable (2), fiche refusée (1).
pub fn charger_fiche_source(arg: &str, telechargeur: &dyn Telechargeur) -> Resultat<FicheSource> {
    let texte = if arg.starts_with("https://") {
        let o = telechargeur
            .telecharger(arg, 64 * 1024)
            .map_err(|r| ErreurCli::appel(format!("La fiche n'a pas pu être téléchargée : {r}.")))?;
        String::from_utf8(o).map_err(|_| ErreurCli::plugin("La fiche n'est pas du texte UTF-8."))?
    } else {
        let chemin = Path::new(arg);
        std::fs::read_to_string(chemin).map_err(|e| ErreurCli::lecture(chemin, &e))?
    };
    lire_fiche_source(&texte)
}

/// Lit un index précédent (non signé : c'est l'index du dépôt, relu par l'auteur ou par la personne qui tient le catalogue).
///
/// # Errors
/// Fichier illisible (2) ou index refusé (1).
pub fn lire_index(chemin: &Path) -> Resultat<Index> {
    let o = std::fs::read(chemin).map_err(|e| ErreurCli::lecture(chemin, &e))?;
    Index::depuis_json(&o).map_err(|e| ErreurCli::plugin(format!("L'index « {} » est refusé : {e}.", chemin.display())))
}

// MARK: - Indexer

/// Les fiches `*.toml` d'un dossier, triées, vérifiées, réunies en un index.
///
/// # Errors
/// La première fiche refusée, avec son fichier.
pub fn indexer(
    dossier: &Path,
    genere: i64,
    telechargeur: &dyn Telechargeur,
    precedent: Option<&Index>,
    juger: bool,
) -> Resultat<(Index, Vec<Verification>)> {
    let mut chemins: Vec<PathBuf> = std::fs::read_dir(dossier)
        .map_err(|e| ErreurCli::lecture(dossier, &e))?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| p.extension().and_then(|x| x.to_str()) == Some("toml"))
        .collect();
    chemins.sort();
    let mut verifications = Vec::with_capacity(chemins.len());
    for chemin in &chemins {
        let texte = std::fs::read_to_string(chemin).map_err(|e| ErreurCli::lecture(chemin, &e))?;
        let attendu = chemin.file_stem().and_then(|s| s.to_str()).unwrap_or_default().to_owned();
        let source = lire_fiche_source(&texte)
            .map_err(|e| ErreurCli { code: e.code, message: format!("{} : {}", chemin.display(), e.message) })?;
        if source.id != attendu {
            return Err(ErreurCli::plugin(format!(
                "{} : la fiche dit « {} » ; le fichier doit s'appeler « {}.toml ».",
                chemin.display(),
                source.id,
                source.id
            )));
        }
        let v = verifier_fiche(&source, telechargeur, precedent, juger)
            .map_err(|e| ErreurCli { code: e.code, message: format!("{} : {}", chemin.display(), e.message) })?;
        verifications.push(v);
    }
    let index = Index {
        schema: catalogue::SCHEMA_INDEX,
        genere,
        fiches: verifications.iter().map(|v| v.fiche.clone()).collect(),
    };
    // Ce qui sort se relit par la même lecture que l'app : jamais un index que l'app refuserait.
    Index::depuis_json(&index.en_json()).map_err(|e| ErreurCli::plugin(format!("L'index produit est refusé : {e}.")))?;
    Ok((index, verifications))
}

// MARK: - Signer

/// Une clé privée : 32 octets (une graine ed25519) en base64, une ligne.
///
/// # Errors
/// Texte qui n'est pas une graine de 32 octets (code 2).
pub fn lire_cle_privee(texte: &str) -> Resultat<SigningKey> {
    let nu = texte.trim();
    let octets = STANDARD
        .decode(nu)
        .map_err(|_| ErreurCli::appel("La clé n'est pas du base64 (une graine de 32 octets, une ligne)."))?;
    let graine: [u8; 32] = octets
        .try_into()
        .map_err(|_| ErreurCli::appel("La clé doit faire 32 octets (une graine ed25519 en base64)."))?;
    Ok(SigningKey::from_bytes(&graine))
}

/// La signature détachée d'un index (base64, une ligne).
#[must_use]
pub fn signer(index: &[u8], cle: &SigningKey) -> String {
    let s: Signature = cle.sign(index);
    format!("{}\n", STANDARD.encode(s.to_bytes()))
}

/// La clé publique, en base64 (ce que l'app embarque).
#[must_use]
pub fn cle_publique(cle: &SigningKey) -> String {
    STANDARD.encode(cle.verifying_key().to_bytes())
}

/// Vérifie une signature (stricte : refuse les signatures malléables), comme l'app.
#[must_use]
pub fn verifier_signature(index: &[u8], signature: &str, publique: &[u8; 32]) -> bool {
    let Ok(octets) = STANDARD.decode(signature.trim()) else { return false };
    let Ok(s) = Signature::from_slice(&octets) else { return false };
    let Ok(cle) = VerifyingKey::from_bytes(publique) else { return false };
    cle.verify_strict(index, &s).is_ok()
}
