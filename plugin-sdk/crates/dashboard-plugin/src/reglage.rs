//! Les RÉGLAGES d'un plugin (contrat v2) et les gabarits `{reglage.cle}` de son adresse.
//!
//! Un plugin déclare, dans son manifeste, ce que la personne peut régler POUR CHAQUE EXEMPLAIRE du plugin (deux
//! serveurs, deux comptes…) : un texte, un nombre, un oui/non, un choix dans une liste, ou une ADRESSE (un site et
//! un port éventuel). Le manifeste ne dit que la forme du formulaire ; les valeurs sont celles que la personne
//! saisit, exemplaire par exemplaire, côté hôte.
//!
//! Deux règles de sûreté vivent ici, parce que l'hôte et ce SDK doivent les lire pareil :
//!
//! - une adresse n'a JAMAIS de valeur par défaut dans le manifeste : le serveur auquel un exemplaire parle est choisi
//!   par la personne, jamais désigné par le plugin seul ;
//! - un gabarit `{reglage.cle}` ne se glisse dans une adresse que dans son chemin ou sa requête (la valeur y est
//!   ENCODÉE), ou comme TOUT le site, et alors seulement si le réglage est une adresse. Aucun autre endroit, aucun
//!   autre jeton : un manifeste qui s'y essaie est refusé à la lecture.

use schemars::JsonSchema;
use serde::Serialize;
use serde_json::Value;

use crate::accesseurs::{chaine, nombre, objet, tableau};
use crate::erreur::{CodeErreur, ErreurContrat, Resultat};
use crate::texte::{self, borne, extrait};

/// Réglages permis dans un manifeste.
pub const MAX_REGLAGES: usize = 12;
/// Valeurs permises d'un réglage « choix ».
pub const MAX_CHOIX: usize = 16;
/// Longueur d'une valeur de « choix » (scalaires).
pub const BORNE_CHOIX: usize = 40;
/// Longueur d'un texte, par défaut ou saisi (scalaires).
pub const BORNE_TEXTE: usize = 200;
/// Longueur de la clé d'un réglage (scalaires).
pub const BORNE_CLE: usize = 32;

/// Le jeton d'un réglage dans un gabarit : `{reglage.cle}`.
pub const PREFIXE_JETON: &str = "{reglage.";

/// Ce qui suit la clé d'un réglage de type adresse pour en citer le PROTOCOLE avec le site : `{reglage.serveur.origine}`
/// rend `https://ha.exemple.fr`. Une clé ne porte pas de point (`cle_valide`) : aucune confusion possible.
pub const SUFFIXE_ORIGINE: &str = ".origine";

/// Ce que la personne saisit pour un réglage.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, JsonSchema)]
#[serde(rename_all = "lowercase")]
pub enum TypeReglage {
    /// Une ligne de texte.
    Texte,
    /// Un nombre.
    Nombre,
    /// Oui ou non.
    Booleen,
    /// Une valeur parmi celles du manifeste.
    Choix,
    /// Un site et un port éventuel (`nas.local:8123`), précédés ou non de leur protocole (`https://ha.exemple.fr`), choisis
    /// par la personne pour CET exemplaire.
    Adresse,
}

impl TypeReglage {
    /// Tous les types, dans l'ordre du contrat.
    pub const TOUS: [TypeReglage; 5] =
        [TypeReglage::Texte, TypeReglage::Nombre, TypeReglage::Booleen, TypeReglage::Choix, TypeReglage::Adresse];

    /// L'écriture du contrat (`"adresse"`).
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            TypeReglage::Texte => "texte",
            TypeReglage::Nombre => "nombre",
            TypeReglage::Booleen => "booleen",
            TypeReglage::Choix => "choix",
            TypeReglage::Adresse => "adresse",
        }
    }

    /// Retrouve un type depuis son écriture ; `None` pour tout autre texte (casse comprise).
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<TypeReglage> {
        Self::TOUS.into_iter().find(|t| t.as_str() == s)
    }
}

