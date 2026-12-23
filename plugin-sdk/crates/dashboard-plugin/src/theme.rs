//! Le THÈME en jetons (V1 §1.4) : un fichier JSON au format DTCG restreint qui donne au mur ses couleurs et ses deux
//! familles de police. Un thème est une DONNÉE : jamais du code, jamais une police chargée, jamais une adresse.
//!
//! Forme du fichier (`*.theme.json`, 16 Ko au plus) :
//!
//! ```json
//! { "$description": "Atelier",
//!   "$extensions": { "fr.atelier-sam.dashboard": { "theme": 1 } },
//!   "clair":  { "fond": { "$type": "color", "$value": { "colorSpace": "srgb", "components": [0.96, 0.94, 0.92] } }, … },
//!   "sombre": { … },
//!   "typo": { "titres": { "$type": "fontFamily", "$value": "Inter" }, "corps": { … } } }
//! ```
//!
//! - Douze jetons de couleur, dans chacun des deux modes : `fond`, `surface`, `surface-profonde`, `texte`,
//!   `texte-secondaire`, `texte-tertiaire`, `accent`, `succes`, `alerte`, `danger`, `trait`, `ombre`. Tous requis,
//!   aucun autre : un jeton inconnu est refusé, jamais ignoré (un thème qui croit teindre quelque chose qu'aucun écran
//!   ne lit tromperait son auteur).
//! - Une couleur : l'objet DTCG 2025.10 en sRGB (`colorSpace`, `components`, `alpha` facultatif, `hex` facultatif qui
//!   doit dire la même chose). Les composantes sont arrondies à 8 bits : c'est ce que le Dashboard peint, donc ce
//!   que le contraste juge. Les dix premiers jetons sont OPAQUES (un fond translucide ne se juge pas) ; seuls
//!   `trait` et `ombre` peuvent l'être.
//! - Deux familles, `titres` et `corps`, choisies parmi les polices EMBARQUÉES dans le Dashboard ([`POLICES`]) :
//!   un thème ne charge aucune police (ce serait du code et du réseau).
//! - Le contraste (WCAG 2, luminance relative sRGB) est vérifié dans chaque mode : `texte` sur `fond` et sur `surface`
//!   et `texte-secondaire` sur `surface` au moins 4,5:1, `accent` sur `fond` au moins 3:1. Le refus est une phrase
//!   qui nomme le jeton, le mode et la mesure.
//!
//! - Deux versions, jamais confondues (V1.9) : `$extensions` → `theme` est la version du FORMAT (un entier, ce que le
//!   Dashboard lit) ; `$extensions` → `version`, FACULTATIVE, est celle de CE thème (SemVer 2.0 strict). Absente, le thème
//!   est « non versionné » ; écrite et fausse, le refus nomme la version lue et la correction.
//!
//! Les MÊMES règles s'appliquent côté hôte (`ThemeJetons.swift`), prouvées par `vecteurs/themes.json`.

use serde_json::{Map, Value};

use crate::choregraphie::{self, Choregraphie};
use crate::erreur::CodeErreur;
use crate::json;

/// Taille d'un fichier de thème.
pub const TAILLE_MAX: usize = 16 * 1024;
/// Version du format que ce SDK comprend (`$extensions` → `theme`).
pub const VERSION_THEME: i64 = 1;
/// La clé de `$extensions` qui porte la version du format.
pub const EXTENSION: &str = "fr.atelier-sam.dashboard";
/// Les familles de police EMBARQUÉES dans le Dashboard : les seules qu'un thème peut nommer.
pub const POLICES: [&str; 3] = ["Inter", "Poppins", "Playfair Display"];
/// Longueur du nom d'un thème (`$description`), en caractères.
pub const BORNE_NOM: usize = 40;

/// Un des deux modes d'un thème.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Mode {
    /// Le mode clair (le jour).
    Clair,
    /// Le mode sombre (la nuit).
    Sombre,
}

impl Mode {
    /// Les deux modes, dans l'ordre où le fichier est jugé.
    pub const TOUS: [Mode; 2] = [Mode::Clair, Mode::Sombre];

    /// Le nom du groupe dans le fichier.
    #[must_use]
    pub const fn nom(self) -> &'static str {
        match self {
            Mode::Clair => "clair",
            Mode::Sombre => "sombre",
        }
    }
}

