//! L'exemple à fichier (`exemples/disque-fichier`) passe la commande de bout en bout : son producteur écrit la
//! réponse, `run` la lit. (L'exemple Rust a son propre test, dans sa crate.)
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use std::process::Command;

use commun::{Jetable, lancer, serie, texte};

#[test]
fn disque_fichier_ecrit_une_jauge_que_la_commande_valide_et_lit() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let source = concat!(env!("CARGO_MANIFEST_DIR"), "/../../exemples/disque-fichier");
    let d = tmp.sous("disque");
    std::fs::copy(format!("{source}/plugin.json"), d.join("plugin.json")).unwrap();
    std::fs::copy(format!("{source}/ecrire.sh"), d.join("ecrire.sh")).unwrap();
    std::fs::set_permissions(d.join("ecrire.sh"), std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();

    assert_eq!(lancer(&["validate", texte(&d)]).0, 0);
    // Avant le premier passage du producteur : le fichier n'existe pas, et on le dit.
    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!((code, err.contains("n'existe pas")), (1, true), "{err}");

    let sortie = Command::new(d.join("ecrire.sh")).output().unwrap();
    assert!(sortie.status.success(), "{}", String::from_utf8_lossy(&sortie.stderr));
    assert!(!d.join("reponse.json.tmp").exists(), "l'écriture atomique ne laisse pas de fichier voisin");
    let (code, out, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 0, "{out}{err}");
    assert!(out.contains("Données     gauge") && out.contains("frais"), "{out}");
}

#[test]
fn les_manifestes_des_exemples_passent_la_commande() {
    // Les exemples wasm aussi : `validate` sur le manifeste seul ne demande pas le module construit
    // (`exemples_wasm.rs` le construit et le joue).
    for exemple in ["disque-fichier", "stat-rust", "home-assistant", "flux-rss"] {
        let chemin = format!("{}/../../exemples/{exemple}/plugin.json", env!("CARGO_MANIFEST_DIR"));
        let (code, out, err) = lancer(&["validate", &chemin]);
        assert_eq!(code, 0, "{exemple} : {out}{err}");
    }
}
