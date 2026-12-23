//! Les jetons posés dans les en-têtes des lectures d'UN rendu, et le masque qui les retire de tout ce qu'un service a
//! écrit : le pendant, côté kit, de `CollecteSecrets` (`JetonsPlugin.swift`) de l'application. Un plugin qui marche dans
//! `dashboard-plugin run` doit marcher dans le Dashboard, et inversement : mêmes valeurs ignorées, mêmes écritures
//! cherchées, même phrase de refus.
//!
//! Le module ne voit jamais la valeur d'un jeton, même quand son service la lui RENVOIE (un écho, une erreur qui recopie
//! l'en-tête reçu, un lien `next` qui la porte). Deux gardes, dans `ReseauAuteur::http_get` :
//!
//! 1. la réponse d'une lecture (corps ET en-têtes) est débarrassée des valeurs notées AVANT d'être remise au module :
//!    `•••` à leur place. C'est la garde qui ferme : le module ne peut ni lire, ni ré-encoder, ni recopier ce qu'il n'a
//!    jamais reçu ;
//! 2. une lecture dont l'adresse porte une valeur notée n'est pas envoyée ([`Collecte::adresse_contient_une_valeur`]). Elle
//!    double la première : aucun chemin légitime ne met un jeton dans l'adresse d'un `http-get`.
//!
//! Le masque travaille sur les OCTETS (un corps n'est pas toujours de l'UTF-8) et cherche chaque valeur sous toutes ses
//! écritures à la fois : telle quelle, échappée en JSON (`\"` `\\` `\/` `\uXXXX`) et encodée pour cent (`%2B` comme `%2b`,
//! un caractère non réservé encodé aussi), y compris d'un encodage partiel ou mêlé. Hors du masque, par choix : les
//! transformations qui changent la valeur elle-même (base64, entités HTML, double encodage, découpage en morceaux) ; la
//! défense contre elles est que le module n'a jamais la valeur à transformer.

use std::collections::BTreeSet;
use std::ops::Range;
use std::sync::{Mutex, PoisonError};

use dashboard_plugin_hote::ReponseHttp;

/// Au-dessous de 8 caractères, une valeur n'est pas masquée : un fragment court se trouve par hasard dans n'importe quel
/// message, et le masquer rendrait l'erreur illisible sans protéger personne (`CollecteSecrets.longueurMinimale`).
pub const LONGUEUR_MINIMALE: usize = 8;
/// Ce qui remplace une valeur (`CollecteSecrets.masque`).
pub const MASQUE: &str = "•••";
/// La phrase rendue au module quand l'adresse qu'il demande porte un jeton (`LecteurPlugin.phraseAdresseRecopiee`). Elle
/// ne cite aucune valeur, ni de jeton ni d'adresse.
pub const PHRASE_ADRESSE_RECOPIEE: &str = "Cette lecture recopie un jeton dans son adresse : elle n'est pas envoyée.";

/// Les valeurs de jeton notées pendant un rendu. Une collecte par RENDU, jamais partagée entre rendus. Elle est remplie
/// par les lectures successives du rendu, d'où le verrou.
#[derive(Debug, Default)]
pub struct Collecte {
    valeurs: Mutex<BTreeSet<String>>,
}

impl Collecte {
    /// Note une valeur posée dans un en-tête. Les valeurs de moins de [`LONGUEUR_MINIMALE`] caractères sont ignorées.
    pub fn ajouter(&self, valeur: &str) {
        if valeur.chars().count() >= LONGUEUR_MINIMALE {
            self.valeurs.lock().unwrap_or_else(PoisonError::into_inner).insert(valeur.to_owned());
        }
    }

    /// Aucune valeur notée : rien à masquer.
    #[must_use]
    pub fn est_vide(&self) -> bool {
        self.valeurs.lock().unwrap_or_else(PoisonError::into_inner).is_empty()
    }

    /// Les valeurs notées, en octets, les plus longues d'abord (l'ordre rend la recherche déterministe ; les plages
    /// trouvées sont fusionnées, il n'évite plus le reste d'une valeur contenue dans une autre).
    fn aiguilles(&self) -> Vec<Vec<u8>> {
        let mut v: Vec<String> = self.valeurs.lock().unwrap_or_else(PoisonError::into_inner).iter().cloned().collect();
        v.sort_by(|a, b| b.chars().count().cmp(&a.chars().count()).then_with(|| a.cmp(b)));
        v.into_iter().map(String::into_bytes).filter(|a| !a.is_empty()).collect()
    }

