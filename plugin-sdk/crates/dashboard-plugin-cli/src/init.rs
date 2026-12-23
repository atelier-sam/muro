//! `dashboard-plugin init` : un plugin qui marche dès la première seconde. Le dossier créé contient un manifeste
//! valide (relu par le contrat avant d'être écrit), un programme qui répond avec des données FICTIVES du composant
//! choisi, et la phrase qui dit quoi faire ensuite. Aucun fichier existant n'est jamais écrasé sans `--forcer`.

use std::fs::OpenOptions;
use std::io::Write;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};

use dashboard_plugin::manifeste::{Manifeste, id_valide};
use dashboard_plugin::{Composant, Forme};
use serde_json::json;

use crate::erreur::{ErreurCli, Resultat};

/// D'où le plugin tire sa réponse, pour le modèle créé. (`http` demande un serveur : le SDK n'en crée pas.)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Modele {
    /// Un programme (`lire.sh`) que le Dashboard lance à chaque relecture.
    Exec,
    /// Un fichier (`reponse.json`) qu'un autre programme (`ecrire.sh`) tient à jour.
    Fichier,
    /// Un module WebAssembly écrit en Rust (`src/lib.rs`), que la boîte du Dashboard rend (`dashboard-plugin build`).
    Wasm,
}

/// Ce qu'on crée.
#[derive(Debug, Clone)]
pub struct DemandeInit {
    /// Le dossier du plugin (créé s'il n'existe pas).
    pub dossier: PathBuf,
    /// L'identifiant ; absent, le nom du dossier.
    pub id: Option<String>,
    /// Le nom montré à la personne ; absent, tiré de l'identifiant.
    pub nom: Option<String>,
    /// Le composant.
    pub composant: Composant,
    /// Les formes déclarées, la préférée d'abord ; absentes, celles qui conviennent au composant.
    pub formes: Vec<Forme>,
    /// Le transport.
    pub modele: Modele,
    /// Le crate `dashboard-plugin-pdk` qu'un plugin `wasm` utilise ; absent, celui du SDK qui contient ce programme.
    pub pdk: Option<PathBuf>,
    /// Écraser les fichiers qui existent.
    pub forcer: bool,
}

/// Les formes d'un composant neuf : la petite d'abord quand elle tient, sinon la moyenne.
#[must_use]
pub fn formes_par_defaut(c: Composant) -> Vec<Forme> {
    match c {
        Composant::Stat | Composant::Gauge | Composant::Status => vec![Forme::Small, Forme::Medium],
        Composant::List => vec![Forme::Medium, Forme::Tall],
        Composant::Text => vec![Forme::Medium, Forme::Wide],
    }
}

/// Les données fictives d'un composant (le contenu de `donnees`). Sans `$`, ni apostrophe oblique, ni antislash
/// hors `\n` : le texte entre tel quel dans un document `<<EOF` du shell.
fn donnees_fictives(c: Composant) -> &'static str {
    match c {
        Composant::Stat => {
            r#"{ "valeur": "42", "unite": "min", "libelle": "Exemple fictif", "detail": "Remplace ces données", "tendance": "stable" }"#
        }
        Composant::Gauge => {
            r#"{ "valeur": 62, "min": 0, "max": 100, "libelle": "Exemple fictif", "unite": "%", "texte": "62 %" }"#
        }
        Composant::Status => r#"{ "titre": "Tout va bien", "message": "Exemple fictif : remplace ce texte." }"#,
        Composant::Text => r#"{ "titre": "Une note", "texte": "Exemple fictif.\nRemplace ce texte par le tien." }"#,
        Composant::List => {
            r#"{ "titre": "Une liste", "lignes": [
      { "texte": "Première ligne", "valeur": "3", "statut": "ok" },
      { "texte": "Deuxième ligne", "valeur": "1", "statut": "warn" }
    ] }"#
        }
    }
}

/// Le corps d'une réponse, avec `epoch` à la place de la date (un nombre, ou `$(date +%s)` dans un script).
#[must_use]
pub fn corps_de_reponse(c: Composant, epoch: &str) -> String {
    format!(
        "{{\n  \"schema\": 1,\n  \"generated_at_epoch\": {epoch},\n  \"status\": \"ok\",\n  \"donnees\": {}\n}}",
        donnees_fictives(c)
    )
}

