//! `catalogue demande` : lit le corps d'une demande (le Markdown qu'écrit le formulaire de GitHub) et rend l'adresse du dépôt et la
//! version, ou refuse. Avec les étiquettes du dépôt, fige aussi le commit : la suite ne connaît que lui, une étiquette déplacée
//! ensuite ne change rien.
//!
//! Le motif est strict : trois titres connus, une seule ligne de valeur sous les deux premiers. Un titre glissé dans une valeur
//! fait un titre en double, donc un refus.

use dashboard_plugin::json;
use dashboard_plugin::publication::compte_github;
use dashboard_plugin::semver::VersionSemVer;
use serde_json::{Map, Value, json};

use super::{CodeRefus, Etiquettes, Refus, SCHEMA, Verdict, commit_valide, exactement, relire};
use crate::dit;
use crate::erreur::{ErreurCli, Resultat};

/// Le corps d'une demande : deux valeurs courtes et trois titres.
pub const CORPS_MAX: usize = 8 * 1024;
/// La liste des demandes ouvertes d'un compte.
pub const OUVERTES_MAX: usize = 64 * 1024;

/// Passages du robot par compte, sur la durée d'après. Une demande modifiée ou rouverte en fait un de plus : « une demande ouverte »
/// ne les borne pas.
const PASSAGES_MAX: usize = 10;
const PASSAGES_DUREE: i64 = 24 * 3600;

/// Les titres du formulaire (`Muro/depot-plugins/.github/ISSUE_TEMPLATE/plugin.yml`), dans son ordre.
const TITRES: [&str; 3] = ["Repository", "Version", "Before you send"];

/// Ce qu'une demande désigne.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Demande {
    /// L'adresse du dépôt, `https://github.com/<compte>/<dépôt>`.
    pub depot: String,
    /// La version, SemVer.
    pub version: String,
    /// L'étiquette et son commit, une fois figés.
    pub fige: Option<(String, String)>,
}

/// `https://github.com/<compte>/<dépôt>`, et rien d'autre : ni `.git`, ni `.wiki`, ni barre finale, ni chemin, ni paramètre.
#[must_use]
pub fn depot_valide(s: &str) -> bool {
    let Some((compte, nom)) = s.strip_prefix("https://github.com/").and_then(|r| r.split_once('/')) else {
        return false;
    };
    compte_github(compte)
        && (1..=100).contains(&nom.len())
        && nom.bytes().all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
        && !nom.starts_with(['.', '-'])
        // GitHub sert `<dépôt>.wiki` comme un dépôt à part, où n'importe qui peut écrire quand le wiki est ouvert.
        && ![".git", ".wiki"].iter().any(|f| nom.to_ascii_lowercase().ends_with(f))
}

/// Lit le corps d'une demande.
///
/// # Errors
/// Le refus.
pub fn lire(corps: &[u8]) -> Verdict<Demande> {
    let illisible = || Refus::sans(CodeRefus::DemandeIllisible);
    if corps.len() > CORPS_MAX {
        return Err(illisible());
    }
    // Une demande retouchée dans le navigateur revient avec des fins de ligne CRLF.
    let texte = std::str::from_utf8(corps).map_err(|_| illisible())?.replace("\r\n", "\n");
    let mut parties: [Option<Vec<&str>>; 3] = [None, None, None];
    let mut courante: Option<usize> = None;
    for ligne in texte.split('\n') {
        if let Some(titre) = ligne.strip_prefix("### ") {
            let i = TITRES.iter().position(|t| *t == titre).ok_or_else(illisible)?;
            let place = parties.get_mut(i).ok_or_else(illisible)?;
            if place.replace(Vec::new()).is_some() {
                return Err(illisible());
            }
            courante = Some(i);
        } else if !ligne.trim_matches(' ').is_empty() {
            let partie = courante.and_then(|i| parties.get_mut(i)).and_then(Option::as_mut).ok_or_else(illisible)?;
            partie.push(ligne.trim_matches(' '));
        }
    }
    let [Some(depot), Some(version), Some(droit)] = parties else { return Err(illisible()) };
    let ([depot], [version], [droit]) = (depot.as_slice(), version.as_slice(), droit.as_slice()) else {
        return Err(illisible());
    };
    if !depot_valide(depot) {
        return Err(Refus::sans(CodeRefus::DepotInvalide));
    }
    if VersionSemVer::lire(version).is_err() {
        return Err(Refus::sans(CodeRefus::VersionInvalide));
    }
    if !(droit.starts_with("- [X] ") || droit.starts_with("- [x] ")) {
        return Err(Refus::sans(CodeRefus::DroitNonConfirme));
    }
    Ok(Demande { depot: (*depot).to_owned(), version: (*version).to_owned(), fige: None })
}

