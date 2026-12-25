//! `catalogue failles` : du document de `cargo-audit` à la liste des avis, bornée. La réponse ne lit que cette liste.
//!
//! `cargo-audit` finit par 1 quand il trouve une faille ET quand il tombe en panne : son code ne dit rien, seul son document compte.
//! Un document sans tableau `vulnerabilities.list` n'est donc pas « aucune faille », c'est un contrôle qui n'a pas eu lieu.

use dashboard_plugin::json;
use serde_json::{Value, json};

use super::{DOCUMENT_MAX, exactement};
use crate::dit;
use crate::erreur::{ErreurCli, Resultat};

/// Le document de `cargo-audit` : chaque avis y est en entier.
pub const AUDIT_MAX: usize = 16 * 1024 * 1024;
/// Avis transmis. Un seul suffit à refuser, et mille tiennent dans un document.
const AVIS_MAX: usize = 1_000;

/// `RUSTSEC-2026-0001`.
fn avis_valide(s: &str) -> bool {
    s.strip_prefix("RUSTSEC-").and_then(|r| r.split_once('-')).is_some_and(|(annee, n)| {
        annee.len() == 4 && n.len() == 4 && annee.bytes().chain(n.bytes()).all(|b| b.is_ascii_digit())
    })
}

/// Trie, retire les doublons ; `None` si un avis n'en est pas un.
fn ranger<'a>(avis: impl Iterator<Item = Option<&'a str>>) -> Option<Vec<String>> {
    let mut l = avis.map(|a| a.filter(|s| avis_valide(s)).map(str::to_owned)).collect::<Option<Vec<_>>>()?;
    l.sort();
    l.dedup();
    Some(l)
}

/// Les avis du document de `cargo-audit`.
///
/// # Errors
/// Le document est absent, trop gros ou d'une autre forme : le contrôle n'a pas eu lieu.
pub fn lire_audit(octets: &[u8]) -> Resultat<Vec<String>> {
    let lu = || {
        let v = json::lire(octets, AUDIT_MAX).ok()?;
        let liste = v.pointer("/vulnerabilities/list")?.as_array()?;
        ranger(liste.iter().map(|f| f.pointer("/advisory/id").and_then(Value::as_str)))
    };
    let mut avis = lu().ok_or_else(|| {
        ErreurCli::appel(dit!(
            "Le document de cargo-audit n'a pas de liste de failles : le contrôle n'a pas eu lieu.",
            "The cargo-audit document has no list of vulnerabilities: the check didn't happen."
        ))
    })?;
    avis.truncate(AVIS_MAX);
    Ok(avis)
}

/// Le document que `catalogue reponse` relit.
#[must_use]
pub fn en_json(avis: &[String]) -> Value {
    json!({ "avis": avis })
}

/// Relit ce que `en_json` a écrit.
pub(super) fn relire(octets: &[u8]) -> Resultat<Vec<String>> {
    let lu = || {
        let Value::Object(o) = json::lire(octets, DOCUMENT_MAX).ok()? else { return None };
        if !exactement(&o, &["avis"]) {
            return None;
        }
        ranger(o.get("avis")?.as_array()?.iter().map(Value::as_str))
    };
    lu().ok_or_else(|| ErreurCli::appel(dit!("Liste des failles illisible.", "Unreadable list of vulnerabilities.")))
}
