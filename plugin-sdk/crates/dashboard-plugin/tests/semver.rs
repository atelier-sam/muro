//! La version d'une UNITÉ (plugin, gabarit, thème) : SemVer 2.0 strict, lue par les VECTEURS D'OR
//! `plugin-sdk/vecteurs/semver.json`, les mêmes que ceux de l'hôte Swift (`VersionSemVerTests.swift`). Une règle ne
//! vit que si les deux lecteurs la tiennent. Le manifeste, lui, est jugé par `manifestes.json` (cas « version : … »).
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

use std::cmp::Ordering;
use std::collections::BTreeSet;
use std::path::PathBuf;

use dashboard_plugin::erreur::CodeErreur;
use dashboard_plugin::manifeste::Manifeste;
use dashboard_plugin::semver::{Identifiant, RaisonVersion, VersionSemVer};
use serde_json::Value;

fn racine() -> Value {
    let chemin = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../vecteurs").join("semver.json");
    let brut = std::fs::read(chemin).expect("semver.json illisible");
    serde_json::from_slice(&brut).expect("semver.json : JSON invalide")
}

fn liste(cle: &str) -> Vec<Value> {
    racine()[cle].as_array().unwrap_or_else(|| panic!("« {cle} » manque dans semver.json")).clone()
}

fn identifiants(brut: &Value) -> Vec<Identifiant> {
    brut.as_array()
        .expect("prerelease")
        .iter()
        .map(|v| match v {
            Value::String(s) => Identifiant::Texte(s.clone()),
            autre => Identifiant::Numerique(u32::try_from(autre.as_u64().expect("nombre")).expect("u32")),
        })
        .collect()
}

#[test]
fn chaque_version_valide_se_lit() {
    let cas = liste("valides");
    assert!(cas.len() >= 15, "le jeu de versions valides a fondu");
    for c in cas {
        let nom = c["nom"].as_str().unwrap_or("?");
        let entree = c["entree"].as_str().expect("entree");
        let v = VersionSemVer::lire(entree).unwrap_or_else(|r| panic!("{nom} : « {entree} » devrait être lue ({r:?})"));
        let noyau: Vec<u64> = c["noyau"].as_array().expect("noyau").iter().map(|n| n.as_u64().expect("n")).collect();
        assert_eq!(vec![u64::from(v.majeure), u64::from(v.mineure), u64::from(v.correctif)], noyau, "{nom}");
        assert_eq!(v.prerelease, identifiants(&c["prerelease"]), "{nom}");
        let construction: Vec<String> = c["construction"]
            .as_array()
            .expect("construction")
            .iter()
            .map(|s| s.as_str().expect("s").to_owned())
            .collect();
        assert_eq!(v.construction, construction, "{nom}");
        assert_eq!(v.texte, entree, "{nom}");
    }
}

#[test]
fn chaque_version_invalide_est_refusee_pour_la_raison_du_vecteur() {
    let cas = liste("invalides");
    assert!(cas.len() >= 40, "le jeu de versions invalides a fondu");
    for c in cas {
        let nom = c["nom"].as_str().unwrap_or("?");
        let entree = c["entree"].as_str().expect("entree");
        let attendue = c["raison"].as_str().expect("raison");
        match VersionSemVer::lire(entree) {
            Ok(v) => panic!("{nom} : « {entree} » aurait dû être refusée, lue comme {}", v.texte),
            Err(r) => assert_eq!(r.as_str(), attendue, "{nom} : « {entree} »"),
        }
    }
}

#[test]
fn toute_raison_a_un_vecteur_et_une_phrase_qui_dit_quoi_corriger() {
    let vues: BTreeSet<String> =
        liste("invalides").iter().filter_map(|c| c["raison"].as_str().map(str::to_owned)).collect();
    let toutes: BTreeSet<String> = RaisonVersion::TOUTES.iter().map(|r| r.as_str().to_owned()).collect();
    assert!(vues.difference(&toutes).next().is_none(), "raison inconnue dans les vecteurs : {vues:?}");
    let sans: Vec<_> = toutes.difference(&vues).collect();
    assert!(sans.is_empty(), "raisons sans vecteur : {sans:?}");
    for r in RaisonVersion::TOUTES {
        let phrase = r.phrase();
        assert!(phrase.chars().count() > 10 && !phrase.ends_with('.'), "{} : {phrase}", r.as_str());
        assert!(!phrase.chars().any(|c| ('\u{1F300}'..='\u{1FAFF}').contains(&c)), "{}", r.as_str());
        assert_eq!(RaisonVersion::depuis_str(r.as_str()), Some(*r));
    }
}

#[test]
fn la_chaine_de_precedence_est_strictement_croissante_dans_les_deux_sens() {
    let chaine: Vec<String> = racine()["precedence"]
        .as_array()
        .expect("precedence")
        .iter()
        .map(|s| s.as_str().expect("s").to_owned())
        .collect();
    assert!(chaine.len() >= 15);
    let versions: Vec<VersionSemVer> =
        chaine.iter().map(|s| VersionSemVer::lire(s).unwrap_or_else(|r| panic!("« {s} » : {r:?}"))).collect();
    for (i, a) in versions.iter().enumerate() {
        for (j, b) in versions.iter().enumerate() {
            assert_eq!(a.ordre(b), i.cmp(&j), "{} contre {}", chaine[i], chaine[j]);
        }
    }
    assert!(versions[1].est_plus_recente_que(&versions[0]));
    assert!(!versions[0].est_plus_recente_que(&versions[1]));
    assert!(!versions[0].est_plus_recente_que(&versions[0]));
}

