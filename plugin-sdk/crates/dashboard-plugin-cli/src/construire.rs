//! `dashboard-plugin build` : du crate Rust de l'auteur au module que le Dashboard charge.
//!
//! Trois gestes, ceux de la boîte elle-même dans ses essais (`dashboard-plugin-hote/tests/boite.rs`) :
//! 1. `cargo build --release --target wasm32-unknown-unknown` sur le `Cargo.toml` du plugin ;
//! 2. le module emballé en COMPOSANT (`wit-component`), validé ;
//! 3. le composant chargé par le même moteur que l'app (`Moteur::charger`) : un module que la boîte refuserait (accès
//!    interdit, export absent, version plus récente) est refusé ICI, avec la phrase de la carte, et n'est pas écrit.
//!
//! Le module s'écrit à côté (fichier voisin, puis renommage) : un `plugin.wasm` à moitié écrit n'existe jamais.

use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use dashboard_plugin::manifeste::{Manifeste, Transport};
use dashboard_plugin_hote::bornes;
use serde_json::Value;

use crate::boite;
use crate::dit;
use crate::erreur::{ErreurCli, Resultat};
use crate::robot::reponse::{Etape, Rapport};

/// La cible des modules.
pub const CIBLE: &str = "wasm32-unknown-unknown";

/// Ce qu'on construit.
#[derive(Debug, Clone)]
pub struct DemandeConstruction<'a> {
    /// Le manifeste du plugin.
    pub manifeste: &'a Manifeste,
    /// Son dossier (celui de `plugin.json` et de `Cargo.toml`).
    pub dossier: &'a Path,
    /// `cargo --offline` : rien n'est téléchargé.
    pub hors_ligne: bool,
    /// `cargo --locked`, depuis zéro et sans aucun réglage de la machine ni du dépôt : la construction du robot.
    pub verrouille: bool,
}

/// Les chemins de cette machine, remplacés dans le module. `rustc` y écrit celui de chaque source qui peut s'arrêter sur une
/// faute : sans cela, deux machines ne construisent jamais le même module, et l'auteur publie le nom de sa session (essai du
/// 24/12 : mêmes sources, deux dossiers, deux empreintes).
#[derive(Debug, Default)]
struct Chemins {
    /// Le dossier personnel : tout ce que les autres lignes ne nomment pas, dont le nom de la session.
    maison: Option<PathBuf>,
    /// `RUSTUP_HOME`, s'il est réglé : quand les sources de Rust sont installées, `rustc` écrit leur vrai chemin dans le module.
    rustup: Option<PathBuf>,
    /// Le dossier du plugin.
    dossier: PathBuf,
    /// Le dossier de construction, s'il n'est pas celui du plugin.
    cible: Option<PathBuf>,
    cargo_home: Option<PathBuf>,
    /// Les paquets pris dans un dossier de cette machine (le kit de `init --pdk`, et ceux dont il dépend) : leur dossier, leur nom.
    paquets: Vec<(PathBuf, String)>,
}

impl Chemins {
    fn options_rustc(&self) -> Vec<String> {
        // La dernière option qui convient gagne : du plus large au plus précis.
        [(self.maison.as_deref(), "maison"), (self.rustup.as_deref(), "rustup")]
            .into_iter()
            .chain([
                (Some(self.dossier.as_path()), "plugin"),
                (self.cible.as_deref(), "plugin/target"),
                (self.cargo_home.as_deref(), "cargo"),
            ])
            .chain(self.paquets.iter().map(|(d, nom)| (Some(d.as_path()), nom.as_str())))
            .filter_map(|(de, vers)| de.and_then(Path::to_str).map(|de| format!("--remap-path-prefix={de}={vers}")))
            .collect()
    }
}

/// Le dossier personnel, s'il en est un : la racine du disque (certains conteneurs) remplacerait aussi les chemins de Rust lui-même.
fn maison() -> Option<PathBuf> {
    std::env::var_os("HOME").map(PathBuf::from).filter(|h| h.is_absolute() && h.parent().is_some())
}

