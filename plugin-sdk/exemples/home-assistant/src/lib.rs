//! Home Assistant : une lampe, une prise, un capteur et deux scènes, en objets que le Dashboard dessine et pilote.
//! Exemple du kit des auteurs (PLAN V2 § 2.2).
//!
//! Le module LIT : `GET http://<serveur>/api/states/<entite>` pour chaque entité réglée (trois lectures au plus, sur les
//! seize d'un rendu). Il ne PILOTE jamais : un geste sur la carte (basculer la lampe, régler sa luminosité, lancer une
//! scène) part par une commande du manifeste, que le Dashboard forme lui-même d'après les réglages de la personne. Rien
//! de ce que le module répond n'entre dans une commande.
//!
//! Le jeton longue durée de Home Assistant n'entre jamais dans le module : la lecture demande l'en-tête
//! `authorization` par son NOM (`http::get_avec`), le Dashboard le forme d'après le manifeste et ne l'envoie qu'au site
//! choisi dans le réglage « serveur » (`"hotes": "adresse:serveur"`).
//!
//! Tout ce qui ne lit rien est pur, dans [`etat`] (des états à la carte) et dans [`Config`] ici. `rendre` ne fait que
//! les enchaîner autour des lectures.
//!
//! Le serveur est joint en `http://`, sur le réseau local, comme Home Assistant l'est par défaut (port 8123). Un
//! Home Assistant derrière `https://` demande d'écrire `https://` dans ce manifeste, lectures et commandes ensemble.
//!
//! Construire : `dashboard-plugin build exemples/home-assistant`
//! Essayer sans réseau : `dashboard-plugin run exemples/home-assistant --reglage serveur=maison.local:8123 --reglage
//! lampe=light.salon --reglage prise=switch.bureau --reglage capteur=sensor.temperature_salon --reglage
//! scene_calme=scene.lecture --reglage scene_soiree=scene.soiree --reponses exemples/home-assistant/essai/reponses.json`

pub mod etat;

use dashboard_plugin_pdk::prelude::*;
use etat::{DOMAINE_SCENE, Lecture, Probleme, Role, commandes};

fn rendre(entree: &Entree) -> Result<Reponse, Erreur> {
    let config = Config::depuis(entree)?;
    let mut lectures: Vec<Lecture> = Vec::with_capacity(3);
    for (role, id) in config.entites() {
        let reponse = http::get_avec(&adresse_d_etat(&config.serveur, id), &["authorization"])?;
        let lu = etat::juger(role, id, reponse.statut, &reponse.corps);
        // Un jeton refusé l'est pour chaque entité : la carte entière le dit, une fois, au lieu de trois lignes ambre.
        if let Err(Probleme::Jeton(code)) = lu {
            return Err(Erreur::Configuration(phrase_jeton(code)));
        }
        lectures.push((role, id.to_owned(), lu));
    }
    Ok(reponse(maintenant(), &etat::carte(&lectures, &config.scenes)))
}

dashboard_plugin_pdk::exporter!(rendre);

/// Ce que la personne a réglé, jugé : le serveur, les entités par rôle, les scènes remplies.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Config {
    /// `site` ou `site:port`, normalisé comme le Dashboard le juge.
    pub serveur: String,
    /// La lampe (obligatoire).
    pub lampe: String,
    /// La prise, si elle est réglée.
    pub prise: Option<String>,
    /// Le capteur, s'il est réglé.
    pub capteur: Option<String>,
    /// Les commandes des scènes dont le réglage est rempli, dans l'ordre du manifeste.
    pub scenes: Vec<&'static str>,
}

