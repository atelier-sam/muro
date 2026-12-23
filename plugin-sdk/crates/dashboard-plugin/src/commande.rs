//! Les COMMANDES déclarées d'un plugin (contrat v2) : ce qu'un plugin peut FAIRE faire au Dashboard, sur le toucher
//! de la personne, vers un serveur qu'elle connaît (allumer une lampe, relancer un service).
//!
//! Un plugin lit ; il n'agit jamais de lui-même. Une commande est une requête `POST` ou `PUT` que le MANIFESTE écrit
//! d'avance (c'est ce que la personne approuve) et que la réponse du plugin ne peut que CITER, par son identifiant
//! (`{"type": "commande", "id": "basculer"}`) : jamais une adresse, un corps ou un en-tête venu de la réponse. L'hôte
//! l'exécute quand la personne touche le bouton, une fois, sans jamais la relancer de lui-même.
//!
//! Ce module juge la FORME (mêmes règles, mêmes codes et mêmes vecteurs d'or que l'hôte) :
//!
//! - huit commandes au plus ; un identifiant (même alphabet qu'une clé de réglage, unique), un libellé de bouton
//!   (24 caractères), une méthode `POST` ou `PUT` ;
//! - une adresse jugée comme celle d'un transport `http` : gabarits `{reglage.cle}` dans le chemin et la requête
//!   (valeur encodée) ou comme TOUT le site (un réglage de type adresse, choisi par la personne) ;
//! - un corps JSON facultatif, objet ou liste, dont les chaînes peuvent citer `{reglage.cle}` : 64 valeurs au plus,
//!   4 niveaux, des entiers seulement (une valeur réglée se cite par gabarit) ;
//! - des en-têtes comme ceux du transport (un jeton s'y cite : `Authorization: Bearer {secret.nom}`), sans
//!   `Content-Type` : l'hôte pose `application/json` quand il y a un corps ;
//! - (V1.7) UN paramètre au plus, `parametres: {nom: {type, min, max, pas}}`, que le corps cite par `{valeur.nom}` : la
//!   valeur d'un geste (glisser sur une lampe), bornée et arrondie au pas par l'hôte (`parametre`). Une chaîne du corps
//!   qui n'est QUE ce gabarit prend le type de la valeur (un nombre) ; mêlée à du texte, elle devient du texte. Un
//!   paramètre que le corps ne cite pas est refusé, comme une citation sans paramètre déclaré, ou hors du corps.
//!
//! Rien venu de la réponse du plugin n'entre dans une commande : les gabarits ne lisent que ce que la personne a saisi
//! ou fait (réglages, geste).

use std::collections::BTreeMap;

use schemars::JsonSchema;
use serde::Serialize;
use serde_json::Value;

use crate::accesseurs::{chaine, objet, tableau};
use crate::adresse;
use crate::erreur::{CodeErreur, ErreurContrat, Resultat};
use crate::parametre::{PREFIXE_VALEUR, Parametre, SchemaParametre, lire_parametres};
use crate::reglage::{Reglage, cle_valide, substituer_pour_analyse};
use crate::secret::{Secret, lire_entetes, verifier_gabarits};
use crate::texte::{self, borne, extrait};

/// Commandes permises dans un manifeste.
pub const MAX_COMMANDES: usize = 8;
/// Valeurs (conteneurs compris) permises dans le corps d'une commande.
pub const MAX_NOEUDS_CORPS: usize = 64;
/// Niveaux d'imbrication permis dans un corps (le corps lui-même est le niveau 1).
pub const PROFONDEUR_CORPS: usize = 4;
/// Longueur d'une chaîne du corps (gabarits compris), en caractères.
pub const BORNE_TEXTE_CORPS: usize = 256;
/// Longueur d'un nom de champ du corps, en caractères.
pub const BORNE_CLE_CORPS: usize = 64;
/// Le plus grand entier écrit dans un corps : 2^53 - 1, ce que tout lecteur JSON garde exactement.
pub const ENTIER_MAX_CORPS: i64 = 9_007_199_254_740_991;

/// La méthode d'une commande : une écriture, jamais une lecture (`GET`) ni une suppression.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, JsonSchema)]
pub enum Methode {
    /// `POST`
    #[serde(rename = "POST")]
    Post,
    /// `PUT`
    #[serde(rename = "PUT")]
    Put,
}

impl Methode {
    /// L'écriture de la méthode dans le contrat.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Methode::Post => "POST",
            Methode::Put => "PUT",
        }
    }

    /// Retrouve une méthode depuis son écriture exacte (majuscules).
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<Methode> {
        match s {
            "POST" => Some(Methode::Post),
            "PUT" => Some(Methode::Put),
            _ => None,
        }
    }
}

