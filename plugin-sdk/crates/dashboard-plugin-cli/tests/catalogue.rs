//! `dashboard-plugin catalogue …` (PLAN §5, V5) : vérifier une fiche, indexer, signer. Aucun réseau : un faux
//! téléchargeur sert des octets écrits ici. Le VECTEUR D'OR CROISÉ (`vecteurs/catalogue/`) est produit par ces épreuves
//! (index + signature d'une clé de TEST dérivée d'une phrase, jamais une vraie clé) et relu par l'app Swift
//! (`CatalogueCroiseTests.swift`) : ce que la CLI signe, l'app le vérifie.
//!
//! Régénérer le vecteur (après un changement voulu du format) : `REGENERER_VECTEURS=1 cargo test -p dashboard-plugin-cli
//! --test catalogue`.
#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::indexing_slicing, missing_docs)]

mod commun;

use std::collections::BTreeMap;
use std::path::PathBuf;

use base64::Engine as _;
use dashboard_plugin::catalogue::{FicheSource, Index, avec_section_manifeste};
use dashboard_plugin_cli::catalogue::{
    Telechargeur, cle_publique, indexer, lire_cle_privee, lire_fiche_source, rapport, signer, verifier_fiche,
    verifier_signature,
};
use dashboard_plugin_hote::empreinte;

use commun::Jetable;

struct Faux(BTreeMap<String, Vec<u8>>);

impl Telechargeur for Faux {
    fn telecharger(&self, url: &str, plafond: u64) -> Result<Vec<u8>, String> {
        let o = self.0.get(url).cloned().ok_or_else(|| format!("{url} : introuvable"))?;
        if o.len() as u64 > plafond { Err("trop gros".to_owned()) } else { Ok(o) }
    }
}

const ADRESSE: &str = "https://exemple.invalid/flux-exemple/plugin.wasm";

fn manifeste(id: &str, version: &str, hotes: &str) -> String {
    format!(
        r#"{{"schema":2,"id":"{id}","nom":"Flux d'exemple","version":"{version}","composant":"stat","formes":["small"],"transport":{{"type":"wasm","module":"plugin.wasm","hotes":[{hotes}]}}}}"#
    )
}

/// Un module fabriqué à la main : l'en-tête d'un module WebAssembly et la section du manifeste. Ce n'est pas un composant
/// (la boîte le refuserait : `juger` est coupé, sauf dans le témoin de la boîte).
fn module(manifeste: &str) -> Vec<u8> {
    avec_section_manifeste(b"\0asm\x01\0\0\0", manifeste.as_bytes())
}

fn source(sha: &str, version: &str) -> FicheSource {
    FicheSource {
        id: "flux-exemple".into(),
        version: version.into(),
        auteur: "Exemple".into(),
        source: "https://exemple.invalid/flux-exemple".into(),
        commit: "0123456789abcdef0123456789abcdef01234567".into(),
        wasm: ADRESSE.into(),
        sha256: sha.into(),
    }
}

fn faux(octets: &[u8]) -> Faux {
    Faux(BTreeMap::from([(ADRESSE.to_owned(), octets.to_vec())]))
}

#[test]
fn une_fiche_conforme_passe_et_dit_toutes_ses_capacites() {
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let v = verifier_fiche(&source(&empreinte(&m), "1.0.0"), &faux(&m), None, false).unwrap();
    let r = rapport(&v).join("\n");
    assert!(r.contains("Nouveau plugin"), "{r}");
    assert!(r.contains("+ lit:site:exemple.invalid"), "{r}");
    assert!(r.contains("+ boite:plugin.wasm"), "{r}");
}

#[test]
fn une_archive_est_refusee_meme_avec_la_bonne_empreinte() {
    let zip = b"PK\x03\x04\x14\0\0\0\x08\0contenu".to_vec();
    let e = verifier_fiche(&source(&empreinte(&zip), "1.0.0"), &faux(&zip), None, false).unwrap_err();
    assert_eq!(e.code, 1);
    assert!(e.message.contains("archive zip"), "{}", e.message);
    // Une adresse qui ne finit pas par .wasm est refusée avant tout téléchargement.
    let mut s = source(&empreinte(&zip), "1.0.0");
    s.wasm = "https://exemple.invalid/flux-exemple.zip".into();
    let e = verifier_fiche(&s, &Faux(BTreeMap::new()), None, false).unwrap_err();
    assert!(e.message.contains("pas d'archive"), "{}", e.message);
}

#[test]
fn une_empreinte_differente_est_refusee() {
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let mut autre = m.clone();
    autre.push(0);
    let e = verifier_fiche(&source(&empreinte(&autre), "1.0.0"), &faux(&m), None, false).unwrap_err();
    assert_eq!(e.code, 1);
    assert!(e.message.contains("empreinte"), "{}", e.message);
}

