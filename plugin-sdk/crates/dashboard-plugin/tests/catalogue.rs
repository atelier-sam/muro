//! Le catalogue (PLAN §5, V5) : lecture de l'index, section du manifeste, capacités. Les VECTEURS D'OR
//! `vecteurs/catalogue.json` et `vecteurs/capacites.json` sont les mêmes que ceux de l'hôte Swift
//! (`CatalogueVecteursTests.swift`) : une règle ne vit que si les deux lecteurs la tiennent.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

use std::path::PathBuf;

use dashboard_plugin::catalogue::{
    self, CodeCatalogue, Evolution, Index, avec_section_manifeste, capacites, evolution, section_manifeste,
};
use dashboard_plugin::manifeste::Manifeste;
use dashboard_plugin::publication;
use serde_json::{Map, Value};

fn vecteurs(nom: &str) -> Value {
    let chemin = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../vecteurs").join(nom);
    serde_json::from_slice(&std::fs::read(chemin).expect("vecteur illisible")).expect("vecteur : JSON invalide")
}

/// `base` + `patch` : une valeur null retire la clé.
fn poser(base: &Map<String, Value>, patch: &Map<String, Value>) -> Map<String, Value> {
    let mut o = base.clone();
    for (k, v) in patch {
        if v.is_null() {
            o.remove(k);
        } else {
            o.insert(k.clone(), v.clone());
        }
    }
    o
}

/// Le texte de l'index d'un cas.
pub fn index_du_cas(racine_vecteurs: &Value, cas: &Value) -> Vec<u8> {
    if let Some(brut) = cas["brut"].as_str() {
        return brut.as_bytes().to_vec();
    }
    let base = racine_vecteurs["fiche_base"].as_object().unwrap();
    let mut racine = cas["racine"].as_object().unwrap().clone();
    let plugins = if let Some(brut) = cas.get("plugins_brut") {
        brut.clone()
    } else {
        Value::Array(
            cas["fiches"]
                .as_array()
                .unwrap()
                .iter()
                .map(|p| {
                    let mut patch = p.as_object().unwrap().clone();
                    let manifeste_patch = patch.remove("manifeste_patch");
                    let mut f = poser(base, &patch);
                    if let Some(mp) = manifeste_patch {
                        let m = poser(f["manifeste"].as_object().unwrap(), mp.as_object().unwrap());
                        f.insert("manifeste".into(), Value::Object(m));
                    }
                    Value::Object(f)
                })
                .collect(),
        )
    };
    racine.insert("plugins".into(), plugins);
    match racine.get("retraits") {
        None => drop(racine.insert("retraits".into(), Value::Array(Vec::new()))),
        Some(Value::Null) => drop(racine.remove("retraits")),
        Some(_) => {}
    }
    serde_json::to_vec(&Value::Object(racine)).unwrap()
}

#[test]
fn chaque_index_du_vecteur_est_juge_comme_par_l_hote() {
    let v = vecteurs("catalogue.json");
    let cas = v["index"].as_array().unwrap();
    assert!(cas.len() >= 30, "le jeu d'index a fondu");
    let (mut acceptes, mut refuses) = (0, 0);
    for c in cas {
        let nom = c["nom"].as_str().unwrap();
        let resultat = Index::depuis_json(&index_du_cas(&v, c));
        if let Some(ok) = c["attendu"].get("ok") {
            let i = resultat.unwrap_or_else(|e| panic!("{nom} : refusé à tort ({e})"));
            assert_eq!(i.genere, ok["genere"].as_i64().unwrap(), "{nom}");
            let ids: Vec<&str> = i.fiches.iter().map(|f| f.id.as_str()).collect();
            let attendus: Vec<&str> = ok["ids"].as_array().unwrap().iter().map(|x| x.as_str().unwrap()).collect();
            assert_eq!(ids, attendus, "{nom}");
            for (cle, retiree) in [("retires", true), ("gardes", false)] {
                for couple in ok[cle].as_array().map(Vec::as_slice).unwrap_or_default() {
                    let (id, version) = (couple[0].as_str().unwrap(), couple[1].as_str().unwrap());
                    assert_eq!(i.retrait(id, version).is_some(), retiree, "{nom} : {id} {version}");
                }
            }
            // Ce que l'on signe est ce que l'on a lu.
            assert_eq!(Index::depuis_json(&i.en_json()).unwrap(), i, "{nom}");
            acceptes += 1;
        } else {
            let code = c["attendu"]["erreur"].as_str().unwrap();
            let e = resultat.err().unwrap_or_else(|| panic!("{nom} : accepté à tort"));
            assert_eq!(e.code.as_str(), code, "{nom} : {e}");
            refuses += 1;
        }
    }
    // Contrôle positif : le jeu contient des deux.
    assert!(acceptes >= 9 && refuses >= 60, "{acceptes} acceptés, {refuses} refusés");
}

