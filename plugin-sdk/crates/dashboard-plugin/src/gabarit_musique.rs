//! Le GABARIT DE MUSIQUE (V1.7 étape 4) : une composition DÉCLARATIVE des blocs que le Dashboard sait dessiner
//! (pochette, titre, artiste, paroles, onde, contrôles, progression, néon) sur la tuile musique et sur l'ambient. Un
//! gabarit est une DONNÉE : où chaque bloc se pose, quelle place il prend, quelques réglages d'une liste fermée. Jamais du
//! dessin, jamais une image, une police ni une adresse : la boîte reste intacte, comme pour un thème.
//!
//! Forme du fichier (`*.gabarit.json`, 16 Ko au plus) :
//!
//! ```json
//! { "schema": 1, "nom": "Affiche",
//!   "tuile":   [ { "bloc": "pochette", "place": [0, 0, 5, 6], "rayon": 18 },
//!                { "bloc": "titre",    "place": [5, 0, 7, 2], "lignes": 2, "taille": "grand" } ],
//!   "ambient": [ … ] }
//! ```
//!
//! - `place` = `[colonne, ligne, colonnes, lignes]` sur une grille de 12 colonnes × 6 lignes qui couvre la surface.
//!   L'ORDRE du tableau est l'ordre de lecture et de peinture.
//! - Chaque bloc une fois par surface ; aucun bloc posé sur un autre (le néon, un fond de lumière, est la seule
//!   exception) ; le titre est obligatoire (une surface qui ne dit pas ce qui joue n'est pas une surface de musique) ;
//!   l'onde, qui ANIME, n'existe que sur l'ambient.
//! - Une surface que le fichier ne décrit pas garde le dessin du Dashboard ; un fichier qui n'en décrit aucune est refusé.
//! - `version` (V1.9), FACULTATIVE : la version de CE gabarit, en SemVer 2.0 strict (`"1.0.0"`, jamais `v1` ni `1.0`).
//!   Absente, le gabarit est « non versionné » ; écrite et fausse, le refus nomme la version lue et la correction. Ce n'est
//!   JAMAIS `schema`, qui est la version du FORMAT que le Dashboard sait lire.
//! - Les réglages d'un bloc sont une liste FERMÉE ([`Bloc::parametres_permis`]) : une clé inconnue est refusée, jamais
//!   ignorée (un gabarit qui croit régler quelque chose qu'aucun écran ne lit tromperait son auteur).
//!
//! Les MÊMES règles s'appliquent côté hôte (`GabaritMusique.swift`), dans le MÊME ordre de refus, prouvées par
//! `vecteurs/gabarits-musique.json`. Le PREMIER refus est celui qu'on rend.

use serde_json::{Map, Value};

use crate::accesseurs;
use crate::choregraphie::{self, Choregraphie};
use crate::erreur::CodeErreur;
use crate::json;
use crate::texte;

/// Taille d'un fichier de gabarit.
pub const TAILLE_MAX: usize = 16 * 1024;
/// Version du format que ce SDK comprend (`schema`).
pub const VERSION_GABARIT: i64 = 1;
/// Colonnes de la grille.
pub const COLONNES: i64 = 12;
/// Lignes de la grille.
pub const LIGNES: i64 = 6;
/// Longueur du nom d'un gabarit, en caractères.
pub const BORNE_NOM: usize = 40;
/// Rayon des coins d'une pochette, au plus.
pub const RAYON_MAX: i64 = 32;
/// Lignes d'un titre, au plus.
pub const LIGNES_TITRE_MAX: i64 = 3;

/// Les blocs que le Dashboard dessine. Le nom est celui du document ET l'identité du bloc pour le glissement entre la
/// tuile et l'ambient : ne jamais le renommer.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Bloc {
    /// La pochette de l'album.
    Pochette,
    /// Le titre du morceau.
    Titre,
    /// L'artiste.
    Artiste,
    /// Les paroles synchronisées.
    Paroles,
    /// L'onde (réactive au son) : ambient seulement.
    Onde,
    /// Lecture, précédent, suivant (et le volume si la source le règle).
    Controles,
    /// La barre de progression.
    Progression,
    /// Le fond de lumière.
    Neon,
}

