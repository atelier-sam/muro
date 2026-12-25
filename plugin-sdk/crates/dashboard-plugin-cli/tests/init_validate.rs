//! `init` produit des plugins que `validate` et `run` acceptent, pour les cinq composants et les deux modèles ;
//! `validate` refuse avec les phrases et les codes du contrat.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use std::os::unix::fs::PermissionsExt;
use std::process::Command;

use commun::{Jetable, lancer, maintenant, manifeste_exec, reponse_stat, serie, texte};

#[test]
fn init_valide_et_lance_pour_chaque_composant_et_chaque_modele() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    for composant in ["stat", "list", "status", "gauge", "text"] {
        for modele in ["exec", "fichier"] {
            let dossier = tmp.chemin.join(format!("p-{composant}-{modele}"));
            let d = texte(&dossier);
            let (code, out, err) = lancer(&["init", d, "--composant", composant, "--transport", modele]);
            assert_eq!(code, 0, "init {composant}/{modele} : {err}");
            assert!(out.contains("Plugin créé"), "{out}");

            let (code, out, err) = lancer(&["validate", d]);
            assert_eq!(code, 0, "validate {composant}/{modele} : {err}");
            assert!(out.contains("Manifeste valide."), "{out}");

            if modele == "fichier" {
                // Le fichier tenu à jour : son producteur est un script, qu'on joue comme le ferait un cron.
                let ok = Command::new("/bin/sh").arg(dossier.join("ecrire.sh")).status().unwrap();
                assert!(ok.success());
            }
            let (code, out, err) = lancer(&["run", d]);
            assert_eq!(code, 0, "run {composant}/{modele} : {err}\n{out}");
            assert!(out.contains(&format!("Données     {composant}")), "{out}");
            assert!(out.contains("frais"), "{out}");
        }
    }
}

#[test]
fn les_scripts_crees_sont_executables_et_le_manifeste_ne_l_est_pas() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.chemin.join("monplugin");
    assert_eq!(lancer(&["init", texte(&d)]).0, 0);
    let mode = |n: &str| std::fs::metadata(d.join(n)).unwrap().permissions().mode() & 0o777;
    assert_eq!(mode("lire.sh"), 0o755);
    assert_eq!(mode("plugin.json"), 0o644);
}

#[test]
fn init_prend_le_nom_du_dossier_pour_identifiant_et_en_tire_le_nom() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.chemin.join("mon-capteur");
    assert_eq!(lancer(&["init", texte(&d)]).0, 0);
    let (_, out, _) = lancer(&["validate", texte(&d)]);
    assert!(out.contains("Plugin      Mon capteur (mon-capteur) version 0.1.0"), "{out}");
}

#[test]
fn init_n_ecrase_rien_sans_forcer_et_n_ecrit_alors_aucun_fichier() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.chemin.join("p");
    assert_eq!(lancer(&["init", texte(&d)]).0, 0);
    std::fs::write(d.join("lire.sh"), "#!/bin/sh\n# à moi\n").unwrap();
    let avant = std::fs::read_to_string(d.join("plugin.json")).unwrap();
    std::fs::write(d.join("plugin.json"), "mien").unwrap();

    let (code, _, err) = lancer(&["init", texte(&d)]);
    assert_eq!(code, 2);
    assert!(err.contains("existe déjà") && err.contains("--forcer"), "{err}");
    assert_eq!(std::fs::read_to_string(d.join("plugin.json")).unwrap(), "mien");
    assert!(std::fs::read_to_string(d.join("lire.sh")).unwrap().contains("à moi"));

    let (code, _, _) = lancer(&["init", texte(&d), "--forcer"]);
    assert_eq!(code, 0);
    assert_eq!(std::fs::read_to_string(d.join("plugin.json")).unwrap(), avant);
}

#[test]
fn init_refuse_un_identifiant_ou_des_formes_que_le_contrat_refuserait() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    // Le nom du dossier n'est pas un identifiant : on le dit et on propose --id.
    let (code, _, err) = lancer(&["init", texte(&tmp.chemin.join("Mon Plugin"))]);
    assert_eq!(code, 2);
    assert!(err.contains("--id"), "{err}");
    assert!(!tmp.chemin.join("Mon Plugin").exists(), "rien n'est créé");
    // --id règle la question.
    assert_eq!(lancer(&["init", texte(&tmp.chemin.join("Mon Plugin")), "--id", "mon-plugin"]).0, 0);
    // Une liste n'a pas de rendu dans la petite case : init refuse avant d'écrire.
    let (code, _, err) = lancer(&["init", texte(&tmp.chemin.join("l")), "--composant", "list", "--formes", "small"]);
    assert_eq!(code, 2);
    assert!(err.contains("forme_hors_composant"), "{err}");
    assert!(!tmp.chemin.join("l").exists());
}

