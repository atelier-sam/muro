//! Le catalogue public (PLAN §5, V5) : `catalogue verifier`, `catalogue indexer`, `catalogue signer`.
//!
//! - `verifier <dossier du plugin>` : ce que l'AUTEUR lance avant de proposer son plugin. Relit `publication.toml` (la
//!   description, les mots clés, la catégorie) et `exemple.json` par les règles de l'index.
//! - `verifier <fiche.toml|url>` : ce que lance celui qui tient la bibliothèque. La fiche source (`plugins/<id>.toml`) dit
//!   où est le `.wasm` et son SHA-256 ; la commande le télécharge, refuse une archive, compare l'empreinte, lit le manifeste
//!   que le module PORTE (section `dashboard-plugin/manifeste`, ajoutée par `dashboard-plugin build`) par les règles de
//!   l'app, juge le module dans la boîte, et dit le DIFF DES CAPACITÉS avec la version de l'index précédent
//!   (`--precedent`).
//! - `indexer <dossier>` : toutes les fiches du dossier, vérifiées comme ci-dessus, et les retraits (`--retraits`)
//!   deviennent `index.json` (octets stables : clés triées, une fin de ligne). C'est ici que les règles de publication
//!   bloquent : module reconstruit à l'identique, relecture d'un plugin neuf ou d'une version qui change ce que la personne a
//!   accepté (droits, auteur, dépôt, nom, réglages), aucun retrait oublié, deux noms qui ne se confondent pas. Une fiche déjà
//!   publiée est reprise de l'index précédent sans retélécharger son module.
//! - `signer <index.json> --cle <fichier|->` : signature ed25519 détachée (`index.json.sig`, base64). La clé privée vient
//!   d'un FICHIER ou de l'entrée standard, jamais d'un argument (visible de tous les processus par `ps`) ; c'est une
//!   graine de 32 octets en base64 (`openssl rand -base64 32` en fait une). La commande imprime la clé PUBLIQUE à poser
//!   dans l'app (`ConfigurationCatalogue.officielle`).
//!
//! Le téléchargement passe par `/usr/bin/curl` (comme `run`) : `https` seulement, redirections suivies vers `https`
//! seulement, 16 Mio au plus, aucun cookie ni fichier de configuration. Injecté (`Telechargeur`) : les épreuves n'ouvrent
//! aucune connexion.

use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use dashboard_plugin::catalogue::{
    self, CodeCatalogue, ErreurCatalogue, Evolution, Fiche, FicheSource, Index, capacites, evolution, fiche_reprise,
    fiche_verifiee, section_manifeste,
};
use dashboard_plugin::json;
use dashboard_plugin::manifeste::{Manifeste, Transport};
use dashboard_plugin::publication::{self, Categorie, Presentation, Retrait, Textes, TypePublie, VersionsRetirees};
use dashboard_plugin::semver::VersionSemVer;
use dashboard_plugin_hote::{bornes, empreinte};
use ed25519_dalek::{Signature, Signer, SigningKey, VerifyingKey};
use serde_json::{Map, Value};
use unicode_normalization::UnicodeNormalization as _;
use unicode_normalization::char::is_combining_mark;

use crate::bibliotheque::modules::Modules;
use crate::dit;
use crate::erreur::{ErreurCli, Resultat};
use crate::lectures::{Temporaire, citer, curl};

/// Ce qui télécharge une adresse, `plafond` octets au plus.
pub trait Telechargeur {
    /// Les octets, ou la raison de l'échec en une phrase.
    ///
    /// # Errors
    /// Adresse injoignable, réponse non 200, fichier trop gros.
    fn telecharger(&self, url: &str, plafond: u64) -> Result<Vec<u8>, String>;

    /// L'heure que ce serveur donne (en-tête `Date`), en secondes ; `None` : il ne répond pas, ou ne la dit pas.
    fn heure(&self, _url: &str) -> Option<i64> {
        None
    }
}

/// Le vrai : `/usr/bin/curl`, adresse sur son entrée standard.
pub struct ParCurl;

impl Telechargeur for ParCurl {
    fn telecharger(&self, url: &str, plafond: u64) -> Result<Vec<u8>, String> {
        let dossier = Temporaire::nouveau().map_err(|e| format!("dossier temporaire : {e}"))?;
        let corps = dossier.chemin.join("corps");
        let config = format!("url = {}\n", citer(url));
        let enfant = Command::new(curl())
            .arg("-q")
            .args(["--silent", "--show-error", "--fail", "--globoff", "--location"])
            .args(["--proto", "=https", "--proto-redir", "=https", "--max-redirs", "5", "--max-time", "120"])
            .args(["--max-filesize", &plafond.to_string()])
            .arg("--output")
            .arg(&corps)
            .args(["--config", "-"])
            .env_clear()
            .env("PATH", crate::run::PATH_FIXE)
            .env("HOME", std::env::var_os("HOME").unwrap_or_default())
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn();
        let mut enfant = enfant.map_err(|e| format!("curl ne se lance pas : {e}"))?;
        if let Some(mut entree) = enfant.stdin.take() {
            let _ = entree.write_all(config.as_bytes());
        }
        let mut erreur = String::new();
        if let Some(mut e) = enfant.stderr.take() {
            let _ = e.by_ref().take(16 * 1024).read_to_string(&mut erreur);
        }
        let statut = enfant.wait().map_err(|e| format!("curl : {e}"))?;
        match statut.code() {
            Some(0) => {}
            Some(63) => return Err(format!("le fichier dépasse {} Mio", plafond >> 20)),
            _ => {
                let raison = erreur.lines().next().unwrap_or("raison inconnue").trim_start_matches("curl: ");
                return Err(raison.chars().take(200).collect());
            }
        }
        let octets = std::fs::read(&corps).map_err(|e| format!("lecture du téléchargement : {e}"))?;
        if octets.len() as u64 > plafond {
            return Err(format!("le fichier dépasse {} Mio", plafond >> 20));
        }
        Ok(octets)
    }

