//! `mcp` : un serveur MCP sur l'entrée et la sortie standard, pour qu'un agent écrive un plugin sans apprendre la ligne de
//! commande. Une ligne = un message JSON-RPC ; rien d'autre n'est jamais écrit sur la sortie.
//!
//! Écrit à la main, sans bibliothèque : sept outils et quatre méthodes ne valent pas un moteur asynchrone dans l'app. Deux
//! époques du protocole (<https://modelcontextprotocol.io/specification/2026-07-28/basic/versioning>) :
//!
//! - la version en cours, `2026-07-28`, sans poignée de main : chaque requête porte sa version dans `_meta` ;
//! - les précédentes, par `initialize`, que beaucoup d'agents parlent encore.
//!
//! Ce que le serveur ne fait JAMAIS : approuver un plugin (seule la personne le fait, dans l'app), lire un jeton (ni
//! trousseau, ni variable d'environnement), écrire ailleurs que dans le dossier demandé et le dossier des plugins. Les
//! fichiers d'un aperçu vivent dans un dossier temporaire à lui, retiré aussitôt.

use std::io::{BufRead, Read, Write};
use std::os::unix::fs::DirBuilderExt;
use std::path::{Component, Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use base64::Engine;
use dashboard_plugin::{Composant, Forme, Manifeste};
use serde_json::{Map, Value, json};

use crate::cli::{self, ArgsBoite, ArgsInit, ArgsInstall, ArgsRender, ArgsRun};
use crate::erreur::{ErreurCli, Resultat};
use crate::init::Modele;
use crate::langue::{self, Langue};
use crate::render::Theme;
use crate::{boite, installer, lecture};

/// La version en cours du protocole.
pub const VERSION: &str = "2026-07-28";
/// Les versions à poignée de main encore servies, la plus récente d'abord.
pub const VERSIONS_A_POIGNEE: [&str; 4] = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"];

/// Un message plus long que la plus grosse réponse d'un plugin et son enrobage est une erreur, pas une demande.
const LIGNE_MAX: u64 = 4 << 20;
/// Ce que `guide` rend : tout le contrat utile, en clés anglaises.
const GUIDE: &str = include_str!("guide.md");
const CONSIGNES: &str = "Write plugins for Muro, a wall display for macOS. Call `guide` first. Then create_plugin, edit \
    the files yourself, validate_plugin, run_plugin, render_plugin to see the card, and install_plugin. Installing \
    doesn't approve: the person approves the plugin in Muro, under Settings > Plugins.";

const SANS_METHODE: i64 = -32601;
const PARAMETRES_INVALIDES: i64 = -32602;
const VERSION_NON_SERVIE: i64 = -32022;

/// Où le serveur travaille.
#[derive(Debug, Clone)]
pub struct Serveur {
    /// Le dossier des plugins ; absent, celui de la personne (`HOME`).
    pub plugins: Option<PathBuf>,
}

impl Serveur {
    /// Le serveur de la personne qui le lance.
    #[must_use]
    pub const fn de_la_machine() -> Self {
        Self { plugins: None }
    }

    fn dossier_des_plugins(&self) -> Resultat<PathBuf> {
        self.plugins.clone().map_or_else(installer::dossier_des_plugins, Ok)
    }
}

/// Une erreur du protocole (la demande est mal faite), à ne pas confondre avec le refus d'un outil (`isError`).
struct ErreurProtocole {
    code: i64,
    message: String,
    donnees: Option<Value>,
}

impl ErreurProtocole {
    fn nouvelle(code: i64, message: impl Into<String>) -> Self {
        Self { code, message: message.into(), donnees: None }
    }
}

/// Sert les demandes jusqu'à la fin de l'entrée. Rend le code de sortie.
pub fn servir(mut entree: impl BufRead, sortie: &mut impl Write, serveur: &Serveur) -> i32 {
    langue::choisir(Langue::Anglais);
    let mut a_poignee = false;
    loop {
        let mut ligne = Vec::new();
        match entree.by_ref().take(LIGNE_MAX).read_until(b'\n', &mut ligne) {
            // Fin de l'entrée : l'agent a fini, c'est la façon normale de s'arrêter.
            Ok(0) => return 0,
            Ok(_) => {}
            Err(_) => return 2,
        }
        // Une ligne sans fin remplirait la mémoire ; la suite du flux n'aurait plus de sens.
        let trop_longue = ligne.len() as u64 >= LIGNE_MAX && ligne.last() != Some(&b'\n');
        if ligne.iter().all(u8::is_ascii_whitespace) {
            continue;
        }
        let reponse = if trop_longue {
            Some(erreur(&Value::Null, &ErreurProtocole::nouvelle(-32600, "Message too long")))
        } else {
            traiter(&ligne, &mut a_poignee, serveur)
        };
        if let Some(r) = reponse
            && (writeln!(sortie, "{r}").is_err() || sortie.flush().is_err())
        {
            return 2;
        }
        if trop_longue {
            return 2;
        }
    }
}

fn erreur(id: &Value, e: &ErreurProtocole) -> Value {
    let mut corps = json!({ "code": e.code, "message": e.message });
    if let (Some(d), Some(o)) = (&e.donnees, corps.as_object_mut()) {
        o.insert("data".to_owned(), d.clone());
    }
    json!({ "jsonrpc": "2.0", "id": id, "error": corps })
}

fn traiter(ligne: &[u8], a_poignee: &mut bool, serveur: &Serveur) -> Option<Value> {
    let Ok(message) = serde_json::from_slice::<Value>(ligne) else {
        return Some(erreur(&Value::Null, &ErreurProtocole::nouvelle(-32700, "Parse error")));
    };
    let methode = message.get("method").and_then(Value::as_str);
    let id = message.get("id");
    let (Some(methode), Some("2.0")) = (methode, message.get("jsonrpc").and_then(Value::as_str)) else {
        let id = id.filter(|i| i.is_string() || i.is_number()).unwrap_or(&Value::Null);
        return Some(erreur(id, &ErreurProtocole::nouvelle(-32600, "Invalid request")));
    };
    // Sans `id`, c'est une notification (`notifications/initialized`, `notifications/cancelled`) : jamais de réponse. Les
    // demandes sont servies une par une, chacune bornée en temps : il n'y a rien à interrompre.
    let id = id?;
    if !(id.is_string() || id.is_number()) {
        return Some(erreur(&Value::Null, &ErreurProtocole::nouvelle(-32600, "Invalid request: bad id")));
    }
    let vide = Map::new();
    let params = message.get("params").and_then(Value::as_object).unwrap_or(&vide);
    Some(match repondre(methode, params, a_poignee, serveur) {
        Ok(resultat) => json!({ "jsonrpc": "2.0", "id": id, "result": resultat }),
        Err(e) => erreur(id, &e),
    })
}

fn identite() -> Value {
    json!({ "name": "muro-plugins", "title": "Muro plugins", "version": env!("CARGO_PKG_VERSION") })
}

/// La demande porte-t-elle la version en cours (vrai), ou vient-elle après une poignée de main (faux) ?
fn epoque(params: &Map<String, Value>, a_poignee: bool) -> Result<bool, ErreurProtocole> {
    let meta = params.get("_meta").and_then(Value::as_object);
    let Some(version) = meta.and_then(|m| m.get("io.modelcontextprotocol/protocolVersion")) else {
        if a_poignee {
            return Ok(false);
        }
        return Err(ErreurProtocole::nouvelle(
            PARAMETRES_INVALIDES,
            format!(
                "Missing _meta \"io.modelcontextprotocol/protocolVersion\" (\"{VERSION}\"), or call \"initialize\" first ({})",
                VERSIONS_A_POIGNEE.join(", ")
            ),
        ));
    };
    if version != VERSION {
        let servies: Vec<&str> = std::iter::once(VERSION).chain(VERSIONS_A_POIGNEE).collect();
        return Err(ErreurProtocole {
            code: VERSION_NON_SERVIE,
            message: "Unsupported protocol version".to_owned(),
            donnees: Some(json!({ "supported": servies, "requested": version })),
        });
    }
    if !meta.and_then(|m| m.get("io.modelcontextprotocol/clientCapabilities")).is_some_and(Value::is_object) {
        return Err(ErreurProtocole::nouvelle(
            PARAMETRES_INVALIDES,
            "Missing _meta \"io.modelcontextprotocol/clientCapabilities\"",
        ));
    }
    Ok(true)
}

fn repondre(
    methode: &str,
    params: &Map<String, Value>,
    a_poignee: &mut bool,
    serveur: &Serveur,
) -> Result<Value, ErreurProtocole> {
    if methode == "initialize" {
        *a_poignee = true;
        let voulue = params.get("protocolVersion").and_then(Value::as_str).unwrap_or_default();
        let servie = VERSIONS_A_POIGNEE.into_iter().find(|v| *v == voulue).unwrap_or(VERSIONS_A_POIGNEE[0]);
        return Ok(json!({
            "protocolVersion": servie,
            "capabilities": { "tools": {} },
            "serverInfo": identite(),
            "instructions": CONSIGNES
        }));
    }
    let en_cours = epoque(params, *a_poignee)?;
    let mut resultat = match methode {
        "server/discover" if en_cours => json!({
            "supportedVersions": std::iter::once(VERSION).chain(VERSIONS_A_POIGNEE).collect::<Vec<_>>(),
            "capabilities": { "tools": {} },
            "instructions": CONSIGNES
        }),
        "ping" => json!({}),
        "tools/list" => json!({ "tools": outils() }),
        "tools/call" => appeler(params, serveur)?,
        _ => return Err(ErreurProtocole::nouvelle(SANS_METHODE, format!("Method not found: {methode}"))),
    };
    if en_cours && let Some(o) = resultat.as_object_mut() {
        o.insert("resultType".to_owned(), json!("complete"));
        o.insert("_meta".to_owned(), json!({ "io.modelcontextprotocol/serverInfo": identite() }));
        if methode != "tools/call" && methode != "ping" {
            // La liste ne change qu'avec le programme lui-même.
            o.insert("ttlMs".to_owned(), json!(3_600_000));
            o.insert("cacheScope".to_owned(), json!("public"));
        }
    }
    Ok(resultat)
}

// MARK: - Les outils

const NOMS: [&str; 7] =
    ["guide", "create_plugin", "validate_plugin", "run_plugin", "render_plugin", "install_plugin", "list_plugins"];

fn outils() -> Value {
    let chemin = json!({ "type": "string", "description": "Absolute path of the plugin's folder" });
    let composants = Composant::TOUS.map(Composant::as_str);
    let formes = Forme::TOUTES.map(Forme::as_str);
    let reponse = json!({
        "type": "object",
        "description": "An answer to use instead of running the plugin. Needed for http plugins: this server makes no request for them"
    });
    let reglages = json!({
        "type": "object",
        "additionalProperties": { "type": ["string", "number", "boolean"] },
        "description": "Values for the settings the manifest declares (wasm plugins only)"
    });
    let outil = |nom: &str, titre: &str, texte: &str, proprietes: Value, requis: &[&str], annotations: Value| {
        json!({
            "name": nom,
            "title": titre,
            "description": texte,
            "inputSchema": {
                "type": "object", "properties": proprietes, "required": requis, "additionalProperties": false
            },
            "annotations": annotations
        })
    };
    let lit = json!({ "readOnlyHint": true, "openWorldHint": false });
    // `run_plugin` et `render_plugin` lancent le programme de l'auteur : personne ne peut promettre ce qu'il fait.
    let lance = json!({ "readOnlyHint": false, "destructiveHint": true, "openWorldHint": true });
    let ecrit = json!({ "readOnlyHint": false, "destructiveHint": true, "openWorldHint": false });
    json!([
        outil(
            "guide",
            "Read the guide",
            "How to write a Muro plugin: manifest, answer, components, sizes, settings, secrets, commands. Read it before writing.",
            json!({}),
            &[],
            lit.clone()
        ),
        outil(
            "create_plugin",
            "Create a plugin",
            "Create a plugin that already works, with sample data, in the folder you name. Then edit its files.",
            json!({
                "path": { "type": "string", "description": "Absolute path of the folder to create. Its name becomes the id" },
                "id": { "type": "string", "description": "Lowercase letters, digits and hyphens, if the folder's name doesn't fit" },
                "name": { "type": "string", "description": "The name people see, 40 characters at most" },
                "component": { "type": "string", "enum": composants, "default": "stat" },
                "template": {
                    "type": "string", "enum": ["python", "file", "shell"], "default": "python",
                    "description": "python: a script Muro runs. file: a JSON file you keep up to date. shell: a script without Python"
                },
                "sizes": {
                    "type": "array", "items": { "type": "string", "enum": formes },
                    "description": "Preferred size first; by default, all the component's sizes"
                },
                "overwrite": { "type": "boolean", "default": false, "description": "Replace files that already exist" }
            }),
            &["path"],
            ecrit.clone()
        ),
        outil(
            "validate_plugin",
            "Check a plugin",
            "Check plugin.json, and an answer if you give one, with the app's own rules. Runs nothing.",
            json!({
                "path": chemin,
                "response": { "type": "object", "description": "An answer to check against the manifest" }
            }),
            &["path"],
            lit.clone()
        ),
        outil(
            "run_plugin",
            "Run a plugin",
            "Run the plugin once, the way Muro does, and say what Muro would understand. It runs the plugin's program on this \
             Mac. Secrets are never read: a request that needs one is refused.",
            json!({
                "path": chemin,
                "settings": reglages,
                "timeout_s": { "type": "integer", "minimum": 1, "maximum": 120, "default": 10 }
            }),
            &["path"],
            lance.clone()
        ),
        outil(
            "render_plugin",
            "See a plugin's card",
            "Draw the card with the installed app and return the PNG. Runs the plugin unless you give an answer.",
            json!({
                "path": chemin,
                "response": reponse,
                "size": { "type": "string", "enum": formes, "description": "By default, the first size in the manifest" },
                "theme": { "type": "string", "enum": ["light", "dark"], "default": "light" },
                "settings": reglages
            }),
            &["path"],
            lance
        ),
        outil(
            "install_plugin",
            "Install a plugin",
            "Check the plugin, then copy it to Muro's plugins folder. It is never approved here: the person reads what it \
             does and approves it in Muro, under Settings > Plugins.",
            json!({
                "path": chemin,
                "replace": { "type": "boolean", "default": false, "description": "Replace the installed version" }
            }),
            &["path"],
            ecrit
        ),
        outil(
            "list_plugins",
            "List installed plugins",
            "The plugins in Muro's plugins folder, with their version and any error. Doesn't say whether they are approved.",
            json!({}),
            &[],
            lit
        ),
    ])
}

/// Les arguments d'un appel : chaque lecture dit ce qui cloche, et un nom inconnu n'est jamais ignoré (l'agent croirait
/// son option servie).
struct Arguments<'a>(&'a Map<String, Value>);

