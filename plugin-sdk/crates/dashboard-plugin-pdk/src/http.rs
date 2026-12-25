//! Les lectures d'un plugin : un GET que le DASHBOARD fait pour lui.
//!
//! Le module n'a pas de réseau. Une lecture devient une ligne vers l'application, qui juge l'adresse (http ou https, un
//! site que le manifeste déclare dans `hotes` ou que la personne a choisi dans un réglage de type adresse), forme les
//! en-têtes que le module NOMME (le jeton y est mis par l'application, le module ne le voit jamais), l'envoie sans
//! cookie et sans suivre de redirection, et rend statut, en-têtes et corps (1 Mo au plus). Seize lectures par rendu.

use serde::de::DeserializeOwned;

use crate::Erreur;
use crate::liaisons::dashboard::plugin::hote;

/// Une réponse lue, quel que soit son statut (un 404 est une réponse : c'est au plugin d'en juger, [`ReponseHttp::reussie`]).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReponseHttp {
    /// Le statut HTTP.
    pub statut: u16,
    /// Les en-têtes de la réponse, noms en minuscules (32 au plus, jamais `set-cookie`).
    pub entetes: Vec<(String, String)>,
    /// Le corps, tel qu'il est arrivé.
    pub corps: Vec<u8>,
}

impl ReponseHttp {
    /// La valeur d'un en-tête (nom sans casse), la première s'il y en a plusieurs.
    #[must_use]
    pub fn entete(&self, nom: &str) -> Option<&str> {
        self.entetes.iter().find(|(n, _)| n.eq_ignore_ascii_case(nom)).map(|(_, v)| v.as_str())
    }

    /// La réponse si son statut est 2xx ; sinon une erreur de service qui dit le statut (jamais le corps : il peut
    /// porter ce que la personne ne veut pas voir écrit sur son mur).
    ///
    /// # Errors
    /// `Erreur::Service` pour tout statut hors de 200–299.
    pub fn reussie(self) -> Result<Self, Erreur> {
        if (200..300).contains(&self.statut) {
            Ok(self)
        } else {
            Err(Erreur::Service(match self.statut {
                401 | 403 => {
                    format!("le service refuse l'accès ({}) : le jeton est-il posé et encore valable ?", self.statut)
                }
                404 => "le service ne connaît pas cette adresse (404)".to_owned(),
                s => format!("le service a répondu {s}"),
            }))
        }
    }

    /// Le corps en UTF-8.
    ///
    /// # Errors
    /// `Erreur::Service` quand le corps n'est pas de l'UTF-8.
    pub fn texte(&self) -> Result<&str, Erreur> {
        std::str::from_utf8(&self.corps).map_err(|_| Erreur::Service("la réponse n'est pas du texte UTF-8".to_owned()))
    }

    /// Le corps lu comme du JSON, dans le type de l'auteur.
    ///
    /// # Errors
    /// `Erreur::Service` quand le corps ne se lit pas comme ce type.
    pub fn json<T: DeserializeOwned>(&self) -> Result<T, Erreur> {
        serde_json::from_slice(&self.corps).map_err(|e| Erreur::Service(format!("réponse JSON illisible : {e}")))
    }
}

/// Pourquoi une lecture n'a pas de réponse. Chaque cas a sa phrase ([`EchecLecture::phrase`]), que `?` emporte dans
/// une [`Erreur::Service`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EchecLecture {
    /// Le Dashboard ne l'a pas envoyée (site non déclaré, en-tête non déclaré, jeton à poser…) ; sa raison.
    Refusee(String),
    /// Le site ne répond pas ; la raison du système.
    Injoignable(String),
    /// Pas de réponse dans le délai (10 s, et jamais au-delà de la fin du rendu).
    DelaiDepasse,
    /// Le corps dépasse 1 Mo.
    TropGrosse,
    /// Le site a répondu par une redirection, que la boîte ne suit jamais ; son statut.
    Redirection(u16),
    /// Le rendu a déjà fait ses seize lectures.
    TropDeLectures,
}

impl EchecLecture {
    /// La phrase de la carte.
    #[must_use]
    pub fn phrase(&self) -> String {
        match self {
            EchecLecture::Refusee(raison) => format!("lecture refusée par le Dashboard : {raison}"),
            EchecLecture::Injoignable(raison) => format!("le service est injoignable : {raison}"),
            EchecLecture::DelaiDepasse => "le service n'a pas répondu à temps".to_owned(),
            EchecLecture::TropGrosse => "la réponse du service dépasse 1 Mo".to_owned(),
            EchecLecture::Redirection(s) => {
                format!(
                    "le service renvoie ailleurs ({s}) : écris l'adresse finale, la boîte ne suit pas les redirections"
                )
            }
            EchecLecture::TropDeLectures => "le plugin a dépassé ses seize lectures".to_owned(),
        }
    }
}

impl From<hote::EchecHttp> for EchecLecture {
    fn from(e: hote::EchecHttp) -> Self {
        match e {
            hote::EchecHttp::Refusee(r) => EchecLecture::Refusee(r),
            hote::EchecHttp::Injoignable(r) => EchecLecture::Injoignable(r),
            hote::EchecHttp::DelaiDepasse => EchecLecture::DelaiDepasse,
            hote::EchecHttp::TropGrosse => EchecLecture::TropGrosse,
            hote::EchecHttp::Redirection(s) => EchecLecture::Redirection(s),
            hote::EchecHttp::TropDeLectures => EchecLecture::TropDeLectures,
        }
    }
}