impl Config {
    /// Lit et juge les réglages. Un réglage facultatif vide est absent ; un réglage écrit doit être juste.
    ///
    /// # Errors
    /// `Erreur::Configuration` : serveur absent ou illisible, lampe absente, une entité mal écrite ou d'un autre domaine.
    pub fn depuis(entree: &Entree) -> Result<Config, Erreur> {
        let serveur = entree.site("serveur")?;
        let lampe = etat::entite(Role::Lampe.domaine(), "lampe", entree.texte_requis("lampe")?)
            .map_err(Erreur::Configuration)?;
        let facultative = |domaine: &str, cle: &str| -> Result<Option<String>, Erreur> {
            match entree.texte(cle).map(str::trim).filter(|t| !t.is_empty()) {
                None => Ok(None),
                Some(brut) => etat::entite(domaine, cle, brut).map(Some).map_err(Erreur::Configuration),
            }
        };
        let prise = facultative(Role::Prise.domaine(), "prise")?;
        let capteur = facultative(Role::Capteur.domaine(), "capteur")?;
        let mut scenes = Vec::new();
        for cle in commandes::SCENES {
            // La commande d'une scène porte le nom de son réglage : un seul nom pour les deux.
            if facultative(DOMAINE_SCENE, cle)?.is_some() {
                scenes.push(cle);
            }
        }
        Ok(Config { serveur, lampe, prise, capteur, scenes })
    }

    /// Les entités à lire, dans l'ordre de la carte.
    pub fn entites(&self) -> impl Iterator<Item = (Role, &str)> {
        [
            Some((Role::Lampe, self.lampe.as_str())),
            self.prise.as_deref().map(|p| (Role::Prise, p)),
            self.capteur.as_deref().map(|c| (Role::Capteur, c)),
        ]
        .into_iter()
        .flatten()
    }
}

/// `http://<serveur>/api/states/<entite>`. L'identifiant est déjà jugé (`[a-z0-9_]` et un point) : rien à encoder.
#[must_use]
pub fn adresse_d_etat(serveur: &str, entite: &str) -> String {
    format!("http://{serveur}/api/states/{entite}")
}

/// La phrase d'un jeton refusé : ce qu'il faut faire, pas seulement le code.
#[must_use]
pub fn phrase_jeton(code: u16) -> String {
    format!(
        "Home Assistant refuse le jeton ({code}) : crée un jeton longue durée dans ton profil Home Assistant et colle-le \
         dans les jetons de ce plugin"
    )
}

