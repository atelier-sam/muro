//! Les schémas JSON publiés du contrat : `plugin.json` et la réponse. Ils sont DÉRIVÉS des types (jamais écrits à
//! la main, donc jamais en désaccord avec eux), puis commités dans `plugin-sdk/schemas/` pour que n'importe quel
//! éditeur ou langage puisse les lire sans compiler quoi que ce soit.
//!
//! Un schéma dit la FORME ; les règles de tolérance (champ inconnu ignoré, ligne mal écrite écartée seule…) et
//! les bornes de texte assainies sont celles du lecteur, prouvées par les vecteurs d'or.
//!
//! Les types portent les clés françaises ; `equivalences` y ajoute les clés et les mots anglais, avec la table de la
//! lecture. Un document écrit dans l'une ou l'autre langue passe donc le même schéma.

use schemars::schema_for;
use serde_json::Value;

use crate::equivalences;
use crate::manifeste::Manifeste;
use crate::reponse::Reponse;

/// Le schéma de `plugin.json`.
#[must_use]
pub fn schema_manifeste() -> Value {
    equivalences::schema_bilingue(
        serde_json::to_value(schema_for!(Manifeste)).unwrap_or(Value::Null),
        equivalences::MANIFESTE,
    )
}

/// Le schéma d'une réponse lue (la forme normalisée, une fois les bornes appliquées).
#[must_use]
pub fn schema_reponse() -> Value {
    equivalences::schema_bilingue(
        serde_json::to_value(schema_for!(Reponse)).unwrap_or(Value::Null),
        equivalences::REPONSE,
    )
}

/// Le texte exact qui est commité : indenté, une fin de ligne. Une seule fonction pour l'écriture et le test de
/// dérive, afin qu'un changement de types ne puisse pas laisser un fichier périmé.
#[must_use]
pub fn en_texte(schema: &Value) -> String {
    let mut s = serde_json::to_string_pretty(schema).unwrap_or_default();
    s.push('\n');
    s
}
