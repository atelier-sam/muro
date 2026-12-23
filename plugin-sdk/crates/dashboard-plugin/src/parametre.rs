//! Les PARAMÈTRES d'une commande à valeur (contrat v2, phase V1.7) : « luminosité = 63 % », « consigne = 20,5 ° ».
//!
//! Une commande ordinaire est un bouton : elle part telle que le manifeste l'écrit. Une commande À VALEUR porte un
//! nombre que la PERSONNE donne avec son geste (glisser sur une lampe, appuyer sur « + » d'un thermostat). Le manifeste
//! ne déclare que la forme de ce nombre (`parametres`) et l'endroit où il tombe (`{valeur.nom}` dans le corps) ; la
//! valeur elle-même ne vient JAMAIS de la réponse du plugin (règle de `commande`).
//!
//! La valeur est bornée et arrondie au pas PAR L'HÔTE, pas par le plugin ni par le geste : un geste qui dépasse, un
//! nombre infini ou une valeur absurde ne sortent jamais tels quels. Ce module en est la règle unique, lue par le
//! Swift et par le Rust sur les mêmes vecteurs d'or (`valeurs-commande.json`), à l'unité près.
//!
//! Arithmétique : bornes et pas sont gardés en ENTIERS (l'unité pour un `entier`, le millième pour un `decimal`), de
//! sorte que le résultat est exact (`20,5` et non `20,500000000000004`) et identique dans les deux langages. Le seul
//! calcul flottant est `floor((v × échelle − min) / pas + 0,5)`, dans cet ordre, sur des doubles IEEE : arrondi « moitié
//! vers le haut », même résultat partout.

use std::collections::BTreeMap;

use schemars::JsonSchema;
use serde::ser::SerializeMap;
use serde::{Serialize, Serializer};
use serde_json::{Number, Value};

use crate::accesseurs::{chaine, entier, nombre, objet};
use crate::erreur::{CodeErreur, ErreurContrat, Resultat};
use crate::reglage::cle_valide;
use crate::texte::extrait;

/// Paramètres permis dans une commande : un seul, la valeur d'UN geste.
pub const MAX_PARAMETRES: usize = 1;
/// Le gabarit d'une valeur dans le corps d'une commande : `{valeur.nom}`.
pub const PREFIXE_VALEUR: &str = "{valeur.";
/// Un `decimal` s'écrit au millième : ses bornes et son pas sont des multiples de 0,001.
pub const ECHELLE_DECIMALE: i64 = 1000;
/// La plus grande borne, en valeur absolue (1 000 000) : ni débordement entier, ni nombre que la vue ne saurait écrire.
pub const BORNE_ABSOLUE: i64 = 1_000_000;

/// Le type d'un paramètre.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, JsonSchema)]
pub enum TypeParametre {
    /// Un entier (luminosité en %, ouverture d'un volet).
    #[serde(rename = "entier")]
    Entier,
    /// Un nombre au millième (consigne d'un thermostat, pas de 0,5).
    #[serde(rename = "decimal")]
    Decimal,
}

impl TypeParametre {
    /// L'écriture du type dans le contrat.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            TypeParametre::Entier => "entier",
            TypeParametre::Decimal => "decimal",
        }
    }

    /// Retrouve un type depuis son écriture exacte.
    #[must_use]
    pub fn depuis_str(s: &str) -> Option<TypeParametre> {
        match s {
            "entier" => Some(TypeParametre::Entier),
            "decimal" => Some(TypeParametre::Decimal),
            _ => None,
        }
    }

    /// Le nombre d'unités gardées pour 1 : 1 pour un entier, 1 000 pour un décimal.
    #[must_use]
    pub const fn echelle(self) -> i64 {
        match self {
            TypeParametre::Entier => 1,
            TypeParametre::Decimal => ECHELLE_DECIMALE,
        }
    }
}

