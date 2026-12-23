//! Lecture STRICTE d'une adresse venue d'un plugin.
//!
//! Le piège classique d'un filtre d'adresses est le différentiel d'analyseurs : le filtre lit
//! « https://sûr.fr@pirate.fr » avec ses règles, le système ouvre avec les siennes, et ce n'est pas le même
//! site. Ici l'analyseur est ÉTROIT : ASCII seulement, un schéma, `//`, un site (lettres minuscules, chiffres,
//! tirets, points) et un port éventuel. Tout le reste est REFUSÉ, jamais « corrigé » : identifiant ou mot de
//! passe (`@`), barre oblique inverse, espace, pourcentage, crochets (IPv6), site vide ou terminé par un
//! point, site non ASCII (un nom accentué s'écrit en punycode).
//!
//! Les MÊMES règles s'appliquent côté hôte (`AdressePlugin.swift`), prouvées par `vecteurs/adresses.json`.

use crate::texte::borne;

/// Schémas JAMAIS permis, même déclarés dans un manifeste : `file:` ouvrirait n'importe quel fichier du Mac,
/// `javascript:` et `data:` portent du code ou du contenu à l'adresse même.
pub const SCHEMAS_INTERDITS: [&str; 6] = ["file", "javascript", "data", "vbscript", "blob", "about"];

/// Une adresse lue sans ambiguïté.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Adresse {
    /// En minuscules.
    pub schema: String,
    /// En minuscules, sans port.
    pub hote: String,
    /// Le port écrit, s'il y en a un.
    pub port: Option<u16>,
}

fn est_alnum_minuscule(c: char) -> bool {
    c.is_ascii_lowercase() || c.is_ascii_digit()
}

/// Minuscules ASCII SEULES (A-Z). `to_lowercase` transformerait aussi des lettres non ASCII — le signe Kelvin
/// (U+212A) devient « k » — et ce serait un moyen de passer un filtre qui ne regarde que l'ASCII. Ici, un
/// caractère non ASCII reste tel quel, donc refusé plus loin.
#[must_use]
pub fn minuscules_ascii(s: &str) -> String {
    s.chars().map(|c| c.to_ascii_lowercase()).collect()
}

/// `^[a-z][a-z0-9+.-]{0,31}$`
#[must_use]
pub fn schema_valide(s: &str) -> bool {
    let mut it = s.chars();
    let Some(premier) = it.next() else { return false };
    s.chars().count() <= 32
        && premier.is_ascii_lowercase()
        && it.all(|c| est_alnum_minuscule(c) || matches!(c, '+' | '.' | '-'))
}

/// Un nom de site : étiquettes de minuscules, chiffres et tirets (ni au début ni à la fin), 63 au plus, 253 en
/// tout. Pas de point final.
#[must_use]
pub fn hote_valide(s: &str) -> bool {
    if s.is_empty() || s.chars().count() > 253 {
        return false;
    }
    s.split('.').all(|etiquette| {
        let n = etiquette.chars().count();
        (1..=63).contains(&n)
            && !etiquette.starts_with('-')
            && !etiquette.ends_with('-')
            && etiquette.chars().all(|c| est_alnum_minuscule(c) || c == '-')
    })
}

/// Un site et un port éventuel, tels qu'une personne (ou un manifeste, pour les sites d'un jeton) les écrit :
/// `nas.local` ou `nas.local:8123`. Minuscules ASCII, jamais un schéma, un chemin, un identifiant ni un espace ;
/// le port est un nombre de 1 à 65535. Rend `(site, port)`, ou `None`. Même règle que `AdresseReglage.normaliser`
/// côté hôte (qui, lui, rogne d'abord les blancs d'une saisie ; ici rien n'est rogné : un blanc refuse).
#[must_use]
pub fn normaliser_site(brut: &str) -> Option<(String, Option<u16>)> {
    let s = minuscules_ascii(brut);
    if s.is_empty() || s.contains("://") || s.contains(['@', '/', '?', '#', '\\']) {
        return None;
    }
    let mut morceaux = s.split(':');
    let hote = morceaux.next()?;
    let port = morceaux.next();
    if morceaux.next().is_some() {
        return None;
    }
    let port = match port {
        None => None,
        Some(chiffres) => {
            if !(1..=5).contains(&chiffres.chars().count()) || !chiffres.chars().all(|c| c.is_ascii_digit()) {
                return None;
            }
            let n: u16 = chiffres.parse().ok().filter(|n| *n >= 1)?;
            Some(n)
        }
    };
    hote_valide(hote).then(|| (hote.to_owned(), port))
}