fn script_exec(c: Composant) -> String {
    format!(
        "#!/bin/sh\n\
         # Le Dashboard lance ce programme à chaque relecture (voir `relecture_s` dans plugin.json), sans shell, sans\n\
         # entrée, avec un PATH réduit. Il écrit UNE réponse JSON sur la sortie standard, rien d'autre, en moins de 10 s.\n\
         # Remplace les données fictives par les tiennes ; la date (generated_at_epoch) doit rester celle de la mesure.\n\
         cat <<EOF\n{}\nEOF\n",
        corps_de_reponse(c, "$(date +%s)")
    )
}

fn script_fichier(c: Composant) -> String {
    format!(
        "#!/bin/sh\n\
         # Écrit reponse.json, que le Dashboard lit. À lancer toi-même ou par un LaunchAgent / cron : une réponse plus\n\
         # vieille que trois relectures (voir `relecture_s` dans plugin.json) rend le plugin muet, et il le dit.\n\
         # L'écriture est atomique (fichier voisin puis `mv`) : le Dashboard ne lit jamais un fichier à moitié écrit.\n\
         cd \"$(dirname \"$0\")\" || exit 1\n\
         cat > reponse.json.tmp <<EOF\n{}\nEOF\n\
         mv reponse.json.tmp reponse.json\n",
        corps_de_reponse(c, "$(date +%s)")
    )
}

/// Le module d'un plugin `wasm` neuf, dans son dossier (ce que `dashboard-plugin build` écrit).
pub const MODULE_WASM: &str = "plugin.wasm";

/// Les données fictives d'un composant, en Rust : les types du contrat, pour que l'auteur parte d'un code qui compile.
fn donnees_rust(c: Composant) -> &'static str {
    match c {
        Composant::Stat => {
            "Donnees::Stat(DonneesStat {
        valeur: \"42\".to_owned(),
        unite: Some(\"min\".to_owned()),
        libelle: Some(\"Exemple fictif\".to_owned()),
        detail: Some(\"Remplace ces données\".to_owned()),
        tendance: Some(Tendance::Stable),
    })"
        }
        Composant::Gauge => {
            "Donnees::Gauge(DonneesJauge {
        valeur: 62.0,
        min: 0.0,
        max: 100.0,
        libelle: Some(\"Exemple fictif\".to_owned()),
        unite: Some(\"%\".to_owned()),
        texte: Some(\"62 %\".to_owned()),
    })"
        }
        Composant::Status => {
            "Donnees::Status(DonneesEtat {
        titre: \"Tout va bien\".to_owned(),
        message: Some(\"Exemple fictif : remplace ce texte.\".to_owned()),
    })"
        }
        Composant::Text => {
            "Donnees::Text(DonneesTexte {
        titre: Some(\"Une note\".to_owned()),
        texte: \"Exemple fictif.\\nRemplace ce texte par le tien.\".to_owned(),
    })"
        }
        Composant::List => {
            "Donnees::List(DonneesListe {
        titre: Some(\"Une liste\".to_owned()),
        lignes: vec![
            Ligne { texte: \"Première ligne\".to_owned(), valeur: Some(\"3\".to_owned()), statut: Some(Statut::Ok), places: Vec::new() },
            Ligne { texte: \"Deuxième ligne\".to_owned(), valeur: Some(\"1\".to_owned()), statut: Some(Statut::Warn), places: Vec::new() },
        ],
    })"
        }
    }
}

fn source_wasm(c: Composant, nom: &str) -> String {
    format!(
        "//! {nom} : un plugin WebAssembly du Dashboard.
//!
//! `rendre` reçoit la configuration de l'exemplaire (ses réglages) et rend UNE réponse. Il tourne dans la boîte du
//! Dashboard : ni fichiers, ni réseau à lui, 2 s de calcul et 32 Mo au plus. Une lecture passe par `http::get`, que le
//! Dashboard fait pour lui, vers un site que plugin.json déclare (`hotes`) ou qu'un réglage de type adresse désigne :
//!
//!     let site = entree.site(\"serveur\")?;
//!     let etat: serde_json::Value = http::get(&format!(\"http://{{site}}/etat\"))?.reussie()?.json()?;
//!
//! Construire : `dashboard-plugin build .`   Essayer : `dashboard-plugin run .`

use dashboard_plugin_pdk::prelude::*;

fn rendre(_entree: &Entree) -> Result<Reponse, Erreur> {{
    // Données FICTIVES : remplace-les par ta mesure. `maintenant()` est l'heure du Mac, celle de la mesure.
    let donnees = {donnees};
    Ok(Reponse::nouvelle(maintenant(), Statut::Ok, donnees))
}}

dashboard_plugin_pdk::exporter!(rendre);
",
        donnees = donnees_rust(c)
    )
}