impl Arguments<'_> {
    fn connus(&self, noms: &[&str]) -> Resultat<()> {
        match self.0.keys().find(|k| !noms.contains(&k.as_str())) {
            Some(k) => Err(ErreurCli::appel(format!("Unknown argument \"{k}\". Known: {}.", noms.join(", ")))),
            None => Ok(()),
        }
    }

    fn texte(&self, nom: &str) -> Resultat<Option<&str>> {
        match self.0.get(nom) {
            None | Some(Value::Null) => Ok(None),
            Some(v) => v.as_str().map(Some).ok_or_else(|| ErreurCli::appel(format!("\"{nom}\" must be a string."))),
        }
    }

    fn choix<T>(&self, nom: &str, lire: impl Fn(&str) -> Result<T, String>) -> Resultat<Option<T>> {
        self.texte(nom)?.map(|s| lire(s).map_err(|e| ErreurCli::appel(format!("\"{nom}\": {e}")))).transpose()
    }

    fn booleen(&self, nom: &str) -> Resultat<bool> {
        match self.0.get(nom) {
            None | Some(Value::Null) => Ok(false),
            Some(v) => v.as_bool().ok_or_else(|| ErreurCli::appel(format!("\"{nom}\" must be true or false."))),
        }
    }

    /// Le dossier du plugin. Absolu et sans `..` : le dossier courant du serveur est celui de l'agent qui l'a lancé, que
    /// personne ne voit, et un `..` ferait écrire ailleurs que là où le chemin en a l'air.
    fn dossier(&self) -> Resultat<PathBuf> {
        let brut = self.texte("path")?.ok_or_else(|| ErreurCli::appel("\"path\" is required."))?;
        let chemin = Path::new(brut);
        if !chemin.is_absolute() || chemin.components().any(|c| matches!(c, Component::ParentDir)) {
            return Err(ErreurCli::appel(format!("\"path\" must be absolute, without \"..\": \"{brut}\".")));
        }
        Ok(chemin.to_path_buf())
    }

    fn reponse(&self) -> Resultat<Option<Vec<u8>>> {
        match self.0.get("response") {
            None | Some(Value::Null) => Ok(None),
            Some(v @ Value::Object(_)) => Ok(Some(v.to_string().into_bytes())),
            // Beaucoup d'agents passent un objet JSON sous forme de texte.
            Some(Value::String(s)) => Ok(Some(s.clone().into_bytes())),
            Some(_) => Err(ErreurCli::appel("\"response\" must be a JSON object.")),
        }
    }

    fn boite(&self) -> Resultat<ArgsBoite> {
        let reglages = match self.0.get("settings") {
            None | Some(Value::Null) => Vec::new(),
            Some(Value::Object(o)) => o
                .iter()
                .map(|(k, v)| match v {
                    Value::String(s) => Ok(format!("{k}={s}")),
                    Value::Number(_) | Value::Bool(_) => Ok(format!("{k}={v}")),
                    _ => Err(ErreurCli::appel(format!("Setting \"{k}\" must be a string, a number or a boolean."))),
                })
                .collect::<Resultat<Vec<_>>>()?,
            Some(_) => return Err(ErreurCli::appel("\"settings\" must be an object.")),
        };
        Ok(ArgsBoite {
            reglages,
            exemplaire: boite::EXEMPLAIRE_PRINCIPAL.to_owned(),
            reponses: None,
            horloge: None,
            decalage: None,
            fuseau: None,
            jetons: false,
        })
    }
}

