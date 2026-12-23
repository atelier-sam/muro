//! Les essais hostiles de la boîte (PLAN V2 § 2.3). Chaque borne est attaquée par le plugin d'essai (`tests/invite`), et
//! chaque attaque a son CONTRÔLE POSITIF : le même geste, à une dose qui doit passer. Une borne qui refuserait tout
//! ferait passer l'attaque ; elle ne passerait pas son contrôle.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use dashboard_plugin_hote::fuseau::FENETRE_S;
use dashboard_plugin_hote::service::servir;
use dashboard_plugin_hote::{
    Abandon, Changement, Echec, EchecHttp, ErreurPlugin, FinRendu, Fuseau, Horloge, Moteur, Rendu, ReponseHttp, Reseau,
    empreinte, rendre, rendre_a,
};
use serde_json::{Value, json};

// MARK: - Le plugin d'essai, compilé une fois par processus

/// Compile `tests/invite` pour `wasm32-unknown-unknown` et l'emballe en composant (ce que fera `dashboard-plugin build`).
fn construire_invite() -> Result<(PathBuf, String), String> {
    let manifeste = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/invite/Cargo.toml");
    let tmp = Path::new(env!("CARGO_TARGET_TMPDIR"));
    let cible = tmp.join("invite");
    let cargo = std::env::var_os("CARGO").unwrap_or_else(|| "cargo".into());
    let sortie = Command::new(cargo)
        .args(["build", "--release", "--offline", "--quiet", "--target", "wasm32-unknown-unknown", "--manifest-path"])
        .arg(&manifeste)
        .arg("--target-dir")
        .arg(&cible)
        // Une instrumentation de l'hôte (couverture, mutants) ne doit pas suivre jusque dans le plugin.
        .env_remove("RUSTFLAGS")
        .env_remove("CARGO_ENCODED_RUSTFLAGS")
        .output()
        .map_err(|e| format!("cargo ne se lance pas : {e}"))?;
    if !sortie.status.success() {
        return Err(format!("le plugin d'essai ne compile pas :\n{}", String::from_utf8_lossy(&sortie.stderr)));
    }
    let module = std::fs::read(cible.join("wasm32-unknown-unknown/release/dashboard_plugin_hote_invite.wasm"))
        .map_err(|e| format!("module introuvable : {e}"))?;
    let composant = wit_component::ComponentEncoder::default()
        .module(&module)
        .map_err(|e| format!("{e:#}"))?
        .validate(true)
        .encode()
        .map_err(|e| format!("{e:#}"))?;
    let chemin = tmp.join("invite.wasm");
    std::fs::write(&chemin, &composant).map_err(|e| e.to_string())?;
    Ok((chemin, empreinte(&composant)))
}

fn invite() -> &'static (PathBuf, String) {
    static INVITE: OnceLock<Result<(PathBuf, String), String>> = OnceLock::new();
    match INVITE.get_or_init(construire_invite) {
        Ok(i) => i,
        Err(e) => panic!("{e}"),
    }
}

fn moteur() -> &'static Arc<Moteur> {
    static MOTEUR: OnceLock<Arc<Moteur>> = OnceLock::new();
    MOTEUR.get_or_init(|| Arc::new(Moteur::nouveau().expect("le moteur démarre")))
}

/// Un dossier jetable, propre à un essai.
fn dossier(nom: &str) -> PathBuf {
    let d = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!("boite-{nom}-{}", std::process::id()));
    std::fs::create_dir_all(&d).unwrap();
    d
}

// MARK: - Un réseau en carton

type Reponse = Result<Result<ReponseHttp, EchecHttp>, Abandon>;
/// Une lecture vue par le faux réseau : numéro, URL, en-têtes, échéance.
type Lecture = (u32, String, Vec<String>, Instant);
/// Ce que le faux réseau répond, numéro et URL en main.
type Repondeur = Box<dyn FnMut(u32, &str) -> Reponse + Send>;

#[derive(Default, Clone)]
struct Trace {
    lectures: Arc<Mutex<Vec<Lecture>>>,
    journal: Arc<Mutex<Vec<String>>>,
}

struct Carton {
    trace: Trace,
    repondre: Repondeur,
}

impl Reseau for Carton {
    fn http_get(&mut self, numero: u32, url: &str, entetes: &[String], echeance: Instant) -> Reponse {
        self.trace.lectures.lock().unwrap().push((numero, url.to_owned(), entetes.to_vec(), echeance));
        (self.repondre)(numero, url)
    }

    fn journal(&mut self, ligne: &str) {
        self.trace.journal.lock().unwrap().push(ligne.to_owned());
    }
}

fn ok(statut: u16, corps: &str) -> Reponse {
    Ok(Ok(ReponseHttp { statut, entetes: vec![], corps: corps.as_bytes().to_vec() }))
}

