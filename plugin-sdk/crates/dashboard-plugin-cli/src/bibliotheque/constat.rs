//! `catalogue constat` : ce que le robot a établi d'une demande, lu dans son DERNIER commentaire.
//!
//! N'importe qui peut recopier une ligne du robot dans son propre commentaire, et un ancien commentaire parle d'un ancien texte de
//! la demande. Seul compte donc le dernier du compte `github-actions[bot]`, jamais retouché, qui parle de la demande telle qu'elle
//! est écrite aujourd'hui.

use dashboard_plugin::semver::VersionSemVer;
use serde_json::{Map, Value, json};

use crate::erreur::{ErreurCli, Resultat};
use crate::robot::demande;
use crate::robot::reponse::{Ligne, LigneRefusee};

/// Le compte du robot. Les crochets sont interdits dans un nom de compte : personne ne peut le prendre.
const ROBOT: &str = "github-actions[bot]";
/// La demande et ses commentaires, tels que GitHub les rend.
pub const GITHUB_MAX: usize = 32 * 1024 * 1024;

/// Une demande que le robot a acceptée.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Constat {
    /// Le numéro de la demande.
    pub numero: u64,
    /// Ce que dit la ligne du robot.
    pub ligne: Ligne,
    /// Le numéro du compte qui a ouvert la demande : un nom se reprend, un numéro non.
    pub compte_numero: u64,
    /// Le compte du propriétaire du dépôt a écrit dans la demande. Ce qu'il a écrit se lit : ce peut être un refus.
    pub proprietaire_a_ecrit: bool,
}

/// Le propriétaire d'un dépôt GitHub, tel que son adresse l'écrit.
#[must_use]
pub fn proprietaire(depot: &str) -> &str {
    depot.split('/').nth(3).unwrap_or_default()
}

fn refus(raison: &str) -> ErreurCli {
    ErreurCli::plugin(format!("Rien n'est relevé : {raison}."))
}

/// Lit la demande (`GET /repos/…/issues/<n>`) et ses commentaires (la liste, ou la liste des pages que rend `--slurp`).
///
/// # Errors
/// Des documents qui ne viennent pas de GitHub (2) ; une demande fermée, sans réponse valable du robot, ou changée depuis (1).
pub fn lire(demande: &[u8], commentaires: &[u8]) -> Resultat<Constat> {
    let casse = || ErreurCli::appel("La demande ou ses commentaires ne sont pas ce que rend GitHub.");
    let d: Value = serde_json::from_slice(demande).map_err(|_| casse())?;
    let numero = d.get("number").and_then(Value::as_u64).ok_or_else(casse)?;
    let texte = |c: &str| d.get(c).and_then(Value::as_str);
    let compte = compte(&d).ok_or_else(casse)?;
    let compte_numero = d.pointer("/user/id").and_then(Value::as_u64).ok_or_else(casse)?;
    if d.get("pull_request").is_some() {
        return Err(refus("ce numéro est celui d'une demande de fusion"));
    }
    if texte("state").ok_or_else(casse)? != "open" {
        return Err(refus("la demande est fermée"));
    }
    let tous = aplatir(serde_json::from_slice(commentaires).map_err(|_| casse())?).ok_or_else(casse)?;

    // Le numéro d'un commentaire ne fait que monter : l'ordre de la réponse n'a pas à être cru.
    let du_robot = tous
        .iter()
        .filter(|c| du_compte(c, "login") == Some(ROBOT) && du_compte(c, "type") == Some("Bot"))
        .max_by_key(|c| c.get("id").and_then(Value::as_u64))
        .ok_or_else(|| refus("le robot n'a pas répondu à cette demande"))?;
    let date = |c: &str| du_robot.get(c).and_then(Value::as_str);
    if date("created_at").is_none() || date("created_at") != date("updated_at") {
        return Err(refus("le dernier commentaire du robot a été modifié après coup"));
    }
    let ligne = Ligne::lire(du_robot.get("body").and_then(Value::as_str).unwrap_or_default()).map_err(|e| {
        refus(match e {
            LigneRefusee::Illisible => "la dernière réponse du robot n'a pas la forme attendue",
            LigneRefusee::PasAcceptee => "la dernière réponse du robot est un refus ou une panne",
        })
    })?;

    let ecrite = demande::lire(texte("body").unwrap_or_default().as_bytes())
        .map_err(|_| refus("la demande n'a plus la forme du formulaire"))?;
    if (ecrite.depot.as_str(), ecrite.version.as_str()) != (ligne.depot.as_str(), ligne.version.as_str()) {
        return Err(refus("la demande a changé depuis la réponse du robot"));
    }
    let le_sien = proprietaire(&ligne.depot).eq_ignore_ascii_case(compte);
    if compte != ligne.compte || le_sien != ligne.proprietaire {
        return Err(refus("la réponse du robot parle d'un autre compte que celui de la demande"));
    }
    let chez_lui = |c: &Map<String, Value>| {
        du_compte(c, "login").is_some_and(|a| a.eq_ignore_ascii_case(proprietaire(&ligne.depot)))
    };
    Ok(Constat { numero, compte_numero, proprietaire_a_ecrit: tous.iter().any(chez_lui), ligne })
}

