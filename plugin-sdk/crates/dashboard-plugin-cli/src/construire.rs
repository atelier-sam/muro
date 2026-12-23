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
use crate::erreur::{ErreurCli, Resultat};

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
    // Les diagnostics du compilateur vont à l'auteur, tels quels ; les messages JSON restent ici.
    let sortie = commande
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .output()
        .map_err(|e| ErreurCli::appel(format!("cargo ne se lance pas : {e}. Rust est-il installé (rustup) ?")))?;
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
    fn un_fichier_qui_n_est_pas_un_module_ne_s_emballe_pas() {
        let Err(e) = emballer(b"pas un module") else { unreachable!("des octets quelconques ne s'emballent pas") };
        assert_eq!(e.code, 1);
        assert!(e.message.contains("dashboard-plugin-pdk"), "{}", e.message);
    }
}
