//! Les JETONS d'un plugin (contrat v2) : des secrets que la personne pose au trousseau, exemplaire par exemplaire, et
//! que le manifeste ne fait que NOMMER.
//!
//! Un plugin qui parle à un serveur protégé (un jeton Home Assistant, une clé d'API) ne reçoit JAMAIS la valeur : il
//! déclare un jeton (`secrets`), dit à quels sites il peut partir (`hotes`), et l'écrit dans un en-tête de sa
//! requête (`entetes` : `"Authorization": "Bearer {secret.jeton}"`). C'est l'hôte qui remplit l'en-tête, au moment
//! de la requête, et seulement si le site de la requête est l'un de ceux du jeton. La valeur n'est ni dans le
//! manifeste, ni dans `exemplaires.json`, ni sur l'entrée d'un plugin `exec`, ni dans son environnement, ni dans un
//! journal : elle vit au trousseau.
//!
//! Ce module juge la FORME (mêmes règles, mêmes codes et mêmes vecteurs d'or que l'hôte) :
//!
//! - quatre jetons au plus ; un nom (même alphabet qu'une clé de réglage) et un libellé ;
//! - les sites d'un jeton : une liste de sites exacts (`nas.local:8123`, jamais un motif `*.exemple.fr`, jamais un
//!   schéma ni un chemin), OU `adresse:<cle>` : le site que la personne choisit pour cet exemplaire (un réglage
//!   de type adresse). Le manifeste seul ne désigne jamais un serveur choisi par la personne ;
//! - huit en-têtes au plus, nom en caractères de jeton HTTP, jamais un en-tête que l'hôte pose lui-même ou qui
//!   change le sens de la requête (`Host`, `Cookie`, `Content-Length`, `Proxy-…`…) ;
//! - une valeur d'en-tête en ASCII imprimable, dont les seuls gabarits sont `{secret.nom}` (un jeton déclaré) et
//!   `{reglage.cle}` (un réglage déclaré qui n'est pas une adresse) ;
//! - un jeton peut s'obtenir par OAuth 2 (`oauth2`, V2 §2.4) : l'application mène l'autorisation, garde le jeton et son
//!   rafraîchissement au trousseau ; voir [`OAuth2`] pour ses règles.

use std::collections::BTreeMap;

use schemars::JsonSchema;
use serde::{Serialize, Serializer};
use serde_json::Value;

use crate::accesseurs::{chaine, objet, tableau};
use crate::adresse;
use crate::cible;
use crate::domaine::{Domaine, GABARIT_ELEMENT};
use crate::erreur::{CodeErreur, ErreurContrat, Resultat};
use crate::parametre::{PREFIXE_VALEUR, Parametre};
use crate::reglage::{Reglage, TypeReglage, cle_valide, lire_aide};
use crate::texte::{self, borne, extrait};

/// Jetons permis dans un manifeste.
pub const MAX_SECRETS: usize = 4;
/// Sites permis pour un jeton.
pub const MAX_HOTES_SECRET: usize = 4;
/// En-têtes permis dans un transport `http`.
pub const MAX_ENTETES: usize = 8;
/// Longueur du nom d'un en-tête.
pub const BORNE_NOM_ENTETE: usize = 64;
/// Longueur du modèle d'une valeur d'en-tête (gabarits compris), en caractères.
pub const BORNE_VALEUR_ENTETE: usize = 512;
/// Le gabarit d'un jeton dans une valeur d'en-tête : `{secret.nom}`.
pub const PREFIXE_SECRET: &str = "{secret.";
/// L'écriture des sites d'un jeton qui désigne un réglage de type adresse : `adresse:serveur`.
pub const PREFIXE_ADRESSE: &str = "adresse:";

/// Les en-têtes que l'hôte pose lui-même ou qui changeraient le sens de la requête : un plugin ne les écrit pas.
const ENTETES_REFUSES: [&str; 14] = [
    "host",
    "content-length",
    "content-encoding",
    "transfer-encoding",
    "connection",
    "keep-alive",
    "upgrade",
    "te",
    "trailer",
    "expect",
    "cookie",
    "set-cookie",
    "user-agent",
    "accept-encoding",
];
/// Les familles d'en-têtes refusées par leur début (`Proxy-Authorization`, `Sec-Fetch-Mode`…).
const PREFIXES_ENTETES_REFUSES: [&str; 2] = ["proxy-", "sec-"];

