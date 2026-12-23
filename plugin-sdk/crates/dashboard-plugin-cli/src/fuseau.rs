//! Le fuseau que lit un plugin pendant `run` : le MÊME contrat que dans l'app (`dashboard-plugin-hote::fuseau`), une
//! table des changements de décalage de part et d'autre de l'instant du rendu, jamais un décalage unique.
//!
//! Trois sources, du plus précis au plus simple :
//!
//! - rien : le fuseau de CE Mac (`/etc/localtime`), changements d'heure compris ;
//! - `--fuseau Europe/Paris` : un nom de la base IANA, lu dans les dossiers de fuseaux du système ;
//! - `--decalage 60` : un décalage CONSTANT, sans changement d'heure (le test d'un auteur qui veut un jour de 24 h).
//!
//! La base des fuseaux est lue par `tz-rs` (Rust pur, sans dépendance, MIT OU Apache-2.0), seulement ici : l'hôte, lui,
//! ne connaît aucune base, il sert la table qu'on lui donne. La table se bâtit comme celle de l'app
//! (`TableFuseau.swift`) : un pas d'une heure sur la fenêtre, puis la seconde exacte de chaque changement par dichotomie.

use std::path::Path;

use dashboard_plugin_hote::fuseau::{FENETRE_S, MAX_CHANGEMENTS};
use dashboard_plugin_hote::{Changement, Fuseau};
use tz::{TimeZone, TimeZoneSettings};

use crate::erreur::ErreurCli;

/// Le fuseau que demande la ligne de commande.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ZoneDemandee {
    /// Ni `--decalage` ni `--fuseau` : le fuseau de ce Mac.
    Machine,
    /// `--fuseau <nom>` : un nom de la base IANA (`Europe/Paris`).
    Iana(String),
    /// `--decalage <minutes>` : un décalage constant.
    Constante(i32),
}

/// Le pas du balayage : une heure. Aucun fuseau réel ne change deux fois en moins d'une heure.
const PAS_S: i64 = 3600;

/// Le plus long nom de fuseau accepté (`America/Argentina/ComodRivadavia` en fait 32).
const NOM_MAX: usize = 64;

/// Le fuseau à donner à la boîte pour un rendu à `rendu_s` (secondes depuis 1970).
///
/// # Errors
/// Un décalage hors bornes, un nom de fuseau inconnu ou illisible, un fuseau de ce Mac illisible.
pub fn construire(zone: &ZoneDemandee, rendu_s: i64) -> Result<Fuseau, ErreurCli> {
    match zone {
        ZoneDemandee::Constante(minutes) => {
            Fuseau::constant(*minutes).map_err(|e| ErreurCli::appel(format!("--decalage : {e}.")))
        }
        ZoneDemandee::Iana(nom) => table_de_la_zone(&zone_iana(nom)?, rendu_s),
        ZoneDemandee::Machine => table_de_la_zone(&zone_du_mac()?, rendu_s),
    }
}

fn table_de_la_zone(zone: &TimeZone, rendu_s: i64) -> Result<Fuseau, ErreurCli> {
    table(&|t| zone.find_local_time_type(t).ok().map(|l| en_minutes(l.ut_offset())), rendu_s)
}

/// Des secondes d'écart en minutes, à la minute près (les fuseaux d'aujourd'hui sont tous des minutes entières ; les
/// anciens écarts en secondes, d'avant 1900, sont arrondis).
fn en_minutes(secondes: i32) -> i32 {
    secondes.saturating_add(30).div_euclid(60)
}

/// La table d'une source de décalages `source(t)` (minutes, `None` : le fuseau ne sait pas répondre à cet instant), sur
/// la fenêtre de 400 jours de part et d'autre de `rendu_s`. La fonction est PURE : l'essai la nourrit d'une source
/// fabriquée.
///
/// Soixante-quatre changements au plus : au-delà, la fenêtre se referme juste avant le soixante-cinquième (le décalage
/// d'au-delà est alors celui de la borne, comme ailleurs).
///
/// # Errors
/// La source ne répond pas à un instant de la fenêtre, ou la table bâtie est refusée par l'hôte (jamais pour un fuseau
/// réel).
pub fn table(source: &dyn Fn(i64) -> Option<i32>, rendu_s: i64) -> Result<Fuseau, ErreurCli> {
    let inconnu = |t: i64| ErreurCli::appel(format!("Le fuseau ne dit pas son décalage à l'instant {t} (secondes)."));
    let debut = rendu_s.saturating_sub(FENETRE_S);
    let mut fin = rendu_s.saturating_add(FENETRE_S);
    let decalage_debut = source(debut).ok_or_else(|| inconnu(debut))?;
    let mut courant = decalage_debut;
    let mut changements: Vec<Changement> = Vec::new();
    let mut t = debut;
    while t < fin {
        let suivant = t.saturating_add(PAS_S).min(fin);
        if source(suivant).ok_or_else(|| inconnu(suivant))? == courant {
            t = suivant;
            continue;
        }
        // Un changement dans ]t, suivant] : sa seconde exacte. `t` porte `courant`, `suivant` un autre décalage.
        let (mut sans, mut avec) = (t, suivant);
        while avec - sans > 1 {
            let milieu = sans + (avec - sans) / 2;
            if source(milieu).ok_or_else(|| inconnu(milieu))? == courant {
                sans = milieu;
            } else {
                avec = milieu;
            }
        }
        if changements.len() == MAX_CHANGEMENTS {
            fin = avec - 1;
            break;
        }
        courant = source(avec).ok_or_else(|| inconnu(avec))?;
        changements.push(Changement { epoque_s: avec, decalage_min: courant });
        // On reprend À l'instant du changement : deux changements dans le même pas ne se perdent pas.
        t = avec;
    }
    Fuseau::nouveau(debut, fin, decalage_debut, changements)
        .map_err(|e| ErreurCli::appel(format!("Fuseau refusé : {e}.")))
}

