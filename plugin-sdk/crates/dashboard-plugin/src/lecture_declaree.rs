//! Les LECTURES DÉCLARÉES d'un module `wasm` (contrat v2) : une requête écrite d'avance dans le manifeste, que le module
//! ne fait que DEMANDER par son identifiant.
//!
//! `http-get` suffit à lire une adresse. Certains serveurs ne répondent à une question que par `POST` (un modèle Home
//! Assistant sur `/api/template`) : le module ne peut pas écrire ce corps lui-même, sinon une lecture deviendrait une
//! écriture que personne n'a approuvée. Le MANIFESTE l'écrit donc, et c'est lui que la personne approuve :
//!
//! - quatre lectures au plus ; un identifiant (même alphabet qu'une clé de réglage, unique) ; `GET` ou `POST` ;
//! - une adresse jugée comme celle d'une commande, dont le site est l'un des `hotes` du transport, ou un réglage de type
//!   adresse (`{reglage.cle}` ou `{reglage.cle.origine}`) ;
//! - un `corps` JSON FIXE avec `POST`, jamais avec `GET` : aucun gabarit du contrat n'y est permis, dans aucune des deux
//!   langues (le texte `{{ … }}` d'un modèle Jinja n'en est pas un). 8 Ko au plus sous sa forme CANONIQUE
//!   ([`json::canonique`]), qui est à la fois ce qui part, ce que l'écran d'approbation montre et ce dont la capacité porte
//!   l'empreinte : il ne peut pas y avoir d'écart entre les trois ;
//! - jamais un appel de service (`/api/services/…`), en `POST` rien d'autre que `/api/template` sous `/api/`, et l'app
//!   n'envoie chaque `POST` qu'une fois par rendu ;
//! - des en-têtes comme ceux du transport, sans `Content-Type` (l'hôte pose `application/json` avec un corps) ni ceux qui
//!   remplacent l'adresse derrière un relais (`X-Original-URL`).
//!
//! Limite que l'écran d'approbation doit dire : un `POST` peut agir sur le serveur, et une lecture part sans toucher.

use std::collections::BTreeMap;

use schemars::JsonSchema;
use serde::Serialize;
use serde_json::Value;

use crate::accesseurs::{chaine, objet, tableau};
use crate::adresse;
use crate::cible;
use crate::commande::{ENTIER_MAX_CORPS, MAX_NOEUDS_CORPS, PROFONDEUR_CORPS};
use crate::erreur::{CodeErreur, ErreurContrat, Resultat};
use crate::json;
use crate::manifeste::Transport;
use crate::reglage::{PREFIXE_JETON, Reglage, cle_valide, substituer_pour_analyse};
use crate::secret::{Secret, lire_entetes};
use crate::texte::{borne, extrait};

/// Lectures déclarées permises dans un manifeste.
pub const MAX_LECTURES: usize = 4;
/// Taille du corps, en octets de sa forme canonique.
pub const TAILLE_CORPS_LECTURE: usize = 8_192;

/// Le début de l'adresse RÉSERVÉE par laquelle un module demande une lecture déclarée : `http-get("lecture:etats", "")`.
///
/// Une adresse réservée, et non une fonction de plus dans le WIT : la boîte garde sa version `2.0.0`, aucun module compilé
/// n'est à refaire, et une app plus ancienne refuse la lecture proprement (ce n'est pas une adresse `http`) au lieu de
/// refuser le module. Elle ne peut se confondre avec rien : l'analyseur strict n'accepte que ce qui porte `://`.
pub const PREFIXE_LECTURE: &str = "lecture:";

/// L'identifiant de la lecture déclarée qu'une adresse demande ; `None` : une adresse ordinaire.
#[must_use]
pub fn id_demande(url: &str) -> Option<&str> {
    url.strip_prefix(PREFIXE_LECTURE)
}

/// Les débuts des gabarits du contrat, dans les deux langues : aucun n'a sa place dans un corps fixe. La table des clés
/// anglaises ne traduit PAS ce corps (il appartient au serveur), les deux écritures sont donc cherchées ici.
const GABARITS_INTERDITS: [&str; 6] = ["{reglage.", "{setting.", "{secret.", "{valeur.", "{value.", "{element."];

/// La méthode d'une lecture déclarée.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, JsonSchema)]
pub enum MethodeLecture {
    /// `GET`
    #[serde(rename = "GET")]
    Get,
    /// `POST`, avec un corps fixe.
    #[serde(rename = "POST")]
    Post,
}