/// Un réglage déclaré : la forme d'un champ du formulaire « Ajouter un exemplaire ».
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct Reglage {
    /// Minuscules, chiffres et tiret bas, une lettre en tête, 32 au plus : c'est le nom qu'un gabarit écrit
    /// (`{reglage.entite}`) et qu'un plugin `exec` retrouve dans son entrée.
    #[schemars(length(min = 1, max = 32), regex(pattern = r"^[a-z][a-z0-9_]*$"))]
    pub cle: String,
    /// Ce que la personne saisit.
    #[serde(rename = "type")]
    pub type_: TypeReglage,
    /// Le libellé du champ (32 caractères au plus).
    pub libelle: String,
    /// La valeur proposée. Jamais pour une adresse : c'est la personne qui choisit le serveur.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub defaut: Option<Value>,
    /// Les valeurs permises (réglage « choix » seulement ; 1 à 16, 40 caractères au plus chacune).
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub choix: Vec<String>,
    /// Un exemplaire ne se lance pas tant qu'un réglage requis n'a ni valeur ni défaut.
    pub requis: bool,
    /// Une phrase montrée sous le champ : où trouver ce qu'il faut écrire. Texte nu, une ligne, 200 caractères au plus.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub aide: Option<String>,
}

/// `^[a-z][a-z0-9_]{0,31}$`
#[must_use]
pub fn cle_valide(cle: &str) -> bool {
    let n = cle.chars().count();
    if !(1..=BORNE_CLE).contains(&n) {
        return false;
    }
    let mut it = cle.chars();
    let Some(premier) = it.next() else { return false };
    premier.is_ascii_lowercase() && it.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_')
}

fn refus(detail: impl Into<String>) -> ErreurContrat {
    ErreurContrat::avec(CodeErreur::ReglageInvalide, detail)
}

/// Lit le tableau `reglages` d'un manifeste de schéma 2 (absent = aucun réglage).
pub(crate) fn lire_reglages(brut: Option<&Value>) -> Resultat<Vec<Reglage>> {
    let Some(brut) = brut else { return Ok(Vec::new()) };
    let Some(liste) = tableau(Some(brut)) else { return Err(refus("reglages")) };
    if liste.len() > MAX_REGLAGES {
        return Err(ErreurContrat::avec(CodeErreur::ReglagesTropNombreux, liste.len().to_string()));
    }
    let mut reglages: Vec<Reglage> = Vec::with_capacity(liste.len());
    for element in liste {
        let r = lire_reglage(element)?;
        if reglages.iter().any(|d| d.cle == r.cle) {
            return Err(refus(format!("cle en double : {}", r.cle)));
        }
        reglages.push(r);
    }
    Ok(reglages)
}

/// `aide` d'un réglage ou d'un jeton : une ligne de texte nu. `None` : ce n'est pas un texte ; `Some(None)` : absente, ou vide.
#[allow(
    clippy::option_option,
    reason = "refus, absence et présence sont trois issues, et l'appelant nomme le champ refusé"
)]
pub(crate) fn lire_aide(brut: Option<&Value>) -> Option<Option<String>> {
    let Some(brut) = brut else { return Some(None) };
    let propre = texte::assainir_ligne(chaine(Some(brut))?, borne::AIDE);
    Some((!propre.is_empty()).then_some(propre))
}