/// Un paramètre déclaré : sa forme, ses bornes et son pas. Les trois nombres sont gardés en unités de l'échelle du type.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Parametre {
    /// Entier ou décimal.
    pub type_: TypeParametre,
    min: i64,
    max: i64,
    pas: i64,
}

/// La forme publiée d'un paramètre (les nombres sont des nombres JSON ordinaires, au millième pour un `decimal`).
#[derive(JsonSchema)]
#[allow(dead_code, reason = "type de schéma seulement : il décrit la forme que `Parametre` sérialise à la main")]
pub(crate) struct SchemaParametre {
    /// `entier` ou `decimal`.
    #[serde(rename = "type")]
    type_: TypeParametre,
    /// La plus petite valeur (au plus 1 000 000 en valeur absolue).
    min: f64,
    /// La plus grande valeur, strictement supérieure à `min`.
    max: f64,
    /// Le pas, strictement positif et au plus `max - min`. Un `entier` a des bornes et un pas entiers ; un `decimal`
    /// les écrit avec trois décimales au plus.
    pas: f64,
}

impl Parametre {
    /// Est-ce un entier de 0 à 100, la forme que demandent un variateur et un volet (`riche`) ?
    #[must_use]
    pub fn est_un_pourcentage_entier(&self) -> bool {
        self.type_ == TypeParametre::Entier && self.min == 0 && self.max == 100
    }

    /// La plus petite valeur, en nombre ordinaire.
    #[must_use]
    pub fn min(&self) -> f64 {
        self.vers_f64(self.min)
    }

    /// La plus grande valeur, en nombre ordinaire.
    #[must_use]
    pub fn max(&self) -> f64 {
        self.vers_f64(self.max)
    }

    /// Le pas, en nombre ordinaire.
    #[must_use]
    pub fn pas(&self) -> f64 {
        self.vers_f64(self.pas)
    }

    #[allow(clippy::cast_precision_loss, reason = "les bornes tiennent dans 2^40 : exactes en double")]
    fn vers_f64(&self, n: i64) -> f64 {
        n as f64 / self.type_.echelle() as f64
    }

    /// Ramène une valeur donnée par un geste à une valeur permise : bornée à `[min, max]`, posée sur la grille du pas
    /// (`min + k × pas`), jamais au-delà de la dernière marche entière. Rend `None` pour une valeur non finie.
    #[must_use]
    #[allow(
        clippy::cast_precision_loss,
        clippy::cast_possible_truncation,
        reason = "marches bornées par kmax avant la conversion"
    )]
    pub fn borner(&self, v: f64) -> Option<Valeur> {
        if !v.is_finite() {
            return None;
        }
        let echelle = self.type_.echelle();
        // Toujours dans cet ordre : multiplier, retrancher, diviser, ajouter 0,5, puis `floor`. Swift fait pareil.
        let marches = ((v * echelle as f64 - self.min as f64) / self.pas as f64 + 0.5).floor();
        let derniere = (self.max - self.min) / self.pas;
        let k = marches.max(0.0).min(derniere as f64) as i64;
        Some(Valeur { brut: self.min + k * self.pas, echelle })
    }

    /// Lit la déclaration d'un paramètre (`{type, min, max, pas}`) : ce que les vecteurs d'or `valeurs-commande.json`
    /// jugent, avant de borner un geste.
    ///
    /// # Errors
    /// `commande_invalide` : type inconnu, bornes ou pas incohérents, plus de trois décimales.
    pub fn depuis_json(brut: &Value) -> Resultat<Parametre> {
        Parametre::lire("valeur", brut)
    }

    fn lire(nom: &str, brut: &Value) -> Resultat<Parametre> {
        let mauvais =
            |raison: &str| ErreurContrat::avec(CodeErreur::CommandeInvalide, format!("parametres : {nom} : {raison}"));
        let Some(o) = objet(Some(brut)) else { return Err(mauvais("un objet {type, min, max, pas}")) };
        let Some(type_) = chaine(o.get("type")).and_then(TypeParametre::depuis_str) else {
            return Err(mauvais("type (entier ou decimal)"));
        };
        let lire_nombre = |cle: &str| -> Option<i64> {
            match type_ {
                TypeParametre::Entier => entier(o.get(cle)),
                TypeParametre::Decimal => {
                    let x = nombre(o.get(cle))?;
                    let milliemes = (x * 1000.0).round();
                    // Plus de trois décimales : refusé, jamais arrondi en silence.
                    if (x * 1000.0 - milliemes).abs() > 1e-6 || milliemes.abs() > 1e9 {
                        return None;
                    }
                    #[allow(clippy::cast_possible_truncation, reason = "borné à 1e9 juste au-dessus")]
                    Some(milliemes as i64)
                }
            }
        };
        let echelle = type_.echelle();
        let (Some(min), Some(max), Some(pas)) = (lire_nombre("min"), lire_nombre("max"), lire_nombre("pas")) else {
            return Err(mauvais(match type_ {
                TypeParametre::Entier => "min, max et pas sont des entiers",
                TypeParametre::Decimal => "min, max et pas sont des nombres à trois décimales au plus",
            }));
        };
        // Une plage et non `abs()` : `i64::MIN.abs()` déborde.
        let permis = -BORNE_ABSOLUE * echelle..=BORNE_ABSOLUE * echelle;
        if !permis.contains(&min) || !permis.contains(&max) {
            return Err(mauvais("les bornes ne dépassent pas 1 000 000 en valeur absolue"));
        }
        if min >= max {
            return Err(mauvais("min doit être strictement inférieur à max"));
        }
        if pas <= 0 || pas > max - min {
            return Err(mauvais("pas strictement positif, au plus max - min"));
        }
        Ok(Parametre { type_, min, max, pas })
    }
}

