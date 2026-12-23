//! La **version d'une unité** livrée (un plugin, un gabarit de musique, un thème) : du SemVer 2.0, lu STRICTEMENT.
//!
//! Ce n'est PAS la version du contrat ([`crate::VERSION_CONTRAT`], le `schema` : ce que l'hôte comprend). La version
//! d'une unité dit ce que son auteur a livré.
//!
//! Règles, à la lettre de <https://semver.org/spec/v2.0.0.html> :
//! - `majeure.mineure.correctif`, puis `-préversion` et `+construction` facultatives ; aucun « v », aucune espace ;
//! - un nombre n'a pas de zéro de tête (`01` est refusé), y compris un identifiant NUMÉRIQUE de préversion ;
//! - identifiants de préversion et de construction : `[0-9A-Za-z-]`, non vides, séparés par des points ;
//! - deux bornes à nous, pour que tout tienne dans un entier : 64 caractères au plus, 9 chiffres au plus par nombre.
//!
//! La précédence suit le §11 : la construction ne compte pas, une préversion est plus ancienne que sa version, un
//! identifiant numérique est plus ancien qu'un alphanumérique. [`VersionSemVer`] n'implémente donc volontairement
//! PAS `Ord` : `1.0.0+a` et `1.0.0+b` ont la même précédence sans être égales ([`VersionSemVer::ordre`]).
//!
//! Même algorithme que `VersionSemVer` (Swift), prouvé par `vecteurs/semver.json` : même ordre de refus, mêmes clés.

use std::cmp::Ordering;

/// Taille d'une version, en scalaires Unicode.
pub const LONGUEUR_MAX: usize = 64;
/// Chiffres d'un nombre (majeure, mineure, correctif, identifiant numérique de préversion).
pub const CHIFFRES_MAX: usize = 9;

/// Pourquoi un texte n'est pas une version SemVer 2.0. Les clés (`as_str`) sont PARTAGÉES avec l'hôte Swift.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum RaisonVersion {
    /// Texte vide.
    Vide,
    /// Plus de 64 caractères.
    TropLongue,
    /// Une espace ou un caractère de contrôle.
    Espace,
    /// Un « v » devant le premier nombre.
    PrefixeV,
    /// Pas exactement trois nombres séparés par des points.
    TroisNombres,
    /// Majeure, mineure ou correctif n'est pas un entier.
    NombreIllisible,
    /// Un nombre commence par un zéro.
    ZeroDeTete,
    /// Un nombre a plus de 9 chiffres.
    NombreTropGrand,
    /// La préversion après « - » est vide, ou un de ses identifiants.
    PrereleaseVide,
    /// La construction après « + » est vide, ou un de ses identifiants.
    ConstructionVide,
    /// Un caractère hors de `[0-9A-Za-z-]` après « - » ou « + ».
    CaractereInterdit,
}

impl RaisonVersion {
    /// Toutes les raisons, dans l'ordre du contrat.
    pub const TOUTES: &'static [RaisonVersion] = &[
        RaisonVersion::Vide,
        RaisonVersion::TropLongue,
        RaisonVersion::Espace,
        RaisonVersion::PrefixeV,
        RaisonVersion::TroisNombres,
        RaisonVersion::NombreIllisible,
        RaisonVersion::ZeroDeTete,
        RaisonVersion::NombreTropGrand,
        RaisonVersion::PrereleaseVide,
        RaisonVersion::ConstructionVide,
        RaisonVersion::CaractereInterdit,
    ];

    /// La clé stable, telle qu'elle est écrite dans `semver.json`.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            RaisonVersion::Vide => "vide",
            RaisonVersion::TropLongue => "trop_longue",
            RaisonVersion::Espace => "espace",
            RaisonVersion::PrefixeV => "prefixe_v",
            RaisonVersion::TroisNombres => "trois_nombres",
            RaisonVersion::NombreIllisible => "nombre_illisible",
            RaisonVersion::ZeroDeTete => "zero_de_tete",
            RaisonVersion::NombreTropGrand => "nombre_trop_grand",
            RaisonVersion::PrereleaseVide => "prerelease_vide",
            RaisonVersion::ConstructionVide => "construction_vide",
            RaisonVersion::CaractereInterdit => "caractere_interdit",
        }
    }

    /// Ce qui ne va pas ET comment le corriger, en une proposition (jamais « invalide » tout court).
    #[must_use]
    pub fn phrase(self) -> String {
        match self {
            RaisonVersion::Vide => "la version est vide".to_owned(),
            RaisonVersion::TropLongue => format!("la version dépasse {LONGUEUR_MAX} caractères"),
            RaisonVersion::Espace => "la version ne porte ni espace ni retour à la ligne".to_owned(),
            RaisonVersion::PrefixeV => "retire le « v » du début".to_owned(),
            RaisonVersion::TroisNombres => "il faut trois nombres séparés par des points, comme 1.2.3".to_owned(),
            RaisonVersion::NombreIllisible => "majeure, mineure et correctif sont des nombres entiers".to_owned(),
            RaisonVersion::ZeroDeTete => "un nombre ne commence pas par un zéro (1, pas 01)".to_owned(),
            RaisonVersion::NombreTropGrand => format!("un nombre de la version a {CHIFFRES_MAX} chiffres au plus"),
            RaisonVersion::PrereleaseVide => "la préversion après « - » est vide (1.0.0-beta.1)".to_owned(),
            RaisonVersion::ConstructionVide => "la construction après « + » est vide (1.0.0+b5)".to_owned(),
            RaisonVersion::CaractereInterdit => {
                "après « - » et « + », seuls les chiffres, les lettres sans accent et le tiret sont permis".to_owned()
            }
        }
    }

    /// Retrouve une raison depuis sa clé.
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<RaisonVersion> {
        RaisonVersion::TOUTES.iter().copied().find(|r| r.as_str() == s)
    }
}

