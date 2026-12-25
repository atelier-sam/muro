//! `plugin.json` : ce qu'un plugin DÉCLARE. Le manifeste est ce que la personne approuve : son empreinte est
//! enregistrée côté hôte, et un changement suspend le plugin. Il dit ce qui sera lancé ou lu, les formes que le
//! plugin remplit (la préférée d'abord), la cadence et — surtout — les actions qu'il pourra demander
//! (`actions_autorisees`) : aucune action ne sort de ce que le manifeste a déclaré (`filtre`).
//!
//! Un plugin ne déclare NI sa place NI son importance (D7) : un ancien champ `importance_max` est un champ
//! inconnu, donc ignoré.

use std::collections::BTreeMap;

use schemars::JsonSchema;
use serde::Serialize;
use serde_json::{Map, Value};

use crate::abonnement::{Abonnement, lire_abonnement};
use crate::accesseurs::{self, chaine, entier, objet, tableau};
use crate::adresse;
use crate::choregraphie;
use crate::cible;
use crate::commande::{Commande, lire_commandes};
use crate::contrat::{Composant, Forme};
use crate::equivalences;
use crate::erreur::{CodeErreur, ErreurContrat, Resultat, VERSION_CONTRAT_MIN};
use crate::lecture_declaree::{LectureDeclaree, lire_lectures};
use crate::point::{Points, lire_points};
use crate::reglage::{Reglage, lire_reglages, substituer_pour_analyse};
use crate::secret::{Secret, lire_entetes, lire_secrets};
use crate::semver::VersionSemVer;
use crate::texte::{self, borne, extrait};

/// Un manifeste lu sur disque ne dépasse pas 64 Ko : il se lit à l'écran d'approbation.
pub const TAILLE_MAX: usize = 65_536;
/// Le seul jeton de substitution du manifeste : en tête d'un élément de `argv` ou d'un `chemin`, il désigne le
/// dossier du plugin (`{dossier}/bin/horloge`), pour qu'un plugin se déplace d'un Mac à l'autre sans réécrire
/// son manifeste. Le chemin RÉSOLU est absolu, c'est lui que l'on empreinte et que l'on lance.
pub const JETON_DOSSIER: &str = "{dossier}";
/// Relecture la plus courte (secondes).
pub const RELECTURE_MIN: i64 = 10;
/// Relecture la plus longue (secondes).
pub const RELECTURE_MAX: i64 = 86_400;
/// Relecture d'un manifeste qui n'en dit aucune (secondes).
pub const RELECTURE_PAR_DEFAUT: i64 = 300;
const MAX_ACTIONS_AUTORISEES: usize = 8;

/// Les programmes qu'un plugin ne peut pas être (premier élément de `argv`) : les shells, et les deux lanceurs
/// qui en refont un (`env sh -c …`, `sudo`).
const SHELLS_REFUSES: [&str; 10] = ["sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "fish", "env", "sudo"];

/// Le nom du module d'un plugin `wasm` : 64 caractères au plus.
pub const MODULE_MAX: usize = 64;

/// Les sites qu'un module `wasm` déclare : huit au plus.
pub const MAX_HOTES_WASM: usize = 8;

/// D'où vient la réponse.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum Transport {
    /// Lance `argv` (premier élément = chemin ABSOLU de l'exécutable). Jamais par un shell.
    Exec {
        /// Le programme, puis ses arguments (1 à 16 éléments).
        argv: Vec<String>,
    },
    /// GET sur une adresse http ou https (lue par le Dashboard seulement ; le SDK ne fait aucun accès réseau).
    Http {
        /// L'adresse.
        url: String,
        /// Les en-têtes de la requête (contrat v2, huit au plus) : nom → modèle de valeur. Le modèle peut citer un
        /// jeton (`Bearer {secret.jeton}`), que l'hôte remplit au moment de la requête, jamais ici.
        #[serde(skip_serializing_if = "BTreeMap::is_empty")]
        entetes: BTreeMap<String, String>,
    },
    /// Lit un fichier qu'un autre programme écrit.
    File {
        /// Le chemin absolu (ou `{dossier}/…`).
        chemin: String,
    },
    /// Un module WebAssembly du dossier du plugin, exécuté dans la boîte du Dashboard (contrat v2, PLAN V2 § 2.1). Il
    /// ne lit aucun fichier et ne lance aucun programme ; ses lectures passent par le Dashboard, qui ne joint que
    /// `hotes` et les sites que la personne a choisis (réglages de type adresse).
    Wasm {
        /// Le nom du fichier du module dans le dossier du plugin (`plugin.wasm`) : minuscules, chiffres, `.`, `_`,
        /// `-`, terminé par `.wasm`, jamais un chemin.
        module: String,
        /// Les sites que le module peut lire (`site` ou `site:port`, huit au plus), normalisés.
        hotes: Vec<String>,
        /// Les en-têtes que le module peut demander par leur NOM, comme ceux du transport http.
        #[serde(skip_serializing_if = "BTreeMap::is_empty")]
        entetes: BTreeMap<String, String>,
    },
}