impl Serialize for Parametre {
    fn serialize<S: Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        let mut m = s.serialize_map(Some(4))?;
        m.serialize_entry("type", &self.type_)?;
        match self.type_ {
            TypeParametre::Entier => {
                m.serialize_entry("min", &self.min)?;
                m.serialize_entry("max", &self.max)?;
                m.serialize_entry("pas", &self.pas)?;
            }
            TypeParametre::Decimal => {
                m.serialize_entry("min", &self.min())?;
                m.serialize_entry("max", &self.max())?;
                m.serialize_entry("pas", &self.pas())?;
            }
        }
        m.end()
    }
}

/// Une valeur BORNÉE : le résultat de [`Parametre::borner`], exacte (un entier de l'échelle du type).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Valeur {
    brut: i64,
    echelle: i64,
}

impl Valeur {
    /// La valeur, en nombre ordinaire.
    #[must_use]
    #[allow(clippy::cast_precision_loss, reason = "au plus 1e9 : exact en double")]
    pub fn en_f64(self) -> f64 {
        self.brut as f64 / self.echelle as f64
    }

    /// Le texte de la valeur, point décimal, sans zéro inutile : `63`, `20.5`, `-0.25`.
    #[must_use]
    pub fn en_texte(self) -> String {
        if self.echelle == 1 {
            return self.brut.to_string();
        }
        let signe = if self.brut < 0 { "-" } else { "" };
        let absolu = self.brut.unsigned_abs();
        let echelle = self.echelle.unsigned_abs();
        let (entiere, reste) = (absolu / echelle, absolu % echelle);
        if reste == 0 {
            return format!("{signe}{entiere}");
        }
        let decimales = format!("{reste:03}");
        format!("{signe}{entiere}.{}", decimales.trim_end_matches('0'))
    }

    /// La valeur comme nombre JSON : un entier pour un `entier`, un nombre exact au millième pour un `decimal`.
    #[must_use]
    pub fn en_json(self) -> Value {
        if self.echelle == 1 {
            return Value::from(self.brut);
        }
        Number::from_f64(self.en_f64()).map_or(Value::Null, Value::Number)
    }
}

