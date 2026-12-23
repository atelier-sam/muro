//! `run` lance un plugin comme le Dashboard : mêmes limites, mêmes refus.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use std::time::{Duration, Instant};

use commun::{Jetable, lancer, maintenant, manifeste_exec, serie, texte};

/// Un plugin dans son dossier : manifeste `exec` + `lire.sh`.
fn plugin(tmp: &Jetable, composant: &str, script: &str) -> std::path::PathBuf {
    let d = tmp.sous("p");
    std::fs::write(d.join("plugin.json"), manifeste_exec(composant, r#"["small"]"#, "")).unwrap();
    let s = d.join("lire.sh");
    std::fs::write(&s, script).unwrap();
    std::fs::set_permissions(&s, std::os::unix::fs::PermissionsExt::from_mode(0o755)).unwrap();
    d
}

fn reponse_shell() -> String {
    r#"printf '{"schema":1,"generated_at_epoch":%s,"status":"ok","donnees":{"valeur":"7"}}' "$(date +%s)""#.to_owned()
}

#[test]
fn le_plugin_tourne_dans_son_dossier_avec_un_environnement_reduit_et_sans_entree() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin(
        &tmp,
        "stat",
        &format!(
            "#!/bin/sh\npwd > trace-cwd.txt\nenv | sort > trace-env.txt\nif [ -t 0 ]; then echo tty > trace-stdin.txt; else cat | wc -c > trace-stdin.txt; fi\n{}\n",
            reponse_shell()
        ),
    );
    let (code, out, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 0, "{out}{err}");
    assert_eq!(std::fs::read_to_string(d.join("trace-cwd.txt")).unwrap().trim(), texte(&d), "cwd = dossier du plugin");
    let env = std::fs::read_to_string(d.join("trace-env.txt")).unwrap();
    assert!(env.contains("PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin\n"), "{env}");
    assert!(env.contains("HOME="), "{env}");
    // Le processus de test porte des dizaines de variables (CARGO_*, RUST_*…) : aucune n'arrive au plugin.
    assert!(!env.lines().any(|l| l.starts_with("CARGO") || l.starts_with("RUST")), "{env}");
    assert_eq!(
        std::fs::read_to_string(d.join("trace-stdin.txt")).unwrap().trim(),
        "0",
        "entrée vide, jamais un terminal"
    );
}

#[test]
fn un_plugin_trop_lent_est_arrete_avec_son_groupe_de_processus() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin(&tmp, "stat", "#!/bin/sh\nsleep 30 &\necho $! > enfant.pid\nsleep 30\n");
    let debut = Instant::now();
    let (code, _, err) = lancer(&["run", texte(&d), "--delai", "1"]);
    assert_eq!(code, 1);
    assert!(err.contains("n'a pas répondu en 1 s"), "{err}");
    assert!(
        debut.elapsed() < Duration::from_secs(8),
        "arrêté au délai, pas à la fin du plugin : {:?}",
        debut.elapsed()
    );
    // L'enfant du plugin partage son groupe : il tombe avec lui.
    let pid = std::fs::read_to_string(d.join("enfant.pid")).unwrap().trim().to_owned();
    let mort = (0..40).any(|_| {
        let vivant = std::process::Command::new("/bin/kill").args(["-0", &pid]).output().unwrap().status.success();
        if vivant {
            std::thread::sleep(Duration::from_millis(50));
        }
        !vivant
    });
    assert!(mort, "l'enfant du plugin (pid {pid}) tourne encore");
}

#[test]
fn une_sortie_de_plus_de_256_ko_arrete_le_plugin() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin(&tmp, "stat", "#!/bin/sh\nyes 0123456789012345678901234567890123456789\n");
    let debut = Instant::now();
    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 1);
    assert!(err.contains("plus de 256 Ko"), "{err}");
    assert!(debut.elapsed() < Duration::from_secs(8), "{:?}", debut.elapsed());
}

#[test]
fn un_echec_dit_le_code_et_la_premiere_ligne_d_erreur() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin(&tmp, "stat", "#!/bin/sh\necho 'capteur débranché' >&2\necho 'suite' >&2\nexit 3\n");
    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 1);
    assert!(err.contains("le code 3") && err.contains("capteur débranché") && !err.contains("suite"), "{err}");
}

