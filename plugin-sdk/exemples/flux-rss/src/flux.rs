//! La lecture d'un flux, PURE : du texte XML aux articles, et d'une date d'article à ce que sa ligne affiche. Rien ici ne
//! lit le réseau ni l'heure (`lib.rs` les donne) : les tests natifs éprouvent tout ce fichier, la boîte éprouve le reste
//! (`dashboard-plugin run --reponses`).
//!
//! Trois familles de flux, reconnues à leur racine : RSS 2.0 (`<rss><channel><item>`), RSS 1.0 (`<rdf:RDF>`, les
//! `<item>` à côté du `<channel>`) et Atom (`<feed><entry>`). Les préfixes d'espace de noms sont ignorés : seul le nom
//! local compte (`dc:date` est une `date`).

use quick_xml::Reader;
use quick_xml::escape::resolve_predefined_entity;
use quick_xml::events::Event;

/// Un article du flux.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Article {
    /// Le titre, blancs réduits à une espace.
    pub titre: String,
    /// La date de publication (à défaut, de mise à jour), en secondes depuis 1970 ; absente ou illisible = `None`.
    pub date: Option<i64>,
}

/// Ce qu'un flux donne.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Flux {
    /// Le titre du flux (celui du `<channel>` ou du `<feed>`).
    pub titre: Option<String>,
    /// Les articles, dans l'ordre du document.
    pub articles: Vec<Article>,
}

/// Les bornes de la lecture. Le corps d'une lecture de la boîte fait 1 Mo au plus ; ces bornes gardent le calcul loin
/// des 2 s de la boîte même pour un document hostile.
pub mod bornes {
    /// Articles lus au plus. Au-delà, le reste du document n'est pas lu (ni jugé).
    pub const ARTICLES_LUS: usize = 200;
    /// Profondeur d'imbrication au plus : un flux en a quatre ou cinq.
    pub const PROFONDEUR: usize = 32;
    /// Octets gardés d'un titre ou d'une date ; le reste du champ est ignoré.
    pub const CHAMP: usize = 2048;
}

/// Pourquoi un flux ne se lit pas.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Illisible {
    /// Rien qu'un document vide (ou des commentaires).
    Vide,
    /// Le document n'est pas du XML bien formé.
    PasDuXml(String),
    /// Du XML, mais pas un flux : la racine est nommée (une page HTML dit « html »).
    PasUnFlux(String),
    /// Le document s'arrête avant d'avoir fermé ses éléments.
    Tronque,
    /// Plus de [`bornes::PROFONDEUR`] éléments imbriqués.
    TropProfond,
}

impl Illisible {
    /// La phrase de la carte.
    #[must_use]
    pub fn phrase(&self) -> String {
        match self {
            Illisible::Vide => "le flux est vide".to_owned(),
            Illisible::PasDuXml(detail) => format!("le flux n'est pas du XML lisible ({detail})"),
            Illisible::PasUnFlux(racine) => {
                let racine: String = racine.chars().take(24).collect();
                format!("l'adresse ne rend pas un flux RSS ou Atom (document « {racine} »)")
            }
            Illisible::Tronque => "le flux s'arrête au milieu d'un élément".to_owned(),
            Illisible::TropProfond => "le flux est imbriqué trop profondément".to_owned(),
        }
    }
}

/// Le champ dont le texte est en train d'être lu.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Champ {
    TitreFlux,
    TitreArticle,
    Publie,
    MisAJour,
}

/// Un article en cours de lecture : ses champs bruts, et la profondeur de son élément (fermé quand la pile y revient).
#[derive(Debug, Default)]
struct EnCours {
    titre: Option<String>,
    publie: Option<String>,
    mis_a_jour: Option<String>,
    niveau: usize,
}