    fn heure(&self, url: &str) -> Option<i64> {
        // Sans suivre de redirection : l'heure est celle du serveur demandé. Quel que soit le statut, elle vaut.
        let rendu = Command::new(curl())
            .args(["-q", "--silent", "--head", "--globoff", "--proto", "=https", "--max-time", "20", "--", url])
            .env_clear()
            .env("PATH", crate::run::PATH_FIXE)
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .output()
            .ok()?;
        String::from_utf8_lossy(&rendu.stdout)
            .lines()
            .filter_map(|l| l.split_once(':'))
            .find(|(nom, _)| nom.eq_ignore_ascii_case("date"))
            .and_then(|(_, v)| crate::bibliotheque::voulu::lire_date(v))
    }
}

// MARK: - Fiche source

/// Lit une fiche source TOML. Champs inconnus refusés.
///
/// # Errors
/// TOML illisible, champ manquant ou inconnu (code 1 : c'est la fiche de l'auteur).
pub fn lire_fiche_source(texte: &str) -> Resultat<FicheSource> {
    let table = lire_toml(texte, "La fiche", &[&CHAMPS_SOURCE, &CHAMPS_AUTEUR, &CHAMPS_ROBOT])?;
    let exemple = table
        .get("exemple")
        .and_then(toml::Value::as_str)
        .ok_or_else(|| ErreurCli::plugin("La fiche n'a pas de champ « exemple » (le texte JSON d'une réponse)."))?;
    let mut publication = en_objet(&table, &[&CHAMPS_AUTEUR, &CHAMPS_ROBOT])?;
    publication.insert("exemple".to_owned(), lire_exemple(exemple.as_bytes())?);
    let champ = |nom: &str| -> Resultat<String> {
        table
            .get(nom)
            .and_then(toml::Value::as_str)
            .map(str::to_owned)
            .ok_or_else(|| ErreurCli::plugin(format!("La fiche n'a pas de champ « {nom} » (texte).")))
    };
    Ok(FicheSource {
        id: champ("id")?,
        version: champ("version")?,
        auteur: champ("auteur")?,
        source: champ("source")?,
        commit: champ("commit")?,
        wasm: champ("wasm")?,
        sha256: champ("sha256")?,
        publication,
    })
}

const CHAMPS_SOURCE: [&str; 7] = ["id", "version", "auteur", "source", "commit", "wasm", "sha256"];
/// Ce que l'auteur écrit (`publication.toml`, et `exemple.json` à côté).
const CHAMPS_AUTEUR: [&str; 7] = ["type", "categorie", "nom", "description", "mots_cles", "nouveautes", "exemple"];
/// Ce que les contrôles ajoutent.
const CHAMPS_ROBOT: [&str; 2] = ["publie_le", "controles"];
/// La réponse d'exemple voyage dans l'index, que chaque app télécharge en entier : 16 Kio, pas les 256 d'une réponse.
const EXEMPLE_MAX: usize = 16 * 1024;

fn lire_toml(texte: &str, quoi: &str, permis: &[&[&str]]) -> Resultat<toml::Table> {
    let table: toml::Table = texte.parse().map_err(|e| {
        ErreurCli::plugin(dit!("{quoi} n'est pas du TOML lisible : {e}", "{quoi} isn't readable TOML: {e}"))
    })?;
    let permis = permis.concat();
    match table.keys().find(|k| !permis.contains(&k.as_str())) {
        None => Ok(table),
        Some(inconnu) => Err(ErreurCli::plugin(dit!(
            "{quoi} porte un champ inconnu : « {inconnu} » (permis : {}).",
            "{quoi} has an unknown field: \"{inconnu}\" (allowed: {}).",
            permis.join(", ")
        ))),
    }
}

/// Ces champs d'une table TOML, tels que l'index les écrira. Un champ absent reste absent : la bibliothèque le dira.
fn en_objet(table: &toml::Table, champs: &[&[&str]]) -> Resultat<Map<String, Value>> {
    let mut o = Map::new();
    for nom in champs.concat() {
        if let Some(v) = table.get(nom) {
            let v = serde_json::to_value(v).map_err(|e| ErreurCli::plugin(format!("{nom} : {e}")))?;
            o.insert(nom.to_owned(), v);
        }
    }
    Ok(o)
}

fn lire_exemple(octets: &[u8]) -> Resultat<Value> {
    if octets.len() > EXEMPLE_MAX {
        return Err(ErreurCli::plugin(dit!(
            "La réponse d'exemple fait {} octets : 16 Kio au plus.",
            "The sample answer is {} bytes: 16 KiB at most.",
            octets.len()
        )));
    }
    json::lire(octets, EXEMPLE_MAX).map_err(|e| {
        ErreurCli::plugin(dit!(
            "La réponse d'exemple n'est pas du JSON lisible : {}",
            "The sample answer isn't readable JSON: {}",
            crate::lecture::phrase_refus(&e)
        ))
    })
}

// MARK: - Le dossier de l'auteur

/// Le fichier de présentation d'un plugin, à côté de `plugin.json`.
pub const PUBLICATION: &str = "publication.toml";
/// La réponse d'exemple d'un plugin.
pub const EXEMPLE: &str = "exemple.json";
/// Le début des textes du modèle (`init`) : les laisser, c'est ne pas avoir présenté son plugin.
pub const A_REMPLIR: [&str; 2] = ["À remplir", "To fill in"];

fn publication_toml(dossier: &Path) -> Resultat<Map<String, Value>> {
    let chemin = dossier.join(PUBLICATION);
    let texte = std::fs::read_to_string(&chemin).map_err(|e| ErreurCli::lecture(&chemin, &e))?;
    // `exemple` n'est pas permis ici : l'exemple de l'auteur est un fichier, que `render --response` dessine.
    let table =
        lire_toml(&texte, PUBLICATION, &[&["type", "categorie", "nom", "description", "mots_cles", "nouveautes"]])?;
    en_objet(&table, &[&CHAMPS_AUTEUR])
}