/// Un fuseau de décalage constant : l'essai qui ne parle pas de changement d'heure.
fn constant(decalage: i32) -> Fuseau {
    Fuseau::constant(decalage).expect("un décalage constant est une table valide")
}

fn jouer_avec(
    config: &str,
    fuseau: Fuseau,
    repondre: impl FnMut(u32, &str) -> Reponse + Send + 'static,
) -> (Rendu, Trace) {
    let (chemin, sha) = invite();
    let module = moteur().charger(chemin, sha).expect("le plugin d'essai se charge");
    let trace = Trace::default();
    let carton = Carton { trace: trace.clone(), repondre: Box::new(repondre) };
    let rendu = rendre(moteur(), &module, config, fuseau, Box::new(carton), Arc::new(AtomicBool::new(false)));
    (rendu, trace)
}

fn jouer(config: &str) -> (Rendu, Trace) {
    jouer_avec(config, constant(0), |_, _| ok(200, "bonjour"))
}

fn reponse(rendu: &Rendu) -> &str {
    match &rendu.fin {
        FinRendu::Reponse(texte) => texte,
        autre => panic!("attendu une réponse, obtenu {autre:?}"),
    }
}

// MARK: - Le chemin nominal

#[test]
fn un_rendu_normal_lit_porte_son_entete_nomme_et_rend() {
    let (rendu, trace) = jouer("normal");
    assert_eq!(reponse(&rendu), "statut:200:corps:bonjour");
    assert_eq!(rendu.lectures, 1);
    let lectures = trace.lectures.lock().unwrap();
    assert_eq!(lectures.len(), 1);
    assert_eq!(lectures[0].0, 1);
    assert_eq!(lectures[0].1, "https://exemple.test/donnees");
    assert_eq!(lectures[0].2, ["authorization"]);
    assert_eq!(rendu.journal.as_deref(), Some("7 octets lus"));
}

#[test]
fn l_echeance_d_une_lecture_est_la_fin_des_trente_secondes() {
    // L'invité construit et chargé AVANT de prendre l'heure : sa construction par cargo (jusqu'à ~20 s au premier
    // essai) n'est pas dans le rendu, et la mesurer ferait tomber l'échéance à 49 s.
    let (chemin, sha) = invite();
    let module = moteur().charger(chemin, sha).expect("le plugin d'essai se charge");
    let trace = Trace::default();
    let carton = Carton { trace: trace.clone(), repondre: Box::new(|_, _| ok(200, "bonjour")) };
    let avant = Instant::now();
    let _ = rendre(moteur(), &module, "normal", constant(0), Box::new(carton), Arc::new(AtomicBool::new(false)));
    let echeance = trace.lectures.lock().unwrap()[0].3;
    // Le rendu commence juste après `avant` : son échéance tombe à 30 s et une fraction.
    let ecart = echeance.duration_since(avant);
    assert!(ecart >= Duration::from_secs(30) && ecart < Duration::from_secs(31), "échéance à {ecart:?}");
}

// MARK: - Le calcul

#[test]
fn une_boucle_sans_fin_est_arretee_a_deux_secondes_de_calcul() {
    let (rendu, _) = jouer("boucle");
    assert_eq!(rendu.fin, FinRendu::Echec(Echec::EcheanceCalcul));
    assert!(rendu.calcul >= Duration::from_secs(2), "calcul {:?}", rendu.calcul);
    assert!(rendu.duree < Duration::from_millis(2600), "durée {:?}", rendu.duree);
}

#[test]
fn l_attente_d_une_lecture_ne_compte_pas_dans_le_calcul() {
    // Contrôle positif du précédent : 2,3 s passées à attendre le réseau, et le rendu aboutit.
    let (rendu, _) = jouer_avec("normal", constant(0), |_, _| {
        thread::sleep(Duration::from_millis(2300));
        ok(200, "lent")
    });
    assert_eq!(reponse(&rendu), "statut:200:corps:lent");
    assert!(rendu.duree >= Duration::from_millis(2300));
    assert!(rendu.calcul < Duration::from_secs(1), "calcul {:?}", rendu.calcul);
}

#[test]
fn annuler_arrete_un_rendu_en_cours_en_moins_d_une_tranche() {
    let (chemin, sha) = invite();
    let module = moteur().charger(chemin, sha).unwrap();
    let annulation = Arc::new(AtomicBool::new(false));
    let drapeau = Arc::clone(&annulation);
    // L'heure où le drapeau est POSÉ, pas celle où le fil devait le poser : son sommeil s'étire aussi quand macOS
    // regroupe les réveils (200 ms demandés, 270 mesurés le 25/11), et le mesurer accuserait la boîte à tort.
    let pose = Arc::new(Mutex::new(None));
    let pose_fil = Arc::clone(&pose);
    thread::spawn(move || {
        thread::sleep(Duration::from_millis(200));
        *pose_fil.lock().unwrap() = Some(Instant::now());
        drapeau.store(true, Ordering::Relaxed);
    });
    let carton = Carton { trace: Trace::default(), repondre: Box::new(|_, _| ok(200, "")) };
    let rendu = rendre(moteur(), &module, "boucle", constant(0), Box::new(carton), annulation);
    let fin = Instant::now();
    assert_eq!(rendu.fin, FinRendu::Echec(Echec::Annule));
    let vu = fin.duration_since(pose.lock().unwrap().expect("le drapeau a été posé"));
    // Une tranche = un pas : 10 ms, jusqu'à ~90 ms étiré. 250 ms laisse de la marge sans couvrir l'ancien défaut
    // (5 pas par tranche : 300 à 450 ms Mac inactif).
    assert!(vu < Duration::from_millis(250), "annulation vue {vu:?} après la pose");
}

