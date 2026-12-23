//! Flux RSS : les derniers articles d'un flux RSS ou Atom, en liste. Exemple du kit des auteurs (PLAN V2 § 2.2).
//!
//! Le module ne lit qu'UN site : celui que la personne écrit dans le réglage « site » de son exemplaire. Le manifeste
//! n'en déclare aucun (`hotes` absent) : c'est le formulaire « Ajouter un exemplaire » qui le demande, et qui dit ce
//! qu'il accorde. La lecture est faite par le Dashboard (`http::get`), sans cookie ni redirection : le chemin écrit doit
//! être celui du flux lui-même.
//!
//! Tout ce qui ne lit rien est dans [`flux`] (pur, éprouvé par les tests natifs) et dans [`liste`] / [`adresse_du_flux`]
//! ici. `rendre` ne fait que les enchaîner autour de la seule lecture.
//!
//! Construire : `dashboard-plugin build exemples/flux-rss`
//! Essayer sans réseau : `dashboard-plugin run exemples/flux-rss --reglage site=carnet.exemple.fr --reponses
//! exemples/flux-rss/essai/reponses.json`

pub mod flux;

use dashboard_plugin_pdk::contrat::texte::borne;
use dashboard_plugin_pdk::prelude::*;

/// Les articles affichés sans réglage.
pub const ARTICLES_PAR_DEFAUT: usize = 6;

fn rendre(entree: &Entree) -> Result<Reponse, Erreur> {
    let adresse = adresse_du_flux(entree)?;
    let reponse = http::get(&adresse)?.reussie()?;
    let lu = flux::lire(reponse.texte()?).map_err(|e| Erreur::Service(e.phrase()))?;
    let maintenant = maintenant();
    let (statut, donnees) = liste(&lu, nombre_d_articles(entree), maintenant, &fuseau());
    Ok(Reponse::nouvelle(maintenant, statut, Donnees::List(donnees)))
}

dashboard_plugin_pdk::exporter!(rendre);

/// L'adresse du flux : `https://` (ou `http://` si le réglage « https » est éteint), le site choisi, le chemin.
///
/// Le chemin s'écrit en ASCII imprimable, sans espace ni `#`, et commence par `/`. Ce n'est pas lui qui protège le
/// Dashboard (le site de l'adresse finale est rejugé par l'analyseur strict avant toute lecture), c'est la personne : une
/// saisie fautive se dit ici, en clair, au lieu d'un refus de lecture obscur.
///
/// # Errors
/// `Erreur::Configuration` : site absent ou illisible, chemin mal écrit.
pub fn adresse_du_flux(entree: &Entree) -> Result<String, Erreur> {
    let site = entree.site("site")?;
    let chemin = entree.texte("chemin").unwrap_or("/feed.xml");
    let bien_ecrit = chemin.starts_with('/') && chemin.chars().all(|c| ('!'..='~').contains(&c) && c != '#');
    if !bien_ecrit {
        return Err(Erreur::Configuration(
            "le chemin du flux commence par « / » et s'écrit sans espace ni accent (/feed.xml)".to_owned(),
        ));
    }
    let schema = if entree.booleen("https").unwrap_or(true) { "https" } else { "http" };
    Ok(format!("{schema}://{site}{chemin}"))
}

/// Le nombre d'articles affichés : le réglage arrondi, ramené entre 1 et 12 (les douze lignes d'une liste).
#[must_use]
pub fn nombre_d_articles(entree: &Entree) -> usize {
    let Some(n) = entree.nombre("articles").filter(|n| n.is_finite()) else { return ARTICLES_PAR_DEFAUT };
    // Le plus petit k dont n est plus proche que de k + 1 : l'arrondi, sans conversion de flottant à entier.
    let k = (1_u8..12).find(|k| n < f64::from(*k) + 0.5).unwrap_or(12);
    usize::from(k)
}