/// Les sites auxquels un jeton peut être envoyé.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum HotesSecret {
    /// Des sites exacts, écrits dans le manifeste (`nas.local:8123`), normalisés.
    Liste(Vec<String>),
    /// Le site que la personne choisit pour l'exemplaire : la clé d'un réglage de type adresse.
    Adresse(String),
}

impl Serialize for HotesSecret {
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        match self {
            HotesSecret::Liste(l) => l.serialize(s),
            HotesSecret::Adresse(cle) => s.serialize_str(&format!("{PREFIXE_ADRESSE}{cle}")),
        }
    }
}

/// La forme publiée des sites d'un jeton : une liste de sites, ou `adresse:<cle>`.
#[derive(JsonSchema)]
#[serde(untagged)]
#[allow(dead_code, reason = "type de schéma seulement : il décrit la forme que `HotesSecret` sérialise à la main")]
enum SchemaHotesSecret {
    /// Un à quatre sites exacts, avec leur port éventuel.
    Liste(Vec<String>),
    /// Le site choisi par la personne : `adresse:` suivi de la clé d'un réglage de type adresse.
    Adresse(#[schemars(regex(pattern = r"^adresse:[a-z][a-z0-9_]*$"))] String),
}

/// Un jeton déclaré : un nom, un libellé pour le formulaire, et les sites où il peut partir.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct Secret {
    /// Minuscules, chiffres et tiret bas, une lettre en tête, 32 au plus : c'est le nom que l'en-tête écrit
    /// (`{secret.jeton}`).
    #[schemars(length(min = 1, max = 32), regex(pattern = r"^[a-z][a-z0-9_]*$"))]
    pub nom: String,
    /// Le libellé du champ du formulaire (32 caractères au plus).
    pub libelle: String,
    /// Où le jeton peut partir.
    #[schemars(with = "SchemaHotesSecret")]
    pub hotes: HotesSecret,
    /// Le jeton s'obtient par une autorisation OAuth 2 que l'APPLICATION mène (PKCE, V2 §2.4) au lieu d'être collé dans
    /// un champ. Le plugin ne voit ni le jeton ni son rafraîchissement : il le cite comme les autres (`{secret.nom}`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub oauth2: Option<OAuth2>,
    /// Une phrase montrée sous le champ : où trouver ce jeton. Texte nu, une ligne, 200 caractères au plus.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub aide: Option<String>,
}

/// Une autorisation OAuth 2 déclarée (V2 §2.4). PKCE est obligatoire et il n'y a pas de secret client : l'identifiant
/// d'application est public, comme celui de toute application installée (RFC 8252).
///
/// Règles, les mêmes côté hôte (`SecretPlugin.swift`, vecteurs `manifestes-v2.json`) :
/// - les deux adresses en `https`, lues par l'analyseur strict, sans fragment, dans l'alphabet de RFC 3986 (un « % » suivi
///   de deux chiffres hexadécimaux) : une adresse que le système lirait autrement que l'analyseur est refusée ;
/// - l'adresse d'autorisation ne pose aucun des paramètres que l'application écrit elle-même (`redirect_uri`, `scope`,
///   `state`, `code_challenge`…), ni un nom de paramètre encodé (« %73cope ») ;
/// - seize portées au plus (RFC 6749 §3.3), doublons retirés, ordre d'écriture gardé ;
/// - un identifiant d'application de 1 à 200 caractères visibles, sans espace ;
/// - les sites du jeton sont une LISTE écrite dans le manifeste, jamais `adresse:` : le jeton d'un fournisseur ne part
///   pas vers un serveur choisi après l'approbation.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct OAuth2 {
    /// La page d'autorisation du fournisseur, que le navigateur ouvre (https).
    #[schemars(length(min = 9, max = 2048))]
    pub autorisation: String,
    /// L'adresse où l'application échange le code et rafraîchit le jeton (https).
    #[schemars(length(min = 9, max = 2048))]
    pub jeton: String,
    /// Les portées demandées (seize au plus).
    #[schemars(length(max = 16))]
    pub portees: Vec<String>,
    /// L'identifiant de l'application inscrite chez le fournisseur.
    #[schemars(length(min = 1, max = 200))]
    pub client_id: String,
}