impl Bloc {
    /// Les huit blocs, dans l'ordre où le Dashboard les nomme.
    pub const TOUS: [Bloc; 8] = [
        Bloc::Pochette,
        Bloc::Titre,
        Bloc::Artiste,
        Bloc::Paroles,
        Bloc::Onde,
        Bloc::Controles,
        Bloc::Progression,
        Bloc::Neon,
    ];

    /// Le nom du bloc dans le fichier.
    #[must_use]
    pub const fn nom(self) -> &'static str {
        match self {
            Bloc::Pochette => "pochette",
            Bloc::Titre => "titre",
            Bloc::Artiste => "artiste",
            Bloc::Paroles => "paroles",
            Bloc::Onde => "onde",
            Bloc::Controles => "controles",
            Bloc::Progression => "progression",
            Bloc::Neon => "neon",
        }
    }

    fn depuis_nom(nom: &str) -> Option<Bloc> {
        Bloc::TOUS.into_iter().find(|b| b.nom() == nom)
    }

    /// Ce bloc peut-il se poser sur cette surface ? Seule l'onde est restreinte (elle anime).
    #[must_use]
    pub fn permis_sur(self, surface: Surface) -> bool {
        self != Bloc::Onde || surface == Surface::Ambient
    }

    /// Le néon est un fond de lumière : il se pose DERRIÈRE les autres, qui peuvent le recouvrir.
    #[must_use]
    pub fn est_fond(self) -> bool {
        self == Bloc::Neon
    }

    /// Les réglages que ce bloc accepte, dans le fichier.
    #[must_use]
    pub const fn parametres_permis(self) -> &'static [&'static str] {
        match self {
            Bloc::Pochette => &["rayon"],
            Bloc::Titre => &["lignes", "taille"],
            Bloc::Artiste => &["taille"],
            Bloc::Controles => &["volume"],
            Bloc::Progression => &["temps"],
            Bloc::Neon => &["intensite"],
            Bloc::Paroles | Bloc::Onde => &[],
        }
    }
}

/// Une des deux surfaces qui portent un gabarit.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Surface {
    /// La tuile musique du Dashboard (forme héros).
    Tuile,
    /// La page plein cadre.
    Ambient,
}

impl Surface {
    /// Les deux surfaces, dans l'ordre où le fichier est jugé.
    pub const TOUTES: [Surface; 2] = [Surface::Tuile, Surface::Ambient];

    /// Le nom de la surface dans le fichier.
    #[must_use]
    pub const fn nom(self) -> &'static str {
        match self {
            Surface::Tuile => "tuile",
            Surface::Ambient => "ambient",
        }
    }
}

/// Le corps d'un texte.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TailleTexte {
    /// Petit.
    Petit,
    /// Moyen.
    Moyen,
    /// Grand.
    Grand,
}

/// La force du néon.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IntensiteNeon {
    /// Doux.
    Doux,
    /// Normal.
    Normal,
    /// Fort.
    Fort,
}

/// Les réglages d'un bloc : une liste fermée, chacun facultatif (`None` = le choix du Dashboard).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Parametres {
    /// Pochette : rayon des coins, 0 à [`RAYON_MAX`] pt.
    pub rayon: Option<i64>,
    /// Titre : nombre de lignes, 1 à [`LIGNES_TITRE_MAX`].
    pub lignes: Option<i64>,
    /// Titre, artiste : le corps du texte.
    pub taille: Option<TailleTexte>,
    /// Contrôles : le curseur de volume.
    pub volume: Option<bool>,
    /// Progression : les temps écoulé et total sous la barre.
    pub temps: Option<bool>,
    /// Néon : la force de la lumière.
    pub intensite: Option<IntensiteNeon>,
}

/// Un bloc posé sur la grille de sa surface.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Placement {
    /// Le bloc.
    pub bloc: Bloc,
    /// Colonne de départ (0 à 11).
    pub colonne: i64,
    /// Ligne de départ (0 à 5).
    pub ligne: i64,
    /// Largeur en colonnes.
    pub colonnes: i64,
    /// Hauteur en lignes.
    pub lignes: i64,
    /// Ses réglages.
    pub parametres: Parametres,
}

