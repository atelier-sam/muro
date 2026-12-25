//! `render` ne lance un Dashboard que s'il sait dessiner un plugin, et lui passe exactement les arguments de
//! `RenduPlugin.swift`. Un faux hôte (un script) joue le Dashboard.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use std::ffi::OsString;
use std::path::Path;

use commun::{Jetable, lancer, maintenant, manifeste_exec, reponse_stat, serie, texte};
use dashboard_plugin::Forme;
use dashboard_plugin_cli::render::{self, DemandeRendu, PROTOCOLE, Theme, VARIABLE_HOTE};

/// Un plugin de fichier : sa réponse est celle qu'on lui donne, rien n'est lancé.
fn plugin_stat(tmp: &Jetable) -> std::path::PathBuf {
    let d = tmp.sous("p");
    std::fs::write(d.join("plugin.json"), manifeste_exec("stat", r#"["small","medium"]"#, "")).unwrap();
    d
}

/// Un faux Dashboard : note ses arguments, écrit un « PNG » à l'endroit demandé. `corps` suit la ligne témoin.
fn faux_hote(tmp: &Jetable, avec_protocole: bool, corps: &str) -> std::path::PathBuf {
    let marque = if avec_protocole { format!("# {PROTOCOLE}\n") } else { String::new() };
    tmp.script(
        "hote.sh",
        &format!(
            "#!/bin/sh\n{marque}printf '%s\\n' \"$@\" > '{}'\nwhile [ $# -gt 0 ]; do [ \"$1\" = --sortie ] && sortie=\"$2\"; shift; done\n{corps}\n",
            tmp.chemin.join("arguments.txt").display()
        ),
    )
}

const ECRIT_LE_PNG: &str = "printf PNG > \"$sortie\"";

#[test]
fn render_passe_a_l_hote_les_arguments_exacts_et_nettoie_son_fichier_temporaire() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin_stat(&tmp);
    let r = tmp.fichier("r.json", &reponse_stat(maintenant(), "[]"));
    let hote = faux_hote(&tmp, true, ECRIT_LE_PNG);
    let png = tmp.chemin.join("out.png");
    let (code, out, err) = lancer(&[
        "render",
        texte(&d),
        "--reponse",
        texte(&r),
        "--forme",
        "medium",
        "--theme",
        "sombre",
        "--maintenant",
        "1790000000",
        "--sortie",
        texte(&png),
        "--hote",
        texte(&hote),
    ]);
    assert_eq!(code, 0, "{out}{err}");
    assert_eq!(std::fs::read_to_string(&png).unwrap(), "PNG");
    assert!(out.contains("Carte dessinée"), "{out}");

    let args: Vec<String> =
        std::fs::read_to_string(tmp.chemin.join("arguments.txt")).unwrap().lines().map(str::to_owned).collect();
    assert_eq!(args[0], "--render-plugin");
    assert_eq!(args[1], texte(&d.join("plugin.json")));
    assert_eq!(&args[2], "--reponse");
    assert!(args[3].contains("dashboard-plugin-") && args[3].ends_with(".json"), "{args:?}");
    assert_eq!(
        args[4..],
        ["--forme", "medium", "--theme", "sombre", "--maintenant", "1790000000", "--sortie", texte(&png)]
    );
    assert!(!Path::new(&args[3]).exists(), "la copie temporaire de la réponse est retirée");
}

#[test]
fn sans_protocole_l_hote_n_est_jamais_lance() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin_stat(&tmp);
    let r = tmp.fichier("r.json", &reponse_stat(maintenant(), "[]"));
    let hote = faux_hote(&tmp, false, &format!("touch '{}'\n{ECRIT_LE_PNG}", tmp.chemin.join("lance.txt").display()));
    let png = tmp.chemin.join("out.png");
    let (code, _, err) =
        lancer(&["render", texte(&d), "--reponse", texte(&r), "--sortie", texte(&png), "--hote", texte(&hote)]);
    assert_eq!(code, 2);
    assert!(err.contains("ne sait pas dessiner un plugin") && err.contains(PROTOCOLE), "{err}");
    assert!(!tmp.chemin.join("lance.txt").exists(), "un hôte sans le mode ouvrirait toute l'application");
    assert!(!tmp.chemin.join("arguments.txt").exists());
    assert!(!png.exists());
}