#[test]
fn une_option_mal_ecrite_est_un_mauvais_appel() {
    let (code, _, err) = lancer(&["init", "/tmp/x", "--composant", "camembert"]);
    assert_eq!(code, 2);
    assert!(err.contains("camembert"), "{err}");
    assert_eq!(lancer(&["--version"]).0, 0);
    let (code, out, _) = lancer(&["--help"]);
    assert_eq!(code, 0);
    assert!(out.contains("init") && out.contains("validate") && out.contains("run") && out.contains("render"), "{out}");
    assert_eq!(lancer(&[]).0, 2, "sans commande, l'aide et un code d'appel");
}

#[test]
fn l_horloge_et_le_decalage_de_la_boite_sont_refuses_hors_wasm_et_hors_bornes() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.chemin.join("p-exec");
    let d = texte(&d);
    assert_eq!(lancer(&["init", d, "--composant", "stat", "--transport", "exec"]).0, 0);
    // Un plugin exec lit l'heure du Mac quoi qu'on dise : accepter l'option la ferait croire servie.
    for option in [["--horloge", "1795615200"], ["--decalage", "60"], ["--fuseau", "Europe/Paris"]] {
        let (code, _, err) = lancer(&["run", d, option[0], option[1]]);
        assert_eq!(code, 2, "{option:?} : {err}");
        assert!(err.contains("--horloge, --decalage et --fuseau ne servent qu'aux plugins wasm"), "{option:?} : {err}");
    }
    // Un écart au-delà des fuseaux de la Terre (UTC−12 à UTC+14), une heure d'avant 1970 : refusés à la lecture.
    // (`--option=valeur` : la valeur négative ne peut pas passer pour une option.)
    for (option, valeur) in [("--decalage", "900"), ("--decalage", "-721"), ("--horloge", "-1")] {
        let (code, _, err) = lancer(&["run", d, &format!("{option}={valeur}")]);
        assert_eq!(code, 2, "{option} {valeur} : {err}");
        assert!(err.contains(&format!("'{valeur}'")), "{option} {valeur} : {err}");
    }
    // Contrôle positif : l'écart négatif d'un vrai fuseau, en mot séparé, se lit (puis se refuse hors wasm) ; sans ces
    // options, le même plugin se lance.
    let (_, _, err) = lancer(&["run", d, "--decalage", "-300"]);
    assert!(err.contains("ne servent qu'aux plugins wasm"), "{err}");
    assert_eq!(lancer(&["run", d]).0, 0);
}

#[test]
fn le_decalage_constant_et_le_fuseau_nomme_s_excluent() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.chemin.join("p-exec");
    let d = texte(&d);
    assert_eq!(lancer(&["init", d, "--composant", "stat", "--transport", "exec"]).0, 0);
    // Les deux ensemble : refusés à la lecture de la ligne, avant tout plugin, avec le nom des deux options.
    for ordre in [["--decalage", "60", "--fuseau", "Europe/Paris"], ["--fuseau", "Europe/Paris", "--decalage", "60"]] {
        let (code, _, err) = lancer(&["run", d, ordre[0], ordre[1], ordre[2], ordre[3]]);
        assert_eq!(code, 2, "{ordre:?} : {err}");
        assert!(err.contains("--decalage") && err.contains("--fuseau") && err.contains("cannot be used with"), "{err}");
    }
    // Contrôle positif : chacun seul passe la lecture de la ligne (puis se refuse hors wasm, dans les mêmes termes).
    for option in [["--decalage", "60"], ["--fuseau", "Europe/Paris"]] {
        let (_, _, err) = lancer(&["run", d, option[0], option[1]]);
        assert!(err.contains("ne servent qu'aux plugins wasm"), "{option:?} : {err}");
    }
}

