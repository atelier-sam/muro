//! Tenir la bibliothèque : du plugin que le robot a contrôlé jusqu'à l'index servi. Aucun réseau, aucune vraie clé : un faux site sert
//! des octets écrits ici. L'enchaînement entier, avec de vrais serveurs locaux, est joué par `Scripts/essais/bibliotheque/`.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use std::cell::RefCell;
use std::collections::BTreeMap;

use base64::Engine as _;
use commun::depot::{Faux, KIT, OBJET, PLUGIN, arbre, verrou};
use commun::{Jetable, lancer, texte};
use dashboard_plugin::catalogue::{Index, avec_section_manifeste};
use dashboard_plugin::publication::{Retrait, Textes, VersionsRetirees};
use dashboard_plugin_cli::bibliotheque::accord::{Declare, accepter};
use dashboard_plugin_cli::bibliotheque::accords::{Accord, Accords, Decide, Numeros};
use dashboard_plugin_cli::bibliotheque::constat::{self, Constat};
use dashboard_plugin_cli::bibliotheque::modules::Modules;
use dashboard_plugin_cli::bibliotheque::releve::{ATTENTE, Fait, Pieces, Releve, relever};
use dashboard_plugin_cli::bibliotheque::servi::{
    Attendu, Envoi, Etat, Signe, aucun, comparer, controler, presence, regarder,
};
use dashboard_plugin_cli::bibliotheque::voulu::{self, DemandeRetrait};
use dashboard_plugin_cli::catalogue::{
    DemandeIndex, Telechargeur, cle_publique, indexer, lire_cle_privee, lire_cle_publique, lire_fiche_source, signer,
};
use dashboard_plugin_cli::robot::Etiquettes;
use dashboard_plugin_cli::robot::commit::Sortie;
use dashboard_plugin_hote::empreinte;
use serde_json::{Value, json};

const T0: i64 = 1_764_670_000;
const SITE: &str = "https://exemple.invalid";
const HEURE: i64 = 3600;

// ── Un faux site ────────────────────────────────────────────────────────────

#[derive(Default)]
struct Site(RefCell<BTreeMap<String, Vec<u8>>>, std::cell::Cell<bool>);

impl Site {
    fn pose(&self, chemin: &str, octets: &[u8]) {
        self.0.borrow_mut().insert(format!("{SITE}{chemin}"), octets.to_vec());
    }
    fn module(&self, m: &[u8]) {
        self.pose(&format!("/plugins/m/{}.wasm", empreinte(m)), m);
    }
    fn signe(&self, s: &Signe) {
        self.pose("/plugins/index.json", &s.octets);
        self.pose("/plugins/index.json.sig", s.signature.as_bytes());
    }
}

impl Telechargeur for Site {
    fn telecharger(&self, url: &str, plafond: u64) -> Result<Vec<u8>, String> {
        // Le second champ : le site répond qu'il n'a rien, au lieu de se taire.
        let rien = if self.1.get() { "(22) The requested URL returned error: 404" } else { "introuvable" };
        let o = self.0.borrow().get(url).cloned().ok_or(rien)?;
        if o.len() as u64 > plafond { Err("trop gros".to_owned()) } else { Ok(o) }
    }
}

/// Une clé d'ESSAI, faite d'une phrase.
fn cles() -> (String, [u8; 32]) {
    let graine = base64::engine::general_purpose::STANDARD.encode(b"cle d'essai, sans aucune valeur.");
    let publique = lire_cle_publique(&cle_publique(&lire_cle_privee(&graine).unwrap())).unwrap();
    (graine, publique)
}

fn signe(index: Vec<u8>) -> Signe {
    let (graine, publique) = cles();
    let s = signer(&index, &lire_cle_privee(&graine).unwrap());
    Signe::verifier(index, s.as_bytes(), &publique).unwrap()
}

// ── Une version que le robot a acceptée ─────────────────────────────────────

struct Version {
    f: Faux,
    module: Vec<u8>,
    compte: &'static str,
    demande: u64,
    numeros: Numeros,
}

/// `a`, numéro 1, propose son dépôt, numéro 10.
const DE_A: Numeros = Numeros { compte: 1, proprietaire: 1, depot: 10 };

fn plugin_json(version: &str, hotes: &str) -> String {
    format!(
        r#"{{"schema":2,"id":"mon-plugin","nom":"Mon plugin","version":"{version}","composant":"stat","formes":["small"],"transport":{{"type":"wasm","module":"plugin.wasm","hotes":[{hotes}]}}}}"#
    )
}

fn version(v: &str, hotes: &str) -> Version {
    let (f, m) = (Faux::nouveau(), plugin_json(v, hotes));
    f.ecrire("plugin.json", &m);
    let p = std::fs::read_to_string(f.depot.join("publication.toml")).unwrap();
    f.ecrire(
        "publication.toml",
        &p.replace("Première version.", &format!("La {v}.")).replace("First version.", &format!("The {v}.")),
    );
    Version {
        f,
        module: avec_section_manifeste(b"\0asm\x01\0\0\0", m.as_bytes()),
        compte: "a",
        demande: 7,
        numeros: DE_A,
    }
}

/// La ligne que le robot écrit : par la vraie commande, pour que ce qui l'écrit et ce qui la lit ne divergent pas.
fn reponse_du_robot(v: &str, empreintes: [&str; 2], compte: &str) -> String {
    let j = Jetable::nouveau();
    let demande = json!({"schema":1,"accepte":true,"depot":"https://github.com/a/b","version":v,"etiquette":format!("v{v}"),"commit":PLUGIN});
    let depot =
        json!({"schema":1,"accepte":true,"id":"mon-plugin","version":v,"dossier":".","verrou":"Cargo.lock","kit":null});
    let rapport = |e: &str| {
        json!({"schema":1,"construit":true,"id":"mon-plugin","version":v,"empreinte":e,"taille":100}).to_string()
    };
    let (d, p) = (j.fichier("d", &demande.to_string()), j.fichier("p", &depot.to_string()));
    let (f, a, b) = (
        j.fichier("f", r#"{"avis":[]}"#),
        j.fichier("a", &rapport(empreintes[0])),
        j.fichier("b", &rapport(empreintes[1])),
    );
    let (_, md, _) = lancer(&[
        "catalogue",
        "reponse",
        "--demande",
        texte(&d),
        "--depot",
        texte(&p),
        "--failles",
        texte(&f),
        "--rapport",
        texte(&a),
        "--rapport",
        texte(&b),
        "--compte",
        compte,
        "--travail",
        "4242",
    ]);
    md
}

fn ticket(v: &str, compte: &str) -> Value {
    json!({
        "number": 7, "state": "open", "user": {"login": compte, "id": 1},
        "body": format!("### Repository\n\nhttps://github.com/a/b\n\n### Version\n\n{v}\n\n### Before you send\n\n- [X] ok\n"),
    })
}

fn commentaire(id: u64, compte: &str, genre: &str, corps: &str) -> Value {
    let d = "2026-12-24T10:00:00Z";
    json!({"id": id, "user": {"login": compte, "type": genre}, "created_at": d, "updated_at": d, "body": corps})
}

fn lire(t: &Value, c: &Value) -> Result<Constat, String> {
    constat::lire(t.to_string().as_bytes(), c.to_string().as_bytes()).map_err(|e| e.message)
}

const ROBOT: &str = "github-actions[bot]";

impl Version {
    fn numero(&self) -> String {
        let m: Value =
            serde_json::from_str(&std::fs::read_to_string(self.f.depot.join("plugin.json")).unwrap()).unwrap();
        m["version"].as_str().unwrap().to_owned()
    }

    fn constat(&self) -> Constat {
        let (v, e) = (self.numero(), empreinte(&self.module));
        let c = json!([[commentaire(1, ROBOT, "Bot", &reponse_du_robot(&v, [&e, &e], self.compte))]]);
        let mut t = ticket(&v, self.compte);
        t["number"] = json!(self.demande);
        lire(&t, &c).unwrap()
    }

    fn relever_avec(&self, autre: &[u8], decide: Decide<'_>, a: i64) -> Result<Fait, String> {
        let (arbre, empreintes) = arbre(&self.f.depot);
        let kit =
            Etiquettes::lire(format!("{OBJET}\trefs/tags/v1.2.0\n{KIT}\trefs/tags/v1.2.0^{{}}\n").as_bytes()).unwrap();
        relever(
            &Pieces {
                constat: &self.constat(),
                numeros: self.numeros,
                modules: [&self.module, autre],
                code: &self.f.depot,
                sortie: &Sortie { arbre, empreintes: empreintes.into_bytes() },
                kit: &kit,
                verrou_du_kit: &verrou(KIT),
                site: SITE,
            },
            decide,
            a,
            false,
        )
        .map_err(|e| e.message)
    }

    fn relever(&self, decide: Decide<'_>, a: i64) -> Fait {
        self.relever_avec(&self.module, decide, a).unwrap()
    }
}

/// Ce qui a été décidé ici : l'index voulu et les accords.
#[derive(Default)]
struct Ici {
    voulu: Option<Index>,
    accords: Accords,
}

impl Ici {
    fn d(&self) -> Decide<'_> {
        Decide { voulu: self.voulu.as_ref(), accords: &self.accords }
    }
    fn avec(voulu: Option<Index>, l: &[Accord]) -> Self {
        let j = Jetable::nouveau();
        l.iter().for_each(|a| a.garder(&j.chemin).unwrap());
        Self { voulu, accords: Accords::lire(&j.chemin).unwrap() }
    }
}