/// Lit `parametres` d'une commande (absent = aucun) : un objet dont la clé est le nom cité par `{valeur.nom}`.
pub(crate) fn lire_parametres(id: &str, brut: Option<&Value>) -> Resultat<BTreeMap<String, Parametre>> {
    let Some(brut) = brut else { return Ok(BTreeMap::new()) };
    let refus = |raison: String| ErreurContrat::avec(CodeErreur::CommandeInvalide, format!("{id} : {raison}"));
    let Some(o) = objet(Some(brut)) else { return Err(refus("parametres doit être un objet".to_owned())) };
    if o.len() > MAX_PARAMETRES {
        return Err(refus(format!("parametres : {MAX_PARAMETRES} au plus (la valeur d'un seul geste)")));
    }
    let mut sortie = BTreeMap::new();
    for (nom, valeur) in o {
        if !cle_valide(nom) {
            return Err(refus(format!("parametres : nom : {}", extrait(nom, 40))));
        }
        let p = Parametre::lire(nom, valeur)
            .map_err(|e| ErreurContrat::avec(e.code, format!("{id} : {}", e.detail.unwrap_or_default())))?;
        sortie.insert(nom.clone(), p);
    }
    Ok(sortie)
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::panic, reason = "un test qui échoue doit dire pourquoi, en paniquant")]
mod tests {
    use super::*;
    use serde_json::json;

    fn parametre(v: &Value) -> Parametre {
        Parametre::lire("p", v).unwrap_or_else(|e| panic!("refusé : {e:?}"))
    }

    #[test]
    fn un_entier_se_borne_et_s_arrondit_au_pas() {
        let p = parametre(&json!({"type": "entier", "min": 0, "max": 100, "pas": 5}));
        assert_eq!(p.borner(63.0).map(Valeur::en_texte).as_deref(), Some("65"));
        assert_eq!(p.borner(62.4).map(Valeur::en_texte).as_deref(), Some("60"));
        assert_eq!(p.borner(-40.0).map(Valeur::en_texte).as_deref(), Some("0"));
        assert_eq!(p.borner(1e300).map(Valeur::en_texte).as_deref(), Some("100"));
    }

    #[test]
    fn un_pas_qui_ne_tombe_pas_juste_ne_depasse_jamais_le_max() {
        let p = parametre(&json!({"type": "entier", "min": 0, "max": 100, "pas": 7}));
        assert_eq!(
            p.borner(100.0).map(Valeur::en_texte).as_deref(),
            Some("98"),
            "98 = 14 × 7, la dernière marche entière"
        );
    }

    #[test]
    fn un_decimal_est_exact_au_millieme() {
        let p = parametre(&json!({"type": "decimal", "min": 7, "max": 28, "pas": 0.5}));
        assert_eq!(p.borner(20.26).map(Valeur::en_texte).as_deref(), Some("20.5"));
        assert_eq!(p.borner(20.0).map(Valeur::en_texte).as_deref(), Some("20"));
        assert_eq!(p.borner(20.25).map(Valeur::en_texte).as_deref(), Some("20.5"), "moitié vers le haut");
        let v = p.borner(19.8).expect("fini");
        assert!((v.en_f64() - 20.0).abs() < f64::EPSILON);
    }

    #[test]
    fn une_valeur_non_finie_est_refusee() {
        let p = parametre(&json!({"type": "entier", "min": 0, "max": 100, "pas": 1}));
        assert_eq!(p.borner(f64::NAN), None);
        assert_eq!(p.borner(f64::INFINITY), None);
        assert_eq!(p.borner(f64::NEG_INFINITY), None);
    }

    #[test]
    fn un_decimal_negatif_s_ecrit_avec_son_signe() {
        let p = parametre(&json!({"type": "decimal", "min": -1, "max": 1, "pas": 0.25}));
        assert_eq!(p.borner(-0.2).map(Valeur::en_texte).as_deref(), Some("-0.25"));
        assert_eq!(p.borner(-0.1).map(Valeur::en_texte).as_deref(), Some("0"));
    }

