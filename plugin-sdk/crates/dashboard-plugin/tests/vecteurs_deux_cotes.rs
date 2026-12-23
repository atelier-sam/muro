//! Chaque fichier de `plugin-sdk/vecteurs/` est lu PAR LES DEUX CÔTÉS (Rust et Swift), jamais par un seul.
//!
//! Le contrat n'est prouvé que si le Swift ET le Rust rendent le même verdict sur le même document. Un fichier de
//! vecteurs que seul un côté lit (ou que personne ne lit) prouve la moitié du contrat en ayant l'air de la prouver
//! toute : un test vert, une règle que l'autre lecteur ne tient pas. La liste vient du DOSSIER, pas d'une constante
//! qu'on oublierait de tenir à jour ; la lecture se prouve par le nom du fichier cité entre guillemets dans les
//! sources de chaque côté (un appel de lecture, côté Rust comme côté Swift). Les fichiers de ces gardes eux-mêmes ne
//! comptent pas comme lecteurs : ils citent des noms d'exemple. Le même garde existe côté Swift
//! (`VecteursDesDeuxCotesTests`) : si l'un des deux est retiré, l'autre tient encore.

// Comme les autres tests du crate : un dossier de vecteurs illisible doit faire TOMBER le garde, pas le taire.
#![allow(clippy::expect_used)]

use std::fs;
use std::path::{Path, PathBuf};

fn racine() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../..")
}

/// Les fichiers de `dossier` qui finissent par `suffixe`, récursivement, sans entrer dans `target`.
fn sources(dossier: &Path, suffixe: &str) -> Vec<PathBuf> {
    let mut trouves = Vec::new();
    let Ok(entrees) = fs::read_dir(dossier) else { return trouves };
    for e in entrees.flatten() {
        let chemin = e.path();
        if chemin.is_dir() {
            if chemin.file_name().is_some_and(|n| n == "target" || n == ".build") {
                continue;
            }
            trouves.extend(sources(&chemin, suffixe));
        } else if chemin.to_string_lossy().ends_with(suffixe) {
            trouves.push(chemin);
        }
    }
    trouves
}

/// Le contenu des sources, SANS les deux gardes « deux côtés » (celui-ci et son jumeau Swift) : ils citent des noms
/// d'exemple et ne lisent aucun vecteur.
fn lire_tout(fichiers: &[PathBuf]) -> Vec<String> {
    fichiers
        .iter()
        .filter(|f| {
            let nom = f.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
            nom != "vecteurs_deux_cotes.rs" && nom != "VecteursDesDeuxCotesTests.swift"
        })
        .filter_map(|f| fs::read_to_string(f).ok())
        .collect()
}

/// Les vecteurs dont le nom n'apparaît, comme chaîne entre guillemets (`"x.json"` ou `".../x.json"`), dans AUCUNE des
/// sources données. Un nom en commentaire ne compte pas. Pur : testé sans disque.
fn non_cites(vecteurs: &[String], sources: &[String]) -> Vec<String> {
    vecteurs
        .iter()
        .filter(|v| {
            let seul = format!("\"{v}\"");
            let en_chemin = format!("/{v}\"");
            !sources.iter().any(|s| s.contains(&seul) || s.contains(&en_chemin))
        })
        .cloned()
        .collect()
}

fn fichiers_de_vecteurs() -> Vec<String> {
    let mut noms: Vec<String> = fs::read_dir(racine().join("plugin-sdk/vecteurs"))
        .expect("dossier de vecteurs illisible")
        .flatten()
        .filter_map(|e| e.file_name().into_string().ok())
        .filter(|n| n.ends_with(".json"))
        .collect();
    noms.sort();
    noms
}

#[test]
fn le_controle_positif_voit_un_vecteur_que_personne_ne_cite() {
    let vecteurs = vec!["a.json".to_string(), "b.json".to_string()];
    let sources = vec![r#"let cas = cas("a.json");"#.to_string(), "// b.json, en commentaire seulement".to_string()];
    assert_eq!(non_cites(&vecteurs, &sources), vec!["b.json".to_string()], "un nom hors guillemets ne compte pas");
    assert!(non_cites(&vecteurs, &[r#"cas("a.json") cas("b.json")"#.to_string()]).is_empty());
    // Le chemin entier (`vecteurs/b.json`) compte aussi, mais pas un nom qui n'en est que la fin d'un autre.
    assert!(non_cites(&vecteurs, &[r#"cas("a.json") lire("vecteurs/b.json")"#.to_string()]).is_empty());
    assert_eq!(non_cites(&["b.json".to_string()], &[r#"cas("ab.json")"#.to_string()]), vec!["b.json".to_string()]);
}

#[test]
fn le_dossier_des_vecteurs_n_est_pas_vide() {
    // Sans cela, un dossier introuvable ferait passer les deux gardes ci-dessous à vide.
    assert!(fichiers_de_vecteurs().len() >= 9, "vecteurs : {:?}", fichiers_de_vecteurs());
}

#[test]
fn chaque_fichier_de_vecteurs_est_lu_cote_rust() {
    let rust = lire_tout(&sources(&racine().join("plugin-sdk/crates"), ".rs"));
    assert!(!rust.is_empty(), "aucune source Rust trouvée : le chemin est faux");
    let manquants = non_cites(&fichiers_de_vecteurs(), &rust);
    assert!(manquants.is_empty(), "vecteurs que le Rust ne lit pas : {manquants:?}");
}

#[test]
fn chaque_fichier_de_vecteurs_est_lu_cote_swift() {
    let swift = lire_tout(&sources(&racine().join("Tests"), ".swift"));
    assert!(!swift.is_empty(), "aucune source Swift trouvée : le chemin est faux");
    let manquants = non_cites(&fichiers_de_vecteurs(), &swift);
    assert!(manquants.is_empty(), "vecteurs que le Swift ne lit pas : {manquants:?}");
}