impl Transport {
    /// Le nom du transport dans le contrat.
    #[must_use]
    pub const fn nom(&self) -> &'static str {
        match self {
            Transport::Exec { .. } => "exec",
            Transport::Http { .. } => "http",
            Transport::File { .. } => "file",
            Transport::Wasm { .. } => "wasm",
        }
    }
}

/// Une action déclarée dans `actions_autorisees`. Le manifeste fixe les schémas, les sites et les applications ;
/// la réponse ne fait que choisir parmi eux.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum ActionAutorisee {
    /// Une adresse : son schéma est dans `schemas`, son site dans `hotes` (`*.exemple.fr` couvre les
    /// sous-domaines, jamais le domaine lui-même).
    Url {
        /// Les schémas permis (`https`, `obsidian`…). Jamais `file`, `javascript`, `data`, `vbscript`, `blob`, `about`.
        schemas: Vec<String>,
        /// Les sites permis.
        hotes: Vec<String>,
    },
    /// L'ouverture d'une application, par identifiant de paquet.
    App {
        /// Les identifiants de paquet permis (`com.apple.Notes`).
        ids: Vec<String>,
    },
}

fn schema_par_defaut() -> i64 {
    VERSION_CONTRAT_MIN
}

fn relecture_par_defaut() -> i64 {
    RELECTURE_PAR_DEFAUT
}