/// Lit un flux RSS 2.0, RSS 1.0 ou Atom.
///
/// Le lecteur ne développe AUCUNE entité déclarée par le document (seules les cinq du XML et les références de
/// caractère `&#233;` sont lues ; une autre reste écrite telle quelle) et ne suit rien : un document hostile ne peut que
/// se faire refuser. Un article sans titre est sauté (il n'aurait rien à montrer).
///
/// # Errors
/// [`Illisible`] : document vide, mal formé, tronqué, trop imbriqué, ou qui n'est pas un flux.
pub fn lire(xml: &str) -> Result<Flux, Illisible> {
    let mut lecteur = Reader::from_str(xml);
    // Déjà vrai par défaut : écrit pour qu'un changement de version de quick-xml ne le retire pas en silence. Un
    // élément fermé sous un autre nom est un document mal formé, pas un flux à deviner.
    lecteur.config_mut().check_end_names = true;
    let mut pile: Vec<String> = Vec::new();
    let mut flux = Flux::default();
    let mut racine_vue = false;
    let mut article: Option<EnCours> = None;
    let mut champ: Option<(Champ, usize)> = None;
    let mut tampon = String::new();

    loop {
        let evenement = lecteur.read_event().map_err(|e| Illisible::PasDuXml(extrait(&e.to_string())))?;
        match evenement {
            Event::Start(e) => {
                let nom = e.local_name().as_ref().to_owned();
                juger_racine(&mut racine_vue, &nom)?;
                if pile.len() >= bornes::PROFONDEUR {
                    return Err(Illisible::TropProfond);
                }
                if champ.is_none() {
                    let parent = pile.last().map(String::as_str);
                    if matches!(nom.as_str(), "item" | "entry") && article.is_none() {
                        article = Some(EnCours { niveau: pile.len(), ..EnCours::default() });
                    } else if let Some(c) = champ_ouvert(parent, &nom, article.is_some(), flux.titre.is_some()) {
                        champ = Some((c, pile.len()));
                        tampon.clear();
                    }
                }
                pile.push(nom);
            }
            Event::End(_) => {
                pile.pop();
                if let Some((c, niveau)) = champ
                    && pile.len() == niveau
                {
                    ranger(c, reduire_blancs(&tampon), &mut flux, article.as_mut());
                    champ = None;
                }
                if article.as_ref().is_some_and(|a| a.niveau == pile.len())
                    && let Some(a) = article.take()
                    && let Some(fini) = finir(a)
                {
                    flux.articles.push(fini);
                    if flux.articles.len() >= bornes::ARTICLES_LUS {
                        return Ok(flux);
                    }
                }
            }
            Event::Empty(e) => juger_racine(&mut racine_vue, e.local_name().as_ref())?,
            Event::Text(t) if champ.is_some() => ajouter(&mut tampon, &t.xml10_content()),
            Event::CData(t) if champ.is_some() => ajouter(&mut tampon, &t.xml10_content()),
            Event::GeneralRef(r) if champ.is_some() => {
                if r.is_char_ref() {
                    // Une référence illisible (`&#xZZ;`, `&#0;`) ne casse pas le flux : elle n'écrit rien.
                    if let Ok(Some(c)) = r.resolve_char_ref() {
                        ajouter(&mut tampon, c.encode_utf8(&mut [0; 4]));
                    }
                } else {
                    let nom = r.xml10_content();
                    match resolve_predefined_entity(&nom) {
                        Some(s) => ajouter(&mut tampon, s),
                        None => ajouter(&mut tampon, &format!("&{nom};")),
                    }
                }
            }
            Event::Eof => {
                if !racine_vue {
                    return Err(Illisible::Vide);
                }
                if !pile.is_empty() {
                    return Err(Illisible::Tronque);
                }
                return Ok(flux);
            }
            _ => {}
        }
    }
}

/// La racine d'un flux : `rss`, `RDF` (RSS 1.0) ou `feed` (Atom). Jugée au premier élément, une fois.
fn juger_racine(vue: &mut bool, nom: &str) -> Result<(), Illisible> {
    if *vue {
        return Ok(());
    }
    *vue = true;
    if matches!(nom, "rss" | "RDF" | "feed") { Ok(()) } else { Err(Illisible::PasUnFlux(nom.to_owned())) }
}