/// Portées permises dans une autorisation.
pub const MAX_PORTEES: usize = 16;
/// Longueur d'une portée, en octets.
pub const BORNE_PORTEE: usize = 100;
/// Longueur d'un identifiant d'application, en octets.
pub const BORNE_CLIENT_ID: usize = 200;
/// Les paramètres que l'application pose elle-même sur l'adresse d'autorisation.
const PARAMETRES_RESERVES: [&str; 7] =
    ["response_type", "client_id", "redirect_uri", "scope", "state", "code_challenge", "code_challenge_method"];

/// RFC 3986 sans le fragment : non réservés, sous-délimiteurs, « : / ? @ » et « % ».
fn caractere_d_adresse_oauth(c: char) -> bool {
    c.is_ascii_alphanumeric()
        || matches!(c, '-' | '.' | '_' | '~' | '!' | '$' | '&' | '\'' | '(' | ')' | '*' | '+' | ',' | ';' | '=')
        || matches!(c, ':' | '/' | '?' | '@' | '%')
}

/// Une adresse d'OAuth 2 : `https`, analyseur strict, alphabet de RFC 3986, chaque « % » suivi de deux chiffres
/// hexadécimaux, jamais « .. ». `autorisation` : aucun paramètre réservé ni nom de paramètre encodé.
fn adresse_oauth_valide(brut: &str, autorisation: bool) -> bool {
    if !brut.chars().all(caractere_d_adresse_oauth) {
        return false;
    }
    let octets = brut.as_bytes();
    for (i, &o) in octets.iter().enumerate() {
        if o == b'%' {
            let deux = octets.get(i + 1..i + 3);
            if !deux.is_some_and(|d| d.iter().all(u8::is_ascii_hexdigit)) {
                return false;
            }
        }
    }
    if !adresse::analyser(brut).is_some_and(|a| a.schema == "https") || cible::contient_une_remontee(brut) {
        return false;
    }
    if autorisation && let Some((_, requete)) = brut.split_once('?') {
        for morceau in requete.split('&') {
            let nom = morceau.split_once('=').map_or(morceau, |(n, _)| n);
            if nom.contains('%') || PARAMETRES_RESERVES.contains(&adresse::minuscules_ascii(nom).as_str()) {
                return false;
            }
        }
    }
    true
}

/// RFC 6749 §3.3 : `scope-token = 1*( %x21 / %x23-5B / %x5D-7E )`.
fn portee_valide(s: &str) -> bool {
    (1..=BORNE_PORTEE).contains(&s.len())
        && s.bytes().all(|o| o == 0x21 || (0x23..=0x5B).contains(&o) || (0x5D..=0x7E).contains(&o))
}

/// RFC 6749 §A.1, sans l'espace qu'aucun fournisseur n'emploie.
fn client_id_valide(s: &str) -> bool {
    (1..=BORNE_CLIENT_ID).contains(&s.len()) && s.bytes().all(|o| o > 0x20 && o < 0x7F)
}

fn lire_oauth2(brut: &Value, nom: &str) -> Resultat<OAuth2> {
    let Some(o) = objet(Some(brut)) else { return Err(refus(format!("{nom} : oauth2"))) };
    let adresse = |cle: &str| match chaine(o.get(cle)) {
        Some(a) if adresse_oauth_valide(a, cle == "autorisation") => Ok(a.to_owned()),
        _ => Err(refus(format!("{nom} : oauth2.{cle}"))),
    };
    let autorisation = adresse("autorisation")?;
    let jeton = adresse("jeton")?;
    let mut portees: Vec<String> = Vec::new();
    if let Some(brutes) = o.get("portees") {
        let Some(liste) = tableau(Some(brutes)).filter(|l| l.len() <= MAX_PORTEES) else {
            return Err(refus(format!("{nom} : oauth2.portees")));
        };
        for p in liste {
            let Some(p) = chaine(Some(p)).filter(|p| portee_valide(p)) else {
                return Err(refus(format!("{nom} : oauth2.portees")));
            };
            if !portees.iter().any(|d| d == p) {
                portees.push(p.to_owned());
            }
        }
    }
    let Some(client_id) = chaine(o.get("client_id")).filter(|c| client_id_valide(c)) else {
        return Err(refus(format!("{nom} : oauth2.client_id")));
    };
    Ok(OAuth2 { autorisation, jeton, portees, client_id: client_id.to_owned() })
}

