//! Les clés anglaises du contrat, par les vecteurs que lit aussi l'hôte (`EquivalencesPluginTests.swift`) : la table est la
//! même des deux côtés, et un document anglais donne le même arbre que son jumeau français.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

use dashboard_plugin::equivalences::TABLE;
use dashboard_plugin::{Composant, ErreurContrat, Manifeste, Reponse};
use serde_json::Value;

fn vecteurs() -> Value {
    let chemin = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../vecteurs/equivalences.json");
    serde_json::from_slice(&std::fs::read(chemin).unwrap()).unwrap()
}

fn lire(c: &Value, document: &Value) -> Result<Value, ErreurContrat> {
    let octets = serde_json::to_vec(document).unwrap();
    if c["document"] == "manifeste" {
        return Manifeste::depuis_json(&octets).map(|m| m.normalise());
    }
    match c.get("manifeste") {
        Some(m) => {
            let m = Manifeste::depuis_json(&serde_json::to_vec(m).unwrap()).unwrap();
            Reponse::depuis_plugin(&octets, &m, c["lue_a"].as_i64().unwrap()).map(|r| r.normalise())
        }
        None => Reponse::depuis_json(&octets, Composant::depuis_str(c["composant"].as_str().unwrap()).unwrap())
            .map(|r| r.normalise()),
    }
}

#[test]
fn la_table_est_celle_des_vecteurs() {
    let v = vecteurs();
    let lignes: Vec<&str> = v["table"].as_array().unwrap().iter().map(|l| l.as_str().unwrap()).collect();
    assert_eq!(TABLE.lines().collect::<Vec<_>>(), lignes);
}

#[test]
fn les_documents_anglais_se_lisent_comme_leurs_jumeaux_francais() {
    let v = vecteurs();
    let cas = v["cas"].as_array().unwrap();
    assert!(cas.len() >= 80, "le fichier de vecteurs a perdu des cas");
    for c in cas {
        let nom = c["nom"].as_str().unwrap();
        let lu = lire(c, &c["entree"]);
        let attendu = &c["attendu"];
        if let Some(code) = attendu["erreur"].as_str() {
            assert_eq!(lu.map_err(|e| e.code.as_str()), Err(code), "{nom}");
            continue;
        }
        let voulu = match attendu.get("comme") {
            Some(fr) => lire(c, fr).unwrap_or_else(|e| panic!("{nom} : le jumeau français est refusé : {e}")),
            None => attendu["ok"].clone(),
        };
        let lu = lu.unwrap_or_else(|e| panic!("{nom} : refusé : {e} [{}]", e.code.as_str()));
        assert!(egaux(&lu, &voulu), "{nom}\n lu    {lu}\n voulu {voulu}");
    }
}

/// Nombres comparés en VALEUR (`62` et `62.0`), comme les autres vecteurs.
fn egaux(a: &Value, b: &Value) -> bool {
    match (a, b) {
        (Value::Number(x), Value::Number(y)) => x.as_f64() == y.as_f64(),
        (Value::Object(x), Value::Object(y)) => {
            x.len() == y.len() && x.iter().all(|(k, v)| y.get(k).is_some_and(|w| egaux(v, w)))
        }
        (Value::Array(x), Value::Array(y)) => x.len() == y.len() && x.iter().zip(y).all(|(v, w)| egaux(v, w)),
        _ => a == b,
    }
}

#[test]
fn un_refus_se_dit_en_anglais_avec_la_cle_anglaise() {
    let r = Reponse::depuis_json(br#"{"schema":1,"generated_at_epoch":1,"status":"ok","data":{}}"#, Composant::Stat);
    assert_eq!(r.unwrap_err().phrase_anglaise(), "\"data\" doesn't match the component (value).");
}
