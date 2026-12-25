//! La maison, PURE : des octets que Home Assistant a rendus à ce que la carte montre (les objets pilotables et leur liste
//! de repli). Rien ici ne lit le réseau.
//!
//! Les deux lectures ont la même forme : le modèle du manifeste rend des entités écrites comme `/api/states` les écrit
//! (`entity_id`, `state`, `attributes`), avec leur pièce en plus et les attributs utiles seulement.
//!
//! Un attribut se lit dans un `Value` : Home Assistant en change le type selon l'intégration (une luminosité `null` quand
//! la lampe est éteinte). Un type inattendu est IGNORÉ, jamais une raison de faire tomber l'entité, encore moins la maison.
//!
//! L'ordre : ce qui demande un regard d'abord (allumé, ouvert à qui veut, en lecture), puis l'ordre des pièces. Le contrat
//! montre vingt-quatre éléments au plus ; ce qui n'y tient pas se COMPTE dans le titre, jamais en silence.

use std::collections::BTreeMap;

use dashboard_plugin_pdk::contrat::riche::{MAX_ELEMENTS, entite_valide, nom_icone};
use dashboard_plugin_pdk::contrat::texte::borne;
use dashboard_plugin_pdk::prelude::*;
use serde_json::Value;

/// Les commandes du manifeste que la carte cite. Une seule écriture : un test confronte chacune au manifeste.
pub mod commandes {
    /// Allume, éteint, ouvre ou ferme : une commande par famille. Un service de Home Assistant n'agit que sur la sienne, et
    /// `homeassistant.toggle`, qui agit sur toutes, n'est pas permis à une commande sur l'appareil touché.
    #[must_use]
    pub fn basculer(domaine: &str) -> &'static str {
        match domaine {
            "light" => "toggle_light",
            "input_boolean" => "toggle_helper",
            "fan" => "toggle_fan",
            "cover" => "toggle_cover",
            _ => "toggle_switch",
        }
    }
    /// La luminosité d'une lampe (0 à 100).
    pub const LUMINOSITE: &str = "dim";
    /// L'ouverture d'un volet (0 à 100).
    pub const OUVERTURE: &str = "position";
    /// La consigne d'un thermostat, en degrés Celsius.
    pub const CONSIGNE: &str = "temperature";
    /// Lecture ou pause.
    pub const LECTURE: &str = "play_pause";
    /// Lance une ambiance.
    pub const AMBIANCE: &str = "activate";
    /// Verrouille.
    pub const VERROUILLER: &str = "lock";
    /// Déverrouille.
    pub const DEVERROUILLER: &str = "unlock";
}

/// Les consignes que la commande du manifeste accepte. Hors d'elles (une maison en degrés Fahrenheit), le thermostat se
/// montre sans réglage : envoyer 20 quand la maison attend 68 couperait le chauffage.
const CONSIGNES: std::ops::RangeInclusive<f64> = 5.0..=35.0;

/// Une entité telle que Home Assistant la dit.
#[derive(Debug, Clone, PartialEq)]
pub struct Appareil {
    /// Son identifiant (`light.kitchen`), déjà jugé.
    pub entite: String,
    /// Le nom de sa pièce.
    pub piece: Option<String>,
    /// Son état brut (`on`, `21.5`, `unavailable`).
    pub etat: String,
    attributs: Value,
}

impl Appareil {
    fn depuis(v: &Value) -> Option<Appareil> {
        let entite = v.get("entity_id").and_then(Value::as_str).filter(|e| entite_valide(e))?.to_owned();
        let etat = v.get("state").and_then(Value::as_str)?.to_owned();
        let piece = v.get("area").and_then(Value::as_str).map(str::trim).filter(|p| !p.is_empty()).map(str::to_owned);
        Some(Appareil { entite, piece, etat, attributs: v.get("attributes").cloned().unwrap_or(Value::Null) })
    }

    /// La famille : ce qui précède le point.
    #[must_use]
    pub fn domaine(&self) -> &str {
        self.entite.split_once('.').map_or("", |(d, _)| d)
    }

    fn texte(&self, nom: &str) -> Option<&str> {
        self.attributs.get(nom).and_then(Value::as_str).map(str::trim).filter(|t| !t.is_empty())
    }

    fn nombre(&self, nom: &str) -> Option<f64> {
        self.attributs.get(nom).and_then(Value::as_f64).filter(|n| n.is_finite())
    }

    /// Son nom, ou son identifiant.
    #[must_use]
    pub fn nom(&self) -> &str {
        self.texte("friendly_name").unwrap_or(&self.entite)
    }
}

/// Ce que Home Assistant a rendu.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Maison {
    /// Les pièces, dans l'ordre de Home Assistant.
    pub pieces: Vec<String>,
    /// Les entités lues.
    pub appareils: Vec<Appareil>,
}

