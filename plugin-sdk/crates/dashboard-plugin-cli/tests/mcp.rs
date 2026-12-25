//! Le serveur MCP, message par message : les deux époques du protocole, les sept outils, et ce qu'il refuse de faire.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use commun::{Jetable, serie, texte};
use dashboard_plugin_cli::mcp::{Serveur, VERSION, servir};
use serde_json::{Value, json};

/// Joue une conversation : une réponse par demande, dans l'ordre.
fn parler(tmp: &Jetable, messages: &[Value]) -> Vec<Value> {
    let entree = messages.iter().map(|m| format!("{m}\n")).collect::<String>();
    brut(tmp, entree.as_bytes())
}

fn brut(tmp: &Jetable, entree: &[u8]) -> Vec<Value> {
    let mut sortie = Vec::new();
    let serveur = Serveur { plugins: Some(tmp.chemin.join("Muro/plugins")) };
    assert_eq!(servir(entree, &mut sortie, &serveur), 0, "la fin de l'entrée est une fin normale");
    String::from_utf8(sortie).unwrap().lines().map(|l| serde_json::from_str(l).unwrap()).collect()
}

fn demande(id: i64, methode: &str, mut params: Value) -> Value {
    params["_meta"] = json!({
        "io.modelcontextprotocol/protocolVersion": VERSION,
        "io.modelcontextprotocol/clientCapabilities": {}
    });
    json!({ "jsonrpc": "2.0", "id": id, "method": methode, "params": params })
}

fn outil(tmp: &Jetable, nom: &str, arguments: Value) -> (bool, String) {
    let r = parler(tmp, &[demande(1, "tools/call", json!({ "name": nom, "arguments": arguments }))]);
    let r = &r[0]["result"];
    (r["isError"].as_bool().unwrap(), r["content"][0]["text"].as_str().unwrap().to_owned())
}

#[test]
fn la_version_en_cours_se_parle_sans_poignee_de_main() {
    let tmp = Jetable::nouveau();
    let r = parler(&tmp, &[demande(1, "server/discover", json!({})), demande(2, "tools/list", json!({}))]);
    assert_eq!(r[0]["result"]["supportedVersions"][0], VERSION);
    assert_eq!(r[0]["result"]["resultType"], "complete");
    assert_eq!(r[0]["result"]["_meta"]["io.modelcontextprotocol/serverInfo"]["name"], "muro-plugins");
    let outils = r[1]["result"]["tools"].as_array().unwrap();
    let noms: Vec<&str> = outils.iter().map(|o| o["name"].as_str().unwrap()).collect();
    assert_eq!(
        noms,
        ["guide", "create_plugin", "validate_plugin", "run_plugin", "render_plugin", "install_plugin", "list_plugins"]
    );
    for o in outils {
        assert_eq!(o["inputSchema"]["type"], "object");
        // Chaque argument requis est décrit : un agent ne devine pas.
        for requis in o["inputSchema"]["required"].as_array().unwrap() {
            assert!(o["inputSchema"]["properties"][requis.as_str().unwrap()].is_object());
        }
    }
}