    /// `octets` sans aucune valeur notée : chacune, sous quelque écriture que ce soit, devient « ••• ». C'est LA fonction :
    /// la version texte et celle d'une réponse en dérivent. Sans valeur notée, ou sans rien à masquer, les octets rendus
    /// sont ceux reçus, à l'octet près.
    #[must_use]
    pub fn masquer(&self, octets: &[u8]) -> Vec<u8> {
        let aiguilles = self.aiguilles();
        if aiguilles.is_empty() || octets.is_empty() {
            return octets.to_vec();
        }
        let plages = plages(&aiguilles, octets);
        let mut sortie = Vec::with_capacity(octets.len());
        let mut curseur = 0;
        for p in &plages {
            sortie.extend_from_slice(octets.get(curseur..p.start).unwrap_or_default());
            sortie.extend_from_slice(MASQUE.as_bytes());
            curseur = p.end;
        }
        sortie.extend_from_slice(octets.get(curseur..).unwrap_or_default());
        sortie
    }

    /// `texte` sans aucune valeur notée : même recherche que [`Collecte::masquer`], qu'elle appelle.
    #[must_use]
    pub fn masquer_texte(&self, texte: &str) -> String {
        let sortie = self.masquer(texte.as_bytes());
        if sortie == texte.as_bytes() { texte.to_owned() } else { String::from_utf8_lossy(&sortie).into_owned() }
    }

    /// La réponse d'une lecture, débarrassée des valeurs notées : le corps (des OCTETS) et chaque en-tête, nom et valeur.
    /// Le statut reste tel quel. Une réponse sans jeton est rendue à l'octet près.
    #[must_use]
    pub fn masquer_reponse(&self, reponse: ReponseHttp) -> ReponseHttp {
        if self.est_vide() {
            return reponse;
        }
        ReponseHttp {
            statut: reponse.statut,
            entetes: reponse
                .entetes
                .iter()
                .map(|(nom, valeur)| (self.masquer_texte(nom), self.masquer_texte(valeur)))
                .collect(),
            corps: self.masquer(&reponse.corps),
        }
    }

    /// Cette adresse porte-t-elle une valeur notée, telle quelle ou une fois décodée (pour cent, échappements JSON) ?
    #[must_use]
    pub fn adresse_contient_une_valeur(&self, adresse: &str) -> bool {
        let aiguilles = self.aiguilles();
        !aiguilles.is_empty() && !plages(&aiguilles, adresse.as_bytes()).is_empty()
    }
}

// MARK: - La recherche (octets)

/// Les plages d'octets de `brut` qui portent une valeur, dans les deux lectures du texte (brute, puis décodée), triées et
/// FUSIONNÉES quand elles se chevauchent : deux valeurs qui se recouvrent donnent UN masque, sans reste.
fn plages(aiguilles: &[Vec<u8>], brut: &[u8]) -> Vec<Range<usize>> {
    let mut trouvees: Vec<Range<usize>> = Vec::new();
    for a in aiguilles {
        trouvees.extend(positions(a, brut).into_iter().map(|d| d..d + a.len()));
    }
    if let Some(vue) = VueDecodee::lire(brut) {
        for a in aiguilles {
            for debut in positions(a, &vue.octets) {
                // La plage rendue est celle des octets BRUTS qui ont produit ceux trouvés : un `%2B` s'y masque en entier.
                let fin = debut + a.len() - 1;
                if let (Some(d), Some(f)) = (vue.debuts.get(debut), vue.fins.get(fin)) {
                    trouvees.push(*d..*f);
                }
            }
        }
    }
    trouvees.sort_by(|a, b| a.start.cmp(&b.start).then_with(|| b.end.cmp(&a.end)));
    let mut fusionnees: Vec<Range<usize>> = Vec::new();
    for p in trouvees {
        match fusionnees.last_mut() {
            Some(derniere) if p.start < derniere.end => derniere.end = derniere.end.max(p.end),
            _ => fusionnees.push(p),
        }
    }
    fusionnees
}

/// Toutes les positions où `aiguille` apparaît dans `botte`, chevauchements compris (une valeur faite d'un même octet
/// répété laisserait sinon un reste visible).
fn positions(aiguille: &[u8], botte: &[u8]) -> Vec<usize> {
    if aiguille.is_empty() || botte.len() < aiguille.len() {
        return Vec::new();
    }
    botte.windows(aiguille.len()).enumerate().filter(|(_, fenetre)| *fenetre == aiguille).map(|(i, _)| i).collect()
}