impl Maison {
    /// Lit la réponse du modèle du manifeste : `{"rooms": […], "entities": […]}`.
    ///
    /// # Errors
    /// La phrase de la carte quand la réponse n'a pas cette forme.
    pub fn du_modele(corps: &[u8]) -> Result<Maison, String> {
        let v: Value = serde_json::from_slice(corps).map_err(|_| ILLISIBLE.to_owned())?;
        let entites = v.get("entities").and_then(Value::as_array).ok_or(ILLISIBLE)?;
        let pieces = v.get("rooms").and_then(Value::as_array).into_iter().flatten();
        Ok(Maison {
            pieces: pieces.filter_map(Value::as_str).map(str::trim).map(str::to_owned).collect(),
            appareils: entites.iter().filter_map(Appareil::depuis).collect(),
        })
    }

    /// Lit la réponse de `GET /api/states` : une liste d'états, sans pièce.
    ///
    /// # Errors
    /// La phrase de la carte quand la réponse n'est pas une liste.
    pub fn des_etats(corps: &[u8]) -> Result<Maison, String> {
        let v: Value = serde_json::from_slice(corps).map_err(|_| ILLISIBLE.to_owned())?;
        let entites = v.as_array().ok_or(ILLISIBLE)?;
        Ok(Maison { pieces: Vec::new(), appareils: entites.iter().filter_map(Appareil::depuis).collect() })
    }
}

const ILLISIBLE: &str = "Home Assistant's answer can't be read: is this address really its own?";

/// Ce que la carte montre.
#[derive(Debug, Clone, PartialEq)]
pub struct Carte {
    /// Ok, ou Warn quand il n'y a rien à montrer.
    pub statut: Statut,
    /// La liste de repli (douze lignes au plus).
    pub liste: DonneesListe,
    /// Les objets que Muro dessine et pilote.
    pub elements: Vec<ElementRiche>,
}

/// Le rang d'un élément : ce qui demande un regard, puis le reste, puis ce qui ne répond pas.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Rang {
    Actif,
    Calme,
    Muet,
}

/// Compose la carte. `voulues` : les pièces à montrer, dans l'ordre voulu ; vide, toutes.
///
/// # Errors
/// La phrase de la carte quand une pièce demandée n'existe pas : l'ignorer montrerait une maison incomplète sans le dire.
pub fn carte(maison: &Maison, voulues: &[String]) -> Result<Carte, String> {
    let ordre: Vec<String> =
        if voulues.is_empty() { maison.pieces.as_slice() } else { voulues }.iter().map(|p| p.to_lowercase()).collect();
    if let Some(inconnue) = voulues.iter().find(|v| !maison.pieces.iter().any(|p| p.to_lowercase() == v.to_lowercase()))
    {
        return Err(phrase_piece_inconnue(inconnue, &maison.pieces));
    }
    let place = |piece: Option<&str>| {
        piece.map(str::to_lowercase).and_then(|p| ordre.iter().position(|o| *o == p)).unwrap_or(usize::MAX)
    };

    let mut climats: BTreeMap<&str, Climat> = BTreeMap::new();
    let mut tries: Vec<(Rang, usize, u8, ElementRiche)> = Vec::new();
    for a in &maison.appareils {
        let position = place(a.piece.as_deref());
        if !voulues.is_empty() && position == usize::MAX {
            continue;
        }
        if a.domaine() == "sensor" {
            // Un capteur sans pièce ne dit pas ce qu'il mesure (le frigo ? un processeur ?) : il ne se montre pas.
            if let Some(piece) = a.piece.as_deref() {
                climats.entry(piece).or_default().noter(a);
            }
        } else if let Some((rang, genre, element)) = element(a) {
            tries.push((rang, position, genre, element));
        }
    }
    for (piece, climat) in &climats {
        if let Some(e) = climat.element(piece) {
            tries.push((Rang::Calme, place(Some(piece)), GENRE_CLIMAT, e));
        }
    }
    tries.sort_by(|a, b| {
        (a.0, a.1, a.2)
            .cmp(&(b.0, b.1, b.2))
            .then_with(|| a.3.libelle.cmp(&b.3.libelle))
            .then_with(|| a.3.id.cmp(&b.3.id))
    });

    let en_trop = tries.len().saturating_sub(MAX_ELEMENTS);
    let elements: Vec<ElementRiche> = tries.into_iter().take(MAX_ELEMENTS).map(|(.., e)| e).collect();
    let titre = if en_trop == 0 { "Home".to_owned() } else { format!("Home, {en_trop} more not shown") };
    let (statut, lignes) = if elements.is_empty() {
        (Statut::Warn, vec![ligne("No device to show", None)])
    } else {
        (Statut::Ok, elements.iter().take(borne::LIGNES).map(|e| ligne(&e.libelle, Some(&valeur_de(e)))).collect())
    };
    Ok(Carte { statut, liste: DonneesListe { titre: Some(titre), lignes }, elements })
}

