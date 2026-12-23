//! `gabarit verifier` : les mêmes règles que le Dashboard, le même refus en phrase avec son code stable (celui des
//! vecteurs d'or `vecteurs/gabarits-musique.json`).
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use commun::{Jetable, lancer, serie, texte};

const EXEMPLE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../exemples/gabarits-musique/affiche.gabarit.json");

#[test]
fn l_exemple_du_sdk_est_valide_et_la_commande_dit_les_blocs_de_chaque_surface() {
    let _s = serie();
    let (code, out, err) = lancer(&["gabarit", "verifier", EXEMPLE]);
    assert_eq!(code, 0, "{out}{err}");
    assert!(out.contains("Gabarit « Affiche »"), "{out}");
    assert!(out.contains("tuile : pochette [0, 0, 5, 6] ; titre [5, 0, 7, 2]"), "{out}");
    assert!(out.contains("ambient : neon [0, 0, 12, 6] ; pochette [0, 0, 4, 5]"), "{out}");
    assert!(out.contains("Gabarit valide."), "{out}");
}

#[test]
fn une_surface_non_decrite_garde_le_dessin_du_dashboard() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let f =
        tmp.fichier("seul.gabarit.json", r#"{"schema":1,"nom":"Seul","tuile":[{"bloc":"titre","place":[0,0,12,3]}]}"#);
    let (code, out, err) = lancer(&["gabarit", "verifier", texte(&f)]);
    assert_eq!(code, 0, "{out}{err}");
    assert!(out.contains("ambient : le dessin du Dashboard"), "{out}");
}

#[test]
fn un_gabarit_refuse_l_est_avec_sa_phrase_et_son_code_stable_et_le_code_de_sortie_est_1() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let f = tmp.fichier("onde.gabarit.json", r#"{"schema":1,"nom":"X","tuile":[{"bloc":"onde","place":[0,0,12,1]}]}"#);
    let (code, out, err) = lancer(&["gabarit", "verifier", texte(&f)]);
    assert_eq!(code, 1, "{out}{err}");
    assert!(err.contains("Gabarit refusé : Le bloc « onde » ne se pose pas sur « tuile »"), "{err}");
    assert!(err.contains("[gabarit_bloc_interdit]"), "{err}");
}

#[test]
fn un_fichier_qui_n_existe_pas_est_une_erreur_d_appel_pas_un_refus() {
    let _s = serie();
    let tmp = Jetable::nouveau();
    let (code, _, err) = lancer(&["gabarit", "verifier", texte(&tmp.chemin.join("absent.gabarit.json"))]);
    assert_eq!(code, 2, "{err}");
}
