//! La chorégraphie de la musique lue par les VECTEURS D'OR : `plugin-sdk/vecteurs/choregraphies.json`, le même fichier que
//! lit l'hôte (`Tests/MonitorEngineTests/ChoregraphieMusiqueTests.swift`). Les effets retenus et les raisons, mot pour mot.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

use std::path::PathBuf;

use dashboard_plugin::choregraphie::{self, Effet, Moment, Source};
use serde_json::Value;

fn cas() -> Vec<Value> {
    let chemin = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../vecteurs/choregraphies.json");
    let brut = std::fs::read(chemin).expect("vecteurs/choregraphies.json illisible");
    let racine: Value = serde_json::from_slice(&brut).expect("vecteurs : JSON invalide");
    racine["cas"].as_array().expect("vecteurs : pas de « cas »").clone()
}

#[test]
fn choregraphies_tiennent_tous_les_vecteurs() {
    let tous = cas();
    assert!(tous.len() >= 12, "le fichier de vecteurs a fondu : {} cas", tous.len());
    for c in &tous {
        let nom = c["nom"].as_str().unwrap_or("?");
        let source = Source::depuis(c["source"].as_str().expect("source")).expect("source connue");
        let absente = c.get("absente").and_then(Value::as_bool) == Some(true);
        let brut = if absente { None } else { Some(c.get("entree").unwrap_or(&Value::Null)) };
        let lue = choregraphie::lire(brut, source);
        let attendu = &c["attendu"];
        let lus: Vec<(&str, &str)> = lue.effets.iter().map(|(m, e)| (m.nom(), e.nom())).collect();
        let mut attendus: Vec<(&str, &str)> = attendu["effets"]
            .as_object()
            .expect("effets")
            .iter()
            .map(|(m, e)| (m.as_str(), e.as_str().expect("effet")))
            .collect();
        attendus.sort_by_key(|(m, _)| Moment::depuis(m));
        assert_eq!(lus, attendus, "« {nom} » : effets");
        let raisons: Vec<&str> =
            attendu["raisons"].as_array().expect("raisons").iter().filter_map(Value::as_str).collect();
        assert_eq!(lue.raisons, raisons, "« {nom} » : raisons");
    }
}

#[test]
fn chaque_effet_sert_a_un_moment_et_les_noms_font_l_aller_retour() {
    for e in Effet::TOUS {
        assert_eq!(Effet::depuis(e.nom()), Some(e));
        assert!(Moment::TOUS.iter().any(|m| m.effets_permis().contains(&e)), "{} ne sert à rien", e.nom());
    }
    for m in Moment::TOUS {
        assert_eq!(Moment::depuis(m.nom()), Some(m));
    }
}
