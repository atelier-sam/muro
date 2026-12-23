//! Les états Home Assistant, PURS : du corps de `GET /api/states/<entite>` à ce que la carte montre (les lignes de
//! repli et les objets riches). Rien ici ne lit le réseau : les tests natifs éprouvent tout ce fichier sur des états
//! écrits à la main, de la forme que Home Assistant rend.
//!
//! Un état se lit champ par champ dans un `Value` : Home Assistant change le type d'un attribut selon l'intégration
//! (une luminosité `null` quand la lampe est éteinte, une couleur en liste ou absente), et un attribut d'un type
//! inattendu est IGNORÉ, jamais une raison de faire tomber l'entité.

use dashboard_plugin_pdk::contrat::riche::nom_icone;
use dashboard_plugin_pdk::prelude::*;
use serde_json::Value;

/// Le rôle d'une entité dans la carte : il fixe son domaine, sa commande et son dessin.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    /// Une lampe réglable (`light.…`) : un variateur.
    Lampe,
    /// Une prise (`switch.…`) : un interrupteur.
    Prise,
    /// Un capteur (`sensor.…`) : un accessoire qui dit sa mesure.
    Capteur,
}

impl Role {
    /// Le domaine Home Assistant que le rôle attend.
    #[must_use]
    pub fn domaine(self) -> &'static str {
        match self {
            Role::Lampe => "light",
            Role::Prise => "switch",
            Role::Capteur => "sensor",
        }
    }
}

/// Ce qu'une entité dit d'elle.
#[derive(Debug, Clone, PartialEq)]
pub enum Lu {
    /// Une lampe : allumée ou non, son niveau (0 à 100) et sa couleur si elle en a une.
    Lampe {
        /// Son nom (`friendly_name`, ou l'identifiant).
        nom: String,
        /// Allumée.
        allumee: bool,
        /// Luminosité de 0 à 100 (0 éteinte, 100 allumée sans luminosité connue).
        niveau: u8,
        /// Sa couleur, allumée seulement.
        couleur: Option<Couleur>,
    },
    /// Une prise.
    Prise {
        /// Son nom.
        nom: String,
        /// Allumée.
        allumee: bool,
    },
    /// Un capteur.
    Capteur {
        /// Son nom.
        nom: String,
        /// Ce qu'il mesure.
        mesure: Mesure,
        /// Sa classe (`temperature`, `humidity`…) : elle choisit l'icône.
        classe: Option<String>,
    },
    /// Une entité que Home Assistant dit indisponible (`unavailable`, `unknown`) : montrée, jamais pilotée.
    Indisponible {
        /// Son nom.
        nom: String,
    },
}

/// La mesure d'un capteur.
#[derive(Debug, Clone, PartialEq)]
pub enum Mesure {
    /// Un nombre, gardé aussi tel que Home Assistant l'écrit (`21.5`) pour l'afficher sans arrondi inventé.
    Nombre {
        /// L'écriture de Home Assistant.
        brut: String,
        /// Sa valeur.
        valeur: f64,
        /// Son unité (`°C`, `%`).
        unite: Option<String>,
    },
    /// Un état en mots (`Sec`, `Ouvert`).
    Texte(String),
}

/// Pourquoi une entité ne se lit pas.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Probleme {
    /// 401 ou 403 : le jeton est refusé. Toute la carte s'arrête (chaque lecture serait refusée de même).
    Jeton(u16),
    /// 404 : l'entité n'existe pas sur ce serveur.
    Introuvable,
    /// Un autre statut HTTP.
    Statut(u16),
    /// Une réponse qui n'est pas l'état de cette entité ; ce qui ne va pas.
    Illisible(String),
}

/// Le domaine des scènes : elles ne se lisent pas (leur état n'est que l'heure du dernier appel), elles se déclenchent.
pub const DOMAINE_SCENE: &str = "scene";