/// Une commande déclarée : ce que le bouton fera, écrit d'avance dans le manifeste.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct Commande {
    /// Minuscules, chiffres et tiret bas, une lettre en tête, 32 au plus : c'est ce qu'une réponse cite
    /// (`{"type": "commande", "id": "basculer"}`).
    #[schemars(length(min = 1, max = 32), regex(pattern = r"^[a-z][a-z0-9_]*$"))]
    pub id: String,
    /// Le texte du bouton (24 caractères au plus) : celui du manifeste, jamais un texte de la réponse.
    pub libelle: String,
    /// `POST` ou `PUT`.
    pub methode: Methode,
    /// L'adresse, avec ses gabarits `{reglage.cle}` éventuels.
    pub url: String,
    /// Le corps JSON (objet ou liste) : ses chaînes peuvent citer `{reglage.cle}` et `{valeur.nom}`. Absent = pas de corps.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub corps: Option<Value>,
    /// La valeur d'un geste (V1.7) : un seul paramètre au plus, que le corps cite par `{valeur.nom}`. L'hôte le borne
    /// et l'arrondit au pas avant de l'écrire. Absent = commande ordinaire (un bouton).
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    #[schemars(with = "BTreeMap<String, SchemaParametre>")]
    pub parametres: BTreeMap<String, Parametre>,
    /// Les en-têtes de la requête (huit au plus) : nom → modèle de valeur, comme ceux d'un transport `http`.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub entetes: BTreeMap<String, String>,
}

fn refus(detail: impl Into<String>) -> ErreurContrat {
    ErreurContrat::avec(CodeErreur::CommandeInvalide, detail)
}

/// Lit le tableau `commandes` d'un manifeste de schéma 2 (absent = aucune commande).
pub(crate) fn lire_commandes(
    brut: Option<&Value>,
    reglages: &[Reglage],
    secrets: &[Secret],
) -> Resultat<Vec<Commande>> {
    let Some(brut) = brut else { return Ok(Vec::new()) };
    let Some(liste) = tableau(Some(brut)) else { return Err(refus("commandes")) };
    if liste.len() > MAX_COMMANDES {
        return Err(ErreurContrat::avec(CodeErreur::CommandesTropNombreuses, liste.len().to_string()));
    }
    let mut commandes: Vec<Commande> = Vec::with_capacity(liste.len());
    for element in liste {
        let c = lire_commande(element, reglages, secrets)?;
        if commandes.iter().any(|d| d.id == c.id) {
            return Err(refus(format!("id en double : {}", c.id)));
        }
        commandes.push(c);
    }
    Ok(commandes)
}

fn lire_commande(element: &Value, reglages: &[Reglage], secrets: &[Secret]) -> Resultat<Commande> {
    let Some(o) = objet(Some(element)) else { return Err(refus("une commande doit être un objet")) };
    let Some(id) = chaine(o.get("id")).filter(|i| cle_valide(i)) else {
        return Err(refus(format!("id : {}", chaine(o.get("id")).map(|c| extrait(c, 40)).unwrap_or_default())));
    };
    let libelle = texte::assainir_ligne(chaine(o.get("libelle")).unwrap_or(""), borne::ACTION_LABEL);
    if libelle.is_empty() {
        return Err(refus(format!("{id} : libelle")));
    }
    // Le jeton d'une commande se cite dans un en-tête, comme celui d'une lecture : un champ « secret » qui ne ferait
    // rien laisserait croire que le jeton part.
    if o.contains_key("secret") {
        return Err(refus(format!(
            "{id} : « secret » n'existe pas ; cite le jeton dans « entetes » (\"Authorization\": \"Bearer {{secret.nom}}\")"
        )));
    }
    let Some(methode) = chaine(o.get("methode")).and_then(Methode::depuis_str) else {
        return Err(refus(format!("{id} : methode (POST ou PUT)")));
    };

    let Some(url) = chaine(o.get("url")).filter(|u| u.chars().count() <= borne::URL) else {
        return Err(refus(format!("{id} : url")));
    };
    // Même jugement que l'adresse d'un transport `http` : gabarits remplacés par un substitut valide, puis analyseur strict.
    let analysable = substituer_pour_analyse(url, reglages)
        .map_err(|e| refus(format!("{id} : url : gabarit {}", e.detail.unwrap_or_default())))?;
    let Some(a) = adresse::analyser(&analysable) else {
        return Err(refus(format!("{id} : url : {}", extrait(url, 80))));
    };
    if a.schema != "http" && a.schema != "https" {
        return Err(refus(format!("{id} : url : schéma {}", a.schema)));
    }

    // Les paramètres se lisent AVANT le corps : le corps cite `{valeur.nom}`, qui doit être déclaré.
    let parametres = lire_parametres(id, o.get("parametres"))?;
    let corps = match o.get("corps") {
        None => None,
        Some(v) => {
            verifier_corps(id, v, reglages, &parametres)?;
            Some(v.clone())
        }
    };
    // Un paramètre que le corps ne cite pas ne ferait rien : le geste de la personne partirait sans sa valeur.
    for nom in parametres.keys() {
        let cite = corps.as_ref().is_some_and(|c| cite_valeur(c, &format!("{PREFIXE_VALEUR}{nom}}}")));
        if !cite {
            return Err(refus(format!("{id} : parametres : « {nom} » n'est cité par aucun {{valeur.{nom}}} du corps")));
        }
    }

    let entetes = lire_entetes(o.get("entetes"), reglages, secrets)
        .map_err(|e| ErreurContrat::avec(e.code, format!("{id} : {}", e.detail.unwrap_or_default())))?;
    // L'hôte pose `Content-Type: application/json` quand il y a un corps : un plugin ne le redit pas.
    if entetes.keys().any(|n| n.eq_ignore_ascii_case("content-type")) {
        return Err(ErreurContrat::avec(
            CodeErreur::EnteteInvalide,
            format!("{id} : « Content-Type » est posé par le Dashboard"),
        ));
    }
    Ok(Commande { id: id.to_owned(), libelle, methode, url: url.to_owned(), corps, parametres, entetes })
}