impl MethodeLecture {
    /// L'écriture de la méthode dans le contrat.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            MethodeLecture::Get => "GET",
            MethodeLecture::Post => "POST",
        }
    }

    /// Retrouve une méthode depuis son écriture exacte (majuscules).
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<MethodeLecture> {
        match s {
            "GET" => Some(MethodeLecture::Get),
            "POST" => Some(MethodeLecture::Post),
            _ => None,
        }
    }
}

/// Une lecture déclarée : la requête entière, écrite d'avance.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct LectureDeclaree {
    /// Minuscules, chiffres et tiret bas, une lettre en tête, 32 au plus : c'est ce que le module demande.
    #[schemars(length(min = 1, max = 32), regex(pattern = r"^[a-z][a-z0-9_]*$"))]
    pub id: String,
    /// `GET` ou `POST`.
    pub methode: MethodeLecture,
    /// L'adresse, avec ses gabarits `{reglage.cle}` éventuels. Son site est l'un des `hotes` du transport, ou un réglage
    /// de type adresse.
    pub url: String,
    /// Le corps JSON (objet ou liste) d'un `POST` : FIXE, aucun gabarit, 8 Ko au plus.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub corps: Option<Value>,
    /// Les en-têtes de la requête (huit au plus), comme ceux d'un transport `http`.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub entetes: BTreeMap<String, String>,
}

impl LectureDeclaree {
    /// Les octets exacts du corps qui part (`None` : pas de corps).
    #[must_use]
    pub fn corps_envoye(&self) -> Option<String> {
        self.corps.as_ref().map(json::canonique)
    }

    /// Le SHA-256 du corps envoyé, en hexadécimal minuscule : un corps qui change est une capacité qui change.
    #[must_use]
    pub fn empreinte_du_corps(&self) -> Option<String> {
        self.corps.as_ref().map(json::empreinte)
    }
}

fn refus(detail: impl Into<String>) -> ErreurContrat {
    ErreurContrat::avec(CodeErreur::LectureInvalide, detail)
}

/// Lit le tableau `lectures` d'un manifeste de schéma 2 (absent = aucune lecture déclarée).
pub(crate) fn lire_lectures(
    brut: Option<&Value>,
    transport: &Transport,
    reglages: &[Reglage],
    secrets: &[Secret],
) -> Resultat<Vec<LectureDeclaree>> {
    let Some(brut) = brut else { return Ok(Vec::new()) };
    let Some(liste) = tableau(Some(brut)) else { return Err(refus("lectures")) };
    if liste.len() > MAX_LECTURES {
        return Err(ErreurContrat::avec(CodeErreur::LecturesTropNombreuses, liste.len().to_string()));
    }
    // Seul un module DEMANDE une lecture : sur un autre transport elle ne partirait jamais, et l'auteur la croirait active.
    let Transport::Wasm { hotes, .. } = transport else {
        return Err(refus("« lectures » n'a de sens qu'avec le transport wasm"));
    };
    let mut lectures: Vec<LectureDeclaree> = Vec::with_capacity(liste.len());
    for element in liste {
        let l = lire_lecture(element, hotes, reglages, secrets)?;
        if lectures.iter().any(|d| d.id == l.id) {
            return Err(refus(format!("id en double : {}", l.id)));
        }
        lectures.push(l);
    }
    Ok(lectures)
}

