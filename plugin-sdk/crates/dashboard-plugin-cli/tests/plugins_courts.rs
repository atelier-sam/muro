//! Un plugin sans Rust, du premier fichier à l'installation : modèles `python` et `fichier`, clés anglaises, manifeste court,
//! `install`, messages anglais. Les programmes lancés sont de vrais scripts : il faut `/usr/bin/python3`.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use std::os::unix::fs::{PermissionsExt, symlink};
use std::path::Path;

use commun::{Jetable, lancer, lancer_en, serie, texte};
use dashboard_plugin_cli::installer::installer;

#[test]
fn les_modeles_sans_rust_passent_validate_et_run_sans_y_toucher() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    for langue in ["fr", "en"] {
        for composant in ["stat", "list", "status", "gauge", "text"] {
            for modele in ["python", "fichier"] {
                let d = tmp.chemin.join(format!("p-{langue}-{composant}-{modele}"));
                let d = texte(&d);
                let (code, _, err) = lancer_en(langue, &["init", d, "--component", composant, "--modele", modele]);
                assert_eq!(code, 0, "init : {err}");
                for commande in ["validate", "run"] {
                    let (code, out, err) = lancer_en(langue, &[commande, d]);
                    assert_eq!(code, 0, "{commande} {composant}/{modele} : {err}\n{out}");
                }
            }
        }
    }
    let court = std::fs::read_to_string(tmp.chemin.join("p-en-stat-python/plugin.json")).unwrap();
    let cles: Vec<String> =
        serde_json::from_str::<serde_json::Map<String, serde_json::Value>>(&court).unwrap().keys().cloned().collect();
    assert_eq!(cles, ["component", "id", "name", "transport", "version"], "cinq champs, pas un de plus");
}

#[test]
fn le_script_du_modele_fichier_reecrit_la_reponse() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.chemin.join("f");
    assert_eq!(lancer(&["init", texte(&d), "--modele", "fichier"]).0, 0);
    std::fs::remove_file(d.join("response.json")).unwrap();
    assert_eq!(lancer(&["run", texte(&d)]).0, 1, "sans fichier, rien à lire");
    assert!(std::process::Command::new(d.join("update.py")).status().unwrap().success());
    let (code, out, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 0, "{err}{out}");
}

#[test]
fn les_messages_suivent_la_langue_et_nomment_les_cles_anglaises() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.sous("p");
    std::fs::write(d.join("plugin.json"), r#"{"id":"p","name":"P","nom":"P"}"#).unwrap();
    let (code, _, err) = lancer_en("en", &["validate", texte(&d)]);
    assert_eq!(code, 1);
    assert_eq!(
        err.trim_end(),
        "Manifest refused: The same key is written in French and in English in one object: keep only one (nom = name). \
         [cle_en_double]"
    );
    let (_, _, err) = lancer(&["validate", texte(&d)]);
    assert!(err.contains("garde une seule des deux (nom = name)"), "{err}");

    let (code, out, _) = lancer_en("en", &["init", "--help"]);
    assert_eq!(code, 0);
    assert!(out.contains("Create a plugin that works") && !out.contains("Crée un plugin"), "{out}");
    let (_, out, _) = lancer(&["init", "--help"]);
    assert!(out.contains("Crée un plugin"), "{out}");
}

#[test]
fn un_champ_de_la_version_2_ecrit_en_version_1_est_dit() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.chemin.join("p");
    assert_eq!(lancer(&["init", texte(&d), "--modele", "python"]).0, 0);
    let m = std::fs::read_to_string(d.join("plugin.json")).unwrap().replacen('{', "{\"settings\": [],", 1);
    std::fs::write(d.join("plugin.json"), m).unwrap();
    let (code, out, _) = lancer_en("en", &["validate", texte(&d)]);
    assert_eq!(code, 0);
    assert!(out.contains("\"settings\" is ignored: it needs \"schema\": 2."), "{out}");
}

#[test]
fn une_trace_python_dit_son_erreur_et_non_sa_premiere_ligne() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.chemin.join("p");
    assert_eq!(lancer(&["init", texte(&d), "--modele", "python"]).0, 0);
    std::fs::write(d.join("plugin.py"), "raise ValueError('capteur absent')\n").unwrap();
    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 1);
    assert!(err.contains("ValueError: capteur absent"), "{err}");
}

fn plugin(tmp: &Jetable) -> std::path::PathBuf {
    let d = tmp.chemin.join("source/meteo");
    assert_eq!(lancer(&["init", texte(&d), "--modele", "python"]).0, 0);
    d
}