fn exemple(dossier: &Path) -> Resultat<Value> {
    let chemin = dossier.join(EXEMPLE);
    lire_exemple(&std::fs::read(&chemin).map_err(|e| ErreurCli::lecture(&chemin, &e))?)
}

/// Ce que l'auteur dit de son plugin, tel que l'index le portera. `verifier_dossier` le juge.
///
/// # Errors
/// Un fichier manque ou ne se lit pas.
pub(crate) fn presentation(dossier: &Path) -> Resultat<Map<String, Value>> {
    let mut o = publication_toml(dossier)?;
    o.insert("exemple".to_owned(), exemple(dossier)?);
    Ok(o)
}

/// Relit ce que l'auteur a préparé pour la bibliothèque, dans le dossier de son plugin. Rend ce qui sera montré.
///
/// # Errors
/// Un fichier manque (code 2), ou une règle de la bibliothèque le refuse (code 1).
pub fn verifier_dossier(dossier: &Path, manifeste: &Manifeste) -> Resultat<Vec<String>> {
    if !matches!(manifeste.transport, Transport::Wasm { .. }) {
        return Err(ErreurCli::plugin(dit!(
            "La bibliothèque ne publie que des plugins WebAssembly : celui-ci est « {} ». Un programme tournerait hors de la boîte.",
            "The library only publishes WebAssembly plugins: this one is \"{}\". A program would run outside the sandbox.",
            manifeste.transport.nom()
        )));
    }
    let mut o = publication_toml(dossier)?;
    let type_publie = publication::type_publiable(&o, &manifeste.id).map_err(|e| ErreurCli::plugin(phrase(&e)))?;
    if type_publie != TypePublie::du_manifeste(manifeste) {
        return Err(ErreurCli::plugin(dit!(
            "type : plugin.json décrit une fiche « {} », pas « {} ».",
            "type: plugin.json describes a \"{}\" entry, not \"{}\".",
            TypePublie::du_manifeste(manifeste).as_str(),
            type_publie.as_str()
        )));
    }
    o.insert("exemple".to_owned(), exemple(dossier)?);
    let p = Presentation::lire(&o, manifeste).map_err(|e| ErreurCli::plugin(phrase(&e)))?;
    if [&p.description.fr, &p.description.en].iter().any(|t| A_REMPLIR.iter().any(|m| t.starts_with(m))) {
        return Err(ErreurCli::plugin(dit!(
            "La description de {PUBLICATION} est encore celle du modèle.",
            "The description in {PUBLICATION} is still the template's."
        )));
    }
    Ok(vec![
        dit!("Présentation valide pour {} {}.", "The presentation of {} {} is valid.", manifeste.id, manifeste.version),
        format!("  fr : {} · {} ({})", p.nom.fr, p.description.fr, p.mots_cles.fr.join(", ")),
        format!("  en : {} · {} ({})", p.nom.en, p.description.en, p.mots_cles.en.join(", ")),
        dit!("Catégorie : {}", "Category: {}", p.categorie.as_str()),
        dit!("Nouveautés : {} · {}", "What's new: {} · {}", p.nouveautes.fr, p.nouveautes.en),
        dit!("Ce qu'il demandera à la personne :", "What it will ask of people:"),
    ]
    .into_iter()
    .chain(capacites(manifeste).into_iter().map(|c| format!("  + {c}")))
    .collect())
}

/// Un refus que l'auteur peut corriger, avec la règle.
fn phrase(e: &ErreurCatalogue) -> String {
    use dashboard_plugin::publication::{
        DESCRIPTION_MAX, MOT_CLE_MAX, MOTS_CLES_MAX, MOTS_CLES_MIN, NOM_MAX, NOUVEAUTES_MAX,
    };
    let regle = match e.code {
        CodeCatalogue::TypeInvalide => {
            let tous = TypePublie::TOUS.map(TypePublie::as_str).join(", ");
            dit!(
                "type : l'un de {tous}, et celui que décrit plugin.json",
                "type: one of {tous}, and the one plugin.json describes"
            )
        }
        CodeCatalogue::TypeFerme => dit!(
            "ce type n'est pas encore ouvert à la publication ; pour l'instant : carte ou source_musique",
            "this type isn't open for publishing yet; for now: carte (card) or source_musique (music source)"
        ),
        CodeCatalogue::AuteurInvalide => {
            dit!("auteur : le nom d'un compte GitHub", "auteur: the name of a GitHub account")
        }
        CodeCatalogue::NomInvalide => dit!(
            "nom : un en fr et un en en, {NOM_MAX} caractères au plus : lettres latines, accents compris, chiffres, espaces et \
             ponctuation courante ; exactement ceux de plugin.json (« nom », et « nom_traduit » s'il change d'une langue à l'autre)",
            "nom: one in fr and one in en, {NOM_MAX} characters at most: Latin letters, accents included, digits, spaces and common \
             punctuation; exactly the ones in plugin.json (\"name\", and \"translated_name\" if it differs between languages)"
        ),
        CodeCatalogue::NouveautesInvalides => dit!(
            "nouveautes : une ligne en fr et une en en, {NOUVEAUTES_MAX} caractères au plus",
            "nouveautes: one line in fr and one in en, {NOUVEAUTES_MAX} characters at most"
        ),
        CodeCatalogue::ExempleIncomplet => dit!(
            "{EXEMPLE} : la réponse laisse vide une des tailles de plugin.json ; ajoute ce qui manque, ou retire cette taille",
            "{EXEMPLE}: the answer leaves one of the sizes in plugin.json empty; add what is missing, or remove that size"
        ),
        CodeCatalogue::DescriptionInvalide => dit!(
            "description : une phrase en fr et une en en, {DESCRIPTION_MAX} caractères au plus, sans adresse ni signe de mise en forme",
            "description: one sentence in fr and one in en, {DESCRIPTION_MAX} characters at most, with no address or formatting"
        ),
        CodeCatalogue::MotsClesInvalides => dit!(
            "mots_cles : de {MOTS_CLES_MIN} à {MOTS_CLES_MAX} en fr et en en, {MOT_CLE_MAX} caractères au plus chacun, sans doublon",
            "mots_cles: {MOTS_CLES_MIN} to {MOTS_CLES_MAX} in fr and in en, {MOT_CLE_MAX} characters at most each, no duplicates"
        ),
        CodeCatalogue::CategorieInvalide => {
            let toutes = Categorie::TOUTES.map(Categorie::as_str).join(", ");
            dit!("categorie : l'une de {toutes}", "categorie: one of {toutes}")
        }
        CodeCatalogue::ExempleInvalide => dit!(
            "{EXEMPLE} : une réponse datée que ce plugin rendrait, sans image, dont la grande carte (« carte ») se lit",
            "{EXEMPLE}: a dated answer this plugin would give, with no image, whose \"card\" can be read"
        ),
        _ => return e.to_string(),
    };
    format!("{regle} [{e}]")
}