fn appeler(params: &Map<String, Value>, serveur: &Serveur) -> Result<Value, ErreurProtocole> {
    let nom = params.get("name").and_then(Value::as_str).unwrap_or_default();
    if !NOMS.contains(&nom) {
        return Err(ErreurProtocole::nouvelle(PARAMETRES_INVALIDES, format!("Unknown tool: {nom}")));
    }
    let vide = Map::new();
    let arguments = match params.get("arguments") {
        None | Some(Value::Null) => &vide,
        Some(Value::Object(o)) => o,
        Some(_) => return Err(ErreurProtocole::nouvelle(PARAMETRES_INVALIDES, "\"arguments\" must be an object")),
    };
    // Le rapport part même quand l'outil refuse : c'est lui qui montre à l'agent ce qui a été compris avant le refus.
    let mut rapport = Vec::new();
    let mut contenu = Vec::new();
    let issue = outil(nom, &Arguments(arguments), serveur, &mut rapport, &mut contenu);
    let mut texte = String::from_utf8_lossy(&rapport).trim_end().to_owned();
    if let Err(e) = &issue {
        if !texte.is_empty() {
            texte.push_str("\n\n");
        }
        texte.push_str("Error: ");
        texte.push_str(&e.message);
    }
    contenu.insert(0, json!({ "type": "text", "text": texte }));
    Ok(json!({ "content": contenu, "isError": issue.is_err() }))
}

