//! Plugin invité du banc § 2.0. Un « rendu type » : la config porte un JSON de données (comme la réponse d'un
//! Home Assistant ou d'un flux), le plugin la lit, trie et formate la réponse du contrat. `boucle` ajoute du calcul pur
//! (borne la vitesse de l'interpréteur contre le code natif ; 0 pour un rendu ordinaire).
#![allow(missing_docs)]

use std::cmp::Ordering;

wit_bindgen::generate!({ path: "../wit", world: "essai" });

struct Essai;

impl Guest for Essai {
    fn rendre(config: String) -> Result<String, String> {
        let v: serde_json::Value = serde_json::from_str(&config).map_err(|e| e.to_string())?;
        let boucle = v.get("boucle").and_then(serde_json::Value::as_u64).unwrap_or(0);
        let mut x: u64 = 0x9E37_79B9_7F4A_7C15;
        for _ in 0..boucle {
            x = x.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        }
        let mut lignes: Vec<(String, f64)> = v
            .get("donnees")
            .and_then(serde_json::Value::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(|o| Some((o.get("nom")?.as_str()?.to_string(), o.get("valeur")?.as_f64()?)))
                    .collect()
            })
            .unwrap_or_default();
        lignes.sort_by(|a, b| b.1.partial_cmp(&a.1).unwrap_or(Ordering::Equal));
        journal(&format!("{} lignes lues", lignes.len()));
        let composants: Vec<serde_json::Value> = lignes
            .iter()
            .take(40)
            .map(|(nom, val)| serde_json::json!({ "type": "ligne", "texte": nom, "valeur": format!("{val:.1}") }))
            .collect();
        Ok(serde_json::json!({ "schema": 1, "composants": composants, "controle": x % 1000 }).to_string())
    }
}

export!(Essai);