// MARK: - Retraits

/// Lit `retraits.toml` : une table `[[retrait]]` par retrait (`id`, `versions`, `raison`, `le`), jugée par les règles de
/// l'index.
///
/// # Errors
/// TOML illisible, ou retrait refusé (code 1).
pub fn lire_retraits(texte: &str, genere: i64) -> Resultat<Vec<Retrait>> {
    let table = lire_toml(texte, "Le fichier des retraits", &[&["retrait"]])?;
    let liste = en_objet(&table, &[&["retrait"]])?.remove("retrait").unwrap_or_else(|| Value::Array(Vec::new()));
    publication::lire_retraits(Some(&liste), genere)
        .map_err(|e| ErreurCli::plugin(format!("Le fichier des retraits est refusé : {e}.")))
}

/// Ce qu'un retrait de toutes les versions s'appelle, dans `retraits.toml` comme dans `--lever`.
const TOUTES: &str = "toutes";

/// Un retrait publié ne disparaît que si on lève sa version en la nommant : sans cela, oublier `--retraits`, ou lever une version
/// retirée par erreur, relancerait aussi la version dangereuse d'à côté. Rend les versions levées (`<id>@<version>`).
pub(crate) fn lever(avant: &[Retrait], apres: &[Retrait], leves: &[String]) -> Resultat<Vec<String>> {
    let retirees: Vec<(&str, &str)> = avant
        .iter()
        .flat_map(|r| match &r.versions {
            VersionsRetirees::Toutes => vec![(r.id.as_str(), TOUTES)],
            VersionsRetirees::Liste(l) => l.iter().map(|v| (r.id.as_str(), v.as_str())).collect(),
        })
        .collect();
    // Un retrait de toutes les versions couvre chacune ; l'inverse, non.
    let encore = |id: &str, version: &str| {
        apres.iter().any(|a| {
            a.id == id
                && match &a.versions {
                    VersionsRetirees::Toutes => true,
                    VersionsRetirees::Liste(l) => l.iter().any(|v| v == version),
                }
        })
    };
    let mut faits: Vec<String> = Vec::new();
    for demande in leves {
        let id = demande.split_once('@').map_or(demande.as_str(), |(id, _)| id);
        let nommee = demande.split_once('@').filter(|cible| retirees.contains(cible));
        let Some((id, version)) = nommee else {
            let siennes: Vec<&str> = retirees.iter().filter(|(i, _)| *i == id).map(|(_, v)| *v).collect();
            return Err(ErreurCli::appel(if siennes.is_empty() {
                format!("`--lever {demande}` : l'index précédent ne retire aucune version de « {id} ».")
            } else {
                format!(
                    "`--lever {demande}` : dis la version à lever, `--lever <id>@<version>`. Versions retirées de « {id} » : {}.",
                    siennes.join(", ")
                )
            }));
        };
        if encore(id, version) {
            return Err(ErreurCli::plugin(format!(
                "`--lever {demande}` : le fichier des retraits retire encore cette version. Enlève-la du fichier, ou ne la lève pas."
            )));
        }
        if !faits.contains(demande) {
            faits.push(demande.clone());
        }
    }
    let oubliees: Vec<String> = retirees
        .iter()
        .filter(|(id, version)| !encore(id, version))
        .map(|(id, version)| format!("{id}@{version}"))
        .filter(|cible| !faits.contains(cible))
        .collect();
    if oubliees.is_empty() {
        return Ok(faits);
    }
    Err(ErreurCli::plugin(format!(
        "L'index précédent retire {} et celui-ci ne le fait plus : remets ces versions dans le fichier des retraits, ou lève \
         chacune exprès avec `--lever {}`.",
        oubliees.join(", "),
        oubliees.join(" --lever ")
    )))
}

// MARK: - Vérifier

/// Ce que la vérification d'une fiche établit.
#[derive(Debug, Clone)]
pub struct Verification {
    /// La fiche de l'index, telle qu'elle sera écrite.
    pub fiche: Fiche,
    /// La taille du module, s'il vient d'être téléchargé ; une fiche reprise de l'index précédent ne l'est pas.
    pub taille: Option<usize>,
    /// Les capacités du manifeste porté.
    pub capacites: Vec<String>,
    /// La fiche de l'index précédent, s'il y en avait une pour ce plugin.
    pub precedente: Option<(String, Vec<String>)>,
    /// Les noms de cette fiche précédente.
    pub nom_precedent: Option<Textes>,
    /// L'index précédent publiait déjà cette version, avec ce module.
    pub inchangee: bool,
    /// Ce qui demande qu'une personne relise cette version ; `None` : rien n'a changé de ce qui a déjà été relu.
    pub a_relire: Option<&'static str>,
}

