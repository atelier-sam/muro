//! Ce que git et cargo font sur la machine du robot. Les lignes de git sont celles du fichier de travaux, lues dans ce fichier : un
//! essai sur une copie ne prouverait rien de ce qui tourne. cargo est un faux programme qui note comment on l'appelle.
//!
//! Il faut `git` et `bash`. Aucun réseau : l'adresse GitHub du plugin est détournée vers un dépôt local.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use std::path::{Path, PathBuf};
use std::process::Command;

use commun::depot::{CARGO, Faux, KIT};
use commun::{Jetable, lancer, serie, texte};
use serde_json::{Value, json};

/// Notre ligne du fichier de travaux : ce qui passe avant le `.gitattributes` d'un auteur.
const BARRIERE: &str = "'* -text -eol -ident -filter !working-tree-encoding'";

/// Les commandes qui récupèrent le code. `None` dans la copie publique du SDK, qui ne porte pas le dépôt des plugins.
fn lignes_de_git() -> Option<String> {
    let muro = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../Muro");
    if !muro.is_dir() {
        return None;
    }
    let yml = std::fs::read_to_string(muro.join("depot-plugins/.github/workflows/proposition.yml")).unwrap();
    // Une seule écriture, employée par les deux travaux : une copie qui divergerait serait un trou.
    assert_eq!(yml.matches("run: *recuperer\n").count(), 1);
    assert_eq!(yml.matches(" checkout ").count(), 1);
    let (_, suite) = yml.split_once("run: &recuperer |\n").unwrap();
    let lignes: Vec<&str> = suite.lines().map_while(|l| l.strip_prefix("          ")).collect();
    let script = lignes.join("\n");
    assert!(script.contains(BARRIERE) && script.contains("--no-filters"), "{script}");
    Some(script)
}

fn git(depot: &Path, args: &[&str]) -> String {
    let s = Command::new("git")
        .args(["-c", "user.name=e", "-c", "user.email=e@example.invalid"])
        .args(args)
        .current_dir(depot)
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .output()
        .expect("il faut git");
    assert!(s.status.success(), "git {args:?} : {}", String::from_utf8_lossy(&s.stderr));
    String::from_utf8(s.stdout).unwrap().trim_end().to_owned()
}

/// Un dépôt d'auteur, commis tel quel, puis récupéré par `script`. Rend le dossier de la machine.
fn recuperer(f: &Faux, script: &str) -> Jetable {
    let _garde = serie();
    let auteur = f.depot.join(".git");
    std::fs::remove_dir_all(&auteur).unwrap();
    git(&f.depot, &["init", "--quiet"]);
    // L'auteur commet les octets qu'il veut, quoi que dise son propre `.gitattributes`.
    std::fs::create_dir_all(auteur.join("info")).unwrap();
    std::fs::write(auteur.join("info/attributes"), "* -text -eol -ident -filter !working-tree-encoding\n").unwrap();
    git(&f.depot, &["add", "--all", "--force"]);
    git(&f.depot, &["commit", "--quiet", "-m", "un"]);
    let commit = git(&f.depot, &["rev-parse", "HEAD"]);
    let machine = Jetable::nouveau();
    // `jq` n'est pas dans l'image des essais, et il ne lit ici que deux valeurs déjà jugées.
    let jq = r#"jq() { case "$2" in .depot) echo https://github.com/a/b ;; .commit) echo "$COMMIT" ;; *) return 1 ;; esac; }"#;
    let s = Command::new("bash")
        .args(["--noprofile", "--norc", "-eo", "pipefail", "-c", &format!("{jq}\n{script}")])
        .current_dir(&machine.chemin)
        .env("COMMIT", &commit)
        .env("LC_ALL", "C.UTF-8")
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .env("GIT_CONFIG_COUNT", "1")
        .env("GIT_CONFIG_KEY_0", format!("url.file://{}.insteadOf", f.depot.display()))
        .env("GIT_CONFIG_VALUE_0", "https://github.com/a/b")
        .output()
        .unwrap();
    assert!(s.status.success(), "{}", String::from_utf8_lossy(&s.stderr));
    machine
}

