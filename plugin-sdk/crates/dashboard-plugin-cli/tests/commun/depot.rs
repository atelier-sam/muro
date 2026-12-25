//! Un dépôt de plugin que le robot accepte ; chaque attaque en change une chose.
use std::os::unix::ffi::OsStrExt as _;
use std::path::{Path, PathBuf};

use dashboard_plugin_cli::robot::DEPOT_DU_KIT;
use serde_json::{Value, json};

use super::{Jetable, lancer, texte};

/// Le commit de l'étiquette `v1.2.0` du kit, celui d'un fork, et celui du plugin.
pub const KIT: &str = "1111111111111111111111111111111111111111";
pub const FORK: &str = "2222222222222222222222222222222222222222";
pub const PLUGIN: &str = "3333333333333333333333333333333333333333";
pub const OBJET: &str = "4444444444444444444444444444444444444444";

pub const CARGO: &str = r#"[package]
name = "mon-plugin"
version = "1.0.0"
edition = "2024"

[lib]
crate-type = ["cdylib", "rlib"]

[dependencies]
dashboard-plugin-pdk = { git = "https://github.com/atelier-sam/muro", tag = "v1.2.0" }
quick-xml = { version = "=0.42.0", default-features = false }

[workspace]

[profile.release]
lto = true
"#;

pub fn verrou(commit: &str) -> String {
    format!(
        r#"version = 4

[[package]]
name = "dashboard-plugin-pdk"
version = "0.1.0"
source = "git+{DEPOT_DU_KIT}?tag=v1.2.0#{commit}"
dependencies = ["quick-xml"]

[[package]]
name = "mon-plugin"
version = "1.0.0"

[[package]]
name = "quick-xml"
version = "0.42.0"
source = "registry+https://github.com/rust-lang/crates.io-index"
checksum = "{}"
"#,
        "a".repeat(64)
    )
}

/// Ce que git dirait d'un dépôt dont chaque fichier est celui du commit : `ls-tree -r -z`, puis `hash-object`. L'outil ne calcule
/// aucune empreinte, il compare : une seule, la même partout, suffit. Les vraies sorties de git sont dans `robot_machine.rs`.
pub fn arbre(depot: &Path) -> (Vec<u8>, String) {
    let (mut a, mut e) = (Vec::new(), String::new());
    let mut a_lire = vec![PathBuf::new()];
    while let Some(d) = a_lire.pop() {
        for entree in std::fs::read_dir(depot.join(&d)).unwrap() {
            let entree = entree.unwrap();
            let chemin = d.join(entree.file_name());
            let genre = entree.file_type().unwrap();
            if chemin == Path::new(".git") {
                continue;
            } else if genre.is_dir() {
                a_lire.push(chemin);
                continue;
            }
            let mode = if genre.is_symlink() { "120000" } else { "100644" };
            a.extend_from_slice(format!("{mode} blob {OBJET}\t").as_bytes());
            a.extend_from_slice(chemin.as_os_str().as_bytes());
            a.push(0);
            if !genre.is_symlink() {
                e.push_str(&format!("{OBJET}\n"));
            }
        }
    }
    (a, e)
}

/// Un dépôt que le robot accepte. Chaque attaque en change une chose.
pub struct Faux {
    pub j: Jetable,
    pub depot: PathBuf,
}

impl Faux {
    pub fn nouveau() -> Self {
        Self::dans(".")
    }

    /// Le plugin dans un sous-dossier du dépôt.
    pub fn dans(dossier: &str) -> Self {
        let j = Jetable::nouveau();
        let depot = j.sous("depot");
        let f = Self { j, depot };
        f.ecrire("LICENSE", "MIT");
        f.ecrire(".git/config", "[core]");
        let p = |nom: &str| format!("{dossier}/{nom}");
        f.ecrire(
            &p("plugin.json"),
            r#"{"schema":2,"id":"mon-plugin","nom":"Mon plugin","version":"1.0.0","composant":"stat","formes":["small"],"transport":{"type":"wasm","module":"plugin.wasm"}}"#,
        );
        f.ecrire(&p("Cargo.toml"), CARGO);
        f.ecrire(&p("Cargo.lock"), &verrou(KIT));
        f.ecrire(&p("src/lib.rs"), "");
        f.ecrire(
            &p("exemple.json"),
            r#"{"schema":1,"generated_at_epoch":1764660000,"status":"ok","donnees":{"valeur":"3","libelle":"Articles"}}"#,
        );
        f.ecrire(
            &p("publication.toml"),
            "type = \"carte\"\ncategorie = \"infos\"\n[nom]\nfr = \"Mon plugin\"\nen = \"Mon plugin\"\n[description]\nfr = \"Un nombre.\"\nen = \"A number.\"\n[mots_cles]\nfr = [\"un\", \"deux\", \"trois\"]\nen = [\"one\", \"two\", \"three\"]\n[nouveautes]\nfr = \"Première version.\"\nen = \"First version.\"\n",
        );
        f
    }

    pub fn ecrire(&self, nom: &str, contenu: &str) {
        let p = self.depot.join(nom);
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        std::fs::write(p, contenu).unwrap();
    }

    pub fn cargo(&self, de: &str, vers: &str) {
        assert!(CARGO.contains(de));
        self.ecrire("Cargo.toml", &CARGO.replace(de, vers));
    }

    pub fn juger(&self) -> (i32, Value) {
        let (a, e) = arbre(&self.depot);
        self.juger_sortie(&a, &e)
    }

    /// Juge avec ce que git a dit du commit et de ce qu'il a écrit.
    pub fn juger_sortie(&self, arbre: &[u8], empreintes: &str) -> (i32, Value) {
        let demande = self.j.fichier(
            "demande.json",
            &json!({"schema":1,"accepte":true,"depot":"https://github.com/a/b","version":"1.0.0","etiquette":"v1.0.0","commit":PLUGIN})
                .to_string(),
        );
        let kit = self.j.fichier(
            "kit",
            &format!("{OBJET}\trefs/tags/v1.2.0\n{KIT}\trefs/tags/v1.2.0^{{}}\n{FORK}\trefs/tags/v1.1.0\n"),
        );
        let a = self.j.chemin.join("arbre");
        std::fs::write(&a, arbre).unwrap();
        let e = self.j.fichier("empreintes", empreintes);
        let (code, out, err) = lancer(&[
            "catalogue",
            "depot",
            texte(&self.depot),
            "--demande",
            texte(&demande),
            "--kit",
            texte(&kit),
            "--arbre",
            texte(&a),
            "--empreintes",
            texte(&e),
        ]);
        (code, serde_json::from_str(&out).unwrap_or_else(|_| panic!("{code} {out} {err}")))
    }

    pub fn refuse(&self, code: &str, regle: Value, quoi: &str) {
        let (sortie, d) = self.juger();
        assert_eq!((sortie, &d["code"], &d["regle"]), (1, &json!(code), &regle), "{quoi} : {d}");
    }
}