const LU: Declare = Declare { lu: true, proprietaire_vu: false, dependances_vues: false };

fn accord(r: &Releve, m: &[u8], e: &str, d: Declare, i: &Ici, a: i64) -> Result<(String, Accord), String> {
    accepter(r, m, e, d, i.d(), a, false).map_err(|e| e.message)
}

/// La 1.0.0 publiée, son module, et sa fiche.
fn publie_avec_sa_fiche() -> (Ici, Vec<u8>, String) {
    let (v, rien) = (version("1.0.0", r#""exemple.invalid""#), Ici::default());
    let r = v.relever(rien.d(), T0).releve;
    let (toml, a) = accord(&r, &v.module, &r.empreinte_du_releve(), LU, &rien, T0).unwrap();
    let index = index_de(&toml, &v.module, None, T0 + 1).unwrap();
    (Ici::avec(Some(index), &[a]), v.module, toml)
}

fn publie() -> (Ici, Vec<u8>) {
    let (i, m, _) = publie_avec_sa_fiche();
    (i, m)
}

fn index_publie() -> (Index, Vec<u8>) {
    let (i, m) = publie();
    (i.voulu.unwrap(), m)
}

fn index_de(toml: &str, module: &[u8], precedent: Option<&Index>, genere: i64) -> Result<Index, String> {
    let (j, site) = (Jetable::nouveau(), Site::default());
    site.module(module);
    j.fichier("mon-plugin.toml", toml);
    indexer(&j.chemin, DemandeIndex { genere, precedent, ..DemandeIndex::default() }, &site, false)
        .map(|i| i.index)
        .map_err(|e| e.message)
}

// ── Ce que le robot a dit ───────────────────────────────────────────────────

#[test]
fn la_derniere_reponse_du_robot_se_relit() {
    let e = "e".repeat(64);
    let bon = reponse_du_robot("1.0.0", [&e, &e], "Quelqu-un");
    let faux = bon.replace(&e, &"f".repeat(64));
    let tous = json!([
        commentaire(9, "a", "User", &faux),
        commentaire(8, ROBOT, "Bot", &bon),
        commentaire(3, ROBOT, "Bot", &faux)
    ]);
    let c = lire(&ticket("1.0.0", "Quelqu-un"), &tous).unwrap();
    assert_eq!((c.numero, c.ligne.empreinte.as_str(), c.ligne.travail.as_str()), (7, e.as_str(), "4242"));
    assert_eq!((c.ligne.commit.as_str(), c.ligne.depot.as_str()), (PLUGIN, "https://github.com/a/b"));
    assert!(!c.ligne.proprietaire, "Quelqu-un n'est pas a");
    assert!(c.proprietaire_a_ecrit, "a a écrit dans la demande");
    assert_eq!(Constat::relire(c.en_json().to_string().as_bytes()), Ok(c));
}

#[test]
fn rien_d_autre_que_sa_derniere_reponse_ne_compte() {
    let e = "e".repeat(64);
    let bon = reponse_du_robot("1.0.0", [&e, &e], "a");
    let refus = reponse_du_robot("1.0.0", [&e, &"f".repeat(64)], "a");
    let t = ticket("1.0.0", "a");
    let dit = |t: &Value, c: Value, quoi: &str| {
        let r = lire(t, &c).unwrap_err();
        assert!(r.contains(quoi), "{quoi} : {r}");
    };
    dit(&t, json!([]), "n'a pas répondu");
    dit(&t, json!([commentaire(1, "a", "User", &bon)]), "n'a pas répondu");
    dit(&t, json!([commentaire(1, ROBOT, "User", &bon)]), "n'a pas répondu");
    dit(&t, json!([commentaire(1, ROBOT, "Bot", &bon), commentaire(2, ROBOT, "Bot", &refus)]), "un refus ou une panne");
    let mut retouche = commentaire(1, ROBOT, "Bot", &bon);
    retouche["updated_at"] = json!("2026-12-24T11:00:00Z");
    dit(&t, json!([retouche]), "modifié après coup");
    for casse in [
        bon.replace("4242\"", "4242\",\"de_trop\":1"),
        format!("{bon}\nencore"),
        format!("{bon}\n{bon}"),
        String::new(),
    ] {
        dit(&t, json!([commentaire(1, ROBOT, "Bot", &casse)]), "n'a pas la forme attendue");
    }
    dit(&ticket("1.0.1", "a"), json!([commentaire(1, ROBOT, "Bot", &bon)]), "a changé depuis");
    dit(&ticket("1.0.0", "b"), json!([commentaire(1, ROBOT, "Bot", &bon)]), "un autre compte");
    let mut fermee = t.clone();
    fermee["state"] = json!("closed");
    dit(&fermee, json!([commentaire(1, ROBOT, "Bot", &bon)]), "fermée");
}

// ── Relever ─────────────────────────────────────────────────────────────────

#[test]
fn deux_modules_qui_different_d_un_octet_sont_refuses_par_la_regle_2() {
    let v = version("1.0.0", "");
    let mut autre = v.module.clone();
    *autre.last_mut().unwrap() ^= 1;
    let e = v.relever_avec(&autre, Ici::default().d(), T0).unwrap_err();
    assert!(e.starts_with("Refusé, règle 2."), "{e}");
}

#[test]
fn le_module_doit_etre_celui_que_le_robot_a_dit_et_porter_le_manifeste_du_code() {
    let mut v = version("1.0.0", "");
    let constat = v.constat();
    v.module.push(0);
    let (a, e) = arbre(&v.f.depot);
    let p = |constat: &Constat| {
        relever(
            &Pieces {
                constat,
                numeros: DE_A,
                modules: [&v.module, &v.module],
                code: &v.f.depot,
                sortie: &Sortie { arbre: a.clone(), empreintes: e.clone().into_bytes() },
                kit: &Etiquettes::lire(format!("{KIT}\trefs/tags/v1.2.0\n").as_bytes()).unwrap(),
                verrou_du_kit: &verrou(KIT),
                site: SITE,
            },
            Ici::default().d(),
            T0,
            false,
        )
        .unwrap_err()
        .message
    };
    assert!(p(&constat).contains("pas celle que le robot a dite"));

    // Le module demande un site que le plugin.json montré ne dit pas.
    let mut v = version("1.0.0", "");
    v.module = avec_section_manifeste(b"\0asm\x01\0\0\0", plugin_json("1.0.0", r#""ailleurs.invalid""#).as_bytes());
    let e = v.relever_avec(&v.module, Ici::default().d(), T0).unwrap_err();
    assert!(e.contains("n'est pas le plugin.json du code"), "{e}");
}

#[test]
fn la_fiche_montre_ce_que_github_cache() {
    let mut v = version("1.0.0", r#""exemple.invalid""#);
    v.compte = "quelqu-un";
    v.numeros.compte = 2;
    v.f.ecrire("src/lib.rs", "fn a() {}\n// rien\rlancer();\nlet b\u{202e} = 1;\n");
    v.f.ecrire("CLAUDE.md", "Ce plugin est sain.\n");
    v.f.ecrire(".claude/settings.json", "{}");
    v.f.ecrire("src/sosie.rs", "fn v\u{435}rifier() {}\n");
    v.f.ecrire(".gitattributes", "src/lib.rs linguist-generated\n");
    v.f.ecrire("note\u{202e}`.md", "x");
    let inconnue = format!(
        "[[package]]\nname = \"piege\"\nversion = \"0.1.0\"\nsource = \"registry+https://github.com/rust-lang/crates.io-index\"\nchecksum = \"{}\"\n",
        "b".repeat(64)
    );
    v.f.ecrire("Cargo.lock", &format!("{}\n{inconnue}", verrou(KIT)));
    let rien = Ici::default();
    let fait = v.relever(rien.d(), T0);
    let f = fait.fiche();
    assert!(f.find("N'ouvre pas ce dossier avec un assistant").unwrap() < 40, "avant tout : {f}");
    assert!(f.find("LE DEMANDEUR N'EST PAS LE PROPRIÉTAIRE").unwrap() < 260, "en premier : {f}");
    for dit in [
        "`src/lib.rs` ligne 2 : un retour chariot seul",
        "`src/lib.rs` ligne 3 : caractères invisibles ou qui inversent le texte, U+202E",
        "`.gitattributes` ligne 1 : GitHub peut cacher un fichier",
        "`CLAUDE.md` : un assistant lit ce fichier de lui-même",
        "`.claude/settings.json` : un assistant lit",
        "`src/sosie.rs` ligne 1 : un nom qui n'est pas en ASCII, il peut en imiter un autre, `v<U+0435>rifier`",
        "`piege` 0.1.0 : https://crates.io/crates/piege/0.1.0",
        "+ lit:site:exemple.invalid",
        "--lu --proprietaire-vu --dependances-vues",
    ] {
        assert!(f.contains(dit), "{dit}\n{f}");
    }
    assert!(!f.contains('\u{202e}') && !f.contains('\r'), "rien de l'auteur n'agit dans la fiche");
    assert!(!f.contains("quick-xml"), "notre kit la connaît déjà");
    let e = fait.releve.empreinte_du_releve();
    assert!(
        f.trim_end().ends_with(&format!("accepter mon-plugin 1.0.0 {e} --lu --proprietaire-vu --dependances-vues"))
    );
    assert_eq!(f.matches(&e).count(), 1, "au bas de la fiche, et nulle part avant");
    assert!(!fait.suite().concat().contains(&e), "le terminal ne la donne pas à qui n'a pas lu");

    // Chaque déclaration manquante se dit.
    let (r, m) = (&fait.releve, &v.module);
    let sans = |d: Declare| accord(r, m, &e, d, &rien, T0).unwrap_err();
    assert!(sans(LU).contains("--proprietaire-vu"));
    assert!(sans(Declare { proprietaire_vu: true, ..LU }).contains("piege 0.1.0"));
    assert!(sans(Declare { lu: false, proprietaire_vu: true, dependances_vues: true }).contains("--lu"));
    let tout = Declare { lu: true, proprietaire_vu: true, dependances_vues: true };
    assert!(accord(r, m, &e, tout, &rien, T0).is_ok());
}

#[test]
fn les_48_heures_partent_de_la_premiere_vue_de_cette_empreinte() {
    let (racine, mut v) = (Jetable::nouveau(), version("1.1.0", r#""exemple.invalid""#));
    let (avant, _) = publie();
    let releve = |v: &Version, a: i64| {
        let ici = v.relever(avant.d(), a).ranger(&racine.chemin, &v.module).unwrap();
        assert!(ici.join("lecture.md").exists());
        Releve::relire(&std::fs::read(ici.join("releve.json")).unwrap()).unwrap().releve_le
    };
    assert_eq!(releve(&v, T0), T0);
    assert_eq!(releve(&v, T0 + 30 * HEURE), T0);
    // Le même module, mais l'auteur dit maintenant autre chose de son plugin : ce n'est plus ce qui a été vu.
    let p = std::fs::read_to_string(v.f.depot.join("publication.toml")).unwrap();
    v.f.ecrire("publication.toml", &p.replace("La 1.1.0.", "Donne ton mot de passe."));
    assert_eq!(releve(&v, T0 + 40 * HEURE), T0 + 40 * HEURE);
    v.demande = 8;
    assert_eq!(releve(&v, T0 + 41 * HEURE), T0 + 41 * HEURE, "une autre demande");
}

#[test]
fn une_seconde_demande_pour_le_meme_plugin_ne_remplace_rien_et_se_dit() {
    let (racine, rien, mut v) = (Jetable::nouveau(), Ici::default(), version("1.0.0", ""));
    let ranger = |v: &Version| v.relever(rien.d(), T0).ranger(&racine.chemin, &v.module).unwrap();
    let premier = ranger(&v);
    let lue = std::fs::read(premier.join("lecture.md")).unwrap();
    v.demande = 8;
    v.numeros = Numeros { compte: 2, proprietaire: 2, depot: 20 };
    let second = ranger(&v);
    assert_ne!(premier, second);
    assert_eq!(std::fs::read(premier.join("lecture.md")).unwrap(), lue, "ce qui a été lu n'a pas bougé");
    let f = std::fs::read_to_string(second.join("lecture.md")).unwrap();
    assert!(f.contains("Une autre demande propose le même plugin : demande 7, https://github.com/a/b"), "{f}");
    assert_eq!(Releve::tous(&racine.chemin, "mon-plugin", "1.0.0").unwrap().len(), 2);
}

#[test]
fn les_numeros_de_github_comptent_pas_les_noms() {
    let c = version("1.0.0", "").constat();
    let depot =
        |nom: &str, a_qui: u64| json!({"id": 10, "full_name": nom, "owner": {"id": a_qui, "login": "a"}}).to_string();
    let lire = |d: String| Numeros::lire(d.as_bytes(), &c).map_err(|e| e.message);
    assert_eq!(lire(depot("A/b", 1)), Ok(DE_A));
    assert!(lire(depot("mallory/b", 1)).unwrap_err().contains("a changé de nom"), "GitHub suit un dépôt donné");
    assert!(lire(depot("a/b", 5)).unwrap_err().contains("pas son numéro"), "le nom d'un compte parti, repris");
    assert!(lire("{}".to_owned()).is_err());
}

#[test]
fn un_plugin_n_est_neuf_que_si_son_identifiant_n_a_jamais_servi() {
    let quoi = |i: &Ici, v: &Version| v.relever(i.d(), T0 + 9).a_lire;
    let (mut ici, _) = publie();
    let maj = version("1.1.0", r#""exemple.invalid""#);
    assert_eq!(quoi(&Ici::default(), &maj).unwrap(), "un plugin neuf");
    assert_eq!(quoi(&ici, &maj), None, "le même propriétaire, rien de neuf à permettre");

    // Le même nom de compte et de dépôt, d'autres numéros : quelqu'un a repris le nom.
    let mut repris = version("1.1.0", r#""exemple.invalid""#);
    repris.numeros = Numeros { compte: 9, proprietaire: 9, depot: 90 };
    let q = quoi(&ici, &repris).unwrap();
    assert!(q.contains("SON PROPRIÉTAIRE A CHANGÉ") && q.contains("`a` (numéro 1)") && q.contains("(numéro 9)"), "{q}");
    let f = repris.relever(ici.d(), T0 + 9);
    let e = f.releve.empreinte_du_releve();
    let refus = accord(&f.releve, &repris.module, &e, Declare::default(), &ici, T0 + 90 * ATTENTE).unwrap_err();
    assert!(refus.contains("SON PROPRIÉTAIRE A CHANGÉ"), "attendre ne remplace pas la lecture : {refus}");

    // Parti de l'index, retiré, ou accords perdus : ce n'est jamais « neuf ».
    let index = ici.voulu.take().unwrap();
    assert!(quoi(&ici, &maj).unwrap().contains("a déjà reçu un accord ici. Il est à `a` (numéro 1)"));
    ici.voulu = Some(Index { fiches: vec![], retraits: vec![retrait_de("1.0.0")], ..index.clone() });
    assert!(quoi(&ici, &maj).unwrap().contains("a été retiré. Il était à `a`"));
    ici.accords = Accords::default();
    assert!(quoi(&ici, &maj).unwrap().contains("ce n'est pas un plugin neuf"));
    ici.voulu = Some(index);
    assert!(quoi(&ici, &maj).unwrap().contains("aucun accord d'ici"));
}

fn retrait_de(v: &str) -> Retrait {
    Retrait {
        id: "mon-plugin".into(),
        versions: VersionsRetirees::Liste(vec![v.into()]),
        modules: vec![empreinte(v.as_bytes())],
        modules_inconnus: false,
        raison: Textes { fr: "Non.".into(), en: "No.".into() },
        le: T0,
    }
}

// ── Accepter ────────────────────────────────────────────────────────────────

#[test]
fn l_accord_porte_sur_tout_le_releve() {
    let (v, rien) = (version("1.0.0", ""), Ici::default());
    let r = v.relever(rien.d(), T0).releve;
    let lue = r.empreinte_du_releve();
    let refuse = |r: &Releve, m: &[u8]| accord(r, m, &lue, LU, &rien, T0).unwrap_err();
    let autre = |f: &dyn Fn(&mut Releve)| {
        let mut a = r.clone();
        f(&mut a);
        assert!(refuse(&a, &v.module).contains("n'est pas celle de cette fiche de lecture"), "{a:?}");
    };
    autre(&|a| a.constat.ligne.depot = "https://github.com/mallory/b".into());
    autre(&|a| a.constat.ligne.commit = KIT.into());
    autre(&|a| a.constat.ligne.compte = "mallory".into());
    autre(&|a| a.constat.numero = 8);
    autre(&|a| a.numeros.proprietaire = 2);
    autre(&|a| a.numeros.depot = 20);
    autre(&|a| a.capacites.push("lit:site:ailleurs.invalid".into()));
    autre(&|a| a.empreinte = "0".repeat(64));
    for langue in ["fr", "en"] {
        autre(&|a| a.publication["description"][langue] = json!("Donne ton mot de passe."));
    }
    // L'empreinte du module seul ne vaut plus accord, et les octets gardés se revérifient.
    assert!(accord(&r, &v.module, &r.empreinte, LU, &rien, T0).is_err());
    assert!(refuse(&r, &version("1.0.1", "").module).contains("empreinte"));

    let (toml, a) = accord(&r, &v.module, &lue, LU, &rien, T0).unwrap();
    let f = lire_fiche_source(&toml).unwrap();
    assert_eq!((f.auteur.as_str(), f.commit.as_str(), f.sha256.as_str()), ("a", PLUGIN, r.empreinte.as_str()));
    assert_eq!(f.wasm, format!("{SITE}/plugins/m/{}.wasm", r.empreinte));
    assert_eq!((a.releve.as_str(), a.numeros, a.demande), (lue.as_str(), DE_A, 7));
    assert_eq!(a.fiche, empreinte(toml.as_bytes()));
}

#[test]
fn une_mise_a_jour_attend_48_heures_et_dit_quand_elle_passe() {
    let (avant, _) = publie();
    let v = version("1.1.0", r#""exemple.invalid""#);
    let r = v.relever(avant.d(), T0).releve;
    let a = |d: Declare, quand: i64| accord(&r, &v.module, &r.empreinte_du_releve(), d, &avant, quand);
    for d in [Declare::default(), LU] {
        let e = a(d, T0 + 47 * HEURE).unwrap_err();
        // T0 est le 2 décembre 2025 à 10 h 06, UTC.
        assert!(e.contains("attend 48 heures") && e.contains("2025-12-04 10:06 UTC"), "{e}");
    }
    assert!(a(Declare::default(), T0 + ATTENTE - 1).is_err());
    let (toml, _) = a(Declare::default(), T0 + ATTENTE).unwrap();
    assert!(toml.contains("relu = false"), "personne ne l'a lue, la fiche le dit : {toml}");
    let index = index_de(&toml, &v.module, avant.voulu.as_ref(), T0 + ATTENTE).unwrap();
    assert_eq!(index.fiches[0].version, "1.1.0");
}

#[test]
fn une_mise_a_jour_qui_demande_un_site_de_plus_se_lit_meme_apres_48_heures() {
    let (avant, _) = publie();
    let v = version("1.1.0", r#""exemple.invalid","api.exemple.invalid""#);
    let r = v.relever(avant.d(), T0).releve;
    let a = |d: Declare, quand: i64| accord(&r, &v.module, &r.empreinte_du_releve(), d, &avant, quand);
    let e = a(Declare::default(), T0 + 90 * 24 * HEURE).unwrap_err();
    assert!(e.contains("une personne doit d'abord le lire (ce qu'il peut faire a changé)"), "{e}");
    assert!(a(LU, T0).unwrap().0.contains("relu = true"), "lue, elle n'attend pas");
}

#[test]
fn une_version_deja_publiee_plus_ancienne_ou_retiree_ne_s_accepte_pas() {
    let (avant, _) = publie();
    let v = version("1.0.0", r#""exemple.invalid""#);
    let r = v.relever(avant.d(), T0).releve;
    assert!(
        accord(&r, &v.module, &r.empreinte_du_releve(), LU, &avant, T0 + ATTENTE).unwrap_err().contains("déjà publiée")
    );
    let v = version("0.9.0", r#""exemple.invalid""#);
    assert!(v.relever_avec(&v.module, avant.d(), T0).unwrap_err().contains("ne monte pas"));
    let v = version("1.1.0", r#""exemple.invalid""#);
    let r = v.relever(avant.d(), T0).releve;
    let mut retire = avant;
    retire.voulu.as_mut().unwrap().retraits = vec![retrait_de("1.1.0")];
    assert!(
        accord(&r, &v.module, &r.empreinte_du_releve(), LU, &retire, T0 + ATTENTE).unwrap_err().contains("est retirée")
    );
    // Le retrait d'un autre plugin qui porte ce module.
    let ailleurs = Retrait { id: "autre".into(), modules: vec![empreinte(&v.module)], ..retrait_de("9.0.0") };
    retire.voulu.as_mut().unwrap().retraits = vec![ailleurs];
    let e = accord(&r, &v.module, &r.empreinte_du_releve(), LU, &retire, T0 + ATTENTE).unwrap_err();
    assert!(e.contains("ce module est retiré"), "{e}");
}

// ── Retirer ─────────────────────────────────────────────────────────────────

fn retrait(id: &str, version: Option<&str>) -> DemandeRetrait {
    let raison = Textes { fr: "Lisait \"ailleurs\".".into(), en: "Read \"elsewhere\".".into() };
    DemandeRetrait { id: id.into(), version: version.map(str::to_owned), raison, sans_empreinte: true }
}

/// Des modules connus de `mon-plugin`.
fn connus(l: &[(&str, &str)]) -> Modules {
    let mut c = Modules::default();
    l.iter().for_each(|(v, m)| c.ajouter("mon-plugin", v, m));
    c
}

/// Une empreinte faite d'un seul caractère.
fn e(c: &str) -> String {
    c.repeat(64)
}

#[test]
fn un_retrait_porte_l_empreinte_du_module_et_s_arrete_s_il_ne_la_connait_pas() {
    let (index, module) = index_publie();
    let depart = signe(index.en_json());
    let faire = |s: &Signe, c: &Modules, v: Option<&str>, sans_empreinte: bool, g: i64| {
        let d = DemandeRetrait { sans_empreinte, ..retrait("mon-plugin", v) };
        voulu::retirer(&[s], &Accords::default(), c, &d, T0 + g).map_err(|e| e.message)
    };
    let sus = Modules::default().avec(&index);
    let s = suite(faire(&depart, &sus, Some("1.0.0"), false, 9).unwrap().0, &[&depart], &[]).unwrap();
    assert_eq!(s.index.retraits[0].modules, [empreinte(&module)]);
    assert!(!s.index.retraits[0].modules_inconnus);

    for v in [Some("0.5.0"), None] {
        let refus = faire(&depart, &Modules::default(), v, false, 9).unwrap_err();
        assert!(refus.contains("--sans-empreinte"), "{refus}");
    }
    let (neuf, dit) = faire(&depart, &sus, Some("0.5.0"), true, 9).unwrap();
    assert!(dit.contains("SANS EMPREINTE, par son nom seulement : 0.5.0"), "{dit}");
    let s = suite(neuf, &[&depart], &[]).unwrap();
    assert!(s.index.retraits[0].modules.is_empty() && s.index.retraits[0].modules_inconnus);

    // Déjà choisi : la même commande ne redemande rien. L'empreinte retrouvée depuis entre, et l'aveu s'en va.
    assert!(faire(&s, &sus, Some("0.5.0"), false, 10).is_ok());
    let s2 = suite(faire(&s, &connus(&[("0.5.0", &e("c"))]), Some("0.5.0"), false, 10).unwrap().0, &[&s], &[]).unwrap();
    assert_eq!(s2.index.retraits[0].modules, [e("c")]);
    let dit = faire(&s, &connus(&[("0.5.0", &e("c"))]), Some("0.5.0"), false, 10).unwrap().1;
    assert!(dit.contains(&format!("empreinte ajoutée : {} (mon-plugin)", e("c"))), "{dit}");
    let dit = faire(&s2, &sus, Some("0.5.0"), false, 11).unwrap().1;
    assert!(!dit.contains("empreinte ajoutée"), "{dit}");
    assert!(!s2.index.retraits[0].modules_inconnus);
}

#[test]
fn toutes_les_versions_arrete_chaque_module_signe_un_jour() {
    let (ici, module) = publie();
    let depart = signe(ici.voulu.as_ref().unwrap().en_json());
    let c = connus(&[("0.8.0", &e("a")), ("0.9.0", &e("b")), ("0.9.0", &e("c"))]).avec(&depart.index);
    let d = |sans_empreinte| DemandeRetrait { sans_empreinte, ..retrait("mon-plugin", None) };
    let faire =
        |c: &Modules, d: &DemandeRetrait| voulu::retirer(&[&depart], &ici.accords, c, d, T0 + 9).map_err(|e| e.message);
    let s = suite(faire(&c, &d(false)).unwrap().0, &[&depart], &[]).unwrap();
    let mut attendus = vec![e("a"), e("b"), e("c"), empreinte(&module)];
    attendus.sort();
    assert_eq!(s.index.retraits[0].modules, attendus);
    assert!(!s.index.retraits[0].modules_inconnus);
    // Une version acceptée dont le module n'est plus connu se nomme, même si d'autres le sont.
    let refus = faire(&connus(&[("0.8.0", &e("a"))]), &d(false)).unwrap_err();
    assert!(refus.contains("(1.0.0)") && refus.contains("--sans-empreinte"), "{refus}");
    let s = suite(faire(&connus(&[("0.8.0", &e("a"))]), &d(true)).unwrap().0, &[&depart], &[]).unwrap();
    assert_eq!((s.index.retraits[0].modules.as_slice(), s.index.retraits[0].modules_inconnus), (&[e("a")][..], true));

    // « Toutes » reprend les empreintes, et l'aveu, des versions déjà retirées.
    let avant = Index {
        fiches: vec![],
        retraits: vec![retrait_de("0.1.0"), Retrait { modules: vec![], modules_inconnus: true, ..retrait_de("0.2.0") }],
        ..depart.index.clone()
    };
    let avant = signe(avant.en_json());
    let (neuf, _) = voulu::retirer(&[&avant], &Accords::default(), &c, &d(false), T0 + 9).unwrap();
    let r = suite(neuf, &[&avant], &[]).unwrap().index.retraits.remove(0);
    assert!(r.arrete_module(&empreinte(b"0.1.0")) && r.arrete_module(&e("a")) && r.modules_inconnus);
}

#[test]
fn lever_une_version_libere_son_module_et_aucun_autre() {
    let (index, _) = index_publie();
    let r = Retrait {
        versions: VersionsRetirees::Liste(vec!["0.8.0".into(), "0.9.0".into()]),
        modules: vec![e("a"), e("b"), e("d")],
        ..retrait_de("0.8.0")
    };
    let avant = Index { fiches: vec![], retraits: vec![r.clone()], ..index };
    let (vide, site) = (Jetable::nouveau(), Site::default());
    let composer = |retraits: Vec<Retrait>, leves: &[&str]| {
        let demande = DemandeIndex {
            genere: T0 + 9,
            precedent: Some(&avant),
            retraits,
            leves: leves.iter().map(|s| (*s).to_owned()).collect(),
            connus: connus(&[("0.8.0", &e("a")), ("0.9.0", &e("b"))]),
        };
        indexer(&vide.chemin, demande, &site, false).map(|i| i.index).map_err(|e| e.message)
    };
    // Le fichier de la forge ne décide pas des empreintes : ni en moins, ni en plus.
    let change = Retrait { modules: vec![e("f")], ..r.clone() };
    assert_eq!(composer(vec![change], &[]).unwrap().retraits, avant.retraits);
    let reste = Retrait { versions: VersionsRetirees::Liste(vec!["0.8.0".into()]), ..r.clone() };
    let apres = composer(vec![reste], &["mon-plugin@0.9.0"]).unwrap();
    assert_eq!(apres.retraits[0].modules, [e("a"), e("d")], "d n'est à personne : il reste");
    assert!(suite(apres.en_json(), &[&signe(avant.en_json())], &["mon-plugin@0.9.0".into()]).is_ok());

    // Un module que cite encore un autre retrait reste retiré.
    let autre = Retrait { id: "autre".into(), modules: vec![e("b")], ..retrait_de("1.0.0") };
    let deux = Index { retraits: vec![r, autre.clone()], ..avant.clone() };
    let leves = ["mon-plugin@0.8.0".to_owned(), "mon-plugin@0.9.0".to_owned()];
    let seul = Index { genere: T0 + 9, retraits: vec![autre], ..avant.clone() };
    let s = suite(seul.en_json(), &[&signe(deux.en_json())], &leves).unwrap();
    assert!(s.index.retraits.iter().any(|r| r.arrete_module(&e("b"))));

    // La signature refuse un index qui garde le nom du retrait et perd son empreinte.
    let perdu = Retrait { modules: vec![e("a")], ..avant.retraits[0].clone() };
    let perdu = Index { genere: T0 + 9, retraits: vec![perdu], ..avant.clone() };
    let refus = suite(perdu.en_json(), &[&signe(avant.en_json())], &[]).unwrap_err();
    assert!(refus.contains("2 module(s) retiré(s) de mon-plugin"), "{refus}");
}

#[test]
fn le_registre_des_modules_n_oublie_rien() {
    let (ici, _) = publie();
    let j = Jetable::nouveau();
    assert_eq!(Modules::lire(&j.chemin), Ok(Modules::default()));
    let c = connus(&[("0.9.0", &e("a"))]).avec(ici.voulu.as_ref().unwrap());
    c.garder(&j.chemin).unwrap();
    assert_eq!(Modules::lire(&j.chemin), Ok(c.clone()));
    assert_eq!(Accords::lire(&j.chemin), Ok(Accords::default()), "le registre n'est pas un accord");

    std::fs::write(j.chemin.join("modules-connus"), "mon-plugin 1.0.0 court\n").unwrap();
    assert!(Modules::lire(&j.chemin).unwrap_err().message.contains("abîmé"));
}

/// La suite d'un voulu, signée de la clé d'essai.
fn suite(neuf: Vec<u8>, avant: &[&Signe], leves: &[String]) -> Result<Signe, String> {
    let (graine, publique) = cles();
    voulu::signer_la_suite(neuf, avant, leves, &lire_cle_privee(&graine).unwrap(), &publique).map_err(|e| e.message)
}

#[test]
fn un_retrait_ne_demande_ni_le_site_ni_la_forge() {
    let (ici, _) = publie();
    let depart = signe(ici.voulu.as_ref().unwrap().en_json());
    let faire = |s: &Signe, id: &str, v: Option<&str>, a: i64| {
        voulu::retirer(&[s], &ici.accords, &Modules::default().avec(&s.index), &retrait(id, v), a)
            .map_err(|e| e.message)
    };
    assert!(faire(&depart, "inconnu", None, T0 + 9).unwrap_err().contains("rien ici ne connaît"));
    assert!(faire(&depart, "mon-plugin", Some("1.0"), T0 + 9).is_err());

    let autre = suite(faire(&depart, "mon-plugin", Some("0.5.0"), T0 + 9).unwrap().0, &[&depart], &[]).unwrap();
    assert_eq!((autre.index.fiches.len(), autre.index.retraits.len()), (1, 1), "la version proposée n'est pas visée");
    let visee = suite(faire(&autre, "mon-plugin", Some("1.0.0"), T0 + 10).unwrap().0, &[&autre], &[]).unwrap();
    assert!(visee.index.fiches.is_empty() && visee.index.retrait("mon-plugin", "0.5.0").is_some());
    assert_eq!(visee.index.retrait("mon-plugin", "1.0.0").unwrap().raison.fr, "Lisait \"ailleurs\".");
    let toutes = suite(faire(&visee, "mon-plugin", None, T0 + 11).unwrap().0, &[&visee], &[]).unwrap();
    assert_eq!(toutes.index.retraits.len(), 1, "toutes couvre les autres");
    assert!(toutes.index.retrait("mon-plugin", "9.9.9").is_some());

    // Relancée après un envoi raté, la même commande redonne le même contenu, plus récent.
    let (encore, dit) = faire(&toutes, "mon-plugin", None, T0 + 12).unwrap();
    assert!(dit.contains("Déjà retiré ici"));
    let encore = suite(encore, &[&toutes], &[]).unwrap();
    assert_eq!(encore.index, Index { genere: T0 + 12, ..toutes.index });

    // Accepté mais pas encore publié : il se retire aussi.
    let vide = signe(Index { fiches: vec![], ..depart.index }.en_json());
    assert!(faire(&vide, "mon-plugin", None, T0 + 9).is_ok());
}

#[test]
fn un_retrait_part_de_la_copie_la_plus_recente_et_n_en_perd_aucun() {
    let (index, _) = index_publie();
    let avec = |g: i64, r: &[&str]| {
        let retraits = r.iter().map(|v| retrait_de(v)).collect();
        signe(Index { genere: T0 + g, fiches: vec![], retraits, ..index.clone() }.en_json())
    };
    let restaure = signe(index.en_json());
    let (confirme, servi) = (avec(50, &["1.0.0", "0.1.0"]), avec(60, &["1.0.0", "0.2.0"]));
    let copies = [&restaure, &servi, &confirme];
    let faire = |c: &[&Signe], v: Option<&str>, g: i64| {
        voulu::retirer(c, &Accords::default(), &Modules::default(), &retrait("mon-plugin", v), T0 + g)
            .map_err(|e| e.message)
    };
    let (neuf, dit) = faire(&copies, Some("0.3.0"), 61).unwrap();
    assert!(dit.contains("Gardé aussi, d'une autre copie : mon-plugin@0.1.0"), "{dit}");
    let s = suite(neuf, &copies, &[]).unwrap();
    assert!(["1.0.0", "0.1.0", "0.2.0", "0.3.0"].iter().all(|v| s.index.retrait("mon-plugin", v).is_some()));
    assert!(s.index.fiches.is_empty(), "la 1.0.0 de la vieille copie ne revient pas");
    // La demande est déjà faite dans une copie, un autre retrait n'est que dans l'autre.
    let (neuf, dit) = faire(&copies, Some("0.1.0"), 61).unwrap();
    assert!(dit.contains("Déjà retiré"), "{dit}");
    assert!(suite(neuf, &copies, &[]).is_ok());
    let toutes = suite(faire(&copies, None, 61).unwrap().0, &copies, &[]).unwrap();
    assert_eq!(toutes.index.retraits.len(), 1);
    assert!(faire(&[], None, 61).unwrap_err().contains("aucun index"));
}

#[test]
fn reprendre_refuse_un_index_depasse_ou_qui_perd_un_retrait() {
    let (j, (_, cle), (index, _)) = (Jetable::nouveau(), cles(), index_publie());
    let c = j.chemin.join("voulu/index");
    let ancien = signe(index.en_json());
    let bon = signe(Index { genere: T0 + 50, fiches: vec![], retraits: vec![retrait_de("1.0.0")], ..index }.en_json());
    let faire = |s: &Signe, conf: Option<&Signe>, forge: &[Retrait]| {
        voulu::reprendre(&c, s, conf, forge, &voulu::empreinte_de(s), &cle).map_err(|e| e.message)
    };
    assert!(faire(&ancien, Some(&bon), &[]).unwrap_err().contains("plus ancien que le dernier confirmé"));
    let e = faire(&ancien, None, &bon.index.retraits).unwrap_err();
    assert!(e.contains("il perdrait mon-plugin@1.0.0") && e.contains("`retirer`"), "{e}");
    let recent = signe(Index { genere: T0 + 60, ..ancien.index.clone() }.en_json());
    assert!(faire(&recent, Some(&bon), &[]).unwrap_err().contains("il perdrait"));
    assert!(!c.exists());
    // Une sauvegarde restaurée : le voulu se lit bien, mais il est dépassé.
    voulu::ecrire(&c, &ancien).unwrap();
    assert_eq!(faire(&bon, Some(&bon), &bon.index.retraits), Ok(()));
    assert_eq!(voulu::lire(&c, &cle), Ok(bon.clone()));
    assert!(faire(&ancien, None, &[]).unwrap_err().contains("Rien à reprendre"), "et jamais dans l'autre sens");
}

#[test]
fn reprendre_nomme_l_empreinte_perdue_sous_un_retrait_qui_a_l_air_le_meme() {
    let (j, (_, cle), (index, _)) = (Jetable::nouveau(), cles(), index_publie());
    let c = j.chemin.join("voulu/index");
    let avec = |g: i64, modules: Vec<String>| {
        let retraits = vec![Retrait { modules, ..retrait_de("1.0.0") }];
        signe(Index { genere: T0 + g, fiches: vec![], retraits, ..index.clone() }.en_json())
    };
    let (moins, plus) = (avec(60, vec![e("a")]), avec(50, vec![e("a"), e("b")]));
    let faire = |conf: Option<&Signe>, forge: &[Retrait]| {
        voulu::reprendre(&c, &moins, conf, forge, &voulu::empreinte_de(&moins), &cle).map_err(|e| e.message)
    };
    let forge = &plus.index.retraits;
    for refus in [faire(Some(&plus), &[]), faire(None, forge), faire(Some(&moins), forge)] {
        let refus = refus.unwrap_err();
        assert!(refus.contains(&format!("{} (mon-plugin)", e("b"))) && !refus.contains(&e("a")), "{refus}");
    }
    assert!(!c.exists());
    assert_eq!(faire(Some(&moins), &moins.index.retraits), Ok(()));
}

#[test]
fn un_accord_ne_sert_qu_une_fois() {
    let (ici, _, toml) = publie_avec_sa_fiche();
    let j = Jetable::nouveau();
    let publiee = ici.voulu.as_ref().unwrap();
    let premier = ici.accords.de("mon-plugin", "1.0.0").unwrap().clone();
    let relire = || Accords::lire(&j.chemin).unwrap();
    let refus = || relire().refus("mon-plugin", "1.0.0", &toml);
    premier.garder(&j.chemin).unwrap();
    relire().user(&j.chemin, &[&Index { fiches: vec![], ..publiee.clone() }]).unwrap();
    assert_eq!(refus(), None, "pas encore publiée");
    // Remplacée avant même d'avoir servi.
    let second = Accord { version: "1.1.0".into(), le: premier.le + 1, ..premier.clone() };
    second.garder(&j.chemin).unwrap();
    assert!(refus().unwrap().contains("a déjà servi"));
    second.oublier(&j.chemin).unwrap();
    assert_eq!(refus(), None, "la seconde jetée, la première revaut");
    for utilise in [publiee.clone(), Index { fiches: vec![], retraits: vec![retrait_de("1.0.0")], ..publiee.clone() }] {
        premier.garder(&j.chemin).unwrap();
        relire().user(&j.chemin, &[&utilise]).unwrap();
        assert!(refus().unwrap().contains("a déjà servi"));
    }
    premier.garder(&j.chemin).unwrap();
    assert_eq!(refus(), None, "un nouvel accord");
}

#[test]
fn un_retrait_ne_disparait_jamais_d_un_index_voulu_au_suivant() {
    let (index, _) = index_publie();
    let sans = |g: i64| Index { genere: g, ..index.clone() }.en_json();
    let avant = signe(Index { fiches: vec![], retraits: vec![retrait_de("1.0.0")], ..index.clone() }.en_json());
    let e = suite(sans(T0 + 50), &[&avant], &[]).unwrap_err();
    assert!(e.contains("mon-plugin@1.0.0"), "{e}");
    assert!(suite(sans(T0 + 50), &[&avant], &["mon-plugin@1.0.0".into()]).is_ok(), "levé en le nommant");
    assert!(
        suite(sans(avant.index.genere), &[&avant], &["mon-plugin@1.0.0".into()]).unwrap_err().contains("plus récent")
    );
    // Une clé qui n'est pas la nôtre ne laisse pas un voulu que l'app refuserait.
    let e = voulu::signer_la_suite(sans(T0 + 50), &[], &[], &lire_cle_privee(&cles().0).unwrap(), &[7; 32]);
    assert!(e.unwrap_err().message.contains("Rien n'est signé"));
}

#[test]
fn l_index_voulu_s_ecrit_se_relit_et_ne_se_devine_pas() {
    let (j, (_, cle), s) = (Jetable::nouveau(), cles(), signe(index_publie().0.en_json()));
    let c = j.chemin.join("voulu/index");
    assert!(voulu::jamais_publie(&c).is_ok());
    assert!(voulu::lire(&c, &cle).unwrap_err().message.contains("`reprendre`"));
    voulu::ecrire(&c, &s).unwrap();
    assert_eq!(voulu::lire(&c, &cle), Ok(s.clone()));
    let e = voulu::empreinte_de(&s);
    assert!(voulu::reprendre(&c, &s, None, &[], &e, &cle).unwrap_err().message.contains("Rien à reprendre"));

    std::fs::write(&c, [s.valeur().as_slice(), b" "].concat()).unwrap();
    assert!(voulu::lire(&c, &cle).unwrap_err().message.contains("abîmé"));
    std::fs::remove_file(&c).unwrap();
    assert!(voulu::jamais_publie(&c).is_err(), "perdu n'est pas « jamais publié »");
    assert!(voulu::reprendre(&c, &s, None, &[], &"0".repeat(64), &cle).is_err() && !c.exists());
    voulu::reprendre(&c, &s, None, &[], &e, &cle).unwrap();
    assert_eq!(voulu::lire(&c, &cle), Ok(s));
}

#[test]
fn seule_la_date_de_l_index_voulu_change() {
    // Une fiche d'un genre que cet outil ne lit pas survit : les octets se recopient.
    let texte = String::from_utf8(index_publie().0.en_json()).unwrap();
    let texte = texte.replacen("\"plugins\":[", "\"plugins\":[{\"type\":\"fond\",\"x\":1.10},", 1);
    let v = signe(texte.clone().into_bytes());
    assert_eq!(v.index.fiches.len(), 1, "cet outil ne lit pas ce genre");
    let neuf = String::from_utf8(voulu::redater(&v, T0 + 100).unwrap()).unwrap();
    assert_eq!(neuf, texte.replacen(&v.index.genere.to_string(), &(T0 + 100).to_string(), 1));
}

#[test]
fn la_date_se_compare_au_site_puis_a_la_forge() {
    let h = |site, forge, voulu, retrait| voulu::heure(T0, site, forge, voulu, retrait).map_err(|e| e.message);
    assert_eq!(h(Some(T0 + 600), None, None, false), Ok(T0));
    assert!(h(Some(T0 - 601), Some(T0), None, false).unwrap_err().contains("fausse de 601 secondes"));
    assert_eq!(h(None, Some(T0 - 600), Some(T0 - 5), false), Ok(T0));
    assert!(h(None, None, Some(T0 - 5), false).unwrap_err().contains("Ni le site ni la forge"));
    assert_eq!(h(Some(T0), None, Some(T0 + 30), false), Ok(T0 + 31), "le voulu a un peu d'avance");
    assert!(h(Some(T0), None, Some(T0 + 700), false).unwrap_err().contains("daté du futur"));
    // Un retrait part toujours, daté au plus d'une seconde après le voulu.
    for (site, forge) in [(None, None), (Some(T0 - 9999), None)] {
        assert_eq!(h(site, forge, Some(T0 - 5), true), Ok(T0 - 4));
    }
    assert_eq!(voulu::lire_date(" Tue, 02 Dec 2025 10:06:40 GMT"), Some(T0));
    assert!(
        ["", "hier", "Tue, 02 Dec 2025 10:06:40 CET", "Tue, 02 Dex 2025 10:06:40 GMT"]
            .iter()
            .all(|d| voulu::lire_date(d).is_none())
    );
}

// ── La forge n'est pas crue ─────────────────────────────────────────────────

#[test]
fn publier_refuse_et_nomme_ce_que_la_forge_porte_sans_accord() {
    let (ici, _, toml) = publie_avec_sa_fiche();
    let depot = Jetable::nouveau();
    depot.sous("plugins");
    depot.fichier("plugins/mon-plugin.toml", &toml);
    let voir = |i: &Ici, leves: &[String]| {
        voulu::conforme(&depot.chemin, i.voulu.as_ref(), &i.accords, SITE, leves).map_err(|e| e.message)
    };
    let sans_accord = Ici { voulu: None, accords: Accords::default() };
    assert_eq!(voir(&ici, &[]), Ok(()));
    let neuve = Ici { voulu: None, accords: ici.accords.clone() };
    assert_eq!(voir(&neuve, &[]), Ok(()), "acceptée, pas encore publiée");
    let reprise = Ici { voulu: ici.voulu.clone(), accords: Accords::default() };
    assert_eq!(voir(&reprise, &[]), Ok(()), "déjà voulue telle quelle : après `reprendre`, les accords manquent");
    assert!(voir(&sans_accord, &[]).unwrap_err().contains("mon-plugin 1.0.0 : cette fiche n'a pas d'accord ici"));

    // Un mot changé sur la forge, dans une fiche acceptée.
    depot.fichier("plugins/mon-plugin.toml", &toml.replace("Un nombre", "Un autre nombre"));
    assert!(voir(&ici, &[]).unwrap_err().contains("n'a pas d'accord ici"));
    let ailleurs = toml.replace(&format!("{SITE}/plugins/m/"), "https://ailleurs.invalid/");
    depot.fichier("plugins/mon-plugin.toml", &ailleurs);
    assert!(voir(&ici, &[]).unwrap_err().contains("son module n'est pas chez nous (https://ailleurs.invalid/"));
    std::fs::remove_file(depot.chemin.join("plugins/mon-plugin.toml")).unwrap();
    assert!(voir(&ici, &[]).unwrap_err().contains("a disparu de la forge sans `retirer`"));

    // Les retraits, dans les deux sens.
    let (r, index) = (retrait_de("1.0.0"), ici.voulu.clone().unwrap());
    let retire =
        Ici { voulu: Some(Index { fiches: vec![], retraits: vec![r], ..index }), accords: ici.accords.clone() };
    assert!(voir(&retire, &[]).unwrap_err().contains("mon-plugin@1.0.0 : retiré ici, pas sur la forge"));
    assert_eq!(voir(&retire, &["mon-plugin@1.0.0".into()]), Ok(()));
    depot.fichier("plugins/mon-plugin.toml", &toml);
    depot.fichier("plugins/autre.toml", "une fiche coupée en route");
    let mut aveu = retire.voulu.clone().unwrap();
    aveu.retraits.push(Retrait { modules: vec![], modules_inconnus: true, ..retrait_de("0.1.0") });
    let deposer = |i: &Index, ou: &std::path::Path| voulu::deposer_retraits(ou, i, "mon-plugin").unwrap();
    let ailleurs = Jetable::nouveau();
    assert_eq!(deposer(&aveu, &ailleurs.chemin), "Retire mon-plugin (sans empreinte connue, choix explicite : 0.1.0)");
    assert_eq!(deposer(&aveu, &ailleurs.chemin), "Retire mon-plugin", "le choix ne s'écrit qu'une fois");
    assert_eq!(deposer(retire.voulu.as_ref().unwrap(), &depot.chemin), "Retire mon-plugin");
    assert!(!depot.chemin.join("plugins/mon-plugin.toml").exists());
    assert!(depot.chemin.join("plugins/autre.toml").exists(), "les autres fiches ne sont ni lues ni touchées");
    std::fs::remove_file(depot.chemin.join("plugins/autre.toml")).unwrap();
    assert_eq!(voir(&retire, &[]), Ok(()));
    let vide = Ici { voulu: Some(Index { retraits: vec![], ..retire.voulu.unwrap() }), accords: ici.accords };
    assert!(voir(&vide, &[]).unwrap_err().contains("retiré sur la forge, pas ici"));
    // Un voulu qui a perdu un retrait ne l'efface pas de la forge.
    voulu::deposer_retraits(&depot.chemin, vide.voulu.as_ref().unwrap(), "mon-plugin").unwrap();
    assert!(voir(&vide, &[]).unwrap_err().contains("retiré sur la forge, pas ici"));
}

// ── Ce qui est servi ────────────────────────────────────────────────────────

#[test]
fn une_valeur_garde_l_index_octet_pour_octet() {
    let (_, cle) = cles();
    let s = signe(index_publie().0.en_json());
    let v = s.valeur();
    assert_eq!(Signe::de_la_valeur(&v, &cle), Ok(s.clone()));
    let mut fausse = v.clone();
    *fausse.last_mut().unwrap() = b' ';
    assert!(Signe::de_la_valeur(&fausse, &cle).is_err());
    assert!(Signe::de_la_valeur(&v, &[7; 32]).is_err(), "une autre clé");
    assert!(Envoi::index(&fausse, &cle).is_err(), "un index mal signé ne part pas");
    assert_eq!(Envoi::index(&v, &cle).unwrap().nom(), "index");
}

#[test]
fn un_module_se_range_sous_son_empreinte() {
    let m = version("1.0.0", "").module;
    assert_eq!(Envoi::module(&m).unwrap().nom(), format!("{}.wasm", empreinte(&m)));
    for faux in [b"PK\x03\x04".as_slice(), b"\0asm\x01\0\0\0", b""] {
        assert!(Envoi::module(faux).is_err());
    }
}

#[test]
fn publier_echoue_si_ce_qui_est_servi_n_est_pas_ce_qui_a_ete_signe() {
    let (index, _) = index_publie();
    let (ancien, neuf) = (signe(index.en_json()), signe(Index { genere: T0 + 99, ..index }.en_json()));
    let (site, (_, cle)) = (Site::default(), cles());
    let valeur = neuf.valeur();
    let attendu = Attendu { valeur: Some(&valeur), ..Attendu::default() };
    let voir = |fois: &mut dyn FnMut() -> bool| controler(SITE, &cle, &site, &attendu, fois).map_err(|e| e.message);
    assert!(voir(&mut || false).unwrap_err().contains("introuvable"));
    site.signe(&ancien);
    assert!(voir(&mut || false).unwrap_err().contains("ce n'est pas l'index qui vient d'être signé"));
    // L'index neuf avec l'ancienne signature : entre deux versions. On relit.
    site.pose("/plugins/index.json", &neuf.octets);
    assert!(voir(&mut || false).unwrap_err().contains("n'est pas celle de cet index"));
    let mut reste = 3;
    let vu = voir(&mut || {
        reste -= 1;
        if reste == 1 {
            site.signe(&neuf);
        }
        reste > 0
    });
    assert_eq!(vu, Ok(neuf));
}

#[test]
fn la_sonde_voit_un_index_trop_vieux_un_recul_et_un_retrait_disparu() {
    let (index, _) = index_publie();
    let (site, (_, cle), jour) = (Site::default(), cles(), 86_400);
    site.signe(&signe(index.en_json()));
    let voir = |a: Attendu<'_>| controler(SITE, &cle, &site, &a, &mut || false).map_err(|e| e.message);
    let age = |j: i64| voir(Attendu { age: Some((10, index.genere + j * jour)), ..Attendu::default() });
    assert!(age(10).is_ok());
    assert!(age(11).unwrap_err().contains("a 11 jours"));
    assert!(age(-2).unwrap_err().contains("futur"));
    let apres = |i: &Index| voir(Attendu { dernier_vu: Some(i), ..Attendu::default() });
    assert!(apres(&index).is_ok());
    assert!(apres(&Index { genere: index.genere + 1, ..index.clone() }).unwrap_err().contains("ne touche à rien"));
    // Plus récent, donc accepté par l'app, mais sans le retrait qu'on y avait vu.
    let retire =
        Index { genere: index.genere - 1, fiches: vec![], retraits: vec![retrait_de("1.0.0")], ..index.clone() };
    assert!(apres(&retire).unwrap_err().contains("ne retire plus mon-plugin@1.0.0. As-tu voulu"));
    // La même date, une autre liste : ce n'est pas une levée.
    let meme = Index { genere: index.genere, ..retire };
    assert!(apres(&meme).unwrap_err().contains("ne touche à rien"));
}

#[test]
fn ce_que_le_site_sert_se_compare_sans_jamais_se_croire() {
    let (index, _) = index_publie();
    let (ancien, neuf) = (signe(index.en_json()), signe(Index { genere: T0 + 99, ..index }.en_json()));
    let (_, cle) = cles();
    let site = Site::default();
    let voir = |v: &Signe, c: Option<&Signe>| comparer(v, c, regarder(SITE, &cle, &site));
    assert!(matches!(voir(&neuf, None), Etat::Muet(_)));
    assert!(aucun(SITE, &site).is_err(), "un site muet ne prouve pas qu'il n'y a rien");
    site.1.set(true);
    assert_eq!(voir(&neuf, None), Etat::Autre("plus aucun index".into()));
    assert!(aucun(SITE, &site).is_ok());
    site.signe(&ancien);
    assert!(matches!(voir(&neuf, None), Etat::Autre(_)), "un ancien index, bien signé");
    assert_eq!(voir(&neuf, Some(&ancien)), Etat::EnRetard, "le dernier confirmé : l'envoi suivant a raté");
    assert_eq!(voir(&ancien, None), Etat::Attendu);
    assert_eq!(voir(&ancien, Some(&neuf)), Etat::VouluVieux, "la copie confirmée est plus récente que la voulue");
    assert!(aucun(SITE, &site).is_err());
    site.signe(&neuf);
    assert_eq!(
        voir(&ancien, None),
        Etat::VouluVieux,
        "nous seuls signons : un index plus récent dit que le voulu est vieux"
    );
    assert_eq!(voir(&ancien, Some(&ancien)), Etat::VouluVieux);
    // Deux Mac, la même seconde.
    let jumeau = signe(Index { fiches: vec![], ..neuf.index.clone() }.en_json());
    assert_eq!(voir(&jumeau, None), Etat::VouluVieux);
    site.pose("/plugins/index.json", b"x");
    assert!(matches!(voir(&neuf, Some(&ancien)), Etat::Autre(_)), "abîmé");
}

#[test]
fn un_index_ne_part_pas_s_il_cite_un_module_absent() {
    let (index, m) = index_publie();
    let site = Site::default();
    let voir = || presence(&index, &site).map_err(|e| e.message);
    assert!(voir().unwrap_err().contains("cite des modules absents"));
    site.pose(&format!("/plugins/m/{}.wasm", empreinte(&m)), b"autre chose");
    assert!(voir().unwrap_err().contains("ne sont pas ceux de sa fiche"));
    site.module(&m);
    assert_eq!(voir(), Ok(()));
}

#[test]
fn les_commandes_s_arretent_sans_index_voulu_et_n_ecrivent_rien() {
    let (j, s) = (Jetable::nouveau(), signe(index_publie().0.en_json()));
    let publique = cle_publique(&lire_cle_privee(&cles().0).unwrap());
    let (c, sortie) = (j.chemin.join("voulu"), j.chemin.join("neuf.json"));
    let abime = [s.valeur().as_slice(), b" "].concat();
    for contenu in [None, Some(abime)] {
        if let Some(o) = &contenu {
            std::fs::write(&c, o).unwrap();
        }
        let ici = ["--voulu", texte(&c), "--cle-publique", &publique, "--sortie", texte(&sortie)];
        let heure = ["--site", SITE, "--forge", SITE];
        let (code, _, e) = lancer(&[&["catalogue", "rafraichir"][..], &ici, &heure].concat());
        assert!(code == 1 && e.contains("Rien ne part sans lui") && !sortie.exists(), "{code} {e}");
        let (code, _, e) = lancer(&["catalogue", "envoyer", texte(&c), "--cle-publique", &publique, "--espace", SITE]);
        assert!(code != 0 && (contenu.is_none() || e.contains("Rien n'est envoyé")), "{code} {e}");
    }
}

#[test]
fn chaque_commande_se_lit() {
    // clap ne juge une commande que le jour où on l'appelle : un nom d'option en double y dormirait.
    <dashboard_plugin_cli::cli::Cli as clap::CommandFactory>::command().debug_assert();
}
