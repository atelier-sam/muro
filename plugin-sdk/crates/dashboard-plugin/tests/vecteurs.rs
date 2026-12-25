//! Le contrat lu par les VECTEURS D'OR : les mêmes fichiers `plugin-sdk/vecteurs/*.json` que lisent les tests
//! Swift de l'hôte (`Tests/MonitorEngineTests/ContratPluginTests.swift`). Une règle ne peut donc pas dériver d'un
//! côté sans qu'un test rougisse de l'autre.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

use std::collections::BTreeSet;
use std::path::PathBuf;

use dashboard_plugin::adresse;
use dashboard_plugin::contrat::{Composant, Forme, Statut};
use dashboard_plugin::erreur::CodeErreur;
use dashboard_plugin::filtre::{self, Ouverture};
use dashboard_plugin::fraicheur::{self, Fraicheur};
use dashboard_plugin::json;
use dashboard_plugin::manifeste::{self, Manifeste};
use dashboard_plugin::parametre::Parametre;
use dashboard_plugin::reponse::{self, ActionDemandee, GesteMusique, Reponse};
use dashboard_plugin::texte;
use serde_json::{Value, json};

fn dossier() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../vecteurs")
}

fn cas(fichier: &str) -> Vec<Value> {
    let brut = std::fs::read(dossier().join(fichier)).expect("fichier de vecteurs illisible");
    let racine: Value = serde_json::from_slice(&brut).expect("vecteurs : JSON invalide");
    racine["cas"].as_array().expect("vecteurs : pas de « cas »").clone()
}

fn nom(c: &Value) -> &str {
    c["nom"].as_str().unwrap_or("?")
}

fn hex(s: &str) -> Vec<u8> {
    (0..s.len()).step_by(2).map(|k| u8::from_str_radix(&s[k..k + 2], 16).expect("hex")).collect()
}

/// Les octets que le plugin aurait écrits : le texte brut s'il y en a un (pour les cas où la forme exacte compte,
/// `60.0` ou un JSON cassé), sinon l'arbre re-sérialisé.
fn octets(c: &Value) -> Vec<u8> {
    if let Some(h) = c.get("hex").and_then(Value::as_str) {
        return hex(h);
    }
    if let Some(t) = c.get("entree_texte").or_else(|| c.get("texte")).and_then(Value::as_str) {
        return t.as_bytes().to_vec();
    }
    serde_json::to_vec(&c["entree"]).expect("entree")
}

/// Égalité d'arbres JSON : nombres comparés en VALEUR (`62` et `62.0`), le reste à l'identique. Même règle que
/// `VecteursPlugin.egaux` côté Swift.
fn egaux(a: &Value, b: &Value) -> bool {
    match (a, b) {
        (Value::Number(x), Value::Number(y)) => x.as_f64() == y.as_f64(),
        (Value::Object(x), Value::Object(y)) => {
            x.len() == y.len() && x.iter().all(|(k, v)| y.get(k).is_some_and(|w| egaux(v, w)))
        }
        (Value::Array(x), Value::Array(y)) => x.len() == y.len() && x.iter().zip(y).all(|(v, w)| egaux(v, w)),
        _ => a == b,
    }
}

fn genre(v: &Value) -> &'static str {
    match v {
        Value::Null => "nul",
        Value::Bool(_) => "booleen",
        Value::Number(n) if n.is_i64() => "entier",
        Value::Number(_) => "flottant",
        Value::String(_) => "texte",
        Value::Array(_) => "tableau",
        Value::Object(_) => "objet",
    }
}

#[test]
fn json_strict_tient_tous_les_vecteurs() {
    let tous = cas("json.json");
    assert!(tous.len() >= 80);
    for c in &tous {
        let attendu = &c["attendu"];
        match json::lire(&octets(c), 1_048_576) {
            Ok(v) => {
                let ok = attendu.get("ok").unwrap_or_else(|| panic!("{} : accepté, devait être refusé", nom(c)));
                assert_eq!(Some(genre(&v)), ok["genre"].as_str(), "{} : genre", nom(c));
                if let Some(t) = ok.get("valeur").and_then(Value::as_str) {
                    assert_eq!(v.as_str(), Some(t), "{} : valeur", nom(c));
                }
            }
            Err(e) => assert_eq!(attendu["erreur"].as_str(), Some(e.code.as_str()), "{} : {:?}", nom(c), e),
        }
    }
}

#[test]
fn adresses_tiennent_tous_les_vecteurs() {
    let tous = cas("adresses.json");
    assert!(tous.len() >= 45, "le fichier de vecteurs a perdu des cas");
    for c in &tous {
        let lu = adresse::analyser(c["entree"].as_str().expect("entree"));
        match c["attendu"].as_object() {
            Some(a) => {
                let lu = lu.unwrap_or_else(|| panic!("{} : refusée, devait être acceptée", nom(c)));
                assert_eq!(Some(lu.schema.as_str()), a["schema"].as_str(), "{} : schéma", nom(c));
                assert_eq!(Some(lu.hote.as_str()), a["hote"].as_str(), "{} : site", nom(c));
                assert_eq!(lu.port.map(i64::from), a["port"].as_i64(), "{} : port", nom(c));
            }
            None => assert!(lu.is_none(), "{} : devait être refusée", nom(c)),
        }
    }
}

/// Une adresse saisie par la personne : le site, le protocole écrit, et l'origine que rend `{reglage.cle.origine}`.
#[test]
fn adresses_reglees_tiennent_tous_les_vecteurs() {
    let tous = cas("adresses-reglage.json");
    assert!(tous.len() >= 40, "le fichier de vecteurs a perdu des cas");
    for c in &tous {
        let lue = adresse::AdresseReglee::lire(c["saisie"].as_str().expect("saisie"));
        let Some(a) = c["attendu"].as_object() else {
            assert!(lue.is_none(), "{} : devait être refusée", nom(c));
            continue;
        };
        let lue = lue.unwrap_or_else(|| panic!("{} : refusée, devait être acceptée", nom(c)));
        assert_eq!(Some(lue.site().as_str()), a["site"].as_str(), "{} : site", nom(c));
        assert_eq!(lue.ecrit.map(adresse::Protocole::as_str), a["ecrit"].as_str(), "{} : protocole écrit", nom(c));
        assert_eq!(Some(lue.origine().as_str()), a["origine"].as_str(), "{} : origine", nom(c));
    }
}