fn lire_reglage(element: &Value) -> Resultat<Reglage> {
    let Some(o) = objet(Some(element)) else { return Err(refus("un réglage doit être un objet")) };

    let Some(cle) = chaine(o.get("cle")).filter(|c| cle_valide(c)) else {
        return Err(refus(format!("cle : {}", chaine(o.get("cle")).map(|c| extrait(c, 40)).unwrap_or_default())));
    };
    let Some(type_) = chaine(o.get("type")).and_then(TypeReglage::depuis_str) else {
        return Err(refus(format!("{cle} : type")));
    };
    let libelle = texte::assainir_ligne(chaine(o.get("libelle")).unwrap_or(""), borne::LIBELLE);
    if libelle.is_empty() {
        return Err(refus(format!("{cle} : libelle")));
    }
    let requis = match o.get("requis") {
        None => false,
        Some(Value::Bool(b)) => *b,
        Some(_) => return Err(refus(format!("{cle} : requis"))),
    };

    // Les valeurs d'un choix : exactes (jamais tronquées en silence : ce sont des identifiants), distinctes.
    let mut choix: Vec<String> = Vec::new();
    match (type_, o.get("choix")) {
        (TypeReglage::Choix, brut) => {
            let Some(liste) = tableau(brut).filter(|l| (1..=MAX_CHOIX).contains(&l.len())) else {
                return Err(refus(format!("{cle} : choix")));
            };
            for v in liste {
                let Some(s) = chaine(Some(v)).filter(|s| !s.is_empty() && s.chars().count() <= BORNE_CHOIX) else {
                    return Err(refus(format!("{cle} : choix")));
                };
                if texte::assainir_ligne(s, BORNE_CHOIX) != s || choix.iter().any(|d| d == s) {
                    return Err(refus(format!("{cle} : choix")));
                }
                choix.push(s.to_owned());
            }
        }
        (_, Some(_)) => return Err(refus(format!("{cle} : « choix » n'a de sens que pour un réglage « choix »"))),
        (_, None) => {}
    }

    let defaut = lire_defaut(cle, type_, o.get("defaut"), &choix)?;
    let aide = lire_aide(o.get("aide")).ok_or_else(|| refus(format!("{cle} : aide")))?;
    Ok(Reglage { cle: cle.to_owned(), type_, libelle, defaut, choix, requis, aide })
}

fn lire_defaut(cle: &str, type_: TypeReglage, brut: Option<&Value>, choix: &[String]) -> Resultat<Option<Value>> {
    let Some(brut) = brut else { return Ok(None) };
    let invalide = || refus(format!("{cle} : defaut"));
    match type_ {
        TypeReglage::Texte => {
            let Some(s) = chaine(Some(brut)) else { return Err(invalide()) };
            Ok(Some(Value::String(texte::assainir_ligne(s, BORNE_TEXTE))))
        }
        TypeReglage::Nombre => {
            if nombre(Some(brut)).is_none() {
                return Err(invalide());
            }
            Ok(Some(brut.clone()))
        }
        TypeReglage::Booleen => {
            if !brut.is_boolean() {
                return Err(invalide());
            }
            Ok(Some(brut.clone()))
        }
        TypeReglage::Choix => {
            let Some(s) = chaine(Some(brut)).filter(|s| choix.iter().any(|c| c == s)) else {
                return Err(invalide());
            };
            Ok(Some(Value::String(s.to_owned())))
        }
        // Le serveur est choisi par la personne, jamais désigné par le plugin seul.
        TypeReglage::Adresse => Err(refus(format!("{cle} : une adresse n'a pas de valeur par défaut"))),
    }
}

// MARK: - Les gabarits d'adresse