fn refus(detail: impl Into<String>) -> ErreurContrat {
    ErreurContrat::avec(CodeErreur::SecretInvalide, detail)
}

fn refus_entete(detail: impl Into<String>) -> ErreurContrat {
    ErreurContrat::avec(CodeErreur::EnteteInvalide, detail)
}

/// Lit le tableau `secrets` d'un manifeste de schéma 2 (absent = aucun jeton).
pub(crate) fn lire_secrets(brut: Option<&Value>, reglages: &[Reglage]) -> Resultat<Vec<Secret>> {
    let Some(brut) = brut else { return Ok(Vec::new()) };
    let Some(liste) = tableau(Some(brut)) else { return Err(refus("secrets")) };
    if liste.len() > MAX_SECRETS {
        return Err(ErreurContrat::avec(CodeErreur::SecretsTropNombreux, liste.len().to_string()));
    }
    let mut secrets: Vec<Secret> = Vec::with_capacity(liste.len());
    for element in liste {
        let s = lire_secret(element, reglages)?;
        if secrets.iter().any(|d| d.nom == s.nom) {
            return Err(refus(format!("nom en double : {}", s.nom)));
        }
        secrets.push(s);
    }
    Ok(secrets)
}

fn lire_secret(element: &Value, reglages: &[Reglage]) -> Resultat<Secret> {
    let Some(o) = objet(Some(element)) else { return Err(refus("un jeton doit être un objet")) };
    let Some(nom) = chaine(o.get("nom")).filter(|n| cle_valide(n)) else {
        return Err(refus(format!("nom : {}", chaine(o.get("nom")).map(|c| extrait(c, 40)).unwrap_or_default())));
    };
    let libelle = texte::assainir_ligne(chaine(o.get("libelle")).unwrap_or(""), borne::LIBELLE);
    if libelle.is_empty() {
        return Err(refus(format!("{nom} : libelle")));
    }
    let hotes = match o.get("hotes") {
        Some(Value::String(s)) => {
            let Some(cle) = s.strip_prefix(PREFIXE_ADRESSE) else {
                return Err(refus(format!("{nom} : hotes")));
            };
            // Le site est celui que la personne choisit : le réglage doit exister et être une adresse.
            let est_une_adresse = reglages.iter().any(|r| r.cle == cle && r.type_ == TypeReglage::Adresse);
            if !est_une_adresse {
                return Err(refus(format!(
                    "{nom} : hotes : « {} » n'est pas un réglage de type adresse",
                    extrait(cle, 40)
                )));
            }
            HotesSecret::Adresse(cle.to_owned())
        }
        Some(Value::Array(liste)) => {
            if !(1..=MAX_HOTES_SECRET).contains(&liste.len()) {
                return Err(refus(format!("{nom} : hotes")));
            }
            let mut hotes: Vec<String> = Vec::with_capacity(liste.len());
            for h in liste {
                let Some((site, port)) = chaine(Some(h)).and_then(adresse::normaliser_site) else {
                    return Err(refus(format!(
                        "{nom} : site « {} »",
                        chaine(Some(h)).map(|c| extrait(c, 60)).unwrap_or_default()
                    )));
                };
                let ecriture = port.map_or_else(|| site.clone(), |p| format!("{site}:{p}"));
                if !hotes.contains(&ecriture) {
                    hotes.push(ecriture);
                }
            }
            HotesSecret::Liste(hotes)
        }
        _ => return Err(refus(format!("{nom} : hotes"))),
    };
    let oauth2 = match o.get("oauth2") {
        None => None,
        Some(brut) => {
            // Le jeton d'un fournisseur ne part que vers des sites que le manifeste approuvé écrit.
            if matches!(hotes, HotesSecret::Adresse(_)) {
                return Err(refus(format!("{nom} : oauth2 demande des sites écrits dans le manifeste")));
            }
            Some(lire_oauth2(brut, nom)?)
        }
    };
    let aide = lire_aide(o.get("aide")).ok_or_else(|| refus(format!("{nom} : aide")))?;
    Ok(Secret { nom: nom.to_owned(), libelle, hotes, oauth2, aide })
}

// MARK: - Les en-têtes