#[test]
fn un_programme_absent_est_dit_sans_paniquer() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.sous("p");
    std::fs::write(d.join("plugin.json"), manifeste_exec("stat", r#"["small"]"#, "")).unwrap();
    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 1);
    assert!(err.contains("n'a pas pu être lancé"), "{err}");
}

#[test]
fn une_reponse_perimee_apres_un_lancement_est_un_defaut() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    // Le plugin écrit toujours la même date : un lancement frais ne produit pas une réponse vieille.
    let d = plugin(
        &tmp,
        "stat",
        "#!/bin/sh\necho '{\"schema\":1,\"generated_at_epoch\":1700000000,\"status\":\"ok\",\"donnees\":{\"valeur\":\"7\"}}'\n",
    );
    let (code, out, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 1, "{out}");
    assert!(out.contains("Muet depuis") && out.contains("le Dashboard grise ce plugin"), "{out}");
    assert!(err.contains("generated_at_epoch"), "{err}");
}

#[test]
fn brut_ecrit_la_reponse_telle_que_le_plugin_la_donne() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin(&tmp, "stat", &format!("#!/bin/sh\n{}\n", reponse_shell()));
    let (code, out, _) = lancer(&["run", texte(&d), "--brut"]);
    assert_eq!(code, 0);
    assert!(out.starts_with("{\"schema\":1,\"generated_at_epoch\":"), "{out}");
}

#[test]
fn run_refuse_une_reponse_d_un_autre_composant() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin(&tmp, "gauge", &format!("#!/bin/sh\n{}\n", reponse_shell()));
    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 1, "une jauge sans `valeur` numérique est refusée");
    assert!(err.contains("Réponse refusée"), "{err}");
}

#[test]
fn le_transport_http_est_dit_sans_acces_reseau() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.sous("p");
    std::fs::write(
        d.join("plugin.json"),
        r#"{"schema":1,"id":"web","nom":"Web","version":"1.0.0","composant":"stat","formes":["small"],"transport":{"type":"http","url":"https://exemple.fr/etat"}}"#,
    )
    .unwrap();
    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 2);
    assert!(err.contains("aucun accès réseau") && err.contains("--reponse"), "{err}");
}

/// Revue Codex du 09/11 (MED 6) : un plugin qui lance `sleep 600` en arrière-plan, sorties redirigées, écrit son JSON
/// puis quitte. `try_wait` constatait sa fin et le chemin normal rendait sans frapper le groupe : les lancements
/// successifs accumulaient des processus. Le groupe est désormais frappé à CHAQUE sortie, avant que le plugin soit réapé.
#[test]
fn un_plugin_qui_quitte_en_laissant_un_enfant_ne_le_laisse_pas_vivre() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let script = format!("#!/bin/sh\nsleep 600 >/dev/null 2>&1 &\necho $! > enfant.pid\n{}\n", reponse_shell());
    let d = plugin(&tmp, "stat", &script);
    let (code, out, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 0, "le plugin a répondu normalement : {out}{err}");
    let pid = std::fs::read_to_string(d.join("enfant.pid")).unwrap().trim().to_owned();
    let vivant = || std::process::Command::new("/bin/kill").args(["-0", &pid]).output().unwrap().status.success();
    let mort = (0..60).any(|_| {
        let en_vie = vivant();
        if en_vie {
            std::thread::sleep(Duration::from_millis(50));
        }
        !en_vie
    });
    if !mort {
        // Ne laisse pas un `sleep 600` derrière un test qui échoue : c'est notre processus, on ne tue que lui.
        let _ = std::process::Command::new("/bin/kill").args(["-KILL", &pid]).output();
    }
    assert!(mort, "l'enfant laissé par le plugin (pid {pid}) tourne encore après sa sortie normale");
}

/// Un tube nommé sans écrivain : l'ouvrir en lecture bloquerait pour toujours. Il est refusé, tout de suite.
#[test]
fn le_transport_fichier_refuse_un_tube_nomme_sans_se_bloquer() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.sous("p");
    std::fs::write(
        d.join("plugin.json"),
        r#"{"schema":1,"id":"f","nom":"F","version":"1.0.0","composant":"stat","formes":["small"],"transport":{"type":"file","chemin":"{dossier}/r.fifo"}}"#,
    )
    .unwrap();
    let fait = std::process::Command::new("/usr/bin/mkfifo").arg(d.join("r.fifo")).status().unwrap();
    assert!(fait.success(), "mkfifo");
    let dossier = texte(&d).to_owned();
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let _ = tx.send(lancer(&["run", &dossier]));
    });
    let Ok((code, _, err)) = rx.recv_timeout(Duration::from_secs(20)) else {
        // Le binaire bloqué reste lancé ; on le dit, on ne le tue pas à l'aveugle.
        panic!("la lecture d'un tube nommé s'est bloquée (plus de 20 s)");
    };
    assert_eq!((code, err.contains("pas un fichier ordinaire")), (1, true), "{err}");
}

