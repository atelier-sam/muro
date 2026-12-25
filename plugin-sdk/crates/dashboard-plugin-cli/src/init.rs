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

use rustix::fs::OFlags;

use crate::catalogue;
use crate::dit;
use crate::erreur::{ErreurCli, Resultat};
use crate::langue;
use crate::robot::DEPOT_DU_KIT;

/// D'où le plugin tire sa réponse, pour le modèle créé. (`http` demande un serveur : le SDK n'en crée pas.)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Modele {
    /// Un programme (`lire.sh`) que le Dashboard lance à chaque relecture.
    Exec,
    /// Un fichier (`reponse.json`) qu'un autre programme (`ecrire.sh`) tient à jour.
    Fichier,
    /// Un script Python (`plugin.py`) lancé à chaque relecture : ni Rust, ni shell. Manifeste court, clés anglaises.
    Python,
    /// Un fichier (`response.json`) qu'un script Python (`update.py`) tient à jour. Manifeste court, clés anglaises.
    FichierCourt,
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
    /// Le crate `dashboard-plugin-pdk` qu'un plugin `wasm` utilise ; absent, celui du SDK qui contient ce programme, sinon celui
    /// du dépôt public à l'étiquette de cette version.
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
      { "texte": "Deuxième ligne", "valeur": "1", "statut": "warn" },
      { "texte": "Troisième ligne", "valeur": "8" },
      { "texte": "Quatrième ligne", "valeur": "5" },
      { "texte": "Cinquième ligne", "valeur": "2" },
      { "texte": "Sixième ligne", "valeur": "4" }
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

/// Les données fictives des modèles courts, en clés anglaises. Du JSON sans booléen ni `null` : aussi un littéral Python.
fn donnees_courtes(c: Composant) -> String {
    match c {
        Composant::Stat => dit!(
            r#"{{"value": "42", "unit": "min", "label": "Exemple fictif", "detail": "Remplace ces données", "trend": "flat"}}"#,
            r#"{{"value": "42", "unit": "min", "label": "Sample data", "detail": "Replace this", "trend": "flat"}}"#
        ),
        Composant::Gauge => dit!(
            r#"{{"value": 62, "min": 0, "max": 100, "label": "Exemple fictif", "unit": "%", "text": "62 %"}}"#,
            r#"{{"value": 62, "min": 0, "max": 100, "label": "Sample data", "unit": "%", "text": "62%"}}"#
        ),
        Composant::Status => dit!(
            r#"{{"title": "Tout va bien", "message": "Exemple fictif : remplace ce texte."}}"#,
            r#"{{"title": "All good", "message": "Sample data: replace this text."}}"#
        ),
        Composant::Text => dit!(
            r#"{{"title": "Une note", "text": "Exemple fictif.\nRemplace ce texte par le tien."}}"#,
            r#"{{"title": "A note", "text": "Sample data.\nReplace this text with yours."}}"#
        ),
        Composant::List => dit!(
            r#"{{"title": "Une liste", "lines": [
        {{"text": "Première ligne", "value": "3", "status": "ok"}},
        {{"text": "Deuxième ligne", "value": "1", "status": "warn"}},
    ]}}"#,
            r#"{{"title": "A list", "lines": [
        {{"text": "First line", "value": "3", "status": "ok"}},
        {{"text": "Second line", "value": "1", "status": "warn"}},
    ]}}"#
        ),
    }
}

fn plugin_python(c: Composant) -> String {
    let (doc, remplace) = if langue::anglais() {
        ("Muro runs this file at each refresh and reads the JSON it prints. It has 10 seconds.", "Replace this sample with your own value.")
    } else {
        ("Muro lance ce fichier à chaque relecture et lit le JSON qu'il écrit. Il a 10 secondes.", "Remplace cet exemple par ta valeur.")
    };
    format!(
        "#!/usr/bin/python3\n\"\"\"{doc}\"\"\"\nimport json\n\n\ndef measure():\n    # {remplace}\n    return {}\n\n\n\
         print(json.dumps({{\"schema\": 1, \"status\": \"ok\", \"data\": measure()}}))\n",
        donnees_courtes(c)
    )
}