/// Une chaîne du corps cite-t-elle ce gabarit (`{valeur.nom}`) ? Les gabarits sont déjà jugés : une recherche de texte
/// suffit, sans réanalyser.
fn cite_valeur(corps: &Value, gabarit: &str) -> bool {
    match corps {
        Value::String(s) => s.contains(gabarit),
        Value::Array(l) => l.iter().any(|e| cite_valeur(e, gabarit)),
        Value::Object(o) => o.values().any(|e| cite_valeur(e, gabarit)),
        _ => false,
    }
}

/// Le corps d'une commande : un objet ou une liste, borné, dont seules les chaînes portent des gabarits.
fn verifier_corps(
    id: &str,
    corps: &Value,
    reglages: &[Reglage],
    parametres: &BTreeMap<String, Parametre>,
) -> Resultat<()> {
    let mauvais = |raison: &str| refus(format!("{id} : corps : {raison}"));
    if !matches!(corps, Value::Object(_) | Value::Array(_)) {
        return Err(mauvais("un objet ou une liste"));
    }
    let mut noeuds = 0usize;
    parcourir(corps, 1, &mut noeuds, reglages, parametres, &mauvais)
}

fn parcourir(
    v: &Value,
    profondeur: usize,
    noeuds: &mut usize,
    reglages: &[Reglage],
    parametres: &BTreeMap<String, Parametre>,
    mauvais: &dyn Fn(&str) -> ErreurContrat,
) -> Resultat<()> {
    *noeuds += 1;
    if *noeuds > MAX_NOEUDS_CORPS {
        return Err(mauvais(&format!("{MAX_NOEUDS_CORPS} valeurs au plus")));
    }
    match v {
        Value::Null | Value::Bool(_) => Ok(()),
        Value::Number(n) => match n.as_i64() {
            // Une plage et non `abs()` : `i64::MIN.abs()` déborde.
            Some(i) if (-ENTIER_MAX_CORPS..=ENTIER_MAX_CORPS).contains(&i) => Ok(()),
            _ => Err(mauvais(
                "un nombre du corps est un entier de 15 chiffres au plus (une valeur réglée se cite par gabarit)",
            )),
        },
        Value::String(s) => {
            if s.chars().count() > BORNE_TEXTE_CORPS {
                return Err(mauvais(&format!("une chaîne dépasse {BORNE_TEXTE_CORPS} caractères")));
            }
            verifier_gabarits(s, reglages, None, Some(parametres), "le corps", mauvais)
        }
        Value::Array(liste) => {
            if profondeur > PROFONDEUR_CORPS {
                return Err(mauvais(&format!("{PROFONDEUR_CORPS} niveaux au plus")));
            }
            for element in liste {
                parcourir(element, profondeur + 1, noeuds, reglages, parametres, mauvais)?;
            }
            Ok(())
        }
        Value::Object(champs) => {
            if profondeur > PROFONDEUR_CORPS {
                return Err(mauvais(&format!("{PROFONDEUR_CORPS} niveaux au plus")));
            }
            for (nom, valeur) in champs {
                let n = nom.chars().count();
                if !(1..=BORNE_CLE_CORPS).contains(&n) || nom.chars().any(|c| c.is_control() || c == '{' || c == '}') {
                    return Err(mauvais(&format!("nom de champ : {}", extrait(nom, 40))));
                }
                parcourir(valeur, profondeur + 1, noeuds, reglages, parametres, mauvais)?;
            }
            Ok(())
        }
    }
}