/// Caractère permis dans un nom d'en-tête HTTP (RFC 9110, « token »).
fn est_caractere_de_jeton(c: char) -> bool {
    c.is_ascii_alphanumeric()
        || matches!(c, '!' | '#' | '$' | '%' | '&' | '\'' | '*' | '+' | '-' | '.' | '^' | '_' | '`' | '|' | '~')
}

/// Ce nom d'en-tête est-il permis à un plugin ?
#[must_use]
pub fn nom_entete_permis(nom: &str) -> bool {
    let n = nom.chars().count();
    if !(1..=BORNE_NOM_ENTETE).contains(&n) || !nom.chars().all(est_caractere_de_jeton) {
        return false;
    }
    let bas = nom.to_ascii_lowercase();
    !ENTETES_REFUSES.contains(&bas.as_str()) && !PREFIXES_ENTETES_REFUSES.iter().any(|p| bas.starts_with(p))
}

/// Lit `entetes` d'un transport `http` de schéma 2 : un objet nom → modèle de valeur (absent = aucun).
pub(crate) fn lire_entetes(
    brut: Option<&Value>,
    reglages: &[Reglage],
    secrets: &[Secret],
) -> Resultat<BTreeMap<String, String>> {
    let Some(brut) = brut else { return Ok(BTreeMap::new()) };
    let Some(o) = objet(Some(brut)) else { return Err(refus_entete("entetes doit être un objet")) };
    if o.len() > MAX_ENTETES {
        return Err(refus_entete(format!("{} en-têtes ({MAX_ENTETES} au plus)", o.len())));
    }
    let mut entetes: BTreeMap<String, String> = BTreeMap::new();
    for (nom, valeur) in o {
        if !nom_entete_permis(nom) {
            return Err(refus_entete(format!("nom : {}", extrait(nom, 40))));
        }
        if entetes.keys().any(|d| d.eq_ignore_ascii_case(nom)) {
            return Err(refus_entete(format!("en double : {}", extrait(nom, 40))));
        }
        let Some(modele) = chaine(Some(valeur)) else {
            return Err(refus_entete(format!("{} : la valeur doit être un texte", extrait(nom, 40))));
        };
        verifier_modele(nom, modele, reglages, secrets)?;
        entetes.insert(nom.clone(), modele.to_owned());
    }
    Ok(entetes)
}

/// Une valeur d'en-tête : de 1 à 512 caractères d'ASCII imprimable ; les seules accolades sont des gabarits
/// `{secret.nom}` (un jeton déclaré) ou `{reglage.cle}` (un réglage déclaré, qui n'est pas une adresse).
fn verifier_modele(nom: &str, modele: &str, reglages: &[Reglage], secrets: &[Secret]) -> Resultat<()> {
    let mauvais = |raison: &str| refus_entete(format!("{} : {raison}", extrait(nom, 40)));
    let n = modele.chars().count();
    if !(1..=BORNE_VALEUR_ENTETE).contains(&n) {
        return Err(mauvais("valeur de 1 à 512 caractères"));
    }
    if !modele.chars().all(|c| (' '..='~').contains(&c)) {
        return Err(mauvais("la valeur ne porte que de l'ASCII imprimable"));
    }
    verifier_gabarits(modele, reglages, Some(secrets), None, None, "un en-tête", &mauvais)
}