fn ecriture_python(c: Composant) -> String {
    let (doc, remplace) = if langue::anglais() {
        (
            "Writes response.json, which Muro reads. Run this file on a schedule (cron, a LaunchAgent): after three\n\
             refreshes without a new answer (15 minutes by default), Muro greys the card out.",
            "Replace this sample with your own value.",
        )
    } else {
        (
            "Écrit response.json, que Muro lit. Lance ce fichier régulièrement (cron, un LaunchAgent) : après trois\n\
             relectures sans nouvelle réponse (15 minutes par défaut), Muro grise la carte.",
            "Remplace cet exemple par ta valeur.",
        )
    };
    let ecriture = if langue::anglais() {
        "Written next to the file, then moved: Muro never reads half an answer."
    } else {
        "Écrit à côté puis déplacé : Muro ne lit jamais une moitié de réponse."
    };
    format!(
        "#!/usr/bin/python3\n\"\"\"{doc}\"\"\"\nimport json\nimport os\nimport time\n\n\ndef measure():\n    # {remplace}\n    \
         return {}\n\n\npath = os.path.join(os.path.dirname(os.path.abspath(__file__)), \"response.json\")\n\
         answer = {{\"schema\": 1, \"generated_at_epoch\": int(time.time()), \"status\": \"ok\", \"data\": measure()}}\n\
         # {ecriture}\nwith open(path + \".tmp\", \"w\") as f:\n    json.dump(answer, f)\nos.replace(path + \".tmp\", path)\n",
        donnees_courtes(c)
    )
}

/// La première réponse du modèle court à fichier : ce que `update.py` écrirait maintenant.
fn reponse_courte(c: Composant, epoch: u64) -> String {
    // La virgule finale d'une liste est du Python, pas du JSON.
    let donnees = donnees_courtes(c).replace("},\n    ]", "}\n    ]");
    format!("{{\n  \"schema\": 1,\n  \"generated_at_epoch\": {epoch},\n  \"status\": \"ok\",\n  \"data\": {donnees}\n}}\n")
}

/// Le manifeste court : cinq champs, en clés anglaises, dans l'ordre où on les lit. Les formes seulement si on les choisit.
fn manifeste_court(d: &DemandeInit, id: &str, nom: &str) -> String {
    let transport = if d.modele == Modele::Python {
        r#"{ "type": "exec", "argv": ["/usr/bin/python3", "{folder}/plugin.py"] }"#
    } else {
        r#"{ "type": "file", "path": "{folder}/response.json" }"#
    };
    let formes = if d.formes.is_empty() {
        String::new()
    } else {
        format!("  \"sizes\": {},\n", json!(d.formes.iter().map(|f| f.as_str()).collect::<Vec<_>>()))
    };
    format!(
        "{{\n  \"id\": {},\n  \"name\": {},\n  \"version\": \"0.1.0\",\n  \"component\": \"{}\",\n{formes}  \"transport\": {transport}\n}}\n",
        json!(id),
        json!(nom),
        d.composant.as_str()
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

/// L'étiquette publique de la version dont ce programme fait partie (`v1.2.0`), posée par le script qui construit l'app
/// distribuée ; absente d'un programme compilé à la main.
const ETIQUETTE: Option<&str> = option_env!("MURO_ETIQUETTE");

/// D'où un plugin neuf tire `dashboard-plugin-pdk`.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Kit {
    /// Un dossier de cette machine : pour travailler sur le kit. Un plugin publié n'y a pas droit.
    Dossier(PathBuf),
    /// Le dépôt public de Muro, à cette étiquette : ce que toute machine retrouve.
    Etiquette(String),
}

impl Kit {
    /// `--pdk`, sinon le SDK qui contient ce programme, sinon le dépôt public à l'étiquette de cette version.
    fn choisir(donne: Option<PathBuf>, voisin: Option<PathBuf>, etiquette: Option<&str>) -> Option<Self> {
        donne.or(voisin).map(Self::Dossier).or_else(|| {
            etiquette.filter(|e| !e.is_empty()).map(|e| Self::Etiquette(e.to_owned()))
        })
    }

    /// La ligne de `[dependencies]`.
    fn dependance(&self) -> String {
        match self {
            Self::Dossier(d) => format!("{{ path = {} }}", chaine_toml(&d.display().to_string())),
            Self::Etiquette(e) => format!("{{ git = {}, tag = {} }}", chaine_toml(DEPOT_DU_KIT), chaine_toml(e)),
        }
    }
}

/// Le nom du fichier de licence d'un plugin neuf.
const LICENCE: &str = "LICENSE";

/// La licence d'un plugin neuf : MIT, que l'auteur peut changer. La bibliothèque en demande une.
fn licence(nom: &str) -> String {
    format!(
        "MIT License

Copyright (c) the authors of {nom}

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the \"Software\"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED \"AS IS\", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"
    )
}

fn cargo_wasm(id: &str, kit: &Kit) -> String {
    format!(
        "[package]
name = {nom}
version = \"0.1.0\"
edition = \"2024\"
license = \"MIT\"
publish = false

# Un plugin wasm est une bibliothèque : `cdylib` pour le module, `rlib` pour ses tests natifs.
[lib]
crate-type = [\"cdylib\", \"rlib\"]

[dependencies]
dashboard-plugin-pdk = {pdk}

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
        pdk = kit.dependance()
    )
}

/// Le crate `dashboard-plugin-pdk` du SDK qui contient ce programme : cherché en remontant depuis l'exécutable
/// (`plugin-sdk/target/release/dashboard-plugin` → `plugin-sdk/crates/dashboard-plugin-pdk`). Aucun chemin n'est
/// écrit dans le programme lui-même.
fn pdk_du_sdk() -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?.canonicalize().ok()?;
    exe.ancestors().map(|a| a.join("crates/dashboard-plugin-pdk")).find(|p| p.join("Cargo.toml").is_file())
}

fn kit_du_plugin(d: &DemandeInit) -> Resultat<Kit> {
    let Some(kit) = Kit::choisir(d.pdk.clone(), pdk_du_sdk(), ETIQUETTE) else {
        return Err(ErreurCli::appel(
            dit!(
                "Le crate dashboard-plugin-pdk est introuvable à côté de ce programme : donne son dossier avec --pdk.",
                "The dashboard-plugin-pdk crate isn't next to this program: give its folder with --pdk."
            ),
        ));
    };
    let Kit::Dossier(pdk) = kit else { return Ok(kit) };
    let pdk = std::path::absolute(&pdk).map_err(|e| ErreurCli::lecture(&pdk, &e))?;
    if !pdk.join("Cargo.toml").is_file() {
        return Err(ErreurCli::appel(format!(
            "« {} » n'est pas le dossier du crate dashboard-plugin-pdk (pas de Cargo.toml).",
            pdk.display()
        )));
    }
    Ok(Kit::Dossier(pdk))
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
        Err(ErreurCli::appel(dit!(
            "« {id} » n'est pas un identifiant valable : minuscules, chiffres et tirets, 40 au plus, qui commence par une \
             lettre ou un chiffre. Donne le tien avec --id.",
            "\"{id}\" isn't a valid id: lowercase letters, digits and hyphens, 40 at most, starting with a letter or a \
             digit. Give yours with --id."
        )))
    }
}