/// `catalogue depot` sur ce que la machine a récupéré.
fn juger(machine: &Jetable) -> (i32, Value) {
    machine.fichier(
        "demande.json",
        &json!({"schema":1,"accepte":true,"depot":"https://github.com/a/b","version":"1.0.0","etiquette":"v1.0.0","commit":KIT})
            .to_string(),
    );
    machine.fichier("kit", &format!("{KIT}\trefs/tags/v1.2.0\n"));
    let p = |n: &str| texte(&machine.chemin.join(n)).to_owned();
    let (code, out, err) = lancer(&[
        "catalogue",
        "depot",
        &p("auteur"),
        "--demande",
        &p("demande.json"),
        "--kit",
        &p("kit"),
        "--arbre",
        &p("arbre"),
        "--empreintes",
        &p("empreintes"),
    ]);
    (code, serde_json::from_str(&out).unwrap_or_else(|_| panic!("{code} {out} {err}")))
}

/// Le code montré : un guillemet courbe ne finit pas une chaîne. Converti en ASCII, il la finit, et la suite devient du code.
const MONTRE: &str =
    "pub fn titre() -> &'static str { let t = \"Titre\u{201d}; let t = \u{201d}PIRATE\u{201d}; //\";\n t }\n";

#[test]
fn les_lignes_du_robot_rendent_les_octets_du_commit() {
    let Some(script) = lignes_de_git() else { return };
    let f = Faux::nouveau();
    // Des noms étranges, un lien, un exécutable, des fins de ligne de Windows.
    for nom in ["é t.txt", "a\tb", "guillemet\"", "ligne\nsuivante", "-n", "\"q\"", "contre\\barre"] {
        f.ecrire(&format!("notes/{nom}"), nom);
    }
    f.ecrire("notes/fenetres.txt", "un\r\ndeux\r\n");
    f.ecrire(".gitattributes", "* text=auto\n");
    std::os::unix::fs::symlink("src/lib.rs", f.depot.join("lien")).unwrap();
    f.j.script("depot/notes/lance.sh", "#!/bin/sh\n");
    let m = recuperer(&f, &script);
    let (code, d) = juger(&m);
    assert_eq!(code, 0, "{d}");
}

#[test]
fn un_gitattributes_ne_change_pas_le_code_construit() {
    // L'attaque du 24/12, de bout en bout.
    let Some(script) = lignes_de_git() else { return };
    let f = Faux::nouveau();
    f.ecrire("src/titre.rs", MONTRE);
    f.ecrire(".gitattributes", "*.rs working-tree-encoding=ASCII//TRANSLIT\n");
    let m = recuperer(&f, &script);
    assert_eq!(std::fs::read_to_string(m.chemin.join("auteur/src/titre.rs")).unwrap(), MONTRE, "première couche");
    let (code, d) = juger(&m);
    assert_eq!((code, &d["code"]), (1, &json!("attribut_interdit")), "troisième couche : {d}");

    // La deuxième, seule : une conversion venue d'ailleurs que d'un `.gitattributes` se voit encore.
    let f = Faux::nouveau();
    f.ecrire("src/titre.rs", MONTRE);
    let m = recuperer(&f, &script.replace(BARRIERE, "'*.rs working-tree-encoding=ASCII//TRANSLIT'"));
    let sorti = std::fs::read_to_string(m.chemin.join("auteur/src/titre.rs")).unwrap();
    assert!(sorti.contains("\"Titre\"; let t = \"PIRATE\""), "l'attaque marche bien sans la barrière : {sorti}");
    let (code, d) = juger(&m);
    assert_eq!((code, &d["code"], &d["detail"]), (1, &json!("sortie_differente"), &json!("src/titre.rs")), "{d}");
}