/// Un jeton de couleur.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Jeton {
    /// Le fond du mur.
    Fond,
    /// Le fond d'une carte.
    Surface,
    /// Un fond en creux (piste d'une jauge, bloc enfoncé).
    SurfaceProfonde,
    /// Le texte.
    Texte,
    /// Le texte secondaire.
    TexteSecondaire,
    /// Le texte tertiaire (légendes, valeurs éteintes).
    TexteTertiaire,
    /// La couleur d'accent.
    Accent,
    /// Ce qui va bien.
    Succes,
    /// Ce qui demande de l'attention.
    Alerte,
    /// Ce qui est en panne.
    Danger,
    /// Les filets.
    Trait,
    /// La couleur des ombres.
    Ombre,
}

impl Jeton {
    /// Les douze jetons, dans l'ordre où le fichier est jugé.
    pub const TOUS: [Jeton; 12] = [
        Jeton::Fond,
        Jeton::Surface,
        Jeton::SurfaceProfonde,
        Jeton::Texte,
        Jeton::TexteSecondaire,
        Jeton::TexteTertiaire,
        Jeton::Accent,
        Jeton::Succes,
        Jeton::Alerte,
        Jeton::Danger,
        Jeton::Trait,
        Jeton::Ombre,
    ];

    /// Le nom du jeton dans le fichier.
    #[must_use]
    pub const fn nom(self) -> &'static str {
        match self {
            Jeton::Fond => "fond",
            Jeton::Surface => "surface",
            Jeton::SurfaceProfonde => "surface-profonde",
            Jeton::Texte => "texte",
            Jeton::TexteSecondaire => "texte-secondaire",
            Jeton::TexteTertiaire => "texte-tertiaire",
            Jeton::Accent => "accent",
            Jeton::Succes => "succes",
            Jeton::Alerte => "alerte",
            Jeton::Danger => "danger",
            Jeton::Trait => "trait",
            Jeton::Ombre => "ombre",
        }
    }

    /// Un jeton opaque ne peut pas être translucide : le contraste d'un fond ou d'un texte qui laisse voir ce qu'il y a
    /// dessous ne se mesure pas.
    #[must_use]
    pub const fn opaque(self) -> bool {
        !matches!(self, Jeton::Trait | Jeton::Ombre)
    }

    const fn rang(self) -> usize {
        match self {
            Jeton::Fond => 0,
            Jeton::Surface => 1,
            Jeton::SurfaceProfonde => 2,
            Jeton::Texte => 3,
            Jeton::TexteSecondaire => 4,
            Jeton::TexteTertiaire => 5,
            Jeton::Accent => 6,
            Jeton::Succes => 7,
            Jeton::Alerte => 8,
            Jeton::Danger => 9,
            Jeton::Trait => 10,
            Jeton::Ombre => 11,
        }
    }
}

/// Une couleur sRGB sur 8 bits par canal : ce que le Dashboard peint.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct Couleur {
    /// Rouge.
    pub r: u8,
    /// Vert.
    pub g: u8,
    /// Bleu.
    pub b: u8,
    /// Opacité (255 = opaque).
    pub a: u8,
}

impl Couleur {
    /// `#RRGGBB`, ou `#RRGGBBAA` si la couleur est translucide.
    #[must_use]
    pub fn hex(self) -> String {
        if self.a == 255 {
            format!("#{:02X}{:02X}{:02X}", self.r, self.g, self.b)
        } else {
            format!("#{:02X}{:02X}{:02X}{:02X}", self.r, self.g, self.b, self.a)
        }
    }

    /// La luminance relative WCAG 2 (sRGB), de 0 (noir) à 1 (blanc).
    #[must_use]
    pub fn luminance(self) -> f64 {
        fn lineaire(c: u8) -> f64 {
            let v = f64::from(c) / 255.0;
            if v <= 0.04045 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) }
        }
        0.2126 * lineaire(self.r) + 0.7152 * lineaire(self.g) + 0.0722 * lineaire(self.b)
    }
}

/// Le contraste WCAG 2 entre deux couleurs opaques : de 1 (aucun) à 21 (noir sur blanc).
#[must_use]
pub fn contraste(a: Couleur, b: Couleur) -> f64 {
    let (la, lb) = (a.luminance(), b.luminance());
    let (haut, bas) = if la >= lb { (la, lb) } else { (lb, la) };
    (haut + 0.05) / (bas + 0.05)
}