/// L'entité d'un élément entre-t-elle dans une commande qui déclare ces familles ?
#[test]
fn entites_d_une_commande_tiennent_tous_les_vecteurs() {
    let brut = std::fs::read(dossier().join("entites-commande.json")).expect("fichier de vecteurs illisible");
    let v: Value = serde_json::from_slice(&brut).expect("vecteurs : JSON invalide");
    let permis: Vec<&str> = v["domaines"].as_array().expect("domaines").iter().filter_map(Value::as_str).collect();
    assert_eq!(permis, dashboard_plugin::Domaine::TOUS.iter().map(|d| d.as_str()).collect::<Vec<_>>());
    let tous = v["cas"].as_array().expect("cas");
    assert!(tous.len() >= 20, "le fichier de vecteurs a perdu des cas");
    for c in tous {
        let commande = &manifeste_du_filtre(&json!({
            "autorisees": [], "commandes": [{"id": "basculer", "domaines": c["domaines"]}],
        }))
        .commandes[0];
        let entite = c["entite"].as_str().expect("entite");
        assert_eq!(Some(commande.pilote(entite)), c["attendu"].as_bool(), "{} : {entite:?}", nom(c));
    }
}

/// Le corps d'une lecture déclarée part, s'affiche et s'empreint sous cette forme : elle doit être la même des deux côtés.
#[test]
fn json_canonique_tient_tous_les_vecteurs() {
    let tous = cas("json-canonique.json");
    assert!(tous.len() >= 10, "le fichier de vecteurs a perdu des cas");
    for c in &tous {
        let lu = json::lire(c["entree_texte"].as_str().expect("entree_texte").as_bytes(), 1_048_576).expect("JSON");
        assert_eq!(Some(json::canonique(&lu).as_str()), c["attendu"].as_str(), "{}", nom(c));
    }
}

#[test]
fn textes_tiennent_tous_les_vecteurs() {
    let tous = cas("textes.json");
    assert!(tous.len() >= 25);
    for c in &tous {
        let max = usize::try_from(c["max"].as_u64().expect("max")).expect("max");
        let sortie =
            texte::assainir(c["entree"].as_str().expect("entree"), max, c["multiligne"].as_bool().unwrap_or(false));
        assert_eq!(Some(sortie.as_str()), c["attendu"].as_str(), "{}", nom(c));
    }
}

#[test]
fn manifestes_tiennent_tous_les_vecteurs() {
    let mut tous = cas("manifestes.json");
    assert!(tous.len() >= 100);
    // Le contrat v2 : réglages d'un exemplaire et gabarits de l'adresse (schema 2).
    let v2 = cas("manifestes-v2.json");
    assert!(v2.len() >= 160, "le fichier de vecteurs v2 a perdu des cas");
    tous.extend(v2);
    // Toutes les fautes d'un coup : une règle qui dérive en fait tomber plusieurs, et leur liste dit laquelle.
    let mut fautes: Vec<String> = Vec::new();
    for c in &tous {
        let attendu = &c["attendu"];
        match (Manifeste::depuis_json(&octets(c)), attendu.get("ok")) {
            (Ok(m), Some(ok)) if egaux(&m.normalise(), ok) => {}
            (Ok(m), Some(_)) => fautes.push(format!("{} : arbre différent : {}", nom(c), m.normalise())),
            (Ok(_), None) => fautes.push(format!("{} : accepté, devait être refusé ({})", nom(c), attendu["erreur"])),
            (Err(e), _) if attendu["erreur"].as_str() == Some(e.code.as_str()) => {}
            (Err(e), _) => fautes.push(format!("{} : {e:?}", nom(c))),
        }
    }
    assert!(fautes.is_empty(), "{} vecteurs :\n{}", fautes.len(), fautes.join("\n"));
}

#[test]
fn reponses_tiennent_tous_les_vecteurs() {
    let tous = cas("reponses.json");
    assert!(tous.len() >= 70);
    for c in &tous {
        let composant = Composant::depuis_str(c["composant"].as_str().expect("composant")).expect("composant connu");
        let attendu = &c["attendu"];
        match Reponse::depuis_json(&octets(c), composant) {
            Ok(r) => {
                let ok = attendu
                    .get("ok")
                    .unwrap_or_else(|| panic!("{} : acceptée, devait être refusée ({})", nom(c), attendu["erreur"]));
                assert!(egaux(&r.normalise(), ok), "{} : arbre différent : {}", nom(c), r.normalise());
            }
            Err(e) => assert_eq!(attendu["erreur"].as_str(), Some(e.code.as_str()), "{} : {:?}", nom(c), e),
        }
    }
}

/// Un code du contrat sans vecteur est une règle que personne ne vérifie des deux côtés.
#[test]
fn chaque_code_d_erreur_a_un_vecteur() {
    let mut vus = BTreeSet::new();
    for fichier in ["manifestes.json", "manifestes-v2.json", "reponses.json", "json.json", "equivalences.json"] {
        for c in cas(fichier) {
            if let Some(code) = c["attendu"]["erreur"].as_str() {
                vus.insert(code.to_owned());
            }
        }
    }
    let tous: BTreeSet<String> = CodeErreur::TOUS.iter().map(|c| c.as_str().to_owned()).collect();
    // Sans vecteur par construction : un fichier de plus de 64 ou 256 Ko ne se range pas dans le dépôt (testé à
    // part, plus bas).
    let exceptions: BTreeSet<String> = ["taille_excessive".to_owned()].into();
    let inconnus: Vec<_> = vus.difference(&tous).collect();
    assert!(inconnus.is_empty(), "code inconnu dans les vecteurs : {inconnus:?}");
    let sans: Vec<_> = tous.difference(&vus).filter(|c| !exceptions.contains(*c)).collect();
    assert!(sans.is_empty(), "codes sans vecteur : {sans:?}");
}