/// Le manifeste lu : tous les défauts posés. Sérialisé, il donne l'arbre « normalisé » que comparent les
/// vecteurs d'or, et c'est aussi la forme du schéma JSON publié (`schema`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, JsonSchema)]
pub struct Manifeste {
    /// Version du contrat DÉCLARÉE par le plugin (1 ou 2, 1 par défaut) : la 2 ouvre les champs de la version 2.
    #[serde(default = "schema_par_defaut")]
    #[schemars(range(min = 1, max = 2))]
    pub schema: i64,
    /// Minuscules, chiffres et tirets, 40 au plus ; nomme aussi le dossier du plugin.
    #[schemars(length(min = 1, max = 40), regex(pattern = r"^[a-z0-9][a-z0-9-]*$"))]
    pub id: String,
    /// Le nom montré à la personne (40 caractères au plus).
    pub nom: String,
    /// Le même nom dans l'autre langue de la bibliothèque (français ou anglais), s'il s'y dit autrement. La bibliothèque ne
    /// montre que des noms écrits ici : ils sont couverts par l'empreinte du module. Contrat v2 : ignoré en schéma 1.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub nom_traduit: Option<String>,
    /// La version du plugin : du SemVer 2.0 strict (`0.1.0`, `1.2.3-beta.1+b5`), 64 caractères au plus. Ce n'est pas
    /// la version du contrat (`schema`) : elle dit ce que l'auteur a livré.
    #[schemars(
        length(min = 5, max = 64),
        regex(
            pattern = r"^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})(-(0|[1-9][0-9]{0,8}|[0-9]*[a-zA-Z-][0-9a-zA-Z-]*)(\.(0|[1-9][0-9]{0,8}|[0-9]*[a-zA-Z-][0-9a-zA-Z-]*))*)?(\+[0-9a-zA-Z-]+(\.[0-9a-zA-Z-]+)*)?$"
        )
    )]
    pub version: String,
    /// Ce que le plugin dessine.
    pub composant: Composant,
    /// Les formes qu'il sait remplir, la préférée d'abord (absentes : toutes celles du composant, la plus petite d'abord).
    /// Sa place est celle que la personne lui donne.
    #[serde(default)]
    #[schemars(length(min = 1), extend("default" = null))]
    pub formes: Vec<Forme>,
    /// D'où vient la réponse.
    pub transport: Transport,
    /// Secondes entre deux lectures (10 à 86 400, 300 par défaut).
    #[serde(rename = "relecture_s", default = "relecture_par_defaut")]
    #[schemars(range(min = 10, max = 86400))]
    pub relecture_secondes: i64,
    /// Ce que le plugin pourra demander d'ouvrir (huit au plus), et rien d'autre.
    #[serde(default)]
    #[schemars(length(max = 8))]
    pub actions_autorisees: Vec<ActionAutorisee>,
    /// Ce que la personne peut régler pour chaque exemplaire du plugin (douze au plus). Contrat v2 : un manifeste
    /// de schéma 1 qui écrirait ce champ le verrait ignoré.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[schemars(length(max = 12))]
    pub reglages: Vec<Reglage>,
    /// Les jetons que le plugin nomme (quatre au plus) : la valeur vit au trousseau, jamais ici, et ne part que vers
    /// les sites déclarés du jeton. Contrat v2 : un manifeste de schéma 1 qui écrirait ce champ le verrait ignoré.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[schemars(length(max = 4))]
    pub secrets: Vec<Secret>,
    /// Ce que le plugin peut faire faire au Dashboard, sur le toucher de la personne (huit au plus) : une requête
    /// `POST` ou `PUT` écrite d'avance, que la réponse ne fait que citer par son identifiant. Contrat v2 : un
    /// manifeste de schéma 1 qui écrirait ce champ le verrait ignoré.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[schemars(length(max = 8))]
    pub commandes: Vec<Commande>,
    /// Les lectures qu'un module `wasm` demande par leur identifiant (quatre au plus) : une requête `GET`, ou `POST` au
    /// corps FIXE, écrite d'avance. Contrat v2 : un manifeste de schéma 1 qui écrirait ce champ le verrait ignoré.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[schemars(length(max = 4))]
    pub lectures: Vec<LectureDeclaree>,
    /// Le temps réel (contrat v2, V1.7 bis) : un serveur que l'HÔTE écoute pour ce plugin, avec un jeton cité par son
    /// nom et qui ne part que vers un de ses sites. Absent : le plugin se relit à son rythme, comme avant. Un
    /// manifeste de schéma 1 qui écrirait ce champ le verrait ignoré.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub abonnement: Option<Abonnement>,
    /// Les points d'extension que le plugin remplit, lit ou commande (contrat v2, V2 §2.4 : `musique.source@1`).
    /// Couverts par l'approbation. Un manifeste de schéma 1 qui écrirait ce champ le verrait ignoré.
    #[serde(default, skip_serializing_if = "Points::est_vide")]
    pub points: Points,
    /// Les connecteurs dont le plugin a besoin (huit au plus) : des IDENTIFIANTS de comptes (`square`), jamais un
    /// secret. Le compte vit dans la bibliothèque de connecteurs du Dashboard, connecté et retiré à un seul endroit pour
    /// tous les plugins qui le citent. Facultatif. Un manifeste de schéma 1 qui écrirait ce champ le verrait ignoré.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    #[schemars(length(max = 8))]
    pub connecteurs: Vec<String>,
    /// La chorégraphie de la musique pour le widget du plugin (tâche #73) : `{ moment: effet }`, seulement `lecture`
    /// (`eveil`, `releve`, `aucun`) et `pause` (`assoupissement`, `figer`, `effacer`), retenue quand le plugin est la
    /// SOURCE de la musique. Un plugin ne dessine rien : il choisit un effet que le Dashboard sait jouer. Lecture
    /// tolérante : une entrée fausse est ignorée (sa raison est dans `choregraphie::lire`), jamais un refus du manifeste.
    /// Facultatif ; ignoré en schéma 1. Ici, les effets RETENUS.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub choregraphie: BTreeMap<String, String>,
}

impl Manifeste {
    /// Lit un `plugin.json`.
    ///
    /// # Errors
    /// Le premier refus du contrat, avec son code stable.
    pub fn depuis_json(octets: &[u8]) -> Resultat<Manifeste> {
        let o = accesseurs::racine(octets, TAILLE_MAX)?;
        Self::depuis_objet(&o)
    }

    /// Une adresse de ce manifeste cite-t-elle l'ORIGINE de ce réglage (`{reglage.cle.origine}`) ? Le protocole par défaut de
    /// ce réglage vaut alors aussi pour ses jetons : une autre adresse du même manifeste ne peut pas y revenir en clair.
    #[must_use]
    pub fn cite_l_origine(&self, cle: &str) -> bool {
        let gabarit = format!("{}{cle}{}}}", crate::reglage::PREFIXE_JETON, crate::reglage::SUFFIXE_ORIGINE);
        let transport = match &self.transport {
            Transport::Http { url, .. } => Some(url),
            _ => None,
        };
        self.commandes
            .iter()
            .map(|c| &c.url)
            .chain(self.lectures.iter().map(|l| &l.url))
            .chain(transport)
            .any(|u| u.starts_with(&gabarit))
    }