/// Juge l'identifiant d'entité écrit dans un réglage : `domaine.objet` du domaine attendu ([`Role::domaine`] ou
/// [`DOMAINE_SCENE`]), minuscules, chiffres et tirets bas (la règle `entite` du contrat). Les blancs autour sont retirés,
/// les majuscules ramenées : Home Assistant n'écrit ses identifiants qu'en minuscules.
///
/// # Errors
/// La phrase de la carte, qui cite le réglage et le domaine attendu.
pub fn entite(domaine: &str, cle: &str, brut: &str) -> Result<String, String> {
    let id = brut.trim().to_ascii_lowercase();
    let bon_domaine = id.split_once('.').is_some_and(|(d, _)| d == domaine);
    if dashboard_plugin_pdk::contrat::riche::entite_valide(&id) && bon_domaine {
        return Ok(id);
    }
    Err(format!("« {cle} » attend une entité {domaine}.… (comme {domaine}.salon), pas « {} »", couper(brut.trim(), 40)))
}

/// Juge la réponse de `GET /api/states/<id>`.
///
/// # Errors
/// [`Probleme`] : statut autre que 2xx, corps qui n'est pas l'état de `id`, état inattendu pour le rôle.
pub fn juger(role: Role, id: &str, statut: u16, corps: &[u8]) -> Result<Lu, Probleme> {
    match statut {
        200..=299 => {}
        401 | 403 => return Err(Probleme::Jeton(statut)),
        404 => return Err(Probleme::Introuvable),
        autre => return Err(Probleme::Statut(autre)),
    }
    let etat: Value =
        serde_json::from_slice(corps).map_err(|_| Probleme::Illisible("la réponse n'est pas du JSON".to_owned()))?;
    if etat.get("entity_id").and_then(Value::as_str) != Some(id) {
        return Err(Probleme::Illisible("la réponse décrit une autre entité".to_owned()));
    }
    let Some(valeur) = etat.get("state").and_then(Value::as_str) else {
        return Err(Probleme::Illisible("la réponse n'a pas d'état".to_owned()));
    };
    let attributs = etat.get("attributes");
    let attribut = |nom: &str| attributs.and_then(|a| a.get(nom));
    let nom = attribut("friendly_name")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|n| !n.is_empty())
        .unwrap_or(id)
        .to_owned();
    if matches!(valeur, "unavailable" | "unknown") {
        return Ok(Lu::Indisponible { nom });
    }
    let allumee = || match valeur {
        "on" => Ok(true),
        "off" => Ok(false),
        autre => Err(Probleme::Illisible(format!("état « {} » inattendu", couper(autre, 24)))),
    };
    match role {
        Role::Lampe => {
            let allumee = allumee()?;
            let niveau = if allumee { attribut("brightness").and_then(Value::as_u64).map_or(100, pourcent) } else { 0 };
            let couleur = if allumee {
                couleur(attribut("color_mode"), attribut("color_temp_kelvin"), attribut("rgb_color"))
            } else {
                None
            };
            Ok(Lu::Lampe { nom, allumee, niveau, couleur })
        }
        Role::Prise => Ok(Lu::Prise { nom, allumee: allumee()? }),
        Role::Capteur => {
            let unite = attribut("unit_of_measurement").and_then(Value::as_str).map(str::to_owned);
            let mesure = match valeur.parse::<f64>() {
                Ok(v) if v.is_finite() => Mesure::Nombre { brut: valeur.to_owned(), valeur: v, unite },
                _ => Mesure::Texte(valeur.to_owned()),
            };
            let classe = attribut("device_class").and_then(Value::as_str).map(str::to_owned);
            Ok(Lu::Capteur { nom, mesure, classe })
        }
    }
}

/// La luminosité de Home Assistant (0 à 255) en pour cent, arrondie au plus proche, en entiers seulement.
fn pourcent(brightness: u64) -> u8 {
    let p = (brightness.min(255) * 100 + 127) / 255;
    u8::try_from(p).unwrap_or(100)
}

