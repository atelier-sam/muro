//! Lecteur JSON STRICT (RFC 8259) pour tout ce qu'un plugin écrit.
//!
//! Pourquoi ne pas se contenter de `serde_json::from_slice` : il garde la DERNIÈRE valeur d'une clé dupliquée,
//! `JSONSerialization` (Foundation, côté hôte) la PREMIÈRE. Deux lecteurs qui ne comprennent pas pareil le même
//! fichier sont une faille de différentiel : le SDK dirait « valide » d'un fichier que le Dashboard lit autrement.
//! Ici la grammaire est FIXÉE et refuse tout ce qui est ambigu, comme `LecteurJSON` (Swift) ; les deux sont
//! prouvés par les mêmes vecteurs d'or (`plugin-sdk/vecteurs/json.json`).
//!
//! Refusé : clé dupliquée, virgule finale, commentaire, `NaN`/`Infinity`, zéro en tête (`01`), `+1`, `.5`, `1.`,
//! caractère de contrôle brut dans une chaîne, échappement inconnu, substitut isolé (`\ud800`), UTF-8 invalide,
//! marque d'ordre des octets, contenu après la valeur, nombre hors de la plage d'un `f64` (`1e999`),
//! imbrication au-delà de [`PROFONDEUR_MAX`].
//!
//! Arbre produit : `serde_json::Value`, avec `Number` = `i64` pour un entier qui tient dans 64 bits (hors `-0`),
//! `f64` pour tout autre nombre (`-0` compris, comme `serde_json`).

use serde_json::{Map, Number, Value};
use sha2::{Digest, Sha256};

use crate::erreur::{CodeErreur, ErreurContrat, Resultat};

/// Imbrication permise : un manifeste en a 4, une réponse 5. Au-delà, c'est une bombe de profondeur.
pub const PROFONDEUR_MAX: usize = 32;

/// Lit `octets` comme un document JSON strict.
///
/// # Errors
/// `taille_excessive` au-delà de `taille_max` octets ; `json_illisible` pour tout refus de grammaire.
pub fn lire(octets: &[u8], taille_max: usize) -> Resultat<Value> {
    if octets.len() > taille_max {
        return Err(ErreurContrat::avec(CodeErreur::TailleExcessive, format!("{} octets", octets.len())));
    }
    // UTF-8 valide d'un bout à l'autre AVANT tout : une tranche coupée sur un caractère ASCII (guillemet,
    // barre oblique inverse) reste alors valide, et les chaînes se décodent sans nouvelle vérification.
    if std::str::from_utf8(octets).is_err() {
        return Err(ErreurContrat::avec(CodeErreur::JsonIllisible, "UTF-8 invalide"));
    }
    let mut lecteur = Lecteur { o: octets, i: 0 };
    lecteur.espaces();
    let v = lecteur.valeur(0)?;
    lecteur.espaces();
    if lecteur.i != octets.len() {
        return Err(lecteur.refus("contenu après la valeur"));
    }
    Ok(v)
}

/// La forme CANONIQUE d'une valeur : sans blanc, clés triées par octets, seuls `"`, `\` et les caractères de contrôle
/// échappés (`\u00xx` minuscule), tout le reste écrit tel quel en UTF-8.
///
/// Elle existe parce que les bibliothèques des deux langages n'écrivent pas le même texte (`/` échappé d'un côté, pas de
/// l'autre) : ce qui part, ce que la personne lit et ce dont on prend l'empreinte doivent être les mêmes octets.
/// `vecteurs/json-canonique.json` le prouve des deux côtés.
#[must_use]
pub fn canonique(v: &Value) -> String {
    let mut sortie = String::new();
    ecrire_canonique(v, &mut sortie);
    sortie
}

/// Le SHA-256 de la forme canonique, en hexadécimal minuscule : ce que porte la capacité d'une commande ou d'une lecture qui
/// a un corps. Un corps qui change est une capacité qui change.
#[must_use]
pub fn empreinte(v: &Value) -> String {
    use std::fmt::Write as _;
    Sha256::digest(canonique(v).as_bytes()).iter().fold(String::with_capacity(64), |mut hex, octet| {
        // Écrire dans une String n'échoue jamais.
        let _ = write!(hex, "{octet:02x}");
        hex
    })
}

fn ecrire_canonique(v: &Value, sortie: &mut String) {
    match v {
        Value::Null => sortie.push_str("null"),
        Value::Bool(b) => sortie.push_str(if *b { "true" } else { "false" }),
        Value::Number(n) => sortie.push_str(&n.to_string()),
        Value::String(s) => ecrire_texte(s, sortie),
        Value::Array(l) => {
            sortie.push('[');
            for (i, e) in l.iter().enumerate() {
                if i > 0 {
                    sortie.push(',');
                }
                ecrire_canonique(e, sortie);
            }
            sortie.push(']');
        }
        Value::Object(o) => {
            // Trié ICI, sans compter sur l'ordre de `Map` : une dépendance qui activerait `preserve_order` le changerait.
            let mut cles: Vec<&String> = o.keys().collect();
            cles.sort_unstable();
            sortie.push('{');
            for (i, cle) in cles.into_iter().enumerate() {
                if i > 0 {
                    sortie.push(',');
                }
                ecrire_texte(cle, sortie);
                sortie.push(':');
                ecrire_canonique(o.get(cle).unwrap_or(&Value::Null), sortie);
            }
            sortie.push('}');
        }
    }
}