/// Une chaîne TOML entre guillemets (`\\` et `\"` échappés).
fn chaine_toml(s: &str) -> String {
    format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\""))
}

fn cargo_wasm(id: &str, pdk: &Path) -> String {
    format!(
        "[package]
name = {nom}
version = \"0.1.0\"
edition = \"2024\"
publish = false

# Un plugin wasm est une bibliothèque : `cdylib` pour le module, `rlib` pour ses tests natifs.
[lib]
crate-type = [\"cdylib\", \"rlib\"]

[dependencies]
dashboard-plugin-pdk = {{ path = {pdk} }}

# Seul : ce dossier n'appartient à aucun autre espace de travail.
[workspace]

# Un module plus petit se charge plus vite (16 Mo au plus).
[profile.release]
opt-level = \"s\"
lto = true
codegen-units = 1
strip = true
panic = \"abort\"
",
        nom = chaine_toml(id),
        pdk = chaine_toml(&pdk.display().to_string())
    )
}

/// Le crate `dashboard-plugin-pdk` du SDK qui contient ce programme : cherché en remontant depuis l'exécutable
/// (`plugin-sdk/target/release/dashboard-plugin` → `plugin-sdk/crates/dashboard-plugin-pdk`). Aucun chemin n'est
/// écrit dans le programme lui-même.
fn pdk_du_sdk() -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?.canonicalize().ok()?;
    exe.ancestors().map(|a| a.join("crates/dashboard-plugin-pdk")).find(|p| p.join("Cargo.toml").is_file())
}

fn chemin_du_pdk(d: &DemandeInit) -> Resultat<PathBuf> {
    let Some(pdk) = d.pdk.clone().or_else(pdk_du_sdk) else {
        return Err(ErreurCli::appel(
            "Le crate dashboard-plugin-pdk est introuvable à côté de ce programme : donne son dossier avec --pdk.",
        ));
    };
    let pdk = std::path::absolute(&pdk).map_err(|e| ErreurCli::lecture(&pdk, &e))?;
    if !pdk.join("Cargo.toml").is_file() {
        return Err(ErreurCli::appel(format!(
            "« {} » n'est pas le dossier du crate dashboard-plugin-pdk (pas de Cargo.toml).",
            pdk.display()
        )));
    }
    Ok(pdk)
}

/// Le nom montré, tiré de l'identifiant : `mon-capteur` devient `Mon capteur`.
#[must_use]
pub fn nom_depuis_id(id: &str) -> String {
    let mots = id.replace('-', " ");
    let mut it = mots.chars();
    it.next().map_or_else(String::new, |p| p.to_uppercase().chain(it).collect())
}

fn identifiant(d: &DemandeInit) -> Resultat<String> {
    let id = match &d.id {
        Some(id) => id.clone(),
        None => d.dossier.file_name().and_then(|n| n.to_str()).map(str::to_owned).unwrap_or_default(),
    };
    if id_valide(&id) {
        Ok(id)
    } else {
        Err(ErreurCli::appel(format!(
            "« {id} » n'est pas un identifiant valable : minuscules, chiffres et tirets, 40 au plus, qui commence par une \
             lettre ou un chiffre. Donne le tien avec --id."
        )))
    }
}