fn lire_lecture(
    element: &Value,
    hotes: &[String],
    reglages: &[Reglage],
    secrets: &[Secret],
) -> Resultat<LectureDeclaree> {
    let Some(o) = objet(Some(element)) else { return Err(refus("une lecture doit être un objet")) };
    let Some(id) = chaine(o.get("id")).filter(|i| cle_valide(i)) else {
        return Err(refus(format!("id : {}", chaine(o.get("id")).map(|c| extrait(c, 40)).unwrap_or_default())));
    };
    let Some(methode) = chaine(o.get("methode")).and_then(MethodeLecture::depuis_str) else {
        return Err(refus(format!("{id} : methode (GET ou POST)")));
    };

    let Some(url) = chaine(o.get("url")).filter(|u| u.chars().count() <= borne::URL) else {
        return Err(refus(format!("{id} : url")));
    };
    let analysable = substituer_pour_analyse(url, reglages)
        .map_err(|e| refus(format!("{id} : url : gabarit {}", e.detail.unwrap_or_default())))?;
    let Some(a) = adresse::analyser(&analysable) else {
        return Err(refus(format!("{id} : url : {}", extrait(url, 80))));
    };
    if a.schema != "http" && a.schema != "https" {
        return Err(refus(format!("{id} : url : schéma {}", a.schema)));
    }
    if cible::contient_une_remontee(&analysable) {
        return Err(refus(format!("{id} : url : « .. » : {}", extrait(url, 80))));
    }
    // Une lecture part toute seule, à chaque passage : appeler un service est le métier d'une commande.
    if let Some(raison) = cible::lecture_qui_agirait(&analysable, methode == MethodeLecture::Post) {
        return Err(refus(format!("{id} : url : {raison}")));
    }
    // Un site écrit en dur est un site déclaré du module, au port près ; un site-gabarit est celui que la personne choisit.
    if !site_choisi(url) {
        let ecriture = a.port.map_or_else(|| a.hote.clone(), |p| format!("{}:{p}", a.hote));
        if !hotes.contains(&ecriture) {
            return Err(refus(format!("{id} : url : le site « {} » n'est pas dans « hotes »", extrait(&ecriture, 60))));
        }
    }

    let corps = match (methode, o.get("corps")) {
        (_, None) => None,
        (MethodeLecture::Get, Some(_)) => return Err(refus(format!("{id} : corps : une lecture GET n'en a pas"))),
        (MethodeLecture::Post, Some(v)) => {
            verifier_corps(id, v)?;
            Some(v.clone())
        }
    };

    let entetes = lire_entetes(o.get("entetes"), reglages, secrets)
        .map_err(|e| ErreurContrat::avec(e.code, format!("{id} : {}", e.detail.unwrap_or_default())))?;
    if entetes.keys().any(|n| n.eq_ignore_ascii_case("content-type")) {
        return Err(ErreurContrat::avec(
            CodeErreur::EnteteInvalide,
            format!("{id} : « Content-Type » est posé par le Dashboard"),
        ));
    }
    if let Some(nom) = entetes.keys().find(|n| cible::ENTETES_DE_REECRITURE.iter().any(|r| n.eq_ignore_ascii_case(r))) {
        return Err(ErreurContrat::avec(
            CodeErreur::EnteteInvalide,
            format!("{id} : « {nom} » remplacerait l'adresse de la lecture"),
        ));
    }
    Ok(LectureDeclaree { id: id.to_owned(), methode, url: url.to_owned(), corps, entetes })
}

/// Le site de cette adresse (déjà jugée) est-il un réglage de type adresse ?
fn site_choisi(url: &str) -> bool {
    url.starts_with(PREFIXE_JETON) || url.split_once("://").is_some_and(|(_, site)| site.starts_with(PREFIXE_JETON))
}

fn verifier_corps(id: &str, corps: &Value) -> Resultat<()> {
    let mauvais = |raison: &str| refus(format!("{id} : corps : {raison}"));
    if !matches!(corps, Value::Object(_) | Value::Array(_)) {
        return Err(mauvais("un objet ou une liste"));
    }
    let mut noeuds = 0usize;
    parcourir(corps, 1, &mut noeuds, &mauvais)?;
    if json::canonique(corps).len() > TAILLE_CORPS_LECTURE {
        return Err(mauvais("8 Ko au plus"));
    }
    Ok(())
}

fn parcourir(
    v: &Value,
    profondeur: usize,
    noeuds: &mut usize,
    mauvais: &dyn Fn(&str) -> ErreurContrat,
) -> Resultat<()> {
    *noeuds += 1;
    if *noeuds > MAX_NOEUDS_CORPS {
        return Err(mauvais(&format!("{MAX_NOEUDS_CORPS} valeurs au plus")));
    }
    if matches!(v, Value::Array(_) | Value::Object(_)) && profondeur > PROFONDEUR_CORPS {
        return Err(mauvais(&format!("{PROFONDEUR_CORPS} niveaux au plus")));
    }
    let texte_fixe = |s: &str| match GABARITS_INTERDITS.iter().find(|g| s.contains(*g)) {
        Some(g) => Err(mauvais(&format!("le corps d'une lecture est fixe, il ne cite pas « {g}…}} »"))),
        None => Ok(()),
    };
    match v {
        Value::Null | Value::Bool(_) => Ok(()),
        // Un décimal ne s'écrit pas pareil dans les deux langages : la forme canonique n'en porte pas.
        Value::Number(n) => match n.as_i64() {
            Some(i) if (-ENTIER_MAX_CORPS..=ENTIER_MAX_CORPS).contains(&i) => Ok(()),
            _ => Err(mauvais("un nombre du corps est un entier de 15 chiffres au plus")),
        },
        Value::String(s) => texte_fixe(s),
        Value::Array(liste) => liste.iter().try_for_each(|e| parcourir(e, profondeur + 1, noeuds, mauvais)),
        Value::Object(champs) => champs.iter().try_for_each(|(nom, valeur)| {
            texte_fixe(nom)?;
            parcourir(valeur, profondeur + 1, noeuds, mauvais)
        }),
    }
}
