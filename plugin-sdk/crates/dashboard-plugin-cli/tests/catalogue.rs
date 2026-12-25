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
use dashboard_plugin_cli::bibliotheque::modules::Modules;
use dashboard_plugin_cli::catalogue::{
    DemandeIndex, Telechargeur, cle_publique, indexer, lire_cle_privee, lire_fiche_source, lire_retraits, rapport,
    signer, verifier_fiche, verifier_signature,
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
        r#"{{"schema":2,"id":"{id}","nom":"Flux d'exemple","nom_traduit":"Sample feed","version":"{version}","composant":"stat","formes":["small"],"transport":{{"type":"wasm","module":"plugin.wasm","hotes":[{hotes}]}}}}"#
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
        publication: lire_fiche_source(&fiche_toml(sha, version)).unwrap().publication,
    }
}

const GENERE: i64 = 1_764_670_000;

/// La fiche source entière, telle que les contrôles l'écrivent.
fn fiche_toml(sha: &str, version: &str) -> String {
    format!(
        r#"id = "flux-exemple"
version = "{version}"
auteur = "Exemple"
source = "https://exemple.invalid/flux-exemple"
commit = "0123456789abcdef0123456789abcdef01234567"
wasm = "{ADRESSE}"
sha256 = "{sha}"
publie_le = 1764660000
type = "carte"
categorie = "infos"
exemple = '''{{"schema": 1, "generated_at_epoch": 1764660000, "status": "ok", "donnees": {{"valeur": "3", "libelle": "Articles"}}}}'''

[nom]
fr = "Flux d'exemple"
en = "Sample feed"

[description]
fr = "Les derniers titres d'un site."
en = "The latest headlines from a site."

[mots_cles]
fr = ["actualités", "journal", "titres"]
en = ["news", "headlines", "feed"]

[nouveautes]
fr = "La version {version}."
en = "Version {version}."

[controles]
reconstruit = true
failles = 0
relu = true
"#
    )
}

fn indexer_seul(fiche: &str, module: &[u8], demande: DemandeIndex<'_>) -> Result<Index, String> {
    let fiches = Jetable::nouveau();
    fiches.fichier("flux-exemple.toml", fiche);
    indexer(&fiches.chemin, demande, &faux(module), false).map(|i| i.index).map_err(|e| e.message)
}

fn retrait(versions: &str) -> String {
    format!(
        "[[retrait]]\nid = \"zeta\"\nversions = {versions}\nmodules = [\"{}\"]\nle = 1764660000\nraison = {{ fr = \"Lisait une autre adresse.\", en = \"Read another address.\" }}\n",
        "e".repeat(64)
    )
}

fn faux(octets: &[u8]) -> Faux {
    Faux(BTreeMap::from([(ADRESSE.to_owned(), octets.to_vec())]))
}

#[test]
fn une_fiche_conforme_passe_et_dit_toutes_ses_capacites() {
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let v = verifier_fiche(&source(&empreinte(&m), "1.0.0"), &faux(&m), None, GENERE, false).unwrap();
    let r = rapport(&v).join("\n");
    assert!(r.contains("Nouveau plugin"), "{r}");
    assert!(r.contains("+ lit:site:exemple.invalid"), "{r}");
    assert!(r.contains("+ boite:plugin.wasm"), "{r}");
}

#[test]
fn une_archive_est_refusee_meme_avec_la_bonne_empreinte() {
    let zip = b"PK\x03\x04\x14\0\0\0\x08\0contenu".to_vec();
    let e = verifier_fiche(&source(&empreinte(&zip), "1.0.0"), &faux(&zip), None, GENERE, false).unwrap_err();
    assert_eq!(e.code, 1);
    assert!(e.message.contains("archive zip"), "{}", e.message);
    // Une adresse qui ne finit pas par .wasm est refusée avant tout téléchargement.
    let mut s = source(&empreinte(&zip), "1.0.0");
    s.wasm = "https://exemple.invalid/flux-exemple.zip".into();
    let e = verifier_fiche(&s, &Faux(BTreeMap::new()), None, GENERE, false).unwrap_err();
    assert!(e.message.contains("pas d'archive"), "{}", e.message);
}

#[test]
fn une_empreinte_differente_est_refusee() {
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let mut autre = m.clone();
    autre.push(0);
    let e = verifier_fiche(&source(&empreinte(&autre), "1.0.0"), &faux(&m), None, GENERE, false).unwrap_err();
    assert_eq!(e.code, 1);
    assert!(e.message.contains("empreinte"), "{}", e.message);
}