fn phrase_piece_inconnue(inconnue: &str, pieces: &[String]) -> String {
    let connues: Vec<String> = pieces.iter().take(6).map(|p| couper(p, borne::RICHE_PIECE)).collect();
    if connues.is_empty() {
        return "Home Assistant has no room yet: create its areas, or clear “Rooms to show”".to_owned();
    }
    format!("no room called “{}” in Home Assistant. Its rooms: {}", couper(inconnue, 40), connues.join(", "))
}

/// Les genres dans une pièce, dans leur ordre d'affichage.
const GENRE_CLIMAT: u8 = 0;

/// La température et l'humidité d'une pièce : le premier capteur de chacune, dans l'ordre de Home Assistant.
#[derive(Debug, Clone, Default)]
struct Climat {
    temperature: Option<(f64, String, String)>,
    humidite: Option<(f64, String)>,
}

impl Climat {
    fn noter(&mut self, a: &Appareil) {
        let Some(valeur) = a.etat.trim().parse::<f64>().ok().filter(|v| v.is_finite()) else { return };
        let dixieme = (valeur * 10.0).round() / 10.0;
        match a.texte("device_class") {
            Some("temperature") if self.temperature.is_none() => {
                let unite = couper(a.texte("unit_of_measurement").unwrap_or("°C"), borne::UNITE);
                self.temperature = Some((dixieme, unite, a.entite.clone()));
            }
            Some("humidity") if self.humidite.is_none() => self.humidite = Some((valeur.round(), a.entite.clone())),
            _ => {}
        }
    }

    fn element(&self, piece: &str) -> Option<ElementRiche> {
        // Une tuile suit UNE entité en direct : la température quand il y en a une, elle bouge et se lit la première.
        let (libelle, icone, etat, entite) = match (&self.temperature, &self.humidite) {
            (Some((t, unite, entite)), Some((h, _))) => (
                "Temperature",
                "thermometer.medium",
                EtatAccessoire::Texte(couper(&format!("{t}\u{a0}{unite}, {h}\u{a0}%"), borne::RICHE_ETAT)),
                entite,
            ),
            (Some((t, unite, entite)), None) => (
                "Temperature",
                "thermometer.medium",
                EtatAccessoire::Valeur { valeur: *t, unite: Some(unite.clone()) },
                entite,
            ),
            (None, Some((h, entite))) => (
                "Humidity",
                "humidity.fill",
                EtatAccessoire::Valeur { valeur: *h, unite: Some("%".to_owned()) },
                entite,
            ),
            (None, None) => return None,
        };
        let genre = accessoire(icone, etat, Teinte::Ok, None);
        Some(nouvel_element(entite, libelle, Some(piece), genre, None, None))
    }
}

/// Le dessin d'une entité, avant son nom et sa pièce.
struct Dessin {
    rang: Rang,
    genre: Genre,
    basculer: Option<&'static str>,
    regler: Option<&'static str>,
}

impl Dessin {
    /// Un dessin sans geste direct : ses gestes, s'il en a, sont ses contrôles.
    fn seul(rang: Rang, genre: Genre) -> Dessin {
        Dessin { rang, genre, basculer: None, regler: None }
    }
}