/// Ce qui a changé depuis la fiche publiée, et qu'une personne doit relire : ce que le plugin peut faire, mais aussi qui le
/// publie, d'où, sous quel nom, et ce qu'il demande de saisir. Sans cela, un identifiant pourrait changer de main, ou un plugin
/// se faire passer pour un autre, sans que personne le voie. La description, les mots clés et l'exemple ne comptent pas.
fn a_relire(fiche: &Fiche, avant: Option<&Fiche>) -> Option<&'static str> {
    let Some(p) = avant else { return Some("un plugin neuf") };
    if capacites(&p.manifeste) != capacites(&fiche.manifeste) {
        Some("ce qu'il peut faire a changé")
    } else if p.auteur != fiche.auteur {
        Some("son auteur a changé")
    } else if p.source != fiche.source {
        Some("son dépôt a changé")
    } else if p.presentation.nom != fiche.presentation.nom {
        Some("son nom a changé")
    } else if p.manifeste.reglages != fiche.manifeste.reglages {
        Some("ses réglages ont changé")
    } else if p.manifeste.secrets != fiche.manifeste.secrets {
        // Les capacités disent où part un jeton, pas comment le formulaire l'appelle : « Mot de passe » s'y lirait sans que
        // personne l'ait relu.
        Some("ses jetons ont changé")
    } else {
        None
    }
}

/// Une fiche dont la version, l'empreinte et l'adresse sont déjà publiées, reprise sans rien télécharger.
fn reprendre(ancienne: &Fiche, source: &FicheSource) -> Resultat<Verification> {
    let fiche = fiche_reprise(ancienne, source)
        .map_err(|e| ErreurCli::plugin(format!("La fiche est refusée : {}.", phrase(&e))))?;
    let capacites = capacites(&fiche.manifeste);
    Ok(Verification {
        precedente: Some((fiche.version.clone(), capacites.clone())),
        nom_precedent: Some(ancienne.presentation.nom.clone()),
        capacites,
        fiche,
        taille: None,
        inchangee: true,
        a_relire: None,
    })
}

/// Télécharge et juge une fiche source. `juger` : charger le module dans la boîte (toujours vrai pour la commande ; les
/// épreuves sur des modules fabriqués à la main, qui ne sont pas des composants, le coupent). `genere` : l'instant de
/// l'index à venir, que la date de publication ne peut pas dépasser.
///
/// # Errors
/// Code 1 : archive, empreinte, manifeste, boîte, version qui ne monte pas ; code 2 : réseau.
pub fn verifier_fiche(
    source: &FicheSource,
    telechargeur: &dyn Telechargeur,
    precedent: Option<&Index>,
    genere: i64,
    juger: bool,
) -> Resultat<Verification> {
    let octets = telecharger_module(source, telechargeur)?
        .map_err(|r| ErreurCli::appel(format!("Le module n'a pas pu être téléchargé : {r}.")))?;
    verifier_module(source, &octets, precedent, genere, juger)
}

/// Les octets du module, ou la raison pour laquelle son hébergement ne les rend pas (à part : l'indexation s'en passe).
fn telecharger_module(source: &FicheSource, telechargeur: &dyn Telechargeur) -> Resultat<Result<Vec<u8>, String>> {
    if !catalogue::adresse_https(&source.wasm) || !catalogue::chemin_wasm(&source.wasm) {
        return Err(ErreurCli::plugin(format!(
            "« {} » n'est pas l'adresse https d'un fichier .wasm : le catalogue ne publie que des modules (pas d'archive).",
            source.wasm
        )));
    }
    Ok(telechargeur.telecharger(&source.wasm, bornes::MODULE))
}

pub(crate) fn verifier_module(
    source: &FicheSource,
    octets: &[u8],
    precedent: Option<&Index>,
    genere: i64,
    juger: bool,
) -> Resultat<Verification> {
    if let Some(a) = catalogue::archive(octets) {
        return Err(ErreurCli::plugin(format!(
            "Le fichier téléchargé est une archive {a} : le catalogue n'accepte qu'un fichier .wasm et son plugin.json."
        )));
    }
    let sha = empreinte(octets);
    if sha != source.sha256 {
        return Err(ErreurCli::plugin(format!(
            "L'empreinte du module ({sha}) n'est pas celle de la fiche ({}) : rien n'est publié.",
            source.sha256
        )));
    }
    let porte = section_manifeste(octets).map_err(|e| {
        ErreurCli::plugin(format!(
            "Le module ne porte pas un manifeste lisible ({e}) : construis-le avec `dashboard-plugin build`, qui l'y ajoute."
        ))
    })?;
    // Le manifeste se lit d'abord SEUL, pour que son refus soit celui du contrat (même code que `validate`).
    Manifeste::depuis_json(porte)
        .map_err(|e| ErreurCli::plugin(format!("Le manifeste du module est refusé : {}.", e.phrase())))?;
    let fiche = fiche_verifiee(source, &sha, porte, genere)
        .map_err(|e| ErreurCli::plugin(format!("La fiche est refusée : {}.", phrase(&e))))?;
    if juger {
        let tmp = Temporaire::nouveau().map_err(|e| ErreurCli::appel(format!("dossier temporaire : {e}")))?;
        let chemin = tmp.chemin.join("plugin.wasm");
        std::fs::write(&chemin, octets).map_err(|e| ErreurCli::ecriture(&chemin, &e))?;
        crate::boite::verifier_module(&chemin)?;
    }
    let ancienne = precedent.and_then(|i| i.fiche(&fiche.id));
    let inchangee = ancienne.is_some_and(|p| p.version == fiche.version && p.sha256 == fiche.sha256);
    let precedente = ancienne.map(|p| (p.version.clone(), capacites(&p.manifeste)));
    // La même version, le même module : l'index se refait souvent (un autre plugin, un retrait, une signature à renouveler).
    if let Some((v, _)) = precedente.as_ref().filter(|_| !inchangee) {
        let monte = match (VersionSemVer::lire(&fiche.version), VersionSemVer::lire(v)) {
            (Ok(n), Ok(a)) => n.est_plus_recente_que(&a),
            _ => false,
        };
        if !monte {
            return Err(ErreurCli::plugin(format!(
                "La version {} ne monte pas : l'index précédent publie déjà la {v}.",
                fiche.version
            )));
        }
        if ancienne.is_some_and(|p| p.presentation.nouveautes == fiche.presentation.nouveautes) {
            return Err(ErreurCli::plugin(format!(
                "Les nouveautés de la {} sont encore celles de la {v} : dis ce que cette version apporte.",
                fiche.version
            )));
        }
    }
    Ok(Verification {
        capacites: capacites(&fiche.manifeste),
        taille: Some(octets.len()),
        a_relire: a_relire(&fiche, ancienne),
        nom_precedent: ancienne.map(|p| p.presentation.nom.clone()),
        fiche,
        precedente,
        inchangee,
    })
}