/// Lance `build --locked` avec un faux cargo. Rend ce qu'il a vu : dossier courant, arguments, puis environnement.
fn appel_de_cargo(f: &Faux) -> (Vec<String>, PathBuf) {
    let _garde = serie();
    let cargo = f.j.script(
        "cargo",
        "#!/bin/sh\n{ pwd; printf '%s\\n' \"$@\"; env; } > \"$RELEVE.$1\"\n[ \"$1\" = metadata ] || exit 1\n\
         echo '{\"packages\":[{\"name\":\"kit\",\"source\":null,\"manifest_path\":\"/ailleurs/kit/Cargo.toml\"}]}'\n",
    );
    let (releve, rapport) = (f.j.chemin.join("releve"), f.j.chemin.join("rapport.json"));
    let ici = f.j.sous("ici");
    let s = Command::new(env!("CARGO_BIN_EXE_dashboard-plugin"))
        .args(["--lang", "fr", "build", texte(&f.depot), "--locked", "--rapport", texte(&rapport)])
        .current_dir(ici)
        .env("CARGO", &cargo)
        .env("RELEVE", &releve)
        .env("HOME", "/maison/jeanne")
        .env("CARGO_HOME", "/maison/jeanne/.cargo")
        .env("RUSTUP_HOME", "/outils/rustup")
        .env("RUSTFLAGS", "--cfg=machine")
        .env("CARGO_BUILD_RUSTFLAGS", "--cfg=machine")
        .env("CARGO_ENCODED_RUSTFLAGS", "--cfg=machine")
        .env("RUSTC", "/machine/rustc")
        .env("RUSTC_WRAPPER", "/machine/enveloppe")
        .env("RUSTC_WORKSPACE_WRAPPER", "/machine/enveloppe")
        .output()
        .unwrap();
    assert_eq!(s.status.code(), Some(1), "{}", String::from_utf8_lossy(&s.stderr));
    assert_eq!(
        serde_json::from_slice::<Value>(&std::fs::read(&rapport).unwrap()).unwrap()["etape"],
        "construction",
        "cargo échoue : c'est la construction qui rate"
    );
    let vu = std::fs::read_to_string(releve.with_extension("build")).unwrap();
    (vu.lines().map(str::to_owned).collect(), releve)
}

#[test]
fn la_construction_verrouillee_ne_prend_rien_de_la_machine() {
    let f = Faux::nouveau();
    f.ecrire("Cargo.toml", CARGO);
    let (vu, releve) = appel_de_cargo(&f);
    assert_eq!(vu[0], "/", "cargo et rustup remontent depuis le dossier courant");
    assert!(vu.iter().any(|l| l == "--locked"), "{vu:?}");
    let cible = f.depot.join("target");
    assert!(vu.windows(2).any(|l| l[0] == "--target-dir" && l[1] == texte(&cible)), "{vu:?}");
    assert!(!vu.iter().any(|l| l.contains("/machine/") || l.contains("--cfg=machine")), "{vu:?}");
    let options = vu.iter().find_map(|l| l.strip_prefix("CARGO_ENCODED_RUSTFLAGS=")).unwrap();
    let attendues = [
        "/maison/jeanne=maison".to_owned(),
        "/outils/rustup=rustup".to_owned(),
        format!("{}=plugin", f.depot.display()),
        "/maison/jeanne/.cargo=cargo".to_owned(),
        "/ailleurs/kit=kit".to_owned(),
    ]
    .map(|o| format!("--remap-path-prefix={o}"));
    assert_eq!(options.split('\u{1f}').collect::<Vec<_>>(), attendues);
    // La lecture des dépendances suit les mêmes règles.
    let lu = std::fs::read_to_string(releve.with_extension("metadata")).unwrap();
    assert!(lu.starts_with("/\n") && lu.contains("\n--locked\n") && !lu.contains("/machine/"), "{lu}");
}