// --- le filtre d'actions -----------------------------------------------------------------------------------

/// Les `autorisees` normalisées d'un vecteur, relues par le LECTEUR de manifeste (le même chemin que l'hôte :
/// aucun constructeur à la main qui pourrait s'écarter du contrat).
fn manifeste_du_filtre(c: &Value) -> Manifeste {
    // Un vecteur peut nommer des `commandes` (leurs identifiants) : le manifeste les déclare alors en schéma 2, avec
    // une requête quelconque (seul l'identifiant compte pour le filtre).
    // Un objet `{id, domaines}` déclare une commande sur l'élément touché.
    let commandes: Vec<Value> = c["commandes"].as_array().into_iter().flatten().map(commande_du_filtre).collect();
    let mut m = json!({
        "schema": 1, "id": "vecteur", "nom": "Vecteur", "version": "1.0.0", "composant": "stat", "formes": ["small"],
        "transport": {"type": "exec", "argv": ["/usr/local/bin/vecteur"]},
        "actions_autorisees": c["autorisees"],
    });
    if !commandes.is_empty() {
        m["schema"] = json!(2);
        m["commandes"] = Value::Array(commandes);
    }
    // Ou des `points` (V2 §2.4) : le manifeste les déclare tels quels, en schéma 2.
    if c.get("points").is_some() {
        m["schema"] = json!(2);
        m["points"] = c["points"].clone();
    }
    Manifeste::depuis_json(&serde_json::to_vec(&m).expect("m")).expect("les autorisées d'un vecteur sont valides")
}

/// Une commande sur l'élément touché appelle un service d'une de ses familles.
fn service_de(domaines: &Value) -> Value {
    json!(format!("http://nas.local:8123/api/services/{}/toggle", domaines[0].as_str().expect("famille")))
}

fn commande_du_filtre(k: &Value) -> Value {
    let id = k.as_str().or_else(|| k["id"].as_str()).expect("id de commande");
    let mut o = json!({"id": id, "libelle": "Bouton", "methode": "POST", "url": "http://nas.local:8123/api/x"});
    if let Some(d) = k.get("domaines") {
        o["domaines"] = d.clone();
        o["url"] = service_de(d);
        o["corps"] = json!({"entity_id": "{element.entite}"});
    }
    o
}

fn demandee(a: &Value) -> ActionDemandee {
    let label = "ouvrir".to_owned();
    match a["type"].as_str() {
        Some("url") => ActionDemandee::Url { label, url: a["url"].as_str().expect("url").to_owned() },
        Some("commande") => ActionDemandee::Commande { id: a["id"].as_str().expect("id").to_owned() },
        Some("musique") => ActionDemandee::Musique {
            geste: GesteMusique::depuis_str(a["geste"].as_str().expect("geste")).expect("geste connu"),
        },
        _ => ActionDemandee::App { label, id: a["id"].as_str().expect("id").to_owned() },
    }
}

#[test]
fn filtre_d_actions_tient_tous_les_vecteurs() {
    let tous = cas("filtre-actions.json");
    assert!(tous.len() >= 50);
    for c in &tous {
        let m = manifeste_du_filtre(c);
        let verdict = filtre::evaluer(&demandee(&c["action"]), &m.actions_autorisees, &m.commandes, &m.points);
        match (&verdict, c["attendu"].get("ok"), c["attendu"]["erreur"].as_str()) {
            (Ok(Ouverture::Url(u)), Some(ok), _) => assert_eq!(Some(u.as_str()), ok["url"].as_str(), "{}", nom(c)),
            (Ok(Ouverture::App(i)), Some(ok), _) => assert_eq!(Some(i.as_str()), ok["id"].as_str(), "{}", nom(c)),
            (Ok(Ouverture::Commande(i)), Some(ok), _) => assert_eq!(Some(i.as_str()), ok["id"].as_str(), "{}", nom(c)),
            (Ok(Ouverture::Musique(g)), Some(ok), _) => {
                assert_eq!(Some(g.as_str()), ok["geste"].as_str(), "{}", nom(c));
            }
            (Err(r), _, Some(code)) => assert_eq!(r.code.as_str(), code, "{}", nom(c)),
            (v, ..) => panic!("{} : verdict inattendu {v:?}", nom(c)),
        }
    }
}

#[test]
fn chaque_refus_du_filtre_a_un_vecteur_et_une_phrase() {
    let mut vus = BTreeSet::new();
    for c in cas("filtre-actions.json") {
        if let Some(code) = c["attendu"]["erreur"].as_str() {
            vus.insert(code.to_owned());
        }
    }
    use filtre::CodeRefus::*;
    for code in [
        SchemaInterdit,
        UrlInvalide,
        ActionNonDeclaree,
        SchemaHorsManifeste,
        HoteHorsManifeste,
        AppInvalide,
        AppHorsManifeste,
        CommandeHorsManifeste,
        CommandeSurElement,
    ] {
        assert!(vus.contains(code.as_str()), "refus sans vecteur : {}", code.as_str());
        let phrase = filtre::Refus { code, detail: Some("x".to_owned()) }.phrase();
        assert!(phrase.chars().count() > 10 && phrase.ends_with('.'), "{}", code.as_str());
    }
}

// --- la valeur d'un geste (V1.7) ---------------------------------------------------------------------------

/// Le geste d'un cas : un nombre, ou `nan` / `inf` / `-inf` écrits en texte (JSON ne sait pas les dire).
fn geste_du_cas(c: &Value) -> f64 {
    match c.get("geste_texte").and_then(Value::as_str) {
        Some("nan") => f64::NAN,
        Some("inf") => f64::INFINITY,
        Some("-inf") => f64::NEG_INFINITY,
        Some(autre) => panic!("{} : geste_texte inconnu {autre}", nom(c)),
        None => c["geste"].as_f64().unwrap_or_else(|| panic!("{} : pas de geste", nom(c))),
    }
}