/// Les règles de publication, sur ce que les contrôles ont établi. Une version déjà publiée ne se rejuge que sur son module :
/// une faille découverte depuis se MONTRE sur sa fiche, elle n'empêche pas de publier un retrait.
fn publiable(v: &Verification) -> Resultat<()> {
    let c = v.fiche.controles;
    let raison = if !c.reconstruit {
        "le module reconstruit depuis son code n'a pas la même empreinte".to_owned()
    } else if !v.inchangee && c.failles > 0 {
        "ses dépendances ont des failles connues".to_owned()
    } else if let Some(quoi) = v.a_relire.filter(|_| !c.relu) {
        format!("il attend la relecture d'une personne ({quoi})")
    } else {
        return Ok(());
    };
    Err(ErreurCli::plugin(format!("{} {} n'est pas publiable : {raison}.", v.fiche.id, v.fiche.version)))
}

/// Le rapport d'une vérification, ligne par ligne.
#[must_use]
pub fn rapport(v: &Verification) -> Vec<String> {
    let f = &v.fiche;
    let mut l = vec![
        format!("Fiche : {} {} par {}", f.id, f.version, f.auteur),
        match v.nom_precedent.as_ref().filter(|avant| **avant != f.presentation.nom) {
            Some(avant) => format!("Nom : avant {}, maintenant {}", noms(avant), noms(&f.presentation.nom)),
            None => format!("Nom : {}", noms(&f.presentation.nom)),
        },
        format!("Source : {} (commit {})", f.source, f.commit),
        match v.taille {
            Some(n) => format!("Module : {} ({n} octets), empreinte {} conforme.", f.wasm, f.sha256),
            None => format!("Module : {}, empreinte {}, déjà vérifié, pas retéléchargé.", f.wasm, f.sha256),
        },
        "Manifeste : porté par le module, valide, identique à la fiche.".to_owned(),
        format!(
            "Présentation : {} · {} ({})",
            f.presentation.description.fr,
            f.presentation.description.en,
            f.presentation.categorie.as_str()
        ),
        format!(
            "Contrôles : reconstruit à l'identique {}, failles connues {}, relu par une personne {}.",
            oui(f.controles.reconstruit),
            f.controles.failles,
            oui(f.controles.relu)
        ),
        format!("Lien : {}", publication::lien(&f.id)),
    ];
    match &v.precedente {
        Some((version, _)) if v.taille.is_none() => {
            l.push(format!("Version {version} déjà publiée : fiche reprise de l'index précédent, contrôles du jour."));
        }
        Some((version, _)) if v.inchangee => l.push(format!("Version {version} déjà publiée, inchangée.")),
        None => {
            l.push(format!("Nouveau plugin : toutes ses capacités sont à relire ({}).", v.capacites.len()));
            l.extend(v.capacites.iter().map(|c| format!("  + {c}")));
        }
        Some((version, avant)) => match evolution(avant, &v.capacites) {
            Evolution::Egales => {
                l.push(format!("Capacités : les mêmes que la {version} (confirmation simple dans l'app)."))
            }
            Evolution::EnBaisse { retirees } => {
                l.push(format!("Capacités : en baisse depuis la {version} (confirmation simple dans l'app)."));
                l.extend(retirees.iter().map(|c| format!("  - {c}")));
            }
            Evolution::EnHausse { ajouts, retirees } => {
                l.push(format!(
                    "Capacités : EN HAUSSE depuis la {version} : approbation complète dans l'app, ce qui s'ajoute en rouge."
                ));
                l.extend(ajouts.iter().map(|c| format!("  + {c}")));
                l.extend(retirees.iter().map(|c| format!("  - {c}")));
            }
        },
    }
    l.extend(v.a_relire.map(|quoi| format!("À relire par une personne : {quoi}.")));
    l
}

fn noms(n: &Textes) -> String {
    format!("« {} » (fr) · « {} » (en)", n.fr, n.en)
}

const fn oui(b: bool) -> &'static str {
    if b { "oui" } else { "NON" }
}

/// Lit une fiche source d'un chemin, ou d'une adresse `https`.
///
/// # Errors
/// Fichier illisible ou adresse injoignable (2), fiche refusée (1).
pub fn charger_fiche_source(arg: &str, telechargeur: &dyn Telechargeur) -> Resultat<FicheSource> {
    let texte = if arg.starts_with("https://") {
        let o = telechargeur
            .telecharger(arg, 64 * 1024)
            .map_err(|r| ErreurCli::appel(format!("La fiche n'a pas pu être téléchargée : {r}.")))?;
        String::from_utf8(o).map_err(|_| ErreurCli::plugin("La fiche n'est pas du texte UTF-8."))?
    } else {
        let chemin = Path::new(arg);
        std::fs::read_to_string(chemin).map_err(|e| ErreurCli::lecture(chemin, &e))?
    };
    lire_fiche_source(&texte)
}