/// Remplace chaque jeton `{reglage.cle}` d'une adresse de transport par un substitut VALIDE, pour que l'analyseur
/// d'adresses strict (`adresse::analyser`) juge la forme de l'adresse sans connaître les valeurs. Les règles :
///
/// - le jeton ne cite qu'un réglage DÉCLARÉ ;
/// - dans le site, le jeton est TOUT le site (rien devant, rien derrière) et le réglage est une adresse ;
/// - dans le chemin ou la requête, le réglage n'est pas une adresse (sa valeur y serait un site qu'aucune règle
///   d'hôte ne regarde) ;
/// - jamais dans le fragment (`#…`) : il ne part pas au serveur, un réglage écrit là se déclarerait utile sans jamais
///   rien changer à la requête (revue Codex du 25/11/2026). Le même refus que l'hôte
///   (`ReglagePlugin.substituerPourAnalyse`) : un manifeste ne doit pas passer d'un côté et pas de l'autre ;
/// - jamais avant `://`, sauf `{reglage.cle.origine}` : il porte le protocole ET le site, il est donc tout le début de
///   l'adresse (rien devant, et derrière lui le chemin, la requête, le fragment ou la fin), et le réglage est une adresse ;
/// - toute autre accolade est refusée.
///
/// # Errors
/// `gabarit_invalide`, avec le jeton en cause.
pub(crate) fn substituer_pour_analyse(url: &str, reglages: &[Reglage]) -> Resultat<String> {
    let refus_gabarit = |detail: String| ErreurContrat::avec(CodeErreur::GabaritInvalide, detail);

    // Une origine en tête tient lieu de protocole et de site : sans cela, un « :// » du chemin passerait pour le vrai.
    let origine_en_tete = url
        .strip_prefix(PREFIXE_JETON)
        .and_then(|r| r.find('}').and_then(|n| r.get(..n)).filter(|c| c.ends_with(SUFFIXE_ORIGINE)))
        .map(|c| PREFIXE_JETON.len() + c.len() + 1);
    let debut_site = if origine_en_tete.is_some() { Some(0) } else { url.find("://").map(|i| i + 3) };
    let fin_site = origine_en_tete.or_else(|| {
        debut_site.map(|d| d + url.get(d..).and_then(|r| r.find(['/', '?', '#'])).unwrap_or(url.len() - d))
    });
    // Aucune clé ne porte « # » (`cle_valide`) : le premier est bien le début du fragment, même après une requête.
    let debut_fragment = url.find('#');

    let mut sortie = String::with_capacity(url.len());
    let mut i = 0;
    while let Some(reste) = url.get(i..).filter(|r| !r.is_empty()) {
        let Some(c) = reste.chars().next() else { break };
        match c {
            '{' => {
                let Some(apres_prefixe) = reste.strip_prefix(PREFIXE_JETON) else {
                    return Err(refus_gabarit(extrait(reste, 40)));
                };
                let Some(longueur_cle) = apres_prefixe.find('}') else {
                    return Err(refus_gabarit(extrait(reste, 40)));
                };
                let ecrite = apres_prefixe.get(..longueur_cle).unwrap_or("");
                let (cle, origine) = ecrite.strip_suffix(SUFFIXE_ORIGINE).map_or((ecrite, false), |c| (c, true));
                let Some(reglage) = cle_valide(cle).then(|| reglages.iter().find(|r| r.cle == cle)).flatten() else {
                    return Err(refus_gabarit(extrait(ecrite, 40)));
                };
                let fin_jeton = i + PREFIXE_JETON.len() + longueur_cle + 1;
                if origine {
                    let suite = url.get(fin_jeton..).unwrap_or("");
                    let seul_devant_le_chemin = i == 0 && (suite.is_empty() || suite.starts_with(['/', '?', '#']));
                    if reglage.type_ != TypeReglage::Adresse || !seul_devant_le_chemin {
                        return Err(refus_gabarit(ecrite.to_owned()));
                    }
                    sortie.push_str("https://exemple.test");
                    i = fin_jeton;
                    continue;
                }
                if debut_fragment.is_some_and(|f| i > f) {
                    return Err(refus_gabarit(format!(
                        "{cle} : un réglage ne peut pas se citer après « # » (le fragment), il ne partirait jamais au serveur"
                    )));
                }
                match (debut_site, fin_site) {
                    (Some(d), Some(f)) if i >= d && i < f => {
                        // Dans le site : le jeton EST le site, et ce réglage est une adresse.
                        if reglage.type_ != TypeReglage::Adresse || i != d || fin_jeton != f {
                            return Err(refus_gabarit(cle.to_owned()));
                        }
                        sortie.push_str("exemple.test");
                    }
                    (Some(d), _) if i >= d => {
                        if reglage.type_ == TypeReglage::Adresse {
                            return Err(refus_gabarit(cle.to_owned()));
                        }
                        sortie.push('x');
                    }
                    // Avant `://` (le schéma), ou pas de `://` du tout : l'analyseur dira le reste, mais un jeton
                    // n'a rien à faire là.
                    _ => return Err(refus_gabarit(cle.to_owned())),
                }
                i = fin_jeton;
            }
            '}' => return Err(refus_gabarit(extrait(reste, 40))),
            autre => {
                sortie.push(autre);
                i += autre.len_utf8();
            }
        }
    }
    Ok(sortie)
}

#[cfg(test)]
#[allow(clippy::panic, reason = "un test qui échoue doit dire pourquoi, en paniquant")]
mod tests {
    use super::*;
    use crate::manifeste::Manifeste;
    use serde_json::json;

