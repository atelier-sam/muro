//! Les exemples wasm du kit passent la commande de bout en bout, comme un auteur les jouerait : `build` (cargo,
//! composant, jugement par la boîte) puis `run` dans la MÊME boîte que l'app.
//!
//! Home Assistant est rendu sur ses réponses enregistrées (`essai/reponses.json`), puis contre un faux Home Assistant en
//! boucle locale : le jeton part dans l'en-tête `Authorization`, jamais dans le module ni dans ce que la commande écrit.
//! Le flux RSS est rendu sur ses réponses enregistrées. La caisse Square aussi, à l'heure fixe où elles ont été
//! enregistrées (`--horloge`) : ses adresses dépendent du jour. Aucun vrai serveur n'est joint.
//!
//! Le programme est lancé pour de vrai (`CARGO_BIN_EXE_dashboard-plugin`) : son environnement (jetons, cargo) est le
//! sien, pas celui du processus de test.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use std::io::{BufRead, BufReader, Write};
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::{Arc, Mutex, OnceLock, PoisonError, RwLock};
use std::thread;

use commun::texte;

const EXEMPLES: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../exemples");
const PDK: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../dashboard-plugin-pdk");
const JETON: &str = "DASHBOARD_SECRET_HA_TOKEN";

/// Un `build` écrit, toute autre commande lit : aucun rendu ne se chronomètre pendant qu'un cargo construit en release
/// (LTO, une seule unité de code). La borne de calcul de la boîte est une durée MURALE (2 s, attente des lectures
/// retirée) : avec un troisième exemple, deux constructions en parallèle ont fait dépasser à Home Assistant sa borne,
/// qu'il tient seul. Les rendus restent parallèles entre eux ; les constructions passent une à une.
static CONSTRUCTION: RwLock<()> = RwLock::new(());

/// Lance la commande. `CARGO_TARGET_DIR` est partagé : le second exemple ne recompile pas le pdk.
fn cli(args: &[&str], env: &[(&str, &str)]) -> (i32, String, String) {
    let construit = args.first() == Some(&"build");
    let _ecriture = construit.then(|| CONSTRUCTION.write().unwrap_or_else(PoisonError::into_inner));
    let _lecture = (!construit).then(|| CONSTRUCTION.read().unwrap_or_else(PoisonError::into_inner));
    let sortie = Command::new(env!("CARGO_BIN_EXE_dashboard-plugin"))
        .args(args)
        // Une instrumentation du kit (couverture, mutants) ne doit pas suivre jusque dans le module construit.
        .env_remove("RUSTFLAGS")
        .env_remove("CARGO_ENCODED_RUSTFLAGS")
        .env("CARGO_TARGET_DIR", Path::new(env!("CARGO_TARGET_TMPDIR")).join("exemples-wasm-cible"))
        .env_remove(JETON)
        .envs(env.iter().copied())
        .output()
        .unwrap();
    (
        sortie.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&sortie.stdout).into_owned(),
        String::from_utf8_lossy(&sortie.stderr).into_owned(),
    )
}

fn copier(de: &Path, vers: &Path) {
    std::fs::create_dir_all(vers).unwrap();
    for e in std::fs::read_dir(de).unwrap() {
        let e = e.unwrap();
        let nom = e.file_name();
        if nom == "target" || Path::new(&nom).extension().is_some_and(|x| x == "wasm") {
            continue;
        }
        let genre = e.file_type().unwrap();
        if genre.is_dir() {
            copier(&e.path(), &vers.join(&nom));
        } else if genre.is_file() {
            std::fs::copy(e.path(), vers.join(&nom)).unwrap();
        }
    }
}