/// Un identifiant de préversion : un nombre (comparé en valeur) ou un texte (comparé octet à octet, en ASCII).
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum Identifiant {
    /// `1`, `11`.
    Numerique(u32),
    /// `alpha`, `rc-2`.
    Texte(String),
}

/// Une version SemVer 2.0 lue et vérifiée.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct VersionSemVer {
    /// Premier nombre.
    pub majeure: u32,
    /// Deuxième nombre.
    pub mineure: u32,
    /// Troisième nombre.
    pub correctif: u32,
    /// Identifiants après « - » (vide : pas de préversion).
    pub prerelease: Vec<Identifiant>,
    /// Identifiants après « + » (ignorés de la précédence).
    pub construction: Vec<String>,
    /// Le texte lu, tel quel (une version valide est déjà sa propre écriture).
    pub texte: String,
}

fn est_identifiant(c: char) -> bool {
    c.is_ascii_alphanumeric() || c == '-'
}

/// Un nombre de chiffres déjà vérifiés : sans zéro de tête, au plus `CHIFFRES_MAX` chiffres.
fn nombre(s: &str) -> Result<u32, RaisonVersion> {
    if s.len() > 1 && s.starts_with('0') {
        return Err(RaisonVersion::ZeroDeTete);
    }
    if s.len() > CHIFFRES_MAX {
        return Err(RaisonVersion::NombreTropGrand);
    }
    s.parse::<u32>().map_err(|_| RaisonVersion::NombreTropGrand)
}

fn tout_chiffres(s: &str) -> bool {
    s.chars().all(|c| c.is_ascii_digit())
}

impl VersionSemVer {
    /// Lit et vérifie un texte. Le PREMIER refus est rendu, dans l'ordre de l'hôte Swift.
    ///
    /// # Errors
    /// [`RaisonVersion`] : la première règle SemVer 2.0 (ou borne) que le texte ne tient pas.
    pub fn lire(s: &str) -> Result<VersionSemVer, RaisonVersion> {
        if s.is_empty() {
            return Err(RaisonVersion::Vide);
        }
        if s.chars().count() > LONGUEUR_MAX {
            return Err(RaisonVersion::TropLongue);
        }
        if s.chars().any(|c| c.is_whitespace() || c.is_control()) {
            return Err(RaisonVersion::Espace);
        }
        let mut chars = s.chars();
        if matches!(chars.next(), Some('v' | 'V')) && chars.next().is_some_and(|c| c.is_ascii_digit()) {
            return Err(RaisonVersion::PrefixeV);
        }

        // La construction se coupe en premier (elle peut porter des tirets), puis la préversion.
        let (avant_plus, construction) = match s.split_once('+') {
            Some((a, b)) => (a, Some(b)),
            None => (s, None),
        };
        let (coeur, prerelease) = match avant_plus.split_once('-') {
            Some((a, b)) => (a, Some(b)),
            None => (avant_plus, None),
        };

        let mut nombres = Vec::with_capacity(3);
        let parties: Vec<&str> = coeur.split('.').collect();
        if parties.len() != 3 {
            return Err(RaisonVersion::TroisNombres);
        }
        for p in parties {
            if p.is_empty() {
                return Err(RaisonVersion::TroisNombres);
            }
            if !tout_chiffres(p) {
                return Err(RaisonVersion::NombreIllisible);
            }
            nombres.push(nombre(p)?);
        }
        let [majeure, mineure, correctif] = nombres.as_slice() else {
            return Err(RaisonVersion::TroisNombres);
        };

        let mut identifiants = Vec::new();
        if let Some(pre) = prerelease {
            for p in pre.split('.') {
                if p.is_empty() {
                    return Err(RaisonVersion::PrereleaseVide);
                }
                if !p.chars().all(est_identifiant) {
                    return Err(RaisonVersion::CaractereInterdit);
                }
                if tout_chiffres(p) {
                    identifiants.push(Identifiant::Numerique(nombre(p)?));
                } else {
                    identifiants.push(Identifiant::Texte(p.to_owned()));
                }
            }
        }

        let mut identifiants_construction = Vec::new();
        if let Some(c) = construction {
            for p in c.split('.') {
                if p.is_empty() {
                    return Err(RaisonVersion::ConstructionVide);
                }
                if !p.chars().all(est_identifiant) {
                    return Err(RaisonVersion::CaractereInterdit);
                }
                identifiants_construction.push(p.to_owned());
            }
        }
        Ok(VersionSemVer {
            majeure: *majeure,
            mineure: *mineure,
            correctif: *correctif,
            prerelease: identifiants,
            construction: identifiants_construction,
            texte: s.to_owned(),
        })
    }