#[test]
fn une_annulation_posee_avant_le_rendu_l_arrete_au_premier_pas() {
    // Sans fil ni sommeil côté test : seul le pas de l'horloge compte. À 5 pas par tranche, Mac inactif, ce rendu
    // durait 328 ms (25/11/2026) ; à 1 pas, un pas étiré au plus.
    let (chemin, sha) = invite();
    let module = moteur().charger(chemin, sha).unwrap();
    let carton = Carton { trace: Trace::default(), repondre: Box::new(|_, _| ok(200, "")) };
    let rendu = rendre(moteur(), &module, "boucle", constant(0), Box::new(carton), Arc::new(AtomicBool::new(true)));
    assert_eq!(rendu.fin, FinRendu::Echec(Echec::Annule));
    assert!(rendu.duree < Duration::from_millis(250), "durée {:?}", rendu.duree);
}

// MARK: - La mémoire et la pile

#[test]
fn la_memoire_est_bornee_a_trente_deux_mo() {
    let (rendu, _) = jouer("alloue:40");
    assert_eq!(rendu.fin, FinRendu::Echec(Echec::Memoire));
}

#[test]
fn vingt_quatre_mo_passent() {
    let (rendu, _) = jouer("alloue:24");
    assert_eq!(reponse(&rendu), "alloue:24");
}

#[test]
fn une_recursion_sans_fin_epuise_la_pile() {
    let (rendu, _) = jouer("pile");
    assert_eq!(rendu.fin, FinRendu::Echec(Echec::Pile));
}

#[test]
fn mille_appels_imbriques_passent() {
    let (rendu, _) = jouer("pile:1000");
    assert_eq!(reponse(&rendu), "pile:1000");
}

// MARK: - Ce que le plugin rend

#[test]
fn une_reponse_de_plus_de_256_ko_est_refusee() {
    let (rendu, _) = jouer("geant:300");
    assert_eq!(rendu.fin, FinRendu::Echec(Echec::ReponseTropGrosse));
}

#[test]
fn une_reponse_de_200_ko_passe() {
    let (rendu, _) = jouer("geant:200");
    assert_eq!(reponse(&rendu).len(), 200 * 1024);
}

#[test]
fn un_piege_est_dit_comme_tel() {
    let (rendu, _) = jouer("piege");
    assert!(matches!(rendu.fin, FinRendu::Echec(Echec::Piege(_))), "{:?}", rendu.fin);
}

#[test]
fn l_erreur_du_plugin_passe_avec_son_cote_et_bornee() {
    let (rendu, _) = jouer("erreur");
    assert_eq!(rendu.fin, FinRendu::Erreur(ErreurPlugin::Service("le service a répondu 503".to_owned())));
    let (rendu, _) = jouer("erreur-longue");
    match rendu.fin {
        FinRendu::Erreur(ErreurPlugin::Configuration(t)) => assert_eq!(t.chars().count(), 200),
        autre => panic!("{autre:?}"),
    }
}

#[test]
fn une_configuration_de_plus_de_64_ko_est_refusee() {
    let (rendu, trace) = jouer(&"x".repeat(70 * 1024));
    assert_eq!(rendu.fin, FinRendu::Echec(Echec::ConfigTropGrosse));
    assert!(trace.lectures.lock().unwrap().is_empty());
}

// MARK: - Les lectures

#[test]
fn seize_lectures_au_plus_par_rendu() {
    let (rendu, trace) = jouer("lectures");
    assert_eq!(reponse(&rendu), "lectures:16:4");
    assert_eq!(trace.lectures.lock().unwrap().len(), 16);
}

#[test]
fn une_adresse_trop_longue_est_refusee_sans_atteindre_le_reseau() {
    let (rendu, trace) = jouer("url-longue");
    assert_eq!(reponse(&rendu), "refusee");
    assert!(trace.lectures.lock().unwrap().is_empty());
}

#[test]
fn neuf_entetes_nommes_sont_refuses_sans_atteindre_le_reseau() {
    let (rendu, trace) = jouer("trop-d-entetes");
    assert_eq!(reponse(&rendu), "refusee");
    assert!(trace.lectures.lock().unwrap().is_empty());
}