#[test]
fn les_versions_a_poignee_de_main_se_parlent_encore() {
    let tmp = Jetable::nouveau();
    let r = parler(&tmp, &[
        json!({"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"x","version":"1"}}}),
        json!({"jsonrpc":"2.0","method":"notifications/initialized"}),
        json!({"jsonrpc":"2.0","id":"a","method":"tools/list"}),
        json!({"jsonrpc":"2.0","id":2,"method":"ping"}),
        json!({"jsonrpc":"2.0","id":3,"method":"resources/list"}),
    ]);
    assert_eq!(r.len(), 4, "une notification n'a pas de réponse");
    assert_eq!(r[0]["result"]["protocolVersion"], "2025-06-18");
    assert_eq!(r[1]["id"], "a");
    assert_eq!(r[1]["result"]["tools"].as_array().unwrap().len(), 7);
    assert!(r[1]["result"].get("resultType").is_none(), "un client d'hier ne connaît pas ce champ");
    assert_eq!(r[2]["result"], json!({}));
    assert_eq!(r[3]["error"]["code"], -32601);
}

#[test]
fn les_demandes_mal_faites_ont_leur_code() {
    let tmp = Jetable::nouveau();
    let sans_meta = json!({"jsonrpc":"2.0","id":1,"method":"tools/list"});
    let mut autre = demande(2, "tools/list", json!({}));
    autre["params"]["_meta"]["io.modelcontextprotocol/protocolVersion"] = json!("1900-01-01");
    let mut sans_capacites = demande(3, "tools/list", json!({}));
    sans_capacites["params"]["_meta"].as_object_mut().unwrap().remove("io.modelcontextprotocol/clientCapabilities");
    let r = parler(&tmp, &[sans_meta, autre, sans_capacites, demande(4, "tools/call", json!({"name":"approve_plugin"}))]);
    let codes: Vec<i64> = r.iter().map(|m| m["error"]["code"].as_i64().unwrap()).collect();
    assert_eq!(codes, [-32602, -32022, -32602, -32602]);
    assert_eq!(r[1]["error"]["data"]["supported"][0], VERSION);
    let r = brut(&tmp, b"pas du json\n\n[1]\n");
    assert_eq!((r[0]["error"]["code"].as_i64(), r[1]["error"]["code"].as_i64()), (Some(-32700), Some(-32600)));
}

#[test]
fn un_agent_cree_verifie_lance_et_installe_un_plugin() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.chemin.join("free-space");
    let chemin = json!({ "path": texte(&d) });
    let (refus, t) = outil(&tmp, "create_plugin", json!({ "path": texte(&d), "name": "Free space", "component": "gauge" }));
    assert!(!refus, "{t}");
    assert!(t.contains("--- plugin.json") && t.contains("--- plugin.py") && t.contains("\"component\": \"gauge\""), "{t}");
    let (refus, t) = outil(&tmp, "validate_plugin", chemin.clone());
    assert!(!refus && t.ends_with("The manifest is valid."), "{t}");
    let (refus, t) = outil(&tmp, "run_plugin", chemin.clone());
    assert!(!refus && t.contains("Data        gauge: 62 between 0 and 100 (62%)") && t.contains("fresh"), "{t}");
    let (refus, t) = outil(&tmp, "install_plugin", chemin.clone());
    assert!(!refus && t.contains("It isn't approved"), "{t}");
    let (_, t) = outil(&tmp, "list_plugins", json!({}));
    assert!(t.contains("- free-space: Free space 0.1.0 (gauge, exec)"), "{t}");
    // Une seconde fois : l'agent doit le demander.
    let (refus, t) = outil(&tmp, "install_plugin", chemin);
    assert!(refus && t.contains("already installed"), "{t}");
    // Le dossier de Muro ne contient que les plugins : aucun registre d'approbation n'a été écrit.
    let muro: Vec<_> = std::fs::read_dir(tmp.chemin.join("Muro")).unwrap().map(|e| e.unwrap().file_name()).collect();
    assert_eq!(muro, ["plugins"]);
}

#[test]
fn un_refus_d_outil_dit_quoi_corriger() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let d = tmp.chemin.join("p");
    for (arguments, attendu) in [
        (json!({}), "\"path\" is required"),
        (json!({ "path": "p" }), "must be absolute"),
        (json!({ "path": format!("{}/a/../p", texte(&tmp.chemin)) }), "without \"..\""),
        (json!({ "path": texte(&d), "colour": "red" }), "Unknown argument \"colour\""),
        (json!({ "path": texte(&d), "component": "pie" }), "isn't a component"),
        (json!({ "path": texte(&d), "template": "rust" }), "python, file and shell"),
        (json!({ "path": texte(&d), "component": "list", "sizes": ["small"] }), "can't be drawn in this size"),
    ] {
        let (refus, t) = outil(&tmp, "create_plugin", arguments);
        assert!(refus && t.contains(attendu), "{attendu} : {t}");
    }
    assert!(!d.exists(), "un refus n'écrit rien");

    assert!(!outil(&tmp, "create_plugin", json!({ "path": texte(&d) })).0);
    let (refus, t) = outil(&tmp, "validate_plugin", json!({ "path": texte(&d), "response": {"schema":1,"status":"ok","data":{}} }));
    assert!(refus && t.contains("The manifest is valid.") && t.contains("(value)") && t.contains("[donnees_invalides]"), "{t}");
}

/// Un module wasm qui demande un jeton : `run` à la main le lit dans l'environnement, jamais le serveur MCP. La règle tient dans
/// `ArgsBoite.jetons` ; ici, l'outil dit au moins à l'agent qu'il ne lit aucun jeton.
#[test]
fn aucun_outil_n_approuve_ni_ne_lit_de_jeton() {
    let tmp = Jetable::nouveau();
    let r = parler(&tmp, &[demande(1, "tools/list", json!({}))]);
    let t = r[0]["result"]["tools"].to_string();
    assert!(t.contains("Secrets are never read") && t.contains("never approved here"), "{t}");
}