impl Placement {
    /// Deux blocs se recouvrent-ils (cases communes) ?
    #[must_use]
    pub fn recouvre(&self, autre: &Placement) -> bool {
        self.colonne < autre.colonne + autre.colonnes
            && autre.colonne < self.colonne + self.colonnes
            && self.ligne < autre.ligne + autre.lignes
            && autre.ligne < self.ligne + self.lignes
    }
}

/// Un gabarit lu et vérifié.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Gabarit {
    /// Son nom, montré à la personne.
    pub nom: String,
    /// La version de CE gabarit (SemVer 2.0 strict), si son auteur l'a écrite ; `None` = « non versionné ». Jamais le
    /// `schema` (un entier : la version du FORMAT que le Dashboard sait lire).
    pub version: Option<String>,
    /// `None` = la tuile garde le dessin du Dashboard.
    pub tuile: Option<Vec<Placement>>,
    /// `None` = l'ambient garde le dessin du Dashboard.
    pub ambient: Option<Vec<Placement>>,
    /// La chorégraphie de la musique que CE gabarit déclare (`choregraphie` à la racine), facultative et lue sans jamais
    /// refuser le gabarit (cf [`crate::choregraphie`]).
    pub choregraphie: Choregraphie,
}

impl Gabarit {
    /// Les blocs d'une surface, `None` si le fichier ne la décrit pas.
    #[must_use]
    pub fn blocs(&self, surface: Surface) -> Option<&[Placement]> {
        match surface {
            Surface::Tuile => self.tuile.as_deref(),
            Surface::Ambient => self.ambient.as_deref(),
        }
    }
}

/// Pourquoi un gabarit est refusé. `code` est le code stable que les vecteurs d'or comparent des deux côtés.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErreurGabarit {
    /// Pas du JSON lisible (grammaire stricte, clé dupliquée…).
    JsonIllisible(String),
    /// Plus de [`TAILLE_MAX`] octets.
    TailleExcessive(usize),
    /// Une structure qui n'est pas celle du format (clé inconnue, liste vide, nom absent…).
    Invalide(String),
    /// Un `schema` plus récent que celui que ce SDK comprend.
    SchemaTropRecent(i64),
    /// Un nom de bloc que le Dashboard ne dessine pas.
    BlocInconnu(String),
    /// Un bloc qui n'existe pas sur cette surface (l'onde sur la tuile).
    BlocInterdit(Surface, Bloc),
    /// Un bloc posé deux fois sur la même surface.
    BlocEnDouble(Surface, Bloc),
    /// Une `place` mal écrite ou qui sort de la grille.
    PlaceInvalide(Surface, Bloc, String),
    /// Un réglage hors de sa liste fermée ou hors de ses bornes.
    ParametreInvalide(Surface, Bloc, String),
    /// Deux blocs (hors néon) qui se recouvrent.
    Superposition(Surface, Bloc, Bloc),
    /// Une surface sans bloc `titre`.
    TitreManquant(Surface),
}

impl ErreurGabarit {
    /// Tous les codes, pour prouver que chacun a un vecteur d'or.
    pub const CODES: [&'static str; 11] = [
        "json_illisible",
        "taille_excessive",
        "gabarit_invalide",
        "gabarit_schema_trop_recent",
        "gabarit_bloc_inconnu",
        "gabarit_bloc_interdit",
        "gabarit_bloc_en_double",
        "gabarit_place_invalide",
        "gabarit_parametre_invalide",
        "gabarit_superposition",
        "gabarit_titre_manquant",
    ];