fn outil(
    nom: &str,
    a: &Arguments<'_>,
    serveur: &Serveur,
    rapport: &mut Vec<u8>,
    contenu: &mut Vec<Value>,
) -> Resultat<()> {
    match nom {
        "create_plugin" => creer(a, rapport),
        "validate_plugin" => {
            a.connus(&["path", "response"])?;
            cli::valider(&a.dossier()?, Ok(a.reponse()?), None, rapport).map(drop)
        }
        "run_plugin" => {
            a.connus(&["path", "settings", "timeout_s"])?;
            let delai = match a.0.get("timeout_s") {
                None | Some(Value::Null) => 10,
                Some(v) => v
                    .as_u64()
                    .filter(|d| (1..=120).contains(d))
                    .ok_or_else(|| ErreurCli::appel("\"timeout_s\" must be an integer from 1 to 120."))?,
            };
            let args = ArgsRun { plugin: a.dossier()?, delai, brut: true, boite: a.boite()? };
            cli::commande_run(&args, rapport).map(drop)
        }
        "render_plugin" => {
            a.connus(&["path", "response", "size", "theme", "settings"])?;
            contenu.push(dessiner(a)?);
            ligne(rapport, "Card drawn by the app, as it would look on the wall.");
            Ok(())
        }
        "install_plugin" => {
            a.connus(&["path", "replace"])?;
            let args = ArgsInstall { plugin: a.dossier()?, forcer: a.booleen("replace")? };
            cli::installer_dans(&args, &serveur.dossier_des_plugins()?, rapport).map(drop)
        }
        "list_plugins" => {
            a.connus(&[])?;
            lister(&serveur.dossier_des_plugins()?, rapport)
        }
        _ => {
            a.connus(&[])?;
            ligne(rapport, GUIDE);
            Ok(())
        }
    }
}