#[test]
fn le_transport_fichier_suit_les_regles_de_l_hote() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.sous("p");
    let manifeste = |chemin: &str| {
        format!(
            r#"{{"schema":1,"id":"f","nom":"F","version":"1.0.0","composant":"stat","formes":["small"],"transport":{{"type":"file","chemin":"{chemin}"}}}}"#
        )
    };
    std::fs::write(d.join("plugin.json"), manifeste("{dossier}/r.json")).unwrap();

    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!((code, err.contains("n'existe pas")), (1, true), "{err}");

    // Un lien vers un fichier ordinaire est suivi.
    let vrai = tmp.fichier(
        "vrai.json",
        &format!(r#"{{"schema":1,"generated_at_epoch":{},"status":"ok","donnees":{{"valeur":"7"}}}}"#, maintenant()),
    );
    std::os::unix::fs::symlink(&vrai, d.join("r.json")).unwrap();
    assert_eq!(lancer(&["run", texte(&d)]).0, 0);
    std::fs::remove_file(d.join("r.json")).unwrap();

    // Un fichier de plus de 256 Ko est refusé avant d'être lu.
    std::fs::write(d.join("r.json"), vec![b' '; 262_145]).unwrap();
    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!((code, err.contains("dépasse 256 Ko")), (1, true), "{err}");
    std::fs::remove_file(d.join("r.json")).unwrap();

    // Un dossier n'est pas un fichier ordinaire.
    std::fs::create_dir(d.join("r.json")).unwrap();
    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!((code, err.contains("pas un fichier ordinaire")), (1, true), "{err}");
}

/// Le plafond de l'hôte : `total > plafond` arrête le plugin, donc 262 144 octets passent et 262 145 non.
#[test]
fn la_limite_de_256_ko_est_exacte() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let json =
        format!(r#"{{"schema":1,"generated_at_epoch":{},"status":"ok","donnees":{{"valeur":"7"}}}}"#, maintenant());
    let avec_remplissage = |total: usize| {
        let reste = total - json.len();
        format!("#!/bin/sh\nprintf '%s' '{json}'\nhead -c {reste} /dev/zero | tr '\\000' ' '\n")
    };
    let d = plugin(&tmp, "stat", &avec_remplissage(262_144));
    let (code, out, err) = lancer(&["run", texte(&d)]);
    assert_eq!(code, 0, "exactement 256 Ko passe : {out}{err}");
    assert!(out.contains("262144 octets"), "{out}");
    let d = plugin(&tmp, "stat", &avec_remplissage(262_145));
    let (code, _, err) = lancer(&["run", texte(&d)]);
    assert_eq!((code, err.contains("plus de 256 Ko")), (1, true), "un octet de plus est refusé : {err}");
}

/// Même quand la commande reçoit des octets sur son entrée, le plugin n'en voit aucun : le test lance le vrai binaire,
/// seul moyen de donner une entrée non vide au processus qui lance le plugin.
#[test]
fn l_entree_de_la_commande_n_arrive_jamais_au_plugin() {
    use std::io::Write;
    use std::process::{Command, Stdio};
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = plugin(&tmp, "stat", &format!("#!/bin/sh\ncat | wc -c > stdin.txt\n{}\n", reponse_shell()));
    let mut enfant = Command::new(env!("CARGO_BIN_EXE_dashboard-plugin"))
        .args(["run", texte(&d)])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    // Le tube peut être fermé avant l'écriture si la commande n'a pas besoin de lire : on ne s'en soucie pas.
    let _ = enfant.stdin.take().unwrap().write_all(b"du texte qui ne doit jamais arriver au plugin");
    assert!(enfant.wait().unwrap().success());
    assert_eq!(std::fs::read_to_string(d.join("stdin.txt")).unwrap().trim(), "0");
}