/// Un GET sans en-tête.
///
/// # Errors
/// La lecture n'a pas de réponse (voir [`EchecLecture`]).
pub fn get(url: &str) -> Result<ReponseHttp, EchecLecture> {
    get_avec(url, &[])
}

/// Une lecture DÉCLARÉE par le manifeste (`lectures` / `reads`), demandée par son identifiant : adresse, méthode, en-têtes et
/// corps fixe y sont écrits, le module n'en choisit rien. C'est la seule façon de lire par `POST`. Elle compte dans les
/// seize lectures du rendu.
///
/// # Errors
/// La lecture n'a pas de réponse (voir [`EchecLecture`]) ; `Refusee` quand le manifeste ne déclare pas cet identifiant.
pub fn lire(id: &str) -> Result<ReponseHttp, EchecLecture> {
    get(&adresse_de_lecture(id))
}

/// L'adresse réservée d'une lecture déclarée (`dashboard_plugin::lecture_declaree::PREFIXE_LECTURE`).
fn adresse_de_lecture(id: &str) -> String {
    format!("lecture:{id}")
}

/// Un GET avec les en-têtes que le manifeste déclare, NOMMÉS (`"authorization"`, sans casse) : le Dashboard les forme
/// d'après le manifeste, jeton compris. Un nom que le manifeste ne déclare pas refuse la lecture entière.
///
/// # Errors
/// La lecture n'a pas de réponse (voir [`EchecLecture`]).
pub fn get_avec(url: &str, entetes: &[&str]) -> Result<ReponseHttp, EchecLecture> {
    // Le contrat passe les noms en UNE chaîne séparée par des virgules (voir `http-get` dans le WIT) ; un nom qui
    // porterait lui-même une virgule n'est pas un nom d'en-tête, l'application le refuserait de toute façon.
    let r = hote::http_get(url, &entetes.join(","))?;
    Ok(ReponseHttp {
        statut: r.statut,
        entetes: r.entetes.into_iter().map(|e| (e.nom, e.valeur)).collect(),
        corps: r.corps,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reponse(statut: u16, corps: &str) -> ReponseHttp {
        ReponseHttp {
            statut,
            entetes: vec![("content-type".to_owned(), "application/json".to_owned())],
            corps: corps.as_bytes().to_vec(),
        }
    }

    #[test]
    fn un_statut_2xx_passe_les_autres_disent_leur_code() {
        assert!(reponse(200, "").reussie().is_ok());
        assert!(reponse(204, "").reussie().is_ok());
        assert_eq!(
            reponse(404, "secret").reussie(),
            Err(Erreur::Service("le service ne connaît pas cette adresse (404)".to_owned()))
        );
        let Err(Erreur::Service(m)) = reponse(401, "secret").reussie() else { unreachable!("401 devait échouer") };
        assert!(m.contains("401") && m.contains("jeton") && !m.contains("secret"), "{m}");
        let Err(Erreur::Service(m)) = reponse(503, "secret").reussie() else { unreachable!("503 devait échouer") };
        assert!(m.contains("503") && !m.contains("secret"), "le corps n'est jamais recopié : {m}");
        let Err(Erreur::Service(m)) = reponse(302, "").reussie() else { unreachable!("302 devait échouer") };
        assert!(m.contains("302"), "{m}");
    }

    #[test]
    fn une_lecture_declaree_se_demande_par_son_adresse_reservee() {
        assert_eq!(adresse_de_lecture("etats"), "lecture:etats");
    }

    #[test]
    fn le_corps_se_lit_en_texte_ou_en_json() {
        let r = reponse(200, r#"{"state":"on"}"#);
        assert_eq!(r.texte(), Ok(r#"{"state":"on"}"#));
        #[derive(serde::Deserialize, Debug, PartialEq)]
        struct Etat {
            state: String,
        }
        assert_eq!(r.json::<Etat>(), Ok(Etat { state: "on".to_owned() }));
        assert!(matches!(reponse(200, "pas du json").json::<Etat>(), Err(Erreur::Service(_))));
        let binaire = ReponseHttp { statut: 200, entetes: vec![], corps: vec![0xff, 0xfe] };
        assert!(matches!(binaire.texte(), Err(Erreur::Service(_))));
    }

    #[test]
    fn un_entete_se_trouve_sans_casse() {
        let r = reponse(200, "");
        assert_eq!(r.entete("Content-Type"), Some("application/json"));
        assert_eq!(r.entete("etag"), None);
    }

    #[test]
    fn chaque_echec_a_sa_phrase_et_devient_une_erreur_de_service() {
        let cas = [
            EchecLecture::Refusee("site non déclaré".to_owned()),
            EchecLecture::Injoignable("connexion refusée".to_owned()),
            EchecLecture::DelaiDepasse,
            EchecLecture::TropGrosse,
            EchecLecture::Redirection(301),
            EchecLecture::TropDeLectures,
        ];
        let phrases: Vec<String> = cas.iter().map(EchecLecture::phrase).collect();
        for (e, p) in cas.into_iter().zip(&phrases) {
            assert!(!p.is_empty());
            assert_eq!(Erreur::from(e), Erreur::Service(p.clone()));
        }
        let mut uniques = phrases.clone();
        uniques.sort();
        uniques.dedup();
        assert_eq!(uniques.len(), phrases.len(), "deux échecs ne se disent pas pareil");
        assert!(phrases.iter().any(|p| p.contains("301")));
    }
}