/// Les paquets que ce plugin prend dans un dossier de la machine, hors du sien, lus dans `cargo metadata` : les chemins mêmes que
/// cargo donnera à `rustc`. Le `Cargo.toml` du plugin ne suffit pas, le kit prend lui-même le contrat dans un dossier voisin.
fn paquets_locaux(metadata: &[u8], dossier: &Path) -> Option<Vec<(PathBuf, String)>> {
    let v: Value = serde_json::from_slice(metadata).ok()?;
    let mut l = Vec::new();
    for p in v.get("packages")?.as_array()? {
        // Une source : le paquet vient de crates.io ou de git, donc du dossier de cargo.
        if p.get("source").is_some_and(|s| !s.is_null()) {
            continue;
        }
        let ici = Path::new(p.get("manifest_path")?.as_str()?).parent()?;
        if !ici.starts_with(dossier) {
            l.push((ici.to_owned(), p.get("name")?.as_str()?.to_owned()));
        }
    }
    // Du plus large au plus précis : un paquet peut vivre dans le dossier d'un autre.
    l.sort();
    Some(l)
}

/// `cargo metadata`, avec les mêmes réglages que la construction qui suit.
fn lire_paquets_locaux(
    d: &DemandeConstruction<'_>,
    cargo_toml: &Path,
    dossier: &Path,
) -> Resultat<Vec<(PathBuf, String)>> {
    let mut commande = Command::new(cargo());
    commande.args(["metadata", "--format-version", "1", "--filter-platform", CIBLE, "--manifest-path"]).arg(cargo_toml);
    if d.hors_ligne {
        commande.arg("--offline");
    }
    if d.verrouille {
        commande.arg("--locked");
        isoler(&mut commande);
    }
    let sortie = commande.stdin(Stdio::null()).stderr(Stdio::inherit()).output().map_err(|e| cargo_absent(&e))?;
    // Sans cette liste, le module porterait des chemins en silence : mieux vaut ne rien construire.
    sortie.status.success().then(|| paquets_locaux(&sortie.stdout, dossier)).flatten().ok_or_else(|| {
        ErreurCli::plugin(dit!(
            "cargo ne lit pas les dépendances du plugin (voir ci-dessus).",
            "cargo can't read the plugin's dependencies (see above)."
        ))
    })
}

fn cargo_absent(e: &std::io::Error) -> ErreurCli {
    ErreurCli::appel(format!("cargo ne se lance pas : {e}. Rust est-il installé (rustup) ?"))
}

/// Écarte d'un appel à cargo ce qui viendrait de la machine ou du dépôt.
fn isoler(commande: &mut Command) {
    // cargo et rustup cherchent `.cargo` et `rust-toolchain` en remontant depuis le dossier COURANT.
    commande.current_dir("/");
    for v in ["RUSTFLAGS", "RUSTC", "RUSTC_WRAPPER", "RUSTC_WORKSPACE_WRAPPER", "CARGO_BUILD_RUSTFLAGS"] {
        commande.env_remove(v);
    }
}

/// Le dossier de cargo : `CARGO_HOME`, sinon `~/.cargo`.
fn dossier_de_cargo() -> Option<PathBuf> {
    let non_vide = |v: &str| std::env::var_os(v).filter(|s| !s.is_empty()).map(PathBuf::from);
    non_vide("CARGO_HOME").or_else(|| non_vide("HOME").map(|h| h.join(".cargo")))
}

/// Pose les options de `rustc` et, pour une construction verrouillée, écarte ce qui viendrait de la machine ou du dépôt.
fn regler_cargo(
    commande: &mut Command,
    d: &DemandeConstruction<'_>,
    cargo_toml: &Path,
    dossier: &Path,
) -> Resultat<()> {
    const ENCODEES: &str = "CARGO_ENCODED_RUSTFLAGS";
    let chemins = |cible, paquets| Chemins {
        maison: maison(),
        rustup: std::env::var_os("RUSTUP_HOME").filter(|r| !r.is_empty()).map(PathBuf::from),
        dossier: dossier.to_owned(),
        cible,
        cargo_home: dossier_de_cargo(),
        paquets,
    };
    if d.verrouille {
        // Un dossier de construction déjà rempli ferait reprendre à cargo des morceaux qu'il n'a pas construits.
        let cible = dossier.join("target");
        if std::fs::symlink_metadata(&cible).is_ok() {
            return Err(ErreurCli::appel(dit!(
                "« {} » existe déjà : une construction verrouillée part de zéro. Retire ce dossier.",
                "\"{}\" already exists: a locked build starts from scratch. Remove this folder.",
                cible.display()
            )));
        }
        commande.arg("--locked").arg("--target-dir").arg(&cible);
        isoler(commande);
        let paquets = lire_paquets_locaux(d, cargo_toml, dossier)?;
        commande.env(ENCODEES, chemins(None, paquets).options_rustc().join("\x1f"));
        return Ok(());
    }
    let cible = std::env::var_os("CARGO_TARGET_DIR").and_then(|c| std::path::absolute(c).ok());
    let options = chemins(cible, lire_paquets_locaux(d, cargo_toml, dossier)?).options_rustc();
    // Les options que l'auteur a déjà restent : par le même canal, parce que cargo n'en lit qu'un.
    let deja: Option<Vec<String>> = std::env::var(ENCODEES)
        .ok()
        .map(|v| v.split('\x1f').filter(|o| !o.is_empty()).map(str::to_owned).collect())
        .or_else(|| std::env::var("RUSTFLAGS").ok().map(|v| v.split_whitespace().map(str::to_owned).collect()));
    if let Some(deja) = deja {
        commande.env(ENCODEES, [deja, options].concat().join("\x1f"));
    } else {
        commande.arg("--config").arg(format!("target.{CIBLE}.rustflags={}", Value::from(options)));
    }
    Ok(())
}