/// La liste de la carte : le titre du flux, puis les `n` articles les plus récents (un article sans date après ceux qui
/// en ont une, dans l'ordre du flux). Un flux sans article se dit par une ligne, en ambre : une carte vide ne dirait
/// pas si le flux est vide ou si le plugin est en panne.
#[must_use]
pub fn liste(
    lu: &flux::Flux,
    n: usize,
    maintenant: i64,
    fuseau: &impl dashboard_plugin_pdk::temps::Fuseau,
) -> (Statut, DonneesListe) {
    let titre = lu.titre.as_deref().map(|t| flux::couper(t, borne::TITRE));
    let mut articles: Vec<&flux::Article> = lu.articles.iter().collect();
    // Tri STABLE : à date égale (ou sans date), l'ordre de l'auteur du flux.
    articles.sort_by_key(|a| std::cmp::Reverse(a.date.unwrap_or(i64::MIN)));
    let lignes: Vec<Ligne> = articles
        .into_iter()
        .take(n.clamp(1, borne::LIGNES))
        .map(|a| Ligne {
            texte: flux::couper(&a.titre, borne::LIGNE_TEXTE),
            valeur: a.date.map(|d| flux::quand(d, maintenant, fuseau)),
            statut: None,
            places: Vec::new(),
        })
        .collect();
    if lignes.is_empty() {
        let vide = Ligne { texte: "Le flux n'a aucun article".to_owned(), valeur: None, statut: Some(Statut::Warn), places: Vec::new() };
        return (Statut::Warn, DonneesListe { titre, lignes: vec![vide] });
    }
    (Statut::Ok, DonneesListe { titre, lignes })
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used, clippy::indexing_slicing)]

    use super::*;
    use dashboard_plugin_pdk::temps::Fixe;

    const MIDI: i64 = 1_795_608_000;

    fn entree(reglages: &str) -> Entree {
        Entree::depuis_json(&format!(r#"{{"exemplaire":"principal","reglages":{reglages},"schema":2}}"#)).unwrap()
    }

    fn article(titre: &str, date: Option<i64>) -> flux::Article {
        flux::Article { titre: titre.to_owned(), date }
    }

    #[test]
    fn l_adresse_part_du_site_choisi_et_du_chemin() {
        assert_eq!(
            adresse_du_flux(&entree(r#"{"site":" Carnet.Exemple.FR ","chemin":"/feed.xml","https":true}"#)).unwrap(),
            "https://carnet.exemple.fr/feed.xml",
            "le site s'écrit comme le Dashboard le juge"
        );
        assert_eq!(
            adresse_du_flux(&entree(r#"{"site":"nas.local:8080","chemin":"/rss?cat=2","https":false}"#)).unwrap(),
            "http://nas.local:8080/rss?cat=2"
        );
        assert_eq!(
            adresse_du_flux(&entree(r#"{"site":"carnet.exemple.fr"}"#)).unwrap(),
            "https://carnet.exemple.fr/feed.xml"
        );
    }

    #[test]
    fn un_chemin_mal_ecrit_ou_un_site_absent_se_disent() {
        for reglages in [
            r#"{"site":"carnet.exemple.fr","chemin":"feed.xml"}"#,
            r#"{"site":"carnet.exemple.fr","chemin":"/mon flux"}"#,
            r#"{"site":"carnet.exemple.fr","chemin":"/actualités"}"#,
            r#"{"site":"carnet.exemple.fr","chemin":"/feed#haut"}"#,
            r#"{"chemin":"/feed.xml"}"#,
            r#"{"site":"https://carnet.exemple.fr","chemin":"/feed.xml"}"#,
        ] {
            assert!(matches!(adresse_du_flux(&entree(reglages)), Err(Erreur::Configuration(_))), "{reglages}");
        }
    }

    #[test]
    fn le_nombre_d_articles_est_arrondi_et_borne() {
        for (brut, attendu) in
            [("6", 6), ("6.4", 6), ("6.6", 7), ("0", 1), ("-3", 1), ("100", 12), ("12", 12), ("\"x\"", 6)]
        {
            assert_eq!(nombre_d_articles(&entree(&format!(r#"{{"articles":{brut}}}"#))), attendu, "{brut}");
        }
        assert_eq!(nombre_d_articles(&entree("{}")), ARTICLES_PAR_DEFAUT);
    }

    #[test]
    fn la_liste_range_les_plus_recents_d_abord() {
        let lu = flux::Flux {
            titre: Some("Le carnet de l'atelier".to_owned()),
            articles: vec![
                article("Ancien", Some(MIDI - 30 * 86_400)),
                article("Sans date", None),
                article("Récent", Some(MIDI - 2 * 3600)),
                article("Hier", Some(MIDI - 86_400)),
            ],
        };
        let (statut, l) = liste(&lu, 3, MIDI, &Fixe(60));
        assert_eq!(statut, Statut::Ok);
        assert_eq!(l.titre.as_deref(), Some("Le carnet de l'atelier"));
        let vues: Vec<(&str, Option<&str>)> =
            l.lignes.iter().map(|x| (x.texte.as_str(), x.valeur.as_deref())).collect();
        assert_eq!(vues, [("Récent", Some("2 h")), ("Hier", Some("1 j")), ("Ancien", Some("26 oct."))]);
        let (_, toutes) = liste(&lu, 12, MIDI, &Fixe(60));
        assert_eq!(toutes.lignes.last().map(|x| x.texte.as_str()), Some("Sans date"), "sans date : en dernier");
    }

    #[test]
    fn un_flux_vide_se_dit_en_ambre() {
        let (statut, l) = liste(&flux::Flux::default(), 6, MIDI, &Fixe(60));
        assert_eq!(statut, Statut::Warn);
        assert_eq!(l.lignes.len(), 1);
        assert_eq!(l.lignes[0].statut, Some(Statut::Warn));
    }

    #[test]
    fn la_liste_passe_la_lecture_du_contrat_telle_quelle() {
        // Ce que le module écrit est ce que la carte affiche : aucune coupure de plus par le contrat.
        let long = "Remplacer la nappe du clavier d'un MacBook Pro sans tout démonter, ni perdre une vis";
        let lu = flux::Flux { titre: Some(long.to_owned()), articles: vec![article(long, Some(MIDI - 400 * 86_400))] };
        let (statut, l) = liste(&lu, 6, MIDI, &Fixe(60));
        let reponse = Reponse::nouvelle(MIDI, statut, Donnees::List(l.clone()));
        let relue =
            Reponse::depuis_json(reponse.en_json().as_bytes(), dashboard_plugin_pdk::contrat::Composant::List).unwrap();
        assert_eq!(relue.donnees, Donnees::List(l));
    }
}