/// Les douze couleurs d'un mode.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Couleurs {
    par_jeton: [Couleur; 12],
}

impl Couleurs {
    /// La couleur d'un jeton.
    #[must_use]
    pub fn get(&self, jeton: Jeton) -> Couleur {
        self.par_jeton.get(jeton.rang()).copied().unwrap_or(Couleur { r: 0, g: 0, b: 0, a: 255 })
    }
}

/// Un thème lu et vérifié.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Theme {
    /// Son nom, montré à la personne.
    pub nom: String,
    /// Les couleurs du mode clair.
    pub clair: Couleurs,
    /// Les couleurs du mode sombre.
    pub sombre: Couleurs,
    /// La famille des titres (une de [`POLICES`]).
    pub titres: String,
    /// La famille du corps de texte (une de [`POLICES`]).
    pub corps: String,
    /// La version de CE thème (SemVer 2.0 strict), si son auteur l'a écrite (`$extensions` → `version`) ; `None` =
    /// « non versionné ». Jamais la version du format (`theme`, un entier : ce que le Dashboard sait lire).
    pub version: Option<String>,
    /// La chorégraphie de la musique que CE thème déclare (`$extensions` → `choregraphie`), facultative et lue sans jamais
    /// refuser le thème (cf [`crate::choregraphie`]).
    pub choregraphie: Choregraphie,
}

impl Theme {
    /// Les couleurs d'un mode.
    #[must_use]
    pub fn couleurs(&self, mode: Mode) -> &Couleurs {
        match mode {
            Mode::Clair => &self.clair,
            Mode::Sombre => &self.sombre,
        }
    }
}

/// Les contrastes exigés dans chaque mode : (texte, fond, plancher). Les trois premiers sont des textes lus (4,5:1,
/// le plancher AA du texte courant) ; l'accent est une couleur de composant graphique (3:1).
pub const REGLES: [(Jeton, Jeton, f64); 4] = [
    (Jeton::Texte, Jeton::Fond, 4.5),
    (Jeton::Texte, Jeton::Surface, 4.5),
    (Jeton::TexteSecondaire, Jeton::Surface, 4.5),
    (Jeton::Accent, Jeton::Fond, 3.0),
];

/// Pourquoi un thème est refusé. `code` est le code stable que les vecteurs d'or comparent des deux côtés.
#[derive(Debug, Clone, PartialEq)]
pub enum ErreurTheme {
    /// Pas du JSON lisible (grammaire stricte, clé dupliquée…).
    JsonIllisible(String),
    /// Plus de [`TAILLE_MAX`] octets.
    TailleExcessive(usize),
    /// Une structure qui n'est pas celle du format (clé inconnue, groupe manquant, version plus récente…).
    Invalide(String),
    /// Un des douze jetons manque dans un mode.
    JetonManquant {
        /// Le mode.
        mode: Mode,
        /// Le jeton.
        jeton: Jeton,
    },
    /// Une couleur mal écrite (ou translucide là où elle doit être opaque).
    CouleurInvalide {
        /// `mode.jeton`.
        chemin: String,
        /// Ce qui ne va pas.
        raison: String,
    },
    /// Une famille de police qui n'est pas embarquée.
    PoliceRefusee {
        /// `titres` ou `corps`.
        role: &'static str,
        /// La famille demandée.
        nom: String,
    },
    /// Un contraste sous son plancher.
    Contraste {
        /// Le mode.
        mode: Mode,
        /// Le jeton jugé.
        jeton: Jeton,
        /// Le jeton sur lequel il se pose.
        sur: Jeton,
        /// Le contraste mesuré.
        ratio: f64,
        /// Le plancher.
        requis: f64,
    },
}

/// `4,5` : une décimale, virgule française. Le contraste est TRONQUÉ, jamais arrondi : « 4,4 » ne devient pas « 4,5 »
/// sous un plancher de 4,5.
#[must_use]
pub fn ratio_en_texte(ratio: f64) -> String {
    format!("{:.1}", (ratio * 10.0).floor() / 10.0).replace('.', ",")
}