    fn declarations_de_reference() -> Vec<Value> {
        vec![
            json!({"type": "entier", "min": 0, "max": 100, "pas": 1}),
            json!({"type": "entier", "min": 0, "max": 100, "pas": 7}),
            json!({"type": "entier", "min": -50, "max": 50, "pas": 10}),
            json!({"type": "decimal", "min": 7, "max": 28, "pas": 0.5}),
            json!({"type": "decimal", "min": -1, "max": 1, "pas": 0.25}),
            json!({"type": "decimal", "min": 0, "max": 1, "pas": 0.001}),
        ]
    }

    #[test]
    #[allow(clippy::cast_precision_loss, reason = "générateur de test : 53 bits suffisent")]
    fn le_resultat_est_toujours_une_marche_de_la_grille_dans_les_bornes_et_stable() {
        let mut graine: u64 = 0x9E37_79B9_7F4A_7C15;
        for d in &declarations_de_reference() {
            let p = parametre(d);
            for _ in 0..2000 {
                graine = graine.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
                // Un geste qui déborde des deux côtés de la plage (de -50 % à +150 % de sa largeur).
                let part = (graine >> 11) as f64 / (1u64 << 53) as f64;
                let geste = p.min() + (part * 2.0 - 0.5) * (p.max() - p.min());
                let b = p.borner(geste).expect("fini");
                let x = b.en_f64();
                assert!(x >= p.min() && x <= p.max(), "{x} hors de [{}, {}] pour le geste {geste}", p.min(), p.max());
                let marche = (x - p.min()) / p.pas();
                assert!((marche - marche.round()).abs() < 1e-9, "{x} n'est pas une marche de {d} (geste {geste})");
                assert_eq!(p.borner(x), Some(b), "borner une valeur déjà bornée la change : {x}");
            }
        }
    }

    #[test]
    #[allow(clippy::cast_precision_loss, reason = "balayage de test")]
    fn plus_le_geste_monte_plus_la_valeur_monte() {
        for d in &declarations_de_reference() {
            let p = parametre(d);
            let pas_du_balayage = p.pas() / 7.0;
            let mut geste = p.min() - 5.0 * p.pas();
            let mut avant = f64::NEG_INFINITY;
            while geste < p.max() + 5.0 * p.pas() {
                let x = p.borner(geste).expect("fini").en_f64();
                assert!(x >= avant, "{d} : la valeur a reculé à {geste} ({avant} puis {x})");
                avant = x;
                geste += pas_du_balayage;
            }
            // Au-delà du maximum, la valeur ne bouge plus : c'est celle du maximum lui-même.
            assert_eq!(p.borner(p.max() + 5.0 * p.pas()), p.borner(p.max()), "{d} : au-delà du maximum");
            assert!(avant <= p.max(), "{d} : le balayage ne sort jamais du maximum");
        }
    }

    #[test]
    fn les_declarations_absurdes_sont_refusees() {
        for mauvais in [
            json!({"type": "entier", "min": 0, "max": 100, "pas": 0}),
            json!({"type": "entier", "min": 100, "max": 100, "pas": 1}),
            json!({"type": "entier", "min": 0, "max": 100, "pas": 101}),
            json!({"type": "entier", "min": 0.5, "max": 100, "pas": 1}),
            json!({"type": "decimal", "min": 0, "max": 100, "pas": 0.0005}),
            json!({"type": "entier", "min": -1_000_001, "max": 0, "pas": 1}),
            json!({"type": "texte", "min": 0, "max": 1, "pas": 1}),
            json!({"min": 0, "max": 1, "pas": 1}),
        ] {
            assert!(Parametre::lire("p", &mauvais).is_err(), "{mauvais}");
        }
    }
}