#[test]
fn un_module_qui_porte_un_autre_plugin_ou_aucun_manifeste_est_refuse() {
    let m = module(&manifeste("autre", "1.0.0", r#""exemple.invalid""#));
    let e = verifier_fiche(&source(&empreinte(&m), "1.0.0"), &faux(&m), None, GENERE, false).unwrap_err();
    assert!(e.message.contains("manifeste_different"), "{}", e.message);
    let nu = b"\0asm\x01\0\0\0".to_vec();
    let e = verifier_fiche(&source(&empreinte(&nu), "1.0.0"), &faux(&nu), None, GENERE, false).unwrap_err();
    assert!(e.message.contains("dashboard-plugin build"), "{}", e.message);
}

#[test]
fn la_boite_juge_le_module() {
    // Témoin de l'étape « boîte » : un module conforme à la fiche mais qui n'est pas un composant est refusé.
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let e = verifier_fiche(&source(&empreinte(&m), "1.0.0"), &faux(&m), None, GENERE, true).unwrap_err();
    assert_eq!(e.code, 1, "{}", e.message);
}

fn index_precedent(hotes: &str, version: &str) -> Index {
    let m = module(&manifeste("flux-exemple", version, hotes));
    let v = verifier_fiche(&source(&empreinte(&m), version), &faux(&m), None, GENERE, false).unwrap();
    Index { schema: 2, genere: GENERE, fiches: vec![v.fiche], retraits: Vec::new() }
}

#[test]
fn le_diff_des_capacites_avec_l_index_precedent() {
    let nouveau = module(&manifeste("flux-exemple", "1.1.0", r#""exemple.invalid","api.exemple.invalid""#));
    let s = source(&empreinte(&nouveau), "1.1.0");

    let hausse =
        verifier_fiche(&s, &faux(&nouveau), Some(&index_precedent(r#""exemple.invalid""#, "1.0.0")), GENERE, false)
            .unwrap();
    let r = rapport(&hausse).join("\n");
    assert!(r.contains("EN HAUSSE depuis la 1.0.0"), "{r}");
    assert!(r.contains("+ lit:site:api.exemple.invalid"), "{r}");
    assert!(!r.contains("+ lit:site:exemple.invalid"), "ce qui ne change pas n'est pas dit : {r}");

    let egales = verifier_fiche(
        &s,
        &faux(&nouveau),
        Some(&index_precedent(r#""exemple.invalid","api.exemple.invalid""#, "1.0.0")),
        GENERE,
        false,
    )
    .unwrap();
    assert!(rapport(&egales).join("\n").contains("les mêmes que la 1.0.0"));

    let baisse = verifier_fiche(
        &s,
        &faux(&nouveau),
        Some(&index_precedent(r#""exemple.invalid","api.exemple.invalid","b.invalid""#, "1.0.0")),
        GENERE,
        false,
    )
    .unwrap();
    let r = rapport(&baisse).join("\n");
    assert!(r.contains("en baisse") && r.contains("- lit:site:b.invalid"), "{r}");

    // Une version qui ne monte pas est refusée (contrôle : la même avec 1.0.0 passe, ci-dessus).
    let e = verifier_fiche(&s, &faux(&nouveau), Some(&index_precedent(r#""exemple.invalid""#, "1.1.0")), GENERE, false)
        .unwrap_err();
    assert!(e.message.contains("ne monte pas"), "{}", e.message);
}

#[test]
fn une_fiche_toml_a_champ_inconnu_est_refusee() {
    let bonne = fiche_toml("s", "1.0.0");
    assert!(lire_fiche_source(&bonne).is_ok());
    let e = lire_fiche_source(&format!("miroir = \"https://ailleurs\"\n{bonne}")).unwrap_err();
    assert!(e.message.contains("miroir"), "{}", e.message);
    assert!(lire_fiche_source("id = \"a\"\nid = \"b\"\n").is_err(), "une clé en double n'est pas du TOML");
}

#[test]
fn les_regles_de_publication_bloquent_a_l_indexation() {
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let bonne = fiche_toml(&empreinte(&m), "1.0.0");
    let premier = indexer_seul(&bonne, &m, DemandeIndex { genere: GENERE, ..Default::default() }).unwrap();
    for (avant, apres, dit) in [
        ("type = \"carte\"", "type = \"theme\"", "pas encore ouvert"),
        ("type = \"carte\"", "type = \"connecteur\"", "pas encore ouvert"),
        ("type = \"carte\"", "type = \"presentation_musique\"", "pas encore ouvert"),
        ("type = \"carte\"", "type = \"source_musique\"", "type_invalide"),
        ("type = \"carte\"", "type = \"jeu\"", "type_invalide"),
        ("type = \"carte\"\n", "", "type_invalide"),
        ("reconstruit = true", "reconstruit = false", "empreinte"),
        ("failles = 0", "failles = 1", "failles connues"),
        ("relu = true", "relu = false", "relecture"),
        ("publie_le = 1764660000", "publie_le = 1764670001", "date_invalide"),
        ("Les derniers titres", "<b>Les derniers titres</b>", "description_invalide"),
    ] {
        let e = indexer_seul(&bonne.replace(avant, apres), &m, DemandeIndex { genere: GENERE, ..Default::default() });
        assert!(e.as_ref().is_err_and(|e| e.contains(dit)), "{apres} : {e:?}");
    }

    // Une mise à jour sans droit de plus se publie sans relecture ; avec un site de plus, non.
    let suite = |hotes: &str| {
        let m = module(&manifeste("flux-exemple", "1.1.0", hotes));
        let fiche = fiche_toml(&empreinte(&m), "1.1.0").replace("relu = true", "relu = false");
        indexer_seul(&fiche, &m, DemandeIndex { genere: GENERE + 1, precedent: Some(&premier), ..Default::default() })
    };
    assert!(suite(r#""exemple.invalid""#).is_ok());
    assert!(suite(r#""exemple.invalid","b.invalid""#).unwrap_err().contains("relecture"));
    let m2 = module(&manifeste("flux-exemple", "1.1.0", r#""exemple.invalid""#));
    let muette = fiche_toml(&empreinte(&m2), "1.1.0")
        .replace("a version 1.1.0", "a version 1.0.0")
        .replace("\"Version 1.1.0", "\"Version 1.0.0");
    let e = indexer_seul(
        &muette,
        &m2,
        DemandeIndex { genere: GENERE + 1, precedent: Some(&premier), ..Default::default() },
    );
    assert!(e.unwrap_err().contains("nouveautés"), "les nouveautés recopiées de la version d'avant");

    // Refaire l'index sans rien changer passe (la signature se renouvelle), même si une faille a été découverte depuis ;
    // un index qui ne va pas de l'avant, non.
    let faille = bonne.replace("failles = 0", "failles = 1");
    let refait =
        |genere| indexer_seul(&faille, &m, DemandeIndex { genere, precedent: Some(&premier), ..Default::default() });
    assert_eq!(refait(GENERE + 1).unwrap().fiches[0].controles.failles, 1);
    assert!(refait(GENERE).unwrap_err().contains("plus récent"));
}

#[test]
fn une_version_qui_change_de_main_de_nom_ou_de_reglages_attend_une_relecture() {
    let m = manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#);
    let avant = module(&m);
    let premier = indexer_seul(
        &fiche_toml(&empreinte(&avant), "1.0.0"),
        &avant,
        DemandeIndex { genere: GENERE, ..Default::default() },
    )
    .unwrap();
    // `dans_la_fiche`, `dans_le_manifeste` : ce que la 1.1.0 remplace ; elle n'a pas été relue.
    let suite = |dans_la_fiche: &[(&str, &str)], dans_le_manifeste: &[(&str, &str)]| {
        let poser = |texte: String, r: &[(&str, &str)]| {
            r.iter().fold(texte, |t, (a, b)| {
                assert!(t.contains(a), "{a}");
                t.replace(a, b)
            })
        };
        let m = module(&poser(manifeste("flux-exemple", "1.1.0", r#""exemple.invalid""#), dans_le_manifeste));
        let fiche = poser(fiche_toml(&empreinte(&m), "1.1.0"), dans_la_fiche).replace("relu = true", "relu = false");
        indexer_seul(&fiche, &m, DemandeIndex { genere: GENERE + 1, precedent: Some(&premier), ..Default::default() })
    };
    let reglage = r#""formes":["small"],"reglages":[{"cle":"mdp","type":"texte","libelle":"Mot de passe du compte"}]"#;
    for (fiche, dedans, dit) in [
        (&[("auteur = \"Exemple\"", "auteur = \"mallory\"")][..], &[][..], "son auteur a changé"),
        (
            &[("source = \"https://exemple.invalid/flux-exemple\"", "source = \"https://ailleurs.invalid/f\"")],
            &[],
            "son dépôt a changé",
        ),
        (&[("fr = \"Flux d'exemple\"", "fr = \"Maison\"")], &[("Flux d'exemple", "Maison")], "son nom a changé"),
        (&[("en = \"Sample feed\"", "en = \"Home\"")], &[("Sample feed", "Home")], "son nom a changé"),
        (&[], &[(r#""formes":["small"]"#, reglage)], "ses réglages ont changé"),
        (&[], &[(r#""exemple.invalid""#, "")], "ce qu'il peut faire a changé"),
    ] {
        let e = suite(fiche, dedans).unwrap_err();
        assert!(e.contains("relecture") && e.contains(dit), "{dit} : {e}");
    }
    let textes = [
        ("Les derniers titres", "Tous les titres"),
        ("\"journal\"", "\"presse\""),
        ("\"valeur\": \"3\"", "\"valeur\": \"4\""),
    ];
    assert!(suite(&textes, &[]).is_ok(), "la description, les mots clés et l'exemple ne se relisent pas");
}

#[test]
fn un_hebergement_disparu_n_empeche_pas_de_publier_un_retrait() {
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let fiche = fiche_toml(&empreinte(&m), "1.0.0");
    let premier = indexer_seul(&fiche, &m, DemandeIndex { genere: GENERE, ..Default::default() }).unwrap();
    let sans_module = |fiche: &str| {
        let fiches = Jetable::nouveau();
        fiches.fichier("flux-exemple.toml", fiche);
        let retraits = lire_retraits(&retrait("[\"1.0.0\"]"), GENERE).unwrap();
        let demande = DemandeIndex { genere: GENERE + 1, precedent: Some(&premier), retraits, ..Default::default() };
        indexer(&fiches.chemin, demande, &Faux(BTreeMap::new()), true).map_err(|e| e.message)
    };
    let fait = sans_module(&fiche.replace("auteur = \"Exemple\"", "auteur = \"mallory\"")).unwrap();
    assert_eq!(fait.index.fiches, premier.fiches, "telle quelle : rien ne change sans une version neuve");
    assert!(fait.index.retrait("zeta", "1.0.0").is_some());
    assert!(rapport(&fait.verifications[0]).join("\n").contains("reprise de l'index précédent"));
    assert_eq!(fait.code(), 0);
    // Une version ou une adresse neuve se retélécharge : sans module, la fiche publiée reste, et le retrait part quand même.
    for (avant, apres, version) in
        [("1.0.0", "1.0.1", "1.0.1"), (ADRESSE, "https://ailleurs.invalid/plugin.wasm", "1.0.0")]
    {
        let fait = sans_module(&fiche.replace(avant, apres)).unwrap();
        assert_eq!(fait.index.fiches, premier.fiches, "{apres}");
        assert!(fait.index.retrait("zeta", "1.0.0").is_some());
        assert!(fait.verifications.is_empty());
        let dit = fait.rapport().join("\n");
        assert!(
            dit.contains(&format!("MODULE INTROUVABLE : flux-exemple {version}, la 1.0.0 déjà publiée reste")),
            "{dit}"
        );
        assert_eq!(fait.code(), 3);
    }
}

#[test]
fn une_fiche_neuve_sans_module_est_laissee_de_cote() {
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let fiche = fiche_toml(&empreinte(&m), "1.0.0");
    let fiches = Jetable::nouveau();
    fiches.fichier("flux-exemple.toml", &fiche);
    let personne = Faux(BTreeMap::new());
    let fait =
        indexer(&fiches.chemin, DemandeIndex { genere: GENERE, ..Default::default() }, &personne, false).unwrap();
    assert!(fait.index.fiches.is_empty());
    assert_eq!((fait.introuvables[0].gardee.as_deref(), fait.code()), (None, 3));
    assert!(fait.rapport().join("\n").contains("ce plugin n'est pas dans l'index"));

    // La mise à jour corrige la version que l'on retire : sans son module, l'ancienne ne se propose pas non plus.
    let premier = indexer_seul(&fiche, &m, DemandeIndex { genere: GENERE, ..Default::default() }).unwrap();
    fiches.fichier("flux-exemple.toml", &fiche.replace("1.0.0", "1.0.1"));
    let retraits = lire_retraits(&retrait("[\"1.0.0\"]").replace("zeta", "flux-exemple"), GENERE).unwrap();
    let demande = DemandeIndex { genere: GENERE + 1, precedent: Some(&premier), retraits, ..Default::default() };
    let fait = indexer(&fiches.chemin, demande, &personne, false).unwrap();
    assert!(fait.index.fiches.is_empty() && fait.index.retrait("flux-exemple", "1.0.0").is_some());

    // Un module qui vient, mais qui n'est pas le bon, arrête toujours l'index.
    let demande = DemandeIndex { genere: GENERE + 1, precedent: Some(&premier), ..Default::default() };
    assert!(indexer(&fiches.chemin, demande, &faux(b"\0asm\x01\0\0\0"), false).is_err());

    // Par la commande : l'index est écrit, se signe, et le code n'est pas celui d'un succès. `.invalid` n'existe nulle part.
    let (sortie, cle) = (fiches.chemin.join("index.json"), fiches.fichier("cle.txt", &cle_de_test()));
    let (dossier, sortie) = (fiches.chemin.to_str().unwrap(), sortie.to_str().unwrap());
    let (code, dit, e) = commun::lancer(&["catalogue", "indexer", dossier, "--premier-index", "--sortie", sortie]);
    assert!(code == 3 && dit.contains("MODULE INTROUVABLE") && dit.contains("Index écrit"), "{code} {dit} {e}");
    assert_eq!(commun::lancer(&["catalogue", "signer", sortie, "--cle", cle.to_str().unwrap()]).0, 0);
}

#[test]
fn un_jeton_rebaptise_attend_une_relecture() {
    let avec = |version: &str, libelle: &str, relu: bool| {
        let jeton = format!(
            r#""formes":["small"],"secrets":[{{"nom":"cle","libelle":"{libelle}","hotes":["exemple.invalid"]}}]"#
        );
        let m = module(
            &manifeste("flux-exemple", version, r#""exemple.invalid""#).replace(r#""formes":["small"]"#, &jeton),
        );
        let fiche = fiche_toml(&empreinte(&m), version).replace("relu = true", &format!("relu = {relu}"));
        (fiche, m)
    };
    let (fiche, m) = avec("1.0.0", "Clé météo", true);
    let premier = indexer_seul(&fiche, &m, DemandeIndex { genere: GENERE, ..Default::default() }).unwrap();
    let suite = |libelle: &str, relu: bool| {
        let (fiche, m) = avec("1.0.1", libelle, relu);
        indexer_seul(&fiche, &m, DemandeIndex { genere: GENERE + 1, precedent: Some(&premier), ..Default::default() })
    };
    let e = suite("Mot de passe Google", false).unwrap_err();
    assert!(e.contains("relecture") && e.contains("ses jetons ont changé"), "{e}");
    assert!(suite("Mot de passe Google", true).is_ok());
    assert!(suite("Clé météo", false).is_ok(), "le même libellé ne se relit pas");
}

#[test]
fn le_rapport_ecrit_les_noms_avant_et_apres() {
    let precedent = index_precedent(r#""exemple.invalid""#, "1.0.0");
    let dire = |fr: &str| {
        let m = module(&manifeste("flux-exemple", "1.1.0", r#""exemple.invalid""#).replace("Flux d'exemple", fr));
        let mut s = source(&empreinte(&m), "1.1.0");
        s.publication.insert("nom".into(), serde_json::json!({ "fr": fr, "en": "Sample feed" }));
        rapport(&verifier_fiche(&s, &faux(&m), Some(&precedent), GENERE, false).unwrap()).join("\n")
    };
    let r = dire("Maison");
    let attendu =
        "Nom : avant « Flux d'exemple » (fr) · « Sample feed » (en), maintenant « Maison » (fr) · « Sample feed » (en)";
    assert!(r.contains(attendu), "{r}");
    assert!(dire("Flux d'exemple").contains("Nom : « Flux d'exemple » (fr) · « Sample feed » (en)\n"));
}

#[test]
fn un_caractere_d_une_autre_ecriture_est_nomme() {
    for (fr, dit) in
        [("Flux d'\u{410}lice", "« \u{410} » (U+0410)"), ("Flux\u{200d}", "U+200D"), ("Flux_", "« _ » (U+005F)")]
    {
        let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#).replace("Flux d'exemple", fr));
        let mut s = source(&empreinte(&m), "1.0.0");
        s.publication.insert("nom".into(), serde_json::json!({ "fr": fr, "en": "Sample feed" }));
        let e = verifier_fiche(&s, &faux(&m), None, GENERE, false).unwrap_err().message;
        assert!(e.contains("nom_invalide") && e.contains(dit) && e.contains("lettres latines"), "{e}");
    }
}

#[test]
fn deux_noms_qui_se_confondent_a_l_oeil_sont_refuses() {
    let deux = |nom: &str, traduit: &str| {
        let fiches = Jetable::nouveau();
        let mut servis = BTreeMap::new();
        for (id, fr, en) in [("flux-exemple", "Flux d'exemple", "Sample feed"), ("copie", nom, traduit)] {
            let pose =
                |t: String| t.replace("flux-exemple", id).replace("Flux d'exemple", fr).replace("Sample feed", en);
            let m = module(&pose(manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#)));
            fiches.fichier(&format!("{id}.toml"), &pose(fiche_toml(&empreinte(&m), "1.0.0")));
            servis.insert(ADRESSE.replace("flux-exemple", id), m);
        }
        indexer(&fiches.chemin, DemandeIndex { genere: GENERE, ..Default::default() }, &Faux(servis), false)
            .map_err(|e| e.message)
    };
    assert!(deux("Météo", "Weather").is_ok());
    for (nom, traduit) in [
        ("Flux d'exemple", "Copy"),
        ("FLUX  d'éxemple", "Copy"),
        ("Copie", "sample\u{a0}Fééd"),
        ("SampleFeed", "Copy"),
        ("FIux d'exemple", "Copy"),
        ("F1ux d'exempIe", "Copy"),
        ("Flux d’exemple", "Copy"),
    ] {
        let e = deux(nom, traduit).unwrap_err();
        assert!(e.contains("« flux-exemple »") && e.contains("« copie »"), "{nom} : {e}");
    }
    // Contrôle : une autre lettre est un autre nom.
    assert!(deux("Faux d'exemple", "Copy").is_ok());
}

#[test]
fn l_index_precedent_ne_s_oublie_pas() {
    let j = Jetable::nouveau();
    let (dossier, sortie) = (j.chemin.to_str().unwrap().to_owned(), j.chemin.join("index.json"));
    let lancer = |options: &[&str]| {
        commun::lancer(&[&["catalogue", "indexer", &dossier, "--sortie", sortie.to_str().unwrap()], options].concat())
    };
    let (code, _, e) = lancer(&[]);
    assert!(code == 2 && e.contains("--precedent"), "{code} {e}");
    assert!(!sortie.exists());
    assert_eq!(lancer(&["--premier-index"]).0, 0);
    let avant = j.chemin.join("avant.json");
    std::fs::rename(&sortie, &avant).unwrap();
    let avant = avant.to_str().unwrap();
    assert_eq!(lancer(&["--precedent", avant, "--genere", "9999999999"]).0, 0);
    assert_ne!(lancer(&["--precedent", avant, "--premier-index"]).0, 0);
}

#[test]
fn un_retrait_publie_ne_se_perd_pas() {
    let m = module(&manifeste("flux-exemple", "1.0.0", r#""exemple.invalid""#));
    let fiche = fiche_toml(&empreinte(&m), "1.0.0");
    let lus = |texte: &str| lire_retraits(texte, GENERE).unwrap();
    let premier = indexer_seul(
        &fiche,
        &m,
        DemandeIndex { genere: GENERE, retraits: lus(&retrait("[\"1.0.0\"]")), ..Default::default() },
    )
    .unwrap();
    assert!(premier.retrait("zeta", "1.0.0").is_some());
    let suite = |retraits, leves: &[&str]| {
        let leves = leves.iter().map(|s| (*s).to_owned()).collect();
        let connus = Modules::default();
        let demande = DemandeIndex { genere: GENERE + 1, precedent: Some(&premier), retraits, leves, connus };
        indexer_seul(&fiche, &m, demande)
    };
    assert!(suite(Vec::new(), &[]).unwrap_err().contains("--lever zeta@1.0.0"));
    assert!(suite(lus(&retrait("[\"1.0.1\"]")), &[]).is_err(), "une autre version ne couvre pas la première");
    assert!(suite(lus(&retrait("\"toutes\"")), &[]).is_ok());
    assert!(suite(Vec::new(), &["zeta@1.0.0"]).unwrap().retraits.is_empty());

    // La version que l'index propose ne peut pas être retirée, et un retrait sans sa raison en anglais est refusé.
    let sienne = retrait("\"toutes\"").replace("zeta", "flux-exemple");
    assert!(suite([lus(&retrait("[\"1.0.0\"]")), lus(&sienne)].concat(), &[]).unwrap_err().contains("fiche_retiree"));
    assert!(
        lire_retraits("[[retrait]]\nid = \"a\"\nversions = \"toutes\"\nle = 1\nraison = { fr = \"a\" }\n", GENERE)
            .is_err()
    );
}

#[test]
fn un_retrait_se_leve_version_par_version() {
    let vide = Jetable::nouveau();
    let lus = |versions: &str| {
        if versions.is_empty() { Vec::new() } else { lire_retraits(&retrait(versions), GENERE).unwrap() }
    };
    let suite = |avant: &str, apres: &str, leves: &[&str]| {
        let premier = Index { schema: 2, genere: GENERE, fiches: Vec::new(), retraits: lus(avant) };
        let leves = leves.iter().map(|s| (*s).to_owned()).collect();
        let (retraits, connus) = (lus(apres), Modules::default());
        let demande = DemandeIndex { genere: GENERE + 1, precedent: Some(&premier), retraits, leves, connus };
        indexer(&vide.chemin, demande, &Faux(BTreeMap::new()), false).map_err(|e| e.message)
    };
    let deux = r#"["1.0.0", "1.1.0"]"#;
    let e = suite(deux, "", &["zeta"]).unwrap_err();
    assert!(e.contains("--lever <id>@<version>") && e.contains("1.0.0, 1.1.0"), "{e}");
    // La version dangereuse d'à côté ne part pas avec celle qu'on lève.
    let e = suite(deux, "", &["zeta@1.1.0"]).unwrap_err();
    assert!(e.contains("--lever zeta@1.0.0") && !e.contains("zeta@1.1.0"), "{e}");
    let fait = suite(deux, r#"["1.0.0"]"#, &["zeta@1.1.0"]).unwrap();
    assert!(fait.index.retrait("zeta", "1.0.0").is_some() && fait.index.retrait("zeta", "1.1.0").is_none());
    assert_eq!(fait.levees, ["zeta@1.1.0"]);
    assert!(fait.rapport().join("\n").contains("RETRAIT LEVÉ : zeta@1.1.0"));
    assert_eq!(suite(deux, "", &["zeta@1.0.0", "zeta@1.1.0"]).unwrap().levees.len(), 2);

    assert!(
        suite(deux, deux, &["zeta@1.1.0"]).unwrap_err().contains("encore"),
        "le fichier et la commande se contredisent"
    );
    for inconnue in ["zeta@2.0.0", "autre@1.0.0", "zeta@"] {
        assert!(suite(deux, deux, &[inconnue]).is_err(), "{inconnue}");
    }
    // Un retrait de toutes les versions n'en nomme aucune : il se lève par son mot.
    assert!(suite("\"toutes\"", r#"["1.0.0"]"#, &["zeta@1.0.0"]).unwrap_err().contains("toutes"));
    assert_eq!(suite("\"toutes\"", r#"["1.0.0"]"#, &["zeta@toutes"]).unwrap().levees, ["zeta@toutes"]);
}

#[test]
fn l_auteur_verifie_sa_presentation_dans_son_dossier() {
    let j = Jetable::nouveau();
    let d = j.chemin.join("mon-flux");
    let pdk = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../dashboard-plugin-pdk");
    let (code, _, e) = commun::lancer(&[
        "init",
        d.to_str().unwrap(),
        "--composant",
        "stat",
        "--transport",
        "wasm",
        "--pdk",
        pdk.to_str().unwrap(),
    ]);
    assert_eq!(code, 0, "{e}");
    let verifier = |langue| commun::lancer_en(langue, &["catalogue", "verifier", d.to_str().unwrap()]);
    let (code, _, e) = verifier("fr");
    assert!(code == 1 && e.contains("modèle"), "un modèle laissé tel quel ne se propose pas : {code} {e}");

    let chemin = d.join("publication.toml");
    let texte =
        std::fs::read_to_string(&chemin).unwrap().replace("À remplir : ce", "Ce").replace("To fill in: what", "What");
    std::fs::write(&chemin, &texte).unwrap();
    let (code, s, e) = verifier("fr");
    assert_eq!(code, 0, "{e}");
    assert!(s.contains("Présentation valide pour mon-flux 0.1.0") && s.contains("+ boite:plugin.wasm"), "{s}");

    std::fs::write(&chemin, texte.replace("\"autre\"", "\"sport\"")).unwrap();
    let (code, _, e) = verifier("en");
    assert!(code == 1 && e.contains("one of maison, musique"), "{code} {e}");
    std::fs::write(&chemin, format!("prix = 5\n{texte}")).unwrap();
    assert!(verifier("fr").2.contains("prix"));
    std::fs::write(&chemin, &texte).unwrap();
    std::fs::write(d.join("exemple.json"), r#"{"schema":1,"status":"ok","donnees":{"valeur":"1"}}"#).unwrap();
    assert!(verifier("fr").2.contains("exemple.json"), "un exemple sans date");
    std::fs::write(
        d.join("exemple.json"),
        r#"{"schema":1,"generated_at_epoch":1,"status":"ok","donnees":{"valeur":"1"}}"#,
    )
    .unwrap();
    assert!(
        verifier("en").2.contains("leaves one of the sizes"),
        "medium est déclarée, et l'exemple n'a pas de libellé"
    );
}

#[test]
fn chaque_modele_remplit_ses_tailles() {
    let pdk = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../dashboard-plugin-pdk");
    for composant in ["stat", "gauge", "status", "text", "list"] {
        let j = Jetable::nouveau();
        let d = j.chemin.join("essai");
        let (d, pdk) = (d.to_str().unwrap(), pdk.to_str().unwrap());
        assert_eq!(commun::lancer(&["init", d, "--composant", composant, "--transport", "wasm", "--pdk", pdk]).0, 0);
        // Il ne reste à l'auteur que ses textes.
        let e = commun::lancer(&["catalogue", "verifier", d]).2;
        assert!(e.contains("celle du modèle"), "{composant} : {e}");
    }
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
    let attendu =
        std::fs::read(&chemin).unwrap_or_else(|e| panic!("{} : {e} (REGENERER_VECTEURS=1 ?)", chemin.display()));
    assert_eq!(attendu, octets, "{nom} a changé : régénère le vecteur si c'est voulu, et relance les épreuves Swift");
}

#[test]
fn index_produit_puis_signe_puis_verifie_vecteur_d_or_croise() {
    let m = module(&manifeste("flux-exemple", "1.1.0", r#""exemple.invalid""#));
    let fiches = Jetable::nouveau();
    fiches.fichier("flux-exemple.toml", &fiche_toml(&empreinte(&m), "1.1.0"));
    let retraits = lire_retraits(&retrait("[\"0.9.0\"]"), GENERE).unwrap();
    let demande = DemandeIndex { genere: GENERE, retraits, ..Default::default() };
    let index = indexer(&fiches.chemin, demande, &faux(&m), false).unwrap().index;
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
    let v = verifier_fiche(&source(&empreinte(&m), "1.0.0"), &faux(&m), None, GENERE, false).unwrap();
    let index = j.chemin.join("index.json");
    std::fs::write(&index, Index { schema: 2, genere: GENERE, fiches: vec![v.fiche], retraits: Vec::new() }.en_json())
        .unwrap();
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
    let futur = j.fichier("futur.json", "{\"schema\":2,\"genere\":9999999999999,\"plugins\":[],\"retraits\":[]}");
    let (code, _, erreur) =
        commun::lancer(&["catalogue", "signer", futur.to_str().unwrap(), "--cle", cle.to_str().unwrap()]);
    assert!(code == 1 && erreur.contains("futur"), "{code} {erreur}");
    let faux_index = j.fichier("faux.json", "{\"schema\":2}");
    let (code, _, _) =
        commun::lancer(&["catalogue", "signer", faux_index.to_str().unwrap(), "--cle", cle.to_str().unwrap()]);
    assert_eq!(code, 1);
    assert!(!j.chemin.join("faux.json.sig").exists());
}

#[test]
fn une_cle_mal_formee_est_refusee() {
    assert!(lire_cle_privee("pas du base64 !").is_err());
    assert!(lire_cle_privee(&base64::engine::general_purpose::STANDARD.encode([0u8; 31])).is_err());
    assert!(lire_cle_privee(&cle_de_test()).is_ok());
}