fn ligne(rapport: &mut Vec<u8>, texte: &str) {
    rapport.extend_from_slice(texte.as_bytes());
    rapport.push(b'\n');
}

fn creer(a: &Arguments<'_>, rapport: &mut Vec<u8>) -> Resultat<()> {
    a.connus(&["path", "id", "name", "component", "template", "sizes", "overwrite"])?;
    let formes = match a.0.get("sizes") {
        None | Some(Value::Null) => Vec::new(),
        Some(Value::Array(l)) => l
            .iter()
            .map(|v| cli::lire_forme(v.as_str().unwrap_or_default()).map_err(ErreurCli::appel))
            .collect::<Resultat<Vec<_>>>()?,
        Some(_) => return Err(ErreurCli::appel("\"sizes\" must be a list.")),
    };
    let modele = a.choix("template", |s| match cli::lire_modele_court(s)? {
        // Le modèle Rust a besoin des sources du SDK, que l'app n'embarque pas.
        Modele::Wasm => Err("this server creates python, file and shell plugins".to_owned()),
        m => Ok(m),
    })?;
    let dossier = a.dossier()?;
    let args = ArgsInit {
        dossier: dossier.clone(),
        id: a.texte("id")?.map(str::to_owned),
        nom: a.texte("name")?.map(str::to_owned),
        composant: a.choix("component", cli::lire_composant)?.unwrap_or(Composant::Stat),
        formes,
        modele: Some(modele.unwrap_or(Modele::Python)),
        transport: Modele::Exec,
        pdk: None,
        forcer: a.booleen("overwrite")?,
    };
    cli::commande_init(&args, rapport)?;
    // Ce que l'agent va modifier : le lui montrer lui évite une lecture.
    for f in ["plugin.json", "plugin.py", "update.py", "lire.sh"] {
        if let Ok(texte) = std::fs::read_to_string(dossier.join(f)) {
            ligne(rapport, &format!("\n--- {f}\n{}", texte.trim_end()));
        }
    }
    Ok(())
}