/// Un motif de site d'un manifeste : un site, ou `*.site` pour ses sous-domaines.
#[must_use]
pub fn motif_hote_valide(s: &str) -> bool {
    s.strip_prefix("*.").map_or_else(|| hote_valide(s), hote_valide)
}

/// `hote` est-il couvert par `motif` ? `*.exemple.fr` couvre `a.exemple.fr` et `a.b.exemple.fr`, jamais
/// `exemple.fr` ni `exemple.fr.pirate.com`.
#[must_use]
pub fn correspond(hote: &str, motif: &str) -> bool {
    match motif.strip_prefix('*') {
        // `racine` = « .exemple.fr »
        Some(racine) if motif.starts_with("*.") => {
            hote.chars().count() > racine.chars().count() && hote.ends_with(racine)
        }
        _ => hote == motif,
    }
}

/// `^[A-Za-z0-9][A-Za-z0-9.-]{0,127}$` avec au moins un point (« com.apple.Notes »), trois caractères au moins.
#[must_use]
pub fn identifiant_application_valide(s: &str) -> bool {
    let n = s.chars().count();
    if !(3..=128).contains(&n) || !s.contains('.') {
        return false;
    }
    let mut it = s.chars();
    let Some(premier) = it.next() else { return false };
    premier.is_ascii_alphanumeric() && it.all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-')
}

/// Analyse stricte ; `None` = refusée (aucune phrase ici : l'appelant dit pourquoi).
#[must_use]
pub fn analyser(brut: &str) -> Option<Adresse> {
    let scalaires: Vec<char> = brut.chars().collect();
    if !(1..=borne::URL).contains(&scalaires.len()) {
        return None;
    }
    // ASCII imprimable seulement, ni espace, ni barre oblique inverse.
    if scalaires.iter().any(|&c| (c as u32) <= 0x20 || (c as u32) >= 0x7F || c == '\\') {
        return None;
    }
    let deux_points = scalaires.iter().position(|&c| c == ':')?;
    let schema = minuscules_ascii(&scalaires.get(..deux_points)?.iter().collect::<String>());
    if !schema_valide(&schema) {
        return None;
    }
    let apres = scalaires.get(deux_points + 1..)?;
    let apres = apres.strip_prefix(&['/', '/'])?;
    let fin = apres.iter().position(|&c| matches!(c, '/' | '?' | '#')).unwrap_or(apres.len());
    let autorite = apres.get(..fin)?;
    if autorite.is_empty() || autorite.iter().any(|&c| matches!(c, '@' | '%' | '[' | ']')) {
        return None;
    }
    let mut hote: String = autorite.iter().collect();
    let mut port = None;
    if let Some(i) = autorite.iter().rposition(|&c| c == ':') {
        let chiffres = autorite.get(i + 1..)?;
        if !(1..=5).contains(&chiffres.len()) || !chiffres.iter().all(char::is_ascii_digit) {
            return None;
        }
        let p: u32 = chiffres.iter().collect::<String>().parse().ok()?;
        if !(1..=65_535).contains(&p) {
            return None;
        }
        port = Some(u16::try_from(p).ok()?);
        hote = autorite.get(..i)?.iter().collect();
    }
    let hote = minuscules_ascii(&hote);
    if !hote_valide(&hote) {
        return None;
    }
    Some(Adresse { schema, hote, port })
}