    /// Le code stable.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            ErreurGabarit::JsonIllisible(_) => "json_illisible",
            ErreurGabarit::TailleExcessive(_) => "taille_excessive",
            ErreurGabarit::Invalide(_) => "gabarit_invalide",
            ErreurGabarit::SchemaTropRecent(_) => "gabarit_schema_trop_recent",
            ErreurGabarit::BlocInconnu(_) => "gabarit_bloc_inconnu",
            ErreurGabarit::BlocInterdit(..) => "gabarit_bloc_interdit",
            ErreurGabarit::BlocEnDouble(..) => "gabarit_bloc_en_double",
            ErreurGabarit::PlaceInvalide(..) => "gabarit_place_invalide",
            ErreurGabarit::ParametreInvalide(..) => "gabarit_parametre_invalide",
            ErreurGabarit::Superposition(..) => "gabarit_superposition",
            ErreurGabarit::TitreManquant(_) => "gabarit_titre_manquant",
        }
    }

    /// La phrase dite à la personne, en français (les mêmes mots que l'hôte).
    #[must_use]
    pub fn phrase(&self) -> String {
        match self {
            ErreurGabarit::JsonIllisible(d) => format!("Le gabarit n'est pas du JSON lisible ({d})."),
            ErreurGabarit::TailleExcessive(n) => format!("Le gabarit dépasse 16 Ko ({n} octets)."),
            ErreurGabarit::Invalide(d) => format!("Le gabarit est mal écrit : {d}."),
            ErreurGabarit::SchemaTropRecent(v) => format!(
                "Ce gabarit est d'une version plus récente (v{v}) que celle de ce Dashboard (v{VERSION_GABARIT})."
            ),
            ErreurGabarit::BlocInconnu(nom) => {
                let blocs: Vec<&str> = Bloc::TOUS.iter().map(|b| b.nom()).collect();
                format!("Le bloc « {nom} » n'existe pas : {}.", blocs.join(", "))
            }
            ErreurGabarit::BlocInterdit(s, b) => format!(
                "Le bloc « {} » ne se pose pas sur « {} » : l'onde bouge sans cesse, elle reste à l'ambient.",
                b.nom(),
                s.nom()
            ),
            ErreurGabarit::BlocEnDouble(s, b) => {
                format!("Le bloc « {} » est posé deux fois sur « {} ».", b.nom(), s.nom())
            }
            ErreurGabarit::PlaceInvalide(s, b, d) => {
                format!("La place de « {} » sur « {} » n'est pas valable : {d}.", b.nom(), s.nom())
            }
            ErreurGabarit::ParametreInvalide(s, b, d) => {
                format!("Le réglage de « {} » sur « {} » n'est pas valable : {d}.", b.nom(), s.nom())
            }
            ErreurGabarit::Superposition(s, a, b) => format!(
                "Sur « {} », « {} » et « {} » se recouvrent : seuls les blocs néon se posent sous les autres.",
                s.nom(),
                a.nom(),
                b.nom()
            ),
            ErreurGabarit::TitreManquant(s) => {
                format!("Sur « {} », il manque le bloc « titre » : une surface doit dire ce qui joue.", s.nom())
            }
        }
    }
}

impl std::fmt::Display for ErreurGabarit {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.phrase())
    }
}

impl std::error::Error for ErreurGabarit {}

type Resultat<T> = Result<T, ErreurGabarit>;

fn invalide(d: impl Into<String>) -> ErreurGabarit {
    ErreurGabarit::Invalide(d.into())
}

/// Refuse la PREMIÈRE clé (dans l'ordre des octets UTF-8) qui n'est pas permise.
fn cles_permises(m: &Map<String, Value>, permises: &[&str], de: &str) -> Resultat<()> {
    let mut cles: Vec<&String> = m.keys().collect();
    cles.sort_by(|a, b| a.as_bytes().cmp(b.as_bytes()));
    match cles.into_iter().find(|k| !permises.contains(&k.as_str())) {
        Some(inconnue) => Err(invalide(format!("clé inconnue « {} » dans {de}", texte::extrait(inconnue, 40)))),
        None => Ok(()),
    }
}