    // Les MÊMES adresses que l'hôte (`GabaritPluginTests.fragmentRefuse`, `ReglagePlugin.substituerPourAnalyse`) : un
    // manifeste qui passe d'un côté et pas de l'autre ne prouve rien (re-revue Codex du 26/11/2026, #13).
    const DANS_LE_FRAGMENT: [&str; 2] =
        ["http://nas.local/etat#{reglage.mode}", "http://nas.local/etat?a=1#x-{reglage.mode}"];
    const TEMOIN_REQUETE_PUIS_FRAGMENT_FIXE: &str = "http://nas.local/etat?mode={reglage.mode}#haut";

    fn reglage_mode() -> Vec<Reglage> {
        lire_reglages(Some(&json!([{"cle": "mode", "type": "texte", "libelle": "Mode", "requis": true}])))
            .unwrap_or_else(|e| panic!("réglage refusé : {e:?}"))
    }

    fn manifeste_http(url: &str) -> Vec<u8> {
        serde_json::to_vec(&json!({
            "schema": 2, "id": "maison", "nom": "Maison", "version": "1.0.0", "composant": "stat", "formes": ["small"],
            "transport": {"type": "http", "url": url},
            "reglages": [{"cle": "mode", "type": "texte", "libelle": "Mode", "requis": true}]
        }))
        .unwrap_or_default()
    }

    fn manifeste_commande(url: &str) -> Vec<u8> {
        serde_json::to_vec(&json!({
            "schema": 2, "id": "maison", "nom": "Maison", "version": "1.0.0", "composant": "stat", "formes": ["small"],
            "transport": {"type": "exec", "argv": ["/usr/local/bin/maison"]},
            "commandes": [{"id": "go", "libelle": "Go", "methode": "POST", "url": url}],
            "reglages": [{"cle": "mode", "type": "texte", "libelle": "Mode", "requis": true}]
        }))
        .unwrap_or_default()
    }

    #[test]
    fn un_reglage_dans_le_fragment_est_refuse_et_le_message_dit_pourquoi() {
        for adresse in DANS_LE_FRAGMENT {
            let Err(e) = substituer_pour_analyse(adresse, &reglage_mode()) else {
                panic!("« {adresse} » devait être refusée");
            };
            assert_eq!(e.code, CodeErreur::GabaritInvalide, "{adresse}");
            let detail = e.detail.unwrap_or_default();
            assert!(
                detail.contains("mode") && detail.contains("fragment") && detail.contains("jamais au serveur"),
                "« {adresse} » : le message doit dire le réglage et pourquoi : {detail}"
            );
        }
    }

    #[test]
    fn le_refus_du_fragment_vaut_pour_le_transport_et_pour_les_commandes() {
        for adresse in DANS_LE_FRAGMENT {
            match Manifeste::depuis_json(&manifeste_http(adresse)) {
                Err(e) => assert_eq!(e.code, CodeErreur::GabaritInvalide, "transport {adresse}"),
                Ok(_) => panic!("transport « {adresse} » devait être refusé"),
            }
            match Manifeste::depuis_json(&manifeste_commande(adresse)) {
                Err(e) => assert_eq!(e.code, CodeErreur::CommandeInvalide, "commande {adresse}"),
                Ok(_) => panic!("commande « {adresse} » devait être refusée"),
            }
        }
    }

    #[test]
    fn temoin_le_meme_reglage_dans_la_requete_devant_un_fragment_fixe_passe() {
        let lue = substituer_pour_analyse(TEMOIN_REQUETE_PUIS_FRAGMENT_FIXE, &reglage_mode())
            .unwrap_or_else(|e| panic!("refusé : {e:?}"));
        assert_eq!(lue, "http://nas.local/etat?mode=x#haut");
        for octets in
            [manifeste_http(TEMOIN_REQUETE_PUIS_FRAGMENT_FIXE), manifeste_commande(TEMOIN_REQUETE_PUIS_FRAGMENT_FIXE)]
        {
            if let Err(e) = Manifeste::depuis_json(&octets) {
                panic!("le témoin devait passer : {e:?}");
            }
        }
        // Un « # » SANS jeton après lui reste permis, comme avant.
        assert!(substituer_pour_analyse("http://nas.local/{reglage.mode}#haut", &reglage_mode()).is_ok());
    }
}