/// Un nom de la base IANA : des lettres, des chiffres, `_`, `+`, `-` et des `/` entre des segments non vides. Jamais de
/// chemin (`..`, `/etc/passwd`) : le nom est joint au dossier des fuseaux du système, rien d'autre ne doit pouvoir s'y
/// glisser.
fn nom_iana_valide(nom: &str) -> bool {
    !nom.is_empty()
        && nom.len() <= NOM_MAX
        && nom.split('/').all(|segment| {
            !segment.is_empty()
                && segment != "."
                && segment != ".."
                && !segment.starts_with('-')
                && segment.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'+' | b'-'))
        })
}

fn zone_iana(nom: &str) -> Result<TimeZone, ErreurCli> {
    let inconnu = || {
        ErreurCli::appel(format!(
            "Fuseau inconnu : « {nom} ». Un nom de la base IANA, comme Europe/Paris ou America/Santiago \
             (`--decalage MINUTES` pour un décalage constant)."
        ))
    };
    if !nom_iana_valide(nom) {
        return Err(inconnu());
    }
    let octets = TimeZoneSettings::DEFAULT_DIRECTORIES
        .iter()
        .find_map(|dossier| std::fs::read(Path::new(dossier).join(nom)).ok())
        .ok_or_else(inconnu)?;
    // Un fichier du dossier qui n'est pas un fuseau (`zone.tab`, `tzdata.zi`) n'est pas un fuseau inconnu autrement.
    TimeZone::from_tz_data(&octets).map_err(|_| inconnu())
}