/// Le champ qu'ouvre un élément `nom` sous `parent`, s'il en ouvre un. Le titre du flux est le premier `title` du
/// `channel` ou du `feed` (pas celui de `<image>`, ni celui de la `<source>` d'un article Atom).
fn champ_ouvert(parent: Option<&str>, nom: &str, dans_article: bool, titre_flux_lu: bool) -> Option<Champ> {
    match (parent, nom) {
        (Some("channel" | "feed"), "title") if !dans_article && !titre_flux_lu => Some(Champ::TitreFlux),
        (Some("item" | "entry"), "title") if dans_article => Some(Champ::TitreArticle),
        (Some("item" | "entry"), "pubDate" | "published" | "date" | "issued") if dans_article => Some(Champ::Publie),
        (Some("item" | "entry"), "updated" | "modified") if dans_article => Some(Champ::MisAJour),
        _ => None,
    }
}

/// Range le texte d'un champ fermé. Un champ vide ne range rien ; le premier rangé gagne (un article à deux `title`
/// garde le premier).
fn ranger(c: Champ, valeur: String, flux: &mut Flux, article: Option<&mut EnCours>) {
    if valeur.is_empty() {
        return;
    }
    match (c, article) {
        (Champ::TitreFlux, _) => {
            flux.titre.get_or_insert(valeur);
        }
        (Champ::TitreArticle, Some(a)) => {
            a.titre.get_or_insert(valeur);
        }
        (Champ::Publie, Some(a)) => {
            a.publie.get_or_insert(valeur);
        }
        (Champ::MisAJour, Some(a)) => {
            a.mis_a_jour.get_or_insert(valeur);
        }
        _ => {}
    }
}

fn finir(a: EnCours) -> Option<Article> {
    let date = a.publie.as_deref().and_then(lire_date).or_else(|| a.mis_a_jour.as_deref().and_then(lire_date));
    Some(Article { titre: a.titre?, date })
}

/// Ajoute à `tampon` sans dépasser [`bornes::CHAMP`] octets, coupé sur une frontière de caractère.
fn ajouter(tampon: &mut String, s: &str) {
    let reste = bornes::CHAMP.saturating_sub(tampon.len());
    let mut fin = reste.min(s.len());
    while !s.is_char_boundary(fin) {
        fin -= 1;
    }
    tampon.push_str(s.get(..fin).unwrap_or_default());
}

