//! Les erreurs du contrat : des CODES stables, partagés avec l'hôte (Swift), et une phrase en français.
//!
//! Une phrase peut changer, un code non : ce sont les codes que les vecteurs d'or comparent des deux côtés.

use std::fmt;

/// Version MAJEURE du contrat que ce SDK comprend. Un document d'une version supérieure est refusé.
///
/// La version 2 (V1 de la bibliothèque de plugins) ouvre des champs de plus au manifeste (`reglages`, puis
/// `secrets` et `commandes`) ; un manifeste qui déclare `schema: 1` se lit EXACTEMENT comme avant : ces champs,
/// s'il les écrivait, seraient des champs inconnus, donc ignorés.
pub const VERSION_CONTRAT: i64 = 2;

/// La plus petite version du contrat : celle d'un plugin qui n'utilise rien de la version 2 (la réponse que
/// construit [`crate::reponse::Reponse::nouvelle`] la porte, pour rester lisible par un Dashboard plus ancien).
pub const VERSION_CONTRAT_MIN: i64 = 1;

macro_rules! codes_erreur {
    ($($variante:ident => $code:literal),+ $(,)?) => {
        /// Pourquoi un manifeste ou une réponse est refusé. `as_str` rend le code stable du contrat.
        #[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
        pub enum CodeErreur {
            $(
                #[doc = concat!("`", $code, "`")]
                $variante,
            )+
        }

        impl CodeErreur {
            /// Tous les codes, dans l'ordre du contrat.
            pub const TOUS: &'static [CodeErreur] = &[$(CodeErreur::$variante),+];

            /// Le code stable, tel qu'il est écrit dans les vecteurs d'or.
            #[must_use]
            pub const fn as_str(self) -> &'static str {
                match self { $(CodeErreur::$variante => $code),+ }
            }

            /// Retrouve un code depuis son écriture stable.
            #[must_use]
            pub fn depuis_str(s: &str) -> Option<CodeErreur> {
                match s { $($code => Some(CodeErreur::$variante),)+ _ => None }
            }
        }
    };
}

codes_erreur! {
    JsonIllisible => "json_illisible",
    TailleExcessive => "taille_excessive",
    SchemaManquant => "schema_manquant",
    SchemaIllisible => "schema_illisible",
    SchemaTropRecent => "schema_trop_recent",
    IdManquant => "id_manquant",
    IdInvalide => "id_invalide",
    NomManquant => "nom_manquant",
    VersionManquante => "version_manquante",
    VersionInvalide => "version_invalide",
    ComposantInconnu => "composant_inconnu",
    FormesManquantes => "formes_manquantes",
    FormeInconnue => "forme_inconnue",
    FormeHorsComposant => "forme_hors_composant",
    TransportManquant => "transport_manquant",
    TransportInconnu => "transport_inconnu",
    ArgvInvalide => "argv_invalide",
    ArgvRelatif => "argv_relatif",
    ShellRefuse => "shell_refuse",
    UrlInvalide => "url_invalide",
    UrlSchemaRefuse => "url_schema_refuse",
    CheminInvalide => "chemin_invalide",
    RelectureIllisible => "relecture_illisible",
    RelectureTropCourte => "relecture_trop_courte",
    RelectureTropLongue => "relecture_trop_longue",
    ActionsTropNombreuses => "actions_trop_nombreuses",
    ActionTypeInconnu => "action_type_inconnu",
    ActionInvalide => "action_invalide",
    SchemaActionInterdit => "schema_action_interdit",
    HotesManquants => "hotes_manquants",
    HoteInvalide => "hote_invalide",
    AppIdInvalide => "app_id_invalide",
    EpochManquant => "epoch_manquant",
    EpochIllisible => "epoch_illisible",
    StatutManquant => "statut_manquant",
    StatutInconnu => "statut_inconnu",
    DonneesManquantes => "donnees_manquantes",
    DonneesInvalides => "donnees_invalides",
    ReglagesTropNombreux => "reglages_trop_nombreux",
    ReglageInvalide => "reglage_invalide",
    GabaritInvalide => "gabarit_invalide",
    SecretsTropNombreux => "secrets_trop_nombreux",
    SecretInvalide => "secret_invalide",
    EnteteInvalide => "entete_invalide",
    CommandesTropNombreuses => "commandes_trop_nombreuses",
    CommandeInvalide => "commande_invalide",
    AbonnementInvalide => "abonnement_invalide",
    ModuleInvalide => "module_invalide",
    PointInconnu => "point_inconnu",
    PointInvalide => "point_invalide",
    MusiqueInvalide => "musique_invalide",
    ConnecteurInvalide => "connecteur_invalide",
    CleEnDouble => "cle_en_double",
    LecturesTropNombreuses => "lectures_trop_nombreuses",
    LectureInvalide => "lecture_invalide",
}