/// Lit et vérifie un gabarit : grammaire JSON stricte, structure, puis chaque surface (tuile, ambient) bloc par bloc,
/// puis les superpositions, puis le titre — dans cet ordre, et le PREMIER refus est celui qu'on rend (le même ordre côté
/// hôte).
///
/// # Errors
/// Le premier refus rencontré, avec son code stable.
pub fn lire(octets: &[u8]) -> Result<Gabarit, ErreurGabarit> {
    let arbre = json::lire(octets, TAILLE_MAX).map_err(|e| match e.code {
        CodeErreur::TailleExcessive => ErreurGabarit::TailleExcessive(octets.len()),
        _ => ErreurGabarit::JsonIllisible(e.detail.unwrap_or_default()),
    })?;
    let Value::Object(racine) = arbre else { return Err(invalide("le gabarit doit être un objet")) };
    cles_permises(&racine, &["schema", "nom", "version", "tuile", "ambient", "choregraphie"], "le gabarit")?;

    let Some(brut) = racine.get("schema") else { return Err(invalide("« schema » manque")) };
    let Some(schema) = accesseurs::entier(Some(brut)).filter(|&n| n >= 1) else {
        return Err(invalide("« schema » doit être un entier d'au moins 1"));
    };
    if schema > VERSION_GABARIT {
        return Err(ErreurGabarit::SchemaTropRecent(schema));
    }

    let nom = texte::assainir_ligne(accesseurs::chaine(racine.get("nom")).unwrap_or(""), BORNE_NOM);
    if nom.is_empty() {
        return Err(invalide("« nom » manque ou n'est pas un texte"));
    }
    // La version de CE gabarit : facultative (les fichiers de la personne existent déjà), SemVer 2.0 strict quand elle est écrite.
    let version = crate::semver::lire_facultative(racine.get("version")).map_err(invalide)?;

    let tuile = lire_surface(racine.get("tuile"), Surface::Tuile)?;
    let ambient = lire_surface(racine.get("ambient"), Surface::Ambient)?;
    if tuile.is_none() && ambient.is_none() {
        return Err(invalide("ni « tuile » ni « ambient » : il n'y a rien à poser"));
    }
    // La chorégraphie en dernier, et jamais un refus : le gabarit est déjà jugé valable.
    let choregraphie = choregraphie::lire(racine.get("choregraphie"), choregraphie::Source::Gabarit);
    Ok(Gabarit { nom, version, tuile, ambient, choregraphie })
}

fn lire_surface(brut: Option<&Value>, surface: Surface) -> Resultat<Option<Vec<Placement>>> {
    let Some(brut) = brut else { return Ok(None) };
    let Some(liste) = brut.as_array() else {
        return Err(invalide(format!("« {} » doit être une liste de blocs", surface.nom())));
    };
    if liste.is_empty() {
        return Err(invalide(format!("« {} » est vide : sans titre, elle ne dit pas ce qui joue", surface.nom())));
    }
    let mut posees: Vec<Placement> = Vec::with_capacity(liste.len());
    for entree in liste {
        let Some(o) = entree.as_object() else {
            return Err(invalide(format!("chaque bloc de « {} » est un objet", surface.nom())));
        };
        let bloc = lire_bloc(o, surface)?;
        if posees.iter().any(|p| p.bloc == bloc) {
            return Err(ErreurGabarit::BlocEnDouble(surface, bloc));
        }
        let (colonne, ligne, colonnes, lignes) = lire_place(o, bloc, surface)?;
        let parametres = lire_parametres(o, bloc, surface)?;
        posees.push(Placement { bloc, colonne, ligne, colonnes, lignes, parametres });
    }
    // Aucun bloc sur un autre : le premier couple (dans l'ordre du document) qui se recouvre, hors néon.
    for (i, a) in posees.iter().enumerate().filter(|(_, a)| !a.bloc.est_fond()) {
        if let Some(b) = posees.iter().skip(i + 1).find(|b| !b.bloc.est_fond() && a.recouvre(b)) {
            return Err(ErreurGabarit::Superposition(surface, a.bloc, b.bloc));
        }
    }
    if !posees.iter().any(|p| p.bloc == Bloc::Titre) {
        return Err(ErreurGabarit::TitreManquant(surface));
    }
    Ok(Some(posees))
}

fn lire_bloc(o: &Map<String, Value>, surface: Surface) -> Resultat<Bloc> {
    let mut permises: Vec<&str> = vec!["bloc", "place"];
    permises.extend(Bloc::TOUS.iter().flat_map(|b| b.parametres_permis().iter().copied()));
    let Some(nom) = accesseurs::chaine(o.get("bloc")) else {
        return Err(invalide(format!("un bloc de « {} » n'a pas de « bloc »", surface.nom())));
    };
    let Some(bloc) = Bloc::depuis_nom(nom) else { return Err(ErreurGabarit::BlocInconnu(texte::extrait(nom, 40))) };
    // Une clé qu'aucun bloc ne connaît est refusée tout de suite ; une clé d'un AUTRE bloc l'est au paramètre.
    cles_permises(o, &permises, &format!("le bloc « {} »", bloc.nom()))?;
    if !bloc.permis_sur(surface) {
        return Err(ErreurGabarit::BlocInterdit(surface, bloc));
    }
    Ok(bloc)
}