#[test]
fn des_noms_d_entetes_demesures_sont_refuses_sans_atteindre_le_reseau() {
    // 1 Mo de noms (un nom répété) : refusés à leur longueur, avant tout découpage.
    let (rendu, trace) = jouer("noms-geants:1024");
    assert_eq!(reponse(&rendu), "refusee");
    assert!(trace.lectures.lock().unwrap().is_empty());
}

#[test]
fn set_cookie_n_est_jamais_rendu_et_les_noms_sont_en_minuscules() {
    let (rendu, _) = jouer_avec("entetes", constant(0), |_, _| {
        Ok(Ok(ReponseHttp {
            statut: 200,
            entetes: vec![
                ("Content-Type".to_owned(), "text/plain".to_owned()),
                ("Set-Cookie".to_owned(), "session=abc".to_owned()),
                ("X-Rate".to_owned(), "1".to_owned()),
            ],
            corps: vec![],
        }))
    });
    assert_eq!(reponse(&rendu), "content-type,x-rate");
}

#[test]
fn un_corps_de_plus_d_un_mo_n_arrive_jamais_au_plugin() {
    let (rendu, _) = jouer_avec("echec-http", constant(0), |_, _| {
        Ok(Ok(ReponseHttp { statut: 200, entetes: vec![], corps: vec![b'a'; (1 << 20) + 1] }))
    });
    assert_eq!(reponse(&rendu), "trop-grosse");
}

#[test]
fn un_echec_rendu_par_l_application_arrive_au_plugin() {
    let (rendu, _) = jouer_avec("echec-http", constant(0), |_, _| Ok(Err(EchecHttp::Redirection(302))));
    assert_eq!(reponse(&rendu), "redirection");
}

#[test]
fn un_abandon_arrete_le_rendu_au_lieu_de_repondre() {
    let (rendu, _) = jouer_avec("normal", constant(0), |_, _| Err(Abandon::ApplicationPartie));
    assert_eq!(rendu.fin, FinRendu::Echec(Echec::ApplicationPartie));
    let (rendu, _) = jouer_avec("normal", constant(0), |_, _| Err(Abandon::EcheanceTotale));
    assert_eq!(rendu.fin, FinRendu::Echec(Echec::EcheanceTotale));
}

// MARK: - Journal, instance, heure

#[test]
fn le_journal_est_borne_a_cent_lignes_de_deux_cents_caracteres() {
    let (rendu, trace) = jouer("journal");
    assert_eq!(reponse(&rendu), "journal");
    let journal = trace.journal.lock().unwrap();
    assert_eq!(journal.len(), 100);
    assert!(journal.iter().all(|l| l.chars().count() == 200));
    assert!(rendu.journal.as_deref().is_some_and(|l| l.starts_with("099 ")));
}

#[test]
fn chaque_rendu_a_une_instance_neuve() {
    let (premier, _) = jouer("compteur");
    let (second, _) = jouer("compteur");
    assert_eq!(reponse(&premier), "compteur:1");
    assert_eq!(reponse(&second), "compteur:1");
}

#[test]
fn l_heure_murale_est_a_la_seconde_avec_le_decalage_donne() {
    let (rendu, _) = jouer_avec("heure", constant(60), |_, _| ok(200, ""));
    let maintenant = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs();
    let parties: Vec<&str> = reponse(&rendu).split(':').collect();
    assert_eq!(parties[0], "heure");
    let lue: u64 = parties[1].parse().unwrap();
    assert!(lue.abs_diff(maintenant) <= 2, "{lue} contre {maintenant}");
    assert_eq!(parties[2], "60");
}

#[test]
fn une_horloge_fixe_donne_son_heure_et_son_decalage_au_plugin() {
    // L'essai d'un auteur (`run --horloge`) : le 25 novembre 2026 à 9 h à New York, loin de l'heure du Mac.
    let (chemin, sha) = invite();
    let module = moteur().charger(chemin, sha).expect("le plugin d'essai se charge");
    let carton = Carton { trace: Trace::default(), repondre: Box::new(|_, _| ok(200, "")) };
    let horloge = Horloge::Fixe { epoque_s: 1_795_615_200, fuseau: constant(-300) };
    let rendu = rendre_a(moteur(), &module, "heure", horloge, Box::new(carton), Arc::new(AtomicBool::new(false)));
    assert_eq!(reponse(&rendu), "heure:1795615200:-300");
    // Contrôle positif : la même demande à l'heure du Mac ne rend pas cette heure-là.
    let (mac, _) = jouer_avec("heure", constant(-300), |_, _| ok(200, ""));
    assert_ne!(reponse(&mac), "heure:1795615200:-300");
}

// MARK: - Le fuseau entier (`decalage-a`)

