//! La configuration d'un exemplaire, telle que le Dashboard la passe à `rendre` : la même qu'un plugin `exec` reçoit sur
//! son entrée (`ExemplairePlugin.entreeExec`), sans fin de ligne et sans évènement :
//! `{"exemplaire":"salon","reglages":{"serveur":"nas.local:8123"},"schema":2}`. Ce sont les valeurs EFFECTIVES (saisie,
//! sinon défaut du manifeste), jamais un jeton : un jeton ne quitte pas le trousseau du Mac.
//!
//! Un plugin qui LIT `musique.source@1` (V2 §2.4e) y trouve aussi ce que joue le mur, sous
//! `"musique":{"lecture":{…}|null}` : six champs (titre, artiste, album, en_lecture, position_s, duree_s), la position
//! avancée jusqu'au lancement. Ni pochette ni clé du morceau. Un autre plugin ne reçoit jamais cette clé.

use serde_json::{Map, Value};

use crate::Erreur;
use crate::contrat::adresse;
use crate::contrat::reponse::{LectureMusique, lire_lecture};

/// La configuration d'un exemplaire.
#[derive(Debug, Clone, PartialEq)]
pub struct Entree {
    /// L'exemplaire rendu (`principal`, ou celui que la personne a ajouté : `salon`).
    pub exemplaire: String,
    /// Le schéma du manifeste.
    pub schema: i64,
    reglages: Map<String, Value>,
    musique: Option<LectureMusique>,
}

impl Entree {
    /// Lit la configuration. Un champ absent prend sa valeur par défaut (un manifeste de schéma 1 reçoit `{}`) ; seuls
    /// un texte qui n'est pas un objet JSON et une musique illisible sont refusés.
    ///
    /// # Errors
    /// `Erreur::Interne` : le Dashboard n'a pas passé un objet JSON, ou une `musique` qui ne suit pas le contrat (jamais
    /// le cas d'un Dashboard sain).
    pub fn depuis_json(brut: &str) -> Result<Entree, Erreur> {
        let Ok(Value::Object(mut o)) = serde_json::from_str::<Value>(brut) else {
            return Err(Erreur::Interne("la configuration reçue n'est pas un objet JSON".to_owned()));
        };
        let exemplaire = match o.remove("exemplaire") {
            Some(Value::String(s)) => s,
            _ => String::new(),
        };
        let schema = o.get("schema").and_then(Value::as_i64).unwrap_or(1);
        let reglages = match o.remove("reglages") {
            Some(Value::Object(r)) => r,
            _ => Map::new(),
        };
        // Les mêmes règles que la musique d'une source : un hôte qui se tromperait le dit, jamais un silence inventé.
        let musique = match o.remove("musique") {
            None => None,
            Some(Value::Object(m)) => match m.get("lecture") {
                None | Some(Value::Null) => None,
                Some(l) => Some(
                    lire_lecture(l).map_err(|e| Erreur::Interne(format!("la musique reçue ne se lit pas : {e}")))?,
                ),
            },
            Some(_) => return Err(Erreur::Interne("la musique reçue n'est pas un objet".to_owned())),
        };
        Ok(Entree { exemplaire, schema, reglages, musique })
    }

    /// Ce que joue le mur (V2 §2.4e), pour un plugin dont le manifeste LIT `musique.source@1`. `None` : rien ne joue, la
    /// source se tait, ou le manifeste ne lit pas le point (l'hôte ne passe la musique qu'à lui).
    #[must_use]
    pub fn musique(&self) -> Option<&LectureMusique> {
        self.musique.as_ref()
    }

    /// La valeur brute d'un réglage (texte, nombre, booléen), absente s'il n'est ni saisi ni pourvu d'un défaut.
    #[must_use]
    pub fn reglage(&self, cle: &str) -> Option<&Value> {
        self.reglages.get(cle)
    }

    /// Un réglage de type texte ou choix, rogné ; absent ou vide = `None`.
    #[must_use]
    pub fn texte(&self, cle: &str) -> Option<&str> {
        self.reglages.get(cle).and_then(Value::as_str).map(str::trim).filter(|s| !s.is_empty())
    }

    /// Un réglage de type nombre.
    #[must_use]
    pub fn nombre(&self, cle: &str) -> Option<f64> {
        self.reglages.get(cle).and_then(Value::as_f64)
    }

    /// Un réglage de type booléen.
    #[must_use]
    pub fn booleen(&self, cle: &str) -> Option<bool> {
        self.reglages.get(cle).and_then(Value::as_bool)
    }

    /// Un réglage texte OBLIGATOIRE : vide, c'est une erreur de configuration, avec le nom du réglage.
    ///
    /// # Errors
    /// `Erreur::Configuration` quand le réglage est absent ou vide.
    pub fn texte_requis(&self, cle: &str) -> Result<&str, Erreur> {
        self.texte(cle).ok_or_else(|| Erreur::Configuration(format!("le réglage « {cle} » est vide")))
    }