#[test]
fn valeurs_de_commande_tiennent_tous_les_vecteurs() {
    let tous = cas("valeurs-commande.json");
    assert!(tous.len() >= 45, "le fichier de vecteurs a perdu des cas");
    let mut bornes = 0;
    for c in &tous {
        // Le paramètre passe par le MÊME lecteur strict que le manifeste : `100.0` n'y est pas un entier.
        let octets = match c.get("parametre_texte").and_then(Value::as_str) {
            Some(t) => t.as_bytes().to_vec(),
            None => serde_json::to_vec(&c["parametre"]).expect("parametre"),
        };
        let declaration = json::lire(&octets, 4096).and_then(|v| Parametre::depuis_json(&v));
        let attendu = &c["attendu"];
        if let Some(code) = attendu["erreur"].as_str() {
            let e = declaration.expect_err(&format!("{} : déclaration acceptée, devait être refusée", nom(c)));
            assert_eq!(e.code.as_str(), code, "{} : {:?}", nom(c), e);
            continue;
        }
        let p = declaration.unwrap_or_else(|e| panic!("{} : déclaration refusée : {e:?}", nom(c)));
        let borne = p.borner(geste_du_cas(c));
        if attendu.get("refus").is_some() {
            assert!(borne.is_none(), "{} : un geste non fini ne se borne pas", nom(c));
            continue;
        }
        let v = borne.unwrap_or_else(|| panic!("{} : geste refusé", nom(c)));
        assert!(
            egaux(&v.en_json(), &attendu["valeur"]),
            "{} : {:?} au lieu de {}",
            nom(c),
            v.en_json(),
            attendu["valeur"]
        );
        assert_eq!(Some(v.en_texte().as_str()), attendu["texte"].as_str(), "{} : texte", nom(c));
        bornes += 1;
    }
    assert!(bornes >= 30, "trop peu de gestes bornés : {bornes}");
}

// --- la fraîcheur ------------------------------------------------------------------------------------------

#[test]
fn fraicheur_tient_tous_les_vecteurs() {
    let tous = cas("fraicheur.json");
    assert!(tous.len() >= 10);
    for c in &tous {
        let f = fraicheur::evaluer(
            c["generated_at_epoch"].as_i64(),
            c["relecture_s"].as_i64().expect("relecture_s"),
            c["maintenant"].as_i64().expect("maintenant"),
        );
        let a = &c["attendu"];
        match (f, a["etat"].as_str()) {
            (Fraicheur::Frais { age_s }, Some("frais")) => assert_eq!(Some(age_s), a["age_s"].as_i64(), "{}", nom(c)),
            (Fraicheur::Perime { age_s }, Some("perime")) => assert_eq!(Some(age_s), a["age_s"].as_i64(), "{}", nom(c)),
            (Fraicheur::HorlogeEnAvance { ecart_s }, Some("horloge_en_avance")) => {
                assert_eq!(Some(ecart_s), a["ecart_s"].as_i64(), "{}", nom(c));
            }
            (autre, etat) => panic!("{} : {autre:?} au lieu de {etat:?}", nom(c)),
        }
    }
}

#[test]
fn un_plugin_qui_n_a_jamais_repondu_ou_qui_est_perime_n_est_jamais_vert() {
    assert_eq!(fraicheur::evaluer(None, 60, 1_790_000_000), Fraicheur::JamaisRepondu);
    assert_eq!(fraicheur::statut_affiche(Some(Statut::Ok), Fraicheur::Perime { age_s: 999 }), Statut::Unknown);
    assert_eq!(fraicheur::statut_affiche(Some(Statut::Ok), Fraicheur::JamaisRepondu), Statut::Unknown);
    assert_eq!(
        fraicheur::statut_affiche(Some(Statut::Warn), Fraicheur::HorlogeEnAvance { ecart_s: 500 }),
        Statut::Unknown
    );
    assert_eq!(fraicheur::statut_affiche(Some(Statut::Warn), Fraicheur::Frais { age_s: 3 }), Statut::Warn);
    // Une réponse fraîche mais jamais lue n'a pas de statut à afficher.
    assert_eq!(fraicheur::statut_affiche(None, Fraicheur::Frais { age_s: 3 }), Statut::Unknown);
}

#[test]
fn la_phrase_du_muet_dit_depuis_quand() {
    assert_eq!(Fraicheur::Frais { age_s: 1 }.phrase(), None);
    assert_eq!(Fraicheur::Perime { age_s: 45 }.phrase().as_deref(), Some("Muet depuis 45 s"));
    assert_eq!(Fraicheur::Perime { age_s: 600 }.phrase().as_deref(), Some("Muet depuis 10 min"));
    assert_eq!(Fraicheur::Perime { age_s: 7200 }.phrase().as_deref(), Some("Muet depuis 2 h"));
    assert_eq!(Fraicheur::Perime { age_s: 3 * 86_400 }.phrase().as_deref(), Some("Muet depuis 3 j"));
    assert_eq!(Fraicheur::JamaisRepondu.phrase().as_deref(), Some("N'a pas encore répondu"));
    assert!(Fraicheur::HorlogeEnAvance { ecart_s: 400 }.phrase().is_some_and(|p| p.contains("avance")));
}

// --- bornes et tables --------------------------------------------------------------------------------------

#[test]
fn un_manifeste_de_plus_de_64_ko_est_refuse_avant_d_etre_lu() {
    let gros = vec![b' '; manifeste::TAILLE_MAX + 1];
    assert_eq!(Manifeste::depuis_json(&gros).unwrap_err().code, CodeErreur::TailleExcessive);
    // Témoin positif : à la limite exacte, c'est le JSON qui est jugé (ici vide, donc illisible).
    let limite = vec![b' '; manifeste::TAILLE_MAX];
    assert_eq!(Manifeste::depuis_json(&limite).unwrap_err().code, CodeErreur::JsonIllisible);
}

#[test]
fn une_reponse_de_plus_de_256_ko_est_refusee_avant_d_etre_lue() {
    let gros = vec![b' '; reponse::TAILLE_MAX + 1];
    assert_eq!(Reponse::depuis_json(&gros, Composant::Stat).unwrap_err().code, CodeErreur::TailleExcessive);
    assert_eq!(reponse::Entete::depuis_json(&gros).unwrap_err().code, CodeErreur::TailleExcessive);
}

