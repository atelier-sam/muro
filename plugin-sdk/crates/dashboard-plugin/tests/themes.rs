//! Le thème lu par les VECTEURS D'OR : `plugin-sdk/vecteurs/themes.json`, le même fichier que lit l'hôte
//! (`Tests/MonitorEngineTests/ThemeJetonsTests.swift`). Une règle de thème (couleur, police embarquée, contraste)
//! ne peut pas dériver d'un côté sans qu'un test rougisse de l'autre.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

use std::collections::BTreeSet;
use std::path::PathBuf;

use dashboard_plugin::theme::{self, ErreurTheme, Jeton, Mode, POLICES, REGLES};
use serde_json::Value;

fn racine_sdk() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn cas() -> Vec<Value> {
    let brut = std::fs::read(racine_sdk().join("vecteurs/themes.json")).expect("vecteurs/themes.json illisible");
    let racine: Value = serde_json::from_slice(&brut).expect("vecteurs : JSON invalide");
    racine["cas"].as_array().expect("vecteurs : pas de « cas »").clone()
}

fn base(nom: &str) -> Value {
    let brut = std::fs::read(racine_sdk().join(format!("exemples/themes/{nom}.theme.json"))).expect("thème d'exemple");
    serde_json::from_slice(&brut).expect("thème d'exemple : JSON invalide")
}

/// Pose (`valeur`) ou retire (`supprime`) ce que désigne `chemin` : des clés d'objet et des rangs de liste.
fn modifier(racine: &mut Value, m: &Value) {
    let chemin = m["chemin"].as_array().expect("chemin");
    let (dernier, parents) = chemin.split_last().expect("chemin vide");
    let mut courant = racine;
    for etape in parents {
        courant = match etape {
            Value::String(k) => courant.get_mut(k.as_str()).expect("chemin : clé absente"),
            Value::Number(n) => courant.get_mut(n.as_u64().expect("rang") as usize).expect("chemin : rang absent"),
            _ => panic!("chemin : étape illisible"),
        };
    }
    let supprime = m.get("supprime").and_then(Value::as_bool) == Some(true);
    match dernier {
        Value::String(k) if supprime => {
            courant.as_object_mut().expect("objet").remove(k.as_str()).expect("clé à retirer");
        }
        Value::String(k) => {
            courant.as_object_mut().expect("objet").insert(k.clone(), m["valeur"].clone());
        }
        Value::Number(n) => {
            *courant.get_mut(n.as_u64().expect("rang") as usize).expect("rang") = m["valeur"].clone();
        }
        _ => panic!("chemin : dernière étape illisible"),
    }
}

fn hex(s: &str) -> Vec<u8> {
    (0..s.len()).step_by(2).map(|k| u8::from_str_radix(&s[k..k + 2], 16).expect("hex")).collect()
}

/// Les octets que la personne aurait déposés dans le dossier des thèmes.
fn octets(c: &Value) -> Vec<u8> {
    if let Some(h) = c.get("hex").and_then(Value::as_str) {
        return hex(h);
    }
    if let Some(t) = c.get("texte").and_then(Value::as_str) {
        return t.as_bytes().to_vec();
    }
    let mut arbre = base(c["base"].as_str().expect("base"));
    for m in c.get("modifs").and_then(Value::as_array).into_iter().flatten() {
        modifier(&mut arbre, m);
    }
    let mut sortie = serde_json::to_vec(&arbre).expect("sérialiser");
    if let Some(n) = c.get("espaces").and_then(Value::as_u64) {
        sortie.extend(std::iter::repeat_n(b' ', n as usize));
    }
    sortie
}

fn mode(nom: &str) -> Mode {
    Mode::TOUS.into_iter().find(|m| m.nom() == nom).expect("mode")
}

fn jeton(nom: &str) -> Jeton {
    Jeton::TOUS.into_iter().find(|j| j.nom() == nom).expect("jeton")
}

#[test]
fn themes_tiennent_tous_les_vecteurs() {
    let tous = cas();
    assert!(tous.len() >= 60, "le fichier de vecteurs a fondu : {} cas", tous.len());
    for c in &tous {
        let nom = c["nom"].as_str().unwrap_or("?");
        let attendu = &c["attendu"];
        let lu = theme::lire(&octets(c));
        if attendu["ok"] == Value::Bool(true) {
            let t = lu.unwrap_or_else(|e| panic!("« {nom} » devait passer : {e}"));
            assert_eq!(Some(t.nom.as_str()), attendu["nom"].as_str(), "« {nom} » : nom");
            assert_eq!(Some(t.titres.as_str()), attendu["titres"].as_str(), "« {nom} » : titres");
            assert_eq!(Some(t.corps.as_str()), attendu["corps"].as_str(), "« {nom} » : corps");
            // La version de CE thème (V1.9) : quand le vecteur la dit, texte exact ; `null` = « non versionné ».
            if let Some(v) = attendu.get("version") {
                assert_eq!(t.version.as_deref(), v.as_str(), "« {nom} » : version");
            }
            // La chorégraphie retenue (tâche #73) : quand le vecteur la dit, les effets retenus, moment par moment.
            if let Some(dit) = attendu.get("choregraphie").and_then(Value::as_object) {
                let lus: Vec<(&str, &str)> = t.choregraphie.effets.iter().map(|(m, e)| (m.nom(), e.nom())).collect();
                let mut attendus: Vec<(&str, &str)> =
                    dit.iter().map(|(m, e)| (m.as_str(), e.as_str().unwrap_or("?"))).collect();
                attendus.sort_by_key(|(m, _)| dashboard_plugin::choregraphie::Moment::depuis(m));
                assert_eq!(lus, attendus, "« {nom} » : chorégraphie");
            }
            for (cle, h) in attendu["hex"].as_object().expect("hex") {
                let (m, j) = cle.split_once('.').expect("mode.jeton");
                assert_eq!(Some(t.couleurs(mode(m)).get(jeton(j)).hex().as_str()), h.as_str(), "« {nom} » : {cle}");
            }
        } else {
            let e = lu.expect_err(&format!("« {nom} » devait être refusé"));
            assert_eq!(Some(e.code()), attendu["code"].as_str(), "« {nom} » : code ({e})");
            if let Some(phrase) = attendu["phrase"].as_str() {
                assert_eq!(e.phrase(), phrase, "« {nom} » : phrase");
            }
        }
    }
}