/// Un refus du contrat : un code stable, et ce que le plugin a écrit d'en cause (jamais un secret).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ErreurContrat {
    /// Le code stable.
    pub code: CodeErreur,
    /// Le champ ou la valeur en cause.
    pub detail: Option<String>,
}

impl ErreurContrat {
    pub(crate) fn nouvelle(code: CodeErreur) -> Self {
        Self { code, detail: None }
    }

    pub(crate) fn avec(code: CodeErreur, detail: impl Into<String>) -> Self {
        Self { code, detail: Some(detail.into()) }
    }

    /// La phrase dite à la personne, en français (les mêmes mots que l'hôte).
    #[must_use]
    pub fn phrase(&self) -> String {
        let d = self.detail.as_ref().map(|d| format!(" ({d})")).unwrap_or_default();
        match self.code {
            CodeErreur::JsonIllisible => format!("Le fichier n'est pas du JSON lisible{d}."),
            CodeErreur::TailleExcessive => format!("Le fichier dépasse la taille permise{d}."),
            CodeErreur::SchemaManquant => format!("Le champ « schema » manque{d}."),
            CodeErreur::SchemaIllisible => format!("Le champ « schema » doit être un entier à partir de 1{d}."),
            CodeErreur::SchemaTropRecent => format!(
                "Ce plugin demande une version du contrat plus récente que celle de cette app (v{VERSION_CONTRAT}){d}."
            ),
            CodeErreur::IdManquant => format!("Le champ « id » manque{d}."),
            CodeErreur::IdInvalide => {
                format!("L'identifiant n'est pas valable : minuscules, chiffres et tirets, 40 caractères au plus{d}.")
            }
            CodeErreur::NomManquant => format!("Le champ « nom » manque ou est vide{d}."),
            CodeErreur::VersionManquante => format!("Le champ « version » manque ou est vide{d}."),
            CodeErreur::VersionInvalide => {
                format!(
                    "La version doit être du SemVer 2.0 : trois nombres séparés par des points, comme 0.1.0 ou 1.2.3-beta.1{d}."
                )
            }
            CodeErreur::ComposantInconnu => format!("Composant inconnu : stat, list, status, gauge ou text{d}."),
            CodeErreur::FormesManquantes => format!("Le champ « formes » doit nommer au moins une forme{d}."),
            CodeErreur::FormeInconnue => format!("Forme inconnue : small, medium, wide, tall, large ou full{d}."),
            CodeErreur::FormeHorsComposant => format!("Ce composant n'a pas de rendu dans cette forme{d}."),
            CodeErreur::TransportManquant => format!("Le champ « transport » manque{d}."),
            CodeErreur::TransportInconnu => format!("Transport inconnu : exec, http ou file{d}."),
            CodeErreur::ArgvInvalide => format!("La commande (« argv ») doit être une liste de 1 à 16 textes{d}."),
            CodeErreur::ArgvRelatif => {
                format!("Le premier élément de « argv » doit être un chemin ABSOLU, sans « .. »{d}.")
            }
            CodeErreur::ShellRefuse => format!("Un shell ne peut pas être lancé comme plugin{d}."),
            CodeErreur::UrlInvalide => {
                format!("L'adresse n'est pas valable (site obligatoire, ni identifiant ni mot de passe){d}.")
            }
            CodeErreur::UrlSchemaRefuse => format!("Seules les adresses http et https sont lues{d}."),
            CodeErreur::CheminInvalide => format!("Le chemin doit être absolu, sans « .. »{d}."),
            CodeErreur::RelectureIllisible => format!("« relecture_s » doit être un entier{d}."),
            CodeErreur::RelectureTropCourte => format!("« relecture_s » doit valoir au moins 10 secondes{d}."),
            CodeErreur::RelectureTropLongue => format!("« relecture_s » ne dépasse pas 86 400 secondes{d}."),
            CodeErreur::ActionsTropNombreuses => format!("Huit actions autorisées au plus{d}."),
            CodeErreur::ActionTypeInconnu => format!("Type d'action inconnu : url ou app{d}."),
            CodeErreur::ActionInvalide => format!("Une action est mal écrite{d}."),
            CodeErreur::SchemaActionInterdit => {
                format!("Ce schéma d'adresse n'est jamais permis (file, javascript, data…){d}.")
            }
            CodeErreur::HotesManquants => {
                format!("Une action « url » en http ou https doit nommer ses sites (« hotes »){d}.")
            }
            CodeErreur::HoteInvalide => format!("Nom de site invalide dans « hotes »{d}."),
            CodeErreur::AppIdInvalide => format!("Identifiant d'application invalide{d}."),
            CodeErreur::EpochManquant => {
                format!("Le champ « generated_at_epoch » manque : sans lui, la fraîcheur est invérifiable{d}.")
            }
            CodeErreur::EpochIllisible => {
                format!("« generated_at_epoch » doit être un entier positif (secondes){d}.")
            }
            CodeErreur::StatutManquant => format!("Le champ « status » manque{d}."),
            CodeErreur::StatutInconnu => format!("Statut inconnu : ok, warn, fail ou unknown{d}."),
            CodeErreur::DonneesManquantes => format!("Le champ « donnees » manque{d}."),
            CodeErreur::DonneesInvalides => format!("Les données ne correspondent pas au composant{d}."),
            CodeErreur::ReglagesTropNombreux => format!("Douze réglages au plus{d}."),
            CodeErreur::ReglageInvalide => format!("Un réglage est mal écrit{d}."),
            CodeErreur::GabaritInvalide => {
                format!("Un gabarit « {{reglage.…}} » de l'adresse n'est pas valable{d}.")
            }
            CodeErreur::SecretsTropNombreux => format!("Quatre jetons au plus{d}."),
            CodeErreur::SecretInvalide => format!("Un jeton est mal déclaré{d}."),
            CodeErreur::EnteteInvalide => format!("Un en-tête de la requête est mal écrit{d}."),
            CodeErreur::CommandesTropNombreuses => format!("Douze commandes au plus{d}."),
            CodeErreur::CommandeInvalide => format!("Une commande est mal déclarée{d}."),
            CodeErreur::AbonnementInvalide => format!("L'abonnement en temps réel est mal déclaré{d}."),
            CodeErreur::ModuleInvalide => format!(
                "Le module se nomme comme un fichier du dossier du plugin : minuscules, chiffres, « . _ - », terminé par « .wasm »{d}."
            ),
            CodeErreur::PointInconnu => {
                format!("Point d'extension inconnu de ce Dashboard, qui connaît « musique.source@1 »{d}.")
            }
            CodeErreur::PointInvalide => format!("Un point d'extension est mal déclaré{d}."),
            CodeErreur::MusiqueInvalide => format!("La lecture de musique rendue par le plugin est mal écrite{d}."),
            CodeErreur::ConnecteurInvalide => format!(
                "Le champ « connecteurs » est une liste de huit identifiants au plus (minuscules, chiffres et tirets), sans doublon{d}."
            ),
            CodeErreur::CleEnDouble => {
                format!(
                    "Une même clé est écrite en français et en anglais dans le même objet : garde une seule des deux{d}."
                )
            }
            CodeErreur::LecturesTropNombreuses => format!("Quatre lectures déclarées au plus{d}."),
            CodeErreur::LectureInvalide => format!("Une lecture est mal déclarée{d}."),
        }
    }