/// Le manifeste écrit, en JSON lisible.
fn manifeste_json(d: &DemandeInit, id: &str, nom: &str, formes: &[Forme]) -> String {
    let transport = match d.modele {
        Modele::Exec => json!({ "type": "exec", "argv": ["{dossier}/lire.sh"] }),
        Modele::Fichier => json!({ "type": "file", "chemin": "{dossier}/reponse.json" }),
        // Aucun site : le module calcule sans lire. L'auteur ajoute `hotes` (ou un réglage de type adresse) quand il lit.
        Modele::Wasm => json!({ "type": "wasm", "module": MODULE_WASM }),
    };
    // La boîte n'existe que dans le contrat v2.
    let schema = if d.modele == Modele::Wasm { 2 } else { 1 };
    let formes: Vec<&str> = formes.iter().map(|f| f.as_str()).collect();
    let valeur = json!({
        "schema": schema,
        "id": id,
        "nom": nom,
        "version": "0.1.0",
        "composant": d.composant.as_str(),
        "formes": formes,
        "transport": transport,
        "relecture_s": 60,
        "actions_autorisees": []
    });
    // Un arbre fait de chaînes et d'entiers : la sérialisation ne peut pas échouer.
    let mut texte = serde_json::to_string_pretty(&valeur).unwrap_or_default();
    texte.push('\n');
    texte
}

fn ecrire_neuf(chemin: &Path, contenu: &str, mode: u32, forcer: bool) -> Resultat<()> {
    let mut options = OpenOptions::new();
    options.write(true).mode(mode);
    if forcer {
        options.create(true).truncate(true);
    } else {
        options.create_new(true);
    }
    let mut f = options.open(chemin).map_err(|e| ErreurCli::ecriture(chemin, &e))?;
    f.write_all(contenu.as_bytes()).map_err(|e| ErreurCli::ecriture(chemin, &e))
}

/// Crée le plugin. Rend les fichiers écrits.
///
/// # Errors
/// L'identifiant ou les formes sont refusés par le contrat, un fichier existe déjà (sans `forcer`), ou le disque
/// refuse.
pub fn initialiser(d: &DemandeInit) -> Resultat<Vec<PathBuf>> {
    let id = identifiant(d)?;
    let nom = d.nom.clone().unwrap_or_else(|| nom_depuis_id(&id));
    let formes = if d.formes.is_empty() { formes_par_defaut(d.composant) } else { d.formes.clone() };
    let manifeste = manifeste_json(d, &id, &nom, &formes);
    // Ce qu'on écrit doit être ce que le Dashboard accepte : on le relit avec le contrat avant de toucher au disque.
    Manifeste::depuis_json(manifeste.as_bytes()).map_err(|e| {
        ErreurCli::appel(format!("Ce plugin ne serait pas valable : {}", crate::lecture::phrase_refus(&e)))
    })?;

    let dossier = std::path::absolute(&d.dossier).map_err(|e| ErreurCli::lecture(&d.dossier, &e))?;
    let mut fichiers: Vec<(PathBuf, String, u32)> = vec![(dossier.join("plugin.json"), manifeste, 0o644)];
    match d.modele {
        Modele::Exec => fichiers.push((dossier.join("lire.sh"), script_exec(d.composant), 0o755)),
        Modele::Fichier => fichiers.push((dossier.join("ecrire.sh"), script_fichier(d.composant), 0o755)),
        Modele::Wasm => {
            let pdk = chemin_du_pdk(d)?;
            fichiers.push((dossier.join("Cargo.toml"), cargo_wasm(&id, &pdk), 0o644));
            fichiers.push((dossier.join("src/lib.rs"), source_wasm(d.composant, &nom), 0o644));
            fichiers.push((dossier.join(".gitignore"), format!("/target\n/{MODULE_WASM}\n"), 0o644));
        }
    }
    if d.modele == Modele::Fichier {
        let maintenant =
            std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |t| t.as_secs()).to_string();
        fichiers.push((dossier.join("reponse.json"), corps_de_reponse(d.composant, &maintenant) + "\n", 0o644));
    }
    if !d.forcer
        && let Some((existant, _, _)) = fichiers.iter().find(|(c, _, _)| c.exists())
    {
        return Err(ErreurCli::appel(format!(
            "« {} » existe déjà : rien n'a été écrit. --forcer l'écrase.",
            existant.display()
        )));
    }
    std::fs::create_dir_all(&dossier).map_err(|e| ErreurCli::ecriture(&dossier, &e))?;
    if d.modele == Modele::Wasm {
        let src = dossier.join("src");
        std::fs::create_dir_all(&src).map_err(|e| ErreurCli::ecriture(&src, &e))?;
    }
    let mut ecrits = Vec::with_capacity(fichiers.len());
    for (chemin, contenu, mode) in fichiers {
        ecrire_neuf(&chemin, &contenu, mode, d.forcer)?;
        ecrits.push(chemin);
    }
    Ok(ecrits)
}