fn noms(d: &Path) -> Vec<String> {
    let mut n: Vec<String> =
        std::fs::read_dir(d).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
    n.sort();
    n
}

#[test]
fn install_copie_le_plugin_et_rien_d_autre() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin(&tmp);
    std::fs::create_dir_all(d.join("target/debug")).unwrap();
    std::fs::create_dir_all(d.join("lib")).unwrap();
    std::fs::write(d.join(".env"), "SECRET=1").unwrap();
    std::fs::write(d.join("lib/aide.py"), "").unwrap();
    let muro = tmp.chemin.join("Muro");
    std::fs::create_dir_all(&muro).unwrap();
    std::fs::write(muro.join("plugins-approbations.json"), "registre").unwrap();

    let i = installer(&d, &muro.join("plugins"), false).unwrap();
    assert_eq!((i.id.as_str(), i.remplace, i.avertissements.len()), ("meteo", false, 0));
    assert_eq!(noms(&i.dossier), ["lib", "plugin.json", "plugin.py"], "ni caché, ni construction");
    let mode = std::fs::metadata(i.dossier.join("plugin.py")).unwrap().permissions().mode();
    assert_eq!(mode & 0o111, 0o111, "un programme reste exécutable");
    assert_eq!(noms(&muro.join("plugins")), ["meteo"], "le dossier de préparation est parti");
    assert_eq!(std::fs::read_to_string(muro.join("plugins-approbations.json")).unwrap(), "registre");
    assert_eq!(noms(&muro), ["plugins", "plugins-approbations.json"]);

    // Déjà là : refus, sauf demande.
    assert!(installer(&d, &muro.join("plugins"), false).unwrap_err().message.contains("déjà installé"));
    std::fs::write(d.join("plugin.py"), "print('neuf')\n").unwrap();
    assert!(installer(&d, &muro.join("plugins"), true).unwrap().remplace);
    assert_eq!(std::fs::read_to_string(i.dossier.join("plugin.py")).unwrap(), "print('neuf')\n");
    assert_eq!(noms(&muro.join("plugins")), ["meteo"]);

    // Posé par le catalogue de l'app : jamais remplacé d'ici.
    std::fs::write(i.dossier.join(".catalogue"), "{}").unwrap();
    assert!(installer(&d, &muro.join("plugins"), true).unwrap_err().message.contains("catalogue"));
}

#[test]
fn install_ne_suit_aucun_lien_symbolique() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin(&tmp);
    let ailleurs = tmp.sous("ailleurs");
    let muro = tmp.sous("Muro");
    let racine = muro.join("plugins");

    // À la source : un fichier d'ailleurs ne part pas avec le plugin.
    let secret = tmp.fichier("secret", "prive");
    symlink(&secret, d.join("donnees.txt")).unwrap();
    assert!(installer(&d, &racine, false).unwrap_err().message.contains("lien symbolique"));
    assert_eq!(noms(&racine), Vec::<String>::new(), "rien n'est resté");
    std::fs::remove_file(d.join("donnees.txt")).unwrap();

    // À l'arrivée : ni la place du plugin, ni le dossier des plugins.
    symlink(&ailleurs, racine.join("meteo")).unwrap();
    assert!(installer(&d, &racine, true).unwrap_err().message.contains("lien symbolique"));
    std::fs::remove_file(racine.join("meteo")).unwrap();
    std::fs::remove_dir(&racine).unwrap();
    symlink(&ailleurs, &racine).unwrap();
    assert!(installer(&d, &racine, true).unwrap_err().message.contains("lien symbolique"));
    assert_eq!(noms(&ailleurs), Vec::<String>::new(), "rien n'a été écrit à travers un lien");
}

#[test]
fn install_refuse_un_plugin_incomplet() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin(&tmp);
    std::fs::remove_file(d.join("plugin.py")).unwrap();
    let racine = tmp.chemin.join("plugins");
    assert!(installer(&d, &racine, false).unwrap_err().message.contains("plugin.py"));
    assert!(!racine.exists());
}

#[test]
fn init_n_ecrit_pas_a_travers_un_lien() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.sous("p");
    let cible = tmp.fichier("cible", "intact");
    symlink(&cible, d.join("plugin.py")).unwrap();
    assert_eq!(lancer(&["init", texte(&d), "--modele", "python", "--forcer"]).0, 2);
    assert_eq!(std::fs::read_to_string(&cible).unwrap(), "intact");
    let lien = tmp.chemin.join("lien");
    symlink(tmp.sous("vrai"), &lien).unwrap();
    assert_eq!(lancer(&["init", texte(&lien), "--modele", "python"]).0, 2);
}