/// La couleur d'une lampe allumée : sa température de blanc en mode `color_temp`, sinon son RGB s'il est écrit.
/// Rien pour une lampe sans couleur (`brightness`, `onoff`) ou une valeur hors des bornes du contrat.
fn couleur(mode: Option<&Value>, kelvin: Option<&Value>, rgb: Option<&Value>) -> Option<Couleur> {
    let mode = mode.and_then(Value::as_str)?;
    match mode {
        "onoff" | "brightness" => None,
        "color_temp" => kelvin
            .and_then(Value::as_u64)
            .filter(|k| (1000..=10_000).contains(k))
            .and_then(|k| u16::try_from(k).ok())
            .map(Couleur::Kelvin),
        _ => {
            let liste = rgb.and_then(Value::as_array).filter(|l| l.len() == 3)?;
            let mut canaux = [0_u8; 3];
            for (canal, v) in canaux.iter_mut().zip(liste) {
                *canal = v.as_u64().and_then(|n| u8::try_from(n).ok())?;
            }
            Some(Couleur::Rgb(canaux))
        }
    }
}

/// Une entité lue (ou non) : son rôle, son identifiant, ce qu'elle a dit.
pub type Lecture = (Role, String, Result<Lu, Probleme>);

/// Les commandes du manifeste que la carte cite. Une seule écriture : un test confronte chacune au manifeste.
pub mod commandes {
    /// Bascule la lampe.
    pub const BASCULER_LAMPE: &str = "basculer_lampe";
    /// Règle la lampe (0 à 100).
    pub const REGLER_LAMPE: &str = "regler_lampe";
    /// Bascule la prise.
    pub const BASCULER_PRISE: &str = "basculer_prise";
    /// Les scènes : la commande et son réglage portent le même nom.
    pub const SCENES: [&str; 2] = ["scene_calme", "scene_soiree"];
}

/// Ce que la carte montre.
#[derive(Debug, Clone, PartialEq)]
pub struct Carte {
    /// Ok, ou Warn dès qu'une entité ne se lit pas.
    pub statut: Statut,
    /// Les lignes de repli (une par entité lue).
    pub liste: DonneesListe,
    /// Les objets que le Dashboard dessine et pilote.
    pub elements: Vec<ElementRiche>,
}