#[test]
fn validate_dit_le_code_du_contrat_quand_le_manifeste_est_refuse() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    // argv[0] est un shell : le contrat l'interdit, pour tout le monde.
    let m =
        tmp.fichier("plugin.json", &manifeste_exec("stat", r#"["small"]"#, "").replace("{dossier}/lire.sh", "/bin/sh"));
    let (code, _, err) = lancer(&["validate", texte(&m)]);
    assert_eq!(code, 1);
    assert!(err.contains("Manifeste refusé") && err.contains("[shell_refuse]"), "{err}");

    let (code, _, err) = lancer(&["validate", texte(&tmp.chemin.join("absent"))]);
    assert_eq!(code, 2, "un chemin qui n'existe pas est un mauvais appel, pas un plugin refusé");
    assert!(err.contains("Impossible de lire"), "{err}");

    let vide = tmp.sous("vide");
    let (code, _, err) = lancer(&["validate", texte(&vide)]);
    assert_eq!(code, 2);
    assert!(err.contains("Pas de plugin.json"), "{err}");
}

#[test]
fn validate_juge_une_reponse_gardee_sans_la_traiter_en_defaut_de_fraicheur() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let m = tmp.fichier(
        "plugin.json",
        &manifeste_exec(
            "stat",
            r#"["small"]"#,
            r#","actions_autorisees":[{"type":"url","schemas":["https"],"hotes":["exemple.fr"]}]"#,
        ),
    );
    let vieille = tmp.fichier("vieille.json", &reponse_stat(1_700_000_000, "[]"));
    // Sans --maintenant : une réponse gardée n'est pas un défaut, la fraîcheur est seulement dite.
    let (code, out, _) = lancer(&["validate", texte(&m), "--reponse", texte(&vieille)]);
    assert_eq!(code, 0, "{out}");
    assert!(out.contains("Muet depuis") && out.contains("fraîcheur non jugée"), "{out}");
    // Avec --maintenant : l'instant est celui qu'on juge.
    let (code, out, err) = lancer(&["validate", texte(&m), "--reponse", texte(&vieille), "--maintenant", "1700003600"]);
    assert_eq!(code, 1, "{out}");
    assert!(err.contains("pas fraîche"), "{err}");
    let (code, out, _) = lancer(&["validate", texte(&m), "--reponse", texte(&vieille), "--maintenant", "1700000030"]);
    assert_eq!(code, 0, "{out}");
    assert!(out.contains("Réponse valide."), "{out}");
}

#[test]
fn validate_refuse_une_reponse_qui_demande_ce_que_le_manifeste_n_autorise_pas() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let m = tmp.fichier(
        "plugin.json",
        &manifeste_exec(
            "stat",
            r#"["small"]"#,
            r#","actions_autorisees":[{"type":"url","schemas":["https"],"hotes":["exemple.fr"]}]"#,
        ),
    );
    let actions = r#"[{"type":"url","label":"Voir","url":"https://exemple.fr/a"},{"type":"url","label":"Pirate","url":"https://pirate.example.org/"}]"#;
    let r = tmp.fichier("r.json", &reponse_stat(maintenant(), actions));
    let (code, out, err) = lancer(&["validate", texte(&m), "--reponse", texte(&r)]);
    assert_eq!(code, 1, "{out}");
    assert!(out.contains("« Voir » : accordée") && out.contains("« Pirate » : REFUSÉE"), "{out}");
    assert!(out.contains("n'autorise pas ce site"), "{out}");
    assert!(err.contains("1 action(s)"), "{err}");
}