fn compte(d: &Value) -> Option<&str> {
    d.pointer("/user/login").and_then(Value::as_str)
}

fn du_compte<'a>(c: &'a Map<String, Value>, champ: &str) -> Option<&'a str> {
    c.get("user")?.get(champ)?.as_str()
}

fn aplatir(v: Value) -> Option<Vec<Map<String, Value>>> {
    let Value::Array(l) = v else { return None };
    let mut tous = Vec::with_capacity(l.len());
    for e in l {
        match e {
            Value::Object(o) => tous.push(o),
            Value::Array(page) => {
                for c in page {
                    let Value::Object(o) = c else { return None };
                    tous.push(o);
                }
            }
            _ => return None,
        }
    }
    Some(tous)
}

impl Constat {
    /// Le document que `releve` relit, et où le script prend le dépôt, le commit et le travail.
    #[must_use]
    pub fn en_json(&self) -> Value {
        let l = &self.ligne;
        json!({
            "schema": 1, "numero": self.numero, "compte_numero": self.compte_numero, "depot": l.depot, "version": l.version, "commit": l.commit, "travail": l.travail,
            "id": l.id, "empreinte": l.empreinte, "compte": l.compte, "proprietaire": l.proprietaire,
            "proprietaire_a_ecrit": self.proprietaire_a_ecrit,
        })
    }

    /// Relit ce que `en_json` a écrit : un document à nous, dans notre dossier.
    ///
    /// # Errors
    /// Il n'a pas cette forme.
    pub fn relire(octets: &[u8]) -> Resultat<Self> {
        let lu = || -> Option<Self> {
            let v: Value = serde_json::from_slice(octets).ok()?;
            let t = |c: &str| v.get(c)?.as_str().map(str::to_owned);
            let c = Self {
                numero: v.get("numero")?.as_u64()?,
                compte_numero: v.get("compte_numero")?.as_u64()?,
                proprietaire_a_ecrit: v.get("proprietaire_a_ecrit")?.as_bool()?,
                ligne: Ligne {
                    travail: t("travail")?,
                    depot: t("depot")?,
                    version: t("version").filter(|s| VersionSemVer::lire(s).is_ok())?,
                    commit: t("commit")?,
                    id: t("id")?,
                    empreinte: t("empreinte")?,
                    compte: t("compte")?,
                    proprietaire: v.get("proprietaire")?.as_bool()?,
                },
            };
            (c.en_json() == v).then_some(c)
        };
        lu().ok_or_else(|| ErreurCli::appel("Le constat est illisible."))
    }
}