/// Le 25 novembre 2026 à 12 h UTC : l'instant du rendu autour duquel les tables d'essai sont posées.
const RENDU_LE: i64 = 1_795_615_200;
/// Les changements d'heure de Paris dans la fenêtre de ±400 jours autour de `RENDU_LE`, relevés par `zdump -v
/// Europe/Paris` : l'instant où le NOUVEAU décalage commence.
const PARIS_HIVER_2025: i64 = 1_761_440_400; // 26/10/2025 01:00 UTC, 120 → 60
const PARIS_ETE_2026: i64 = 1_774_746_000; // 29/03/2026 01:00 UTC, 60 → 120
const PARIS_HIVER_2026: i64 = 1_792_890_000; // 25/10/2026 01:00 UTC, 120 → 60
const PARIS_ETE_2027: i64 = 1_806_195_600; // 28/03/2027 01:00 UTC, 60 → 120
const PARIS_HIVER_2027: i64 = 1_824_944_400; // 31/10/2027 01:00 UTC, 120 → 60

/// Paris, comme le Dashboard l'enverrait pour un rendu à `RENDU_LE` : l'été d'avant la fenêtre, puis ses cinq changements.
fn paris() -> Fuseau {
    let changement = |epoque_s, decalage_min| Changement { epoque_s, decalage_min };
    Fuseau::nouveau(
        RENDU_LE - FENETRE_S,
        RENDU_LE + FENETRE_S,
        120,
        vec![
            changement(PARIS_HIVER_2025, 60),
            changement(PARIS_ETE_2026, 120),
            changement(PARIS_HIVER_2026, 60),
            changement(PARIS_ETE_2027, 120),
            changement(PARIS_HIVER_2027, 60),
        ],
    )
    .expect("la table de Paris est valide")
}

/// Ce que `decalage-a` répond à `epoque_s`, la boîte rendant à `RENDU_LE` avec `fuseau`.
fn decalage_a_via_la_boite(fuseau: &Fuseau, epoque_s: i64) -> i32 {
    let (chemin, sha) = invite();
    let module = moteur().charger(chemin, sha).expect("le plugin d'essai se charge");
    let carton = Carton { trace: Trace::default(), repondre: Box::new(|_, _| ok(200, "")) };
    let horloge = Horloge::Fixe { epoque_s: RENDU_LE, fuseau: fuseau.clone() };
    let config = format!("decalage-a:{epoque_s}");
    let rendu = rendre_a(moteur(), &module, &config, horloge, Box::new(carton), Arc::new(AtomicBool::new(false)));
    let attendu = format!("decalage-a:{epoque_s}:");
    reponse(&rendu).strip_prefix(&attendu).and_then(|d| d.parse().ok()).expect("la réponse de decalage-a se lit")
}

#[test]
fn decalage_a_donne_le_decalage_d_avant_pendant_et_apres_un_changement() {
    let p = paris();
    // Au changement d'été de 2026 : la seconde d'avant est à l'heure d'hiver, la seconde même à l'heure d'été.
    assert_eq!(decalage_a_via_la_boite(&p, PARIS_ETE_2026 - 1), 60);
    assert_eq!(decalage_a_via_la_boite(&p, PARIS_ETE_2026), 120);
    // Pendant l'été, jusqu'à la seconde d'avant le retour.
    assert_eq!(decalage_a_via_la_boite(&p, (PARIS_ETE_2026 + PARIS_HIVER_2026) / 2), 120);
    assert_eq!(decalage_a_via_la_boite(&p, PARIS_HIVER_2026 - 1), 120);
    // Au retour d'hiver : le décalage de l'hiver, et il tient jusqu'au printemps suivant.
    assert_eq!(decalage_a_via_la_boite(&p, PARIS_HIVER_2026), 60);
    assert_eq!(decalage_a_via_la_boite(&p, RENDU_LE), 60);
    assert_eq!(decalage_a_via_la_boite(&p, PARIS_ETE_2027 - 1), 60);
    // Le décalage du début de fenêtre vaut jusqu'au premier changement.
    assert_eq!(decalage_a_via_la_boite(&p, RENDU_LE - FENETRE_S), 120);
    assert_eq!(decalage_a_via_la_boite(&p, PARIS_HIVER_2025 - 1), 120);
    assert_eq!(decalage_a_via_la_boite(&p, PARIS_HIVER_2025), 60);
}

#[test]
fn decalage_a_hors_fenetre_donne_le_decalage_de_la_borne_la_plus_proche() {
    let p = paris();
    // Avant la fenêtre : le décalage du début, quelle que soit la distance. Après : celui de la fin.
    for avant in [RENDU_LE - FENETRE_S - 1, RENDU_LE - FENETRE_S - 30 * 86_400, 0, -86_400 * 365 * 50] {
        assert_eq!(decalage_a_via_la_boite(&p, avant), 120, "avant la fenêtre : {avant}");
    }
    for apres in [RENDU_LE + FENETRE_S + 1, RENDU_LE + FENETRE_S + 400 * 86_400, i64::MAX] {
        assert_eq!(decalage_a_via_la_boite(&p, apres), 60, "après la fenêtre : {apres}");
    }
    // Contrôle positif : un fuseau constant donne son décalage partout, dedans comme dehors.
    for t in [i64::MIN, 0, RENDU_LE, i64::MAX] {
        assert_eq!(decalage_a_via_la_boite(&constant(-180), t), -180, "{t}");
    }
}

