//! CE QU'UNE REQUÊTE DÉCLARÉE VISE : son adresse telle qu'un serveur la lira, et les appareils que son corps désigne.
//!
//! Un manifeste approuvé dit « pilote tes lampes ». Cette phrase n'est vraie que si rien d'autre, dans la requête, ne peut
//! désigner un second appareil. Ce module tient les règles qui la rendent vraie (mêmes règles, mêmes vecteurs d'or que
//! `CiblePlugin.swift`) :
//!
//! - une commande sur l'élément touché (`domaines`) a UNE cible : `{element.entite}` est la valeur entière d'`entity_id`, à
//!   la racine du corps, une seule fois. Aucune autre clé de cible ([`CLES_DE_CIBLE`]) à aucune profondeur, aucun texte ni
//!   nom de champ qui ait la forme d'une entité (`scene.apply` prend des entités comme noms de champ) ;
//! - son adresse nomme UN service d'une famille déclarée, `/api/services/<famille>/<service>`, et rien autour :
//!   `homeassistant/turn_off` agirait sur toutes les familles. `script/<nom>` lancerait CE script, quel que soit l'élément :
//!   un script ne connaît que [`SERVICES_DE_SCRIPT`]. `reload` relit toute la famille : refusé partout ;
//! - une LECTURE ne passe jamais par `/api/services/` : elle part sans toucher, un service agit. En `POST`, elle n'a sous
//!   `/api/` que `/api/template` ([`lecture_qui_agirait`]) ;
//! - aucune adresse déclarée ne contient `..` : le chemin approuvé doit être le chemin joint.
//!
//! Le doute refuse. Un chemin est lu comme le plus permissif des serveurs le lirait (`%2F` décodé, encore et encore, `\` pris
//! pour `/`, casse ignorée), et une entité comme Home Assistant la lit : blancs retirés, minuscules, listes à virgules.

use serde_json::Value;

use crate::domaine::{Domaine, GABARIT_ELEMENT};
use crate::reglage::PREFIXE_JETON;
use crate::secret::{Morceau, morceaux};

/// La clé du corps qui porte l'élément touché.
pub const CLE_ENTITE: &str = "entity_id";
/// Les clés par lesquelles un service de Home Assistant reçoit une cible.
pub const CLES_DE_CIBLE: [&str; 6] = [CLE_ENTITE, "area_id", "device_id", "label_id", "floor_id", "target"];
/// Le début du chemin d'un appel de service.
const CHEMIN_DES_SERVICES: &str = "/api/services/";
/// La seule adresse sous `/api/` qu'une lecture `POST` peut interroger : un modèle se calcule, il n'agit pas.
const CHEMIN_DU_MODELE: &str = "/api/template";
/// Les seuls services d'un script qui agissent sur l'entité donnée.
pub const SERVICES_DE_SCRIPT: [&str; 3] = ["turn_on", "turn_off", "toggle"];
/// Le service qui relit la configuration de toute une famille.
const SERVICE_DE_FAMILLE: &str = "reload";
/// Les en-têtes par lesquels un relais remplace l'adresse demandée : ce qui part ne serait plus ce que l'adresse dit.
pub const ENTETES_DE_REECRITURE: [&str; 2] = ["x-original-url", "x-rewrite-url"];

/// L'adresse comme le plus permissif des serveurs la lirait : chaque `%XX` décodé jusqu'à ce qu'il n'en reste aucun, `\`
/// devenu `/`, lettres ASCII en minuscules. Pour JUGER seulement : ce n'est jamais ce qui part.
fn lue_par_un_serveur(adresse: &str) -> String {
    let mut octets = adresse.as_bytes().to_vec();
    loop {
        let suivants = decoder_une_fois(&octets);
        if suivants.len() == octets.len() {
            break;
        }
        octets = suivants;
    }
    for o in &mut octets {
        *o = if *o == b'\\' { b'/' } else { o.to_ascii_lowercase() };
    }
    String::from_utf8_lossy(&octets).into_owned()
}