/// Le texte lu comme un service le DÉCODE : `%XX` (hexadécimal des deux casses), et les échappements d'une chaîne JSON
/// (`\"` `\\` `\/` `\uXXXX`). Chaque octet décodé garde l'étendue des octets BRUTS qui l'ont produit.
struct VueDecodee {
    octets: Vec<u8>,
    debuts: Vec<usize>,
    fins: Vec<usize>,
}

impl VueDecodee {
    /// `None` quand le texte ne porte ni `%` ni `\` : il n'y a rien à décoder, la lecture brute suffit.
    fn lire(brut: &[u8]) -> Option<VueDecodee> {
        if !brut.iter().any(|b| matches!(b, b'%' | b'\\')) {
            return None;
        }
        let mut vue = VueDecodee {
            octets: Vec::with_capacity(brut.len()),
            debuts: Vec::with_capacity(brut.len()),
            fins: Vec::with_capacity(brut.len()),
        };
        let mut i = 0;
        while let Some(reste) = brut.get(i..).filter(|r| !r.is_empty()) {
            let (produits, lus) = decoder_un(reste);
            for o in produits {
                vue.octets.push(o);
                vue.debuts.push(i);
                vue.fins.push(i + lus);
            }
            i += lus;
        }
        Some(vue)
    }
}

/// Ce que produit le début de `reste` (jamais vide) une fois décodé, et combien d'octets bruts il a consommés.
fn decoder_un(reste: &[u8]) -> (Vec<u8>, usize) {
    match reste {
        [b'%', h, l, ..] => {
            if let (Some(h), Some(l)) = (hexa(*h), hexa(*l)) {
                return (vec![(h << 4) | l], 3);
            }
        }
        [b'\\', c @ (b'"' | b'\\' | b'/'), ..] => return (vec![*c], 2),
        [b'\\', b'u', a, b, c, d, ..] => {
            if let Some(car) = code_unicode([*a, *b, *c, *d]).and_then(char::from_u32) {
                let mut tampon = [0_u8; 4];
                return (car.encode_utf8(&mut tampon).as_bytes().to_vec(), 6);
            }
        }
        _ => {}
    }
    (reste.first().map(|b| vec![*b]).unwrap_or_default(), 1)
}

fn hexa(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'A'..=b'F' => Some(b - b'A' + 10),
        b'a'..=b'f' => Some(b - b'a' + 10),
        _ => None,
    }
}