#[test]
fn chaque_code_a_une_phrase_francaise_non_vide() {
    for code in CodeErreur::TOUS {
        let phrase = dashboard_plugin::ErreurContrat { code: *code, detail: None }.phrase();
        assert!(phrase.chars().count() > 10 && phrase.ends_with('.'), "{}", code.as_str());
        assert!(!phrase.chars().any(|c| ('\u{1F300}'..='\u{1FAFF}').contains(&c)), "{}", code.as_str());
    }
}

#[test]
fn une_borne_de_texte_ne_coupe_jamais_un_scalaire_en_deux() {
    let t = texte::assainir(&"\u{1F600}".repeat(10), 4, false);
    assert_eq!(t.chars().count(), 4);
    assert!(t.ends_with('…'));
}

#[test]
fn la_fraction_d_une_jauge_reste_finie_et_entre_0_et_1() {
    use dashboard_plugin::reponse::DonneesJauge;
    let jauge = |valeur, min, max| DonneesJauge { valeur, min, max, libelle: None, unite: None, texte: None };
    assert!((jauge(50.0, 0.0, 100.0).fraction() - 0.5).abs() < f64::EPSILON);
    assert!(jauge(-5.0, 0.0, 100.0).fraction().abs() < f64::EPSILON);
    assert!((jauge(500.0, 0.0, 100.0).fraction() - 1.0).abs() < f64::EPSILON);
    // Dépassements : inf / inf donnerait NaN, et une vue qui reçoit NaN comme dimension plante.
    let extremes = [
        (1e308, -1e308, 1e308),
        (0.0, -1e308, 1e308),
        (-1e308, -1e308, 1e308),
        (5.0, 5.0, 5.0),
        (5.0, 10.0, 1.0),
        (f64::MAX, -f64::MAX, f64::MAX),
        (f64::MIN_POSITIVE, 0.0, f64::MIN_POSITIVE),
    ];
    for (v, mn, mx) in extremes {
        let f = jauge(v, mn, mx).fraction();
        assert!(f.is_finite() && (0.0..=1.0).contains(&f), "{v} {mn} {mx} -> {f}");
    }
}

#[test]
fn le_minuscule_ascii_laisse_le_signe_kelvin_intact() {
    assert_eq!(adresse::minuscules_ascii("ABC.Exemple"), "abc.exemple");
    assert_eq!(adresse::minuscules_ascii("\u{212A}"), "\u{212A}");
}

#[test]
fn la_table_composant_forme_est_celle_du_contrat() {
    assert_eq!(Composant::Stat.formes_supportees(), &Forme::TOUTES);
    assert_eq!(Composant::Gauge.formes_supportees(), &Forme::TOUTES);
    assert_eq!(Composant::Status.formes_supportees(), &Forme::TOUTES);
    let sans_small = [Forme::Medium, Forme::Wide, Forme::Tall, Forme::Large, Forme::Full];
    assert_eq!(Composant::List.formes_supportees(), &sans_small);
    assert_eq!(Composant::Text.formes_supportees(), &sans_small);
    // Les raccourcis ne sont plus un composant de plugin : ce sont les boutons de l'en-tête.
    assert_eq!(Composant::depuis_str("shortcuts"), None);
    assert_eq!(Composant::TOUS.len(), 5);
}

#[test]
fn un_ancien_champ_importance_est_un_champ_inconnu_ignore() {
    let r = json!({"schema": 1, "generated_at_epoch": 1_790_000_000, "status": "ok",
                   "importance": 99, "donnees": {"valeur": "7"}});
    let lue = Reponse::depuis_json(&serde_json::to_vec(&r).unwrap(), Composant::Stat).unwrap();
    assert!(!lue.normalise().to_string().contains("importance"));
    let m = json!({"schema": 1, "id": "ancien", "nom": "Ancien", "version": "1.0.0", "composant": "stat",
                   "formes": ["small"], "importance_max": 100,
                   "transport": {"type": "exec", "argv": ["/usr/local/bin/ancien"]}});
    let lu = Manifeste::depuis_json(&serde_json::to_vec(&m).unwrap()).unwrap();
    assert!(!lu.normalise().to_string().contains("importance"));
}

// --- jetons et en-têtes (V1 §1.2) : les bornes chiffrées, que les vecteurs ne répètent pas -------------------

fn manifeste_http_avec(entetes: &Value, secrets: &Value) -> Result<Manifeste, CodeErreur> {
    let m = json!({"schema": 2, "id": "maison", "nom": "Maison", "version": "1.0.0", "composant": "stat", "formes": ["small"],
                   "transport": {"type": "http", "url": "http://nas.local/api", "entetes": entetes}, "secrets": secrets});
    Manifeste::depuis_json(&serde_json::to_vec(&m).unwrap()).map_err(|e| e.code)
}

#[test]
fn une_valeur_d_entete_va_de_1_a_512_caracteres() {
    let jeton = json!([{"nom": "jeton", "libelle": "Jeton", "hotes": ["nas.local"]}]);
    let juste = "a".repeat(512);
    assert!(manifeste_http_avec(&json!({"X-A": juste}), &jeton).is_ok());
    let trop = "a".repeat(513);
    assert_eq!(manifeste_http_avec(&json!({"X-A": trop}), &jeton).unwrap_err(), CodeErreur::EnteteInvalide);
}

#[test]
fn huit_entetes_passent() {
    let huit: serde_json::Map<String, Value> = (1..=8).map(|i| (format!("X-{i}"), json!("a"))).collect();
    assert!(manifeste_http_avec(&Value::Object(huit), &json!([])).is_ok());
}

#[test]
fn quatre_jetons_passent_et_quatre_sites_aussi() {
    let quatre = json!([{"nom": "a", "libelle": "A", "hotes": ["a.fr", "b.fr", "c.fr", "d.fr"]},
                        {"nom": "b", "libelle": "B", "hotes": ["a.fr"]}, {"nom": "c", "libelle": "C", "hotes": ["a.fr"]},
                        {"nom": "d", "libelle": "D", "hotes": ["a.fr"]}]);
    assert!(manifeste_http_avec(&json!({}), &quatre).is_ok());
}