#[test]
fn l_heure_murale_et_decalage_a_ont_une_seule_source() {
    // Horloge fixe, de part et d'autre d'un changement : le décalage de l'instant est celui de `decalage-a` à ce même instant.
    for epoque_s in [PARIS_ETE_2026 - 1, PARIS_ETE_2026, PARIS_HIVER_2026 - 1, PARIS_HIVER_2026, RENDU_LE] {
        let (chemin, sha) = invite();
        let module = moteur().charger(chemin, sha).expect("le plugin d'essai se charge");
        let carton = Carton { trace: Trace::default(), repondre: Box::new(|_, _| ok(200, "")) };
        let horloge = Horloge::Fixe { epoque_s, fuseau: paris() };
        let rendu = rendre_a(
            moteur(),
            &module,
            "heure-et-decalage-a",
            horloge,
            Box::new(carton),
            Arc::new(AtomicBool::new(false)),
        );
        let attendu = paris().decalage_a(epoque_s);
        assert_eq!(reponse(&rendu), format!("heure:{epoque_s}:{attendu}:{attendu}"));
    }
    // À l'heure du Mac, la même égalité tient, quelle que soit l'heure où l'essai passe.
    let (mac, _) = jouer_avec("heure-et-decalage-a", paris(), |_, _| ok(200, ""));
    let parties: Vec<&str> = reponse(&mac).split(':').collect();
    assert_eq!(parties.len(), 4, "{parties:?}");
    assert_eq!(parties[2], parties[3]);
    let lue: i64 = parties[1].parse().unwrap();
    assert_eq!(parties[2].parse::<i32>().unwrap(), paris().decalage_a(lue));
}

// MARK: - Le chargement

#[test]
fn une_empreinte_fausse_ou_mal_formee_est_refusee() {
    let (chemin, sha) = invite();
    let d = dossier("empreinte");
    let copie = d.join("plugin.wasm");
    std::fs::copy(chemin, &copie).unwrap();
    let fausse = "0".repeat(64);
    assert_eq!(moteur().charger(&copie, &fausse).err(), Some(Echec::Empreinte));
    assert_eq!(moteur().charger(&copie, "zz").err(), Some(Echec::Empreinte));
    // Contrôle positif : la bonne empreinte, en majuscules, passe.
    assert!(moteur().charger(&copie, &sha.to_ascii_uppercase()).is_ok());
}

#[test]
fn un_module_deja_compile_est_resservi_sans_relire_le_fichier() {
    let (chemin, sha) = invite();
    let d = dossier("cache");
    let copie = d.join("plugin.wasm");
    std::fs::copy(chemin, &copie).unwrap();
    let premier = moteur().charger(&copie, sha).unwrap();
    std::fs::remove_file(&copie).unwrap();
    let second = moteur().charger(&copie, sha).unwrap();
    assert!(Arc::ptr_eq(&premier, &second));
}

#[test]
fn un_module_de_plus_de_16_mo_est_refuse_sans_tout_lire() {
    let d = dossier("gros");
    let gros = d.join("gros.wasm");
    std::fs::write(&gros, vec![0u8; (16 << 20) + 1]).unwrap();
    match moteur().charger(&gros, &"1".repeat(64)) {
        Err(Echec::ModuleIllisible(raison)) => assert!(raison.contains("16 Mo"), "{raison}"),
        autre => panic!("{:?}", autre.err()),
    }
}

/// Écrit `octets` dans un fichier jetable et le charge sous sa vraie empreinte.
fn charger_octets(nom: &str, octets: &[u8]) -> Result<(), Echec> {
    let d = dossier(nom);
    let f = d.join("module.wasm");
    std::fs::write(&f, octets).unwrap();
    moteur().charger(&f, &empreinte(octets)).map(|_| ())
}

#[test]
fn des_octets_qui_ne_sont_pas_un_composant_sont_invalides() {
    assert!(matches!(charger_octets("invalide", b"pas du wasm"), Err(Echec::ModuleInvalide(_))));
}

/// Un composant qui importe l'instance `nom` (une fonction `journal: func(message: string)`) et n'exporte rien ; sans
/// `nom`, un composant vide.
fn composant_qui_importe(nom: Option<&str>) -> Vec<u8> {
    use wasm_encoder::{
        Component, ComponentImportSection, ComponentTypeRef, ComponentTypeSection, InstanceType, PrimitiveValType,
    };
    let mut composant = Component::new();
    if let Some(nom) = nom {
        let mut instance = InstanceType::new();
        instance.ty().function().params([("message", PrimitiveValType::String)]).result(None);
        instance.export("journal", ComponentTypeRef::Func(0));
        let mut types = ComponentTypeSection::new();
        types.instance(&instance);
        composant.section(&types);
        let mut imports = ComponentImportSection::new();
        imports.import(nom, ComponentTypeRef::Instance(0));
        composant.section(&imports);
    }
    composant.finish()
}