impl ErreurTheme {
    /// Le code stable.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            ErreurTheme::JsonIllisible(_) => "json_illisible",
            ErreurTheme::TailleExcessive(_) => "taille_excessive",
            ErreurTheme::Invalide(_) => "theme_invalide",
            ErreurTheme::JetonManquant { .. } => "theme_jeton_manquant",
            ErreurTheme::CouleurInvalide { .. } => "theme_couleur_invalide",
            ErreurTheme::PoliceRefusee { .. } => "theme_police_refusee",
            ErreurTheme::Contraste { .. } => "theme_contraste_insuffisant",
        }
    }

    /// Tous les codes, pour prouver que chacun a un vecteur d'or.
    pub const CODES: [&'static str; 7] = [
        "json_illisible",
        "taille_excessive",
        "theme_invalide",
        "theme_jeton_manquant",
        "theme_couleur_invalide",
        "theme_police_refusee",
        "theme_contraste_insuffisant",
    ];

    /// La phrase dite à la personne, en français (les mêmes mots que l'hôte).
    #[must_use]
    pub fn phrase(&self) -> String {
        match self {
            ErreurTheme::JsonIllisible(d) => format!("Le thème n'est pas du JSON lisible ({d})."),
            ErreurTheme::TailleExcessive(n) => format!("Le thème dépasse 16 Ko ({n} octets)."),
            ErreurTheme::Invalide(d) => format!("Le thème est mal écrit : {d}."),
            ErreurTheme::JetonManquant { mode, jeton } => {
                format!("Il manque « {} » dans « {} ».", jeton.nom(), mode.nom())
            }
            ErreurTheme::CouleurInvalide { chemin, raison } => {
                format!("La couleur « {chemin} » n'est pas valable : {raison}.")
            }
            ErreurTheme::PoliceRefusee { role, nom } => format!(
                "La police « {nom} » (« {role} ») n'est pas embarquée dans le Dashboard : {}.",
                POLICES.join(", ")
            ),
            ErreurTheme::Contraste { mode, jeton, sur, ratio, requis } => format!(
                "Le contraste de « {} » sur « {} » est de {}:1 en {} ; il en faut au moins {}:1.",
                jeton.nom(),
                sur.nom(),
                ratio_en_texte(*ratio),
                mode.nom(),
                ratio_en_texte(*requis)
            ),
        }
    }
}

impl std::fmt::Display for ErreurTheme {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.phrase())
    }
}

impl std::error::Error for ErreurTheme {}

type Resultat<T> = Result<T, ErreurTheme>;

fn invalide(d: impl Into<String>) -> ErreurTheme {
    ErreurTheme::Invalide(d.into())
}

fn objet<'a>(v: &'a Value, de: &str) -> Resultat<&'a Map<String, Value>> {
    v.as_object().ok_or_else(|| invalide(format!("{de} doit être un objet")))
}

/// Refuse la PREMIÈRE clé (dans l'ordre des octets UTF-8) qui n'est pas permise.
fn cles_permises(m: &Map<String, Value>, permises: &[&str], de: &str) -> Resultat<()> {
    let mut cles: Vec<&String> = m.keys().collect();
    cles.sort_by(|a, b| a.as_bytes().cmp(b.as_bytes()));
    match cles.into_iter().find(|k| !permises.contains(&k.as_str())) {
        Some(inconnue) => Err(invalide(format!("clé inconnue « {inconnue} » dans {de}"))),
        None => Ok(()),
    }
}

fn lire_nom(racine: &Map<String, Value>) -> Resultat<String> {
    let Some(Value::String(nom)) = racine.get("$description") else {
        return Err(invalide("« $description » (le nom du thème) manque ou n'est pas un texte"));
    };
    let n = nom.chars().count();
    if n == 0 || n > BORNE_NOM || nom.chars().any(char::is_control) || nom.trim() != nom {
        return Err(invalide(format!(
            "« $description » doit faire de 1 à {BORNE_NOM} caractères, sans retour à la ligne ni espace aux bords"
        )));
    }
    Ok(nom.clone())
}