#[test]
fn un_nom_d_entete_va_de_1_a_64_caracteres() {
    assert!(manifeste_http_avec(&json!({"X".repeat(64): "a"}), &json!([])).is_ok());
    assert_eq!(manifeste_http_avec(&json!({"X".repeat(65): "a"}), &json!([])).unwrap_err(), CodeErreur::EnteteInvalide);
    assert_eq!(manifeste_http_avec(&json!({"": "a"}), &json!([])).unwrap_err(), CodeErreur::EnteteInvalide);
}

// --- les commandes riches (V1.7) ---------------------------------------------------------------------------

fn racine_des_riches() -> Value {
    let brut = std::fs::read(dossier().join("commandes-riches.json")).expect("fichier de vecteurs illisible");
    serde_json::from_slice(&brut).expect("vecteurs : JSON invalide")
}

/// Les commandes du manifeste d'un vecteur : celles du cas s'il en écrit (même une liste vide), sinon celles du
/// fichier. Un `parametre` en fait une commande à valeur (le corps cite `{valeur.v}`).
fn commandes_du_vecteur(c: &Value, racine: &Value) -> Vec<dashboard_plugin::Commande> {
    let liste = c.get("commandes").unwrap_or(&racine["commandes"]).as_array().expect("commandes");
    let cmds: Vec<Value> = liste
        .iter()
        .map(|k| {
            let mut o = json!({"id": k["id"], "libelle": k["libelle"], "methode": "POST", "url": "http://nas.local:8123/api/x"});
            if let Some(p) = k.get("parametre") {
                o["corps"] = json!({"v": "{valeur.v}"});
                o["parametres"] = json!({"v": p});
            }
            if let Some(d) = k.get("domaines") {
                o["corps"]["entity_id"] = json!("{element.entite}");
                o["domaines"] = d.clone();
                o["url"] = service_de(d);
            }
            o
        })
        .collect();
    let mut m = json!({
        "schema": 2, "id": "vecteur", "nom": "Vecteur", "version": "1.0.0", "composant": "stat", "formes": ["small"],
        "transport": {"type": "exec", "argv": ["/usr/local/bin/vecteur"]},
    });
    if !cmds.is_empty() {
        m["commandes"] = Value::Array(cmds);
    }
    Manifeste::depuis_json(&serde_json::to_vec(&m).expect("m"))
        .expect("les commandes d'un vecteur sont valides")
        .commandes
}

fn reponse_des_riches(c: &Value) -> Vec<u8> {
    let schema = c.get("schema").cloned().unwrap_or_else(|| json!(2));
    serde_json::to_vec(&json!({
        "schema": schema, "generated_at_epoch": 1_700_000_000, "status": "ok", "donnees": {"valeur": "1"},
        "commandes_riches": c["riches"],
    }))
    .expect("réponse")
}

#[test]
fn commandes_riches_tiennent_tous_les_vecteurs() {
    let racine = racine_des_riches();
    let tous = racine["cas"].as_array().expect("cas");
    assert!(tous.len() >= 115, "le fichier de vecteurs a perdu des cas");
    for c in tous {
        let commandes = commandes_du_vecteur(c, &racine);
        let r = Reponse::depuis_json(&reponse_des_riches(c), Composant::Stat)
            .unwrap_or_else(|e| panic!("{} : réponse refusée : {e:?}", nom(c)))
            .resoudre_commandes_riches(&commandes);
        let obtenu = Value::Array(r.commandes_riches.iter().map(dashboard_plugin::ElementRiche::en_json).collect());
        assert!(egaux(&obtenu, &c["attendu"]["ok"]), "{} : arbre différent : {obtenu}", nom(c));
    }
}

/// Un plugin Rust écrit ses objets avec les types du SDK et l'hôte les relit à l'identique (avant confrontation).
#[test]
fn ce_qu_un_plugin_ecrit_se_relit_a_l_identique() {
    let racine = racine_des_riches();
    for c in racine["cas"].as_array().expect("cas") {
        let lu = Reponse::depuis_json(&reponse_des_riches(c), Composant::Stat).expect("lue");
        if lu.commandes_riches.is_empty() {
            continue;
        }
        let ecrit = lu.en_json();
        let relu = Reponse::depuis_json(ecrit.as_bytes(), Composant::Stat).expect("relue");
        assert_eq!(relu.commandes_riches, lu.commandes_riches, "{} : écrit puis relu", nom(c));
    }
}

/// Les noms de commande qu'un élément écrit, où qu'ils soient : `basculer`, `regler`, `commande` d'un contrôle, et les
/// listes de noms nus (`boutons` d'une scène, `options` d'un choix). `choisi` n'en est pas une : il désigne l'une des
/// options, il n'en ajoute pas.
fn commandes_ecrites(v: &Value, sortie: &mut Vec<String>) {
    match v {
        Value::Object(o) => {
            for (cle, valeur) in o {
                match (cle.as_str(), valeur) {
                    ("basculer" | "regler" | "commande", Value::String(s)) => sortie.push(s.clone()),
                    ("boutons" | "options", Value::Array(boutons)) => {
                        for b in boutons {
                            match b {
                                Value::String(s) => sortie.push(s.clone()),
                                autre => commandes_ecrites(autre, sortie),
                            }
                        }
                    }
                    _ => commandes_ecrites(valeur, sortie),
                }
            }
        }
        Value::Array(a) => a.iter().for_each(|x| commandes_ecrites(x, sortie)),
        _ => {}
    }
}