fn decoder_une_fois(octets: &[u8]) -> Vec<u8> {
    let chiffre = |i: usize| octets.get(i).and_then(|&o| char::from(o).to_digit(16)).and_then(|n| u8::try_from(n).ok());
    let mut sortie = Vec::with_capacity(octets.len());
    let mut i = 0;
    while let Some(&o) = octets.get(i) {
        if o == b'%'
            && let (Some(haut), Some(bas)) = (chiffre(i + 1), chiffre(i + 2))
        {
            sortie.push(haut * 16 + bas);
            i += 3;
        } else {
            sortie.push(o);
            i += 1;
        }
    }
    sortie
}

/// L'adresse contient-elle `..`, écrit ou encodé ? Où que ce soit : une adresse déclarée n'en a pas besoin, et chercher où il
/// serait sans danger, c'est parier sur la façon dont chaque serveur découpe un chemin.
#[must_use]
pub fn contient_une_remontee(adresse: &str) -> bool {
    lue_par_un_serveur(adresse).contains("..")
}

/// Ce qui suit le site d'une adresse COMPLÈTE : un serveur nommé « api » n'est pas un chemin `/api/`.
fn apres_le_site(adresse: &str) -> &str {
    let reste = adresse.split_once("://").map_or(adresse, |(_, r)| r);
    reste.find(['/', '?', '#']).and_then(|fin| reste.get(fin..)).unwrap_or("")
}

/// Les morceaux d'une adresse, de toutes les façons dont un serveur pourrait les découper. L'adresse est coupée au premier
/// `?` ou `#` BRUT avant tout décodage : un `..` de la requête n'efface rien du chemin. Chaque moitié est lue « .. » écrits
/// PUIS résolus, sans barres doublées, sans « . », sans ce qui suit un `;`.
fn decoupages(adresse: &str) -> Vec<Vec<String>> {
    let suite = apres_le_site(adresse);
    let (chemin, requete) = suite.split_at(suite.find(['?', '#']).unwrap_or(suite.len()));
    let mut listes = Vec::with_capacity(4);
    for (partie, separateurs) in [(chemin, "/"), (requete, "/?#&=")] {
        let lue = lue_par_un_serveur(partie);
        let ecrits: Vec<String> = lue
            .split(|c| separateurs.contains(c))
            .map(|m| m.split(';').next().unwrap_or_default().to_owned())
            .filter(|m| !m.is_empty() && m != ".")
            .collect();
        let mut resolus: Vec<String> = Vec::with_capacity(ecrits.len());
        for m in &ecrits {
            if m == ".." {
                resolus.pop();
            } else {
                resolus.push(m.clone());
            }
        }
        listes.push(ecrits);
        listes.push(resolus);
    }
    listes
}

/// L'adresse appelle-t-elle un service de Home Assistant (`/api/services/…`), quelle que soit son écriture ? La liste des
/// services (`/api/services`, sans rien derrière) n'en appelle aucun.
#[must_use]
pub fn appelle_un_service(adresse: &str) -> bool {
    lue_par_un_serveur(apres_le_site(adresse)).contains(CHEMIN_DES_SERVICES)
        || decoupages(adresse)
            .iter()
            .any(|l| l.windows(3).any(|m| matches!(m, [a, s, _] if a == "api" && s == "services")))
}

/// L'adresse mène-t-elle SOUS `/api/`, quelle que soit son écriture ?
#[must_use]
pub fn sous_api(adresse: &str) -> bool {
    lue_par_un_serveur(apres_le_site(adresse)).contains("/api/")
        || decoupages(adresse).iter().any(|l| l.iter().rev().skip(1).any(|m| m == "api"))
}

