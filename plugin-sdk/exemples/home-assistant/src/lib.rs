//! Home Assistant : les pièces, lampes, prises, volets, thermostats, serrures, lecteurs et ambiances d'une maison, sans
//! une seule entité à recopier. Muro les dessine et les pilote ; le module ne fait que les décrire.
//!
//! Le module LIT par une lecture DÉCLARÉE du manifeste (`http::lire`) : l'adresse, le jeton et le corps y sont écrits, il
//! n'en choisit rien. Il ne PILOTE jamais : un geste part par une commande du manifeste, que Muro remplit avec l'entité de
//! l'élément que la personne a touché. Le transport ne déclare aucun en-tête : le module ne peut donc envoyer le jeton
//! nulle part, pas même vers une autre adresse du même serveur.
//!
//! Deux façons de lire, choisies par un RÉGLAGE (`read_rooms`) et jamais essayées l'une après l'autre :
//! - `POST /api/template` rend les pièces et cache les entités masquées. Home Assistant le réserve aux comptes
//!   administrateurs ;
//! - `GET /api/states` répond à tout compte, mais ne dit pas les pièces.
//!
//! Pourquoi ne pas se replier tout seul : Home Assistant compte chaque refus comme un essai de connexion raté, prévient la
//! personne et, quand elle l'a réglé ainsi (`ip_ban_enabled`), finit par BANNIR l'adresse. Un essai refusé à chaque
//! relecture mettrait ce Mac à la porte.
//!
//! Tout ce qui ne lit rien est pur, dans [`maison`].
//!
//! Construire : `dashboard-plugin build exemples/home-assistant`
//! Essayer sans réseau : `dashboard-plugin run exemples/home-assistant --reglage server=ha.local:8123
//! --reponses exemples/home-assistant/essai/reponses.json`

pub mod maison;

use dashboard_plugin_pdk::prelude::*;
use maison::{Carte, Maison};

/// La lecture avec les pièces, telle que le manifeste la nomme.
pub const LECTURE_MAISON: &str = "home";
/// La lecture sans les pièces.
pub const LECTURE_ETATS: &str = "states";

fn rendre(entree: &Entree) -> Result<Reponse, Erreur> {
    let config = Config::depuis(entree)?;
    let lue = http::lire(config.lecture()).map_err(|e| Erreur::Service(phrase_echec(&e)))?;
    juger_statut(lue.statut, config.avec_pieces)?;
    let maison = if config.avec_pieces { Maison::du_modele(&lue.corps) } else { Maison::des_etats(&lue.corps) }
        .map_err(Erreur::Service)?;
    let carte = maison::carte(&maison, &config.pieces).map_err(Erreur::Configuration)?;
    Ok(reponse(maintenant(), &carte))
}

dashboard_plugin_pdk::exporter!(rendre);

/// Ce que la personne a réglé. L'adresse n'y est pas : le module n'en a pas l'usage, c'est Muro qui la remplit.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Config {
    /// Lire les pièces (`/api/template`, compte administrateur).
    pub avec_pieces: bool,
    /// Les pièces à montrer, dans l'ordre voulu ; vide : toutes.
    pub pieces: Vec<String>,
}

impl Config {
    /// Lit les réglages.
    ///
    /// # Errors
    /// `Erreur::Configuration` : des pièces demandées sans les lire. Se taire montrerait toute la maison à la place.
    pub fn depuis(entree: &Entree) -> Result<Config, Erreur> {
        let avec_pieces = entree.booleen("read_rooms").unwrap_or(true);
        let pieces: Vec<String> = entree
            .texte("rooms")
            .unwrap_or_default()
            .split(',')
            .map(str::trim)
            .filter(|p| !p.is_empty())
            .map(str::to_owned)
            .collect();
        if !avec_pieces && !pieces.is_empty() {
            return Err(Erreur::Configuration(
                "“Rooms to show” only works with “Read rooms” turned on: clear the list, or turn it on".to_owned(),
            ));
        }
        Ok(Config { avec_pieces, pieces })
    }

    /// La lecture déclarée à demander.
    #[must_use]
    pub fn lecture(&self) -> &'static str {
        if self.avec_pieces { LECTURE_MAISON } else { LECTURE_ETATS }
    }
}

/// Un statut qui n'est pas un succès, dit par ce qu'il faut faire.
///
/// # Errors
/// `Erreur::Configuration` pour ce que la personne peut corriger, `Erreur::Service` sinon.
pub fn juger_statut(statut: u16, avec_pieces: bool) -> Result<(), Erreur> {
    match statut {
        200..=299 => Ok(()),
        // Le même 401 dit « jeton faux » et « compte sans droit d'administrateur » : les deux remèdes se disent.
        401 | 403 if avec_pieces => Err(Erreur::Configuration(format!(
            "Home Assistant refused the token ({statut}). Create a new long-lived token in your profile. If your account \
             isn't an administrator, turn off “Read rooms”"
        ))),
        401 | 403 => Err(Erreur::Configuration(format!(
            "Home Assistant refused the token ({statut}). Create a new long-lived token in your profile"
        ))),
        404 => Err(Erreur::Configuration("this address answers, but it isn't Home Assistant (404)".to_owned())),
        400 if avec_pieces => Err(Erreur::Service(
            "Home Assistant couldn't list your rooms (400). Update it, or turn off “Read rooms”".to_owned(),
        )),
        autre => Err(Erreur::Service(format!("Home Assistant answered with an error ({autre})"))),
    }
}