/// Ce que le rapport de `dashboard-plugin run` dit d'un objet riche (son composant, les commandes qu'il cite) est ce
/// que le plugin a ÉCRIT, sur tous les vecteurs : une commande oubliée par `commandes_citees` ferait dire « aucun
/// geste » d'un objet qui en a, et l'auteur ne verrait pas qu'une commande manque à son manifeste.
#[test]
fn le_composant_et_les_commandes_citees_sont_ceux_que_le_plugin_ecrit() {
    let mut confrontes = 0;
    // Ce qui DOIT être confronté : chaque élément d'un verdict dont l'identifiant n'est écrit qu'une fois. Un compte
    // exact, pas un plancher deviné : un élément qui cesserait d'être lu ferait rougir ici.
    let mut a_confronter = 0;
    for c in racine_des_riches()["cas"].as_array().expect("cas") {
        let ecrits: Vec<&Value> = c["riches"].as_array().map(|a| a.iter().collect()).unwrap_or_default();
        let unique = |id: Option<&str>| ecrits.iter().filter(|b| b["id"].as_str() == id).count() == 1;
        a_confronter +=
            c["attendu"]["ok"].as_array().map_or(0, |ok| ok.iter().filter(|v| unique(v["id"].as_str())).count());
        let lu = Reponse::depuis_json(&reponse_des_riches(c), Composant::Stat).expect("lue");
        for e in &lu.commandes_riches {
            // Un identifiant écrit deux fois (vecteurs de doublons) ne désigne pas un brut sûr : sauté.
            let memes: Vec<&&Value> = ecrits.iter().filter(|b| b["id"].as_str() == Some(e.id.as_str())).collect();
            let [brut] = memes.as_slice() else { continue };
            // Le composant attendu est celui du VERDICT (`attendu.ok`), pas l'écrit : un nom inconnu y est assaini et
            // borné (« abcdefghijklmnopqrstuvw… »), et c'est ce nom-là que le rapport doit dire.
            let verdict: Vec<&Value> = c["attendu"]["ok"]
                .as_array()
                .map(|a| a.iter().filter(|v| v["id"].as_str() == Some(e.id.as_str())).collect())
                .unwrap_or_default();
            let [attendu] = verdict.as_slice() else { panic!("{} : « {} » lu sans verdict unique", nom(c), e.id) };
            assert_eq!(Some(e.composant()), attendu["composant"].as_str(), "{} : composant", nom(c));
            let mut attendues = Vec::new();
            commandes_ecrites(brut, &mut attendues);
            let mut citees: Vec<String> = e.commandes_citees().into_iter().map(str::to_owned).collect();
            attendues.sort();
            citees.sort();
            assert_eq!(citees, attendues, "{} : commandes citées de « {} »", nom(c), e.id);
            confrontes += 1;
        }
    }
    assert_eq!(confrontes, a_confronter, "des éléments d'un verdict n'ont pas été confrontés");
    // Contrôle positif : les vecteurs en portent assez pour que l'égalité dise quelque chose (90 le 25/11/2026).
    assert!(confrontes >= 80, "trop peu d'éléments confrontés ({confrontes}) : le test ne regarde plus rien");
}

#[test]
fn chaque_code_riche_a_un_vecteur_et_une_phrase() {
    let mut vus = BTreeSet::new();
    for c in racine_des_riches()["cas"].as_array().expect("cas") {
        for e in c["attendu"]["ok"].as_array().expect("ok") {
            if let Some(code) = e["refus"]["code"].as_str() {
                vus.insert(code.to_owned());
            }
        }
    }
    for code in dashboard_plugin::riche::CodeRiche::TOUS {
        assert!(vus.contains(code.as_str()), "refus sans vecteur : {}", code.as_str());
        let phrase = dashboard_plugin::riche::RefusRiche { code, detail: "x".to_owned() }.phrase();
        assert!(phrase.chars().count() > 10 && phrase.ends_with('.'), "{}", code.as_str());
    }
    assert!(vus.len() <= dashboard_plugin::riche::CodeRiche::TOUS.len(), "code inconnu dans les vecteurs : {vus:?}");
}

/// La liste fermée des icônes d'un accessoire est la MÊME des deux côtés (`accessoires-icones.json`), dans le même ordre.
#[test]
fn les_icones_d_un_accessoire_sont_celles_du_vecteur() {
    let brut = std::fs::read(dossier().join("accessoires-icones.json")).expect("fichier de vecteurs illisible");
    let v: Value = serde_json::from_slice(&brut).expect("vecteurs : JSON invalide");
    let permises: Vec<&str> = v["permises"].as_array().expect("permises").iter().filter_map(Value::as_str).collect();
    assert_eq!(permises, dashboard_plugin::riche::ICONES_PERMISES.to_vec());
    assert_eq!(v["generique"].as_str(), Some(dashboard_plugin::riche::ICONE_GENERIQUE));
    for nom in &permises {
        assert_eq!(dashboard_plugin::riche::nom_icone(Some(nom)), *nom);
    }
    assert_eq!(dashboard_plugin::riche::nom_icone(Some("autre.chose")), "generique");
    assert_eq!(dashboard_plugin::riche::nom_icone(None), "generique");
}

#[test]
fn vingt_quatre_elements_au_plus_et_une_commande_citee_ne_se_perd_pas() {
    let elements: Vec<Value> = (0..30)
        .map(|i| json!({"composant": "interrupteur", "id": format!("p{i}"), "libelle": format!("Prise {i}"), "etat": {"allume": true}}))
        .collect();
    let octets = serde_json::to_vec(&json!({
        "schema": 2, "generated_at_epoch": 1_700_000_000, "status": "ok", "donnees": {"valeur": "1"},
        "commandes_riches": elements,
    }))
    .expect("réponse");
    let r = Reponse::depuis_json(&octets, Composant::Stat).expect("lue");
    assert_eq!(r.commandes_riches.len(), dashboard_plugin::riche::MAX_ELEMENTS);
    assert_eq!(r.commandes_riches.first().map(|e| e.id.as_str()), Some("p0"));
    assert_eq!(r.commandes_riches.last().map(|e| e.id.as_str()), Some("p23"));
}

