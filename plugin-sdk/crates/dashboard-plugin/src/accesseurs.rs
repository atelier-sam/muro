//! Accès typés à l'arbre JSON, sans coercition : un booléen n'est pas un nombre, un nombre à virgule n'est pas un
//! entier (`60.0` n'est pas `60`), `null` n'est pas une absence. Mêmes règles que `JSONLu` côté hôte.

use serde_json::{Map, Value};

use crate::erreur::{CodeErreur, ErreurContrat, Resultat};
use crate::json;

/// L'objet racine d'un document, ou `json_illisible` si le document n'est pas un objet.
pub(crate) fn racine(octets: &[u8], taille_max: usize) -> Resultat<Map<String, Value>> {
    match json::lire(octets, taille_max)? {
        Value::Object(o) => Ok(o),
        _ => Err(ErreurContrat::nouvelle(CodeErreur::JsonIllisible)),
    }
}

pub(crate) fn objet(v: Option<&Value>) -> Option<&Map<String, Value>> {
    v.and_then(Value::as_object)
}

pub(crate) fn tableau(v: Option<&Value>) -> Option<&Vec<Value>> {
    v.and_then(Value::as_array)
}

pub(crate) fn chaine(v: Option<&Value>) -> Option<&str> {
    v.and_then(Value::as_str)
}

/// Un entier JSON : jamais `60.0`, `true` ni « 60 ». (`json::lire` range en `i64` tout entier qui y tient.)
pub(crate) fn entier(v: Option<&Value>) -> Option<i64> {
    v.and_then(Value::as_i64)
}

/// Un nombre JSON (entier ou à virgule), jamais un booléen. Fini par construction (`json::lire`).
pub(crate) fn nombre(v: Option<&Value>) -> Option<f64> {
    v.and_then(Value::as_f64)
}

/// Le champ « schema » : entier, présent, au plus la version que ce SDK comprend. Rend la version DÉCLARÉE : c'est
/// elle qui ouvre (2) ou non (1) les champs de la version 2. `absent` : la version d'un document qui n'en dit aucune
/// (`None` : elle est obligatoire).
pub(crate) fn verifier_schema(o: &Map<String, Value>, absent: Option<i64>) -> Resultat<i64> {
    let Some(brut) = o.get("schema") else {
        return absent.ok_or_else(|| ErreurContrat::nouvelle(CodeErreur::SchemaManquant));
    };
    let Some(n) = entier(Some(brut)).filter(|&n| n >= 1) else {
        return Err(ErreurContrat::nouvelle(CodeErreur::SchemaIllisible));
    };
    if n > crate::erreur::VERSION_CONTRAT {
        return Err(ErreurContrat::avec(CodeErreur::SchemaTropRecent, format!("v{n}")));
    }
    Ok(n)
}
