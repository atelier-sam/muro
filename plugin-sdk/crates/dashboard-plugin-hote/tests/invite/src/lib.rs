//! Le plugin d'essai de la boîte. La configuration est `mode` ou `mode:n` ; chaque mode exerce UNE chose, et les modes
//! qui attaquent une borne ont leur contrôle positif juste en dessous (le même geste, à une dose qui doit passer).
#![allow(missing_docs)]

use std::hint::black_box;
use std::sync::atomic::{AtomicU32, Ordering};

wit_bindgen::generate!({ path: "../../../../wit/dashboard-plugin.wit", world: "plugin" });

use dashboard::plugin::hote::{EchecHttp, decalage_a, heure_murale, http_get, journal};

/// Compté d'un rendu à l'autre SI l'instance survivait : elle ne survit pas, chaque rendu doit lire 1.
static RENDUS: AtomicU32 = AtomicU32::new(0);

struct Invite;

fn nom(echec: &EchecHttp) -> &'static str {
    match echec {
        EchecHttp::Refusee(_) => "refusee",
        EchecHttp::Injoignable(_) => "injoignable",
        EchecHttp::DelaiDepasse => "delai-depasse",
        EchecHttp::TropGrosse => "trop-grosse",
        EchecHttp::Redirection(_) => "redirection",
        EchecHttp::TropDeLectures => "trop-de-lectures",
    }
}

/// Une récursion qui ne se transforme pas en boucle (le résultat passe par `black_box` avant l'ajout). Rien que des
/// scalaires : la pile qui s'épuise est celle de wasmtime (512 Ko), pas la pile en mémoire linéaire de Rust, dont le
/// débordement serait un simple accès hors limites.
fn descendre(n: u64) -> u64 {
    if n == 0 {
        return 0;
    }
    black_box(descendre(black_box(n - 1))) + 1
}

impl Guest for Invite {
    fn rendre(config: String) -> Result<String, Erreur> {
        let (mode, argument) = config.split_once(':').unwrap_or((config.as_str(), ""));
        let n: u64 = argument.parse().unwrap_or(0);
        match mode {
            // Une lecture qui porte un en-tête nommé, une ligne de journal, la réponse.
            "normal" => match http_get("https://exemple.test/donnees", "authorization") {
                Ok(r) => {
                    journal(&format!("{} octets lus", r.corps.len()));
                    Ok(format!("statut:{}:corps:{}", r.statut, String::from_utf8_lossy(&r.corps)))
                }
                Err(e) => Err(Erreur::Service(nom(&e).to_string())),
            },
            "boucle" => {
                let mut x = 0u64;
                loop {
                    x = black_box(x.wrapping_add(1));
                }
            }
            "alloue" => {
                let mut blocs: Vec<Vec<u8>> = Vec::new();
                for i in 0..n {
                    blocs.push(black_box(vec![i as u8; 1 << 20]));
                }
                Ok(format!("alloue:{}", blocs.len()))
            }
            "pile" => Ok(format!("pile:{}", descendre(if n == 0 { u64::MAX } else { n }))),
            "geant" => Ok("x".repeat(usize::try_from(n).unwrap_or(0) * 1024)),
            "piege" => std::process::abort(),
            "erreur" => Err(Erreur::Service("le service a répondu 503".to_string())),
            "lectures" => {
                let (mut lues, mut refusees) = (0, 0);
                for i in 0..20 {
                    match http_get(&format!("https://exemple.test/{i}"), "") {
                        Ok(_) => lues += 1,
                        Err(EchecHttp::TropDeLectures) => refusees += 1,
                        Err(_) => {}
                    }
                }
                Ok(format!("lectures:{lues}:{refusees}"))
            }
            "url-longue" => match http_get(&format!("https://exemple.test/{}", "a".repeat(3000)), "") {
                Ok(_) => Ok("lue".to_string()),
                Err(e) => Ok(nom(&e).to_string()),
            },
            "trop-d-entetes" => {
                let noms: Vec<String> = (0..9).map(|i| format!("x-{i}")).collect();
                match http_get("https://exemple.test/", &noms.join(",")) {
                    Ok(_) => Ok("lue".to_string()),
                    Err(e) => Ok(nom(&e).to_string()),
                }
            }
            // Des noms bien plus longs que la borne (n Ko, un seul nom répété) : refusés, sans réseau. Le contrat d'avant
            // (une liste) laissait l'hôte copier chaque élément avant de compter ; une chaîne ne coûte que sa longueur.
            "noms-geants" => {
                // `repeat` copie par doublement : construit vite même dans l'interpréteur (un `join` de 300 000 morceaux
                // dépassait l'échéance de calcul).
                let noms = "authorization,".repeat(usize::try_from(n).unwrap_or(0) * 1024 / 14);
                match http_get("https://exemple.test/", &noms) {
                    Ok(_) => Ok("lue".to_string()),
                    Err(e) => Ok(nom(&e).to_string()),
                }
            }
            "entetes" => match http_get("https://exemple.test/", "") {
                Ok(r) => Ok(r.entetes.iter().map(|e| e.nom.as_str()).collect::<Vec<_>>().join(",")),
                Err(e) => Ok(nom(&e).to_string()),
            },
            "echec-http" => match http_get("https://exemple.test/", "") {
                Ok(_) => Ok("lue".to_string()),
                Err(e) => Ok(nom(&e).to_string()),
            },
            "journal" => {
                for i in 0..150 {
                    journal(&format!("{i:03} {}", "é".repeat(300)));
                }
                Ok("journal".to_string())
            }
            "compteur" => Ok(format!("compteur:{}", RENDUS.fetch_add(1, Ordering::Relaxed) + 1)),
            "heure" => {
                let instant = heure_murale();
                Ok(format!("heure:{}:{}", instant.epoque_s, instant.decalage_minutes))
            }
            // Le décalage que la boîte donne à l'instant `epoque` (`decalage-a:<epoque>`, négatif permis).
            "decalage-a" => match argument.parse::<i64>() {
                Ok(epoque) => Ok(format!("decalage-a:{epoque}:{}", decalage_a(epoque))),
                Err(_) => Err(Erreur::Configuration(format!("epoque illisible : {argument}"))),
            },
            // L'heure murale ET le décalage que `decalage-a` donne à cet instant : les deux ont UNE source.
            "heure-et-decalage-a" => {
                let instant = heure_murale();
                Ok(format!("heure:{}:{}:{}", instant.epoque_s, instant.decalage_minutes, decalage_a(instant.epoque_s)))
            }
            "erreur-longue" => Err(Erreur::Configuration("é".repeat(500))),
            autre => Err(Erreur::Configuration(format!("mode inconnu : {autre}"))),
        }
    }
}

export!(Invite);