/// L'exemple copié hors des sources (`build` écrit le module à côté du manifeste), son pdk désigné par un chemin
/// absolu à la place du chemin relatif du dépôt. Le chemin relatif est EXIGÉ : un exemple qui désignerait un autre pdk
/// ne serait plus celui que ce test prouve.
fn copie(nom: &str) -> PathBuf {
    let d = Path::new(env!("CARGO_TARGET_TMPDIR")).join("exemples-wasm").join(nom);
    let _ = std::fs::remove_dir_all(&d);
    copier(&Path::new(EXEMPLES).join(nom), &d);
    let toml = std::fs::read_to_string(d.join("Cargo.toml")).unwrap();
    let relatif = r#"path = "../../crates/dashboard-plugin-pdk""#;
    assert!(toml.contains(relatif), "le Cargo.toml de {nom} ne désigne plus le pdk du dépôt");
    let pdk = std::fs::canonicalize(PDK).unwrap();
    std::fs::write(d.join("Cargo.toml"), toml.replace(relatif, &format!("path = {:?}", texte(&pdk)))).unwrap();
    d
}

/// L'exemple construit, une fois par processus : son dossier et ce que `build` a dit.
fn construire(nom: &str) -> (PathBuf, String) {
    let d = copie(nom);
    let (code, out, err) = cli(&["build", texte(&d), "--hors-ligne"], &[]);
    assert_eq!(code, 0, "{nom} ne se construit pas :\n{out}{err}");
    (d, out)
}

fn home_assistant() -> &'static (PathBuf, String) {
    static FAIT: OnceLock<(PathBuf, String)> = OnceLock::new();
    FAIT.get_or_init(|| construire("home-assistant"))
}

fn flux_rss() -> &'static (PathBuf, String) {
    static FAIT: OnceLock<(PathBuf, String)> = OnceLock::new();
    FAIT.get_or_init(|| construire("flux-rss"))
}

fn square_caisse() -> &'static (PathBuf, String) {
    static FAIT: OnceLock<(PathBuf, String)> = OnceLock::new();
    FAIT.get_or_init(|| construire("square-caisse"))
}

fn reponses(d: &Path) -> String {
    texte(&d.join("essai/reponses.json")).to_owned()
}

/// Les réglages d'une maison entière, sur le serveur enregistré.
const MAISON: [&str; 12] = [
    "--reglage",
    "serveur=maison.local:8123",
    "--reglage",
    "lampe=light.salon",
    "--reglage",
    "prise=switch.bureau",
    "--reglage",
    "capteur=sensor.temperature_salon",
    "--reglage",
    "scene_calme=scene.calme",
    "--reglage",
    "scene_soiree=scene.soiree",
];

fn run_ha(reglages: &[&str], env: &[(&str, &str)]) -> (i32, String, String) {
    let (d, _) = home_assistant();
    let r = reponses(d);
    let mut args = vec!["run", texte(d), "--reponses", &r];
    args.extend_from_slice(reglages);
    cli(&args, env)
}

// MARK: - Home Assistant, réponses enregistrées

#[test]
fn home_assistant_se_construit_et_dit_son_empreinte() {
    let (d, out) = home_assistant();
    assert!(d.join("home-assistant.wasm").is_file(), "{out}");
    let empreinte = sha256_du_module(&d.join("home-assistant.wasm"));
    assert!(out.contains(&empreinte), "l'empreinte dite est celle du module écrit :\n{out}");
}

#[test]
fn home_assistant_dessine_la_maison_et_ses_objets_pilotables() {
    let (code, out, err) = run_ha(&MAISON, &[]);
    assert_eq!(code, 0, "{out}{err}");
    for attendu in [
        "Statut      ok",
        "Données     list : 3 ligne(s), titre « Maison »",
        "              - Lampe du salon | 63 %",
        "              - Prise du bureau | Éteinte",
        "              - Température du salon | 21,5\u{a0}°C",
        "Objets      4 élément(s) riche(s)",
        "              - « Lampe du salon » (variateur, entité light.salon) : commandes basculer_lampe, regler_lampe",
        "              - « Prise du bureau » (interrupteur, entité switch.bureau) : commandes basculer_prise",
        "              - « Température du salon » (accessoire, entité sensor.temperature_salon) : aucun geste",
        "              - « Ambiances » (scene) : commandes scene_calme, scene_soiree",
    ] {
        assert!(out.lines().any(|l| l == attendu), "ligne attendue « {attendu} » :\n{out}");
    }
    // Trois lectures, chacune avec l'en-tête du jeton NOMMÉ, jamais rempli.
    assert_eq!(out.matches("[en-têtes : authorization] → 200,").count(), 3, "{out}");
    assert!(!out.contains("jeton-des-reponses-enregistrees") && !out.contains("Bearer"), "{out}");
}