/// Le module construit.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Construit {
    /// Où il est écrit.
    pub chemin: PathBuf,
    /// Son empreinte (sha256 en hexadécimal), celle que la personne approuvera.
    pub empreinte: String,
    /// Sa taille, en octets.
    pub taille: usize,
}

/// Le `.wasm` que cargo a produit pour le crate du plugin, lu dans ses messages JSON (`compiler-artifact`). Un seul
/// artefact `cdylib` est attendu ; celui du `Cargo.toml` du plugin d'abord, le dernier `cdylib` sinon.
fn artefact_cdylib(messages: &str, cargo_toml: &Path) -> Option<PathBuf> {
    let mut dernier = None;
    for ligne in messages.lines() {
        let Ok(v) = serde_json::from_str::<Value>(ligne) else { continue };
        if v.get("reason").and_then(Value::as_str) != Some("compiler-artifact") {
            continue;
        }
        let cdylib = v
            .pointer("/target/kind")
            .and_then(Value::as_array)
            .is_some_and(|k| k.iter().any(|x| x.as_str() == Some("cdylib")));
        if !cdylib {
            continue;
        }
        let Some(wasm) = v
            .get("filenames")
            .and_then(Value::as_array)
            .and_then(|f| f.iter().filter_map(Value::as_str).find(|f| f.ends_with(".wasm")))
        else {
            continue;
        };
        let le_sien = v.get("manifest_path").and_then(Value::as_str).map(Path::new) == Some(cargo_toml);
        if le_sien {
            return Some(PathBuf::from(wasm));
        }
        dernier = Some(PathBuf::from(wasm));
    }
    dernier
}

/// Emballe un module `wasm32-unknown-unknown` en composant (les liaisons wit-bindgen y ont posé le monde `plugin`).
///
/// # Errors
/// Le module n'est pas un module que wit-component sait emballer (pas construit avec `dashboard-plugin-pdk`).
pub fn emballer(module: &[u8]) -> Resultat<Vec<u8>> {
    let refus = |e: &dyn std::fmt::Display| {
        ErreurCli::plugin(format!(
            "Le module ne s'emballe pas en composant : {e}. Il doit être construit avec dashboard-plugin-pdk et \
             `dashboard_plugin_pdk::exporter!`."
        ))
    };
    wit_component::ComponentEncoder::default()
        .module(module)
        .map_err(|e| refus(&format!("{e:#}")))?
        .validate(true)
        .encode()
        .map_err(|e| refus(&format!("{e:#}")))
}

fn cargo() -> std::ffi::OsString {
    std::env::var_os("CARGO").unwrap_or_else(|| "cargo".into())
}

/// Construit le module du plugin.
///
/// # Errors
/// Le plugin n'est pas un module wasm ou n'a pas de `Cargo.toml` (2) ; cargo échoue, le module ne s'emballe pas ou
/// la boîte le refuse (1) ; le disque refuse (2).
pub fn construire(d: &DemandeConstruction<'_>) -> Resultat<Construit> {
    par_etapes(d, &mut Etape::Construction)
}