    /// Lit un manifeste déjà analysé (celui qu'une fiche du catalogue porte en objet).
    pub(crate) fn depuis_objet(o: &Map<String, Value>) -> Resultat<Manifeste> {
        // Un manifeste court ne dit pas sa version : c'est la première, celle qui n'ouvre aucun champ de la 2.
        let schema = accesseurs::verifier_schema(o, Some(VERSION_CONTRAT_MIN))?;
        let o = &equivalences::en_francais(o, equivalences::MANIFESTE)?;

        let Some(id) = chaine(o.get("id")) else {
            return Err(ErreurContrat::nouvelle(CodeErreur::IdManquant));
        };
        if !id_valide(id) {
            return Err(ErreurContrat::avec(CodeErreur::IdInvalide, extrait(id, 60)));
        }

        let nom = texte::assainir_ligne(chaine(o.get("nom")).unwrap_or(""), borne::NOM);
        if nom.is_empty() {
            return Err(ErreurContrat::nouvelle(CodeErreur::NomManquant));
        }
        let nom_traduit = match o.get("nom_traduit") {
            Some(v) if schema >= 2 => {
                let t = texte::assainir_ligne(chaine(Some(v)).unwrap_or(""), borne::NOM);
                if t.is_empty() {
                    return Err(ErreurContrat::avec(CodeErreur::NomManquant, "nom_traduit"));
                }
                Some(t)
            }
            _ => None,
        };
        let version = lire_version(o.get("version"))?;

        let Some(composant) = chaine(o.get("composant")).and_then(Composant::depuis_str) else {
            return Err(ErreurContrat {
                code: CodeErreur::ComposantInconnu,
                detail: chaine(o.get("composant")).map(|s| extrait(s, 40)),
            });
        };

        let formes = lire_formes(o.get("formes"), composant)?;
        // Contrat v2 : les réglages se lisent AVANT le transport, dont l'adresse peut les citer (`{reglage.cle}`).
        // Un manifeste de schéma 1 ne les ouvre pas : ses champs de la version 2 sont des champs inconnus.
        let reglages = if schema >= 2 { lire_reglages(o.get("reglages"))? } else { Vec::new() };
        // Les jetons aussi : un jeton peut désigner un réglage de type adresse, et un en-tête peut citer un jeton.
        let secrets = if schema >= 2 { lire_secrets(o.get("secrets"), &reglages)? } else { Vec::new() };
        let transport = lire_transport(o.get("transport"), schema, &reglages, &secrets)?;

        let mut relecture = RELECTURE_PAR_DEFAUT;
        if let Some(brute) = o.get("relecture_s") {
            let Some(n) = entier(Some(brute)) else {
                return Err(ErreurContrat::nouvelle(CodeErreur::RelectureIllisible));
            };
            if n < RELECTURE_MIN {
                return Err(ErreurContrat::avec(CodeErreur::RelectureTropCourte, n.to_string()));
            }
            if n > RELECTURE_MAX {
                return Err(ErreurContrat::avec(CodeErreur::RelectureTropLongue, n.to_string()));
            }
            relecture = n;
        }

        let actions = lire_actions_autorisees(o.get("actions_autorisees"))?;
        // Les commandes se lisent en dernier : elles citent des réglages et des jetons déjà jugés.
        let commandes = if schema >= 2 { lire_commandes(o.get("commandes"), &reglages, &secrets)? } else { Vec::new() };
        // Les lectures déclarées dépendent du transport (ses sites) et citent réglages et jetons.
        let lectures =
            if schema >= 2 { lire_lectures(o.get("lectures"), &transport, &reglages, &secrets)? } else { Vec::new() };
        // L'abonnement cite lui aussi un jeton et un réglage d'adresse : il se lit après eux.
        let abonnement = if schema >= 2 { lire_abonnement(o.get("abonnement"), &reglages, &secrets)? } else { None };
        // Les points en dernier : `lit` dépend du transport.
        let points = if schema >= 2 { lire_points(o.get("points"), &transport)? } else { Points::default() };
        let connecteurs = if schema >= 2 { lire_connecteurs(o.get("connecteurs"))? } else { Vec::new() };
        let choregraphie = if schema >= 2 {
            choregraphie::lire(o.get("choregraphie"), choregraphie::Source::Plugin)
                .effets
                .into_iter()
                .map(|(m, e)| (m.nom().to_owned(), e.nom().to_owned()))
                .collect()
        } else {
            BTreeMap::new()
        };
        Ok(Manifeste {
            schema,
            id: id.to_owned(),
            nom,
            nom_traduit,
            version,
            composant,
            formes,
            transport,
            relecture_secondes: relecture,
            actions_autorisees: actions,
            reglages,
            secrets,
            commandes,
            lectures,
            abonnement,
            points,
            connecteurs,
            choregraphie,
        })
    }