#[test]
fn un_composant_qui_demande_le_systeme_de_fichiers_est_refuse_avant_instanciation() {
    let composant = composant_qui_importe(Some("wasi:filesystem/types@0.2.6"));
    assert_eq!(
        charger_octets("fichiers", &composant),
        Err(Echec::AccesRefuse(vec!["wasi:filesystem/types@0.2.6".to_owned()]))
    );
}

#[test]
fn un_composant_sans_import_ni_rendre_est_invalide_et_pas_refuse() {
    // Contrôle positif du précédent : la garde des imports ne refuse pas ce qui n'importe rien.
    assert!(matches!(charger_octets("vide", &composant_qui_importe(None)), Err(Echec::ModuleInvalide(_))));
}

#[test]
fn un_composant_qui_n_importe_que_le_contrat_passe_la_garde_des_imports() {
    // Second contrôle positif : l'import exact du contrat n'est ni refusé ni « plus récent » ; l'échec qui reste est
    // l'absence de `rendre` (et la forme de `hote` qui ne correspond pas à celle de l'hôte).
    let composant = composant_qui_importe(Some("dashboard:plugin/hote@2.0.0"));
    assert!(matches!(charger_octets("contrat", &composant), Err(Echec::ModuleInvalide(_))));
}

#[test]
fn un_composant_ecrit_pour_un_contrat_plus_recent_est_dit() {
    let composant = composant_qui_importe(Some("dashboard:plugin/hote@2.1.0"));
    assert_eq!(
        charger_octets("recent", &composant),
        Err(Echec::VersionPlusRecente("dashboard:plugin/hote@2.1.0".to_owned()))
    );
}

// MARK: - Le service, de bout en bout sur un tuyau

struct Service {
    vers_hote: std::io::PipeWriter,
    lignes: Receiver<Value>,
    fil: thread::JoinHandle<std::io::Result<()>>,
}

impl Service {
    fn lancer() -> Self {
        // L'invité compilé d'avance dans le moteur partagé : chaque `lire` (15 s au plus) mesure le service, pas
        // cranelift en debug. Sans cela, sa compilation dans le fil du rendu dépassait l'attente sur un Mac chargé, V2
        // comme V3 (25/11 : un échec sur deux à charge égale).
        let (chemin, sha) = invite();
        moteur().charger(chemin, sha).unwrap();
        let (entree_hote, vers_hote) = std::io::pipe().unwrap();
        let (depuis_hote, sortie_hote) = std::io::pipe().unwrap();
        let moteur = Arc::clone(moteur());
        let fil = thread::spawn(move || servir(BufReader::new(entree_hote), sortie_hote, moteur));
        let (envoi, lignes) = mpsc::channel();
        thread::spawn(move || {
            for ligne in BufReader::new(depuis_hote).lines() {
                let Ok(ligne) = ligne else { return };
                if envoi.send(serde_json::from_str::<Value>(&ligne).unwrap()).is_err() {
                    return;
                }
            }
        });
        let service = Self { vers_hote, lignes, fil };
        let pret = service.lire();
        assert_eq!(pret["type"], "pret");
        assert_eq!(pret["wit"], "dashboard:plugin@2.0.0");
        service
    }

    fn envoyer(&mut self, message: &Value) {
        let mut ligne = serde_json::to_vec(message).unwrap();
        ligne.push(b'\n');
        self.vers_hote.write_all(&ligne).unwrap();
    }

    fn envoyer_brut(&mut self, texte: &str) {
        self.vers_hote.write_all(texte.as_bytes()).unwrap();
    }

    fn lire(&self) -> Value {
        self.lignes.recv_timeout(Duration::from_secs(15)).expect("une ligne de l'hôte")
    }

    fn rendre(&mut self, id: u64, config: &str) {
        let (chemin, sha) = invite();
        self.envoyer(&json!({
            "op":"rendre","id":id,"module":chemin,"sha256":sha,"config":config,
            "fuseau":{"debut_s":1_763_000_000,"fin_s":1_832_000_000,"decalage_debut_min":60,"changements":[]}
        }));
    }

    fn quitter(mut self) {
        self.envoyer(&json!({"op":"quitter"}));
        self.fil.join().unwrap().unwrap();
    }
}