/// Pourquoi cette LECTURE pourrait agir : elle appelle un service ; ou c'est un `POST` sous `/api/` (un webhook, un
/// évènement, l'assistant, une intention) qui n'est pas `/api/template`. `None` : elle peut partir sans toucher.
#[must_use]
pub fn lecture_qui_agirait(adresse: &str, post: bool) -> Option<&'static str> {
    if appelle_un_service(adresse) {
        return Some("une lecture n'appelle pas un service (/api/services/…)");
    }
    let suite = apres_le_site(adresse);
    let (chemin, requete) = suite.split_at(suite.find(['?', '#']).unwrap_or(suite.len()));
    let jugee = if chemin == CHEMIN_DU_MODELE { format!("http://x{requete}") } else { adresse.to_owned() };
    (post && sous_api(&jugee)).then_some("sous /api/, une lecture POST n'interroge que /api/template")
}

/// L'adresse d'une commande sur l'élément touché nomme-t-elle UN service d'une des familles déclarées, sans rien autour ?
/// Jugée sur ce que le manifeste écrit, octet pour octet : ni encodage, ni requête, ni réglage dans le chemin.
#[must_use]
pub fn vise_une_famille(url: &str, domaines: &[Domaine]) -> bool {
    // Le site : `{reglage.serveur.origine}`, ou un protocole puis un site (écrit, ou un réglage).
    let chemin = match url.strip_prefix(PREFIXE_JETON) {
        Some(origine) => origine.split_once('}').map(|(_, chemin)| chemin),
        None => url
            .split_once("://")
            .and_then(|(_, reste)| reste.find(['/', '?', '#']).and_then(|fin_du_site| reste.get(fin_du_site..))),
    };
    let Some((famille, service)) =
        chemin.and_then(|c| c.strip_prefix(CHEMIN_DES_SERVICES)).and_then(|c| c.split_once('/'))
    else {
        return false;
    };
    domaines.iter().any(|d| d.as_str() == famille)
        && mot_d_entite(service)
        && service != SERVICE_DE_FAMILLE
        && (famille != Domaine::Script.as_str() || SERVICES_DE_SCRIPT.contains(&service))
}

/// Des minuscules, des chiffres et des tirets bas, un au moins.
fn mot_d_entite(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|o| o.is_ascii_lowercase() || o.is_ascii_digit() || o == b'_')
}

/// Ce texte désigne-t-il une entité (`lock.entree`), ou une liste qui en contient une ? Lu comme Home Assistant le lit : à
/// chaque virgule, blancs retirés, en minuscules (le signe Kelvin, U+212A, y devient « k »). De N'IMPORTE QUELLE famille :
/// `group.tout` en vaut plusieurs.
#[must_use]
pub fn designe_une_entite(texte: &str) -> bool {
    texte.split(',').any(|morceau| {
        let lue: String = morceau
            .trim_matches(|c: char| c.is_whitespace() || c.is_control())
            .chars()
            .map(|c| if c == '\u{212a}' { 'k' } else { c.to_ascii_lowercase() })
            .collect();
        // Une lettre au moins dans la famille : « 1.5 » est un nombre.
        lue.split_once('.').is_some_and(|(famille, objet)| {
            mot_d_entite(famille) && mot_d_entite(objet) && famille.bytes().any(|o| o.is_ascii_lowercase())
        })
    })
}

/// Le corps d'une commande sur l'élément touché : une seule cible, l'élément.
///
/// # Errors
/// La raison, que la commande place dans son refus.
pub(crate) fn verifier_une_seule_cible(corps: Option<&Value>) -> Result<(), String> {
    let absent = || format!("le corps doit porter « \"{CLE_ENTITE}\": \"{GABARIT_ELEMENT}\" » à sa racine");
    let Some(Value::Object(racine)) = corps else { return Err(absent()) };
    if racine.get(CLE_ENTITE).and_then(Value::as_str) != Some(GABARIT_ELEMENT) {
        return Err(absent());
    }
    racine.iter().filter(|(cle, _)| *cle != CLE_ENTITE).try_for_each(|(cle, valeur)| {
        verifier_cle(cle)?;
        sans_autre_cible(valeur)
    })
}

fn verifier_cle(cle: &str) -> Result<(), String> {
    if CLES_DE_CIBLE.iter().any(|c| c.eq_ignore_ascii_case(cle)) || designe_une_entite(cle) {
        return Err(format!("« {cle} » désignerait un autre appareil que celui qu'on touche"));
    }
    Ok(())
}