    /// `1.2.3`, sans préversion ni construction.
    #[must_use]
    pub fn noyau(&self) -> String {
        format!("{}.{}.{}", self.majeure, self.mineure, self.correctif)
    }

    /// La précédence du §11 : la construction est ignorée.
    #[must_use]
    pub fn ordre(&self, autre: &VersionSemVer) -> Ordering {
        let noyau = (self.majeure, self.mineure, self.correctif).cmp(&(autre.majeure, autre.mineure, autre.correctif));
        if noyau != Ordering::Equal {
            return noyau;
        }
        match (self.prerelease.is_empty(), autre.prerelease.is_empty()) {
            (true, true) => return Ordering::Equal,
            (true, false) => return Ordering::Greater,
            (false, true) => return Ordering::Less,
            (false, false) => {}
        }
        for (a, b) in self.prerelease.iter().zip(&autre.prerelease) {
            let o = comparer(a, b);
            if o != Ordering::Equal {
                return o;
            }
        }
        self.prerelease.len().cmp(&autre.prerelease.len())
    }

    /// Strictement plus récente que `autre` (précédence, construction ignorée).
    #[must_use]
    pub fn est_plus_recente_que(&self, autre: &VersionSemVer) -> bool {
        self.ordre(autre) == Ordering::Greater
    }
}

/// La version FACULTATIVE d'un thème ou d'un gabarit (V1.9, PLAN §1.9 D-V6) : absente, c'est `Ok(None)` (les fichiers de
/// la personne existent déjà, ils restent valides et sont dits « non versionnés ») ; écrite, c'est du SemVer 2.0 strict ou
/// un refus. Rend le DÉTAIL du refus (la phrase complète est « Le thème est mal écrit : … »), mot pour mot celui que rend
/// `VersionSemVer.lireFacultative` côté hôte. Jamais tronquée ni assainie : ce qui est noté est ce que l'auteur a écrit.
///
/// # Errors
/// Le détail du refus, qui dit LA version lue (40 caractères au plus) et la correction.
pub fn lire_facultative(brut: Option<&serde_json::Value>) -> Result<Option<String>, String> {
    let Some(valeur) = brut else { return Ok(None) };
    let serde_json::Value::String(version) = valeur else {
        return Err("« version » s'écrit entre guillemets, comme \"1.0.0\"".to_string());
    };
    match VersionSemVer::lire(version) {
        Ok(_) => Ok(Some(version.clone())),
        Err(raison) => Err(format!(
            "la version « {} » n'est pas du SemVer 2.0 : {}",
            crate::texte::extrait(version, 40),
            raison.phrase()
        )),
    }
}

fn comparer(a: &Identifiant, b: &Identifiant) -> Ordering {
    match (a, b) {
        (Identifiant::Numerique(x), Identifiant::Numerique(y)) => x.cmp(y),
        (Identifiant::Numerique(_), Identifiant::Texte(_)) => Ordering::Less,
        (Identifiant::Texte(_), Identifiant::Numerique(_)) => Ordering::Greater,
        // ASCII octet à octet, jamais une collation locale.
        (Identifiant::Texte(x), Identifiant::Texte(y)) => x.as_bytes().cmp(y.as_bytes()),
    }
}