/// Lit un index précédent (non signé : c'est l'index du dépôt, relu par l'auteur ou par la personne qui tient le catalogue).
///
/// # Errors
/// Fichier illisible (2) ou index refusé (1).
pub fn lire_index(chemin: &Path) -> Resultat<Index> {
    let o = std::fs::read(chemin).map_err(|e| ErreurCli::lecture(chemin, &e))?;
    Index::depuis_json(&o).map_err(|e| ErreurCli::plugin(format!("L'index « {} » est refusé : {e}.", chemin.display())))
}

// MARK: - Indexer

/// Un nom tel que l'œil le compare : sans casse, sans accents, sans espaces, et sans les sosies. `I`, `l`, `1` et `|` se valent ;
/// la casse ne comptant pas, `i` et `L` les rejoignent. Les apostrophes et les traits aussi : « d'été » et « d’été » se lisent pareil.
fn nom_a_l_oeil(nom: &str) -> String {
    let bas = nom.to_lowercase();
    bas.nfkd()
        .filter(|c| !is_combining_mark(*c) && !c.is_whitespace())
        .map(|c| match c {
            'i' | 'ı' | '1' | '|' => 'l',
            '0' => 'o',
            '‘' | '’' => '\'',
            '–' | '—' => '-',
            c => c,
        })
        .collect()
}

/// Deux plugins au même nom, dans une langue ou dans l'autre : la personne installerait l'un en croyant prendre l'autre.
pub(crate) fn noms_distincts(fiches: &[Fiche]) -> Resultat<()> {
    let mut vus: BTreeMap<String, &Fiche> = BTreeMap::new();
    for f in fiches {
        for nom in [&f.presentation.nom.fr, &f.presentation.nom.en] {
            if let Some(autre) = vus.insert(nom_a_l_oeil(nom), f).filter(|autre| autre.id != f.id) {
                return Err(ErreurCli::plugin(format!(
                    "« {} » et « {} » portent le même nom à l'œil (« {nom} ») : l'un des deux doit en changer.",
                    autre.id, f.id
                )));
            }
        }
    }
    Ok(())
}

/// L'index à produire.
#[derive(Debug, Default)]
pub struct DemandeIndex<'a> {
    /// L'instant de l'index, strictement après celui du précédent (l'app refuse un index qui recule).
    pub genere: i64,
    /// L'index publié jusqu'ici.
    pub precedent: Option<&'a Index>,
    /// Les retraits à publier (`lire_retraits`).
    pub retraits: Vec<Retrait>,
    /// Les versions dont le retrait publié est levé exprès (`<id>@<version>`).
    pub leves: Vec<String>,
    /// Les modules acceptés ou signés d'ici : ils remplissent les empreintes des retraits.
    pub connus: Modules,
}

/// Le code de sortie d'une indexation où il manque un module : l'index est écrit et se signe, mais une fiche n'y est pas à jour.
pub const CODE_MODULE_INTROUVABLE: i32 = 3;

/// Une fiche dont le module n'est plus servi : elle n'arrête pas l'index, un retrait urgent n'attend pas l'hébergeur d'un autre.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ModuleIntrouvable {
    /// Le plugin.
    pub id: String,
    /// La version que sa fiche source annonçait.
    pub version: String,
    /// Pourquoi le module n'est pas venu.
    pub raison: String,
    /// La version publiée qui reste à sa place ; `None` : l'index ne propose pas ce plugin.
    pub gardee: Option<String>,
}

/// Ce qu'une indexation a donné.
#[derive(Debug)]
pub struct Indexation {
    /// L'index à écrire.
    pub index: Index,
    /// Les fiches vérifiées, ou reprises telles quelles.
    pub verifications: Vec<Verification>,
    /// Celles dont le module manque.
    pub introuvables: Vec<ModuleIntrouvable>,
    /// Les versions dont le retrait vient d'être levé (`<id>@<version>`).
    pub levees: Vec<String>,
}

impl Indexation {
    /// 0, ou `CODE_MODULE_INTROUVABLE`.
    #[must_use]
    pub const fn code(&self) -> i32 {
        if self.introuvables.is_empty() { 0 } else { CODE_MODULE_INTROUVABLE }
    }

    /// Ce qui n'est pas dans le rapport d'une fiche : les retraits, les versions levées, les modules manquants.
    #[must_use]
    pub fn rapport(&self) -> Vec<String> {
        let retraits = self.index.retraits.iter().map(|r| {
            let versions = match &r.versions {
                VersionsRetirees::Toutes => "toutes ses versions".to_owned(),
                VersionsRetirees::Liste(l) => l.join(", "),
            };
            format!("Retrait : {} {versions}, {}", r.id, r.raison.fr)
        });
        let levees = self.levees.iter().map(|v| format!("RETRAIT LEVÉ : {v} redevient permise."));
        let introuvables = self.introuvables.iter().map(|m| {
            let suite = match &m.gardee {
                Some(v) => format!("la {v} déjà publiée reste proposée"),
                None => "ce plugin n'est pas dans l'index".to_owned(),
            };
            format!("MODULE INTROUVABLE : {} {}, {suite} ({}).", m.id, m.version, m.raison)
        });
        retraits.chain(levees).chain(introuvables).collect()
    }
}