/// L'élément d'une entité, avec son rang et sa place parmi les genres de sa pièce. `None` : rien à montrer.
fn element(a: &Appareil) -> Option<(Rang, u8, ElementRiche)> {
    let (ordre, icone) = match a.domaine() {
        "light" => (1, "generique"),
        "switch" | "input_boolean" => (2, "powerplug.fill"),
        "fan" => (3, "fan.fill"),
        "cover" if est_une_porte(a) => (4, "door.left.hand.closed"),
        "cover" => (4, "generique"),
        "climate" => (5, "thermometer.medium"),
        "lock" => (6, "lock.fill"),
        "media_player" => (7, if a.texte("device_class") == Some("tv") { "tv.fill" } else { "hifispeaker.fill" }),
        "scene" => (8, "sparkles"),
        _ => return None,
    };
    let dessin = match (a.domaine(), a.etat.as_str()) {
        // Une ambiance indisponible n'a rien à lancer. `unknown` veut dire « jamais lancée » : elle se montre.
        ("scene", "unavailable") => return None,
        ("scene", _) => {
            Dessin::seul(Rang::Calme, mot(icone, "Scene", Teinte::Inactif, Some(action(commandes::AMBIANCE, false))))
        }
        // Un lecteur éteint n'a rien à dire ni à piloter : seuls ceux qui jouent, ou qui sont en pause, se montrent.
        ("media_player", etat @ ("playing" | "paused")) => {
            let joue = etat == "playing";
            Dessin::seul(
                rang(joue),
                mot(icone, &majuscule(etat), teinte(joue), Some(bascule(commandes::LECTURE, joue))),
            )
        }
        ("media_player", _) => return None,
        (_, "unavailable" | "unknown") => Dessin::seul(Rang::Muet, mot(icone, "Unavailable", Teinte::Alerte, None)),
        ("light", etat) => lampe(a, etat == "on"),
        ("fan", etat) => {
            let actif = etat == "on";
            let bascule = bascule(commandes::basculer("fan"), actif);
            Dessin::seul(rang(actif), mot(icone, if actif { "On" } else { "Off" }, teinte(actif), Some(bascule)))
        }
        ("cover", etat) => volet(a, icone, etat),
        ("climate", etat) => thermostat(a, icone, etat),
        ("lock", etat) => serrure(etat),
        (_, etat) => {
            let allume = etat == "on";
            let genre = Genre::Interrupteur { allume };
            Dessin { rang: rang(allume), genre, basculer: Some(commandes::basculer(a.domaine())), regler: None }
        }
    };
    let e = nouvel_element(&a.entite, a.nom(), a.piece.as_deref(), dessin.genre, dessin.basculer, dessin.regler);
    Some((dessin.rang, ordre, e))
}

fn lampe(a: &Appareil, allume: bool) -> Dessin {
    if !reglable(a) {
        let genre = Genre::Interrupteur { allume };
        return Dessin { rang: rang(allume), genre, basculer: Some(commandes::basculer("light")), regler: None };
    }
    let genre = Genre::Variateur {
        variantes: Variante::TOUTES.to_vec(),
        allume,
        niveau: if allume { a.nombre("brightness").map_or(100, pourcent) } else { 0 },
        couleur: if allume { couleur(a) } else { None },
    };
    let (basculer, regler) = (Some(commandes::basculer("light")), Some(commandes::LUMINOSITE));
    Dessin { rang: rang(allume), genre, basculer, regler }
}

/// Un garage, un portail ou une porte : ce qui laisse entrer chez soi.
fn est_une_porte(a: &Appareil) -> bool {
    matches!(a.texte("device_class"), Some("garage" | "gate" | "door"))
}

fn volet(a: &Appareil, icone: &str, etat: &str) -> Dessin {
    let ouvert = etat != "closed";
    if est_une_porte(a) {
        // Un toucher de trop ouvrirait la maison : toujours une confirmation, et jamais le curseur d'un volet, qui n'en
        // demande pas.
        let genre = mot(icone, &majuscule(etat), alerte(ouvert), Some(action(commandes::basculer("cover"), true)));
        return Dessin::seul(rang(ouvert), genre);
    }
    if let Some(p) = a.nombre("current_position").filter(|p| (0.0..=100.0).contains(p)) {
        let genre = Genre::Volet { ouverture: entier_0_100(p) };
        let (basculer, regler) = (Some(commandes::basculer("cover")), Some(commandes::OUVERTURE));
        return Dessin { rang: Rang::Calme, genre, basculer, regler };
    }
    let bascule = bascule(commandes::basculer("cover"), ouvert);
    Dessin::seul(Rang::Calme, mot(icone, &majuscule(etat), teinte(ouvert), Some(bascule)))
}

fn thermostat(a: &Appareil, icone: &str, etat: &str) -> Dessin {
    let mesure = a.nombre("current_temperature");
    if let Some(consigne) = a.nombre("temperature").filter(|t| CONSIGNES.contains(t)) {
        let genre = Genre::Thermostat { consigne, mesure, bornes: None };
        return Dessin { rang: Rang::Calme, genre, basculer: None, regler: Some(commandes::CONSIGNE) };
    }
    let etat = match mesure {
        Some(valeur) => EtatAccessoire::Valeur { valeur, unite: Some("°".to_owned()) },
        None => EtatAccessoire::Texte(couper(&majuscule(etat), borne::RICHE_ETAT)),
    };
    Dessin::seul(Rang::Calme, accessoire(icone, etat, Teinte::Ok, None))
}

/// Une serrure confirme toujours, dans les deux sens. En mouvement ou coincée, elle ne se pilote pas d'un mur.
fn serrure(etat: &str) -> Dessin {
    let (icone, teinte, commande) = match etat {
        "locked" => ("lock.fill", Teinte::Ok, Some(commandes::DEVERROUILLER)),
        "jammed" => ("lock.fill", Teinte::Danger, None),
        "unlocked" | "open" => ("lock.open.fill", Teinte::Alerte, Some(commandes::VERROUILLER)),
        _ => ("lock.open.fill", Teinte::Alerte, None),
    };
    let genre = mot(icone, &majuscule(etat), teinte, commande.map(|c| action(c, true)));
    Dessin::seul(rang(etat != "locked"), genre)
}