/// Construit le module, le fait tourner une fois dans la boîte, et rend le rapport du robot avec ce que `construire` a donné. Le
/// rapport ne porte aucun message : cargo y recopierait des textes de l'auteur.
///
/// # Errors
/// L'appel lui-même est faux, ou le disque refuse (2) : aucun rapport. Un plugin qui échoue a un rapport ET une erreur.
pub fn construire_pour_le_robot(d: &DemandeConstruction<'_>) -> Resultat<(Rapport, Resultat<Construit>)> {
    let mut etape = Etape::Construction;
    let fait = par_etapes(d, &mut etape).and_then(|c| {
        etape = Etape::Essai;
        boite::essayer(d.manifeste, d.dossier).map(|()| c)
    });
    match fait {
        Ok(c) => Ok((Rapport::construit(&d.manifeste.id, &d.manifeste.version, &c), Ok(c))),
        Err(e) if e.code == 1 => Ok((Rapport::Echec(etape), Err(e))),
        Err(e) => Err(e),
    }
}

fn par_etapes(d: &DemandeConstruction<'_>, etape: &mut Etape) -> Resultat<Construit> {
    let Transport::Wasm { module, .. } = &d.manifeste.transport else {
        return Err(ErreurCli::appel(
            "Ce plugin n'est pas un module WebAssembly : il n'y a rien à construire (transport exec, http ou file).",
        ));
    };
    let dossier = std::path::absolute(d.dossier).map_err(|e| ErreurCli::lecture(d.dossier, &e))?;
    let cargo_toml = dossier.join("Cargo.toml");
    if !cargo_toml.is_file() {
        return Err(ErreurCli::appel(format!(
            "Pas de Cargo.toml dans « {} » : un plugin wasm est un crate Rust (`dashboard-plugin init --transport wasm`).",
            dossier.display()
        )));
    }
    let cargo_toml = cargo_toml.canonicalize().map_err(|e| ErreurCli::lecture(&cargo_toml, &e))?;

    let mut commande = Command::new(cargo());
    commande
        .args(["build", "--release", "--target", CIBLE, "--message-format=json-render-diagnostics", "--manifest-path"])
        .arg(&cargo_toml);
    if d.hors_ligne {
        commande.arg("--offline");
    }
    regler_cargo(&mut commande, d, &cargo_toml, &dossier)?;
    // Les diagnostics du compilateur vont à l'auteur, tels quels ; les messages JSON restent ici.
    let sortie = commande
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .output()
        .map_err(|e| cargo_absent(&e))?;
    if !sortie.status.success() {
        return Err(ErreurCli::plugin(format!(
            "La compilation a échoué (voir ci-dessus). La cible manque-t-elle ? `rustup target add {CIBLE}`."
        )));
    }
    let messages = String::from_utf8_lossy(&sortie.stdout);
    let Some(wasm) = artefact_cdylib(&messages, &cargo_toml) else {
        return Err(ErreurCli::plugin(
            "cargo n'a produit aucun module : le crate doit déclarer `crate-type = [\"cdylib\", \"rlib\"]` dans [lib].",
        ));
    };
    let octets = std::fs::read(&wasm).map_err(|e| ErreurCli::lecture(&wasm, &e))?;
    *etape = Etape::Module;
    // Le module PORTE son manifeste (V5, section `dashboard-plugin/manifeste`) : le catalogue exige que le manifeste du
    // module publié égale celui de sa fiche, et le SHA-256 du module couvre alors le code ET ce qu'il déclare. Les octets
    // EXACTS de `plugin.json` (ce que l'app empreint), pas une réécriture.
    let chemin_manifeste = dossier.join("plugin.json");
    let manifeste = std::fs::read(&chemin_manifeste).map_err(|e| ErreurCli::lecture(&chemin_manifeste, &e))?;
    let composant = dashboard_plugin::catalogue::avec_section_manifeste(&emballer(&octets)?, &manifeste);
    if composant.len() as u64 > bornes::MODULE {
        return Err(ErreurCli::plugin(format!(
            "Le module fait {} Mo : la boîte n'en lit pas plus de {}. Réduis ses dépendances (opt-level = \"s\", lto).",
            composant.len() >> 20,
            bornes::MODULE >> 20
        )));
    }

    // Écrit à côté, jugé par la boîte, puis mis en place : un module refusé n'écrase jamais celui qui marchait.
    let chemin = dossier.join(module);
    let voisin = dossier.join(format!(".{module}.construction"));
    std::fs::write(&voisin, &composant).map_err(|e| ErreurCli::ecriture(&voisin, &e))?;
    let jugement = boite::verifier_module(&voisin);
    let empreinte = match jugement {
        Ok(e) => e,
        Err(e) => {
            let _ = std::fs::remove_file(&voisin);
            return Err(e);
        }
    };
    std::fs::rename(&voisin, &chemin).map_err(|e| {
        let _ = std::fs::remove_file(&voisin);
        ErreurCli::ecriture(&chemin, &e)
    })?;
    Ok(Construit { chemin, empreinte, taille: composant.len() })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn l_artefact_du_plugin_se_lit_dans_les_messages_de_cargo() {
        let toml = Path::new("/p/mon-plugin/Cargo.toml");
        let messages = [
            r#"{"reason":"compiler-artifact","manifest_path":"/sdk/pdk/Cargo.toml","target":{"kind":["lib"]},"filenames":["/t/libpdk.rlib"]}"#,
            r#"{"reason":"build-script-executed"}"#,
            "pas du json",
            r#"{"reason":"compiler-artifact","manifest_path":"/p/mon-plugin/Cargo.toml","target":{"kind":["cdylib","rlib"]},"filenames":["/t/mon_plugin.wasm","/t/libmon_plugin.rlib"]}"#,
            r#"{"reason":"build-finished","success":true}"#,
        ]
        .join("\n");
        assert_eq!(artefact_cdylib(&messages, toml), Some(PathBuf::from("/t/mon_plugin.wasm")));
        assert_eq!(
            artefact_cdylib(messages.lines().next().unwrap_or_default(), toml),
            None,
            "une rlib n'est pas un module"
        );
    }

    #[test]
    fn un_cdylib_d_un_autre_chemin_sert_faute_de_mieux() {
        // Un lien symbolique entre le chemin écrit et celui de cargo : le seul cdylib reste le bon.
        let messages = r#"{"reason":"compiler-artifact","manifest_path":"/ailleurs/Cargo.toml","target":{"kind":["cdylib"]},"filenames":["/t/x.wasm"]}"#;
        assert_eq!(artefact_cdylib(messages, Path::new("/p/Cargo.toml")), Some(PathBuf::from("/t/x.wasm")));
    }

    #[test]
    fn les_chemins_de_la_machine_sont_remplaces_du_plus_large_au_plus_precis() {
        let c = Chemins {
            maison: Some("/m".into()),
            rustup: Some("/r".into()),
            dossier: "/m/p".into(),
            cible: Some("/m/p/cible".into()),
            cargo_home: Some("/m/.cargo".into()),
            paquets: vec![("/k/pdk".into(), "kit".to_owned())],
        };
        assert_eq!(
            c.options_rustc(),
            [
                "--remap-path-prefix=/m=maison",
                "--remap-path-prefix=/r=rustup",
                "--remap-path-prefix=/m/p=plugin",
                "--remap-path-prefix=/m/p/cible=plugin/target",
                "--remap-path-prefix=/m/.cargo=cargo",
                "--remap-path-prefix=/k/pdk=kit"
            ]
        );
    }

    #[test]
    fn les_paquets_pris_dans_un_dossier_se_lisent_dans_cargo_metadata() {
        let m = br#"{"packages":[
            {"name":"plugin","source":null,"manifest_path":"/p/Cargo.toml"},
            {"name":"serde","source":"registry+x","manifest_path":"/c/serde/Cargo.toml"},
            {"name":"pdk","source":null,"manifest_path":"/k/pdk/Cargo.toml"},
            {"name":"contrat","source":null,"manifest_path":"/k/contrat/Cargo.toml"}]}"#;
        let attendu = vec![(PathBuf::from("/k/contrat"), "contrat".to_owned()), ("/k/pdk".into(), "pdk".to_owned())];
        assert_eq!(paquets_locaux(m, Path::new("/p")), Some(attendu));
        assert_eq!(paquets_locaux(b"{}", Path::new("/p")), None, "illisible n'est pas vide");
    }

    #[test]
    fn un_fichier_qui_n_est_pas_un_module_ne_s_emballe_pas() {
        let Err(e) = emballer(b"pas un module") else { unreachable!("des octets quelconques ne s'emballent pas") };
        assert_eq!(e.code, 1);
        assert!(e.message.contains("dashboard-plugin-pdk"), "{}", e.message);
    }
}