fn ecrire_texte(s: &str, sortie: &mut String) {
    use std::fmt::Write as _;
    sortie.push('"');
    for c in s.chars() {
        match c {
            '"' => sortie.push_str("\\\""),
            '\\' => sortie.push_str("\\\\"),
            c if (c as u32) < 0x20 => {
                // Écrire dans une String n'échoue jamais.
                let _ = write!(sortie, "\\u{:04x}", c as u32);
            }
            c => sortie.push(c),
        }
    }
    sortie.push('"');
}

struct Lecteur<'a> {
    o: &'a [u8],
    i: usize,
}

impl Lecteur<'_> {
    fn refus(&self, raison: &str) -> ErreurContrat {
        ErreurContrat::avec(CodeErreur::JsonIllisible, format!("{raison}, octet {}", self.i))
    }

    fn courant(&self) -> Option<u8> {
        self.o.get(self.i).copied()
    }

    fn espaces(&mut self) {
        while matches!(self.courant(), Some(0x20 | 0x09 | 0x0A | 0x0D)) {
            self.i += 1;
        }
    }

    fn valeur(&mut self, profondeur: usize) -> Resultat<Value> {
        match self.courant() {
            None => Err(self.refus("valeur attendue")),
            Some(b'{') => self.objet(profondeur + 1),
            Some(b'[') => self.tableau(profondeur + 1),
            Some(b'"') => Ok(Value::String(self.chaine()?)),
            Some(b't') => self.litteral(b"true").map(|()| Value::Bool(true)),
            Some(b'f') => self.litteral(b"false").map(|()| Value::Bool(false)),
            Some(b'n') => self.litteral(b"null").map(|()| Value::Null),
            Some(b'-' | b'0'..=b'9') => self.nombre(),
            Some(_) => Err(self.refus("valeur attendue")),
        }
    }

    fn litteral(&mut self, mot: &[u8]) -> Resultat<()> {
        let fin = self.i + mot.len();
        if self.o.get(self.i..fin) == Some(mot) {
            self.i = fin;
            Ok(())
        } else {
            Err(self.refus("mot inconnu"))
        }
    }

    fn objet(&mut self, profondeur: usize) -> Resultat<Value> {
        if profondeur > PROFONDEUR_MAX {
            return Err(self.refus("imbrication trop profonde"));
        }
        self.i += 1; // {
        let mut sortie = Map::new();
        self.espaces();
        if self.courant() == Some(b'}') {
            self.i += 1;
            return Ok(Value::Object(sortie));
        }
        loop {
            self.espaces();
            if self.courant() != Some(b'"') {
                return Err(self.refus("nom de champ attendu"));
            }
            let cle = self.chaine()?;
            if sortie.contains_key(&cle) {
                return Err(self.refus("champ dupliqué"));
            }
            self.espaces();
            if self.courant() != Some(b':') {
                return Err(self.refus("« : » attendu"));
            }
            self.i += 1;
            self.espaces();
            let v = self.valeur(profondeur)?;
            sortie.insert(cle, v);
            self.espaces();
            match self.courant() {
                None => return Err(self.refus("objet non fermé")),
                Some(b',') => self.i += 1,
                Some(b'}') => {
                    self.i += 1;
                    return Ok(Value::Object(sortie));
                }
                Some(_) => return Err(self.refus("« , » ou « } » attendu")),
            }
        }
    }

    fn tableau(&mut self, profondeur: usize) -> Resultat<Value> {
        if profondeur > PROFONDEUR_MAX {
            return Err(self.refus("imbrication trop profonde"));
        }
        self.i += 1; // [
        let mut sortie = Vec::new();
        self.espaces();
        if self.courant() == Some(b']') {
            self.i += 1;
            return Ok(Value::Array(sortie));
        }
        loop {
            self.espaces();
            sortie.push(self.valeur(profondeur)?);
            self.espaces();
            match self.courant() {
                None => return Err(self.refus("tableau non fermé")),
                Some(b',') => self.i += 1,
                Some(b']') => {
                    self.i += 1;
                    return Ok(Value::Array(sortie));
                }
                Some(_) => return Err(self.refus("« , » ou « ] » attendu")),
            }
        }
    }

    // MARK: Chaînes

    fn chaine(&mut self) -> Resultat<String> {
        self.i += 1; // "
        let mut sortie: Vec<u8> = Vec::new();
        loop {
            let Some(c) = self.courant() else {
                return Err(self.refus("chaîne non fermée"));
            };
            match c {
                b'"' => {
                    self.i += 1;
                    // Valide par construction (l'entrée l'est, les échappements produisent des scalaires) ;
                    // si ce n'était pas le cas, c'est un refus, jamais un plantage.
                    return String::from_utf8(sortie).map_err(|_| self.refus("chaîne invalide"));
                }
                b'\\' => {
                    self.i += 1;
                    let Some(e) = self.courant() else {
                        return Err(self.refus("échappement tronqué"));
                    };
                    self.i += 1;
                    match e {
                        b'"' => sortie.push(b'"'),
                        b'\\' => sortie.push(b'\\'),
                        b'/' => sortie.push(b'/'),
                        b'b' => sortie.push(0x08),
                        b'f' => sortie.push(0x0C),
                        b'n' => sortie.push(0x0A),
                        b'r' => sortie.push(0x0D),
                        b't' => sortie.push(0x09),
                        b'u' => {
                            let s = self.scalaire_echappe()?;
                            let mut tampon = [0u8; 4];
                            sortie.extend_from_slice(s.encode_utf8(&mut tampon).as_bytes());
                        }
                        _ => {
                            self.i -= 1;
                            return Err(self.refus("échappement inconnu"));
                        }
                    }
                }
                0x00..=0x1F => return Err(self.refus("caractère de contrôle dans une chaîne")),
                _ => {
                    sortie.push(c);
                    self.i += 1;
                }
            }
        }
    }

    fn quatre_chiffres_hex(&mut self) -> Resultat<u32> {
        let mut n: u32 = 0;
        for _ in 0..4 {
            let Some(c) = self.courant() else {
                return Err(self.refus("\\u tronqué"));
            };
            let v = match c {
                b'0'..=b'9' => u32::from(c - b'0'),
                b'A'..=b'F' => u32::from(c - b'A') + 10,
                b'a'..=b'f' => u32::from(c - b'a') + 10,
                _ => return Err(self.refus("chiffre hexadécimal attendu")),
            };
            n = (n << 4) | v;
            self.i += 1;
        }
        Ok(n)
    }

    /// Après « \u » : un scalaire, ou une paire de substituts bien formée. Un substitut seul est refusé.
    fn scalaire_echappe(&mut self) -> Resultat<char> {
        let premier = self.quatre_chiffres_hex()?;
        let valeur = match premier {
            0xD800..=0xDBFF => {
                if self.o.get(self.i) != Some(&b'\\') || self.o.get(self.i + 1) != Some(&b'u') {
                    return Err(self.refus("substitut isolé"));
                }
                self.i += 2;
                let second = self.quatre_chiffres_hex()?;
                if !(0xDC00..=0xDFFF).contains(&second) {
                    return Err(self.refus("substitut isolé"));
                }
                0x10000 + ((premier - 0xD800) << 10) + (second - 0xDC00)
            }
            0xDC00..=0xDFFF => return Err(self.refus("substitut isolé")),
            autre => autre,
        };
        char::from_u32(valeur).ok_or_else(|| self.refus("scalaire invalide"))
    }

    // MARK: Nombres

    fn chiffre(&self, k: usize) -> bool {
        self.o.get(k).is_some_and(u8::is_ascii_digit)
    }

    fn nombre(&mut self) -> Resultat<Value> {
        let debut = self.i;
        if self.courant() == Some(b'-') {
            self.i += 1;
        }
        match self.courant() {
            None => return Err(self.refus("nombre tronqué")),
            Some(b'0') => self.i += 1,
            Some(b'1'..=b'9') => {
                while self.chiffre(self.i) {
                    self.i += 1;
                }
            }
            Some(_) => return Err(self.refus("chiffre attendu")),
        }
        let mut flottant = false;
        if self.courant() == Some(b'.') {
            self.i += 1;
            if !self.chiffre(self.i) {
                return Err(self.refus("chiffre attendu après la virgule"));
            }
            while self.chiffre(self.i) {
                self.i += 1;
            }
            flottant = true;
        }
        if matches!(self.courant(), Some(b'e' | b'E')) {
            self.i += 1;
            if matches!(self.courant(), Some(b'+' | b'-')) {
                self.i += 1;
            }
            if !self.chiffre(self.i) {
                return Err(self.refus("chiffre attendu dans l'exposant"));
            }
            while self.chiffre(self.i) {
                self.i += 1;
            }
            flottant = true;
        }
        let texte = std::str::from_utf8(self.o.get(debut..self.i).unwrap_or_default())
            .map_err(|_| self.refus("nombre illisible"))?;
        // « -0 » est un flottant (serde_json le lit ainsi, pour garder son signe) ; un entier hors des 64 bits
        // aussi. Aucun des deux n'est un entier de contrat.
        if !flottant
            && texte != "-0"
            && let Ok(n) = texte.parse::<i64>()
        {
            return Ok(Value::Number(Number::from(n)));
        }
        match texte.parse::<f64>().ok().and_then(Number::from_f64) {
            Some(n) => Ok(Value::Number(n)),
            None => Err(self.refus("nombre hors plage")),
        }
    }
}