fn rang(actif: bool) -> Rang {
    if actif { Rang::Actif } else { Rang::Calme }
}

fn bascule(commande: &str, actif: bool) -> Controle {
    Controle::Bascule { commande: commande.to_owned(), actif }
}

fn action(commande: &str, confirmer: bool) -> Controle {
    Controle::Action { commande: commande.to_owned(), libelle: None, confirmer }
}

fn nouvel_element(
    entite: &str,
    nom: &str,
    piece: Option<&str>,
    genre: Genre,
    basculer: Option<&str>,
    regler: Option<&str>,
) -> ElementRiche {
    ElementRiche {
        id: identifiant(entite),
        libelle: couper(nom, borne::RICHE_LIBELLE),
        piece: piece.map(|p| couper(p, borne::RICHE_PIECE)),
        genre,
        basculer: basculer.map(str::to_owned),
        regler: regler.map(str::to_owned),
        entite: Some(entite.to_owned()),
        refus: None,
    }
}

/// L'identifiant d'un élément : son entité, réécrite dans l'alphabet du contrat (32 caractères au plus). STABLE d'une
/// lecture à l'autre, sinon la tuile renaîtrait à chaque relecture. Une entité trop longue finit par son empreinte : deux
/// entités de même début ne se confondent pas.
#[must_use]
pub fn identifiant(entite: &str) -> String {
    let id = entite.replace('.', "_");
    if id.len() <= 32 && id.starts_with(|c: char| c.is_ascii_lowercase()) {
        return id;
    }
    // FNV-1a : pas un secret, seulement une écriture courte et stable.
    let h = entite.bytes().fold(0xcbf2_9ce4_8422_2325_u64, |h, o| (h ^ u64::from(o)).wrapping_mul(0x0100_0000_01b3));
    format!("e{}_{h:016x}", id.chars().take(14).collect::<String>())
}

fn accessoire(icone: &str, etat: EtatAccessoire, teinte: Teinte, controle: Option<Controle>) -> Genre {
    let icone = nom_icone(Some(icone)).to_owned();
    Genre::Accessoire(Accessoire { icone, etat, teinte, controles: controle.into_iter().collect() })
}

/// Un accessoire dont l'état se dit en un mot.
fn mot(icone: &str, etat: &str, teinte: Teinte, controle: Option<Controle>) -> Genre {
    accessoire(icone, EtatAccessoire::Texte(couper(etat, borne::RICHE_ETAT)), teinte, controle)
}

fn teinte(actif: bool) -> Teinte {
    if actif { Teinte::Actif } else { Teinte::Inactif }
}

fn alerte(ouvert: bool) -> Teinte {
    if ouvert { Teinte::Alerte } else { Teinte::Ok }
}

/// Une lampe se règle si l'un de ses modes de couleur n'est pas le simple tout ou rien. Sans la liste des modes (une
/// intégration ancienne), une luminosité écrite suffit à le dire.
fn reglable(a: &Appareil) -> bool {
    match a.attributs.get("supported_color_modes").and_then(Value::as_array) {
        Some(modes) => modes.iter().filter_map(Value::as_str).any(|m| !matches!(m, "onoff" | "unknown")),
        None => a.nombre("brightness").is_some(),
    }
}

/// La luminosité de Home Assistant (0 à 255) en pour cent. Une lampe allumée n'est jamais à 0 : au plus bas, 1.
fn pourcent(brightness: f64) -> u8 {
    entier_0_100(brightness / 255.0 * 100.0).max(1)
}

#[allow(clippy::cast_possible_truncation, clippy::cast_sign_loss)]
fn entier_0_100(v: f64) -> u8 {
    // Borné juste avant : ni troncature ni signe perdu.
    v.round().clamp(0.0, 100.0) as u8
}

/// La couleur d'une lampe allumée : son blanc quand Home Assistant en donne la température (il ne l'écrit que dans ce
/// mode), sinon son rouge-vert-bleu. Rien hors des bornes du contrat.
fn couleur(a: &Appareil) -> Option<Couleur> {
    if let Some(k) = a.attributs.get("color_temp_kelvin").and_then(Value::as_u64) {
        return u16::try_from(k).ok().filter(|k| (1000..=10_000).contains(k)).map(Couleur::Kelvin);
    }
    let canaux: Vec<u8> = a
        .attributs
        .get("rgb_color")?
        .as_array()?
        .iter()
        .map(|v| v.as_u64().and_then(|n| u8::try_from(n).ok()))
        .collect::<Option<_>>()?;
    canaux.try_into().ok().map(Couleur::Rgb)
}