/// Un dossier à nous seuls, qui disparaît avec lui : l'image y est écrite par l'app, puis relue.
struct DossierTemporaire(PathBuf);

impl DossierTemporaire {
    fn nouveau() -> Resultat<Self> {
        let nanos = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_nanos());
        let chemin = std::env::temp_dir().join(format!("muro-plugin-{}-{nanos}", std::process::id()));
        std::fs::DirBuilder::new().mode(0o700).create(&chemin).map_err(|e| ErreurCli::ecriture(&chemin, &e))?;
        Ok(Self(chemin))
    }
}

impl Drop for DossierTemporaire {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn dessiner(a: &Arguments<'_>) -> Resultat<Value> {
    let tmp = DossierTemporaire::nouveau()?;
    let args = ArgsRender {
        plugin: a.dossier()?,
        reponse: None,
        forme: a.choix("size", cli::lire_forme)?,
        theme: a.choix("theme", cli::lire_theme)?.unwrap_or(Theme::Clair),
        maintenant: None,
        sortie: Some(tmp.0.join("card.png")),
        hote: None,
        boite: a.boite()?,
    };
    let png = cli::dessiner(&args, Ok(a.reponse()?))?;
    let octets = std::fs::read(&png).map_err(|e| ErreurCli::lecture(&png, &e))?;
    Ok(json!({
        "type": "image",
        "data": base64::engine::general_purpose::STANDARD.encode(octets),
        "mimeType": "image/png"
    }))
}

/// Les plugins du dossier, comme l'app les découvre : un dossier visible, un `plugin.json`, un `id` égal au nom.
fn lister(racine: &Path, rapport: &mut Vec<u8>) -> Resultat<()> {
    let entrees = match std::fs::read_dir(racine) {
        Ok(e) => e,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
            ligne(rapport, &format!("No plugins: \"{}\" doesn't exist yet.", racine.display()));
            return Ok(());
        }
        Err(e) => return Err(ErreurCli::lecture(racine, &e)),
    };
    let mut noms: Vec<String> = entrees
        .flatten()
        .filter(|e| e.path().is_dir())
        .filter_map(|e| e.file_name().into_string().ok())
        .filter(|n| !n.starts_with('.'))
        .collect();
    noms.sort();
    ligne(rapport, &format!("{} plugin(s) in \"{}\"", noms.len(), racine.display()));
    for nom in noms {
        let lu = std::fs::read(racine.join(&nom).join("plugin.json"))
            .map_err(|e| format!("plugin.json can't be read: {e}"))
            .and_then(|o| Manifeste::depuis_json(&o).map_err(|e| lecture::phrase_refus(&e)));
        ligne(rapport, &match lu {
            Ok(m) if m.id != nom => format!("- {nom}: error, its manifest says \"id\": \"{}\"", m.id),
            Ok(m) => format!("- {nom}: {} {} ({}, {})", m.nom, m.version, m.composant.as_str(), m.transport.nom()),
            Err(e) => format!("- {nom}: error, {e}"),
        });
    }
    Ok(())
}