#[test]
fn un_hote_absent_est_dit() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin_stat(&tmp);
    let r = tmp.fichier("r.json", &reponse_stat(maintenant(), "[]"));
    let (code, _, err) =
        lancer(&["render", texte(&d), "--reponse", texte(&r), "--hote", texte(&tmp.chemin.join("nulle-part"))]);
    assert_eq!(code, 2);
    assert!(err.contains("Dashboard introuvable") && err.contains(VARIABLE_HOTE), "{err}");
}

#[test]
fn la_reponse_est_verifiee_avant_de_lancer_l_hote() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin_stat(&tmp);
    let hote = faux_hote(&tmp, true, ECRIT_LE_PNG);
    let mauvaise = tmp.fichier("mauvaise.json", r#"{"schema":1,"status":"ok"}"#);
    let (code, _, err) = lancer(&["render", texte(&d), "--reponse", texte(&mauvaise), "--hote", texte(&hote)]);
    assert_eq!(code, 1);
    assert!(err.contains("Réponse refusée"), "{err}");
    assert!(!tmp.chemin.join("arguments.txt").exists(), "l'hôte n'a pas été lancé");

    // Une forme que le manifeste ne déclare pas : même chose.
    let r = tmp.fichier("r.json", &reponse_stat(maintenant(), "[]"));
    let (code, _, err) =
        lancer(&["render", texte(&d), "--reponse", texte(&r), "--forme", "full", "--hote", texte(&hote)]);
    assert_eq!(code, 1);
    assert!(err.contains("ne déclare pas la forme « full »") && err.contains("small, medium"), "{err}");
    assert!(!tmp.chemin.join("arguments.txt").exists());
}

#[test]
fn le_refus_de_l_hote_est_dit_comme_un_refus_du_plugin_et_les_autres_pannes_comme_un_appel() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin_stat(&tmp);
    let r = tmp.fichier("r.json", &reponse_stat(maintenant(), "[]"));
    let png = texte(&tmp.chemin.join("o.png")).to_owned();
    let hote =
        faux_hote(&tmp, true, "echo 'Ce plugin ne déclare pas la forme « tall » ; il déclare : small.' >&2\nexit 65");
    let (code, _, err) =
        lancer(&["render", texte(&d), "--reponse", texte(&r), "--sortie", &png, "--hote", texte(&hote)]);
    assert_eq!(code, 1);
    assert!(err.contains("Ce plugin ne déclare pas la forme « tall »"), "{err}");

    let hote = faux_hote(&tmp, true, "echo 'Le dessin n a pas pu être produit.' >&2\nexit 70");
    let (code, _, err) =
        lancer(&["render", texte(&d), "--reponse", texte(&r), "--sortie", &png, "--hote", texte(&hote)]);
    assert_eq!(code, 2);
    assert!(err.contains("le code 70") && err.contains("dessin"), "{err}");
}