    /// L'arbre JSON canonique du manifeste lu, défauts posés : ce que les vecteurs d'or comparent.
    #[must_use]
    pub fn normalise(&self) -> Value {
        // Un type fait de chaînes, d'entiers et de listes : la sérialisation ne peut pas échouer.
        serde_json::to_value(self).unwrap_or(Value::Null)
    }

    /// Le transport tel qu'on le lance ou le lit : tous les `{dossier}` remplacés. Seul usage du jeton.
    #[must_use]
    pub fn transport_resolu(&self, dossier: &str) -> Transport {
        match &self.transport {
            Transport::Exec { argv } => Transport::Exec { argv: argv.iter().map(|a| resoudre(a, dossier)).collect() },
            Transport::Http { url, entetes } => Transport::Http { url: url.clone(), entetes: entetes.clone() },
            Transport::File { chemin } => Transport::File { chemin: resoudre(chemin, dossier) },
            // Le module est un NOM de fichier du dossier, jamais un chemin : rien à résoudre (`chemin_module`).
            Transport::Wasm { .. } => self.transport.clone(),
        }
    }

    /// Le chemin du module d'un plugin `wasm` dans son dossier ; `None` pour les autres transports.
    #[must_use]
    pub fn chemin_module(&self, dossier: &str) -> Option<String> {
        let Transport::Wasm { module, .. } = &self.transport else { return None };
        Some(format!("{}/{module}", dossier.strip_suffix('/').unwrap_or(dossier)))
    }
}

/// Remplace le jeton `{dossier}` (en tête d'un élément) par le chemin du dossier du plugin.
#[must_use]
pub fn resoudre(element: &str, dossier: &str) -> String {
    let Some(reste) = element.strip_prefix(JETON_DOSSIER).filter(|r| r.starts_with('/')) else {
        return element.to_owned();
    };
    let base = dossier.strip_suffix('/').unwrap_or(dossier);
    format!("{base}{reste}")
}

/// Minuscules, chiffres et tirets, 1 à 40 caractères, commence par une lettre ou un chiffre. L'identifiant nomme
/// aussi le dossier du plugin : rien qui sorte du dossier ne passe.
#[must_use]
pub fn id_valide(id: &str) -> bool {
    let n = id.chars().count();
    if !(1..=40).contains(&n) {
        return false;
    }
    let mut it = id.chars();
    let Some(premier) = it.next() else { return false };
    let alnum = |c: char| c.is_ascii_lowercase() || c.is_ascii_digit();
    alnum(premier) && it.all(|c| alnum(c) || c == '-')
}

/// La version de l'UNITÉ (jamais celle du contrat) : absente ou vide → `version_manquante` ; tout autre texte qui
/// n'est pas du SemVer 2.0 strict, ou une valeur qui n'est pas un texte → `version_invalide`, dont le détail dit LA
/// version lue et la correction. Jamais tronquée ni assainie : ce qui est approuvé et noté est ce que le plugin a écrit.
fn lire_version(brut: Option<&Value>) -> Resultat<String> {
    let Some(valeur) = brut else {
        return Err(ErreurContrat::nouvelle(CodeErreur::VersionManquante));
    };
    let Value::String(version) = valeur else {
        return Err(ErreurContrat::avec(
            CodeErreur::VersionInvalide,
            "la version s'écrit entre guillemets, comme \"0.1.0\"",
        ));
    };
    if version.is_empty() {
        return Err(ErreurContrat::nouvelle(CodeErreur::VersionManquante));
    }
    match VersionSemVer::lire(version) {
        Ok(_) => Ok(version.clone()),
        Err(raison) => Err(ErreurContrat::avec(
            CodeErreur::VersionInvalide,
            format!("« {} » : {}", extrait(version, 40), raison.phrase()),
        )),
    }
}

/// Absentes : toutes celles du composant, la plus petite d'abord. Une liste vide, elle, reste une erreur de l'auteur.
fn lire_formes(brut: Option<&Value>, composant: Composant) -> Resultat<Vec<Forme>> {
    if brut.is_none() {
        return Ok(composant.formes_supportees().to_vec());
    }
    let Some(bruts) = tableau(brut).filter(|t| !t.is_empty()) else {
        return Err(ErreurContrat::nouvelle(CodeErreur::FormesManquantes));
    };
    let mut formes: Vec<Forme> = Vec::new();
    for brute in bruts {
        let Some(forme) = chaine(Some(brute)).and_then(Forme::depuis_str) else {
            return Err(ErreurContrat {
                code: CodeErreur::FormeInconnue,
                detail: chaine(Some(brute)).map(|s| extrait(s, 40)),
            });
        };
        if !composant.formes_supportees().contains(&forme) {
            return Err(ErreurContrat::avec(
                CodeErreur::FormeHorsComposant,
                format!("{} / {}", composant.as_str(), forme.as_str()),
            ));
        }
        if !formes.contains(&forme) {
            formes.push(forme);
        }
    }
    Ok(formes)
}