#[test]
fn une_entite_absente_ou_indisponible_a_sa_ligne_ambre() {
    let (code, out, err) = run_ha(
        &[
            "--reglage",
            "serveur=maison.local:8123",
            "--reglage",
            "lampe=light.salon",
            "--reglage",
            "prise=switch.cave",
            "--reglage",
            "capteur=sensor.cave",
        ],
        &[],
    );
    assert_eq!(code, 0, "un état ambre n'est pas un défaut du plugin : {out}{err}");
    for attendu in [
        "Statut      warn",
        "              - switch.cave | Introuvable | warn",
        "              - Cave | Indisponible | warn",
        // La lampe seule : une entité introuvable ou indisponible a sa ligne ambre et AUCUN objet (`etat::carte` : on
        // ne pilote pas ce qu'on ne voit pas), et sans réglage de scène, pas de bloc « Ambiances ».
        "Objets      1 élément(s) riche(s)",
        "              - « Lampe du salon » (variateur, entité light.salon) : commandes basculer_lampe, regler_lampe",
    ] {
        assert!(out.lines().any(|l| l == attendu), "ligne attendue « {attendu} » :\n{out}");
    }
    for absent in ["entité switch.cave", "entité sensor.cave", "« Ambiances »"] {
        assert!(!out.contains(absent), "« {absent} » n'a pas d'objet : {out}");
    }
}

#[test]
fn un_jeton_refuse_dit_quoi_faire_avec_les_lectures_faites() {
    let (code, out, err) = run_ha(&["--reglage", "serveur=nas.local:8123", "--reglage", "lampe=light.salon"], &[]);
    assert_eq!(code, 1, "{out}{err}");
    assert!(err.contains("Home Assistant refuse le jeton (401)"), "{err}");
    assert!(err.contains("Lectures faites :\n  1. GET http://nas.local:8123/api/states/light.salon"), "{err}");
}

#[test]
fn un_reglage_qui_n_est_pas_une_entite_se_dit_par_son_nom() {
    let (code, out, err) = run_ha(&["--reglage", "serveur=maison.local:8123", "--reglage", "lampe=salon"], &[]);
    assert_eq!(code, 1, "{out}{err}");
    assert!(err.contains("« lampe » attend une entité light."), "{err}");
}

// MARK: - Home Assistant, faux serveur en boucle locale

/// Ce que le faux serveur a vu : le chemin demandé et l'en-tête `Authorization` reçu.
type Vues = Arc<Mutex<Vec<(String, Option<String>)>>>;