/// L'extension du Dashboard : la version du FORMAT (`theme`, obligatoire), facultatives la version de CE thème
/// (`version`, SemVer 2.0 strict) et sa chorégraphie de la musique (`choregraphie`, jamais un refus). Rend ces deux
/// dernières.
fn verifier_extension(racine: &Map<String, Value>) -> Resultat<(Option<String>, Choregraphie)> {
    let Some(ext) = racine.get("$extensions") else {
        return Err(invalide("« $extensions » manque (elle porte la version du format)"));
    };
    let ext = objet(ext, "« $extensions »")?;
    cles_permises(ext, &[EXTENSION], "« $extensions »")?;
    let Some(porte) = ext.get(EXTENSION) else {
        return Err(invalide(format!("« $extensions » doit contenir « {EXTENSION} »")));
    };
    let porte = objet(porte, &format!("« {EXTENSION} »"))?;
    cles_permises(porte, &["choregraphie", "theme", "version"], &format!("« {EXTENSION} »"))?;
    match porte.get("theme").and_then(Value::as_i64) {
        Some(v) if v == VERSION_THEME => {
            let version = crate::semver::lire_facultative(porte.get("version")).map_err(invalide)?;
            Ok((version, choregraphie::lire(porte.get("choregraphie"), choregraphie::Source::Theme)))
        }
        Some(v) if v > VERSION_THEME => Err(invalide(format!(
            "ce thème est d'une version plus récente (v{v}) que celle de ce Dashboard (v{VERSION_THEME})"
        ))),
        _ => Err(invalide(format!("« theme » doit être l'entier {VERSION_THEME}"))),
    }
}

/// `x` entre 0 et 1, arrondi à 8 bits.
fn huit_bits(x: &Value) -> Option<u8> {
    let f = x.as_f64()?;
    if !f.is_finite() || !(0.0..=1.0).contains(&f) {
        return None;
    }
    // `round` : la moitié s'éloigne de zéro, comme `.rounded()` de Swift. Borné ci-dessus : le cast ne peut pas déborder.
    Some((f * 255.0).round() as u8)
}

fn lire_couleur(v: &Value, mode: Mode, jeton: Jeton) -> Resultat<Couleur> {
    let chemin = format!("{}.{}", mode.nom(), jeton.nom());
    let refus = |raison: &str| ErreurTheme::CouleurInvalide { chemin: chemin.clone(), raison: raison.to_string() };
    let Some(jt) = v.as_object() else { return Err(refus("un jeton est un objet « $type » + « $value »")) };
    if jt.keys().any(|k| !["$type", "$value", "$description"].contains(&k.as_str())) {
        return Err(refus("seuls « $type », « $value » et « $description » sont permis"));
    }
    if jt.get("$type").and_then(Value::as_str) != Some("color") {
        return Err(refus("« $type » doit valoir « color »"));
    }
    let Some(valeur) = jt.get("$value").and_then(Value::as_object) else {
        return Err(refus("« $value » doit être un objet (colorSpace, components)"));
    };
    if valeur.keys().any(|k| !["colorSpace", "components", "alpha", "hex"].contains(&k.as_str())) {
        return Err(refus("seuls « colorSpace », « components », « alpha » et « hex » sont permis"));
    }
    if valeur.get("colorSpace").and_then(Value::as_str) != Some("srgb") {
        return Err(refus("« colorSpace » doit valoir « srgb »"));
    }
    let Some(composantes) = valeur.get("components").and_then(Value::as_array).filter(|c| c.len() == 3) else {
        return Err(refus("« components » doit être trois nombres"));
    };
    let mut rvb = [0u8; 3];
    for (case, x) in rvb.iter_mut().zip(composantes) {
        *case = huit_bits(x).ok_or_else(|| refus("chaque composante est un nombre entre 0 et 1"))?;
    }
    let a = match valeur.get("alpha") {
        None => 255,
        Some(x) => huit_bits(x).ok_or_else(|| refus("« alpha » est un nombre entre 0 et 1"))?,
    };
    let couleur = Couleur { r: rvb[0], g: rvb[1], b: rvb[2], a };
    if let Some(h) = valeur.get("hex") {
        let attendu = format!("#{:02X}{:02X}{:02X}", couleur.r, couleur.g, couleur.b);
        let dit = h.as_str().map(str::to_ascii_uppercase);
        if dit.as_deref() != Some(attendu.as_str()) {
            return Err(refus("« hex » dit autre chose que « components »"));
        }
    }
    if jeton.opaque() && a != 255 {
        return Err(refus("cette couleur doit être opaque"));
    }
    Ok(couleur)
}