fn lire_transport(brut: Option<&Value>, schema: i64, reglages: &[Reglage], secrets: &[Secret]) -> Resultat<Transport> {
    let Some(t) = objet(brut) else {
        return Err(ErreurContrat::nouvelle(CodeErreur::TransportManquant));
    };
    let Some(type_) = chaine(t.get("type")) else {
        return Err(ErreurContrat::nouvelle(CodeErreur::TransportInconnu));
    };
    // Des en-têtes sur un programme ou un fichier ne partiraient nulle part : mieux vaut le dire que les ignorer, car
    // l'auteur croirait son jeton envoyé. Un module wasm les DEMANDE par leur nom à chaque lecture.
    if schema >= 2 && type_ != "http" && type_ != "wasm" && t.contains_key("entetes") {
        return Err(ErreurContrat::avec(
            CodeErreur::EnteteInvalide,
            "« entetes » n'a de sens qu'avec les transports http et wasm",
        ));
    }
    match type_ {
        "exec" => {
            let Some(liste) = tableau(t.get("argv")).filter(|l| (1..=16).contains(&l.len())) else {
                return Err(ErreurContrat::nouvelle(CodeErreur::ArgvInvalide));
            };
            let mut argv: Vec<String> = Vec::with_capacity(liste.len());
            for element in liste {
                let Some(s) = chaine(Some(element)).filter(|s| s.chars().count() <= 1024 && !s.contains('\0')) else {
                    return Err(ErreurContrat::nouvelle(CodeErreur::ArgvInvalide));
                };
                argv.push(s.to_owned());
            }
            let Some(programme) = argv.first() else {
                return Err(ErreurContrat::nouvelle(CodeErreur::ArgvInvalide));
            };
            if !chemin_absolu_sain(programme, true) {
                return Err(ErreurContrat::avec(CodeErreur::ArgvRelatif, extrait(programme, 80)));
            }
            let base = programme.split('/').rfind(|s| !s.is_empty()).unwrap_or("");
            if SHELLS_REFUSES.contains(&base) {
                return Err(ErreurContrat::avec(CodeErreur::ShellRefuse, base));
            }
            Ok(Transport::Exec { argv })
        }
        "http" => {
            let Some(url) = chaine(t.get("url")).filter(|u| u.chars().count() <= borne::URL) else {
                return Err(ErreurContrat::nouvelle(CodeErreur::UrlInvalide));
            };
            // Schéma 2 : l'adresse peut porter des gabarits `{reglage.cle}` ; l'analyseur strict juge sa forme sur
            // une copie où chacun est remplacé par un substitut valide. Schéma 1 : l'adresse se lit telle quelle.
            let analysable = if schema >= 2 { substituer_pour_analyse(url, reglages)? } else { url.to_owned() };
            let Some(a) = adresse::analyser(&analysable) else {
                return Err(ErreurContrat::avec(CodeErreur::UrlInvalide, extrait(url, 80)));
            };
            if cible::contient_une_remontee(&analysable) {
                return Err(ErreurContrat::avec(CodeErreur::UrlInvalide, format!("« .. » : {}", extrait(url, 80))));
            }
            if a.schema != "http" && a.schema != "https" {
                return Err(ErreurContrat::avec(CodeErreur::UrlSchemaRefuse, a.schema));
            }
            // Schéma 2 : les en-têtes de la requête, qui peuvent citer un jeton. Schéma 1 : champ inconnu, ignoré.
            let entetes =
                if schema >= 2 { lire_entetes(t.get("entetes"), reglages, secrets)? } else { BTreeMap::new() };
            Ok(Transport::Http { url: url.to_owned(), entetes })
        }
        "file" => {
            let Some(chemin) = chaine(t.get("chemin")).filter(|c| chemin_absolu_sain(c, true)) else {
                return Err(ErreurContrat {
                    code: CodeErreur::CheminInvalide,
                    detail: chaine(t.get("chemin")).map(|s| extrait(s, 80)),
                });
            };
            Ok(Transport::File { chemin: chemin.to_owned() })
        }
        "wasm" => {
            // La boîte n'existe que dans le contrat v2 : un manifeste de schéma 1 ne la connaît pas.
            if schema < 2 {
                return Err(ErreurContrat::avec(CodeErreur::TransportInconnu, "wasm demande « schema »: 2"));
            }
            let Some(module) = chaine(t.get("module")).filter(|m| module_valide(m)) else {
                return Err(ErreurContrat {
                    code: CodeErreur::ModuleInvalide,
                    detail: chaine(t.get("module")).map(|s| extrait(s, 60)),
                });
            };
            let hotes = lire_hotes_wasm(t.get("hotes"))?;
            let entetes = lire_entetes(t.get("entetes"), reglages, secrets)?;
            Ok(Transport::Wasm { module: module.to_owned(), hotes, entetes })
        }
        autre => Err(ErreurContrat::avec(CodeErreur::TransportInconnu, extrait(autre, 40))),
    }
}