/// La carte : une ligne et un objet par entité lue, puis les scènes réglées (`scenes` : les commandes dont le réglage
/// est rempli). Une entité indisponible ou en échec a sa ligne, en ambre, et aucun objet : on ne pilote pas ce qu'on
/// ne voit pas.
#[must_use]
pub fn carte(lectures: &[Lecture], scenes: &[&'static str]) -> Carte {
    let mut lignes = Vec::new();
    let mut elements = Vec::new();
    let mut statut = Statut::Ok;
    for (role, id, lu) in lectures {
        let (ligne, element) = match lu {
            Ok(lu) => (ligne_de(lu), element_de(*role, id, lu)),
            Err(p) => (ligne_en_echec(id, p), None),
        };
        if ligne.statut.is_some() {
            statut = Statut::Warn;
        }
        lignes.push(ligne);
        elements.extend(element);
    }
    elements.extend(element_des_scenes(scenes));
    Carte { statut, liste: DonneesListe { titre: Some("Maison".to_owned()), lignes }, elements }
}

fn ligne_de(lu: &Lu) -> Ligne {
    let (nom, valeur, statut) = match lu {
        Lu::Lampe { nom, allumee: true, niveau, .. } => (nom, format!("{niveau} %"), None),
        Lu::Lampe { nom, allumee: false, .. } => (nom, "Éteinte".to_owned(), None),
        Lu::Prise { nom, allumee } => (nom, if *allumee { "Allumée" } else { "Éteinte" }.to_owned(), None),
        Lu::Capteur { nom, mesure, .. } => (nom, valeur_de(mesure), None),
        Lu::Indisponible { nom } => (nom, "Indisponible".to_owned(), Some(Statut::Warn)),
    };
    Ligne { texte: couper(nom, borne::LIGNE_TEXTE), valeur: Some(valeur), statut, places: Vec::new() }
}

fn ligne_en_echec(id: &str, p: &Probleme) -> Ligne {
    let valeur = match p {
        Probleme::Introuvable => "Introuvable".to_owned(),
        Probleme::Jeton(code) | Probleme::Statut(code) => format!("Erreur {code}"),
        Probleme::Illisible(_) => "Illisible".to_owned(),
    };
    Ligne { texte: couper(id, borne::LIGNE_TEXTE), valeur: Some(valeur), statut: Some(Statut::Warn), places: Vec::new() }
}

/// `21,5 °C` : l'écriture de Home Assistant, virgule française, unité après une espace insécable.
fn valeur_de(mesure: &Mesure) -> String {
    let brut = match mesure {
        Mesure::Nombre { brut, unite: Some(u), .. } => format!("{}\u{a0}{u}", brut.replace('.', ",")),
        Mesure::Nombre { brut, unite: None, .. } => brut.replace('.', ","),
        Mesure::Texte(t) => t.clone(),
    };
    couper(&brut, borne::LIGNE_VALEUR)
}

fn element_de(role: Role, id: &str, lu: &Lu) -> Option<ElementRiche> {
    let (cle, nom, genre, basculer, regler) = match (role, lu) {
        (Role::Lampe, Lu::Lampe { nom, allumee, niveau, couleur }) => (
            "lampe",
            nom,
            Genre::Variateur {
                variantes: Variante::TOUTES.to_vec(),
                allume: *allumee,
                niveau: *niveau,
                couleur: *couleur,
            },
            Some(commandes::BASCULER_LAMPE),
            Some(commandes::REGLER_LAMPE),
        ),
        (Role::Prise, Lu::Prise { nom, allumee }) => {
            ("prise", nom, Genre::Interrupteur { allume: *allumee }, Some(commandes::BASCULER_PRISE), None)
        }
        (Role::Capteur, Lu::Capteur { nom, mesure, classe }) => {
            let etat = match mesure {
                Mesure::Nombre { valeur, unite, .. } => {
                    EtatAccessoire::Valeur { valeur: *valeur, unite: unite.as_deref().map(|u| couper(u, 8)) }
                }
                Mesure::Texte(t) => EtatAccessoire::Texte(couper(t, 24)),
            };
            let icone = nom_icone(Some(icone_de(classe.as_deref()))).to_owned();
            let accessoire = Accessoire { icone, etat, teinte: Teinte::Ok, controles: Vec::new() };
            ("capteur", nom, Genre::Accessoire(accessoire), None, None)
        }
        _ => return None,
    };
    Some(ElementRiche {
        id: cle.to_owned(),
        libelle: couper(nom, 32),
        piece: None,
        genre,
        basculer: basculer.map(str::to_owned),
        regler: regler.map(str::to_owned),
        entite: Some(id.to_owned()),
        refus: None,
    })
}

/// L'icône d'un capteur d'après sa classe Home Assistant ; une classe sans icône donne l'icône générique.
fn icone_de(classe: Option<&str>) -> &'static str {
    match classe {
        Some("temperature") => "thermometer.medium",
        Some("humidity" | "moisture") => "humidity.fill",
        Some("power" | "energy" | "voltage" | "current") => "bolt.fill",
        Some("illuminance") => "sun.max.fill",
        _ => "generique",
    }
}

