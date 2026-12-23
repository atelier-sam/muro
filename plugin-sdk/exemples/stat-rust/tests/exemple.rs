//! L'exemple, de bout en bout : le vrai binaire, le vrai manifeste, la vraie commande. Et sa logique, par cas.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

use dashboard_plugin::{Statut, Tendance};
use stat_rust::{Charge, lire_charge, reponse, statut, tendance};

fn charge(a: f64, b: f64, c: f64) -> Charge {
    Charge { une_minute: a, cinq_minutes: b, quinze_minutes: c }
}

#[test]
fn la_sortie_de_sysctl_est_lue_et_le_reste_refuse() {
    assert_eq!(lire_charge("{ 2.35 2.50 2.60 }\n"), Some(charge(2.35, 2.50, 2.60)));
    assert_eq!(lire_charge("{ 0,5 0,6 0,7 }"), Some(charge(0.5, 0.6, 0.7)), "virgule décimale");
    for mauvais in ["", "{ }", "{ 1.0 2.0 }", "{ a b c }", "{ -1.0 2.0 3.0 }", "{ NaN 1.0 1.0 }", "{ inf 1.0 1.0 }"] {
        assert_eq!(lire_charge(mauvais), None, "{mauvais:?}");
    }
}

#[test]
fn la_tendance_compare_une_minute_a_quinze() {
    assert_eq!(tendance(charge(3.0, 2.0, 2.0)), Tendance::Hausse);
    assert_eq!(tendance(charge(1.0, 2.0, 2.0)), Tendance::Baisse);
    assert_eq!(tendance(charge(2.1, 2.0, 2.0)), Tendance::Stable);
    assert_eq!(tendance(charge(0.0, 0.0, 0.0)), Tendance::Stable, "un Mac au repos n'est ni en hausse ni en baisse");
}

#[test]
fn le_statut_suit_la_charge_par_coeur() {
    assert_eq!(statut(charge(3.0, 0.0, 0.0), 10), Statut::Ok);
    assert_eq!(statut(charge(8.0, 0.0, 0.0), 10), Statut::Warn);
    assert_eq!(statut(charge(20.0, 0.0, 0.0), 10), Statut::Fail);
    assert_eq!(statut(charge(1.0, 0.0, 0.0), 0), Statut::Warn, "zéro cœur ne divise pas par zéro");
}

#[test]
fn la_reponse_passe_le_contrat_de_l_hote() {
    let r = reponse(charge(2.35, 2.5, 2.6), 14, 1_790_000_000);
    let relue =
        dashboard_plugin::Reponse::depuis_json(r.en_json().as_bytes(), dashboard_plugin::Composant::Stat).unwrap();
    assert_eq!(relue.generated_at_epoch, 1_790_000_000);
    assert_eq!(r, relue, "ce que le plugin écrit est ce que le Dashboard lit, sans perte");
}

/// Le vrai binaire, déposé dans un dossier avec le manifeste de l'exemple, lancé par `dashboard-plugin run`.
#[test]
fn le_binaire_est_un_plugin_valide_pour_la_commande() {
    let dossier =
        std::fs::canonicalize(std::env::temp_dir()).unwrap().join(format!("stat-rust-{}", std::process::id()));
    std::fs::create_dir_all(&dossier).unwrap();
    std::fs::copy(concat!(env!("CARGO_MANIFEST_DIR"), "/plugin.json"), dossier.join("plugin.json")).unwrap();
    std::fs::copy(env!("CARGO_BIN_EXE_charge"), dossier.join("charge")).unwrap();
    let d = dossier.to_str().unwrap();
    for commande in ["validate", "run"] {
        let (mut out, mut err) = (Vec::new(), Vec::new());
        let code = dashboard_plugin_cli::cli::executer(["dashboard-plugin", commande, d], &mut out, &mut err);
        let (out, err) = (String::from_utf8_lossy(&out), String::from_utf8_lossy(&err));
        assert_eq!(code, 0, "{commande} : {out}{err}");
        if commande == "run" {
            assert!(
                out.contains("Données     stat : valeur") && out.contains("sur 1 minute") && out.contains("frais"),
                "{out}"
            );
        }
    }
    let _ = std::fs::remove_dir_all(&dossier);
}