#[test]
fn un_site_de_jeton_se_normalise_comme_celui_de_l_hote() {
    assert_eq!(adresse::normaliser_site("NAS.Local:08123"), Some(("nas.local".to_owned(), Some(8123))));
    assert_eq!(adresse::normaliser_site("nas.local"), Some(("nas.local".to_owned(), None)));
    assert_eq!(adresse::normaliser_site("192.0.2.5:65535"), Some(("192.0.2.5".to_owned(), Some(65_535))));
    for refuse in [
        "",
        " nas.local",
        "nas.local:",
        "nas.local:0",
        "nas.local:65536",
        "nas.local:123456",
        "nas.local:a",
        "a:b:c",
        "https://nas.local",
        "nas.local/x",
        "nas.local?x",
        "nas.local#x",
        "x@nas.local",
        "nas.local\\x",
        "*.exemple.fr",
        "[::1]:80",
        "nas..local",
        "-nas.exemple.fr",
        "nas.local.",
    ] {
        assert_eq!(adresse::normaliser_site(refuse), None, "{refuse:?}");
    }
}

// --- la carte détaillée (tâche #82) --------------------------------------------------------------------------

fn racine_des_cartes() -> Value {
    let brut = std::fs::read(dossier().join("cartes.json")).expect("fichier de vecteurs illisible");
    serde_json::from_slice(&brut).expect("vecteurs : JSON invalide")
}

/// La réponse d'un vecteur de carte : `carte` n'est écrite que si le cas en a la clé (même `null`).
fn reponse_de_la_carte(c: &Value) -> Vec<u8> {
    let mut r = json!({
        "schema": c.get("schema").cloned().unwrap_or_else(|| json!(2)),
        "generated_at_epoch": 1_700_000_000, "status": "ok", "donnees": {"valeur": "1"},
    });
    if let Some(carte) = c.get("carte") {
        r["carte"] = carte.clone();
    }
    serde_json::to_vec(&r).expect("réponse")
}

#[test]
fn la_carte_tient_tous_les_vecteurs() {
    let racine = racine_des_cartes();
    let tous = racine["cas"].as_array().expect("cas");
    assert!(tous.len() >= 76, "le fichier de vecteurs de cartes a perdu des cas");
    for c in tous {
        // Une carte, même mal écrite, ne fait JAMAIS refuser la réponse : la tuile reste dessinée.
        let r = Reponse::depuis_json(&reponse_de_la_carte(c), Composant::Stat)
            .unwrap_or_else(|e| panic!("{} : réponse refusée : {e:?}", nom(c)));
        let obtenu = r.carte.as_ref().map_or(Value::Null, dashboard_plugin::Carte::en_json);
        assert!(egaux(&obtenu, &c["attendu"]), "{} : arbre différent : {obtenu}", nom(c));
    }
}

/// La liste fermée des icônes est la même des deux côtés : le vecteur la porte, Swift la compare aussi.
#[test]
fn les_icones_de_la_carte_sont_celles_du_vecteur() {
    let racine = racine_des_cartes();
    let attendues: Vec<&str> =
        racine["icones"].as_array().expect("icones").iter().map(|v| v.as_str().expect("nom")).collect();
    assert_eq!(dashboard_plugin::carte::ICONES.as_slice(), attendues.as_slice());
}

/// Ce qu'un plugin Rust écrit avec `Carte` se relit à l'identique, et la réponse qui la porte passe en schéma 2.
#[test]
fn une_carte_ecrite_par_le_sdk_se_relit_a_l_identique() {
    let mut relues = 0;
    for c in racine_des_cartes()["cas"].as_array().expect("cas") {
        let Some(carte) = Reponse::depuis_json(&reponse_de_la_carte(c), Composant::Stat).expect("lue").carte else {
            continue;
        };
        // Les pièces écartées ne s'écrivent pas : la relecture n'a plus de quoi les écarter.
        let mut attendue = carte.clone();
        attendue.ecartees.clear();
        let donnees = reponse::Donnees::Stat(reponse::DonneesStat {
            valeur: "1".to_owned(),
            unite: None,
            libelle: None,
            detail: None,
            tendance: None,
        });
        let reponse = Reponse::nouvelle(1_700_000_000, Statut::Ok, donnees).avec_carte(carte);
        assert_eq!(reponse.schema, 2, "{} : avec_carte passe en schéma 2", nom(c));
        let relue = Reponse::depuis_json(reponse.en_json().as_bytes(), Composant::Stat).expect("relue").carte;
        if attendue.phrase.is_none()
            && attendue.frise.is_none()
            && attendue.colonnes.is_empty()
            && attendue.pied.is_empty()
        {
            // Une carte qui n'avait QUE des écartées n'a plus rien à ouvrir une fois écrite.
            assert_eq!(relue, None, "{} : rien à ouvrir", nom(c));
        } else {
            assert_eq!(relue, Some(attendue), "{} : écrite puis relue", nom(c));
        }
        relues += 1;
    }
    assert!(relues >= 60, "trop peu de cartes relues ({relues}) : le test ne regarde plus rien");
}

/// Les places d'une ligne de liste (schéma 2) : la tuile dessine des ronds, jamais des symboles à décoder.
#[test]
fn les_places_d_une_ligne_tiennent_les_vecteurs() {
    let racine = racine_des_cartes();
    let tous = racine["lignes"].as_array().expect("lignes");
    assert!(tous.len() >= 8, "le fichier de vecteurs a perdu des cas de lignes");
    for c in tous {
        let octets = serde_json::to_vec(&json!({
            "schema": c.get("schema").cloned().unwrap_or_else(|| json!(2)),
            "generated_at_epoch": 1_700_000_000, "status": "ok", "donnees": {"lignes": [c["ligne"]]},
        }))
        .expect("réponse");
        let r =
            Reponse::depuis_json(&octets, Composant::List).unwrap_or_else(|e| panic!("{} : refusée : {e:?}", nom(c)));
        let obtenu = r.normalise()["donnees"]["lignes"][0].clone();
        assert!(egaux(&obtenu, &c["attendu"]), "{} : ligne différente : {obtenu}", nom(c));
        // Écrite par le SDK puis relue : la même ligne.
        let relue = Reponse::depuis_json(r.en_json().as_bytes(), Composant::List).expect("relue");
        assert_eq!(relue.donnees, r.donnees, "{} : écrite puis relue", nom(c));
    }
}