/// Les commandes déclarées se disent (adresse, méthode, NOM du jeton cité), et une réponse ne peut citer qu'elles :
/// le bouton porte le libellé du manifeste, jamais celui de la réponse.
#[test]
fn validate_dit_les_commandes_et_refuse_celle_que_le_manifeste_ne_declare_pas() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let m = tmp.fichier(
        "plugin.json",
        r#"{"schema":2,"id":"essai","nom":"Essai","version":"1.0.0","composant":"stat","formes":["small"],
        "transport":{"type":"exec","argv":["{dossier}/lire.sh"]},
        "secrets":[{"nom":"jeton","libelle":"Jeton","hotes":["nas.local:8123"]}],
        "commandes":[{"id":"basculer","libelle":"Basculer","methode":"POST","url":"http://nas.local:8123/api/services/light/toggle",
          "corps":{"entity_id":"light.salon"},"entetes":{"Authorization":"Bearer {secret.jeton}"}}]}"#,
    );
    let (code, out, err) = lancer(&["validate", texte(&m)]);
    assert_eq!(code, 0, "{out}{err}");
    assert!(
        out.contains("Commande    basculer (« Basculer ») : POST http://nas.local:8123/api/services/light/toggle, avec un corps JSON"),
        "{out}"
    );
    assert!(out.contains(r#"corps : {"entity_id":"light.salon"}"#), "{out}");
    assert!(out.contains("en-tête Authorization : Bearer {secret.jeton}"), "{out}");

    let actions = r#"[{"type":"commande","id":"basculer","label":"Tout couper"},{"type":"commande","id":"eteindre"}]"#;
    let r = tmp.fichier("r.json", &reponse_stat(maintenant(), actions));
    let (code, out, err) = lancer(&["validate", texte(&m), "--reponse", texte(&r)]);
    assert_eq!(code, 1, "{out}");
    assert!(out.contains("« Basculer » : accordée (commande basculer)"), "{out}");
    assert!(!out.contains("Tout couper"), "le libellé de la réponse ne doit jamais s'afficher : {out}");
    assert!(out.contains("« eteindre » : REFUSÉE") && out.contains("ne déclare pas cette commande"), "{out}");
    assert!(err.contains("1 action(s)"), "{err}");
}

#[test]
fn validate_refuse_une_reponse_mal_formee_avec_le_code_du_contrat() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let m = tmp.fichier("plugin.json", &manifeste_exec("stat", r#"["small"]"#, ""));
    let fichier = tmp.fichier(
        "fichier.json",
        r#"{"id":"f","nom":"F","version":"1.0.0","composant":"stat","transport":{"type":"file","chemin":"/tmp/f.json"}}"#,
    );
    // Pas de date dans un fichier : la fraîcheur serait invérifiable, la réponse est refusée. D'un programme, elle vaut
    // « maintenant ».
    let r = tmp.fichier("r.json", r#"{"schema":1,"status":"ok","donnees":{"valeur":"1"}}"#);
    let (code, _, err) = lancer(&["validate", texte(&fichier), "--reponse", texte(&r)]);
    assert_eq!(code, 1);
    assert!(err.contains("Réponse refusée") && err.contains("[epoch_manquant]"), "{err}");
    assert_eq!(lancer(&["validate", texte(&m), "--reponse", texte(&r)]).0, 0);
    // Un `importance` d'avant D7 n'est pas refusé : le champ est inconnu, donc ignoré.
    let ancien = tmp.fichier(
        "ancien.json",
        &format!(
            r#"{{"schema":1,"generated_at_epoch":{},"status":"ok","importance":90,"donnees":{{"valeur":"1"}}}}"#,
            maintenant()
        ),
    );
    assert_eq!(lancer(&["validate", texte(&m), "--reponse", texte(&ancien)]).0, 0);
}

/// Un jeton que la personne colle sans savoir où le trouver : `validate` conseille une aide, et accepte quand même le plugin.
#[test]
fn validate_conseille_une_aide_a_un_jeton_qui_n_en_a_pas_sans_le_refuser() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let ecrire = |nom: &str, plus: &str| {
        let d = tmp.sous(nom);
        std::fs::create_dir_all(&d).unwrap();
        let m = format!(
            r#"{{"schema":2,"id":"{nom}","nom":"Essai","version":"1.0.0","composant":"stat","formes":["small"],
            "transport":{{"type":"http","url":"https://api.exemple.fr/v1"}},
            "secrets":[{{"nom":"cle","libelle":"Clé","hotes":["api.exemple.fr"]{plus}}}]}}"#
        );
        std::fs::write(d.join("plugin.json"), m).unwrap();
        d
    };
    let sans = ecrire("sans", "");
    let (code, out, err) = lancer(&["validate", texte(&sans)]);
    assert_eq!(code, 0, "un conseil n'est pas un refus : {err}");
    assert!(out.contains("Manifeste valide.") && out.contains("Conseil : le jeton « cle » n'a pas d'`aide`."), "{out}");
    let (code, out, _) = commun::lancer_en("en", &["validate", texte(&sans)]);
    assert!(code == 0 && out.contains("Tip: the token \"cle\" has no `help`."), "{out}");

    let avec = ecrire("avec", r#","aide":"Dans ton profil, « Sécurité ».""#);
    let (code, out, err) = lancer(&["validate", texte(&avec)]);
    assert!(code == 0 && !out.contains("Conseil") && !out.contains("aide"), "{out}{err}");

    let oauth = r#","oauth2":{"autorisation":"https://exemple.fr/a","jeton":"https://exemple.fr/t","client_id":"abc"}"#;
    let (code, out, err) = lancer(&["validate", texte(&ecrire("connexion", oauth))]);
    assert!(code == 0 && !out.contains("Conseil"), "une connexion ne se cherche pas : {out}{err}");
}