/// Les fiches `*.toml` d'un dossier, triées, vérifiées, réunies en un index. Refuse ce que les règles de publication
/// refusent. `juger` : comme `verifier_fiche`.
///
/// Un module qui ne vient pas n'arrête pas l'index : l'ancienne fiche du plugin reste, sauf si une de ses versions est justement
/// retirée ; une fiche neuve est laissée de côté.
///
/// # Errors
/// La première fiche refusée, avec son fichier ; un index qui recule, ou qui oublie un retrait.
pub fn indexer(
    dossier: &Path,
    demande: DemandeIndex<'_>,
    telechargeur: &dyn Telechargeur,
    juger: bool,
) -> Resultat<Indexation> {
    let DemandeIndex { genere, precedent, mut retraits, leves, connus } = demande;
    if let Some(p) = precedent.filter(|p| genere <= p.genere) {
        return Err(ErreurCli::plugin(format!(
            "Cet index ({genere}) n'est pas plus récent que le précédent ({}) : l'app l'ignorerait.",
            p.genere
        )));
    }
    let avant = precedent.map_or(&[][..], |p| &p.retraits);
    let levees = lever(avant, &retraits, &leves)?;
    precedent.map_or(connus.clone(), |p| connus.avec(p)).remplir(&mut retraits, avant)?;
    let mut chemins: Vec<PathBuf> = std::fs::read_dir(dossier)
        .map_err(|e| ErreurCli::lecture(dossier, &e))?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| p.extension().and_then(|x| x.to_str()) == Some("toml"))
        .collect();
    chemins.sort();
    let (mut fiches, mut verifications, mut introuvables) = (Vec::with_capacity(chemins.len()), Vec::new(), Vec::new());
    for chemin in &chemins {
        let texte = std::fs::read_to_string(chemin).map_err(|e| ErreurCli::lecture(chemin, &e))?;
        let attendu = chemin.file_stem().and_then(|s| s.to_str()).unwrap_or_default().to_owned();
        let source = lire_fiche_source(&texte)
            .map_err(|e| ErreurCli { code: e.code, message: format!("{} : {}", chemin.display(), e.message) })?;
        if source.id != attendu {
            return Err(ErreurCli::plugin(format!(
                "{} : la fiche dit « {} » ; le fichier doit s'appeler « {}.toml ».",
                chemin.display(),
                source.id,
                source.id
            )));
        }
        let ancienne = precedent.and_then(|p| p.fiche(&source.id));
        let publiee =
            ancienne.filter(|f| f.version == source.version && f.sha256 == source.sha256 && f.wasm == source.wasm);
        let situer =
            |e: ErreurCli| ErreurCli { code: e.code, message: format!("{} : {}", chemin.display(), e.message) };
        let jugee = if let Some(f) = publiee {
            reprendre(f, &source)
        } else {
            match telecharger_module(&source, telechargeur).map_err(situer)? {
                Ok(octets) => verifier_module(&source, &octets, precedent, genere, juger),
                Err(raison) => {
                    // Proposer une version que ce même index retire le rendrait illisible : le plugin est alors laissé de côté.
                    let retiree =
                        |f: &Fiche| retraits.iter().any(|r| r.vise(&f.id, &f.version) || r.arrete_module(&f.sha256));
                    let gardee = ancienne.filter(|f| !retiree(f));
                    introuvables.push(ModuleIntrouvable {
                        id: source.id,
                        version: source.version,
                        raison,
                        gardee: gardee.map(|f| f.version.clone()),
                    });
                    fiches.extend(gardee.cloned());
                    continue;
                }
            }
        };
        let v = jugee.and_then(|v| publiable(&v).map(|()| v)).map_err(situer)?;
        fiches.push(v.fiche.clone());
        verifications.push(v);
    }
    let index = Index { schema: catalogue::SCHEMA_INDEX, genere, fiches, retraits };
    noms_distincts(&index.fiches)?;
    // Ce qui sort se relit par les mêmes règles que l'app : jamais un index dont elle écarterait une fiche.
    Index::depuis_json(&index.en_json())
        .map_err(|e| ErreurCli::plugin(format!("L'index produit est refusé : {e}.")))?;
    Ok(Indexation { index, verifications, introuvables, levees })
}

// MARK: - Signer

/// Une clé privée : 32 octets (une graine ed25519) en base64, une ligne.
///
/// # Errors
/// Texte qui n'est pas une graine de 32 octets (code 2).
pub fn lire_cle_privee(texte: &str) -> Resultat<SigningKey> {
    let nu = texte.trim();
    let octets = STANDARD
        .decode(nu)
        .map_err(|_| ErreurCli::appel("La clé n'est pas du base64 (une graine de 32 octets, une ligne)."))?;
    let graine: [u8; 32] = octets
        .try_into()
        .map_err(|_| ErreurCli::appel("La clé doit faire 32 octets (une graine ed25519 en base64)."))?;
    Ok(SigningKey::from_bytes(&graine))
}

/// La signature détachée d'un index (base64, une ligne).
#[must_use]
pub fn signer(index: &[u8], cle: &SigningKey) -> String {
    let s: Signature = cle.sign(index);
    format!("{}\n", STANDARD.encode(s.to_bytes()))
}

/// La clé publique, en base64 (ce que l'app embarque).
#[must_use]
pub fn cle_publique(cle: &SigningKey) -> String {
    STANDARD.encode(cle.verifying_key().to_bytes())
}

/// Lit une clé publique : 32 octets en base64.
///
/// # Errors
/// Ce n'en est pas une.
pub fn lire_cle_publique(texte: &str) -> Resultat<[u8; 32]> {
    let octets = STANDARD.decode(texte.trim()).ok().and_then(|o| <[u8; 32]>::try_from(o).ok());
    octets.ok_or_else(|| ErreurCli::appel("La clé publique doit faire 32 octets, en base64."))
}

/// Vérifie une signature (stricte : refuse les signatures malléables), comme l'app.
#[must_use]
pub fn verifier_signature(index: &[u8], signature: &str, publique: &[u8; 32]) -> bool {
    let Ok(octets) = STANDARD.decode(signature.trim()) else { return false };
    let Ok(s) = Signature::from_slice(&octets) else { return false };
    let Ok(cle) = VerifyingKey::from_bytes(publique) else { return false };
    cle.verify_strict(index, &s).is_ok()
}