/// Un faux Home Assistant sur 127.0.0.1 : il répond `light.salon` (l'état enregistré de l'exemple) à qui porte
/// `Bearer <jeton>`, 404 à toute autre entité, 401 à tout autre jeton. Chaque requête est notée.
fn faux_home_assistant(jeton: &'static str) -> (u16, Vues) {
    let ecoute = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = ecoute.local_addr().unwrap().port();
    let vues: Vues = Arc::new(Mutex::new(Vec::new()));
    let notees = Arc::clone(&vues);
    let etat = std::fs::read_to_string(Path::new(EXEMPLES).join("home-assistant/essai/salon.json")).unwrap();
    thread::spawn(move || {
        for flux in ecoute.incoming() {
            let Ok(mut flux) = flux else { return };
            let mut lecteur = BufReader::new(flux.try_clone().unwrap());
            let mut premiere = String::new();
            if lecteur.read_line(&mut premiere).is_err() {
                continue;
            }
            let chemin = premiere.split_whitespace().nth(1).unwrap_or_default().to_owned();
            let mut autorisation = None;
            loop {
                let mut l = String::new();
                if lecteur.read_line(&mut l).unwrap_or(0) == 0 || l == "\r\n" {
                    break;
                }
                if let Some((nom, valeur)) = l.split_once(':')
                    && nom.eq_ignore_ascii_case("authorization")
                {
                    autorisation = Some(valeur.trim().to_owned());
                }
            }
            let attendu = format!("Bearer {jeton}");
            let (statut, corps) = if autorisation.as_deref() != Some(attendu.as_str()) {
                ("401 Unauthorized", "401: Unauthorized".to_owned())
            } else if chemin == "/api/states/light.salon" {
                ("200 OK", etat.clone())
            } else {
                ("404 Not Found", r#"{"message": "Entity not found."}"#.to_owned())
            };
            notees.lock().unwrap_or_else(PoisonError::into_inner).push((chemin, autorisation));
            let _ = write!(
                flux,
                "HTTP/1.1 {statut}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{corps}",
                corps.len()
            );
        }
    });
    (port, vues)
}

#[test]
fn home_assistant_lit_un_vrai_serveur_le_jeton_dans_l_en_tete_seulement() {
    let (d, _) = home_assistant();
    let secret = "jeton-d-essai-7f3a91";
    let (port, vues) = faux_home_assistant(secret);
    let serveur = format!("serveur=127.0.0.1:{port}");
    let args = ["run", texte(d), "--reglage", &serveur, "--reglage", "lampe=light.salon"];

    let (code, out, err) = cli(&args, &[(JETON, secret)]);
    assert_eq!(code, 0, "{out}{err}");
    assert!(out.lines().any(|l| l == "              - Lampe du salon | 63 %"), "{out}");
    assert!(!out.contains(secret) && !err.contains(secret), "le jeton ne s'écrit jamais : {out}{err}");
    assert_eq!(
        *vues.lock().unwrap(),
        vec![("/api/states/light.salon".to_owned(), Some(format!("Bearer {secret}")))],
        "une seule lecture, le jeton du manifeste dans son en-tête"
    );

    // Un autre jeton : le serveur répond 401 et le plugin dit quoi faire.
    let (code, out, err) = cli(&args, &[(JETON, "un-autre-jeton")]);
    assert_eq!(code, 1, "{out}{err}");
    assert!(err.contains("Home Assistant refuse le jeton (401)"), "{err}");

    // Sans jeton : la lecture est refusée AVANT de partir, et la commande nomme la variable à poser.
    let (code, out, err) = cli(&args, &[]);
    assert_eq!(code, 1, "{out}{err}");
    assert!(err.contains(JETON), "{err}");
    assert_eq!(vues.lock().unwrap().len(), 2, "rien n'est parti sans jeton");
}

// MARK: - Flux RSS

fn run_rss(chemin: &str) -> (i32, String, String) {
    let (d, _) = flux_rss();
    let r = reponses(d);
    let chemin = format!("chemin={chemin}");
    cli(&["run", texte(d), "--reponses", &r, "--reglage", "site=carnet.exemple.fr", "--reglage", &chemin], &[])
}

#[test]
fn flux_rss_se_construit_et_lit_un_flux_rss_et_un_flux_atom() {
    assert!(flux_rss().0.join("flux-rss.wasm").is_file(), "{}", flux_rss().1);
    for chemin in ["/feed.xml", "/atom.xml"] {
        let (code, out, err) = run_rss(chemin);
        assert_eq!(code, 0, "{chemin} : {out}{err}");
        assert!(out.contains("Statut      ok") && out.contains("Données     list : "), "{chemin} : {out}");
        assert!(out.contains(&format!("GET https://carnet.exemple.fr{chemin} → 200,")), "{chemin} : {out}");
    }
}

#[test]
fn flux_rss_dit_ce_qui_n_est_pas_un_flux() {
    for (chemin, attendu) in [
        ("/page.html", "pas un flux"),
        ("/ancien.xml", "301"),
        ("/disparu.xml", "404"),
        ("/lent.xml", "pas répondu à temps"),
    ] {
        let (code, out, err) = run_rss(chemin);
        assert_eq!(code, 1, "{chemin} : {out}{err}");
        assert!(err.contains(attendu), "{chemin} : « {attendu} » attendu dans :\n{err}");
    }
}

// MARK: - Caisse Square

/// L'heure des réponses enregistrées : mercredi 25 novembre 2026, 15 h à Paris.
const HORLOGE_CAISSE: &str = "1795615200";

fn run_caisse(horloge: &str, reglages: &[&str]) -> (i32, String, String) {
    run_caisse_dans(horloge, &["--decalage", "60"], reglages)
}

/// Comme `run_caisse`, avec le fuseau (`--decalage N` ou `--fuseau ZONE`) que l'essai choisit.
fn run_caisse_dans(horloge: &str, zone: &[&str], reglages: &[&str]) -> (i32, String, String) {
    let (d, _) = square_caisse();
    let r = reponses(d);
    let mut args = vec!["run", texte(d), "--reponses", &r, "--horloge", horloge];
    args.extend_from_slice(zone);
    args.extend_from_slice(reglages);
    cli(&args, &[])
}

#[test]
fn square_caisse_rend_la_journee_la_moyenne_et_le_mois_a_l_heure_des_reponses() {
    let (d, out) = square_caisse();
    assert!(d.join("square-caisse.wasm").is_file(), "{out}");
    let (code, out, err) = run_caisse(HORLOGE_CAISSE, &["--reglage", "objectif=2000"]);
    assert_eq!(code, 0, "{out}{err}");
    // 118,40 € en trois ventes aujourd'hui (le paiement échoué de la veille ne compte pas) ; 950 € sur dix jours
    // travaillés en quatorze jours ; seize ventes depuis le 1er (le paiement à 0 € du 1er à 0 h 30 ne compte pas).
    let attendu = "Données     stat : valeur « 118 », unité « € », libellé « Aujourd'hui, 3 ventes », détail « moy. \
                   95\u{a0}€/j · 1\u{a0}640\u{a0}€ sur 2\u{a0}000\u{a0}€ ce mois », tendance hausse";
    assert!(out.lines().any(|l| l == "Statut      ok"), "{out}");
    assert!(out.lines().any(|l| l == attendu), "ligne attendue « {attendu} » :\n{out}");
    // Le lieu, puis deux pages de paiements (le curseur de la première est relu), chacune avec les en-têtes NOMMÉS.
    assert_eq!(out.matches("[en-têtes : authorization, square-version] → 200,").count(), 3, "{out}");
    assert!(out.contains("  1. GET https://connect.squareup.com/v2/locations ["), "{out}");
    assert!(out.contains("&cursor=cGFnZS0yLWZpY3RpdmU%3D ["), "{out}");
    assert!(!out.contains("Bearer"), "{out}");
}

/// La réponse brute est l'or `essai/rendu.json`, octet pour octet : la capture côte à côte de l'app
/// (`CaisseCoteACoteCapturesTests`) rend CETTE réponse, jamais une réponse recopiée à la main qui aurait divergé.
#[test]
fn square_caisse_rend_mot_pour_mot_sa_reponse_d_or() {
    let (d, _) = square_caisse();
    let (code, out, err) = run_caisse(HORLOGE_CAISSE, &["--reglage", "objectif=2000", "--brut"]);
    assert_eq!(code, 0, "{out}{err}");
    let or = std::fs::read_to_string(d.join("essai/rendu.json")).unwrap();
    assert_eq!(out.lines().next(), Some(or.trim_end()), "la réponse brute n'est plus essai/rendu.json :\n{out}");
}

#[test]
fn square_caisse_sans_objectif_dit_le_mois_seul() {
    let (code, out, err) = run_caisse(HORLOGE_CAISSE, &[]);
    assert_eq!(code, 0, "{out}{err}");
    assert!(out.contains("détail « moy. 95\u{a0}€/j · 1\u{a0}640\u{a0}€ ce mois »"), "{out}");
}

#[test]
fn square_caisse_lit_les_paiements_depuis_le_jour_que_dit_l_horloge() {
    // Un mois plus tard, la caisse lit depuis le 1er décembre à minuit à Paris : une adresse que l'essai ne connaît pas.
    let (code, out, err) = run_caisse("1798207200", &[]);
    assert_eq!(code, 1, "{out}{err}");
    assert!(err.contains("begin_time=2026-11-30T23%3A00%3A00Z"), "{err}");
}

/// 28 octobre 2026, 15 h à Paris : le fuseau a déjà repris l'heure d'hiver, mais le mois a commencé à l'heure d'été.
const HORLOGE_APRES_LE_CHANGEMENT_D_OCTOBRE: &str = "1793196000";

#[test]
fn square_caisse_lit_depuis_le_vrai_minuit_du_1er_octobre_avec_un_fuseau_nomme() {
    // F6 : `--fuseau Europe/Paris` donne la table de 2026 à la boîte ; la caisse part de minuit le 1er octobre, heure
    // d'ÉTÉ (22:00 UTC le 30 septembre). L'adresse n'est pas dans les réponses enregistrées : la lecture échoue en
    // la nommant, c'est la preuve de l'adresse.
    let (code, out, err) = run_caisse_dans(HORLOGE_APRES_LE_CHANGEMENT_D_OCTOBRE, &["--fuseau", "Europe/Paris"], &[]);
    assert_eq!(code, 1, "{out}{err}");
    assert!(err.contains("begin_time=2026-09-30T22%3A00%3A00Z"), "{err}");
}

#[test]
fn square_caisse_avec_un_decalage_constant_n_a_pas_de_changement_d_heure() {
    // F6 : `--decalage 60` est un fuseau CONSTANT (l'hiver de Paris) : minuit du 1er octobre est à 23:00 UTC, comme
    // l'ancien contrat le faisait. Contrôle positif du test précédent : le même instant, l'autre zone.
    let (code, out, err) = run_caisse_dans(HORLOGE_APRES_LE_CHANGEMENT_D_OCTOBRE, &["--decalage", "60"], &[]);
    assert_eq!(code, 1, "{out}{err}");
    assert!(err.contains("begin_time=2026-09-30T23%3A00%3A00Z"), "{err}");
    // Et un fuseau nommé sans changement dans le mois donne le même `begin_time` que le décalage constant.
    let (code, out, err) =
        run_caisse_dans(HORLOGE_CAISSE, &["--fuseau", "Europe/Paris"], &["--reglage", "objectif=2000"]);
    assert_eq!(code, 0, "{out}{err}");
    assert!(out.contains("Aujourd'hui, 3 ventes"), "{out}");
}

#[test]
fn square_caisse_refuse_un_fuseau_inconnu_avant_de_rendre() {
    let (code, out, err) = run_caisse_dans(HORLOGE_CAISSE, &["--fuseau", "Europe/Inconnue"], &[]);
    assert_eq!(code, 2, "{out}{err}");
    assert!(err.contains("Fuseau inconnu : « Europe/Inconnue »"), "{err}");
    // Un nom qui sort du dossier des fuseaux est refusé de la même façon, jamais lu.
    let (code, out, err) = run_caisse_dans(HORLOGE_CAISSE, &["--fuseau", "../../etc/hosts"], &[]);
    assert_eq!(code, 2, "{out}{err}");
    assert!(err.contains("Fuseau inconnu"), "{err}");
}

#[test]
fn square_caisse_refuse_les_deux_options_de_fuseau_ensemble() {
    let (code, out, err) = run_caisse_dans(HORLOGE_CAISSE, &["--decalage", "60", "--fuseau", "Europe/Paris"], &[]);
    assert_eq!(code, 2, "{out}{err}");
    assert!(err.contains("--decalage") && err.contains("--fuseau") && err.contains("cannot be used with"), "{err}");
}

#[test]
fn square_caisse_dit_un_jeton_refuse_et_un_lieu_inconnu_par_leur_phrase() {
    for (lieu, attendu) in [
        ("LREFUSE0001", "Square refuse ce jeton (401)"),
        ("LINCONNU001", "Square ne connaît pas le lieu « LINCONNU001 » (404)"),
    ] {
        let reglage = format!("lieu={lieu}");
        let (code, out, err) = run_caisse(HORLOGE_CAISSE, &["--reglage", &reglage]);
        assert_eq!(code, 1, "{lieu} : {out}{err}");
        assert!(err.contains(attendu), "{lieu} : « {attendu} » attendu dans :\n{err}");
        // Le lieu écrit : la liste des lieux n'est pas lue.
        assert!(!err.contains("/v2/locations"), "{lieu} : {err}");
    }
}

// MARK: - Le premier plugin d'un auteur

/// Le chemin d'un auteur qui part de rien : `init --transport wasm`, puis `validate`, `build`, `run`, pour les cinq
/// composants. Le gabarit écrit du Rust DIFFÉRENT par composant (`init::donnees_rust`) : chacun doit compiler et passer
/// la boîte, pas seulement celui que la documentation montre.
#[test]
fn init_wasm_se_construit_et_se_rend_pour_chaque_composant() {
    let racine = Path::new(env!("CARGO_TARGET_TMPDIR")).join("init-wasm");
    let _ = std::fs::remove_dir_all(&racine);
    let pdk = std::fs::canonicalize(PDK).unwrap();
    for composant in ["stat", "list", "status", "gauge", "text"] {
        let d = racine.join(format!("mon-{composant}"));
        let (code, out, err) =
            cli(&["init", texte(&d), "--composant", composant, "--transport", "wasm", "--pdk", texte(&pdk)], &[]);
        assert_eq!(code, 0, "init {composant} : {out}{err}");

        let (code, out, err) = cli(&["validate", texte(&d)], &[]);
        assert_eq!(code, 0, "validate {composant} : {out}{err}");
        assert!(out.contains("Manifeste valide."), "{composant} : {out}");

        let (code, out, err) = cli(&["build", texte(&d), "--hors-ligne"], &[]);
        assert_eq!(code, 0, "build {composant} :\n{out}{err}");
        // Le module est celui que le manifeste NOMME (`plugin.wasm` pour un gabarit), pas un nom deviné.
        let manifeste: serde_json::Value =
            serde_json::from_str(&std::fs::read_to_string(d.join("plugin.json")).unwrap()).unwrap();
        let module = manifeste["transport"]["module"].as_str().expect("transport.module");
        assert!(d.join(module).is_file(), "{composant} : « {module} » absent\n{out}");
        assert!(out.contains("La boîte l'accepte"), "{composant} : {out}");

        let (code, out, err) = cli(&["run", texte(&d)], &[]);
        assert_eq!(code, 0, "run {composant} :\n{out}{err}");
        assert!(out.lines().any(|l| l == "Statut      ok"), "{composant} : {out}");
        assert!(out.contains(&format!("Données     {composant}")), "{composant} : {out}");
        assert!(out.contains("Rendu dans la boîte"), "{composant} : rendu hors de la boîte ?\n{out}");
    }
}

// MARK: - Le module

fn sha256_du_module(chemin: &Path) -> String {
    let sortie = Command::new("/usr/bin/shasum").args(["-a", "256"]).arg(chemin).output().unwrap();
    String::from_utf8_lossy(&sortie.stdout).split_whitespace().next().unwrap().to_owned()
}