/// Les gabarits d'un texte : une valeur d'en-tête, ou une chaîne du corps d'une commande (un seul parcours pour les
/// deux, jamais deux lectures qui s'écartent). Les seules accolades permises sont `{reglage.cle}` (un réglage déclaré
/// qui n'est pas une adresse), SI `secrets` est donné `{secret.nom}` (un jeton déclaré) et SI `valeurs` est donné
/// `{valeur.nom}` (un paramètre déclaré de la commande, V1.7) : un jeton ne se cite que dans un en-tête, une valeur
/// que dans le corps. `domaines` est donné pour le corps d'une commande : `{element.entite}` n'y est permis que si la
/// commande en déclare, et seulement comme TOUT le texte (« {element.entite}_2 » désignerait une autre entité que celle
/// que la personne touche). `lieu` ne sert qu'à la phrase (« un en-tête », « le corps »).
pub(crate) fn verifier_gabarits(
    texte: &str,
    reglages: &[Reglage],
    secrets: Option<&[Secret]>,
    valeurs: Option<&BTreeMap<String, Parametre>>,
    domaines: Option<&[Domaine]>,
    lieu: &str,
    mauvais: &dyn Fn(&str) -> ErreurContrat,
) -> Resultat<()> {
    // Dans l'ordre du texte : la première faute rencontrée est celle qu'on dit, qu'elle soit de forme ou de sens.
    for morceau in morceaux(texte) {
        match morceau {
            Err(FauteGabarit::FermanteSeule) => return Err(mauvais("accolade fermante seule")),
            Err(FauteGabarit::NonFerme) => return Err(mauvais("gabarit non fermé")),
            Err(FauteGabarit::Inconnu(jeton)) => {
                return Err(mauvais(&format!("gabarit inconnu : {}", extrait(jeton, 40))));
            }
            Ok(Morceau::Texte(_)) => {}
            Ok(Morceau::Secret(cle)) => {
                let Some(secrets) = secrets else {
                    return Err(mauvais(&format!("un jeton ne se cite que dans un en-tête, jamais dans {lieu}")));
                };
                if !secrets.iter().any(|s| s.nom == cle) {
                    return Err(mauvais(&format!("« {} » n'est pas un jeton déclaré", extrait(cle, 40))));
                }
            }
            Ok(Morceau::Valeur(cle)) => {
                let Some(valeurs) = valeurs else {
                    return Err(mauvais(&format!(
                        "une valeur ne se cite que dans le corps d'une commande, jamais dans {lieu}"
                    )));
                };
                if !valeurs.contains_key(cle) {
                    return Err(mauvais(&format!("« {} » n'est pas un paramètre déclaré", extrait(cle, 40))));
                }
            }
            Ok(Morceau::Element) => {
                let Some(domaines) = domaines else {
                    return Err(mauvais(&format!(
                        "l'élément touché ne se cite que dans le corps d'une commande, jamais dans {lieu}"
                    )));
                };
                if domaines.is_empty() {
                    return Err(mauvais("« {element.entite} » demande que la commande déclare « domaines »"));
                }
                if texte != GABARIT_ELEMENT {
                    return Err(mauvais("« {element.entite} » est tout le texte, rien devant ni derrière"));
                }
            }
            Ok(Morceau::Reglage(cle)) => match reglages.iter().find(|r| r.cle == cle) {
                None => return Err(mauvais(&format!("« {} » n'est pas un réglage déclaré", extrait(cle, 40)))),
                Some(r) if r.type_ == TypeReglage::Adresse => {
                    return Err(mauvais(&format!("une adresse ne se cite pas dans {lieu}")));
                }
                Some(_) => {}
            },
        }
    }
    Ok(())
}

/// Un morceau d'un texte à gabarits : du texte tel quel, ou un gabarit `{secret.nom}`, `{reglage.cle}`,
/// `{valeur.nom}` (la clé seule, sans son préfixe ni ses accolades).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Morceau<'a> {
    /// Du texte, recopié tel quel.
    Texte(&'a str),
    /// `{secret.nom}` : un jeton du trousseau.
    Secret(&'a str),
    /// `{reglage.cle}` : la valeur d'un réglage de l'exemplaire.
    Reglage(&'a str),
    /// `{valeur.nom}` : la valeur d'un paramètre de commande.
    Valeur(&'a str),
    /// `{element.entite}` : l'entité de l'élément que la personne touche.
    Element,
}

/// Pourquoi un texte à gabarits ne se découpe pas.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FauteGabarit<'a> {
    /// Une `}` sans `{` avant elle.
    FermanteSeule,
    /// Une `{` jamais refermée.
    NonFerme,
    /// Un gabarit d'un genre inconnu ; le gabarit entier, accolades comprises.
    Inconnu(&'a str),
}

/// Découpe un texte à gabarits, dans l'ordre. UN seul découpage pour tout ce qui lit un gabarit : le contrat qui juge
/// un manifeste (`verifier_gabarits`) et le kit qui forme un en-tête comme l'app (`dashboard-plugin run`). Après une
/// faute, le découpage s'arrête.
#[must_use]
pub fn morceaux(texte: &str) -> Morceaux<'_> {
    Morceaux { reste: texte }
}

/// L'itérateur de [`morceaux`].
#[derive(Debug, Clone)]
pub struct Morceaux<'a> {
    reste: &'a str,
}

/// La clé d'un gabarit `jeton` s'il commence par `prefixe` (`{secret.`) et finit par `}`.
fn cle_de<'a>(jeton: &'a str, prefixe: &str) -> Option<&'a str> {
    jeton.strip_prefix(prefixe).and_then(|r| r.strip_suffix('}'))
}

