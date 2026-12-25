//! Les schémas JSON commités (`plugin-sdk/schemas/`) sont ceux que les types produisent : si un type change sans
//! que le schéma soit régénéré, ce test rougit et dit comment le refaire.
//!
//! Régénérer : `REGENERER_SCHEMAS=1 cargo test -p dashboard-plugin --test schemas`.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

use std::path::PathBuf;

use dashboard_plugin::schema::{en_texte, schema_manifeste, schema_reponse};
use serde_json::Value;

fn fichier(nom: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../schemas").join(nom)
}

fn verifier(nom: &str, attendu: &Value) {
    let texte = en_texte(attendu);
    if std::env::var_os("REGENERER_SCHEMAS").is_some() {
        std::fs::write(fichier(nom), &texte).expect("écriture du schéma");
        return;
    }
    let commite = std::fs::read_to_string(fichier(nom)).unwrap_or_default();
    assert_eq!(
        commite, texte,
        "{nom} n'est plus celui des types : REGENERER_SCHEMAS=1 cargo test -p dashboard-plugin --test schemas"
    );
}

#[test]
fn le_schema_du_manifeste_est_a_jour() {
    verifier("plugin.schema.json", &schema_manifeste());
}

#[test]
fn le_schema_de_la_reponse_est_a_jour() {
    verifier("reponse.schema.json", &schema_reponse());
}

/// Un éditeur qui valide `plugin.json` contre le schéma ne doit pas souligner une clé anglaise que le contrat accepte.
#[test]
fn les_schemas_connaissent_aussi_les_cles_anglaises() {
    let m = schema_manifeste();
    for cle in ["lectures", "reads", "commandes", "commands", "reglages", "settings"] {
        assert!(m["properties"].get(cle).is_some(), "« {cle} » absent du schéma du manifeste");
    }
    let definitions = m["$defs"].as_object().expect("$defs");
    for (type_, francais, anglais) in [
        ("Commande", "domaines", "domains"),
        ("LectureDeclaree", "methode", "method"),
        ("LectureDeclaree", "corps", "body"),
    ] {
        let p = &definitions[type_]["properties"];
        assert!(p.get(francais).is_some() && p.get(anglais).is_some(), "{type_} : {francais} / {anglais}");
    }
    // Les deux écritures à la fois restent refusées, comme par le contrat (`cle_en_double`).
    assert!(m.to_string().contains("\"not\""), "deux noms du même champ devraient être refusés");
}

/// Le schéma dit ce que D7 a retiré : ni importance, ni composant `shortcuts`, et les cinq composants.
#[test]
fn les_schemas_ne_connaissent_ni_importance_ni_raccourcis() {
    for s in [schema_manifeste(), schema_reponse()] {
        let t = s.to_string();
        assert!(!t.contains("importance"), "importance a été retirée du contrat (D7)");
        assert!(!t.contains("shortcuts"), "les raccourcis ne sont plus un composant de plugin");
    }
    let m = schema_manifeste().to_string();
    for composant in ["stat", "list", "status", "gauge", "text"] {
        assert!(m.contains(&format!("\"{composant}\"")), "composant {composant} absent du schéma");
    }
}
