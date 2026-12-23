//! Le gabarit de musique lu par les VECTEURS D'OR : `plugin-sdk/vecteurs/gabarits-musique.json`, le même fichier que lit
//! l'hôte (`Tests/MonitorEngineTests/GabaritMusiqueTests.swift`). Une règle de gabarit (grille, blocs, réglages,
//! superpositions, titre) ne peut pas dériver d'un côté sans qu'un test rougisse de l'autre.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

use std::collections::BTreeSet;
use std::path::PathBuf;

use dashboard_plugin::gabarit_musique::{
    self, Bloc, COLONNES, ErreurGabarit, IntensiteNeon, LIGNES, Surface, TailleTexte,
};
use serde_json::Value;

fn racine_sdk() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn cas() -> Vec<Value> {
    let brut = std::fs::read(racine_sdk().join("vecteurs/gabarits-musique.json"))
        .expect("vecteurs/gabarits-musique.json illisible");
    let racine: Value = serde_json::from_slice(&brut).expect("vecteurs : JSON invalide");
    racine["cas"].as_array().expect("vecteurs : pas de « cas »").clone()
}

/// Les octets que la personne aurait déposés dans le dossier des gabarits.
fn octets(c: &Value) -> Vec<u8> {
    if let Some(t) = c.get("texte").and_then(Value::as_str) {
        return t.as_bytes().to_vec();
    }
    let mut sortie = serde_json::to_vec(&c["entree"]).expect("sérialiser");
    if let Some(n) = c.get("espaces").and_then(Value::as_u64) {
        sortie.extend(std::iter::repeat_n(b' ', n as usize));
    }
    sortie
}

fn surface(nom: &str) -> Surface {
    Surface::TOUTES.into_iter().find(|s| s.nom() == nom).expect("surface")
}

fn bloc(nom: &str) -> Bloc {
    Bloc::TOUS.into_iter().find(|b| b.nom() == nom).expect("bloc")
}