fn lire_place(o: &Map<String, Value>, bloc: Bloc, surface: Surface) -> Resultat<(i64, i64, i64, i64)> {
    let refus = |d: &str| ErreurGabarit::PlaceInvalide(surface, bloc, d.to_string());
    let forme = "« place » est [colonne, ligne, colonnes, lignes], quatre entiers";
    let Some(brut) = accesseurs::tableau(o.get("place")).filter(|t| t.len() == 4) else { return Err(refus(forme)) };
    let entiers: Vec<i64> = brut.iter().filter_map(|v| accesseurs::entier(Some(v))).collect();
    let [c, l, w, h] = entiers.as_slice() else { return Err(refus(forme)) };
    let (c, l, w, h) = (*c, *l, *w, *h);
    if w < 1 || h < 1 {
        return Err(refus("un bloc prend au moins une case en largeur et en hauteur"));
    }
    // `c <= COLONNES - w` et non `c + w <= COLONNES` : un fichier qui écrit 9223372036854775807 ferait déborder la somme.
    if c < 0 || l < 0 || c > COLONNES - w || l > LIGNES - h {
        return Err(refus(&format!("la grille a {COLONNES} colonnes et {LIGNES} lignes, le bloc en sortirait")));
    }
    Ok((c, l, w, h))
}

fn lire_parametres(o: &Map<String, Value>, bloc: Bloc, surface: Surface) -> Resultat<Parametres> {
    let refus = |d: &str| ErreurGabarit::ParametreInvalide(surface, bloc, d.to_string());
    // Dans l'ordre des octets UTF-8 : le même premier refus des deux côtés.
    let mut cles: Vec<&String> = o.keys().filter(|k| k.as_str() != "bloc" && k.as_str() != "place").collect();
    cles.sort_by(|a, b| a.as_bytes().cmp(b.as_bytes()));
    if let Some(etrangere) = cles.into_iter().find(|k| !bloc.parametres_permis().contains(&k.as_str())) {
        return Err(refus(&format!("« {etrangere} » ne s'applique pas à ce bloc")));
    }
    let mut p = Parametres::default();
    if let Some(brut) = o.get("rayon") {
        let n = accesseurs::entier(Some(brut)).filter(|n| (0..=RAYON_MAX).contains(n));
        p.rayon = Some(n.ok_or_else(|| refus(&format!("« rayon » est un entier de 0 à {RAYON_MAX}")))?);
    }
    if let Some(brut) = o.get("lignes") {
        let n = accesseurs::entier(Some(brut)).filter(|n| (1..=LIGNES_TITRE_MAX).contains(n));
        p.lignes = Some(n.ok_or_else(|| refus(&format!("« lignes » est un entier de 1 à {LIGNES_TITRE_MAX}")))?);
    }
    if let Some(brut) = o.get("taille") {
        p.taille = Some(match accesseurs::chaine(Some(brut)) {
            Some("petit") => TailleTexte::Petit,
            Some("moyen") => TailleTexte::Moyen,
            Some("grand") => TailleTexte::Grand,
            _ => return Err(refus("« taille » est petit, moyen ou grand")),
        });
    }
    if let Some(brut) = o.get("volume") {
        p.volume = Some(brut.as_bool().ok_or_else(|| refus("« volume » est true ou false"))?);
    }
    if let Some(brut) = o.get("temps") {
        p.temps = Some(brut.as_bool().ok_or_else(|| refus("« temps » est true ou false"))?);
    }
    if let Some(brut) = o.get("intensite") {
        p.intensite = Some(match accesseurs::chaine(Some(brut)) {
            Some("doux") => IntensiteNeon::Doux,
            Some("normal") => IntensiteNeon::Normal,
            Some("fort") => IntensiteNeon::Fort,
            _ => return Err(refus("« intensite » est doux, normal ou fort")),
        });
    }
    Ok(p)
}