/// Deux scènes réglées : un groupe de deux boutons. Une seule : un accessoire à un bouton (une scène du contrat en
/// demande deux au moins). Aucune : rien. Le texte des boutons est celui du MANIFESTE (« Calme », « Soirée »).
fn element_des_scenes(scenes: &[&'static str]) -> Option<ElementRiche> {
    let (genre, libelle) = match scenes {
        [] => return None,
        [seule] => {
            let action = Controle::Action { commande: (*seule).to_owned(), libelle: None, confirmer: false };
            let accessoire = Accessoire {
                icone: nom_icone(Some("sparkles")).to_owned(),
                etat: EtatAccessoire::Texte("Scène".to_owned()),
                teinte: Teinte::Inactif,
                controles: vec![action],
            };
            (Genre::Accessoire(accessoire), "Ambiance")
        }
        plusieurs => (
            Genre::Scene { boutons: plusieurs.iter().map(|c| BoutonScene::simple(*c)).collect(), active: None },
            "Ambiances",
        ),
    };
    Some(ElementRiche {
        id: "scenes".to_owned(),
        libelle: libelle.to_owned(),
        piece: None,
        genre,
        basculer: None,
        regler: None,
        entite: None,
        refus: None,
    })
}

use dashboard_plugin_pdk::contrat::texte::borne;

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
    #![allow(clippy::unwrap_used, clippy::indexing_slicing)]

    use super::*;

    fn etat(id: &str, state: &str, attributs: &str) -> Vec<u8> {
        format!(r#"{{"entity_id":"{id}","state":"{state}","attributes":{attributs},"last_changed":"2026-11-25T08:00:00+00:00"}}"#)
            .into_bytes()
    }

    #[test]
    fn un_identifiant_s_ecrit_dans_le_domaine_du_role() {
        assert_eq!(entite(Role::Lampe.domaine(), "lampe", "  Light.Salon "), Ok("light.salon".to_owned()));
        assert_eq!(
            entite(Role::Capteur.domaine(), "capteur", "sensor.temperature_salon"),
            Ok("sensor.temperature_salon".to_owned())
        );
        assert_eq!(entite(DOMAINE_SCENE, "scene_calme", "scene.lecture"), Ok("scene.lecture".to_owned()));
        for (domaine, brut) in [
            (Role::Lampe.domaine(), "switch.salon"),
            (Role::Lampe.domaine(), "salon"),
            (Role::Prise.domaine(), "switch."),
            (Role::Prise.domaine(), "switch.prise du bureau"),
            (Role::Capteur.domaine(), "sensor.température"),
            (Role::Capteur.domaine(), "sensor.a.b"),
            (DOMAINE_SCENE, "light.salon"),
        ] {
            let phrase = entite(domaine, "cle", brut).unwrap_err();
            assert!(phrase.contains(domaine), "{phrase}");
        }
    }

    #[test]
    fn une_lampe_allumee_dit_son_niveau_et_sa_couleur() {
        let rgb = etat(
            "light.salon",
            "on",
            r#"{"friendly_name":"Salon","brightness":161,"color_mode":"rgb","rgb_color":[255,180,80]}"#,
        );
        assert_eq!(
            juger(Role::Lampe, "light.salon", 200, &rgb),
            Ok(Lu::Lampe {
                nom: "Salon".to_owned(),
                allumee: true,
                niveau: 63,
                couleur: Some(Couleur::Rgb([255, 180, 80]))
            })
        );
        let blanc = etat(
            "light.salon",
            "on",
            r#"{"brightness":255,"color_mode":"color_temp","color_temp_kelvin":2700,"rgb_color":[255,167,87]}"#,
        );
        let Ok(Lu::Lampe { nom, niveau, couleur, .. }) = juger(Role::Lampe, "light.salon", 200, &blanc) else {
            unreachable!()
        };
        assert_eq!(
            (nom.as_str(), niveau, couleur),
            ("light.salon", 100, Some(Couleur::Kelvin(2700))),
            "sans nom : l'identifiant"
        );
        let simple = etat("light.salon", "on", r#"{"color_mode":"brightness"}"#);
        let Ok(Lu::Lampe { niveau, couleur, .. }) = juger(Role::Lampe, "light.salon", 200, &simple) else {
            unreachable!()
        };
        assert_eq!((niveau, couleur), (100, None), "allumée sans luminosité connue : pleine");
    }

    #[test]
    fn une_lampe_eteinte_n_a_ni_niveau_ni_couleur() {
        let eteinte = etat("light.salon", "off", r#"{"brightness":null,"color_mode":null,"rgb_color":null}"#);
        let Ok(Lu::Lampe { allumee, niveau, couleur, .. }) = juger(Role::Lampe, "light.salon", 200, &eteinte) else {
            unreachable!()
        };
        assert_eq!((allumee, niveau, couleur), (false, 0, None));
    }

    #[test]
    fn un_attribut_d_un_type_inattendu_est_ignore() {
        let bizarre = etat(
            "light.salon",
            "on",
            r#"{"friendly_name":42,"brightness":"beaucoup","color_mode":"rgb","rgb_color":[255,"x",0]}"#,
        );
        assert_eq!(
            juger(Role::Lampe, "light.salon", 200, &bizarre),
            Ok(Lu::Lampe { nom: "light.salon".to_owned(), allumee: true, niveau: 100, couleur: None })
        );
        let hors_bornes = etat("light.salon", "on", r#"{"color_mode":"color_temp","color_temp_kelvin":20000}"#);
        let Ok(Lu::Lampe { couleur, .. }) = juger(Role::Lampe, "light.salon", 200, &hors_bornes) else {
            unreachable!()
        };
        assert_eq!(couleur, None);
    }

    #[test]
    fn la_luminosite_se_lit_en_pour_cent_arrondi() {
        assert_eq!([0, 1, 2, 127, 128, 254, 255, 300].map(pourcent), [0, 0, 1, 50, 50, 100, 100, 100]);
    }

    #[test]
    fn un_capteur_garde_l_ecriture_de_home_assistant() {
        let t = etat(
            "sensor.temp",
            "21.5",
            r#"{"friendly_name":"Température salon","unit_of_measurement":"°C","device_class":"temperature"}"#,
        );
        let lu = juger(Role::Capteur, "sensor.temp", 200, &t).unwrap();
        assert_eq!(ligne_de(&lu).valeur.as_deref(), Some("21,5\u{a0}°C"));
        let mots = etat("sensor.sol", "Sec", "{}");
        assert_eq!(
            juger(Role::Capteur, "sensor.sol", 200, &mots).unwrap(),
            Lu::Capteur { nom: "sensor.sol".to_owned(), mesure: Mesure::Texte("Sec".to_owned()), classe: None }
        );
    }

    #[test]
    fn ce_qui_ne_se_lit_pas_est_dit_par_sa_cause() {
        let ok = etat("switch.prise", "on", "{}");
        assert_eq!(juger(Role::Prise, "switch.prise", 401, &ok), Err(Probleme::Jeton(401)));
        assert_eq!(juger(Role::Prise, "switch.prise", 403, &ok), Err(Probleme::Jeton(403)));
        assert_eq!(juger(Role::Prise, "switch.prise", 404, b"{}"), Err(Probleme::Introuvable));
        assert_eq!(juger(Role::Prise, "switch.prise", 502, &ok), Err(Probleme::Statut(502)));
        assert!(matches!(juger(Role::Prise, "switch.prise", 200, b"<html>"), Err(Probleme::Illisible(_))));
        assert!(
            matches!(juger(Role::Prise, "switch.autre", 200, &ok), Err(Probleme::Illisible(_))),
            "une autre entité"
        );
        let demi = etat("switch.prise", "dim", "{}");
        assert!(matches!(juger(Role::Prise, "switch.prise", 200, &demi), Err(Probleme::Illisible(_))));
        let partie = etat("switch.prise", "unavailable", r#"{"friendly_name":"Prise"}"#);
        assert_eq!(juger(Role::Prise, "switch.prise", 200, &partie), Ok(Lu::Indisponible { nom: "Prise".to_owned() }));
    }

    fn lampe() -> Lu {
        Lu::Lampe { nom: "Salon".to_owned(), allumee: true, niveau: 63, couleur: Some(Couleur::Kelvin(2700)) }
    }

    #[test]
    fn la_carte_montre_chaque_entite_et_ses_commandes() {
        let lectures: Vec<Lecture> = vec![
            (Role::Lampe, "light.salon".to_owned(), Ok(lampe())),
            (
                Role::Prise,
                "switch.bureau".to_owned(),
                Ok(Lu::Prise { nom: "Prise du bureau".to_owned(), allumee: false }),
            ),
            (
                Role::Capteur,
                "sensor.temp".to_owned(),
                Ok(Lu::Capteur {
                    nom: "Température".to_owned(),
                    mesure: Mesure::Nombre { brut: "21.5".to_owned(), valeur: 21.5, unite: Some("°C".to_owned()) },
                    classe: Some("temperature".to_owned()),
                }),
            ),
        ];
        let c = carte(&lectures, &commandes::SCENES);
        assert_eq!(c.statut, Statut::Ok);
        let vues: Vec<(&str, Option<&str>)> =
            c.liste.lignes.iter().map(|l| (l.texte.as_str(), l.valeur.as_deref())).collect();
        assert_eq!(
            vues,
            [("Salon", Some("63 %")), ("Prise du bureau", Some("Éteinte")), ("Température", Some("21,5\u{a0}°C"))]
        );
        let ids: Vec<&str> = c.elements.iter().map(|e| e.id.as_str()).collect();
        assert_eq!(ids, ["lampe", "prise", "capteur", "scenes"]);
        assert!(matches!(c.elements[3].genre, Genre::Scene { ref boutons, .. } if boutons.len() == 2));
        let Genre::Accessoire(ref a) = c.elements[2].genre else { unreachable!() };
        assert_eq!(a.icone, "thermometer.medium");
    }

    #[test]
    fn une_entite_en_echec_a_sa_ligne_ambre_et_aucun_objet() {
        let lectures: Vec<Lecture> = vec![
            (Role::Lampe, "light.salon".to_owned(), Ok(lampe())),
            (Role::Prise, "switch.cave".to_owned(), Err(Probleme::Introuvable)),
            (Role::Capteur, "sensor.temp".to_owned(), Ok(Lu::Indisponible { nom: "Température".to_owned() })),
        ];
        let c = carte(&lectures, &[]);
        assert_eq!(c.statut, Statut::Warn);
        assert_eq!(c.liste.lignes[1].valeur.as_deref(), Some("Introuvable"));
        assert_eq!(c.liste.lignes[1].statut, Some(Statut::Warn));
        assert_eq!(c.liste.lignes[2].valeur.as_deref(), Some("Indisponible"));
        assert_eq!(c.elements.iter().map(|e| e.id.as_str()).collect::<Vec<_>>(), ["lampe"], "rien à piloter sans état");
    }

    #[test]
    fn une_seule_scene_devient_un_bouton() {
        let c = carte(&[(Role::Lampe, "light.salon".to_owned(), Ok(lampe()))], &["scene_soiree"]);
        let Some(Genre::Accessoire(a)) = c.elements.last().map(|e| &e.genre) else { unreachable!() };
        assert!(matches!(a.controles.as_slice(), [Controle::Action { commande, .. }] if commande == "scene_soiree"));
    }

    #[test]
    fn un_nom_long_tient_dans_sa_borne() {
        let long = "Lampe du salon, côté canapé, près de la grande fenêtre";
        let lu = Lu::Lampe { nom: long.to_owned(), allumee: false, niveau: 0, couleur: None };
        let e = element_de(Role::Lampe, "light.salon", &lu).unwrap();
        assert_eq!(e.libelle.chars().count(), 32);
        assert!(e.libelle.ends_with('…'));
        assert!(ligne_de(&lu).texte.chars().count() <= borne::LIGNE_TEXTE);
    }
}