/// Une seule demande ouverte par compte : la plus ancienne passe, les autres attendent. `ouvertes` : `{"numero": n,
/// "ouvertes": [n, …]}`, les demandes ouvertes du compte et celle-ci.
///
/// # Errors
/// Le document n'a pas cette forme (panne).
pub fn seule(ouvertes: &[u8]) -> Resultat<Verdict<()>> {
    let lu = || -> Option<(i64, Vec<i64>)> {
        let Value::Object(o) = json::lire(ouvertes, OUVERTES_MAX).ok()? else { return None };
        if !exactement(&o, &["numero", "ouvertes"]) {
            return None;
        }
        let autres = o.get("ouvertes")?.as_array()?.iter().map(Value::as_i64).collect::<Option<_>>()?;
        Some((o.get("numero")?.as_i64()?, autres))
    };
    let (numero, autres) =
        lu().ok_or_else(|| ErreurCli::appel(dit!("Demandes ouvertes illisibles.", "Unreadable open requests.")))?;
    Ok(match autres.into_iter().filter(|n| *n < numero).min() {
        Some(n) => Err(Refus::avec(CodeRefus::DejaUneDemande, &n.to_string())),
        None => Ok(()),
    })
}

/// Dix passages du robot par compte sur 24 heures. `passages` : `{"maintenant": s, "passages": [s, …]}`, l'heure et le début des
/// AUTRES passages, en secondes depuis 1970. Un refus compte aussi pour un passage : le délai dit en tient compte.
///
/// # Errors
/// Le document n'a pas cette forme (panne) : sans compte, on ne laisse pas passer.
pub fn plafond(passages: &[u8]) -> Resultat<Verdict<()>> {
    let lu = || -> Option<(i64, Vec<i64>)> {
        let Value::Object(o) = json::lire(passages, OUVERTES_MAX).ok()? else { return None };
        if !exactement(&o, &["maintenant", "passages"]) {
            return None;
        }
        let autres = o.get("passages")?.as_array()?.iter().map(Value::as_i64).collect::<Option<_>>()?;
        Some((o.get("maintenant")?.as_i64()?, autres))
    };
    let (maintenant, mut heures) =
        lu().ok_or_else(|| ErreurCli::appel(dit!("Passages du robot illisibles.", "Unreadable robot runs.")))?;
    heures.retain(|h| maintenant.saturating_sub(*h) < PASSAGES_DUREE);
    if heures.len() < PASSAGES_MAX {
        return Ok(Ok(()));
    }
    heures.push(maintenant);
    heures.sort_unstable_by(|a, b| b.cmp(a));
    // Quand le dixième plus récent sort de la fenêtre, il en reste neuf : le suivant passe.
    let libre = heures.get(PASSAGES_MAX - 1).map_or(PASSAGES_DUREE, |h| h.saturating_add(PASSAGES_DUREE) - maintenant);
    let attente = (libre.clamp(1, PASSAGES_DUREE) + 3599) / 3600;
    Ok(Err(Refus::avec(CodeRefus::TropDePassages, &attente.to_string())))
}

impl Demande {
    /// Fige le commit : celui de `v1.0.0` ou de `1.0.0`.
    ///
    /// # Errors
    /// Aucune des deux étiquettes, ou deux commits différents.
    pub fn figer(mut self, etiquettes: &Etiquettes) -> Verdict<Self> {
        let avec_v = format!("v{}", self.version);
        let trouvees = [avec_v.as_str(), self.version.as_str()].map(|n| etiquettes.commit(n).map(|c| (n, c)));
        self.fige = Some(match trouvees {
            [Some((_, a)), Some((_, b))] if a != b => {
                return Err(Refus::avec(CodeRefus::EtiquettesContradictoires, &self.version));
            }
            [Some((n, c)), _] | [None, Some((n, c))] => (n.to_owned(), c.to_owned()),
            [None, None] => return Err(Refus::avec(CodeRefus::EtiquetteAbsente, &self.version)),
        });
        Ok(self)
    }

    /// Le document que l'étape suivante relit.
    #[must_use]
    pub fn en_json(&self) -> Value {
        let (etiquette, commit) = self.fige.as_ref().map_or((None, None), |(e, c)| (Some(e), Some(c)));
        json!({
            "schema": SCHEMA, "accepte": true, "depot": self.depot, "version": self.version,
            "etiquette": etiquette, "commit": commit,
        })
    }

    fn du_json(o: &Map<String, Value>) -> Option<Self> {
        if !exactement(o, &["schema", "accepte", "depot", "version", "etiquette", "commit"]) {
            return None;
        }
        let texte = |c: &str| o.get(c).and_then(Value::as_str).map(str::to_owned);
        let depot = texte("depot").filter(|s| depot_valide(s))?;
        let version = texte("version").filter(|s| VersionSemVer::lire(s).is_ok())?;
        let fige = match (o.get("etiquette")?, o.get("commit")?) {
            (Value::Null, Value::Null) => None,
            (Value::String(e), Value::String(c)) if commit_valide(c) && e.strip_prefix('v').unwrap_or(e) == version => {
                Some((e.clone(), c.clone()))
            }
            _ => return None,
        };
        Some(Self { depot, version, fige })
    }

    /// Relit ce que `en_json` a écrit, ou un refus.
    ///
    /// # Errors
    /// Un document d'une autre forme (panne).
    pub fn relire(octets: &[u8]) -> Resultat<Verdict<Self>> {
        relire(octets, "demande", Self::du_json)
    }
}