/// La réponse : la liste de repli, puis chaque objet riche.
#[must_use]
pub fn reponse(maintenant: i64, carte: &etat::Carte) -> Reponse {
    carte.elements.iter().cloned().fold(
        Reponse::nouvelle(maintenant, carte.statut, Donnees::List(carte.liste.clone())),
        Reponse::avec_commande_riche,
    )
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used, clippy::indexing_slicing)]

    use super::*;
    use dashboard_plugin_pdk::contrat;
    use etat::{Lu, Mesure};

    fn entree(reglages: &str) -> Entree {
        Entree::depuis_json(&format!(r#"{{"exemplaire":"principal","reglages":{reglages},"schema":2}}"#)).unwrap()
    }

    fn configuration(e: &Entree) -> Result<Config, String> {
        Config::depuis(e).map_err(|e| match e {
            Erreur::Configuration(p) => p,
            autre => unreachable!("{autre:?}"),
        })
    }

    const TOUT: &str = r#"{"serveur":" Maison.Local:8123 ","lampe":"light.salon","prise":"switch.bureau",
        "capteur":"sensor.temperature_salon","scene_calme":"scene.lecture","scene_soiree":"scene.soiree"}"#;

    #[test]
    fn la_configuration_complete_se_lit_dans_l_ordre_de_la_carte() {
        let c = configuration(&entree(TOUT)).unwrap();
        assert_eq!(c.serveur, "maison.local:8123", "le site normalisé, comme le Dashboard le juge");
        let lues: Vec<(Role, &str)> = c.entites().collect();
        assert_eq!(
            lues,
            [(Role::Lampe, "light.salon"), (Role::Prise, "switch.bureau"), (Role::Capteur, "sensor.temperature_salon")]
        );
        assert_eq!(c.scenes, commandes::SCENES);
        assert_eq!(adresse_d_etat(&c.serveur, "light.salon"), "http://maison.local:8123/api/states/light.salon");
    }

    #[test]
    fn la_lampe_seule_suffit_et_un_reglage_vide_est_absent() {
        let c = configuration(&entree(
            r#"{"serveur":"maison.local:8123","lampe":"light.salon","prise":"  ","scene_soiree":"scene.soiree"}"#,
        ))
        .unwrap();
        assert_eq!(c.entites().count(), 1);
        assert_eq!(c.scenes, ["scene_soiree"]);
    }

    #[test]
    fn un_reglage_faux_se_dit_par_son_nom() {
        let sans_lampe = configuration(&entree(r#"{"serveur":"maison.local:8123"}"#)).unwrap_err();
        assert!(sans_lampe.contains("lampe"), "{sans_lampe}");
        let mauvais_domaine =
            configuration(&entree(r#"{"serveur":"maison.local:8123","lampe":"light.salon","prise":"light.cuisine"}"#))
                .unwrap_err();
        assert!(mauvais_domaine.contains("« prise »") && mauvais_domaine.contains("switch"), "{mauvais_domaine}");
        let scene =
            configuration(&entree(r#"{"serveur":"maison.local:8123","lampe":"light.salon","scene_calme":"calme"}"#))
                .unwrap_err();
        assert!(scene.contains("scene_calme"), "{scene}");
        let serveur =
            configuration(&entree(r#"{"serveur":"http://maison.local:8123/","lampe":"light.salon"}"#)).unwrap_err();
        assert!(serveur.contains("serveur"), "{serveur}");
    }

    #[test]
    fn un_jeton_refuse_dit_quoi_faire() {
        let p = phrase_jeton(401);
        assert!(p.contains("401") && p.contains("jeton longue durée"), "{p}");
    }

    /// Le manifeste publié : chaque commande que la carte cite y existe, avec ou sans valeur comme il faut. Sans ce
    /// témoin, une commande renommée d'un côté seulement ferait refuser l'objet par le Dashboard, carte par carte.
    #[test]
    fn la_carte_ne_cite_que_des_commandes_du_manifeste() {
        let manifeste = contrat::Manifeste::depuis_json(include_bytes!("../plugin.json")).unwrap();
        let lectures: Vec<Lecture> = vec![
            (
                Role::Lampe,
                "light.salon".to_owned(),
                Ok(Lu::Lampe { nom: "Salon".to_owned(), allumee: true, niveau: 40, couleur: None }),
            ),
            (Role::Prise, "switch.bureau".to_owned(), Ok(Lu::Prise { nom: "Bureau".to_owned(), allumee: true })),
            (
                Role::Capteur,
                "sensor.temperature_salon".to_owned(),
                Ok(Lu::Capteur {
                    nom: "Température".to_owned(),
                    mesure: Mesure::Nombre { brut: "21.5".to_owned(), valeur: 21.5, unite: Some("°C".to_owned()) },
                    classe: Some("temperature".to_owned()),
                }),
            ),
        ];
        for scenes in [&commandes::SCENES[..], &commandes::SCENES[..1]] {
            let r =
                reponse(1_795_608_000, &etat::carte(&lectures, scenes)).resoudre_commandes_riches(&manifeste.commandes);
            let relue = Reponse::depuis_json(r.en_json().as_bytes(), contrat::Composant::List).unwrap();
            assert_eq!(relue.schema, contrat::VERSION_CONTRAT, "des objets riches : schéma 2");
            assert_eq!(relue.commandes_riches.len(), 4);
            for e in &relue.commandes_riches {
                assert_eq!(e.refus, None, "{} : {:?}", e.id, e.refus.as_ref().map(contrat::riche::RefusRiche::phrase));
            }
        }
    }
}