    /// Le site d'un réglage de type adresse, normalisé comme le Dashboard le normalise pour juger une lecture
    /// (`site` ou `site:port`, minuscules) : c'est CE site que le module peut lire, et l'écrire tel quel dans l'adresse
    /// garantit qu'une saisie en majuscules ou entourée de blancs passe le jugement.
    ///
    /// # Errors
    /// `Erreur::Configuration` quand le réglage est vide ou ne se lit pas comme un site.
    pub fn site(&self, cle: &str) -> Result<String, Erreur> {
        let brut = self.texte_requis(cle)?;
        match adresse::normaliser_site(brut) {
            Some((hote, Some(port))) => Ok(format!("{hote}:{port}")),
            Some((hote, None)) => Ok(hote),
            None => Err(Erreur::Configuration(format!(
                "le réglage « {cle} » ne se lit pas comme un site (nas.local ou nas.local:8123)"
            ))),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lue(brut: &str) -> Entree {
        let Ok(e) = Entree::depuis_json(brut) else { unreachable!("« {brut} » devait se lire") };
        e
    }

    #[test]
    fn la_configuration_du_dashboard_se_lit_champ_par_champ() {
        let e = lue(r#"{"exemplaire":"salon","reglages":{"ville":" Lyon ","n":3,"actif":true,"vide":""},"schema":2}"#);
        assert_eq!(e.exemplaire, "salon");
        assert_eq!(e.schema, 2);
        assert_eq!(e.texte("ville"), Some("Lyon"));
        assert_eq!(e.nombre("n"), Some(3.0));
        assert_eq!(e.booleen("actif"), Some(true));
        assert_eq!(e.texte("vide"), None, "un texte vide est absent");
        assert_eq!(e.texte("absent"), None);
        assert_eq!(e.texte("n"), None, "un nombre n'est pas un texte");
    }

    #[test]
    fn la_musique_du_mur_se_lit_pour_un_plugin_qui_lit_le_point() {
        let e = lue(
            r#"{"exemplaire":"principal","musique":{"lecture":{"album":"Nuits","artiste":"Quatuor","duree_s":312,"en_lecture":true,"position_s":84.5,"titre":"Nocturne"}},"reglages":{},"schema":2}"#,
        );
        let Some(l) = e.musique() else { unreachable!("la lecture devait se lire") };
        assert_eq!((l.titre.as_str(), l.artiste.as_str(), l.album.as_str()), ("Nocturne", "Quatuor", "Nuits"));
        assert!(l.en_lecture);
        assert!((l.position_s - 84.5).abs() < f64::EPSILON && (l.duree_s - 312.0).abs() < f64::EPSILON);
        assert_eq!((l.pochette.as_deref(), l.cle.as_deref()), (None, None), "ni pochette ni clé ne voyagent");

        assert_eq!(lue(r#"{"musique":{"lecture":null},"schema":2}"#).musique(), None, "rien ne joue");
        assert_eq!(lue(r#"{"schema":2}"#).musique(), None, "un plugin qui ne lit pas le point");
    }

    #[test]
    fn une_musique_qui_ne_suit_pas_le_contrat_est_refusee_jamais_un_silence() {
        for brut in [
            r#"{"musique":"Nocturne","schema":2}"#,
            r#"{"musique":{"lecture":{"titre":"","en_lecture":true}},"schema":2}"#,
            r#"{"musique":{"lecture":{"titre":"N","en_lecture":"oui"}},"schema":2}"#,
        ] {
            assert!(matches!(Entree::depuis_json(brut), Err(Erreur::Interne(_))), "{brut}");
        }
    }

    #[test]
    fn un_manifeste_de_schema_1_recoit_un_objet_vide() {
        let e = lue("{}");
        assert_eq!((e.exemplaire.as_str(), e.schema), ("", 1));
        assert_eq!(e.texte("x"), None);
    }

    #[test]
    fn seul_un_objet_json_est_une_configuration() {
        for brut in ["", "[]", "\"x\"", "3", "{", "null"] {
            assert!(matches!(Entree::depuis_json(brut), Err(Erreur::Interne(_))), "« {brut} » ne devait pas se lire");
        }
    }

    #[test]
    fn un_reglage_requis_vide_nomme_le_reglage() {
        let e = lue(r#"{"reglages":{"ville":"  "}}"#);
        assert_eq!(e.texte_requis("ville"), Err(Erreur::Configuration("le réglage « ville » est vide".to_owned())));
    }

    #[test]
    fn le_site_est_normalise_comme_le_juge_le_dashboard() {
        let e = lue(
            r#"{"reglages":{"a":" NAS.local:8123 ","b":"ha.local","c":"http://ha.local","d":"ha.local:0","e":"ha.local/x"}}"#,
        );
        assert_eq!(e.site("a"), Ok("nas.local:8123".to_owned()));
        assert_eq!(e.site("b"), Ok("ha.local".to_owned()));
        for cle in ["c", "d", "e"] {
            assert!(matches!(e.site(cle), Err(Erreur::Configuration(_))), "« {cle} » ne devait pas être un site");
        }
        assert!(matches!(e.site("absent"), Err(Erreur::Configuration(_))));
    }
}