    /// La même phrase en anglais, avec les clés anglaises du contrat. Le détail reste celui du lecteur : un texte du plugin,
    /// ou une clé, dite alors en anglais elle aussi.
    #[must_use]
    pub fn phrase_anglaise(&self) -> String {
        let d = self.detail.as_deref().map(detail_anglais).map(|d| format!(" ({d})")).unwrap_or_default();
        let phrase = match self.code {
            CodeErreur::JsonIllisible => "The file isn't valid JSON",
            CodeErreur::TailleExcessive => "The file is too large",
            CodeErreur::SchemaManquant => "\"schema\" is missing",
            CodeErreur::SchemaIllisible => "\"schema\" must be an integer, 1 or more",
            CodeErreur::SchemaTropRecent => {
                "This plugin needs a newer version of the app: this one understands \"schema\" 1 and 2"
            }
            CodeErreur::IdManquant => "\"id\" is missing",
            CodeErreur::IdInvalide => {
                "\"id\" isn't valid: lowercase letters, digits and hyphens, 40 characters at most"
            }
            CodeErreur::NomManquant => "\"name\" is missing or empty",
            CodeErreur::VersionManquante => "\"version\" is missing or empty",
            CodeErreur::VersionInvalide => "\"version\" must be SemVer 2.0, such as \"0.1.0\" or \"1.2.3-beta.1\"",
            CodeErreur::ComposantInconnu => "\"component\" must be stat, list, status, gauge or text",
            CodeErreur::FormesManquantes => "\"sizes\" must name at least one size, or be left out to accept them all",
            CodeErreur::FormeInconnue => "\"sizes\" only knows small, medium, wide, tall, large and full",
            CodeErreur::FormeHorsComposant => "This component can't be drawn in this size",
            CodeErreur::TransportManquant => "\"transport\" is missing",
            CodeErreur::TransportInconnu => {
                "\"transport.type\" must be exec, http, file or wasm (wasm needs \"schema\": 2)"
            }
            CodeErreur::ArgvInvalide => "\"argv\" must be a list of 1 to 16 strings",
            CodeErreur::ArgvRelatif => {
                "The first item of \"argv\" must be an absolute path or start with {folder}/, without \"..\""
            }
            CodeErreur::ShellRefuse => "A shell can't be run as a plugin",
            CodeErreur::UrlInvalide => "The address isn't valid: it needs a host, and no user name or password",
            CodeErreur::UrlSchemaRefuse => "Only http and https addresses are read",
            CodeErreur::CheminInvalide => "\"path\" must be absolute or start with {folder}/, without \"..\"",
            CodeErreur::RelectureIllisible => "\"refresh_s\" must be an integer",
            CodeErreur::RelectureTropCourte => "\"refresh_s\" must be at least 10 seconds",
            CodeErreur::RelectureTropLongue => "\"refresh_s\" can't exceed 86400 seconds",
            CodeErreur::ActionsTropNombreuses => "At most eight allowed actions",
            CodeErreur::ActionTypeInconnu => "An allowed action's \"type\" must be url or app",
            CodeErreur::ActionInvalide => "An allowed action isn't written correctly",
            CodeErreur::SchemaActionInterdit => "This address scheme is never allowed (file, javascript, data…)",
            CodeErreur::HotesManquants => "A \"url\" action must name its sites in \"hosts\"",
            CodeErreur::HoteInvalide => "Invalid site name in \"hosts\"",
            CodeErreur::AppIdInvalide => "Invalid app identifier",
            CodeErreur::EpochManquant => {
                "\"generated_at_epoch\" is missing: without it, an old value would look new (only exec plugins may leave it out)"
            }
            CodeErreur::EpochIllisible => "\"generated_at_epoch\" must be a positive integer, in seconds",
            CodeErreur::StatutManquant => "\"status\" is missing",
            CodeErreur::StatutInconnu => "\"status\" must be ok, warn, fail or unknown",
            CodeErreur::DonneesManquantes => "\"data\" is missing",
            CodeErreur::DonneesInvalides => "\"data\" doesn't match the component",
            CodeErreur::ReglagesTropNombreux => "At most twelve settings",
            CodeErreur::ReglageInvalide => "A setting isn't written correctly",
            CodeErreur::GabaritInvalide => "A \"{setting.…}\" placeholder in the address isn't valid",
            CodeErreur::SecretsTropNombreux => "At most four secrets",
            CodeErreur::SecretInvalide => "A secret isn't declared correctly",
            CodeErreur::EnteteInvalide => "A request header isn't written correctly",
            CodeErreur::CommandesTropNombreuses => "At most twelve commands",
            CodeErreur::CommandeInvalide => "A command isn't declared correctly",
            CodeErreur::AbonnementInvalide => "The live subscription isn't declared correctly",
            CodeErreur::ModuleInvalide => {
                "\"module\" is a file name in the plugin's folder: lowercase letters, digits, \". _ -\", ending in .wasm"
            }
            CodeErreur::PointInconnu => "Unknown extension point: this app knows \"music.source@1\"",
            CodeErreur::PointInvalide => "An extension point isn't declared correctly",
            CodeErreur::MusiqueInvalide => "\"music\" isn't written correctly",
            CodeErreur::ConnecteurInvalide => {
                "\"connectors\" is a list of at most eight identifiers (lowercase letters, digits and hyphens), without duplicates"
            }
            CodeErreur::CleEnDouble => "The same key is written in French and in English in one object: keep only one",
            CodeErreur::LecturesTropNombreuses => "At most four declared reads",
            CodeErreur::LectureInvalide => "A read isn't declared correctly",
        };
        format!("{phrase}{d}.")
    }
}

/// Le détail d'un refus nomme souvent une clé, seule ou au bout d'un chemin (`serveur : libelle`).
fn detail_anglais(detail: &str) -> String {
    detail.split(" : ").map(crate::equivalences::cle_anglaise).collect::<Vec<_>>().join(": ")
}

impl fmt::Display for ErreurContrat {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.phrase())
    }
}

impl std::error::Error for ErreurContrat {}

/// Le résultat d'une lecture du contrat.
pub type Resultat<T> = Result<T, ErreurContrat>;