/// Le nom du module dans le dossier du plugin : 6 à 64 caractères parmi `a-z 0-9 . _ -`, sans point initial, terminé
/// par `.wasm`. Jamais un chemin (aucun `/`) : le module ne peut désigner que SON fichier du dossier, et le même nom se
/// lit pareil sur un disque qui ignore la casse.
fn module_valide(m: &str) -> bool {
    (6..=MODULE_MAX).contains(&m.len())
        && !m.starts_with('.')
        && m.ends_with(".wasm")
        && m.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'.' | b'_' | b'-'))
}

/// Les sites qu'un module peut lire : absent = aucun (un module qui calcule sans lire, ou qui ne lit que le site choisi
/// par la personne) ; sinon une liste de `site` ou `site:port` (huit au plus), même analyse que les sites d'un jeton,
/// sans aucun blanc rogné. Normalisés (minuscules) et dédoublonnés, dans l'ordre écrit.
fn lire_hotes_wasm(brut: Option<&Value>) -> Resultat<Vec<String>> {
    let Some(brut) = brut else { return Ok(Vec::new()) };
    let Some(liste) = tableau(Some(brut)) else {
        return Err(ErreurContrat::avec(CodeErreur::HoteInvalide, "« hotes » est une liste"));
    };
    if liste.len() > MAX_HOTES_WASM {
        return Err(ErreurContrat::avec(CodeErreur::HoteInvalide, format!("{MAX_HOTES_WASM} sites au plus")));
    }
    let mut hotes: Vec<String> = Vec::with_capacity(liste.len());
    for h in liste {
        let Some((site, port)) = chaine(Some(h)).and_then(adresse::normaliser_site) else {
            return Err(ErreurContrat::avec(
                CodeErreur::HoteInvalide,
                format!("« {} »", chaine(Some(h)).map(|c| extrait(c, 60)).unwrap_or_default()),
            ));
        };
        let ecriture = port.map_or_else(|| site.clone(), |p| format!("{site}:{p}"));
        if !hotes.contains(&ecriture) {
            hotes.push(ecriture);
        }
    }
    Ok(hotes)
}

/// Absolu, sans NUL, sans segment « .. », sans longueur démesurée. Avec `jeton_autorise`, `{dossier}/…` compte
/// pour absolu (le jeton est remplacé par un dossier absolu avant tout usage).
#[must_use]
pub fn chemin_absolu_sain(brut: &str, jeton_autorise: bool) -> bool {
    let chemin = match brut.strip_prefix(JETON_DOSSIER) {
        Some(reste) if jeton_autorise && reste.starts_with('/') => format!("/_{reste}"),
        _ => brut.to_owned(),
    };
    if !chemin.starts_with('/') || chemin.chars().count() > 1024 || chemin.contains('\0') {
        return false;
    }
    // Le jeton n'a de sens qu'en tête : ailleurs il serait un dossier littéral nommé « {dossier} », que personne
    // ne veut et que la lecture du manifeste ne doit pas laisser passer pour une substitution.
    if chemin.contains(JETON_DOSSIER) {
        return false;
    }
    !chemin.split('/').any(|segment| segment == "..")
}

/// Huit connecteurs au plus : au-delà, l'écran d'approbation ne se lirait plus.
const MAX_CONNECTEURS: usize = 8;