#[test]
fn le_service_relaie_une_lecture_et_rend_la_fin() {
    let mut s = Service::lancer();
    s.rendre(1, "normal");
    let http = s.lire();
    assert_eq!(
        http,
        json!({"type":"http","id":1,"lecture":1,"url":"https://exemple.test/donnees","entetes":["authorization"]})
    );
    s.envoyer(&json!({"op":"http","id":1,"lecture":1,"resultat":{"type":"reponse","statut":200,"entetes":[],"corps_b64":"Ym9uam91cg=="}}));
    assert_eq!(s.lire(), json!({"type":"journal","id":1,"message":"7 octets lus"}));
    let fin = s.lire();
    assert_eq!(fin["type"], "fin");
    assert_eq!(fin["id"], 1);
    assert_eq!(fin["resultat"], json!({"type":"reponse","texte":"statut:200:corps:bonjour"}));
    assert_eq!(fin["lectures"], 1);
    s.quitter();
}

#[test]
fn le_service_refuse_un_doublon_et_un_troisieme_rendu_puis_annule() {
    let mut s = Service::lancer();
    s.rendre(1, "boucle");
    s.rendre(2, "boucle");
    s.rendre(1, "normal");
    let doublon = s.lire();
    assert_eq!((doublon["id"].clone(), doublon["resultat"]["cause"].clone()), (json!(1), json!("doublon")));
    s.rendre(3, "normal");
    let occupe = s.lire();
    assert_eq!((occupe["id"].clone(), occupe["resultat"]["cause"].clone()), (json!(3), json!("occupe")));
    s.envoyer(&json!({"op":"annuler","id":1}));
    s.envoyer(&json!({"op":"annuler","id":2}));
    let mut annules = [s.lire(), s.lire()].map(|f| (f["id"].as_u64().unwrap(), f["resultat"]["cause"].clone()));
    annules.sort_by_key(|a| a.0);
    assert_eq!(annules, [(1, json!("annule")), (2, json!("annule"))]);
    // Contrôle positif : la place libérée, un rendu repart sous un numéro déjà servi.
    s.rendre(1, "compteur");
    assert_eq!(s.lire()["resultat"], json!({"type":"reponse","texte":"compteur:1"}));
    s.quitter();
}

#[test]
fn une_ligne_illisible_est_dite_sans_etre_repetee() {
    let mut s = Service::lancer();
    s.envoyer_brut("{\"op\":\"rendre\",\"jeton\":\"SECRET-123\"\n");
    let protocole = s.lire();
    assert_eq!(protocole["type"], "protocole");
    assert!(!protocole["detail"].as_str().unwrap().contains("SECRET-123"), "{protocole}");
    // Le service sert toujours.
    s.rendre(4, "compteur");
    assert_eq!(s.lire()["resultat"]["texte"], "compteur:1");
    s.quitter();
}

#[test]
fn le_service_refuse_une_table_de_fuseau_invalide_avec_sa_raison_et_continue_de_servir() {
    let mut s = Service::lancer();
    let (chemin, sha) = invite();
    // Deux changements dans le désordre : la ligne entière est refusée, la raison est dite en phrase.
    s.envoyer(&json!({
        "op":"rendre","id":1,"module":chemin,"sha256":sha,"config":"compteur",
        "fuseau":{"debut_s":0,"fin_s":1_000,"decalage_debut_min":60,
                  "changements":[{"epoque_s":500,"decalage_min":120},{"epoque_s":400,"decalage_min":60}]}
    }));
    let protocole = s.lire();
    assert_eq!(protocole["type"], "protocole");
    let detail = protocole["detail"].as_str().unwrap();
    assert!(detail.contains("ne suit pas strictement le précédent"), "{detail}");
    // Contrôle positif : le service sert toujours, et une table valide passe.
    s.rendre(2, "compteur");
    assert_eq!(s.lire()["resultat"]["texte"], "compteur:1");
    s.quitter();
}

#[test]
fn la_fin_de_l_entree_arrete_le_service_et_ses_rendus() {
    // L'invité est déjà compilé dans le moteur partagé (`Service::lancer`) : la seconde mesure l'arrêt, pas cranelift.
    // Sans cela, le fil du rendu compilait encore quand l'entrée se fermait (en debug, 38 essais en parallèle : 1,44 s
    // mesurées le 25/11).
    let mut s = Service::lancer();
    s.rendre(1, "boucle");
    let debut = Instant::now();
    let Service { vers_hote, lignes, fil } = s;
    drop(vers_hote);
    fil.join().unwrap().unwrap();
    let fin = lignes.recv_timeout(Duration::from_secs(2)).expect("la fin du rendu annulé");
    assert_eq!(fin["resultat"]["cause"], "annule");
    assert!(debut.elapsed() < Duration::from_secs(1), "{:?}", debut.elapsed());
}

#[test]
fn une_reponse_tardive_a_un_rendu_fini_se_perd_sans_bruit() {
    let mut s = Service::lancer();
    s.envoyer(&json!({"op":"http","id":99,"lecture":1,"resultat":{"type":"delai-depasse"}}));
    s.rendre(5, "compteur");
    // La première ligne est la fin du rendu : rien n'a été dit de la réponse orpheline.
    assert_eq!(s.lire()["resultat"]["texte"], "compteur:1");
    s.quitter();
}