#[test]
fn render_lance_le_plugin_quand_aucune_reponse_n_est_donnee() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.sous("p");
    std::fs::write(d.join("plugin.json"), manifeste_exec("stat", r#"["small"]"#, "")).unwrap();
    let s = d.join("lire.sh");
    std::fs::write(&s, format!("#!/bin/sh\nprintf '{}' \n", reponse_stat(maintenant(), "[]").replace('\'', "")))
        .unwrap();
    std::fs::set_permissions(&s, std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
    let hote = faux_hote(&tmp, true, ECRIT_LE_PNG);
    let png = tmp.chemin.join("o.png");
    let (code, out, err) = lancer(&["render", texte(&d), "--sortie", texte(&png), "--hote", texte(&hote)]);
    assert_eq!(code, 0, "{out}{err}");
    assert!(png.exists());
}

#[test]
fn l_hote_se_choisit_par_l_option_puis_la_variable_puis_l_app_installee() {
    let tmp = Jetable::nouveau();
    let (muro, prive) = (tmp.chemin.join("Muro"), tmp.fichier("Prive", ""));
    let installes = [muro.clone(), prive.clone()];
    let choisir = |o: Option<&str>, v: Option<&str>| render::choisir_hote(o.map(Path::new), v.map(OsString::from), &installes);
    assert_eq!(choisir(Some("/a/b"), Some("/c")), Path::new("/a/b"));
    assert_eq!(choisir(None, Some("/c")), Path::new("/c"));
    assert_eq!(choisir(None, Some("")), prive, "vide = absente ; Muro absent = l'app suivante");
    std::fs::write(&muro, "").unwrap();
    assert_eq!(choisir(None, None), muro, "Muro d'abord");
    std::fs::remove_file(&muro).unwrap();
    std::fs::remove_file(&prive).unwrap();
    assert_eq!(choisir(None, None), muro, "aucune app : c'est Muro que le refus nomme");
    assert!(render::HOTES_INSTALLES[0].starts_with("/Applications/Muro.app/"));
}

#[test]
fn le_protocole_est_trouve_ou_il_est_dans_le_binaire_meme_a_cheval_sur_deux_blocs() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let bloc = 1 << 20;
    for decalage in [0usize, 1, 10, PROTOCOLE.len() - 1, PROTOCOLE.len()] {
        // L'identifiant commence `decalage` octets avant la fin du premier bloc d'un mégaoctet.
        let mut octets = vec![b'x'; bloc - decalage];
        octets.extend_from_slice(PROTOCOLE.as_bytes());
        octets.extend_from_slice(&vec![b'y'; 4096]);
        let f = tmp.chemin.join(format!("bin-{decalage}"));
        std::fs::write(&f, &octets).unwrap();
        assert!(render::hote_sait_dessiner(&f).unwrap(), "décalage {decalage}");
    }
    // Un identifiant coupé, ou d'une autre version, n'est pas le bon.
    let mut autre = vec![b'x'; 3 << 20];
    autre.extend_from_slice(b"atelier-dashboard-render-plugin/2");
    autre.extend_from_slice(&PROTOCOLE.as_bytes()[..PROTOCOLE.len() - 1]);
    let f = tmp.chemin.join("autre");
    std::fs::write(&f, &autre).unwrap();
    assert!(!render::hote_sait_dessiner(&f).unwrap());
    std::fs::write(&f, b"").unwrap();
    assert!(!render::hote_sait_dessiner(&f).unwrap(), "un fichier vide ne sait rien dessiner");
}

#[test]
fn les_arguments_de_l_hote_n_ajoutent_que_ce_qui_est_demande() {
    let minimal = DemandeRendu {
        manifeste: Path::new("/p/plugin.json"),
        reponse: Path::new("/t/r.json"),
        forme: None,
        theme: Theme::Clair,
        maintenant: None,
        sortie: Path::new("/o.png"),
        hote: Path::new("/h"),
    };
    let args = |d: &DemandeRendu<'_>| {
        render::arguments_hote(d).into_iter().map(|a| a.to_string_lossy().into_owned()).collect::<Vec<_>>()
    };
    assert_eq!(
        args(&minimal),
        ["--render-plugin", "/p/plugin.json", "--reponse", "/t/r.json", "--theme", "clair", "--sortie", "/o.png"]
    );
    let complet = DemandeRendu { forme: Some(Forme::Wide), theme: Theme::Sombre, maintenant: Some(5), ..minimal };
    assert_eq!(
        args(&complet),
        [
            "--render-plugin",
            "/p/plugin.json",
            "--reponse",
            "/t/r.json",
            "--forme",
            "wide",
            "--theme",
            "sombre",
            "--maintenant",
            "5",
            "--sortie",
            "/o.png"
        ]
    );
}