fn sans_autre_cible(v: &Value) -> Result<(), String> {
    match v {
        Value::Null | Value::Bool(_) | Value::Number(_) => Ok(()),
        Value::Array(liste) => liste.iter().try_for_each(sans_autre_cible),
        Value::Object(champs) => champs.iter().try_for_each(|(cle, valeur)| {
            verifier_cle(cle)?;
            sans_autre_cible(valeur)
        }),
        Value::String(s) => {
            if s.contains(GABARIT_ELEMENT) {
                return Err(format!("« {GABARIT_ELEMENT} » se cite une seule fois"));
            }
            // Un gabarit tient la place d'une valeur : « lock.{reglage.porte} » désigne une serrure, quoi qu'on y règle.
            let modele: String = morceaux(s).map(|m| if let Ok(Morceau::Texte(t)) = m { t } else { "x" }).collect();
            if designe_une_entite(&modele) {
                return Err(format!("« {s} » désignerait un autre appareil que celui qu'on touche"));
            }
            Ok(())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn une_adresse_se_lit_comme_le_plus_permissif_des_serveurs() {
        assert_eq!(lue_par_un_serveur("http://H/A%252fB%5cC%zz%4"), "http://h/a/b/c%zz%4");
        for service in ["http://h/api/services/", "http://h/api/x/../services/lock/lock", "http://h/api/services/a"] {
            assert!(appelle_un_service(service), "{service}");
        }
        for autre in
            ["http://h/api/services", "http://h/api/services?x=1", "http://h/api/servicesx/a", "http://api/services"]
        {
            assert!(!appelle_un_service(autre), "{autre}");
        }
        assert!(
            !vise_une_famille("http://h?x=/api/services/light/toggle", &[Domaine::Light]),
            "le chemin, pas la requête"
        );
    }

    #[test]
    fn rien_de_la_requete_n_efface_le_chemin() {
        for service in [
            "http://h/api//services/lock/unlock?x=%2F..%2F..%2F..%2F..",
            "http://h/api//services/lock/unlock?x=/../../../..",
            "http://h/api//services/lock/unlock#/../../../..",
            "http://h/api;v=1/services;x/lock/unlock",
            "http://h/api/services/../services//lock/unlock",
            "http://h/api//services/lock/unlock/../../../../x",
            "http://h/relais?u=api//services/lock/unlock",
        ] {
            assert!(appelle_un_service(service) && sous_api(service), "{service}");
        }
        for ailleurs in ["http://api/etat", "http://h/api", "http://h/apis/x", "http://h/etat?x=api"] {
            assert!(!sous_api(ailleurs), "{ailleurs}");
        }
    }

    #[test]
    fn une_lecture_post_n_a_que_le_modele_sous_api() {
        for (adresse, post, agirait) in [
            ("http://h/api/template", true, false),
            ("http://h/api/template?p=a%20b", true, false),
            ("http://h/etat", true, false),
            ("http://h/api/states", false, false),
            ("http://h/api/template?u=/api/webhook/x", true, true),
            ("http://h/api/template/../webhook/x", true, true),
            ("http://h/api/Template", true, true),
            ("http://h/api/webhook/x", true, true),
            ("http://h/%61pi/events/x", true, true),
            ("http://h/api/conversation/process", true, true),
        ] {
            assert_eq!(lecture_qui_agirait(adresse, post).is_some(), agirait, "{adresse}");
        }
    }

    #[test]
    fn une_entite_se_reconnait_comme_home_assistant_la_lit() {
        for oui in ["lock.entree", " Lock.Entree ", "a, lock.x", "\u{1f}light.a", "3d_printer.a", "song.mp3"] {
            assert!(designe_une_entite(oui), "{oui:?}");
        }
        for non in ["", "Eco", "1.5", "21.5", "a.b.c", ".", "a.", ".b", "http://h/a.b", "é.a", "Salon. Cuisine"] {
            assert!(!designe_une_entite(non), "{non:?}");
        }
    }
}
