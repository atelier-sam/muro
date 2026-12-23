//! L'ABONNEMENT d'un plugin (contrat v2, V1.7 bis) : le temps réel de la page Maison. Même contrat que
//! `AbonnementPlugin.swift` côté hôte : mêmes vecteurs d'or (`manifestes-v2.json`), mêmes codes.
//!
//! Un plugin qui parle à un Home Assistant peut demander au Dashboard d'ÉCOUTER ce serveur plutôt que de le relire :
//!
//! ```json
//! "abonnement": {"type": "homeassistant", "hote": "adresse:serveur", "secret": "jeton", "securise": false,
//!                "attributs": ["brightness", "rgb_color"]}
//! ```
//!
//! Trois règles de sûreté vivent ici, parce que l'hôte et ce SDK doivent les lire pareil :
//!
//! - la connexion est ouverte PAR L'HÔTE, jamais par le plugin : le plugin ne reçoit ni jeton ni socket, seulement des
//!   évènements (ce qui a changé) sur son entrée ;
//! - le jeton est CITÉ par son nom (un jeton déclaré dans `secrets`), et il ne part que vers un site de ce jeton : le
//!   manifeste est refusé à la lecture si le site de l'abonnement n'est pas l'un de ceux que le jeton nomme ;
//! - le site est écrit dans le manifeste (un site exact) ou choisi par la personne pour l'exemplaire
//!   (`adresse:<cle>`, un réglage de type adresse) : jamais un motif, jamais un schéma ni un chemin.
//!
//! `attributs` est la liste FERMÉE des attributs d'entité que le plugin lit (douze au plus) : l'hôte ne garde, dans le
//! miroir qu'il lui tend, que l'état et ces attributs, ce qui borne la mémoire et l'entrée du plugin (8 Ko).

use schemars::JsonSchema;
use serde::{Serialize, Serializer};
use serde_json::Value;

use crate::accesseurs::{chaine, objet, tableau};
use crate::adresse;
use crate::erreur::{CodeErreur, ErreurContrat, Resultat};
use crate::reglage::{Reglage, TypeReglage, cle_valide};
use crate::secret::{HotesSecret, PREFIXE_ADRESSE, Secret};
use crate::texte::extrait;

/// Le seul type connu : le protocole WebSocket de Home Assistant (`subscribe_entities`).
pub const TYPE_HOME_ASSISTANT: &str = "homeassistant";
/// Attributs d'entité que le plugin peut demander.
pub const MAX_ATTRIBUTS: usize = 12;

/// Le site d'un abonnement : exact, écrit dans le manifeste, ou le réglage de type adresse que la personne a rempli.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum HoteAbonnement {
    /// Un site exact (`nas.local:8123`), normalisé.
    Site(String),
    /// La clé d'un réglage de type adresse.
    Adresse(String),
}

impl HoteAbonnement {
    /// L'écriture du contrat : le site, ou `adresse:<cle>`.
    #[must_use]
    pub fn ecriture(&self) -> String {
        match self {
            HoteAbonnement::Site(s) => s.clone(),
            HoteAbonnement::Adresse(cle) => format!("{PREFIXE_ADRESSE}{cle}"),
        }
    }
}

impl Serialize for HoteAbonnement {
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        s.serialize_str(&self.ecriture())
    }
}

/// Le temps réel d'un plugin : un serveur que l'hôte écoute, avec un jeton cité par son nom.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct Abonnement {
    /// Le seul type connu : `homeassistant`.
    #[serde(rename = "type")]
    #[schemars(rename = "type")]
    pub type_: String,
    /// Le site : un site exact (`nas.local:8123`) ou `adresse:<cle>` (le réglage de type adresse de l'exemplaire).
    #[schemars(with = "String")]
    pub hote: HoteAbonnement,
    /// Le nom d'un jeton déclaré dans `secrets` du même manifeste, dont les sites incluent `hote`.
    #[schemars(length(min = 1, max = 32), regex(pattern = r"^[a-z][a-z0-9_]*$"))]
    pub secret: String,
    /// `wss` plutôt que `ws` (le serveur est en HTTPS).
    pub securise: bool,
    /// Les attributs d'entité que le plugin lit (douze au plus) : l'hôte ne garde que l'état et ceux-là.
    #[schemars(length(max = 12))]
    pub attributs: Vec<String>,
}