/// Le champ `connecteurs` : absent = aucun ; sinon une liste d'identifiants (même grammaire que celui d'un plugin), sans
/// doublon. Un identifiant que le Dashboard ne connaît pas reste valable au contrat : c'est l'hôte qui le dit.
fn lire_connecteurs(brut: Option<&Value>) -> Resultat<Vec<String>> {
    let Some(brut) = brut else { return Ok(Vec::new()) };
    let Some(liste) = tableau(Some(brut)) else {
        return Err(ErreurContrat::avec(CodeErreur::ConnecteurInvalide, "« connecteurs » est une liste"));
    };
    if liste.len() > MAX_CONNECTEURS {
        return Err(ErreurContrat::avec(CodeErreur::ConnecteurInvalide, format!("{} connecteurs", liste.len())));
    }
    let mut ids: Vec<String> = Vec::with_capacity(liste.len());
    for element in liste {
        let Some(id) = chaine(Some(element)).filter(|s| id_valide(s)) else {
            return Err(ErreurContrat {
                code: CodeErreur::ConnecteurInvalide,
                detail: chaine(Some(element)).map(|s| extrait(s, 60)),
            });
        };
        if ids.iter().any(|deja| deja == id) {
            return Err(ErreurContrat::avec(CodeErreur::ConnecteurInvalide, format!("« {id} » en double")));
        }
        ids.push(id.to_owned());
    }
    Ok(ids)
}

fn lire_actions_autorisees(brut: Option<&Value>) -> Resultat<Vec<ActionAutorisee>> {
    let Some(brut) = brut else { return Ok(Vec::new()) };
    let Some(liste) = tableau(Some(brut)) else {
        return Err(ErreurContrat::nouvelle(CodeErreur::ActionInvalide));
    };
    if liste.len() > MAX_ACTIONS_AUTORISEES {
        return Err(ErreurContrat::avec(CodeErreur::ActionsTropNombreuses, liste.len().to_string()));
    }
    let mut actions = Vec::with_capacity(liste.len());
    for element in liste {
        let (Some(a), Some(type_)) = (objet(Some(element)), chaine(objet(Some(element)).and_then(|a| a.get("type"))))
        else {
            return Err(ErreurContrat::nouvelle(CodeErreur::ActionInvalide));
        };
        actions.push(match type_ {
            "url" => lire_action_url(a)?,
            "app" => lire_action_app(a)?,
            autre => return Err(ErreurContrat::avec(CodeErreur::ActionTypeInconnu, extrait(autre, 40))),
        });
    }
    Ok(actions)
}

fn lire_action_url(a: &Map<String, Value>) -> Resultat<ActionAutorisee> {
    let Some(schemas_bruts) = tableau(a.get("schemas")).filter(|s| !s.is_empty()) else {
        return Err(ErreurContrat::avec(CodeErreur::ActionInvalide, "schemas"));
    };
    let mut schemas: Vec<String> = Vec::new();
    for s in schemas_bruts {
        let Some(nom) = chaine(Some(s)).map(adresse::minuscules_ascii).filter(|n| adresse::schema_valide(n)) else {
            return Err(ErreurContrat::avec(CodeErreur::ActionInvalide, "schemas"));
        };
        if adresse::SCHEMAS_INTERDITS.contains(&nom.as_str()) {
            return Err(ErreurContrat::avec(CodeErreur::SchemaActionInterdit, nom));
        }
        if !schemas.contains(&nom) {
            schemas.push(nom);
        }
    }
    let mut hotes: Vec<String> = Vec::new();
    if let Some(bruts) = a.get("hotes") {
        let Some(liste) = tableau(Some(bruts)) else {
            return Err(ErreurContrat::nouvelle(CodeErreur::HoteInvalide));
        };
        for h in liste {
            let Some(nom) = chaine(Some(h)).map(adresse::minuscules_ascii).filter(|n| adresse::motif_hote_valide(n))
            else {
                return Err(ErreurContrat {
                    code: CodeErreur::HoteInvalide,
                    detail: chaine(Some(h)).map(|s| extrait(s, 60)),
                });
            };
            if !hotes.contains(&nom) {
                hotes.push(nom);
            }
        }
    }
    if hotes.is_empty() {
        return Err(ErreurContrat::nouvelle(CodeErreur::HotesManquants));
    }
    Ok(ActionAutorisee::Url { schemas, hotes })
}

fn lire_action_app(a: &Map<String, Value>) -> Resultat<ActionAutorisee> {
    let Some(ids_bruts) = tableau(a.get("ids")).filter(|s| !s.is_empty()) else {
        return Err(ErreurContrat::nouvelle(CodeErreur::AppIdInvalide));
    };
    let mut ids: Vec<String> = Vec::new();
    for i in ids_bruts {
        let Some(id) = chaine(Some(i)).filter(|s| adresse::identifiant_application_valide(s)) else {
            return Err(ErreurContrat {
                code: CodeErreur::AppIdInvalide,
                detail: chaine(Some(i)).map(|s| extrait(s, 60)),
            });
        };
        if !ids.iter().any(|d| d == id) {
            ids.push(id.to_owned());
        }
    }
    Ok(ActionAutorisee::App { ids })
}