/// La valeur de quatre chiffres hexadécimaux (`+` → 0x2B).
fn code_unicode(quatre: [u8; 4]) -> Option<u32> {
    quatre.iter().try_fold(0_u32, |v, b| hexa(*b).map(|h| (v << 4) | u32::from(h)))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Une valeur à `+`, `/` et `=` : l'encodage pour cent en change trois caractères.
    const SYMBOLES: &str = "ab+cd/ef=gh-0123456789";
    const JETON: &str = "jeton-fictif-collecte-0123456789";

    fn collecte(valeurs: &[&str]) -> Collecte {
        let c = Collecte::default();
        for v in valeurs {
            c.ajouter(v);
        }
        c
    }

    #[test]
    fn une_valeur_de_8_caracteres_et_plus_devient_le_masque_ou_qu_elle_soit() {
        let c = collecte(&[JETON]);
        assert_eq!(c.masquer_texte(&format!("invalide : {JETON} (reçu {JETON})")), "invalide : ••• (reçu •••)");
        assert_eq!(c.masquer_texte("rien à cacher ici"), "rien à cacher ici", "voisin positif");
    }

    #[test]
    fn un_corps_qui_n_est_pas_de_l_utf8_est_masque_a_l_octet_le_reste_intact() {
        let c = collecte(&[JETON]);
        let tete = [0xFF_u8, 0xFE, 0x00, 0xC3];
        let queue = [0x80_u8, 0xE2, 0x82];
        let corps = [&tete[..], format!("jeton={JETON};").as_bytes(), &queue[..]].concat();
        let attendu = [&tete[..], "jeton=•••;".as_bytes(), &queue[..]].concat();
        assert_eq!(c.masquer(&corps), attendu);
    }

    #[test]
    fn une_valeur_a_plus_barre_egal_encodee_pour_cent_est_masquee_dans_toutes_ses_ecritures() {
        let c = collecte(&[SYMBOLES]);
        for ecrit in [
            "ab%2Bcd%2Fef%3Dgh-0123456789",     // majuscules
            "ab%2bcd%2fef%3dgh-0123456789",     // minuscules
            "ab%2Bcd/ef%3Dgh-0123456789",       // la barre laissée nue
            "%61b%2bcd%2fef%3dgh%2D0123456789", // même un caractère non réservé encodé
            "ab+cd/ef=gh-0123456789",           // telle quelle
        ] {
            assert_eq!(
                c.masquer(format!("?token={ecrit}&p=2").as_bytes()),
                b"?token=\xE2\x80\xA2\xE2\x80\xA2\xE2\x80\xA2&p=2",
                "non masquée : {ecrit}"
            );
        }
        // Dans un texte JSON : la barre écrite `\/`, le plus écrit `+`.
        assert_eq!(c.masquer_texte(r#"{"x":"ab+cd\/ef=gh-0123456789"}"#), r#"{"x":"•••"}"#);
    }

    #[test]
    fn un_corps_sans_la_valeur_est_rendu_a_l_octet_pres() {
        let c = collecte(&[SYMBOLES]);
        let mut corps = vec![0x00_u8, 0xFF, 0x25, 0x32];
        corps.extend_from_slice(b"%2B ab%2Bcd ab+cd/ef jeton=ab%2Bcd%2Fef%3Dgh-012345678 \\u002b");
        corps.push(0x80);
        assert_eq!(c.masquer(&corps), corps, "un début d'écriture n'est pas la valeur");
        assert_eq!(
            Collecte::default().masquer(SYMBOLES.as_bytes()),
            SYMBOLES.as_bytes(),
            "rien de noté, rien ne bouge"
        );
        assert!(c.masquer(&[]).is_empty());
    }

    #[test]
    fn une_valeur_de_7_caracteres_n_est_ni_notee_ni_masquee() {
        let c = collecte(&["abc+def"]);
        assert!(c.est_vide());
        assert_eq!(c.masquer_texte("abc+def abc%2Bdef"), "abc+def abc%2Bdef");
        c.ajouter("abc+defg");
        assert_eq!(c.masquer_texte("abc%2Bdefg"), "•••");
    }

    #[test]
    fn deux_valeurs_qui_se_recouvrent_donnent_un_masque_et_un_meme_octet_repete_ne_laisse_pas_de_reste() {
        assert_eq!(collecte(&["abcdefgh", "defghijk"]).masquer_texte("x abcdefghijk y"), "x ••• y");
        assert_eq!(collecte(&["aaaaaaaa"]).masquer_texte("aaaaaaaaaaaa"), "•••");
    }

    #[test]
    fn la_reponse_est_masquee_corps_et_entetes_et_le_statut_ne_bouge_pas() {
        let c = collecte(&[JETON]);
        let r = ReponseHttp {
            statut: 401,
            entetes: vec![("x-echo".to_owned(), format!("Bearer {JETON}")), ("etag".to_owned(), "1".to_owned())],
            corps: format!("echo : Bearer {JETON}").into_bytes(),
        };
        let m = c.masquer_reponse(r.clone());
        assert_eq!(m.statut, 401);
        assert_eq!(m.corps, "echo : Bearer •••".as_bytes());
        assert_eq!(
            m.entetes,
            vec![("x-echo".to_owned(), "Bearer •••".to_owned()), ("etag".to_owned(), "1".to_owned())]
        );
        assert_eq!(Collecte::default().masquer_reponse(r.clone()), r, "voisin positif : rien de noté, rien ne change");
    }

    #[test]
    fn l_adresse_qui_porte_une_valeur_notee_est_reconnue_une_autre_non() {
        let c = Collecte::default();
        assert!(!c.adresse_contient_une_valeur(&format!("http://h/?t={SYMBOLES}")), "rien de noté");
        c.ajouter(SYMBOLES);
        assert!(c.adresse_contient_une_valeur(&format!("http://h/?t={SYMBOLES}")));
        assert!(c.adresse_contient_une_valeur("http://h/?t=ab%2Bcd%2Fef%3Dgh-0123456789"));
        assert!(c.adresse_contient_une_valeur("http://h/?t=ab%2bcd%2fef%3dgh-0123456789"));
        assert!(!c.adresse_contient_une_valeur("http://h/?t=ab%2Bcd&u=ef%3Dgh-0123456789"), "des morceaux séparés");
        assert!(!c.adresse_contient_une_valeur("http://h/api/etat?page=2"));
    }
}