fn ligne(texte: &str, valeur: Option<&str>) -> Ligne {
    Ligne {
        texte: couper(texte, borne::LIGNE_TEXTE),
        valeur: valeur.map(|v| couper(v, borne::LIGNE_VALEUR)),
        statut: None,
        places: Vec::new(),
    }
}

/// L'état d'un élément dans la liste de repli.
fn valeur_de(e: &ElementRiche) -> String {
    let marche = |allume: bool| if allume { "On" } else { "Off" }.to_owned();
    match &e.genre {
        Genre::Variateur { allume: true, niveau, .. } => format!("{niveau}\u{a0}%"),
        Genre::Variateur { allume: false, .. } => marche(false),
        Genre::Interrupteur { allume } => marche(*allume),
        Genre::Thermostat { consigne, .. } => format!("{consigne}\u{a0}°C"),
        Genre::Volet { ouverture: 0 } => "Closed".to_owned(),
        Genre::Volet { ouverture } => format!("{ouverture}\u{a0}% open"),
        Genre::Accessoire(a) => match &a.etat {
            EtatAccessoire::Texte(t) => t.clone(),
            EtatAccessoire::Valeur { valeur, unite } => {
                format!("{valeur}\u{a0}{}", unite.as_deref().unwrap_or_default()).trim_end().to_owned()
            }
        },
        _ => String::new(),
    }
}

/// `heat_cool` → `Heat cool`.
fn majuscule(etat: &str) -> String {
    let mut lettres = etat.chars();
    let debut: String = lettres.next().into_iter().flat_map(char::to_uppercase).collect();
    format!("{debut}{}", lettres.as_str().replace('_', " "))
}

