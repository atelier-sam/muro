//! Les bornes de la boîte. Chacune est une GARDE contre un plugin hostile ou maladroit, pas un réglage de confort :
//! elles sont écrites ici, une fois, et les essais (`tests/boite.rs`) en vérifient chacune avec un contrôle positif.

use std::time::Duration;

/// Le calcul qu'un rendu peut faire : 2 s (PLAN § 2.1). Le temps passé à attendre une lecture HTTP ne compte PAS :
/// on borne ce que le plugin fait tourner, le réseau a ses propres bornes.
pub const CALCUL: Duration = Duration::from_secs(2);

/// La durée totale d'un rendu, attente du réseau comprise. Au-delà, le rendu est arrêté où qu'il soit.
pub const DUREE_TOTALE: Duration = Duration::from_secs(30);

/// Le pas de l'horloge des époques. Le moteur ne regarde l'heure qu'à chaque pas : c'est la finesse des échéances.
pub const TIC: Duration = Duration::from_millis(10);

/// Toutes les combien d'époques un rendu en cours revient voir ses échéances : à CHAQUE pas. Le pas nominal est de
/// 10 ms, mais macOS regroupe les réveils quand le Mac est inactif (mesuré le 25/11/2026, écran éteint : un sommeil de
/// 10 ms durait 50 à 90 ms, même en palier de latence 0). À 5 pas par tranche, une annulation se voyait en 300 à 450 ms ;
/// à 1, en un pas étiré au plus (~90 ms). Le coût : un appel par pas (une lecture atomique, deux lectures d'horloge).
pub const TICS_PAR_TRANCHE: u64 = 1;

/// La mémoire linéaire d'un rendu, toutes mémoires de l'instance comprises : 32 Mo.
pub const MEMOIRE: usize = 32 << 20;

/// La pile WebAssembly : 512 Ko (une récursion sans fin s'arrête là, sans toucher la pile de l'hôte).
pub const PILE: usize = 512 << 10;

/// Les autres ressources d'une instance : un composant ordinaire en emploie une poignée.
pub const INSTANCES: usize = 32;
/// Nombre de tables.
pub const TABLES: usize = 32;
/// Nombre de mémoires.
pub const MEMOIRES: usize = 8;
/// Éléments d'une table.
pub const ELEMENTS_TABLE: usize = 100_000;

/// Les lectures HTTP d'un rendu.
pub const LECTURES: u32 = 16;
/// La longueur d'une adresse demandée (en octets).
pub const URL: usize = 2048;
/// Les en-têtes qu'une lecture peut nommer, et la longueur d'un nom.
pub const ENTETES_NOMMES: usize = 8;
/// Longueur d'un nom d'en-tête nommé.
pub const NOM_ENTETE: usize = 64;
/// Le corps d'une réponse HTTP rendue au plugin : 1 Mo.
pub const CORPS: usize = 1 << 20;
/// Les en-têtes d'une réponse rendus au plugin.
pub const ENTETES_REPONSE: usize = 32;
/// Combien de temps l'hôte attend la réponse de l'application à une lecture. L'application tient 10 s elle-même ; cette
/// marge ne sert que si elle ne répond jamais (elle est occupée, ou elle a perdu la demande).
pub const ATTENTE_LECTURE: Duration = Duration::from_secs(12);

/// Le journal d'un rendu : 100 lignes de 200 caractères au plus, le reste est jeté.
pub const LIGNES_JOURNAL: u32 = 100;
/// Longueur d'une ligne de journal, en caractères.
pub const LIGNE_JOURNAL: usize = 200;
/// Longueur du texte d'une erreur rendue par le plugin, en caractères.
pub const TEXTE_ERREUR: usize = 200;

/// La réponse d'un rendu : 256 Ko, comme la sortie d'un plugin `exec`.
pub const REPONSE: usize = 256 << 10;
/// La configuration passée à un rendu : 64 Ko (l'application en passe au plus 8).
pub const CONFIG: usize = 64 << 10;
/// Un module : 16 Mo.
pub const MODULE: u64 = 16 << 20;

/// Les rendus en même temps. L'application en lance au plus deux pour tous les plugins (`LimiteurExecutions`) ;
/// l'hôte refuse un troisième, défense en profondeur.
pub const RENDUS_SIMULTANES: usize = 2;
/// Les composants compilés gardés (clé : SHA-256 du module).
pub const COMPOSANTS_GARDES: usize = 32;

/// Une ligne reçue de l'application : 2 Mo (une réponse HTTP de 1 Mo en base64, plus l'enveloppe).
pub const LIGNE_ENTREE: usize = 2 << 20;