/// Le fuseau de ce Mac. Pas de `/etc/localtime` : UTC, comme la libc. Un fichier qui existe mais ne se lit pas est
/// refusé, jamais remplacé en silence par UTC (les jours d'un plugin glisseraient d'une heure sans que personne le
/// sache).
fn zone_du_mac() -> Result<TimeZone, ErreurCli> {
    match TimeZone::local() {
        Ok(zone) => Ok(zone),
        Err(tz::Error::Io(_)) => Ok(TimeZone::utc()),
        Err(e) => Err(ErreurCli::appel(format!(
            "Le fuseau de ce Mac (/etc/localtime) est illisible : {e}. Donne --fuseau NOM ou --decalage MINUTES."
        ))),
    }
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used, clippy::indexing_slicing, clippy::panic)]

    use super::*;

    /// Le 25 novembre 2026 à 12 h UTC : l'instant du rendu des essais.
    const RENDU: i64 = 1_795_615_200;
    /// Les changements d'heure de Paris dans ±400 jours de `RENDU` (`zdump -v Europe/Paris`) : l'instant où le NOUVEAU
    /// décalage commence.
    const PARIS: [(i64, i32); 5] = [
        (1_761_440_400, 60),  // 26/10/2025 01:00 UTC, 120 → 60
        (1_774_746_000, 120), // 29/03/2026 01:00 UTC, 60 → 120
        (1_792_890_000, 60),  // 25/10/2026 01:00 UTC, 120 → 60
        (1_806_195_600, 120), // 28/03/2027 01:00 UTC, 60 → 120
        (1_824_944_400, 60),  // 31/10/2027 01:00 UTC, 120 → 60
    ];

    fn changements(f: &Fuseau) -> Vec<(i64, i32)> {
        f.changements().iter().map(|c| (c.epoque_s, c.decalage_min)).collect()
    }

    #[test]
    fn europe_paris_donne_les_changements_d_heure_de_2026_a_la_seconde() {
        let f = construire(&ZoneDemandee::Iana("Europe/Paris".to_owned()), RENDU).unwrap();
        assert_eq!(changements(&f), PARIS);
        assert_eq!((f.debut_s(), f.fin_s()), (RENDU - FENETRE_S, RENDU + FENETRE_S));
        // Le décalage du début de fenêtre (21 octobre 2025, encore l'été), puis la seconde du changement.
        assert_eq!(f.decalage_a(RENDU - FENETRE_S), 120);
        assert_eq!([PARIS[1].0 - 1, PARIS[1].0].map(|t| f.decalage_a(t)), [60, 120]);
    }

    #[test]
    fn un_decalage_constant_est_un_fuseau_sans_changement() {
        let f = construire(&ZoneDemandee::Constante(60), RENDU).unwrap();
        assert!(f.changements().is_empty());
        assert_eq!([i64::MIN, 0, PARIS[1].0, PARIS[2].0, i64::MAX].map(|t| f.decalage_a(t)), [60; 5]);
        // Contrôle positif : le même Paris, en fuseau, change au printemps.
        let paris = construire(&ZoneDemandee::Iana("Europe/Paris".to_owned()), RENDU).unwrap();
        assert_eq!([PARIS[1].0 - 1, PARIS[1].0].map(|t| paris.decalage_a(t)), [60, 120]);
        // Hors des fuseaux de la Terre : refusé avec le nom de l'option.
        let e = construire(&ZoneDemandee::Constante(1081), RENDU).unwrap_err();
        assert!(e.message.starts_with("--decalage : "), "{}", e.message);
    }

    #[test]
    fn un_fuseau_a_demi_heure_et_un_fuseau_sans_changement() {
        // Lord Howe : retour à +10:30 le 4 avril 2026 (15:00 UTC le 4 : 660 → 630), puis +11 le 3 octobre (15:30 UTC).
        let l = construire(&ZoneDemandee::Iana("Australia/Lord_Howe".to_owned()), RENDU).unwrap();
        assert_eq!([1_775_314_800 - 1, 1_775_314_800].map(|t| l.decalage_a(t)), [660, 630]);
        assert_eq!([1_791_041_400 - 1, 1_791_041_400].map(|t| l.decalage_a(t)), [630, 660]);
        // Kolkata : +5:30 toute l'année.
        let k = construire(&ZoneDemandee::Iana("Asia/Kolkata".to_owned()), RENDU).unwrap();
        assert!(k.changements().is_empty());
        assert_eq!(k.decalage_a(RENDU), 330);
    }

    #[test]
    fn un_nom_inconnu_ou_qui_sort_du_dossier_est_refuse_avec_sa_phrase() {
        for faux in
            ["Europe/Inconnue", "Paris", "", "../../etc/passwd", "/etc/passwd", "Europe//Paris", "-x", "zone.tab"]
        {
            let e = construire(&ZoneDemandee::Iana(faux.to_owned()), RENDU).unwrap_err();
            assert_eq!(e.code, 2, "« {faux} »");
            assert!(e.message.starts_with(&format!("Fuseau inconnu : « {faux} »")), "« {faux} » : {}", e.message);
        }
        // Contrôle positif : un nom à trois segments et un nom à signe se lisent.
        assert!(nom_iana_valide("America/Argentina/Buenos_Aires"));
        assert!(nom_iana_valide("Etc/GMT+5"));
        assert!(nom_iana_valide("UTC"));
        assert!(!nom_iana_valide(&"a".repeat(NOM_MAX + 1)));
    }

    /// Une source fabriquée : `depart`, puis chaque `(instant, décalage)` de la liste.
    fn source(depart: i32, liste: Vec<(i64, i32)>) -> impl Fn(i64) -> Option<i32> {
        move |t| Some(liste.iter().rev().find(|&&(c, _)| c <= t).map_or(depart, |&(_, d)| d))
    }

    #[test]
    fn soixante_cinq_changements_referment_la_fenetre_avant_le_dernier() {
        // Un changement tous les quatre jours (96 h : le pas d'une heure les voit tous) : 200 en 800 jours.
        let liste: Vec<(i64, i32)> =
            (1..=200_i64).map(|i| (RENDU - FENETRE_S + i * 4 * 86_400, if i % 2 == 0 { 0 } else { 60 })).collect();
        let f = table(&source(0, liste.clone()), RENDU).unwrap();
        assert_eq!(f.changements().len(), MAX_CHANGEMENTS);
        assert_eq!(changements(&f), liste[..MAX_CHANGEMENTS]);
        // La fenêtre se referme juste avant le 65e changement : l'hôte ne peut pas y trouver un décalage faux.
        assert_eq!(f.fin_s(), liste[MAX_CHANGEMENTS].0 - 1);
        // Contrôle positif : soixante-quatre changements au juste passent entiers, fenêtre intacte.
        let juste = table(&source(0, liste[..MAX_CHANGEMENTS].to_vec()), RENDU).unwrap();
        assert_eq!(juste.changements().len(), MAX_CHANGEMENTS);
        assert_eq!(juste.fin_s(), RENDU + FENETRE_S);
    }

    #[test]
    fn deux_changements_dans_le_meme_pas_ne_se_perdent_pas() {
        // 10 minutes d'écart : la table des deux, jamais un seul.
        let a = RENDU + 5 * 86_400 + 1234;
        let f = table(&source(60, vec![(a, 120), (a + 600, 180)]), RENDU).unwrap();
        assert_eq!(changements(&f), [(a, 120), (a + 600, 180)]);
    }

    #[test]
    fn une_source_muette_est_refusee_avec_l_instant() {
        let e = table(&|t| if t > RENDU { None } else { Some(60) }, RENDU).unwrap_err();
        assert!(e.message.contains("ne dit pas son décalage"), "{}", e.message);
    }
}