fn reduire_blancs(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Le début d'un message d'erreur du lecteur, pour la carte.
fn extrait(s: &str) -> String {
    let mut e: String = s.chars().take(80).collect();
    if s.chars().count() > 80 {
        e.push('…');
    }
    e
}

// MARK: - Les dates

// Les dates des articles, RFC 822 (RSS 2.0) ou RFC 3339 (Atom, `dc:date`), se lisent par la lecture partagée du kit,
// éprouvée dans le pdk : la caisse Square lit les mêmes formes.
pub use dashboard_plugin_pdk::temps::lire_date;
use dashboard_plugin_pdk::temps::{Fuseau, jour_local};

const MOIS: [&str; 12] =
    ["janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc."];

/// Ce que la ligne d'un article affiche à droite : son âge tant qu'il est court (« à l'instant », « 12 min », « 3 h »,
/// « 2 j »), puis le jour, dans le fuseau du Mac (« 25 nov. », « 25 nov. 2025 » une autre année) : le jour d'un article
/// est celui qu'avait la pendule du Mac à l'instant de sa date, heure d'été ou d'hiver de ce jour-là. Une date à venir
/// de plus de cinq minutes (horloge du serveur en avance, article programmé) se dit par son jour, jamais par un âge
/// négatif.
#[must_use]
pub fn quand(date: i64, maintenant: i64, fuseau: &impl Fuseau) -> String {
    let age = maintenant - date;
    match age {
        -300..60 => return "à l'instant".to_owned(),
        60..3600 => return format!("{} min", age / 60),
        3600..86_400 => return format!("{} h", age / 3600),
        86_400..604_800 => return format!("{} j", age / 86_400),
        _ => {}
    }
    let jour = jour_local(date, fuseau);
    let cette_annee = jour_local(maintenant, fuseau).annee;
    let mois = usize::try_from(jour.mois - 1).ok().and_then(|i| MOIS.get(i)).copied().unwrap_or("?");
    if jour.annee == cette_annee {
        format!("{} {mois}", jour.jour)
    } else {
        format!("{} {mois} {}", jour.jour, jour.annee)
    }
}

/// Un texte qui tient en `max` caractères, « … » compris : coupé entre deux mots quand la coupure garde au moins la
/// moitié de la place, sinon au caractère (un mot trop long pour la ligne).
#[must_use]
pub fn couper(texte: &str, max: usize) -> String {
    if texte.chars().count() <= max {
        return texte.to_owned();
    }
    let place = max.saturating_sub(1);
    let garde: String = texte.chars().take(place).collect();
    let fin_de_mot = texte.chars().nth(place) == Some(' ');
    let coupe = if fin_de_mot {
        garde.as_str()
    } else {
        match garde.rfind(' ') {
            Some(i) if garde.get(..i).is_some_and(|d| d.chars().count() >= max / 2) => garde.get(..i).unwrap_or(&garde),
            _ => garde.as_str(),
        }
    };
    format!("{}…", coupe.trim_end())
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used, clippy::indexing_slicing)]

    use super::*;
    use dashboard_plugin_pdk::temps::Fixe;

    /// Le 25/11/2026 à 12:00 UTC.
    const MIDI: i64 = 1_795_608_000;

    fn titres(f: &Flux) -> Vec<&str> {
        f.articles.iter().map(|a| a.titre.as_str()).collect()
    }

    #[test]
    fn le_temoin_de_l_horloge_est_le_bon_jour() {
        // Les formes de date elles-mêmes s'éprouvent dans le pdk (`temps`) ; ici, le témoin des tests de `quand`.
        assert_eq!(lire_date("2026-11-25T12:00:00Z"), Some(MIDI));
        assert_eq!(jour_local(MIDI, &Fixe(0)), dashboard_plugin_pdk::temps::Jour::nouveau(2026, 11, 25).unwrap());
    }

    #[test]
    fn un_flux_rss_2_donne_son_titre_et_ses_articles() {
        let xml = r#"<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
  <title>Le carnet de l'atelier</title>
  <image><title>Logo</title></image>
  <item><title>Changer   une
     batterie</title><pubDate>Wed, 25 Nov 2026 09:00:00 +0100</pubDate></item>
  <item><title><![CDATA[Souder <proprement>]]></title><pubDate>Mon, 23 Nov 2026 18:30:00 GMT</pubDate></item>
  <item><title>Prix &amp; d&#233;lais</title></item>
</channel></rss>"#;
        let f = lire(xml).unwrap();
        assert_eq!(f.titre.as_deref(), Some("Le carnet de l'atelier"), "jamais le titre de <image>");
        assert_eq!(titres(&f), ["Changer une batterie", "Souder <proprement>", "Prix & délais"]);
        assert_eq!(f.articles[0].date, Some(MIDI - 4 * 3600), "09:00 +0100 = 08:00 UTC");
        assert_eq!(f.articles[1].date, lire_date("2026-11-23T18:30:00Z"));
        assert_eq!(f.articles[2].date, None);
    }

    #[test]
    fn un_flux_atom_prefere_la_publication_et_ignore_la_source() {
        let xml = r#"<feed xmlns="http://www.w3.org/2005/Atom"><title type="text">Journal</title>
  <entry><title>Premier</title><updated>2026-11-25T10:00:00Z</updated><published>2026-11-20T10:00:00+02:00</published>
    <source><title>Autre flux</title></source></entry>
  <entry><title type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml">Mis <b>à jour</b></div></title><updated>2026-11-24T10:00:00Z</updated></entry>
</feed>"#;
        let f = lire(xml).unwrap();
        assert_eq!(f.titre.as_deref(), Some("Journal"));
        assert_eq!(titres(&f), ["Premier", "Mis à jour"], "le titre xhtml se lit en texte ; la source ne compte pas");
        assert_eq!(f.articles[0].date, lire_date("2026-11-20T08:00:00Z"), "published gagne sur updated");
        assert_eq!(f.articles[1].date, lire_date("2026-11-24T10:00:00Z"));
    }

    #[test]
    fn un_flux_rss_1_lit_ses_items_a_cote_du_channel() {
        let xml = r#"<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel><title>Veille</title></channel>
  <item><title>Un</title><dc:date>2026-11-25</dc:date></item>
</rdf:RDF>"#;
        let f = lire(xml).unwrap();
        assert_eq!((f.titre.as_deref(), titres(&f)), (Some("Veille"), vec!["Un"]));
        assert_eq!(f.articles[0].date, lire_date("2026-11-25T00:00:00Z"));
    }

    #[test]
    fn un_article_sans_titre_est_saute() {
        let f = lire(
            "<rss><channel><item><description>rien</description></item><item><title>Oui</title></item></channel></rss>",
        )
        .unwrap();
        assert_eq!(titres(&f), ["Oui"]);
    }

    #[test]
    fn ce_qui_n_est_pas_un_flux_est_dit() {
        assert_eq!(lire(""), Err(Illisible::Vide));
        assert_eq!(lire("<!-- rien -->"), Err(Illisible::Vide));
        assert_eq!(
            lire("<!DOCTYPE html><html><body>Bienvenue</body></html>"),
            Err(Illisible::PasUnFlux("html".to_owned()))
        );
        assert_eq!(lire("<rss><channel><item><title>x</title></item>"), Err(Illisible::Tronque));
        assert!(matches!(lire("<rss><channel></rss>"), Err(Illisible::PasDuXml(_))), "fermé sous un autre nom");
        let profond = format!("<rss>{}{}</rss>", "<a>".repeat(40), "</a>".repeat(40));
        assert_eq!(lire(&profond), Err(Illisible::TropProfond));
        assert!(Illisible::PasUnFlux("html".to_owned()).phrase().contains("« html »"));
    }

    #[test]
    fn une_entite_declaree_n_est_jamais_developpee() {
        // Le « milliard de rires » : une entité qui en contient dix, qui en contiennent dix… Rien n'est développé.
        let xml = r#"<!DOCTYPE rss [<!ENTITY a "rire"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;">]>
<rss><channel><item><title>&b;</title></item></channel></rss>"#;
        let f = lire(xml).unwrap();
        assert_eq!(titres(&f), ["&b;"], "l'entité reste écrite, jamais développée");
    }

    #[test]
    fn un_champ_geant_et_trop_d_articles_restent_bornes() {
        let geant = "é".repeat(5000);
        let f = lire(&format!("<rss><channel><item><title>{geant}</title></item></channel></rss>")).unwrap();
        assert!(f.articles[0].titre.len() <= bornes::CHAMP, "{}", f.articles[0].titre.len());
        let items = "<item><title>t</title></item>".repeat(bornes::ARTICLES_LUS + 50);
        let f = lire(&format!("<rss><channel>{items}<pas-ferme></channel></rss>")).unwrap();
        assert_eq!(f.articles.len(), bornes::ARTICLES_LUS, "la suite n'est ni lue ni jugée");
    }

    #[test]
    fn la_valeur_dit_l_age_puis_le_jour_local() {
        const PARIS: &Fixe = &Fixe(60);
        assert_eq!(quand(MIDI, MIDI + 30, PARIS), "à l'instant");
        assert_eq!(quand(MIDI + 120, MIDI, PARIS), "à l'instant", "deux minutes d'avance : l'horloge du serveur");
        assert_eq!(quand(MIDI, MIDI + 12 * 60, PARIS), "12 min");
        assert_eq!(quand(MIDI, MIDI + 3 * 3600 + 59, PARIS), "3 h");
        assert_eq!(quand(MIDI, MIDI + 2 * 86_400, PARIS), "2 j");
        assert_eq!(quand(MIDI, MIDI + 8 * 86_400, PARIS), "25 nov.");
        // 23:30 UTC le 24 est déjà le 25 à Paris (UTC+1) : le jour se dit à l'heure du Mac.
        assert_eq!(quand(MIDI - 12 * 3600 - 1800, MIDI + 9 * 86_400, PARIS), "25 nov.");
        assert_eq!(quand(MIDI - 12 * 3600 - 1800, MIDI + 9 * 86_400, &Fixe(0)), "24 nov.");
        assert_eq!(quand(MIDI - 400 * 86_400, MIDI, PARIS), "21 oct. 2025");
        assert_eq!(quand(MIDI + 3 * 86_400, MIDI, PARIS), "28 nov.", "un article programmé se dit par son jour");
        assert!(quand(MIDI - 400 * 86_400, MIDI, PARIS).chars().count() <= 16, "la borne d'une valeur de ligne");
    }

    // Les changements d'heure de Paris en 2026 (`zdump -v Europe/Paris`) : l'instant où le nouveau décalage commence.
    const PARIS_ETE_2026: i64 = 1_774_746_000; // 29/03/2026 01:00 UTC, 60 → 120
    const PARIS_HIVER_2026: i64 = 1_792_890_000; // 25/10/2026 01:00 UTC, 120 → 60

    /// Paris avec ses changements d'heure de 2026.
    fn paris() -> impl Fn(i64) -> i32 {
        |t| if (PARIS_ETE_2026..PARIS_HIVER_2026).contains(&t) { 120 } else { 60 }
    }

    #[test]
    fn le_jour_d_un_article_est_celui_de_la_pendule_a_sa_date_de_part_et_d_autre_d_un_changement() {
        // Lu le 25 novembre, bien après (plus de sept jours : le jour se dit, pas l'âge).
        let lu_le = MIDI;
        let p = paris();
        // Printemps : 22:30 UTC le 31 mars = 00:30 le 1er avril à UTC+2 ; avec l'hiver d'aujourd'hui, ce serait le 31 mars.
        let printemps = lire_date("2026-03-31T22:30:00Z").unwrap();
        assert_eq!(quand(printemps, lu_le, &p), "1 avr.");
        assert_eq!(quand(printemps, lu_le, &Fixe(60)), "31 mars", "le défaut de l'ancien décalage");
        // La veille du changement de mars, à l'heure d'hiver : 23:30 UTC le 28 = 00:30 le 29, des deux façons.
        let veille = lire_date("2026-03-28T23:30:00Z").unwrap();
        assert_eq!(quand(veille, lu_le, &p), "29 mars");
        // Automne, avant le retour : 22:30 UTC le 24 octobre = 00:30 le 25 à UTC+2.
        let avant = lire_date("2026-10-24T22:30:00Z").unwrap();
        assert_eq!(quand(avant, lu_le, &p), "25 oct.");
        // Automne, après le retour : 22:30 UTC le 25 = 23:30 le 25 à UTC+1 (l'été d'hier l'aurait rangé le 26).
        let apres = lire_date("2026-10-25T22:30:00Z").unwrap();
        assert_eq!(quand(apres, lu_le, &p), "25 oct.");
        assert_eq!(quand(apres, lu_le, &Fixe(120)), "26 oct.", "le décalage d'été, un jour trop tard");
        // Contrôle positif : un article loin de tout changement se dit pareil avec la table et avec un décalage fixe.
        let loin = lire_date("2026-11-10T09:00:00Z").unwrap();
        assert_eq!(quand(loin, lu_le, &p), quand(loin, lu_le, &Fixe(60)));
        assert_eq!(quand(loin, lu_le, &p), "10 nov.");
    }

    #[test]
    fn un_titre_long_se_coupe_entre_deux_mots() {
        assert_eq!(couper("Court", 48), "Court");
        let long = "Remplacer la nappe du clavier d'un MacBook Pro sans tout démonter";
        let c = couper(long, 48);
        assert!(c.chars().count() <= 48, "{c}");
        assert_eq!(c, "Remplacer la nappe du clavier d'un MacBook Pro…");
        assert_eq!(couper(&"a".repeat(60), 10), format!("{}…", "a".repeat(9)), "un seul mot : coupé au caractère");
        assert_eq!(
            couper("Un Anticonstitutionnellement", 12),
            "Un Anticons…",
            "la coupure entre mots garderait trop peu"
        );
    }
}