/// Un texte qui tient en `max` caractères, « … » compris.
#[must_use]
pub fn couper(texte: &str, max: usize) -> String {
    if texte.chars().count() <= max {
        return texte.to_owned();
    }
    let garde: String = texte.chars().take(max.saturating_sub(1)).collect();
    format!("{}…", garde.trim_end())
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used, clippy::indexing_slicing, clippy::float_cmp)]

    use super::*;
    use serde_json::json;

    #[allow(clippy::needless_pass_by_value)] // chaque appel écrit ses attributs sur place
    fn entite(id: &str, piece: Option<&str>, etat: &str, attributs: Value) -> Value {
        json!({"entity_id": id, "area": piece, "state": etat, "attributes": attributs})
    }

    fn maison(pieces: &[&str], entites: &[Value]) -> Maison {
        Maison::du_modele(json!({"rooms": pieces, "entities": entites}).to_string().as_bytes()).unwrap()
    }

    fn seul(id: &str, etat: &str, attributs: Value) -> ElementRiche {
        let c = carte(&maison(&[], &[entite(id, None, etat, attributs)]), &[]).unwrap();
        assert_eq!(c.elements.len(), 1, "{id}");
        c.elements[0].clone()
    }

    fn accessoire_de(e: &ElementRiche) -> &Accessoire {
        let Genre::Accessoire(a) = &e.genre else { unreachable!("{:?}", e.genre) };
        a
    }

    #[test]
    fn une_lampe_reglable_dit_son_niveau_et_sa_couleur() {
        let e = seul(
            "light.lamp",
            "on",
            json!({"friendly_name": "Lamp", "brightness": 161, "rgb_color": [255, 180, 80], "supported_color_modes": ["rgb"]}),
        );
        assert!(matches!(
            e.genre,
            Genre::Variateur { allume: true, niveau: 63, couleur: Some(Couleur::Rgb([255, 180, 80])), .. }
        ));
        assert_eq!((e.basculer.as_deref(), e.regler.as_deref()), (Some("toggle_light"), Some("dim")));
        assert_eq!((e.libelle.as_str(), e.entite.as_deref()), ("Lamp", Some("light.lamp")));
        let blanc = seul(
            "light.lamp",
            "on",
            json!({"brightness": 255, "color_temp_kelvin": 2700, "rgb_color": [255, 167, 87]}),
        );
        assert!(matches!(blanc.genre, Genre::Variateur { niveau: 100, couleur: Some(Couleur::Kelvin(2700)), .. }));
        let eteinte = seul("light.lamp", "off", json!({"brightness": null, "supported_color_modes": ["brightness"]}));
        assert!(
            matches!(eteinte.genre, Genre::Variateur { allume: false, niveau: 0, couleur: None, .. }),
            "réglable même éteinte"
        );
        let simple = seul("light.lamp", "on", json!({"supported_color_modes": ["onoff"]}));
        assert!(matches!(simple.genre, Genre::Interrupteur { allume: true }));
        assert_eq!(simple.regler, None);
    }

    #[test]
    fn un_attribut_d_un_type_inattendu_est_ignore() {
        let e = seul(
            "light.lamp",
            "on",
            json!({"friendly_name": 42, "brightness": "a lot", "supported_color_modes": ["rgb"], "rgb_color": [255, "x", 0]}),
        );
        assert_eq!(e.libelle, "light.lamp");
        assert!(matches!(e.genre, Genre::Variateur { niveau: 100, couleur: None, .. }));
        assert_eq!([1.0, 2.0, 127.0, 128.0, 254.0, 255.0, 300.0].map(pourcent), [1, 1, 50, 50, 100, 100, 100]);
    }

    #[test]
    fn un_portail_et_une_serrure_demandent_toujours_confirmation() {
        for (id, etat, attributs, commande) in [
            ("cover.garage", "closed", json!({"device_class": "garage", "current_position": 0}), "toggle_cover"),
            ("cover.gate", "open", json!({"device_class": "gate"}), "toggle_cover"),
            ("lock.door", "locked", json!({}), "unlock"),
            ("lock.door", "unlocked", json!({}), "lock"),
        ] {
            let e = seul(id, etat, attributs);
            assert_eq!((e.basculer.as_ref(), e.regler.as_ref()), (None, None), "{id} : aucun geste direct");
            assert!(
                matches!(accessoire_de(&e).controles.as_slice(),
                    [Controle::Action { commande: c, confirmer: true, .. }] if c == commande),
                "{id} {etat} : {:?}",
                accessoire_de(&e).controles
            );
        }
        for etat in ["locking", "unlocking", "jammed"] {
            assert!(accessoire_de(&seul("lock.door", etat, json!({}))).controles.is_empty(), "{etat}");
        }
    }

    #[test]
    fn un_volet_se_regle_ou_se_bascule() {
        let e = seul("cover.blind", "open", json!({"current_position": 40, "device_class": "blind"}));
        assert!(matches!(e.genre, Genre::Volet { ouverture: 40 }));
        assert_eq!((e.basculer.as_deref(), e.regler.as_deref()), (Some("toggle_cover"), Some("position")));
        let e = seul("cover.awning", "closed", json!({}));
        assert!(matches!(accessoire_de(&e).controles.as_slice(), [Controle::Bascule { actif: false, .. }]));
    }

    #[test]
    fn un_thermostat_hors_des_degres_celsius_se_montre_sans_reglage() {
        let e = seul("climate.heat", "heat", json!({"temperature": 20.5, "current_temperature": 19.8}));
        assert!(matches!(e.genre, Genre::Thermostat { consigne: 20.5, mesure: Some(19.8), .. }));
        assert_eq!(e.regler.as_deref(), Some("temperature"));
        let f = seul("climate.heat", "heat", json!({"temperature": 68, "current_temperature": 66}));
        assert_eq!(f.regler, None);
        assert!(matches!(accessoire_de(&f).etat, EtatAccessoire::Valeur { valeur: 66.0, .. }));
        let arrete = seul("climate.heat", "heat_cool", json!({}));
        assert_eq!(accessoire_de(&arrete).etat, EtatAccessoire::Texte("Heat cool".to_owned()));
    }

    #[test]
    fn une_piece_porte_sa_temperature_et_son_humidite_en_une_tuile() {
        let capteur = |id: &str, piece: Option<&str>, etat: &str, classe: &str, unite: &str| {
            entite(id, piece, etat, json!({"friendly_name": id, "device_class": classe, "unit_of_measurement": unite}))
        };
        let c = carte(
            &maison(
                &["Kitchen", "Attic"],
                &[
                    capteur("sensor.attic", Some("Attic"), "18.25", "temperature", "°C"),
                    capteur("sensor.cpu", None, "61", "temperature", "°C"),
                    capteur("sensor.hum", Some("Kitchen"), "48.4", "humidity", "%"),
                    capteur("sensor.temp_a", Some("Kitchen"), "21.46", "temperature", "°C"),
                    capteur("sensor.temp_b", Some("Kitchen"), "4", "temperature", "°C"),
                    capteur("sensor.dead", Some("Attic"), "unavailable", "humidity", "%"),
                ],
            ),
            &[],
        )
        .unwrap();
        let vus: Vec<(Option<&str>, String)> = c.elements.iter().map(|e| (e.piece.as_deref(), valeur_de(e))).collect();
        assert_eq!(
            vus,
            [(Some("Kitchen"), "21.5\u{a0}°C, 48\u{a0}%".to_owned()), (Some("Attic"), "18.3\u{a0}°C".to_owned()),],
            "le premier capteur de chaque sorte ; un capteur sans pièce ne se montre pas"
        );
        assert_eq!(c.elements[0].entite.as_deref(), Some("sensor.temp_a"));
    }

    #[test]
    fn les_allumes_d_abord_puis_l_ordre_des_pieces_et_le_reste_se_compte() {
        let mut entites = vec![
            entite("light.hall", Some("Hall"), "off", json!({"friendly_name": "Hall"})),
            entite("light.kitchen", Some("Kitchen"), "off", json!({"friendly_name": "Kitchen"})),
            entite("switch.tv", Some("Hall"), "on", json!({"friendly_name": "TV"})),
            entite("light.dead", Some("Kitchen"), "unavailable", json!({"friendly_name": "Dead"})),
            entite("scene.movie", None, "unknown", json!({"friendly_name": "Movie"})),
        ];
        let c = carte(&maison(&["Kitchen", "Hall"], &entites), &[]).unwrap();
        let noms: Vec<&str> = c.elements.iter().map(|e| e.libelle.as_str()).collect();
        assert_eq!(noms, ["TV", "Kitchen", "Hall", "Movie", "Dead"], "une ambiance jamais lancée se montre");
        assert_eq!(c.liste.titre.as_deref(), Some("Home"));

        entites.extend((0..40).map(|i| entite(&format!("switch.s{i}"), Some("Attic"), "off", json!({}))));
        let c = carte(&maison(&["Kitchen", "Hall"], &entites), &[]).unwrap();
        assert_eq!(c.elements.len(), 24);
        assert_eq!(c.elements[0].libelle, "TV");
        assert_eq!(c.liste.titre.as_deref(), Some("Home, 21 more not shown"));
        assert_eq!(c.liste.lignes.len(), 12);
    }

    #[test]
    fn les_pieces_choisies_filtrent_et_ordonnent() {
        let m = maison(
            &["Kitchen", "Hall", "Attic"],
            &[
                entite("light.a", Some("Kitchen"), "off", json!({})),
                entite("light.b", Some("Hall"), "off", json!({})),
                entite("light.c", Some("Attic"), "on", json!({})),
                entite("light.d", None, "on", json!({})),
            ],
        );
        let c = carte(&m, &["hall".to_owned(), "KITCHEN".to_owned()]).unwrap();
        assert_eq!(c.elements.iter().map(|e| e.id.as_str()).collect::<Vec<_>>(), ["light_b", "light_a"]);
        let e = carte(&m, &["Garage".to_owned()]).unwrap_err();
        assert!(e.contains("“Garage”") && e.contains("Kitchen, Hall, Attic"), "{e}");
        assert!(carte(&maison(&[], &[]), &["Garage".to_owned()]).unwrap_err().contains("no room yet"));
    }

    #[test]
    fn une_maison_vide_ou_illisible_le_dit() {
        let c = carte(&maison(&["Hall"], &[entite("vacuum.robot", None, "docked", json!({}))]), &[]).unwrap();
        assert_eq!((c.statut, c.elements.len()), (Statut::Warn, 0));
        assert_eq!(c.liste.lignes[0].texte, "No device to show");
        for corps in [&b"<html>"[..], b"[]", b"{}", b"\"x\""] {
            assert!(Maison::du_modele(corps).is_err());
        }
        assert!(Maison::des_etats(b"{}").is_err());
    }

    #[test]
    fn les_etats_sans_les_pieces_se_lisent_par_le_meme_chemin() {
        let corps =
            br#"[{"entity_id":"light.lamp","state":"on","attributes":{"friendly_name":"Lamp"},"last_changed":"x"},
            {"entity_id":"sensor.temp","state":"21","attributes":{"device_class":"temperature"}},
            {"entity_id":"LIGHT.BAD","state":"on","attributes":{}},{"entity_id":"sun.sun","state":"up"},42]"#;
        let c = carte(&Maison::des_etats(corps).unwrap(), &[]).unwrap();
        assert_eq!(c.elements.iter().map(|e| e.id.as_str()).collect::<Vec<_>>(), ["light_lamp"]);
    }

    #[test]
    fn un_identifiant_est_stable_court_et_sans_confusion() {
        assert_eq!(identifiant("light.kitchen"), "light_kitchen");
        let long = |fin: &str| identifiant(&format!("light.living_room_ceiling_lamp_number_{fin}"));
        assert_eq!(long("one"), long("one"));
        assert_ne!(long("one"), long("two"));
        for id in [long("one"), identifiant("1x.a")] {
            assert!(
                id.len() <= 32 && id.starts_with('e') && id.bytes().all(|o| o.is_ascii_alphanumeric() || o == b'_'),
                "{id}"
            );
        }
    }

    #[test]
    fn les_textes_tiennent_dans_leurs_bornes() {
        let nom = "Ceiling lamp of the big living room, sofa side";
        let e = seul("light.lamp", "on", json!({"friendly_name": nom}));
        assert!(e.libelle.chars().count() <= 32, "{}", e.libelle);
        assert!(e.libelle.ends_with('…'));
    }
}