#[test]
fn gabarits_tiennent_tous_les_vecteurs() {
    let tous = cas();
    assert!(tous.len() >= 45, "le fichier de vecteurs a fondu : {} cas", tous.len());
    for c in &tous {
        let nom = c["nom"].as_str().unwrap_or("?");
        let attendu = &c["attendu"];
        let lu = gabarit_musique::lire(&octets(c));
        if attendu["ok"] == Value::Bool(true) {
            let g = lu.unwrap_or_else(|e| panic!("« {nom} » devait passer : {e}"));
            assert_eq!(Some(g.nom.as_str()), attendu["nom"].as_str(), "« {nom} » : nom");
            // La version de CE gabarit (V1.9) : quand le vecteur la dit, texte exact ; `null` = « non versionné ».
            if let Some(v) = attendu.get("version") {
                assert_eq!(g.version.as_deref(), v.as_str(), "« {nom} » : version");
            }
            for s in Surface::TOUTES {
                match attendu.get(s.nom()) {
                    None | Some(Value::Null) => {
                        assert!(g.blocs(s).is_none(), "« {nom} » : {} devait être absente", s.nom())
                    }
                    Some(dit) => {
                        let obtenus: Vec<&str> =
                            g.blocs(s).expect("surface décrite").iter().map(|p| p.bloc.nom()).collect();
                        let attendus: Vec<&str> =
                            dit.as_array().expect("liste").iter().filter_map(Value::as_str).collect();
                        assert_eq!(obtenus, attendus, "« {nom} » : blocs de {}", s.nom());
                    }
                }
            }
            // La chorégraphie retenue (tâche #73) : quand le vecteur la dit, les effets retenus, moment par moment.
            if let Some(dit) = attendu.get("choregraphie").and_then(Value::as_object) {
                let lus: Vec<(&str, &str)> = g.choregraphie.effets.iter().map(|(m, e)| (m.nom(), e.nom())).collect();
                let mut attendus: Vec<(&str, &str)> =
                    dit.iter().map(|(m, e)| (m.as_str(), e.as_str().unwrap_or("?"))).collect();
                attendus.sort_by_key(|(m, _)| dashboard_plugin::choregraphie::Moment::depuis(m));
                assert_eq!(lus, attendus, "« {nom} » : chorégraphie");
            }
            for (cle, place) in attendu.get("places").and_then(Value::as_object).into_iter().flatten() {
                let (s, b) = cle.split_once('.').expect("surface.bloc");
                let p = g
                    .blocs(surface(s))
                    .and_then(|v| v.iter().find(|p| p.bloc == bloc(b)))
                    .unwrap_or_else(|| panic!("« {nom} » : {cle} absent"));
                let attendue: Vec<i64> = place.as_array().expect("place").iter().filter_map(Value::as_i64).collect();
                assert_eq!(vec![p.colonne, p.ligne, p.colonnes, p.lignes], attendue, "« {nom} » : place de {cle}");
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
fn chaque_code_de_refus_d_un_gabarit_a_un_vecteur() {
    let vus: BTreeSet<String> = cas().iter().filter_map(|c| c["attendu"]["code"].as_str().map(str::to_owned)).collect();
    for code in ErreurGabarit::CODES {
        assert!(vus.contains(code), "aucun vecteur d'or ne refuse avec « {code} »");
    }
    assert_eq!(vus.len(), ErreurGabarit::CODES.len(), "un vecteur dit un code que le SDK ne connaît pas : {vus:?}");
}

#[test]
fn chaque_bloc_et_chaque_reglage_a_son_vecteur() {
    let texte = serde_json::to_string(&cas()).expect("sérialiser");
    for b in Bloc::TOUS {
        assert!(texte.contains(&format!("\"bloc\":\"{}\"", b.nom())), "aucun vecteur ne pose « {} »", b.nom());
    }
    for cle in ["rayon", "lignes", "taille", "volume", "temps", "intensite"] {
        assert!(texte.contains(&format!("\"{cle}\":")), "aucun vecteur ne porte « {cle} »");
    }
}

#[test]
fn l_onde_est_le_seul_bloc_reserve_a_une_surface_et_le_neon_le_seul_fond() {
    for b in Bloc::TOUS {
        assert!(b.permis_sur(Surface::Ambient));
        assert_eq!(b.permis_sur(Surface::Tuile), b != Bloc::Onde, "« {} » sur la tuile", b.nom());
        assert_eq!(b.est_fond(), b == Bloc::Neon);
    }
}

#[test]
fn l_exemple_du_sdk_passe_et_dit_ce_que_le_mur_peindra() {
    let brut = std::fs::read(racine_sdk().join("exemples/gabarits-musique/affiche.gabarit.json")).expect("exemple");
    let g = gabarit_musique::lire(&brut).unwrap_or_else(|e| panic!("l'exemple est refusé : {e}"));
    assert_eq!(g.nom, "Affiche");
    let tuile = g.blocs(Surface::Tuile).expect("tuile");
    let titre = tuile.iter().find(|p| p.bloc == Bloc::Titre).expect("titre");
    assert_eq!((titre.colonne, titre.ligne, titre.colonnes, titre.lignes), (5, 0, 7, 2));
    assert_eq!(titre.parametres.lignes, Some(2));
    assert_eq!(titre.parametres.taille, Some(TailleTexte::Grand));
    let ambient = g.blocs(Surface::Ambient).expect("ambient");
    let neon = ambient.iter().find(|p| p.bloc == Bloc::Neon).expect("neon");
    assert_eq!(neon.parametres.intensite, Some(IntensiteNeon::Doux));
    assert!(ambient.iter().any(|p| p.bloc == Bloc::Onde), "l'onde est sur l'ambient");
}

#[test]
fn tout_ce_qu_un_gabarit_pose_tient_dans_la_grille() {
    let brut = std::fs::read(racine_sdk().join("exemples/gabarits-musique/affiche.gabarit.json")).expect("exemple");
    let g = gabarit_musique::lire(&brut).expect("exemple");
    for s in Surface::TOUTES {
        for p in g.blocs(s).into_iter().flatten() {
            assert!(
                p.colonne >= 0 && p.ligne >= 0 && p.colonne + p.colonnes <= COLONNES && p.ligne + p.lignes <= LIGNES
            );
        }
    }
}