#[test]
fn la_construction_ne_compte_pas_meme_precedence_pas_la_meme_version() {
    let paires = liste("egales");
    assert!(!paires.is_empty());
    for p in paires {
        let (a, b) = (p[0].as_str().expect("a"), p[1].as_str().expect("b"));
        let (va, vb) = (VersionSemVer::lire(a).expect("a"), VersionSemVer::lire(b).expect("b"));
        assert_eq!(va.ordre(&vb), Ordering::Equal, "{a} contre {b}");
        assert_eq!(vb.ordre(&va), Ordering::Equal, "{b} contre {a}");
    }
    // Le témoin : des versions qui ne diffèrent que par la construction ne sont pas égales au sens de `==`.
    assert_ne!(VersionSemVer::lire("1.0.0+a").expect("a"), VersionSemVer::lire("1.0.0+b").expect("b"));
}

#[test]
fn les_textes_se_comparent_en_octets_ascii_jamais_selon_la_langue() {
    let majuscule = VersionSemVer::lire("1.0.0-Z").expect("Z");
    let minuscule = VersionSemVer::lire("1.0.0-a").expect("a");
    assert_eq!(majuscule.ordre(&minuscule), Ordering::Less, "« Z » (0x5A) précède « a » (0x61)");
}

// --- le manifeste -------------------------------------------------------------------------------------------

fn manifeste(version: &str) -> Vec<u8> {
    format!(
        r#"{{"schema":1,"id":"horloge","nom":"Horloge","version":{version},"composant":"stat","formes":["small"],"transport":{{"type":"exec","argv":["/usr/local/bin/horloge"]}}}}"#
    )
    .into_bytes()
}

#[test]
fn un_manifeste_en_0_1_0_passe() {
    let m = Manifeste::depuis_json(&manifeste(r#""0.1.0""#)).expect("0.1.0");
    assert_eq!(m.version, "0.1.0");
}

#[test]
fn v1_1_0_et_beta_sont_refuses_avec_une_phrase_qui_nomme_la_version_et_dit_quoi_faire() {
    for (version, correction) in [("v1", "retire le « v »"), ("1.0", "trois nombres"), ("beta", "trois nombres")] {
        let e = Manifeste::depuis_json(&manifeste(&format!("\"{version}\""))).unwrap_err();
        assert_eq!(e.code, CodeErreur::VersionInvalide, "{version}");
        let phrase = e.phrase();
        assert!(phrase.contains(&format!("« {version} »")), "la phrase nomme la version en cause : {phrase}");
        assert!(phrase.contains(correction), "la phrase dit quoi corriger : {phrase}");
        assert!(phrase.contains("SemVer"), "{phrase}");
    }
}

#[test]
fn une_version_qui_n_est_pas_un_texte_est_refusee_une_version_vide_reste_manquante() {
    assert_eq!(Manifeste::depuis_json(&manifeste("1")).unwrap_err().code, CodeErreur::VersionInvalide);
    assert_eq!(Manifeste::depuis_json(&manifeste("null")).unwrap_err().code, CodeErreur::VersionInvalide);
    assert_eq!(Manifeste::depuis_json(&manifeste(r#""""#)).unwrap_err().code, CodeErreur::VersionManquante);
}

#[test]
fn une_version_trop_longue_est_refusee_jamais_tronquee() {
    let longue = format!("\"1.0.0-{}\"", "a".repeat(59));
    let e = Manifeste::depuis_json(&manifeste(&longue)).unwrap_err();
    assert_eq!(e.code, CodeErreur::VersionInvalide);
    assert!(e.detail.as_deref().is_some_and(|d| d.contains("64")), "le détail dit la borne : {:?}", e.detail);
}

#[test]
fn la_version_facultative_d_un_theme_ou_d_un_gabarit_est_absente_valide_ou_refusee_en_nommant_la_version() {
    use dashboard_plugin::semver::lire_facultative;
    use serde_json::json;

    // Absente : jamais une erreur (les fichiers de la personne existent déjà).
    assert_eq!(lire_facultative(None), Ok(None));
    // Écrite et valide : rendue telle quelle, construction comprise.
    assert_eq!(lire_facultative(Some(&json!("1.0.0-rc.1+b5"))), Ok(Some("1.0.0-rc.1+b5".to_string())));
    // Écrite et fausse : le détail dit LA version lue et la correction.
    assert_eq!(
        lire_facultative(Some(&json!("v1"))),
        Err("la version « v1 » n'est pas du SemVer 2.0 : retire le « v » du début".to_string())
    );
    // Ce qui n'est pas un texte (nombre, null, liste) est refusé, jamais lu comme absent.
    for brut in [json!(1), json!(null), json!(["1.0.0"]), json!(true)] {
        assert_eq!(
            lire_facultative(Some(&brut)),
            Err("« version » s'écrit entre guillemets, comme \"1.0.0\"".to_string()),
            "{brut}"
        );
    }
    // Trop longue : la phrase n'en cite que 40 caractères.
    let detail = lire_facultative(Some(&json!("x".repeat(100)))).unwrap_err();
    assert!(detail.contains(&format!("« {} »", "x".repeat(40))) && !detail.contains(&"x".repeat(41)), "{detail}");
}