impl<'a> Iterator for Morceaux<'a> {
    type Item = Result<Morceau<'a>, FauteGabarit<'a>>;

    fn next(&mut self) -> Option<Self::Item> {
        if self.reste.is_empty() {
            return None;
        }
        let Some(i) = self.reste.find(['{', '}']) else {
            let texte = self.reste;
            self.reste = "";
            return Some(Ok(Morceau::Texte(texte)));
        };
        if i > 0 {
            let texte = self.reste.get(..i).unwrap_or("");
            self.reste = self.reste.get(i..).unwrap_or("");
            return Some(Ok(Morceau::Texte(texte)));
        }
        let apres = self.reste;
        // Une faute arrête tout : le reste n'est plus lu.
        self.reste = "";
        if apres.starts_with('}') {
            return Some(Err(FauteGabarit::FermanteSeule));
        }
        let Some(fin) = apres.find('}') else { return Some(Err(FauteGabarit::NonFerme)) };
        let jeton = apres.get(..=fin).unwrap_or("");
        let morceau = if let Some(cle) = cle_de(jeton, PREFIXE_SECRET) {
            Morceau::Secret(cle)
        } else if let Some(cle) = cle_de(jeton, PREFIXE_VALEUR) {
            Morceau::Valeur(cle)
        } else if let Some(cle) = cle_de(jeton, crate::reglage::PREFIXE_JETON) {
            Morceau::Reglage(cle)
        } else if jeton == GABARIT_ELEMENT {
            Morceau::Element
        } else {
            return Some(Err(FauteGabarit::Inconnu(jeton)));
        };
        self.reste = apres.get(fin + 1..).unwrap_or("");
        Some(Ok(morceau))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn decoupe(texte: &str) -> Vec<Result<Morceau<'_>, FauteGabarit<'_>>> {
        morceaux(texte).collect()
    }

    #[test]
    fn un_texte_se_decoupe_dans_l_ordre() {
        assert_eq!(
            decoupe("Bearer {secret.jeton}; lang={reglage.langue}{valeur.niveau}!"),
            [
                Ok(Morceau::Texte("Bearer ")),
                Ok(Morceau::Secret("jeton")),
                Ok(Morceau::Texte("; lang=")),
                Ok(Morceau::Reglage("langue")),
                Ok(Morceau::Valeur("niveau")),
                Ok(Morceau::Texte("!")),
            ]
        );
        assert_eq!(decoupe("tel quel"), [Ok(Morceau::Texte("tel quel"))]);
        assert!(decoupe("").is_empty());
    }

    #[test]
    fn une_faute_arrete_le_decoupage() {
        assert_eq!(decoupe("a}{secret.x}"), [Ok(Morceau::Texte("a")), Err(FauteGabarit::FermanteSeule)]);
        assert_eq!(decoupe("{secret.x"), [Err(FauteGabarit::NonFerme)]);
        assert_eq!(decoupe("x{autre.y}{secret.z}"), [Ok(Morceau::Texte("x")), Err(FauteGabarit::Inconnu("{autre.y}"))]);
        // Une accolade ouvrante dans un gabarit n'en ouvre pas un second : la clé « {x » sera refusée par le sens.
        assert_eq!(decoupe("{secret.{x}"), [Ok(Morceau::Secret("{x"))]);
    }

    #[test]
    fn le_jugement_dit_la_premiere_faute_du_texte() {
        let mauvais = |raison: &str| refus_entete(raison);
        let detail = |texte: &str| match verifier_gabarits(texte, &[], None, None, None, "le corps", &mauvais) {
            Err(e) => e.detail.unwrap_or_default(),
            Ok(()) => unreachable!("« {texte} » devait être refusé"),
        };
        // La faute de sens vient avant la faute de forme : c'est elle qui est dite.
        assert!(detail("{secret.x} }").contains("un jeton ne se cite que dans un en-tête"));
        assert!(detail("} {secret.x}").contains("accolade fermante seule"));
    }
}