fn refus(detail: impl Into<String>) -> ErreurContrat {
    ErreurContrat::avec(CodeErreur::AbonnementInvalide, detail)
}

/// Lit `abonnement` d'un manifeste de schéma 2 (absent ou `null` = aucun abonnement).
pub(crate) fn lire_abonnement(
    brut: Option<&Value>,
    reglages: &[Reglage],
    secrets: &[Secret],
) -> Resultat<Option<Abonnement>> {
    let brut = match brut {
        None | Some(Value::Null) => return Ok(None),
        Some(v) => v,
    };
    let Some(o) = objet(Some(brut)) else { return Err(refus("abonnement")) };

    let Some(type_) = chaine(o.get("type")).filter(|t| *t == TYPE_HOME_ASSISTANT) else {
        return Err(refus(format!("type : {}", chaine(o.get("type")).map(|c| extrait(c, 40)).unwrap_or_default())));
    };
    let Some(secret) = chaine(o.get("secret")).and_then(|n| secrets.iter().find(|s| s.nom == n)) else {
        return Err(refus(format!(
            "secret : « {} » n'est pas un jeton déclaré",
            chaine(o.get("secret")).map(|c| extrait(c, 40)).unwrap_or_default()
        )));
    };

    let Some(hote_brut) = chaine(o.get("hote")) else { return Err(refus("hote")) };
    let hote = if let Some(cle) = hote_brut.strip_prefix(PREFIXE_ADRESSE) {
        if !reglages.iter().any(|r| r.cle == cle && r.type_ == TypeReglage::Adresse) {
            return Err(refus(format!("hote : « {} » n'est pas un réglage de type adresse", extrait(cle, 40))));
        }
        // Le jeton ne part que là où il peut : le même réglage d'adresse que celui qui l'autorise.
        if secret.hotes != HotesSecret::Adresse(cle.to_owned()) {
            return Err(refus(format!(
                "hote : le jeton « {} » n'est pas autorisé pour le réglage « {cle} »",
                secret.nom
            )));
        }
        HoteAbonnement::Adresse(cle.to_owned())
    } else {
        let Some((site, port)) = adresse::normaliser_site(hote_brut) else {
            return Err(refus(format!("hote : « {} »", extrait(hote_brut, 60))));
        };
        let ecriture = port.map_or_else(|| site.clone(), |p| format!("{site}:{p}"));
        let autorise = matches!(&secret.hotes, HotesSecret::Liste(l) if l.contains(&ecriture));
        if !autorise {
            return Err(refus(format!("hote : le jeton « {} » n'est pas autorisé pour « {ecriture} »", secret.nom)));
        }
        HoteAbonnement::Site(ecriture)
    };

    let securise = match o.get("securise") {
        None | Some(Value::Null) => false,
        Some(v) => v.as_bool().ok_or_else(|| refus("securise"))?,
    };

    let mut attributs: Vec<String> = Vec::new();
    match o.get("attributs") {
        None | Some(Value::Null) => {}
        Some(v) => {
            let Some(l) = tableau(Some(v)).filter(|l| l.len() <= MAX_ATTRIBUTS) else {
                return Err(refus("attributs"));
            };
            for x in l {
                let Some(a) = chaine(Some(x)).filter(|a| cle_valide(a) && !attributs.iter().any(|d| d == a)) else {
                    return Err(refus(format!(
                        "attributs : « {} »",
                        chaine(Some(x)).map(|c| extrait(c, 40)).unwrap_or_default()
                    )));
                };
                attributs.push(a.to_owned());
            }
        }
    }
    Ok(Some(Abonnement { type_: type_.to_owned(), hote, secret: secret.nom.clone(), securise, attributs }))
}