/// Même borne que l'hôte (`borneDesModules`).
#[test]
fn un_retrait_porte_mille_empreintes_au_plus() {
    let index = |n: usize| {
        let modules: Vec<String> = (0..n).map(|i| format!("{i:064x}")).collect();
        let r = serde_json::json!({
            "id": "zeta", "versions": "toutes", "modules": modules, "raison": { "fr": "a", "en": "a" }, "le": 1
        });
        let i = serde_json::json!({ "schema": 2, "genere": 1, "plugins": [], "retraits": [r] });
        Index::depuis_json(&serde_json::to_vec(&i).unwrap()).map(|i| i.retraits[0].modules.len())
    };
    assert_eq!(index(publication::MODULES_MAX), Ok(1000));
    assert_eq!(index(1001).unwrap_err().code, CodeCatalogue::RetraitInvalide);
}

#[test]
fn chaque_lien_du_vecteur_est_lu_comme_par_l_hote() {
    let v = vecteurs("liens.json");
    let cas = v["cas"].as_array().unwrap();
    assert!(cas.len() >= 20, "le jeu de liens a fondu");
    for c in cas {
        let lien = c["lien"].as_str().unwrap();
        assert_eq!(publication::id_du_lien(lien), c["attendu"].as_str(), "{}", c["nom"]);
    }
    assert_eq!(publication::id_du_lien(&publication::lien("flux-rss")), Some("flux-rss"));
}

#[test]
fn chaque_section_du_vecteur_est_lue_comme_par_l_hote() {
    let v = vecteurs("catalogue.json");
    for c in v["sections"].as_array().unwrap() {
        let nom = c["nom"].as_str().unwrap();
        let octets = decoder_hex(c["hex"].as_str().unwrap());
        match (section_manifeste(&octets), c["attendu"].get("ok")) {
            (Ok(s), Some(ok)) => assert_eq!(s, ok.as_str().unwrap().as_bytes(), "{nom}"),
            (Err(e), None) => assert_eq!(e.code.as_str(), c["attendu"]["erreur"].as_str().unwrap(), "{nom}"),
            (r, _) => panic!("{nom} : {r:?}"),
        }
    }
}

#[test]
fn la_section_ajoutee_se_relit_et_une_seconde_est_refusee() {
    let module = decoder_hex("0061736d01000000");
    let avec = avec_section_manifeste(&module, br#"{"a":1}"#);
    assert_eq!(section_manifeste(&avec).unwrap(), br#"{"a":1}"#);
    // Une grosse section (taille sur plusieurs octets LEB128).
    let gros = vec![b'x'; 70_000];
    assert_eq!(section_manifeste(&avec_section_manifeste(&module, &gros)).unwrap(), gros.as_slice());
    let deux = avec_section_manifeste(&avec, b"{}");
    assert_eq!(section_manifeste(&deux).unwrap_err().code, CodeCatalogue::SectionManifesteEnDouble);
}

#[test]
fn les_capacites_du_vecteur_sont_les_memes_que_celles_de_l_hote() {
    let v = vecteurs("capacites.json");
    let cas = v["cas"].as_array().unwrap();
    assert!(cas.len() >= 6);
    for c in cas {
        let nom = c["nom"].as_str().unwrap();
        let m = Manifeste::depuis_json(&serde_json::to_vec(&c["manifeste"]).unwrap())
            .unwrap_or_else(|e| panic!("{nom} : manifeste refusé ({e:?})"));
        let attendus: Vec<String> =
            c["elements"].as_array().unwrap().iter().map(|x| x.as_str().unwrap().to_owned()).collect();
        assert_eq!(capacites(&m), attendus, "{nom}");
    }
    for c in v["evolutions"].as_array().unwrap() {
        let nom = c["nom"].as_str().unwrap();
        let liste = |k: &str| -> Vec<String> {
            c[k].as_array().map(|a| a.iter().map(|x| x.as_str().unwrap().to_owned()).collect()).unwrap_or_default()
        };
        let attendu = match c["attendu"].as_str().unwrap() {
            "egales" => Evolution::Egales,
            "en_hausse" => Evolution::EnHausse { ajouts: liste("ajouts"), retirees: liste("retirees") },
            "en_baisse" => Evolution::EnBaisse { retirees: liste("retirees") },
            autre => panic!("{autre}"),
        };
        assert_eq!(evolution(&liste("avant"), &liste("apres")), attendu, "{nom}");
    }
}

#[test]
fn l_index_ecrit_se_relit_a_l_identique() {
    let v = vecteurs("catalogue.json");
    let premier = &v["index"].as_array().unwrap()[2];
    let i = Index::depuis_json(&index_du_cas(&v, premier)).unwrap();
    let ecrit = i.en_json();
    assert!(ecrit.ends_with(b"\n"));
    let relu = Index::depuis_json(&ecrit).unwrap();
    assert_eq!(relu, i);
    assert_eq!(relu.en_json(), ecrit, "l'écriture est stable : ce sont ces octets que l'on signe");
}

#[test]
fn adresses_https_contre_temoins() {
    assert!(catalogue::adresse_https("https://exemple.invalid/x"));
    assert!(catalogue::adresse_https("https://exemple.invalid"));
    assert!(!catalogue::adresse_https("https://"));
    assert!(!catalogue::adresse_https("https://a b/"));
    assert!(!catalogue::adresse_https("https://a@b/"));
    assert!(catalogue::adresse_https("https://b/chemin@ok"), "un @ dans le chemin n'est pas un identifiant");
}

fn decoder_hex(s: &str) -> Vec<u8> {
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap()).collect()
}