#[test]
fn chaque_code_de_refus_d_un_theme_a_un_vecteur() {
    let vus: BTreeSet<String> = cas().iter().filter_map(|c| c["attendu"]["code"].as_str().map(str::to_owned)).collect();
    for code in ErreurTheme::CODES {
        assert!(vus.contains(code), "aucun vecteur d'or ne refuse avec « {code} »");
    }
    assert_eq!(vus.len(), ErreurTheme::CODES.len(), "un vecteur dit un code que le SDK ne connaît pas : {vus:?}");
}

#[test]
fn chaque_regle_de_contraste_a_son_vecteur_de_part_et_d_autre_du_plancher() {
    let tous = cas();
    for (j, sur, requis) in REGLES {
        let fragment = format!("« {} » sur « {} »", j.nom(), sur.nom());
        let refuse = tous.iter().any(|c| c["attendu"]["phrase"].as_str().is_some_and(|p| p.contains(&fragment)));
        assert!(refuse, "aucun vecteur ne refuse {fragment} (plancher {requis})");
    }
    // Les deux modes sont jugés : un refus en clair et un en sombre.
    for m in Mode::TOUS {
        let fragment = format!(" en {} ; il en faut", m.nom());
        assert!(
            tous.iter().any(|c| c["attendu"]["phrase"].as_str().is_some_and(|p| p.contains(&fragment))),
            "aucun vecteur de contraste en {}",
            m.nom()
        );
    }
}

#[test]
fn les_themes_d_exemple_passent_et_l_atelier_est_celui_du_mur() {
    for nom in ["atelier", "ardoise"] {
        let brut = std::fs::read(racine_sdk().join(format!("exemples/themes/{nom}.theme.json"))).expect("exemple");
        let t = theme::lire(&brut).unwrap_or_else(|e| panic!("l'exemple « {nom} » est refusé : {e}"));
        for p in [&t.titres, &t.corps] {
            assert!(POLICES.contains(&p.as_str()), "« {nom} » : police {p} hors liste");
        }
    }
    // L'Atelier est le thème par défaut : ses couleurs sont celles que le mur peignait avant les thèmes.
    let brut = std::fs::read(racine_sdk().join("exemples/themes/atelier.theme.json")).expect("atelier");
    let t = theme::lire(&brut).expect("atelier");
    let attendu = [
        ("fond", "#F6F1EA", "#14110D"),
        ("surface", "#FFFDFA", "#1E1914"),
        ("surface-profonde", "#ECE3D7", "#2A231B"),
        ("texte", "#26201A", "#F3EDE4"),
        ("texte-secondaire", "#6B6460", "#B3A895"),
        ("texte-tertiaire", "#A39A8E", "#7D7163"),
        ("accent", "#D84D2B", "#E86A47"),
        ("succes", "#5C7A4F", "#8BA06A"),
        ("alerte", "#C08A2E", "#D6A93F"),
        ("danger", "#B3392A", "#E5604F"),
        ("trait", "#26201A1F", "#F3EDE41F"),
        ("ombre", "#000000", "#000000"),
    ];
    for (j, clair, sombre) in attendu {
        assert_eq!(t.clair.get(jeton(j)).hex(), clair, "clair.{j}");
        assert_eq!(t.sombre.get(jeton(j)).hex(), sombre, "sombre.{j}");
    }
    assert_eq!((t.titres.as_str(), t.corps.as_str()), ("Inter", "Inter"));
}

#[test]
fn un_contraste_est_tronque_jamais_arrondi() {
    // 4,478 sous 4,5 se dit « 4,4 » : arrondi, il dirait « 4,5 » sous un plancher de 4,5.
    assert_eq!(theme::ratio_en_texte(4.478), "4,4");
    assert_eq!(theme::ratio_en_texte(4.5), "4,5");
    assert_eq!(theme::ratio_en_texte(3.0), "3,0");
    assert_eq!(theme::ratio_en_texte(21.0), "21,0");
    assert_eq!(theme::ratio_en_texte(1.0), "1,0");
}

#[test]
fn noir_sur_blanc_fait_vingt_et_un() {
    let noir = theme::Couleur { r: 0, g: 0, b: 0, a: 255 };
    let blanc = theme::Couleur { r: 255, g: 255, b: 255, a: 255 };
    assert!((theme::contraste(noir, blanc) - 21.0).abs() < 1e-9);
    assert!((theme::contraste(blanc, noir) - 21.0).abs() < 1e-9);
    assert!((theme::contraste(blanc, blanc) - 1.0).abs() < 1e-12);
}