#[test]
fn un_module_qui_porte_un_autre_plugin_ou_aucun_manifeste_est_refuse() {
    let m = module(&manifeste("autre", "1.0.0", r#""exemple.invalid""#));
    let e = verifier_fiche(&source(&empreinte(&m), "1.0.0"), &faux(&m), None, false).unwrap_err();
    assert!(e.message.contains("manifeste_different"), "{}", e.message);
    let nu = b"\0asm\x01\0\0\0".to_vec();
    let e = verifier_fiche(&source(&empreinte(&nu), "1.0.0"), &faux(&nu), None, false).unwrap_err();
    assert!(e.message.contains("dashboard-plugin build"), "{}", e.message);
}

#[test]
fn la_boite_juge_le_module() {
    // Témoin de l'étape « boîte » : un module conforme à la fiche mais qui n'est pas un composant est refusé.
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let e = verifier_fiche(&source(&empreinte(&m), "1.0.0"), &faux(&m), None, true).unwrap_err();
    assert_eq!(e.code, 1, "{}", e.message);
}

fn index_precedent(hotes: &str, version: &str) -> Index {
    let m = module(&manifeste("flux-exemple", version, hotes));
    let v = verifier_fiche(&source(&empreinte(&m), version), &faux(&m), None, false).unwrap();
    Index { schema: 1, genere: 1, fiches: vec![v.fiche] }
}

#[test]
fn le_diff_des_capacites_avec_l_index_precedent() {
    let nouveau = module(&manifeste("flux-exemple", "1.1.0", r#""exemple.invalid","api.exemple.invalid""#));
    let s = source(&empreinte(&nouveau), "1.1.0");

    let hausse = verifier_fiche(&s, &faux(&nouveau), Some(&index_precedent(r#""exemple.invalid""#, "1.0.0")), false).unwrap();
    let r = rapport(&hausse).join("\n");
    assert!(r.contains("EN HAUSSE depuis la 1.0.0"), "{r}");
    assert!(r.contains("+ lit:site:api.exemple.invalid"), "{r}");
    assert!(!r.contains("+ lit:site:exemple.invalid"), "ce qui ne change pas n'est pas dit : {r}");

    let egales = verifier_fiche(
        &s,
        &faux(&nouveau),
        Some(&index_precedent(r#""exemple.invalid","api.exemple.invalid""#, "1.0.0")),
        false,
    )
    .unwrap();
    assert!(rapport(&egales).join("\n").contains("les mêmes que la 1.0.0"));

    let baisse = verifier_fiche(
        &s,
        &faux(&nouveau),
        Some(&index_precedent(r#""exemple.invalid","api.exemple.invalid","b.invalid""#, "1.0.0")),
        false,
    )
    .unwrap();
    let r = rapport(&baisse).join("\n");
    assert!(r.contains("en baisse") && r.contains("- lit:site:b.invalid"), "{r}");

    // Une version qui ne monte pas est refusée (contrôle : la même avec 1.0.0 passe, ci-dessus).
    let e = verifier_fiche(&s, &faux(&nouveau), Some(&index_precedent(r#""exemple.invalid""#, "1.1.0")), false)
        .unwrap_err();
    assert!(e.message.contains("ne monte pas"), "{}", e.message);
}

#[test]
fn une_fiche_toml_a_champ_inconnu_est_refusee() {
    let bonne = "id = \"a\"\nversion = \"1.0.0\"\nauteur = \"x\"\nsource = \"https://s\"\ncommit = \"c\"\nwasm = \"https://w/a.wasm\"\nsha256 = \"s\"\n";
    assert!(lire_fiche_source(bonne).is_ok());
    let e = lire_fiche_source(&format!("{bonne}miroir = \"https://ailleurs\"\n")).unwrap_err();
    assert!(e.message.contains("miroir"), "{}", e.message);
    assert!(lire_fiche_source("id = \"a\"\nid = \"b\"\n").is_err(), "une clé en double n'est pas du TOML");
}

/// La clé de TEST : une graine dérivée d'une phrase publique. Elle n'a et n'aura jamais aucune valeur : l'app ne la connaît
/// pas (ses clés de confiance sont vides), seules les épreuves la posent.
fn cle_de_test() -> String {
    let graine = empreinte("dashboard-plugin : clé de TEST du catalogue, publique, sans aucune valeur".as_bytes());
    let octets: Vec<u8> = (0..32).map(|i| u8::from_str_radix(&graine[2 * i..2 * i + 2], 16).unwrap()).collect();
    base64::engine::general_purpose::STANDARD.encode(octets)
}

fn dossier_vecteur() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../vecteurs/catalogue")
}

/// Compare (ou réécrit, avec REGENERER_VECTEURS=1) un fichier du vecteur croisé.
fn or(nom: &str, octets: &[u8]) {
    let chemin = dossier_vecteur().join(nom);
    if std::env::var_os("REGENERER_VECTEURS").is_some() {
        std::fs::create_dir_all(dossier_vecteur()).unwrap();
        std::fs::write(&chemin, octets).unwrap();
        return;
    }
    let attendu = std::fs::read(&chemin).unwrap_or_else(|e| panic!("{} : {e} (REGENERER_VECTEURS=1 ?)", chemin.display()));
    assert_eq!(attendu, octets, "{nom} a changé : régénère le vecteur si c'est voulu, et relance les épreuves Swift");
}

#[test]
fn index_produit_puis_signe_puis_verifie_vecteur_d_or_croise() {
    let m = module(&manifeste("flux-exemple", "1.1.0", r#""exemple.invalid""#));
    let fiches = Jetable::nouveau();
    fiches.fichier(
        "flux-exemple.toml",
        &format!(
            "id = \"flux-exemple\"\nversion = \"1.1.0\"\nauteur = \"Exemple\"\nsource = \"https://exemple.invalid/flux-exemple\"\ncommit = \"0123456789abcdef0123456789abcdef01234567\"\nwasm = \"{ADRESSE}\"\nsha256 = \"{}\"\n",
            empreinte(&m)
        ),
    );
    let (index, _) = indexer(&fiches.chemin, 1_764_670_000, &faux(&m), None, false).unwrap();
    let octets = index.en_json();
    let cle = lire_cle_privee(&cle_de_test()).unwrap();
    let sig = signer(&octets, &cle);
    let publique = cle_publique(&cle);

    let brute: [u8; 32] = base64::engine::general_purpose::STANDARD.decode(&publique).unwrap().try_into().unwrap();
    assert!(verifier_signature(&octets, &sig, &brute));
    let mut altere = octets.clone();
    altere[10] ^= 1;
    assert!(!verifier_signature(&altere, &sig, &brute), "un octet changé ne passe plus");

    or("module.wasm", &m);
    or("index.json", &octets);
    or("index.json.sig", sig.as_bytes());
    or("test-cle-publique.txt", format!("{publique}\n").as_bytes());
}

#[test]
fn signer_par_la_commande_lit_la_cle_d_un_fichier() {
    let j = Jetable::nouveau();
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let v = verifier_fiche(&source(&empreinte(&m), "1.0.0"), &faux(&m), None, false).unwrap();
    let index = j.chemin.join("index.json");
    std::fs::write(&index, Index { schema: 1, genere: 3, fiches: vec![v.fiche] }.en_json()).unwrap();
    let cle = j.fichier("cle.txt", &cle_de_test());
    let (code, sortie, erreur) =
        commun::lancer(&["catalogue", "signer", index.to_str().unwrap(), "--cle", cle.to_str().unwrap()]);
    assert_eq!(code, 0, "{erreur}");
    assert!(sortie.contains("Clé publique"), "{sortie}");
    let sig = std::fs::read_to_string(j.chemin.join("index.json.sig")).unwrap();
    let publique = cle_publique(&lire_cle_privee(&cle_de_test()).unwrap());
    let brute: [u8; 32] = base64::engine::general_purpose::STANDARD.decode(&publique).unwrap().try_into().unwrap();
    assert!(verifier_signature(&std::fs::read(&index).unwrap(), &sig, &brute));

    // La clé n'est jamais un argument : la passer à --cle la prend pour un chemin, introuvable.
    let (code, _, erreur) = commun::lancer(&["catalogue", "signer", index.to_str().unwrap(), "--cle", &cle_de_test()]);
    assert_eq!(code, 2, "{erreur}");
    // Un index refusé n'est pas signé.
    let faux_index = j.fichier("faux.json", "{\"schema\":1}");
    let (code, _, _) = commun::lancer(&["catalogue", "signer", faux_index.to_str().unwrap(), "--cle", cle.to_str().unwrap()]);
    assert_eq!(code, 1);
    assert!(!j.chemin.join("faux.json.sig").exists());
}

#[test]
fn une_cle_mal_formee_est_refusee() {
    assert!(lire_cle_privee("pas du base64 !").is_err());
    assert!(lire_cle_privee(&base64::engine::general_purpose::STANDARD.encode([0u8; 31])).is_err());
    assert!(lire_cle_privee(&cle_de_test()).is_ok());
}