/// Le manifeste écrit, en JSON lisible.
fn manifeste_json(d: &DemandeInit, id: &str, nom: &str, formes: &[Forme]) -> String {
    let transport = match d.modele {
        Modele::Exec | Modele::Python => json!({ "type": "exec", "argv": ["{dossier}/lire.sh"] }),
        Modele::Fichier | Modele::FichierCourt => json!({ "type": "file", "chemin": "{dossier}/reponse.json" }),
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

/// Le modèle de `publication.toml` : ce que la bibliothèque montre d'un plugin. Ses descriptions disent « À remplir » dans
/// les deux langues, et `catalogue verifier` les refuse tant qu'elles le disent.
fn publication(nom: &str) -> String {
    // Une chaîne JSON est aussi une chaîne TOML : un nom avec un guillemet ne casse pas le fichier.
    let nom = serde_json::Value::from(nom);
    let tete = dit!(
        "# Ce que la bibliothèque montre de ton plugin, si tu le proposes. Vérifie avec `{} catalogue verifier .`\n\
         # Sa carte y est dessinée avec la réponse de {} : garde des données d'exemple, jamais les tiennes.\n\
         # type : carte, ou source_musique pour un plugin qui remplit musique.source@1.\n\
         # categorie : maison, musique, infos, mac, travail ou autre.\n",
        "# What the library shows of your plugin, if you submit it. Check it with `{} catalogue verifier .`\n\
         # Its card is drawn there with the answer in {}: keep sample data in it, never your own.\n\
         # type: carte (a card), or source_musique for a plugin that provides music.source@1.\n\
         # categorie: maison (home), musique (music), infos (news), mac, travail (work) or autre (other).\n",
        langue::programme(),
        catalogue::EXEMPLE
    );
    let [fr, en] = catalogue::A_REMPLIR;
    format!(
        "{tete}type = \"carte\"\ncategorie = \"autre\"\n\n[nom] # 30\nfr = {nom}\nen = {nom}\n\n\
         [description] # 80\nfr = \"{fr} : ce que la carte montre, en une phrase.\"\n\
         en = \"{en}: what the card shows, in one sentence.\"\n\n\
         [mots_cles] # 3-6\nfr = [\"exemple\", \"modèle\", \"essai\"]\nen = [\"sample\", \"template\", \"test\"]\n\n\
         [nouveautes] # 120\nfr = \"Première version.\"\nen = \"First version.\"\n"
    )
}

fn ecrire_neuf(chemin: &Path, contenu: &str, mode: u32, forcer: bool) -> Resultat<()> {
    let mut options = OpenOptions::new();
    // Un lien symbolique à la place du fichier ferait écrire ailleurs que dans le dossier demandé.
    options.write(true).mode(mode).custom_flags(i32::try_from(OFlags::NOFOLLOW.bits()).unwrap_or(0));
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
    let manifeste = match d.modele {
        Modele::Python | Modele::FichierCourt => manifeste_court(d, &id, &nom),
        _ => manifeste_json(d, &id, &nom, &formes),
    };
    // Ce qu'on écrit doit être ce que le Dashboard accepte : on le relit avec le contrat avant de toucher au disque.
    Manifeste::depuis_json(manifeste.as_bytes()).map_err(|e| {
        ErreurCli::appel(dit!("Ce plugin ne serait pas valable : {}", "This plugin wouldn't be valid: {}", crate::lecture::phrase_refus(&e)))
    })?;

    let dossier = std::path::absolute(&d.dossier).map_err(|e| ErreurCli::lecture(&d.dossier, &e))?;
    if std::fs::symlink_metadata(&dossier).is_ok_and(|m| m.file_type().is_symlink()) {
        return Err(ErreurCli::appel(dit!(
            "« {} » est un lien symbolique : rien n'est écrit à travers lui.",
            "\"{}\" is a symbolic link: nothing is written through it.",
            dossier.display()
        )));
    }
    let epoch = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |t| t.as_secs());
    let mut fichiers: Vec<(PathBuf, String, u32)> = vec![(dossier.join("plugin.json"), manifeste, 0o644)];
    match d.modele {
        Modele::Exec => fichiers.push((dossier.join("lire.sh"), script_exec(d.composant), 0o755)),
        Modele::Fichier => fichiers.push((dossier.join("ecrire.sh"), script_fichier(d.composant), 0o755)),
        Modele::Python => fichiers.push((dossier.join("plugin.py"), plugin_python(d.composant), 0o755)),
        Modele::FichierCourt => {
            fichiers.push((dossier.join("update.py"), ecriture_python(d.composant), 0o755));
            fichiers.push((dossier.join("response.json"), reponse_courte(d.composant, epoch), 0o644));
        }
        Modele::Wasm => {
            let kit = kit_du_plugin(d)?;
            fichiers.push((dossier.join("Cargo.toml"), cargo_wasm(&id, &kit), 0o644));
            // Une licence déjà là (un dépôt créé sur GitHub en a souvent une) est un choix de l'auteur : jamais remplacée.
            if !dossier.join(LICENCE).exists() {
                fichiers.push((dossier.join(LICENCE), licence(&nom), 0o644));
            }
            fichiers.push((dossier.join("src/lib.rs"), source_wasm(d.composant, &nom), 0o644));
            fichiers.push((dossier.join(".gitignore"), format!("/target\n/{MODULE_WASM}\n"), 0o644));
            // Seul un plugin wasm se publie : les autres modèles n'ont pas de présentation à préparer.
            fichiers.push((dossier.join(catalogue::PUBLICATION), publication(&nom), 0o644));
            fichiers.push((dossier.join(catalogue::EXEMPLE), corps_de_reponse(d.composant, &epoch.to_string()) + "\n", 0o644));
        }
    }
    if d.modele == Modele::Fichier {
        fichiers.push((dossier.join("reponse.json"), corps_de_reponse(d.composant, &epoch.to_string()) + "\n", 0o644));
    }
    if !d.forcer
        && let Some((existant, _, _)) = fichiers.iter().find(|(c, _, _)| c.exists())
    {
        return Err(ErreurCli::appel(dit!(
            "« {} » existe déjà : rien n'a été écrit. --forcer l'écrase.",
            "\"{}\" already exists: nothing was written. --force (or `overwrite`) overwrites it.",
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn le_kit_vient_du_dossier_donne_puis_du_voisin_puis_du_depot_public() {
        let (donne, voisin) = (Some(PathBuf::from("/donne")), Some(PathBuf::from("/voisin")));
        let choisi = |d: &Option<PathBuf>, v: &Option<PathBuf>, e| Kit::choisir(d.clone(), v.clone(), e);
        assert_eq!(choisi(&donne, &voisin, Some("v1.2.0")), Some(Kit::Dossier("/donne".into())));
        assert_eq!(choisi(&None, &voisin, Some("v1.2.0")), Some(Kit::Dossier("/voisin".into())));
        let public = choisi(&None, &None, Some("v1.2.0"));
        assert_eq!(public, Some(Kit::Etiquette("v1.2.0".to_owned())));
        assert_eq!(choisi(&None, &None, None), None, "ni voisin ni étiquette : l'erreur d'avant");
        assert_eq!(choisi(&None, &None, Some("")), None);
        assert_eq!(
            public.map(|k| k.dependance()).unwrap_or_default(),
            r#"{ git = "https://github.com/atelier-sam/muro", tag = "v1.2.0" }"#
        );
    }
}