/// Une lecture sans réponse. La raison du système suit : elle distingue un nom introuvable d'un certificat refusé.
#[must_use]
pub fn phrase_echec(e: &EchecLecture) -> String {
    match e {
        EchecLecture::Injoignable(raison) => {
            format!("can't reach Home Assistant: check the address and the port, often 8123 ({raison})")
        }
        EchecLecture::DelaiDepasse => "Home Assistant didn't answer in time".to_owned(),
        EchecLecture::TropGrosse => {
            "Home Assistant's answer is over 1 MB. Turn on “Read rooms”: that answer is much smaller".to_owned()
        }
        EchecLecture::Redirection(s) => {
            format!("Home Assistant redirects to another address ({s}): enter the final one, with https:// if needed")
        }
        EchecLecture::Refusee(raison) => format!("Muro refused this read: {raison}"),
        EchecLecture::TropDeLectures => "too many reads".to_owned(),
    }
}

/// La réponse : la liste de repli, puis chaque objet riche.
#[must_use]
pub fn reponse(maintenant: i64, carte: &Carte) -> Reponse {
    carte.elements.iter().cloned().fold(
        Reponse::nouvelle(maintenant, carte.statut, Donnees::List(carte.liste.clone())),
        Reponse::avec_commande_riche,
    )
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used, clippy::indexing_slicing)]

    use super::*;
    use dashboard_plugin_pdk::contrat::{self, Composant, Manifeste};

    fn entree(reglages: &str) -> Entree {
        Entree::depuis_json(&format!(r#"{{"exemplaire":"principal","reglages":{reglages},"schema":2}}"#)).unwrap()
    }

    #[test]
    fn les_pieces_se_lisent_par_defaut_et_se_choisissent_dans_l_ordre() {
        let c = Config::depuis(&entree(r#"{"server":"ha.local:8123"}"#)).unwrap();
        assert_eq!(c, Config { avec_pieces: true, pieces: Vec::new() });
        assert_eq!(c.lecture(), LECTURE_MAISON);
        let c = Config::depuis(&entree(r#"{"rooms":" Kitchen , ,Living room,"}"#)).unwrap();
        assert_eq!(c.pieces, ["Kitchen", "Living room"]);
        let c = Config::depuis(&entree(r#"{"read_rooms":false}"#)).unwrap();
        assert_eq!(c.lecture(), LECTURE_ETATS);
    }

    #[test]
    fn choisir_des_pieces_sans_les_lire_se_dit() {
        let e = Config::depuis(&entree(r#"{"read_rooms":false,"rooms":"Kitchen"}"#)).unwrap_err();
        assert!(matches!(&e, Erreur::Configuration(p) if p.contains("Read rooms")), "{e:?}");
    }

    #[test]
    fn chaque_refus_dit_quoi_faire() {
        let phrase = |statut, pieces| match juger_statut(statut, pieces).unwrap_err() {
            Erreur::Configuration(p) | Erreur::Service(p) | Erreur::Interne(p) => p,
        };
        assert!(juger_statut(200, true).is_ok());
        let p = phrase(401, true);
        assert!(p.contains("refused the token (401)") && p.contains("administrator"), "{p}");
        assert!(!phrase(401, false).contains("administrator"), "sans les pièces, le droit n'est pas en cause");
        assert!(phrase(404, true).contains("isn't Home Assistant"));
        assert!(phrase(400, true).contains("Update it"));
        assert!(phrase(502, false).contains("(502)"));
        let p = phrase_echec(&EchecLecture::Injoignable("could not resolve host".to_owned()));
        assert!(p.contains("can't reach Home Assistant") && p.contains("could not resolve host"), "{p}");
    }

    fn manifeste() -> Manifeste {
        Manifeste::depuis_json(include_bytes!("../plugin.json")).unwrap()
    }

    #[test]
    fn le_manifeste_porte_les_deux_lectures_et_aucun_en_tete_de_transport() {
        let m = manifeste();
        assert_eq!(m.lectures.iter().map(|l| l.id.as_str()).collect::<Vec<_>>(), [LECTURE_MAISON, LECTURE_ETATS]);
        // Sans en-tête de transport, le module ne peut pas faire partir le jeton hors des lectures déclarées.
        assert!(matches!(&m.transport, contrat::manifeste::Transport::Wasm { entetes, hotes, .. }
            if entetes.is_empty() && hotes.is_empty()));
        assert!(m.commandes.iter().all(|c| !c.domaines.is_empty()), "chaque commande nomme ses familles");
    }

    /// Sans ce témoin, une commande renommée d'un seul côté laisserait chaque tuile sans geste.
    #[test]
    fn la_maison_enregistree_ne_cite_que_des_commandes_du_manifeste_pour_leurs_familles() {
        let lue = Maison::du_modele(include_bytes!("../essai/home.json")).unwrap();
        let carte = maison::carte(&lue, &[]).unwrap();
        let r = reponse(1_798_000_000, &carte).resoudre_commandes_riches(&manifeste().commandes);
        let relue = Reponse::depuis_json(r.en_json().as_bytes(), Composant::List).unwrap();
        assert_eq!(relue.commandes_riches.len(), carte.elements.len(), "aucun élément perdu à la relecture");
        for e in &relue.commandes_riches {
            assert_eq!(e.refus, None, "{} : {:?}", e.id, e.refus.as_ref().map(contrat::riche::RefusRiche::phrase));
        }
        let mut citees: Vec<&str> = carte.elements.iter().flat_map(ElementRiche::commandes_citees).collect();
        citees.sort_unstable();
        citees.dedup();
        let mut declarees: Vec<String> = manifeste().commandes.into_iter().map(|c| c.id).collect();
        declarees.sort_unstable();
        assert_eq!(citees, declarees, "la maison d'essai éprouve chaque commande du manifeste");
    }
}