fn lire_mode(racine: &Map<String, Value>, mode: Mode) -> Resultat<Couleurs> {
    let Some(groupe) = racine.get(mode.nom()) else {
        return Err(invalide(format!("le groupe « {} » manque", mode.nom())));
    };
    let groupe = objet(groupe, &format!("« {} »", mode.nom()))?;
    let noms: Vec<&str> = Jeton::TOUS.iter().map(|j| j.nom()).collect();
    cles_permises(groupe, &noms, &format!("« {} »", mode.nom()))?;
    let mut par_jeton = [Couleur { r: 0, g: 0, b: 0, a: 255 }; 12];
    for jeton in Jeton::TOUS {
        let Some(v) = groupe.get(jeton.nom()) else { return Err(ErreurTheme::JetonManquant { mode, jeton }) };
        if let Some(case) = par_jeton.get_mut(jeton.rang()) {
            *case = lire_couleur(v, mode, jeton)?;
        }
    }
    Ok(Couleurs { par_jeton })
}

fn lire_police(typo: &Map<String, Value>, role: &'static str) -> Resultat<String> {
    let Some(v) = typo.get(role).and_then(Value::as_object) else {
        return Err(invalide(format!("« typo.{role} » manque ou n'est pas un objet")));
    };
    if v.keys().any(|k| !["$type", "$value", "$description"].contains(&k.as_str())) {
        return Err(invalide(format!(
            "seuls « $type », « $value » et « $description » sont permis dans « typo.{role} »"
        )));
    }
    if v.get("$type").and_then(Value::as_str) != Some("fontFamily") {
        return Err(invalide(format!("« typo.{role}.$type » doit valoir « fontFamily »")));
    }
    let Some(nom) = v.get("$value").and_then(Value::as_str) else {
        return Err(invalide(format!("« typo.{role}.$value » doit être UN nom de famille (un texte)")));
    };
    if !POLICES.contains(&nom) {
        return Err(ErreurTheme::PoliceRefusee { role, nom: nom.to_string() });
    }
    Ok(nom.to_string())
}

/// Lit et vérifie un thème : grammaire JSON stricte, structure, couleurs, polices, puis contrastes — dans cet ordre,
/// et le PREMIER refus est celui qu'on rend (le même ordre côté hôte).
///
/// # Errors
/// Le premier refus rencontré, avec son code stable.
pub fn lire(octets: &[u8]) -> Result<Theme, ErreurTheme> {
    let racine = json::lire(octets, TAILLE_MAX).map_err(|e| match e.code {
        CodeErreur::TailleExcessive => ErreurTheme::TailleExcessive(octets.len()),
        _ => ErreurTheme::JsonIllisible(e.detail.unwrap_or_default()),
    })?;
    let racine = objet(&racine, "le thème")?;
    cles_permises(racine, &["$description", "$extensions", "clair", "sombre", "typo"], "le thème")?;
    let nom = lire_nom(racine)?;
    let (version, choregraphie) = verifier_extension(racine)?;
    let clair = lire_mode(racine, Mode::Clair)?;
    let sombre = lire_mode(racine, Mode::Sombre)?;
    let Some(typo) = racine.get("typo") else { return Err(invalide("le groupe « typo » manque")) };
    let typo = objet(typo, "« typo »")?;
    cles_permises(typo, &["titres", "corps"], "« typo »")?;
    let titres = lire_police(typo, "titres")?;
    let corps = lire_police(typo, "corps")?;
    let theme = Theme { nom, clair, sombre, titres, corps, version, choregraphie };
    verifier_contrastes(&theme)?;
    Ok(theme)
}

/// Les contrastes de [`REGLES`], clair puis sombre : le premier qui manque est rendu.
///
/// # Errors
/// [`ErreurTheme::Contraste`].
pub fn verifier_contrastes(theme: &Theme) -> Result<(), ErreurTheme> {
    for mode in Mode::TOUS {
        let c = theme.couleurs(mode);
        for (jeton, sur, requis) in REGLES {
            let ratio = contraste(c.get(jeton), c.get(sur));
            if ratio < requis {
                return Err(ErreurTheme::Contraste { mode, jeton, sur, ratio, requis });
            }
        }
    }
    Ok(())
}
