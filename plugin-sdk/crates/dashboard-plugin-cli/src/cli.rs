//! Les commandes (`init`, `validate`, `build`, `run`, `render`, `install`, `mcp`, et les vérificateurs de thèmes, de gabarits
//! et du catalogue). Chaque option a son nom français et son nom anglais. `executer`
//! prend ses arguments et ses deux sorties : tout se joue dans les tests sans lancer de processus (sauf `build`, qui
//! lance cargo). Codes de sortie : 0 tout va bien ; 1 le plugin est refusé (manifeste, réponse, lancement, fraîcheur,
//! action) ; 2 la commande est mal appelée, ou un fichier, ou le Dashboard, ne répond pas.

use std::ffi::OsString;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use clap::{Args, CommandFactory, FromArgMatches, Parser, Subcommand};
use dashboard_plugin::{Composant, Forme};

use dashboard_plugin::catalogue::Index;
use dashboard_plugin::manifeste::{Transport, id_valide};
use dashboard_plugin::publication::Textes;
use dashboard_plugin::semver::VersionSemVer;

use crate::bibliotheque::accords::{Accords, Decide, Numeros};
use crate::bibliotheque::modules::{self, Modules};
use crate::bibliotheque::servi::{self, Attendu, Envoi, Signe};
use crate::bibliotheque::voulu::{self, DemandeRetrait};
use crate::bibliotheque::{self, accord, constat, releve};
use crate::boite::{self, BilanBoite, DemandeBoite};
use crate::chemins::{self, Plugin};
use crate::construire::{self, DemandeConstruction};
use crate::erreur::{ErreurCli, Resultat};
use crate::fuseau::ZoneDemandee;
use crate::init::{self, DemandeInit, Modele};
use crate::langue::{self, programme};
use crate::render::{self, DemandeRendu, Temporaire, Theme};
use crate::robot::commit::Sortie;
use crate::robot::demande::{self, Demande};
use crate::robot::reponse::{self, Issue};
use crate::robot::{self, Etiquettes, Verdict, depot, failles};
use crate::catalogue::Telechargeur as _;
use crate::{aide, catalogue, dit, installer, lecture, mcp, rapport, run};
use std::io::Read;

/// Les plugins du Dashboard : créer, vérifier, lancer, voir.
#[derive(Debug, Parser)]
#[command(name = "dashboard-plugin", version, about, propagate_version = true)]
pub struct Cli {
    /// La langue des messages (fr ou en) ; par défaut celle du système.
    #[arg(long, global = true, value_name = "fr|en", value_parser = ["fr", "en"])]
    pub lang: Option<String>,
    /// Ce qu'on fait.
    #[command(subcommand)]
    pub commande: Commande,
}

/// Les commandes.
#[derive(Debug, Subcommand)]
pub enum Commande {
    /// Crée un plugin qui marche, avec des données fictives.
    Init(ArgsInit),
    /// Vérifie le manifeste, et une réponse si on en donne une : le contrat de l'app, mot pour mot.
    Validate(ArgsValidate),
    /// Construit le module d'un plugin wasm (cargo, composant, jugement par la boîte) et dit son empreinte.
    Build(ArgsBuild),
    /// Lance le plugin comme le Dashboard le lance (un module wasm : dans la même boîte), et dit ce que l'app en
    /// comprendrait.
    Run(ArgsRun),
    /// Dessine la carte du plugin avec le moteur de dessin du mur (il faut le Dashboard installé).
    Render(ArgsRender),
    /// Vérifie le plugin puis le copie dans le dossier des plugins de Muro. La personne l'approuve ensuite dans l'app.
    Install(ArgsInstall),
    /// Serveur MCP sur l'entrée et la sortie standard, pour un agent.
    Mcp,
    /// Les thèmes du mur : vérifier un fichier (couleurs, polices embarquées, contraste).
    Theme(ArgsTheme),
    /// Les gabarits de musique du mur : vérifier un fichier (blocs, grille, réglages, superpositions, titre).
    Gabarit(ArgsGabarit),
    /// Le catalogue public : vérifier une fiche, produire l'index, le signer.
    Catalogue(ArgsCatalogue),
}

/// `catalogue`.
#[derive(Debug, Args)]
pub struct ArgsCatalogue {
    /// Ce qu'on fait du catalogue.
    #[command(subcommand)]
    pub action: ActionCatalogue,
}

/// Les gestes sur le catalogue.
#[derive(Debug, Subcommand)]
pub enum ActionCatalogue {
    /// Le dossier d'un plugin : relit sa présentation avant de le proposer. Une fiche : télécharge son module, compare son
    /// empreinte, valide son manifeste, le juge dans la boîte et dit le diff des capacités. Refuse une archive.
    Verifier(ArgsCatalogueVerifier),
    /// Vérifie toutes les fiches d'un dossier et les retraits, puis écrit `index.json`.
    Indexer(ArgsCatalogueIndexer),
    /// Signe un `index.json` (ed25519, signature détachée en base64). La clé vient d'un fichier ou de l'entrée standard.
    Signer(ArgsCatalogueSigner),
    /// Robot : lit le corps d'une demande et rend le dépôt et la version, ou refuse. Rien n'est lancé ni téléchargé.
    Demande(ArgsCatalogueDemande),
    /// Robot : juge un dépôt récupéré avant toute construction. Rien n'est lancé ni téléchargé.
    Depot(ArgsCatalogueDepot),
    /// Robot : tire du document de cargo-audit la liste des failles connues. Sans liste, c'est une panne, jamais « aucune faille ».
    Failles(ArgsCatalogueFailles),
    /// Robot : compare les deux constructions et rend la réponse, en Markdown.
    Reponse(ArgsCatalogueReponse),
    /// Bibliothèque : lit la dernière réponse du robot sur une demande, et dit quoi aller prendre.
    Constat(ArgsCatalogueConstat),
    /// Bibliothèque : rejuge les deux modules et le code au commit figé, sans rien lancer, et écrit la fiche de lecture.
    Relever(ArgsCatalogueRelever),
    /// Bibliothèque : accepte un relevé, par son empreinte, garde l'accord et écrit sa fiche dans le dépôt public.
    Accepter(ArgsCatalogueAccepter),
    /// Bibliothèque : oublie l'accord d'une fiche écrite et jamais publiée.
    Jeter(ArgsCatalogueJeter),
    /// Bibliothèque : l'index suivant, si le dépôt public ne porte que ce qui a été accepté ici.
    Composer(ArgsCatalogueComposer),
    /// Bibliothèque : l'index voulu, moins un plugin ou une version. Ni le site ni la forge ne sont consultés.
    Retirer(ArgsCatalogueRetirer),
    /// Bibliothèque : recopie les retraits voulus dans le dépôt public.
    Deposer(ArgsCatalogueDeposer),
    /// Bibliothèque : l'index voulu, avec une date neuve.
    Rafraichir(ArgsCatalogueRafraichir),
    /// Bibliothèque : signe la suite de l'index voulu, et l'écrit sur ce disque avant tout envoi. La clé vient de l'entrée standard.
    Vouloir(ArgsCatalogueVouloir),
    /// Bibliothèque : écrit l'index voulu ou un module dans l'espace du site. Le jeton vient de l'entrée standard.
    Envoyer(ArgsCatalogueEnvoyer),
    /// Bibliothèque : compare ce que le site sert à ce qu'on lui a envoyé. Codes : 0 pareil, 4 autre chose, 5 l'index voulu
    /// d'ici est vieux, 3 il ne répond pas.
    Comparer(ArgsCatalogueComparer),
    /// Bibliothèque : lit ce que le site sert, comme l'app, et le juge.
    Servi(ArgsCatalogueServi),
    /// Bibliothèque : l'index voulu perdu, montre celui que le site sert, et n'en repart que si on en recopie l'empreinte.
    Reprendre(ArgsCatalogueReprendre),
}

/// L'index décidé ici.
#[derive(Debug, Args)]
pub struct ArgsVoulu {
    /// Le fichier de l'index voulu, sa signature en tête.
    #[arg(long, value_name = "FICHIER")]
    pub voulu: PathBuf,
    /// La clé publique que l'app embarque.
    #[arg(long, value_name = "BASE64")]
    pub cle_publique: String,
}

/// La copie confirmée.
#[derive(Debug, Args)]
pub struct ArgsConfirme {
    /// Le dernier index que le site a servi après un envoi ; un fichier absent ne dit rien.
    #[arg(long, value_name = "FICHIER")]
    pub confirme: PathBuf,
}

/// L'index décidé ici, ou aucun encore.
#[derive(Debug, Args)]
pub struct ArgsVouluOuRien {
    #[command(flatten)]
    #[allow(missing_docs)]
    pub voulu: ArgsVoulu,
    /// Rien n'a encore jamais été publié.
    #[arg(long)]
    pub premier_index: bool,
}

/// Les serveurs à qui demander l'heure.
#[derive(Debug, Args)]
pub struct ArgsHeure {
    /// Le site.
    #[arg(long, value_name = "ADRESSE")]
    pub site: String,
    /// La forge, si le site ne répond pas.
    #[arg(long, value_name = "ADRESSE")]
    pub forge: String,
}

/// `catalogue constat`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueConstat {
    /// La demande, telle que GitHub la rend.
    #[arg(long, value_name = "FICHIER")]
    pub demande: PathBuf,
    /// Tous ses commentaires, ou leurs pages.
    #[arg(long, value_name = "FICHIER")]
    pub commentaires: PathBuf,
}

/// `catalogue relever`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueRelever {
    /// Ce que `catalogue constat` a rendu.
    #[arg(long, value_name = "FICHIER")]
    pub constat: PathBuf,
    /// Le module de chaque construction, deux fois.
    #[arg(long = "module", value_name = "FICHIER", num_args = 1, required = true)]
    pub modules: Vec<PathBuf>,
    /// Le code au commit figé.
    #[arg(long, value_name = "DOSSIER")]
    pub code: PathBuf,
    /// La sortie de `git ls-tree -r -z <commit>`.
    #[arg(long, value_name = "FICHIER")]
    pub arbre: PathBuf,
    /// La sortie de `git hash-object --no-filters --stdin-paths` pour ces fichiers.
    #[arg(long, value_name = "FICHIER")]
    pub empreintes: PathBuf,
    /// La sortie de `git ls-remote --tags` pour le dépôt de Muro.
    #[arg(long, value_name = "FICHIER")]
    pub kit: PathBuf,
    /// Le `Cargo.lock` de notre kit : les dépendances qu'on connaît déjà.
    #[arg(long, value_name = "FICHIER")]
    pub verrou_du_kit: PathBuf,
    /// La fiche du dépôt de l'auteur, telle que GitHub la rend (`repos/<compte>/<dépôt>`) : ses numéros.
    #[arg(long, value_name = "FICHIER")]
    pub fiche_du_depot: PathBuf,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub index: ArgsVouluOuRien,
    /// Le dossier des accords.
    #[arg(long, value_name = "DOSSIER")]
    pub accords: PathBuf,
    /// Le site qui servira le module.
    #[arg(long, value_name = "ADRESSE")]
    pub site: String,
    /// Le dossier des relevés.
    #[arg(long, value_name = "DOSSIER")]
    pub releves: PathBuf,
}

/// `catalogue accepter`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueAccepter {
    /// Le plugin.
    pub id: String,
    /// Sa version. Un autre nom pour clap, qui garde « version » pour `--version`.
    #[arg(id = "version_du_plugin", value_name = "VERSION")]
    pub version: String,
    /// L'empreinte du relevé, recopiée du bas de la fiche de lecture.
    pub empreinte: String,
    /// Une personne a lu cette version.
    #[arg(long)]
    pub lu: bool,
    /// Une personne a lu l'accord du propriétaire du dépôt dans la demande.
    #[arg(long)]
    pub proprietaire_vu: bool,
    /// Une personne a regardé chaque dépendance inconnue du kit.
    #[arg(long)]
    pub dependances_vues: bool,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub index: ArgsVouluOuRien,
    /// Le dossier des relevés.
    #[arg(long, value_name = "DOSSIER")]
    pub releves: PathBuf,
    /// Le dossier des accords.
    #[arg(long, value_name = "DOSSIER")]
    pub accords: PathBuf,
    /// La copie du dépôt public, où écrire la fiche. Sans elle, l'accord est jugé et rien n'est écrit.
    #[arg(long, value_name = "DOSSIER")]
    pub depot: Option<PathBuf>,
}

/// `catalogue jeter`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueJeter {
    /// Le plugin.
    pub id: String,
    /// La copie du dépôt public.
    #[arg(long, value_name = "DOSSIER")]
    pub depot: PathBuf,
    /// Le dossier des accords.
    #[arg(long, value_name = "DOSSIER")]
    pub accords: PathBuf,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub index: ArgsVouluOuRien,
}

/// `catalogue composer`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueComposer {
    /// La copie du dépôt public.
    #[arg(long, value_name = "DOSSIER")]
    pub depot: PathBuf,
    /// Le dossier des accords.
    #[arg(long, value_name = "DOSSIER")]
    pub accords: PathBuf,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub index: ArgsVouluOuRien,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub heure: ArgsHeure,
    /// Lève exprès le retrait d'UNE version (répétable) ; `<id>@toutes` pour un retrait de toutes les versions.
    #[arg(long, value_name = "ID@VERSION")]
    pub lever: Vec<String>,
    /// Combien de secondes attendre que chaque module cité soit servi.
    #[arg(long, default_value_t = 0, value_name = "SECONDES")]
    pub attente: u64,
    /// L'index à écrire. Il reste à signer (`catalogue vouloir`).
    #[arg(long, value_name = "FICHIER")]
    pub sortie: PathBuf,
}

/// `catalogue retirer`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueRetirer {
    /// Le plugin.
    pub id: String,
    /// La version ; sans elle, toutes, passées et à venir.
    #[arg(id = "version_du_plugin", value_name = "VERSION")]
    pub version: Option<String>,
    /// La raison, en français : l'app la montre.
    #[arg(long, value_name = "TEXTE")]
    pub fr: String,
    /// La raison, en anglais.
    #[arg(long, value_name = "TEXTE")]
    pub en: String,
    /// Retirer même si l'empreinte du module est introuvable : le même fichier, sous un autre nom, continuerait de tourner.
    #[arg(long)]
    pub sans_empreinte: bool,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub confirme: ArgsConfirme,
    /// Le dossier des accords.
    #[arg(long, value_name = "DOSSIER")]
    pub accords: PathBuf,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub index: ArgsVoulu,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub heure: ArgsHeure,
    /// L'index à écrire. Il reste à signer (`catalogue vouloir`).
    #[arg(long, value_name = "FICHIER")]
    pub sortie: PathBuf,
}

/// `catalogue deposer`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueDeposer {
    /// Le plugin retiré : sa fiche s'en va si sa version est visée. Les autres ne sont pas regardées.
    pub id: String,
    /// La copie du dépôt public.
    #[arg(long, value_name = "DOSSIER")]
    pub depot: PathBuf,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub index: ArgsVoulu,
}

/// `catalogue vouloir`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueVouloir {
    /// L'index à signer.
    pub neuf: PathBuf,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub index: ArgsVouluOuRien,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub confirme: ArgsConfirme,
    /// Le dossier des accords : ceux que cet index utilise sont notés.
    #[arg(long, value_name = "DOSSIER")]
    pub accords: PathBuf,
    /// Un retrait : l'index voulu peut manquer ou être vieux, l'index neuf suit alors toutes les copies d'ici.
    #[arg(long, conflicts_with_all = ["premier_index", "lever"])]
    pub urgent: bool,
    /// Les retraits levés exprès, les mêmes que pour `composer`.
    #[arg(long, value_name = "ID@VERSION")]
    pub lever: Vec<String>,
}

/// `catalogue comparer`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueComparer {
    #[command(flatten)]
    #[allow(missing_docs)]
    pub index: ArgsVoulu,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub confirme: ArgsConfirme,
    /// Le site.
    #[arg(long, value_name = "ADRESSE")]
    pub site: String,
    /// Combien de secondes recommencer.
    #[arg(long, default_value_t = 0, value_name = "SECONDES")]
    pub attente: u64,
}

/// `catalogue reprendre`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueReprendre {
    /// L'empreinte que cette même commande montre. Sans elle, rien n'est écrit.
    pub empreinte: Option<String>,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub index: ArgsVoulu,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub confirme: ArgsConfirme,
    /// Le site.
    #[arg(long, value_name = "ADRESSE")]
    pub site: String,
    /// La copie du dépôt public, pour nommer les retraits qu'elle porte et que le site ne sert pas.
    #[arg(long, value_name = "DOSSIER")]
    pub depot: Option<PathBuf>,
}

/// `catalogue envoyer`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueEnvoyer {
    /// L'index voulu, ou un module `.wasm`. Le nom sous lequel il se range vient de son contenu.
    pub fichier: PathBuf,
    /// C'est un module, pas l'index.
    #[arg(long, conflicts_with = "cle_publique")]
    pub module: bool,
    /// La clé publique que l'app embarque : un index mal signé ne part pas.
    #[arg(long, value_name = "BASE64", required_unless_present = "module")]
    pub cle_publique: Option<String>,
    /// L'adresse de l'espace chez l'hébergeur.
    #[arg(long, value_name = "ADRESSE")]
    pub espace: String,
}

/// `catalogue servi`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueServi {
    /// Le site.
    #[arg(long, value_name = "ADRESSE")]
    pub site: String,
    /// La clé publique que l'app embarque.
    #[arg(long, value_name = "BASE64")]
    pub cle_publique: String,
    /// Exactement cette valeur : ce qui vient d'être envoyé.
    #[arg(long, value_name = "FICHIER")]
    pub attendu: Option<PathBuf>,
    /// Se souvient du dernier index vu : une date qui recule ou un retrait disparu est refusé. Le fichier n'avance que si tout va bien.
    #[arg(long, value_name = "FICHIER")]
    pub memoire: Option<PathBuf>,
    /// Pas plus vieux que ce nombre de jours.
    #[arg(long, value_name = "JOURS")]
    pub age_max: Option<i64>,
    /// Combien de secondes recommencer.
    #[arg(long, default_value_t = 0, value_name = "SECONDES")]
    pub attente: u64,
    /// Contrôle aussi chaque module cité : il est servi, avec son empreinte.
    #[arg(long)]
    pub modules: bool,
    /// Note la valeur servie : elle est confirmée.
    #[arg(long, value_name = "FICHIER")]
    pub confirme: Option<PathBuf>,
}

/// `catalogue rafraichir`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueRafraichir {
    #[command(flatten)]
    #[allow(missing_docs)]
    pub index: ArgsVoulu,
    #[command(flatten)]
    #[allow(missing_docs)]
    pub heure: ArgsHeure,
    /// L'index redaté à écrire. Il reste à signer (`catalogue vouloir`).
    #[arg(long, value_name = "FICHIER")]
    pub sortie: PathBuf,
}

/// `catalogue demande`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueDemande {
    /// Le FICHIER du corps de la demande, ou `-` pour l'entrée standard. Jamais le texte lui-même.
    pub corps: PathBuf,
    /// Les demandes ouvertes de ce compte : `{"numero": n, "ouvertes": [n, …]}`. Une plus ancienne fait refuser celle-ci.
    #[arg(long, value_name = "FICHIER")]
    pub ouvertes: Option<PathBuf>,
    /// Les autres passages du robot pour ce compte : `{"maintenant": s, "passages": [s, …]}`. Dix en 24 heures font refuser.
    #[arg(long, value_name = "FICHIER")]
    pub passages: Option<PathBuf>,
    /// La sortie de `git ls-remote --tags` pour le dépôt demandé : fige le commit de la version.
    #[arg(long, value_name = "FICHIER")]
    pub etiquettes: Option<PathBuf>,
}

/// `catalogue depot`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueDepot {
    /// Le dépôt récupéré.
    pub dossier: PathBuf,
    /// Ce que `catalogue demande` a rendu.
    #[arg(long, value_name = "FICHIER")]
    pub demande: PathBuf,
    /// La sortie de `git ls-remote --tags` pour le dépôt de Muro : le commit de chaque étiquette du kit.
    #[arg(long, value_name = "FICHIER")]
    pub kit: PathBuf,
    /// La sortie de `git ls-tree -r -z <commit>` : ce que le commit contient.
    #[arg(long, value_name = "FICHIER")]
    pub arbre: PathBuf,
    /// La sortie de `git hash-object --no-filters --stdin-paths` pour les fichiers de cet arbre, liens exclus, dans son ordre.
    #[arg(long, value_name = "FICHIER")]
    pub empreintes: PathBuf,
}

/// `catalogue failles`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueFailles {
    /// La sortie de `cargo-audit audit --json`, ou `-` pour l'entrée standard.
    pub audit: PathBuf,
}

/// `catalogue reponse`. Un fichier absent ou vide : l'étape n'a rien rendu, la réponse le dit.
#[derive(Debug, Args)]
pub struct ArgsCatalogueReponse {
    /// Ce que `catalogue demande` a rendu.
    #[arg(long, value_name = "FICHIER")]
    pub demande: PathBuf,
    /// Ce que `catalogue depot` a rendu.
    #[arg(long, value_name = "FICHIER")]
    pub depot: PathBuf,
    /// Ce que `catalogue failles` a rendu.
    #[arg(long, value_name = "FICHIER")]
    pub failles: PathBuf,
    /// Le rapport de chaque construction (`build --rapport`), deux fois.
    #[arg(long = "rapport", value_name = "FICHIER", num_args = 1, required = true)]
    pub rapports: Vec<PathBuf>,
    /// Le compte GitHub qui a ouvert la demande : la réponse dit s'il n'est pas le propriétaire du dépôt.
    #[arg(long, value_name = "COMPTE", allow_hyphen_values = true)]
    pub compte: String,
    /// Le numéro du travail GitHub (`GITHUB_RUN_ID`), que la réponse cite.
    #[arg(long, value_name = "NUMERO", allow_hyphen_values = true)]
    pub travail: String,
}

/// `catalogue verifier`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueVerifier {
    /// Le dossier de ton plugin (relit `publication.toml` et `exemple.json`), ou une fiche source de la bibliothèque
    /// (`plugins/<id>.toml`, ou son adresse https).
    pub fiche: String,
    /// L'index publié jusqu'ici, pour dire ce qui change depuis la version précédente.
    #[arg(long)]
    pub precedent: Option<PathBuf>,
}

/// `catalogue indexer`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueIndexer {
    /// Le dossier des fiches (`plugins/`).
    pub dossier: PathBuf,
    /// Le fichier à écrire.
    #[arg(long, default_value = "index.json")]
    pub sortie: PathBuf,
    /// L'instant de génération (secondes depuis 1970) ; par défaut maintenant. L'app refuse un index plus ancien que
    /// celui qu'elle garde.
    #[arg(long)]
    pub genere: Option<i64>,
    /// L'index publié jusqu'ici : une version changée doit monter, le diff des capacités est dit, aucun retrait ne se perd.
    /// Obligatoire : l'oublier effacerait tous les retraits en silence.
    #[arg(long, required_unless_present = "premier_index")]
    pub precedent: Option<PathBuf>,
    /// Il n'existe encore aucun index publié.
    #[arg(long, conflicts_with = "precedent")]
    pub premier_index: bool,
    /// Le fichier des retraits (`retraits.toml`), hors du dossier des fiches.
    #[arg(long)]
    pub retraits: Option<PathBuf>,
    /// Lève exprès le retrait publié d'UNE version (répétable) ; `<id>@toutes` pour un retrait de toutes les versions. Un plugin
    /// arrêté le reste chez la personne : elle seule le rallume.
    #[arg(long, value_name = "ID@VERSION")]
    pub lever: Vec<String>,
}

/// `catalogue signer`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueSigner {
    /// L'index à signer.
    pub index: PathBuf,
    /// Le FICHIER de la clé privée (graine de 32 octets en base64), ou `-` pour l'entrée standard. Jamais la clé
    /// elle-même : un argument se lit par `ps`.
    #[arg(long)]
    pub cle: PathBuf,
    /// La signature à écrire ; par défaut `<index>.sig`.
    #[arg(long)]
    pub sortie: Option<PathBuf>,
}

/// `gabarit`.
#[derive(Debug, Args)]
pub struct ArgsGabarit {
    /// Ce qu'on fait d'un gabarit.
    #[command(subcommand)]
    pub action: ActionGabarit,
}

/// Les gestes sur un gabarit.
#[derive(Debug, Subcommand)]
pub enum ActionGabarit {
    /// Vérifie un fichier `*.gabarit.json` : les mêmes règles que le Dashboard, le même refus en phrase.
    Verifier(ArgsVerifierGabarit),
}

/// `gabarit verifier`.
#[derive(Debug, Args)]
pub struct ArgsVerifierGabarit {
    /// Le fichier de gabarit (`-` pour l'entrée standard).
    pub fichier: PathBuf,
}

/// `theme`.
#[derive(Debug, Args)]
pub struct ArgsTheme {
    /// Ce qu'on fait d'un thème.
    #[command(subcommand)]
    pub action: ActionTheme,
}

/// Les gestes sur un thème.
#[derive(Debug, Subcommand)]
pub enum ActionTheme {
    /// Vérifie un fichier `*.theme.json` : les mêmes règles que le Dashboard, le même refus en phrase.
    Verifier(ArgsVerifierTheme),
}

/// `theme verifier`.
#[derive(Debug, Args)]
pub struct ArgsVerifierTheme {
    /// Le fichier de thème (`-` pour l'entrée standard).
    pub fichier: PathBuf,
}

/// `init`.
#[derive(Debug, Args)]
pub struct ArgsInit {
    /// Le dossier du plugin (créé s'il n'existe pas).
    pub dossier: PathBuf,
    /// L'identifiant (minuscules, chiffres, tirets) ; par défaut le nom du dossier.
    #[arg(long)]
    pub id: Option<String>,
    /// Le nom montré à la personne ; par défaut tiré de l'identifiant.
    #[arg(long, alias = "name")]
    pub nom: Option<String>,
    /// Ce que le plugin dessine : stat, list, status, gauge ou text.
    #[arg(long, alias = "component", default_value = "stat", value_parser = lire_composant)]
    pub composant: Composant,
    /// Les formes, la préférée d'abord, séparées par des virgules (small, medium, wide, tall, large, full).
    #[arg(long, alias = "sizes", value_delimiter = ',', value_parser = lire_forme)]
    pub formes: Vec<Forme>,
    /// Le modèle : `python` (un script), `fichier` (un fichier qu'on tient à jour), `shell` ou `rust`. Les deux premiers
    /// ne demandent pas Rust et écrivent un manifeste court.
    #[arg(long, alias = "template", value_parser = lire_modele_court, conflicts_with = "transport")]
    pub modele: Option<Modele>,
    /// Les anciens modèles, par transport : `exec` (un programme), `fichier` (un fichier qu'on tient à jour) ou `wasm` (un module
    /// Rust que la boîte du Dashboard rend).
    #[arg(long, default_value = "exec", value_parser = lire_modele)]
    pub transport: Modele,
    /// Le dossier du crate dashboard-plugin-pdk (plugin wasm) ; par défaut celui du SDK qui contient ce programme, sinon le
    /// dépôt public de Muro.
    #[arg(long)]
    pub pdk: Option<PathBuf>,
    /// Écrase les fichiers qui existent.
    #[arg(long, alias = "force")]
    pub forcer: bool,
}

/// `install`.
#[derive(Debug, Args)]
pub struct ArgsInstall {
    /// Le dossier du plugin, ou son plugin.json.
    pub plugin: PathBuf,
    /// Remplace la version déjà installée.
    #[arg(long, alias = "force")]
    pub forcer: bool,
}

/// `build`.
#[derive(Debug, Args)]
pub struct ArgsBuild {
    /// Le dossier du plugin, ou son plugin.json.
    pub plugin: PathBuf,
    /// Ne télécharge rien (`cargo --offline`).
    #[arg(long)]
    pub hors_ligne: bool,
    /// Construit comme le robot de la bibliothèque : depuis zéro, avec les versions exactes de `Cargo.lock`.
    #[arg(long, alias = "locked")]
    pub verrouille: bool,
    /// Fait aussi tourner le module une fois, sans réseau, et écrit le résultat dans ce fichier JSON.
    #[arg(long, value_name = "FICHIER")]
    pub rapport: Option<PathBuf>,
}

/// Ce qu'un exemplaire d'un plugin wasm reçoit, et d'où viennent ses lectures (`run`, `render`).
#[derive(Debug, Args)]
pub struct ArgsBoite {
    /// Un réglage de l'exemplaire, `cle=valeur` (répétable) ; sans lui, le défaut du manifeste.
    #[arg(long = "reglage", alias = "setting", value_name = "CLE=VALEUR")]
    pub reglages: Vec<String>,
    /// L'exemplaire rendu.
    #[arg(long, default_value = boite::EXEMPLAIRE_PRINCIPAL)]
    pub exemplaire: String,
    /// Des réponses enregistrées (JSON) servies à la place du réseau : rien ne part.
    #[arg(long, value_name = "FICHIER")]
    pub reponses: Option<PathBuf>,
    /// L'heure que lit le plugin, en secondes depuis 1970 (UTC) ; sans elle, celle du Mac. Rejoue des réponses
    /// enregistrées dont les adresses dépendent de l'heure.
    #[arg(long, value_name = "SECONDES", value_parser = clap::value_parser!(i64).range(0..))]
    pub horloge: Option<i64>,
    /// Un décalage CONSTANT avec UTC que lit le plugin, en minutes (Paris l'hiver : 60, New York : -300), sans
    /// changement d'heure : tous les jours durent 24 h. Sans `--decalage` ni `--fuseau`, le fuseau de ce Mac.
    #[arg(long, value_name = "MINUTES", allow_hyphen_values = true,
          value_parser = clap::value_parser!(i32).range(-720..=840))]
    pub decalage: Option<i32>,
    /// Le fuseau que lit le plugin, par son nom de la base IANA (`Europe/Paris`, `America/Santiago`), changements
    /// d'heure compris : l'heure fixe d'`--horloge` a le décalage qu'avait la pendule ce jour-là. Exclusif avec
    /// `--decalage`.
    #[arg(long, value_name = "ZONE", conflicts_with = "decalage")]
    pub fuseau: Option<String>,
    /// Lire les jetons dans l'environnement : vrai pour la personne à son terminal, jamais pour le serveur MCP.
    #[arg(skip = true)]
    pub jetons: bool,
}

impl ArgsBoite {
    /// Rien n'a été donné : les valeurs par défaut.
    fn vide(&self) -> bool {
        self.reglages.is_empty()
            && self.reponses.is_none()
            && self.exemplaire == boite::EXEMPLAIRE_PRINCIPAL
            && self.horloge.is_none()
            && self.decalage.is_none()
            && self.fuseau.is_none()
    }

    /// Le fuseau demandé : un nom IANA, un décalage constant, ou celui de ce Mac (`--fuseau` et `--decalage` sont
    /// exclusifs : clap refuse les deux ensemble).
    fn zone(&self) -> ZoneDemandee {
        match (&self.fuseau, self.decalage) {
            (Some(nom), _) => ZoneDemandee::Iana(nom.clone()),
            (None, Some(minutes)) => ZoneDemandee::Constante(minutes),
            (None, None) => ZoneDemandee::Machine,
        }
    }
}

/// `validate`.
#[derive(Debug, Args)]
pub struct ArgsValidate {
    /// Le dossier du plugin, ou son plugin.json.
    pub plugin: PathBuf,
    /// Une réponse à vérifier aussi (`-` pour l'entrée standard).
    #[arg(long, alias = "response")]
    pub reponse: Option<PathBuf>,
    /// L'instant jugé, en secondes depuis 1970 (pour juger la fraîcheur d'une réponse gardée).
    #[arg(long, alias = "now")]
    pub maintenant: Option<i64>,
}

/// `run`.
#[derive(Debug, Args)]
pub struct ArgsRun {
    /// Le dossier du plugin, ou son plugin.json.
    pub plugin: PathBuf,
    /// Le délai, en secondes (10 sur le Dashboard). Un module wasm a les bornes de la boîte (30 s en tout).
    #[arg(long, alias = "timeout", default_value_t = 10, value_parser = clap::value_parser!(u64).range(1..=120))]
    pub delai: u64,
    /// Écrit aussi la réponse brute, telle que le plugin l'a donnée.
    #[arg(long, alias = "raw")]
    pub brut: bool,
    /// Plugin wasm : réglages, exemplaire, réponses enregistrées.
    #[command(flatten)]
    pub boite: ArgsBoite,
}

/// `render`.
#[derive(Debug, Args)]
pub struct ArgsRender {
    /// Le dossier du plugin, ou son plugin.json.
    pub plugin: PathBuf,
    /// Une réponse gardée ; absente, le plugin est lancé.
    #[arg(long, alias = "response")]
    pub reponse: Option<PathBuf>,
    /// La forme à dessiner ; par défaut la première du manifeste.
    #[arg(long, alias = "size", value_parser = lire_forme)]
    pub forme: Option<Forme>,
    /// clair ou sombre.
    #[arg(long, default_value = "clair", value_parser = lire_theme)]
    pub theme: Theme,
    /// L'instant jugé (secondes depuis 1970) ; par défaut celui de la réponse. Un instant tardif montre le plugin muet.
    #[arg(long, alias = "now")]
    pub maintenant: Option<i64>,
    /// Le PNG à écrire ; par défaut `<id>-<forme>-<theme>.png` dans le dossier courant.
    #[arg(long, alias = "output")]
    pub sortie: Option<PathBuf>,
    /// Le binaire du Dashboard ; sinon la variable ATELIER_DASHBOARD_BIN, sinon l'app installée (Muro d'abord).
    #[arg(long, alias = "app")]
    pub hote: Option<PathBuf>,
    /// Plugin wasm sans --reponse : réglages, exemplaire, réponses enregistrées.
    #[command(flatten)]
    pub boite: ArgsBoite,
}

pub(crate) fn lire_composant(s: &str) -> Result<Composant, String> {
    Composant::depuis_str(s).ok_or_else(|| {
        dit!("« {s} » n'est pas un composant ({}).", "\"{s}\" isn't a component ({}).", Composant::TOUS.map(Composant::as_str).join(", "))
    })
}

pub(crate) fn lire_forme(s: &str) -> Result<Forme, String> {
    Forme::depuis_str(s)
        .ok_or_else(|| dit!("« {s} » n'est pas une forme ({}).", "\"{s}\" isn't a size ({}).", Forme::TOUTES.map(Forme::as_str).join(", ")))
}

fn lire_modele(s: &str) -> Result<Modele, String> {
    match s {
        "exec" => Ok(Modele::Exec),
        "fichier" | "file" => Ok(Modele::Fichier),
        "wasm" => Ok(Modele::Wasm),
        autre => Err(format!("« {autre} » n'est pas un modèle (exec, fichier ou wasm).")),
    }
}

/// `--modele` : ce qu'on écrit, nommé par son langage plutôt que par son transport.
pub(crate) fn lire_modele_court(s: &str) -> Result<Modele, String> {
    match s {
        "python" => Ok(Modele::Python),
        "fichier" | "file" => Ok(Modele::FichierCourt),
        "shell" => Ok(Modele::Exec),
        "rust" | "wasm" => Ok(Modele::Wasm),
        autre => Err(dit!(
            "« {autre} » n'est pas un modèle (python, fichier, shell ou rust).",
            "\"{autre}\" isn't a template (python, file, shell or rust)."
        )),
    }
}

pub(crate) fn lire_theme(s: &str) -> Result<Theme, String> {
    match s {
        "clair" | "light" => Ok(Theme::Clair),
        "sombre" | "dark" => Ok(Theme::Sombre),
        autre => Err(dit!("« {autre} » n'est pas un thème (clair ou sombre).", "\"{autre}\" isn't a theme (light or dark).")),
    }
}

/// Secondes depuis 1970, sur l'horloge de ce Mac.
pub(crate) fn maintenant() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| i64::try_from(d.as_secs()).unwrap_or(i64::MAX))
}

fn ligne(sortie: &mut impl Write, texte: &str) {
    // Une sortie fermée (`| head`) ne doit pas faire échouer la commande : ce qui compte est le code de sortie.
    let _ = writeln!(sortie, "{texte}");
}

fn dire_rapport(sortie: &mut impl Write, r: &rapport::Rapport) {
    for l in &r.lignes {
        ligne(sortie, l);
    }
}

pub(crate) fn commande_init(a: &ArgsInit, sortie: &mut impl Write) -> Resultat<i32> {
    let modele = a.modele.unwrap_or(a.transport);
    let outil = programme();
    let ecrits = init::initialiser(&DemandeInit {
        dossier: a.dossier.clone(),
        id: a.id.clone(),
        nom: a.nom.clone(),
        composant: a.composant,
        formes: a.formes.clone(),
        modele,
        pdk: a.pdk.clone(),
        forcer: a.forcer,
    })?;
    ligne(sortie, &dit!("Plugin créé dans « {} » :", "Plugin created in \"{}\":", a.dossier.display()));
    let racine = std::path::absolute(&a.dossier).unwrap_or_else(|_| a.dossier.clone());
    for f in &ecrits {
        let nom = f.strip_prefix(&racine).map_or_else(|_| f.display().to_string(), |r| r.display().to_string());
        ligne(sortie, &format!("  {nom}"));
    }
    let d = a.dossier.display();
    ligne(sortie, "");
    if modele == Modele::Wasm {
        ligne(
            sortie,
            &dit!(
                "Ensuite : `{outil} build {d}`, puis `run {d}`, puis `render {d}`.",
                "Next: `{outil} build {d}`, then `run {d}`, then `render {d}`."
            ),
        );
        ligne(
            sortie,
            &dit!(
                "Il faut Rust et sa cible des modules : `rustup target add {}`.",
                "This needs Rust and its module target: `rustup target add {}`.",
                construire::CIBLE
            ),
        );
    } else {
        ligne(
            sortie,
            &dit!(
                "Ensuite : `{outil} validate {d}`, puis `run {d}`, puis `render {d}`.",
                "Next: `{outil} validate {d}`, then `run {d}`, then `render {d}`."
            ),
        );
    }
    if modele == Modele::Fichier {
        ligne(
            sortie,
            "Le fichier reponse.json vieillit : relance ecrire.sh (à la main, par cron ou un LaunchAgent) à chaque relecture.",
        );
    }
    if modele == Modele::FichierCourt {
        ligne(
            sortie,
            &dit!(
                "Le fichier response.json vieillit : lance update.py régulièrement (cron, un LaunchAgent), dans le dossier installé.",
                "response.json gets old: run update.py on a schedule (cron, a LaunchAgent), in the installed folder."
            ),
        );
    }
    ligne(
        sortie,
        &dit!(
            "Pour l'installer : `{outil} install {d}`, puis Réglages > Plugins dans l'app, où tu l'approuves.",
            "To install it: `{outil} install {d}`, then Settings > Plugins in the app, where you approve it."
        ),
    );
    Ok(0)
}

/// `install` dans un dossier donné (celui de la personne, sauf pour les épreuves).
pub(crate) fn installer_dans(a: &ArgsInstall, racine: &Path, sortie: &mut impl Write) -> Resultat<i32> {
    let i = installer::installer(&a.plugin, racine, a.forcer)?;
    for l in &i.avertissements {
        ligne(sortie, &dit!("Attention   {l}", "Warning     {l}"));
    }
    ligne(sortie, &dit!("Plugin copié dans « {} ».", "Plugin copied to \"{}\".", i.dossier.display()));
    ligne(
        sortie,
        &dit!(
            "Il n'est pas approuvé : ouvre Réglages > Plugins, choisis « Relire le dossier », lis ce qu'il fera, approuve-le.",
            "It isn't approved: open Settings > Plugins, choose \"Reload the folder\", read what it will do, then approve it."
        ),
    );
    Ok(0)
}

fn charger(arg: &Path) -> Resultat<(Plugin, dashboard_plugin::Manifeste, String)> {
    let plugin = chemins::localiser(arg)?;
    let manifeste = lecture::manifeste(&plugin)?;
    let dossier = chemins::dossier_en_texte(&plugin)?;
    Ok((plugin, manifeste, dossier))
}

/// Ce que le Dashboard refuserait de la réponse : une action qu'il n'ouvrirait pas, un objet riche qu'il dessinerait
/// sans geste. Un défaut de l'auteur (code 1), dit APRÈS le rapport, qui le montre ligne par ligne.
fn refus_du_rapport(rapport: &rapport::Rapport) -> Resultat<()> {
    if rapport.actions_refusees > 0 {
        return Err(ErreurCli::plugin(dit!(
            "{} action(s) demandée(s) ne sont pas permises par le manifeste : le Dashboard ne les ouvrirait pas.",
            "{} requested action(s) aren't allowed by the manifest: the app wouldn't open them.",
            rapport.actions_refusees
        )));
    }
    if rapport.objets_refuses > 0 {
        return Err(ErreurCli::plugin(dit!(
            "{} objet(s) riche(s) citent une commande que le manifeste refuse : le Dashboard les dessinerait sans geste.",
            "{} rich control(s) name a command the manifest refuses: the app would draw them without a gesture.",
            rapport.objets_refuses
        )));
    }
    Ok(())
}

/// Le rapport d'un manifeste, et ce qu'il écrit pour rien.
fn dire_manifeste(sortie: &mut impl Write, plugin: &Plugin, manifeste: &dashboard_plugin::Manifeste, dossier: &str) {
    for l in rapport::manifeste(manifeste, dossier) {
        ligne(sortie, &l);
    }
    for l in std::fs::read(&plugin.manifeste).map(|o| lecture::champs_ignores(&o)).unwrap_or_default() {
        ligne(sortie, &l);
    }
    ligne(sortie, &dit!("Manifeste valide.", "The manifest is valid."));
}

fn commande_validate(a: &ArgsValidate, sortie: &mut impl Write) -> Resultat<i32> {
    let octets = a.reponse.as_deref().map(lecture::octets_de).transpose();
    valider(&a.plugin, octets, a.maintenant, sortie)
}

/// Un jeton à coller sans `aide` : la personne ne sait pas où le trouver. Un conseil, jamais un refus. Un jeton obtenu par
/// connexion (`oauth2`) ne se cherche pas.
fn conseiller_l_aide(sortie: &mut impl Write, m: &dashboard_plugin::Manifeste) {
    for s in m.secrets.iter().filter(|s| s.oauth2.is_none() && s.aide.is_none()) {
        ligne(
            sortie,
            &dit!(
                "Conseil : le jeton « {} » n'a pas d'`aide`. Dis en une phrase où le trouver, elle s'affichera sous son champ.",
                "Tip: the token \"{}\" has no `help`. Say in one sentence where to find it; it shows under its field.",
                s.nom
            ),
        );
    }
}

/// `validate`, la réponse déjà lue (le serveur MCP la reçoit dans l'appel, pas dans un fichier). Une réponse illisible se dit
/// après le rapport du manifeste.
pub(crate) fn valider(
    plugin: &Path,
    octets: Resultat<Option<Vec<u8>>>,
    instant: Option<i64>,
    sortie: &mut impl Write,
) -> Resultat<i32> {
    let (plugin, manifeste, dossier) = charger(plugin)?;
    dire_manifeste(sortie, &plugin, &manifeste, &dossier);
    conseiller_l_aide(sortie, &manifeste);
    let Some(octets) = octets? else { return Ok(0) };
    let r = lecture::reponse(&octets, &manifeste, instant.unwrap_or_else(maintenant))?;
    ligne(sortie, "");
    let rapport = rapport::reponse(&r, &manifeste, instant.unwrap_or_else(maintenant), instant.is_some());
    dire_rapport(sortie, &rapport);
    for l in lecture::champs_ignores(&octets) {
        ligne(sortie, &l);
    }
    refus_du_rapport(&rapport)?;
    if rapport.juge && !rapport.frais {
        return Err(ErreurCli::plugin(dit!(
            "La réponse n'est pas fraîche à l'instant demandé : le Dashboard grise ce plugin.",
            "The answer isn't fresh at that time: the app greys this plugin out."
        )));
    }
    ligne(sortie, &dit!("Réponse valide.", "The answer is valid."));
    Ok(0)
}

fn est_wasm(m: &dashboard_plugin::Manifeste) -> bool {
    matches!(m.transport, Transport::Wasm { .. })
}

/// `--reglage`, `--exemplaire`, `--reponses`, `--horloge`, `--decalage` et `--fuseau` ne parlent qu'à la boîte : sur un
/// autre transport, les ignorer en silence ferait croire à l'auteur qu'ils ont servi.
fn refuser_boite_hors_wasm(a: &ArgsBoite, m: &dashboard_plugin::Manifeste) -> Resultat<()> {
    if est_wasm(m) || a.vide() {
        Ok(())
    } else {
        Err(ErreurCli::appel(dit!(
            "--reglage, --exemplaire, --reponses, --horloge, --decalage et --fuseau ne servent qu'aux plugins wasm ; \
             celui-ci est un plugin {}.",
            "Settings, instances, recorded responses and clocks only apply to wasm plugins; this one is a {} plugin.",
            m.transport.nom()
        )))
    }
}

fn rendre_wasm(a: &ArgsBoite, manifeste: &dashboard_plugin::Manifeste, dossier: &str) -> Resultat<BilanBoite> {
    boite::rendre_dans_la_boite(&DemandeBoite {
        manifeste,
        dossier,
        exemplaire: &a.exemplaire,
        saisies: &a.reglages,
        reponses: a.reponses.as_deref(),
        horloge: a.horloge,
        zone: a.zone(),
        jetons: a.jetons,
    })
}

fn dire_bilan(sortie: &mut impl Write, b: &BilanBoite) {
    ligne(
        sortie,
        &dit!(
            "Rendu dans la boîte en {} ms (calcul {} ms, {} lecture(s), {} octets).",
            "Ran in the sandbox in {} ms (computing {} ms, {} request(s), {} bytes).",
            b.duree.as_millis(),
            b.calcul.as_millis(),
            b.lectures.len(),
            b.octets.len()
        ),
    );
    ligne(sortie, &dit!("Configuration reçue : {}", "Configuration received: {}", b.configuration));
    for (i, l) in b.lectures.iter().enumerate() {
        ligne(sortie, &l.ligne(i + 1));
    }
    for j in &b.journal {
        ligne(sortie, &dit!("  journal : {j}", "  log: {j}"));
    }
}

pub(crate) fn commande_run(a: &ArgsRun, sortie: &mut impl Write) -> Resultat<i32> {
    let (plugin, manifeste, dossier) = charger(&a.plugin)?;
    refuser_boite_hors_wasm(&a.boite, &manifeste)?;
    let (r, octets) = if est_wasm(&manifeste) {
        let b = rendre_wasm(&a.boite, &manifeste, &dossier)?;
        if a.brut {
            ligne(sortie, String::from_utf8_lossy(&b.octets).trim_end());
            ligne(sortie, "");
        }
        // Les lectures et le journal d'abord : quand le contrat refuse la réponse, l'auteur voit ce qui l'a produite.
        dire_bilan(sortie, &b);
        (lecture::reponse(&b.octets, &manifeste, a.boite.horloge.unwrap_or_else(maintenant))?, b.octets)
    } else {
        let lu = run::lire_transport(&manifeste, &dossier, Duration::from_secs(a.delai))?;
        if a.brut {
            ligne(sortie, String::from_utf8_lossy(&lu.octets).trim_end());
            ligne(sortie, "");
        }
        let r = lecture::reponse(&lu.octets, &manifeste, maintenant())?;
        ligne(
            sortie,
            &dit!("Lu en {} ms ({}, {} octets).", "Read in {} ms ({}, {} bytes).", lu.duree.as_millis(), plugin.manifeste.display(), lu.octets.len()),
        );
        (r, lu.octets)
    };
    // À l'heure fixe, la réponse se juge à cette heure-là : celle du Mac la dirait du futur, ou périmée.
    let rapport = rapport::reponse(&r, &manifeste, a.boite.horloge.unwrap_or_else(maintenant), true);
    dire_rapport(sortie, &rapport);
    for l in lecture::champs_ignores(&octets) {
        ligne(sortie, &l);
    }
    refus_du_rapport(&rapport)?;
    if !rapport.frais {
        return Err(ErreurCli::plugin(if a.boite.horloge.is_some() {
            dit!(
                "La réponse qu'on vient de lire n'est pas fraîche : generated_at_epoch doit être l'heure de la mesure, celle \
                 que le plugin lit (--horloge).",
                "The answer isn't fresh: generated_at_epoch must be the time of the measure, the one the plugin reads."
            )
        } else {
            dit!(
                "La réponse qu'on vient de lire n'est pas fraîche : generated_at_epoch doit être l'heure de la mesure, sur l'horloge de ce Mac.",
                "The answer isn't fresh: generated_at_epoch must be the time of the measure, on this Mac's clock."
            )
        }));
    }
    Ok(0)
}

fn commande_render(a: &ArgsRender, sortie: &mut impl Write) -> Resultat<i32> {
    let octets = a.reponse.as_deref().map(lecture::octets_de).transpose();
    let png = dessiner(a, octets)?;
    ligne(sortie, &dit!("Carte dessinée : {}", "Card drawn: {}", png.display()));
    Ok(0)
}

/// `render`, la réponse déjà lue (`a.reponse` n'est pas relu). Rend le chemin de l'image.
pub(crate) fn dessiner(a: &ArgsRender, octets: Resultat<Option<Vec<u8>>>) -> Resultat<PathBuf> {
    let (plugin, manifeste, dossier) = charger(&a.plugin)?;
    if let Some(f) = a.forme
        && !manifeste.formes.contains(&f)
    {
        let declarees = manifeste.formes.iter().map(|f| f.as_str()).collect::<Vec<_>>().join(", ");
        return Err(ErreurCli::plugin(dit!(
            "Ce plugin ne déclare pas la forme « {} » ; il déclare : {declarees}.",
            "This plugin doesn't declare the size \"{}\"; it declares: {declarees}.",
            f.as_str()
        )));
    }
    refuser_boite_hors_wasm(&a.boite, &manifeste)?;
    // La réponse est vérifiée ICI, avant de lancer l'hôte : un refus du contrat se dit sans rien ouvrir.
    let octets = match octets? {
        Some(o) => o,
        None if est_wasm(&manifeste) => rendre_wasm(&a.boite, &manifeste, &dossier)?.octets,
        None => run::lire_transport(&manifeste, &dossier, Duration::from_secs(10))?.octets,
    };
    let lue_a = a.maintenant.unwrap_or_else(maintenant);
    let r = lecture::reponse(&octets, &manifeste, lue_a)?;
    let temporaire = Temporaire::ecrire(&lecture::datee(octets, r.generated_at_epoch))?;

    let forme = a.forme.or_else(|| manifeste.formes.first().copied()).map_or("?", Forme::as_str);
    let nom = format!("{}-{forme}-{}.png", manifeste.id, a.theme.as_str());
    let png = std::path::absolute(a.sortie.clone().unwrap_or_else(|| PathBuf::from(nom))).map_err(|e| {
        ErreurCli::appel(dit!("Chemin de sortie illisible : {e}.", "The output path can't be read: {e}."))
    })?;
    let hote =
        render::choisir_hote(a.hote.as_deref(), std::env::var_os(render::VARIABLE_HOTE), &render::hotes_de_ce_mac());
    render::rendre(&DemandeRendu {
        manifeste: &plugin.manifeste,
        reponse: temporaire.chemin(),
        forme: a.forme,
        theme: a.theme,
        maintenant: a.maintenant,
        sortie: &png,
        hote: &hote,
    })?;
    Ok(png)
}

fn commande_build(a: &ArgsBuild, sortie: &mut impl Write) -> Resultat<i32> {
    let (plugin, manifeste, _) = charger(&a.plugin)?;
    let demande = DemandeConstruction {
        manifeste: &manifeste,
        dossier: &plugin.dossier,
        hors_ligne: a.hors_ligne,
        verrouille: a.verrouille,
    };
    let c = match &a.rapport {
        None => construire::construire(&demande)?,
        Some(chemin) => {
            let (rapport, fait) = construire::construire_pour_le_robot(&demande)?;
            std::fs::write(chemin, format!("{}\n", rapport.en_json())).map_err(|e| ErreurCli::ecriture(chemin, &e))?;
            fait?
        }
    };
    ligne(sortie, &format!("Module construit : {} ({} Ko).", c.chemin.display(), c.taille.div_ceil(1024)));
    ligne(sortie, &format!("Empreinte : {}", c.empreinte));
    ligne(sortie, "La boîte l'accepte (composant valide, `rendre` exporté, aucun accès interdit).");
    ligne(
        sortie,
        "Le Dashboard demande l'accord de la personne pour CETTE empreinte : un module reconstruit est approuvé à nouveau.",
    );
    Ok(0)
}

fn commande_theme_verifier(a: &ArgsVerifierTheme, sortie: &mut impl Write) -> Resultat<i32> {
    let octets = lecture::octets_de(&a.fichier)?;
    let theme = lecture::theme(&octets)?;
    for l in rapport::theme(&theme) {
        ligne(sortie, &l);
    }
    ligne(sortie, "Thème valide.");
    Ok(0)
}

fn commande_gabarit_verifier(a: &ArgsVerifierGabarit, sortie: &mut impl Write) -> Resultat<i32> {
    let octets = lecture::octets_de(&a.fichier)?;
    let gabarit = lecture::gabarit(&octets)?;
    for l in rapport::gabarit(&gabarit) {
        ligne(sortie, &l);
    }
    ligne(sortie, "Gabarit valide.");
    Ok(0)
}

fn precedent(chemin: Option<&PathBuf>) -> Resultat<Option<Index>> {
    chemin.map(|c| catalogue::lire_index(c)).transpose()
}

fn commande_catalogue_verifier(a: &ArgsCatalogueVerifier, sortie: &mut impl Write) -> Resultat<i32> {
    if Path::new(&a.fiche).is_dir() {
        let (_, manifeste, dossier) = charger(Path::new(&a.fiche))?;
        for l in catalogue::verifier_dossier(Path::new(&dossier), &manifeste)? {
            ligne(sortie, &l);
        }
        return Ok(0);
    }
    let source = catalogue::charger_fiche_source(&a.fiche, &catalogue::ParCurl)?;
    let avant = precedent(a.precedent.as_ref())?;
    let v = catalogue::verifier_fiche(&source, &catalogue::ParCurl, avant.as_ref(), maintenant(), true)?;
    for l in catalogue::rapport(&v) {
        ligne(sortie, &l);
    }
    ligne(sortie, "Fiche valide : la demande de fusion peut être relue.");
    Ok(0)
}

fn commande_catalogue_indexer(a: &ArgsCatalogueIndexer, sortie: &mut impl Write) -> Resultat<i32> {
    let avant = precedent(a.precedent.as_ref())?;
    let genere = a.genere.unwrap_or_else(maintenant);
    let retraits = match &a.retraits {
        Some(c) => catalogue::lire_retraits(&std::fs::read_to_string(c).map_err(|e| ErreurCli::lecture(c, &e))?, genere)?,
        None => Vec::new(),
    };
    let demande = catalogue::DemandeIndex {
        genere,
        precedent: avant.as_ref(),
        retraits,
        leves: a.lever.clone(),
        connus: Modules::default(),
    };
    let fait = catalogue::indexer(&a.dossier, demande, &catalogue::ParCurl, true)?;
    let index = &fait.index;
    for v in &fait.verifications {
        for l in catalogue::rapport(v) {
            ligne(sortie, &l);
        }
        ligne(sortie, "");
    }
    std::fs::write(&a.sortie, index.en_json()).map_err(|e| ErreurCli::ecriture(&a.sortie, &e))?;
    for l in fait.rapport() {
        ligne(sortie, &l);
    }
    ligne(
        sortie,
        &format!(
            "Index écrit : {} ({} plugin(s), {} retrait(s)). Signe-le ensuite : `catalogue signer`.",
            a.sortie.display(),
            index.fiches.len(),
            index.retraits.len()
        ),
    );
    if !fait.introuvables.is_empty() {
        ligne(
            sortie,
            &format!("Il peut se signer, mais {} module(s) manquent : code de sortie 3.", fait.introuvables.len()),
        );
    }
    Ok(fait.code())
}

fn commande_catalogue_signer(a: &ArgsCatalogueSigner, sortie: &mut impl Write) -> Resultat<i32> {
    let octets = std::fs::read(&a.index).map_err(|e| ErreurCli::lecture(&a.index, &e))?;
    // On ne signe que ce que l'app lira : un index refusé ne reçoit jamais de signature.
    let index = Index::depuis_json(&octets)
        .map_err(|e| ErreurCli::plugin(format!("L'index est refusé, il n'est pas signé : {e}.")))?;
    // L'app n'accepte jamais un index plus ancien que le dernier lu : signé pour l'an prochain, il refuserait tous les
    // suivants jusque-là.
    if index.genere > maintenant() + 86_400 {
        return Err(ErreurCli::plugin(format!("L'index est daté du futur ({}), il n'est pas signé.", index.genere)));
    }
    let mut texte = String::new();
    if a.cle.as_os_str() == "-" {
        std::io::stdin()
            .take(4096)
            .read_to_string(&mut texte)
            .map_err(|e| ErreurCli::appel(format!("Entrée standard illisible : {e}.")))?;
    } else {
        texte = std::fs::read_to_string(&a.cle).map_err(|e| ErreurCli::lecture(&a.cle, &e))?;
    }
    let cle = catalogue::lire_cle_privee(&texte)?;
    let sig = catalogue::signer(&octets, &cle);
    let chemin = a.sortie.clone().unwrap_or_else(|| {
        let mut s = a.index.clone().into_os_string();
        s.push(".sig");
        PathBuf::from(s)
    });
    std::fs::write(&chemin, &sig).map_err(|e| ErreurCli::ecriture(&chemin, &e))?;
    ligne(sortie, &format!("Signature écrite : {}", chemin.display()));
    ligne(sortie, &format!("Clé publique (à embarquer dans l'app, ConfigurationCatalogue) : {}", catalogue::cle_publique(&cle)));
    Ok(0)
}

/// Le document d'une étape sur la sortie standard, accepté (0) ou refusé (1, la phrase sur la sortie d'erreur).
fn dire_verdict(v: Verdict<serde_json::Value>, sortie: &mut impl Write) -> Resultat<i32> {
    match robot::document(v) {
        Ok(texte) => {
            ligne(sortie, &texte);
            Ok(0)
        }
        Err(r) => {
            ligne(sortie, &r.en_json().to_string());
            Err(ErreurCli::plugin(r.phrase()))
        }
    }
}

fn commande_catalogue_demande(a: &ArgsCatalogueDemande, sortie: &mut impl Write) -> Resultat<i32> {
    let corps = robot::entree(&a.corps, demande::CORPS_MAX)?;
    let seule = match &a.ouvertes {
        Some(f) => demande::seule(&robot::entree(f, demande::OUVERTES_MAX)?)?,
        None => Ok(()),
    };
    let plafond = match &a.passages {
        Some(f) => demande::plafond(&robot::entree(f, demande::OUVERTES_MAX)?)?,
        None => Ok(()),
    };
    let etiquettes = a.etiquettes.as_deref().map(Etiquettes::du_fichier).transpose()?;
    let v = seule.and(plafond).and_then(|()| demande::lire(&corps)).and_then(|d| match &etiquettes {
        Some(e) => d.figer(e),
        None => Ok(d),
    });
    dire_verdict(v.map(|d| d.en_json()), sortie)
}

fn commande_catalogue_depot(a: &ArgsCatalogueDepot, sortie: &mut impl Write) -> Resultat<i32> {
    let kit = Etiquettes::du_fichier(&a.kit)?;
    let commit = Sortie::des_fichiers(&a.arbre, &a.empreintes)?;
    let v = match Demande::relire(&robot::entree(&a.demande, robot::DOCUMENT_MAX)?)? {
        Ok(d) => depot::juger(&a.dossier, &d, &kit, &commit)?,
        Err(r) => Err(r),
    };
    dire_verdict(v.map(|d| d.en_json()), sortie)
}

/// Codes : 0 aucune faille, 1 au moins une. La liste sort dans les deux cas ; une panne (2) n'en donne pas.
fn commande_catalogue_failles(a: &ArgsCatalogueFailles, sortie: &mut impl Write) -> Resultat<i32> {
    let avis = failles::lire_audit(&robot::entree(&a.audit, failles::AUDIT_MAX)?)?;
    ligne(sortie, &failles::en_json(&avis).to_string());
    Ok(i32::from(!avis.is_empty()))
}

/// Codes : 0 tout a passé, 1 refusé, 3 une étape n'a rien rendu, ou un document cassé. Le Markdown sort dans les trois cas : la
/// personne doit toujours avoir une réponse.
fn commande_catalogue_reponse(a: &ArgsCatalogueReponse, sortie: &mut impl Write) -> Resultat<i32> {
    let [r1, r2] = a.rapports.as_slice() else {
        return Err(ErreurCli::appel(dit!("Il faut deux rapports : --rapport A --rapport B.", "Two reports are needed: --rapport A --rapport B.")));
    };
    let etapes = reponse::Etapes { demande: &a.demande, depot: &a.depot, failles: &a.failles, rapports: [r1, r2] };
    let r = reponse::conclure(&etapes, &reponse::Origine { compte: &a.compte, travail: &a.travail });
    ligne(sortie, r.markdown().trim_end());
    if let Some(e) = r.panne {
        return Err(ErreurCli { code: 3, message: e.message });
    }
    Ok(match r.issue {
        Issue::Accepte { .. } => 0,
        Issue::Refuse(_) => 1,
        Issue::Panne => 3,
    })
}

// MARK: - Tenir la bibliothèque

impl ArgsVoulu {
    fn cle(&self) -> Resultat<[u8; 32]> {
        catalogue::lire_cle_publique(&self.cle_publique)
    }

    fn lire(&self) -> Resultat<Signe> {
        voulu::lire(&self.voulu, &self.cle()?)
    }
}

impl ArgsConfirme {
    fn lire(&self, cle: &[u8; 32]) -> Option<Signe> {
        voulu::confirme(&self.confirme, cle)
    }
}

/// L'index voulu d'ici est dépassé : signer sa suite effacerait ce qui a été décidé depuis.
fn voulu_vieux() -> ErreurCli {
    ErreurCli {
        code: 5,
        message: "Ma copie est plus vieille que ce qui est en ligne, sans doute une sauvegarde restaurée.".to_owned(),
    }
}

impl ArgsVouluOuRien {
    fn lire(&self) -> Resultat<Option<Signe>> {
        if self.premier_index {
            voulu::jamais_publie(&self.voulu.voulu).map(|()| None)
        } else {
            self.voulu.lire().map(Some)
        }
    }
}

impl ArgsHeure {
    /// La date du prochain index : l'heure d'ici, comparée à celle du site, ou de la forge s'il se tait.
    fn dater(&self, voulu: Option<&Index>, retrait: bool) -> Resultat<i64> {
        let site = catalogue::ParCurl.heure(&self.site);
        let forge = if site.is_none() { catalogue::ParCurl.heure(&self.forge) } else { None };
        voulu::heure(maintenant(), site, forge, voulu.map(|i| i.genere), retrait)
    }
}

/// Un secret, par l'entrée standard.
fn secret() -> Resultat<String> {
    let mut s = String::new();
    std::io::stdin()
        .take(4096)
        .read_to_string(&mut s)
        .map_err(|e| ErreurCli::appel(format!("Entrée standard illisible : {e}.")))?;
    Ok(s)
}

fn octets(chemin: &Path) -> Resultat<Vec<u8>> {
    std::fs::read(chemin).map_err(|e| ErreurCli::lecture(chemin, &e))
}

/// Recommencer pendant `attente` secondes, toutes les cinq secondes.
fn patience(attente: u64) -> impl FnMut() -> bool {
    let fin = Instant::now() + Duration::from_secs(attente);
    move || {
        let reste = fin.saturating_duration_since(Instant::now());
        std::thread::sleep(reste.min(Duration::from_secs(5)));
        !reste.is_zero()
    }
}

fn commande_catalogue_constat(a: &ArgsCatalogueConstat, sortie: &mut impl Write) -> Resultat<i32> {
    let lire = |c: &Path| robot::entree(c, constat::GITHUB_MAX);
    ligne(sortie, &constat::lire(&lire(&a.demande)?, &lire(&a.commentaires)?)?.en_json().to_string());
    Ok(0)
}

fn commande_catalogue_relever(a: &ArgsCatalogueRelever, sortie: &mut impl Write) -> Resultat<i32> {
    let [m1, m2] = a.modules.as_slice() else {
        return Err(ErreurCli::appel("Il faut deux modules : --module A --module B."));
    };
    let max = usize::try_from(dashboard_plugin_hote::bornes::MODULE).unwrap_or(usize::MAX);
    let modules = [robot::entree(m1, max)?, robot::entree(m2, max)?];
    if modules.iter().any(|m| m.len() > max) {
        return Err(ErreurCli::plugin("Un des deux modules est trop gros."));
    }
    let constat = constat::Constat::relire(&octets(&a.constat)?)?;
    let verrou = std::fs::read_to_string(&a.verrou_du_kit).map_err(|e| ErreurCli::lecture(&a.verrou_du_kit, &e))?;
    let (voulu, accords) = (a.index.lire()?, Accords::lire(&a.accords)?);
    let decide = Decide { voulu: voulu.as_ref().map(|s| &s.index), accords: &accords };
    let pieces = releve::Pieces {
        constat: &constat,
        numeros: Numeros::lire(&octets(&a.fiche_du_depot)?, &constat)?,
        modules: [&modules[0], &modules[1]],
        code: &a.code,
        sortie: &Sortie::des_fichiers(&a.arbre, &a.empreintes)?,
        kit: &Etiquettes::du_fichier(&a.kit)?,
        verrou_du_kit: &verrou,
        site: &a.site,
    };
    let mut fait = releve::relever(&pieces, decide, maintenant(), true)?;
    let ici = fait.ranger(&a.releves, &modules[0])?;
    // La première ligne est le dossier : le script y range la copie du code.
    ligne(sortie, &ici.display().to_string());
    for l in fait.suite() {
        ligne(sortie, &l);
    }
    Ok(0)
}

fn commande_catalogue_accepter(a: &ArgsCatalogueAccepter, sortie: &mut impl Write) -> Resultat<i32> {
    if !id_valide(&a.id) || VersionSemVer::lire(&a.version).is_err() {
        return Err(ErreurCli::appel("Il faut un identifiant de plugin et une version comme 1.0.0."));
    }
    let tous = releve::Releve::tous(&a.releves, &a.id, &a.version)?;
    let Some((ici, r)) = tous.iter().find(|(_, r)| r.empreinte_du_releve() == a.empreinte) else {
        return Err(ErreurCli::plugin(format!(
            "{} {} n'est pas accepté : aucune fiche de lecture ne porte cette empreinte.",
            a.id, a.version
        )));
    };
    let (voulu, accords) = (a.index.lire()?, Accords::lire(&a.accords)?);
    let decide = Decide { voulu: voulu.as_ref().map(|s| &s.index), accords: &accords };
    let declare =
        accord::Declare { lu: a.lu, proprietaire_vu: a.proprietaire_vu, dependances_vues: a.dependances_vues };
    let module = octets(&ici.join("plugin.wasm"))?;
    let (fiche, accord) = accord::accepter(r, &module, &a.empreinte, declare, decide, maintenant(), true)?;
    // La première ligne est le dossier du relevé accepté : le script y prend le module et le numéro de la demande.
    ligne(sortie, &ici.display().to_string());
    for (_, autre) in tous.iter().filter(|(ou, _)| ou != ici) {
        ligne(sortie, &format!("Une autre demande propose le même plugin : {}.", autre.d_ou()));
    }
    let Some(depot) = &a.depot else {
        ligne(sortie, &format!("Accord possible : {} {}. Rien n'est écrit.", a.id, a.version));
        return Ok(0);
    };
    let chemin = fiche_du_depot(depot, &a.id);
    // Le module est déjà sur le site : il se retient même si cette version est jetée ensuite.
    let mut connus = Modules::lire(&a.accords)?;
    connus.ajouter(&a.id, &a.version, &dashboard_plugin_hote::empreinte(&module));
    connus.garder(&a.accords)?;
    // L'accord d'abord : interrompu là, il ne couvre encore aucune fiche, et la même commande recommence tout.
    accord.garder(&a.accords)?;
    bibliotheque::poser(&chemin, fiche.as_bytes())?;
    ligne(sortie, &format!("Accepté : {} {}, fiche écrite dans {}.", a.id, a.version, chemin.display()));
    Ok(0)
}

fn fiche_du_depot(depot: &Path, id: &str) -> PathBuf {
    depot.join("plugins").join(format!("{id}.toml"))
}

fn commande_catalogue_jeter(a: &ArgsCatalogueJeter, sortie: &mut impl Write) -> Resultat<i32> {
    if !id_valide(&a.id) {
        return Err(ErreurCli::appel("Il faut un identifiant de plugin."));
    }
    let (voulu, accords) = (a.index.lire()?, Accords::lire(&a.accords)?);
    let chemin = fiche_du_depot(&a.depot, &a.id);
    // Une écriture coupée peut laisser une fiche illisible : il n'y a alors aucun accord à retrouver.
    let version = std::fs::read_to_string(&chemin)
        .ok()
        .and_then(|t| catalogue::lire_fiche_source(&t).ok())
        .map(|f| f.version);
    if let Some(v) = version {
        if voulu.as_ref().and_then(|s| s.index.fiche(&a.id)).is_some_and(|f| f.version == v) {
            return Err(ErreurCli::plugin(format!("{} {v} est publié : c'est `retirer` qu'il faut.", a.id)));
        }
        if let Some(accord) = accords.de(&a.id, &v) {
            accord.oublier(&a.accords)?;
            ligne(sortie, &format!("Accord oublié : {} {v}.", a.id));
        }
    }
    Ok(0)
}

fn commande_catalogue_composer(a: &ArgsCatalogueComposer, sortie: &mut impl Write) -> Resultat<i32> {
    let (voulu, accords) = (a.index.lire()?, Accords::lire(&a.accords)?);
    let avant = voulu.as_ref().map(|s| &s.index);
    if avant.is_none() {
        servi::aucun(&a.heure.site, &catalogue::ParCurl)?;
    }
    voulu::conforme(&a.depot, avant, &accords, &a.heure.site, &a.lever)?;
    let genere = a.heure.dater(avant, false)?;
    let chemin = a.depot.join("retraits.toml");
    let retraits = if chemin.exists() {
        catalogue::lire_retraits(&std::fs::read_to_string(&chemin).map_err(|e| ErreurCli::lecture(&chemin, &e))?, genere)?
    } else {
        Vec::new()
    };
    let connus = Modules::lire(&a.accords)?;
    let demande = catalogue::DemandeIndex { genere, precedent: avant, retraits, leves: a.lever.clone(), connus };
    let fait = catalogue::indexer(&a.depot.join("plugins"), demande, &catalogue::ParCurl, true)?;
    for l in fait.verifications.iter().filter(|v| !v.inchangee).flat_map(catalogue::rapport).chain(fait.rapport()) {
        ligne(sortie, &l);
    }
    if !fait.introuvables.is_empty() {
        return Err(ErreurCli::plugin("Un module neuf n'est pas servi : rien n'est publié."));
    }
    let mut patienter = patience(a.attente);
    while let Err(e) = servi::presence(&fait.index, &catalogue::ParCurl) {
        if !patienter() {
            return Err(e);
        }
    }
    bibliotheque::poser(&a.sortie, &fait.index.en_json())?;
    ligne(
        sortie,
        &format!("Index composé : {} plugin(s), {} retrait(s).", fait.index.fiches.len(), fait.index.retraits.len()),
    );
    Ok(0)
}

fn commande_catalogue_retirer(a: &ArgsCatalogueRetirer, sortie: &mut impl Write) -> Resultat<i32> {
    let d = DemandeRetrait {
        id: a.id.clone(),
        version: a.version.clone(),
        raison: Textes { fr: a.fr.clone(), en: a.en.clone() },
        sans_empreinte: a.sans_empreinte,
    };
    let cle = a.index.cle()?;
    // Les trois copies, celles qui se lisent. Il en suffit d'une.
    let voulu = voulu::lire(&a.index.voulu, &cle);
    let servi = match servi::regarder(&a.heure.site, &cle, &catalogue::ParCurl) {
        servi::Vu::Signe(s) => Some(*s),
        _ => None,
    };
    let confirme = a.confirme.lire(&cle);
    let copies: Vec<&Signe> = voulu.iter().chain(&confirme).chain(&servi).collect();
    let base = voulu::le_plus_recent(&copies);
    if let Err(e) = &voulu {
        ligne(sortie, &format!("ATTENTION. {}", e.message));
    } else if voulu.as_ref().ok() != base {
        ligne(sortie, &voulu_vieux().message);
    }
    if let Some(b) = base.filter(|b| voulu.as_ref().ok() != Some(*b)) {
        let retraits = if b.index.retraits.is_empty() { "aucun".to_owned() } else { voulu::nommes(&b.index.retraits) };
        ligne(
            sortie,
            &format!("Je pars de la copie du {}. Ses retraits : {retraits}.", releve::instant(b.index.genere)),
        );
    }
    let genere = a.heure.dater(base.map(|b| &b.index), true)?;
    // Le registre d'ici et les index signés, rien d'autre : la forge n'est pas de confiance.
    let connus = copies.iter().fold(Modules::lire(&a.accords)?, |c, s| c.avec(&s.index));
    let (neuf, dit) = voulu::retirer(&copies, &Accords::lire(&a.accords)?, &connus, &d, genere)?;
    bibliotheque::poser(&a.sortie, &neuf)?;
    ligne(sortie, &dit);
    Ok(0)
}

fn commande_catalogue_deposer(a: &ArgsCatalogueDeposer, sortie: &mut impl Write) -> Resultat<i32> {
    if !id_valide(&a.id) {
        return Err(ErreurCli::appel("Il faut un identifiant de plugin."));
    }
    // Une seule ligne, le message du commit : le script la donne à git.
    ligne(sortie, &voulu::deposer_retraits(&a.depot, &a.index.lire()?.index, &a.id)?);
    Ok(0)
}

fn commande_catalogue_rafraichir(a: &ArgsCatalogueRafraichir, sortie: &mut impl Write) -> Resultat<i32> {
    let v = a.index.lire()?;
    bibliotheque::poser(&a.sortie, &voulu::redater(&v, a.heure.dater(Some(&v.index), false)?)?)?;
    ligne(sortie, "L'index voulu, date neuve.");
    Ok(0)
}

fn commande_catalogue_vouloir(a: &ArgsCatalogueVouloir, sortie: &mut impl Write) -> Resultat<i32> {
    // Les copies d'ici se relisent avant que la clé soit lue.
    let cle = a.index.voulu.cle()?;
    let confirme = a.confirme.lire(&cle);
    let voulu = if a.urgent { voulu::lire(&a.index.voulu.voulu, &cle).ok() } else { a.index.lire()? };
    if !a.urgent && confirme.as_ref().is_some_and(|c| voulu.as_ref().is_none_or(|v| voulu::devance(c, v))) {
        return Err(voulu_vieux());
    }
    let mut avant: Vec<&Signe> = voulu.iter().collect();
    if a.urgent {
        avant.extend(&confirme);
    }
    let accords = Accords::lire(&a.accords)?;
    let privee = catalogue::lire_cle_privee(&secret()?)?;
    let s = voulu::signer_la_suite(octets(&a.neuf)?, &avant, &a.lever, &privee, &cle)?;
    // Avant l'index : ce qui a été signé un jour doit pouvoir être retiré un jour.
    let signes = avant.iter().copied().chain([&s]);
    signes.fold(Modules::lire(&a.accords)?, |c, s| c.avec(&s.index)).garder(&a.accords)?;
    voulu::ecrire(&a.index.voulu.voulu, &s)?;
    // Après, et avec les index d'avant : coupé ici, le prochain passage note ce qui manque.
    accords.user(&a.accords, &avant.iter().copied().chain([&s]).map(|s| &s.index).collect::<Vec<_>>())?;
    ligne(sortie, &format!("Décidé et gardé ici : index du {}.", releve::instant(s.index.genere)));
    Ok(0)
}

fn commande_catalogue_comparer(a: &ArgsCatalogueComparer, sortie: &mut impl Write) -> Resultat<i32> {
    let (voulu, cle) = (a.index.lire()?, a.index.cle()?);
    let confirme = a.confirme.lire(&cle);
    let mut patienter = patience(a.attente);
    let etat = loop {
        match servi::comparer(&voulu, confirme.as_ref(), servi::regarder(&a.site, &cle, &catalogue::ParCurl)) {
            servi::Etat::Autre(_) | servi::Etat::Muet(_) if patienter() => {}
            fini => break fini,
        }
    };
    let (code, dit) = match etat {
        servi::Etat::Attendu => (0, "Le site sert ce que j'ai publié.".to_owned()),
        servi::Etat::EnRetard => (0, "Le site sert encore mon envoi précédent.".to_owned()),
        servi::Etat::Autre(quoi) => (4, format!("Le site sert autre chose que ce que j'ai publié : {quoi}.")),
        servi::Etat::Muet(r) => (3, format!("Le site ne répond pas : {r}.")),
        servi::Etat::VouluVieux => return Err(voulu_vieux()),
    };
    ligne(sortie, &dit);
    Ok(code)
}

fn commande_catalogue_reprendre(a: &ArgsCatalogueReprendre, sortie: &mut impl Write) -> Resultat<i32> {
    let cle = a.index.cle()?;
    let confirme = a.confirme.lire(&cle);
    let servi = match servi::regarder(&a.site, &cle, &catalogue::ParCurl) {
        servi::Vu::Signe(s) => Some(*s),
        servi::Vu::Mauvais(r) => {
            ligne(sortie, &format!("Ce que le site sert ne vaut rien : {r}."));
            None
        }
        servi::Vu::Muet(r) => {
            return Err(ErreurCli::plugin(format!("Rien à reprendre, le site ne répond pas : {r}.")));
        }
    };
    let copies: Vec<&Signe> = servi.iter().chain(&confirme).collect();
    let forge = match a.depot.as_ref().and_then(|d| std::fs::read_to_string(d.join("retraits.toml")).ok()) {
        Some(t) => catalogue::lire_retraits(&t, i64::MAX)?,
        None => Vec::new(),
    };
    if let Some(e) = &a.empreinte {
        // Celle qu'on nomme, pas forcément la plus récente : un refus doit dire pourquoi.
        let s = copies.iter().find(|s| voulu::empreinte_de(s) == *e).copied().or(voulu::le_plus_recent(&copies));
        let s = s.ok_or_else(|| ErreurCli::plugin("Rien à reprendre : ni le site ni ce Mac n'ont d'index signé."))?;
        voulu::reprendre(&a.index.voulu, s, confirme.as_ref(), &forge, e, &cle)?;
        ligne(sortie, &format!("L'index voulu repart de celui du {}.", releve::instant(s.index.genere)));
        return Ok(0);
    }
    let s = voulu::le_plus_recent(&copies)
        .ok_or_else(|| ErreurCli::plugin("Rien à reprendre : ni le site ni ce Mac n'ont d'index signé."))?;
    if servi.as_ref().is_some_and(|v| v.index.genere < s.index.genere) {
        ligne(sortie, "Le site sert un index plus ancien que le dernier confirmé ici. Je montre celui d'ici.");
    }
    ligne(sortie, &format!("L'index signé le plus récent date du {}.", releve::instant(s.index.genere)));
    for f in &s.index.fiches {
        ligne(sortie, &format!("  plugin : {} {} par {}", f.id, f.version, f.auteur));
    }
    if s.index.retraits.is_empty() {
        ligne(sortie, "  AUCUN RETRAIT. Si tu te souviens d'en avoir fait un, ce n'est pas le dernier index : ne repars pas de lui.");
    }
    for r in &s.index.retraits {
        ligne(sortie, &format!("  retrait : {} {}, {}", r.id, voulu::versions(r).join(", "), r.raison.fr));
    }
    let perdus = voulu::manquants(&forge, &s.index.retraits);
    if !perdus.is_empty() {
        ligne(sortie, &format!("  ATTENTION, la forge porte des retraits que cet index n'a pas : {}.", voulu::nommes(&perdus)));
    }
    let confirmes = confirme.as_ref().map_or(&[][..], |c| &c.index.retraits);
    for (qui, retraits) in [("le dernier index confirmé ici", confirmes), ("la forge", &forge)] {
        for m in modules::absentes(retraits, &s.index.retraits) {
            ligne(sortie, &format!("  ATTENTION, {qui} porte une empreinte retirée que cet index n'a pas : {m}."));
        }
    }
    ligne(sortie, &format!("Pour en repartir, seulement si c'est bien le dernier : reprendre {}", voulu::empreinte_de(s)));
    Ok(0)
}

fn commande_catalogue_envoyer(a: &ArgsCatalogueEnvoyer, sortie: &mut impl Write) -> Resultat<i32> {
    let contenu = octets(&a.fichier)?;
    let envoi = match &a.cle_publique {
        Some(c) => Envoi::index(&contenu, &catalogue::lire_cle_publique(c)?)?,
        None => Envoi::module(&contenu)?,
    };
    // Le contenu est jugé avant que le jeton soit lu.
    envoi.envoyer(&a.fichier, &a.espace, &secret()?)?;
    ligne(sortie, &format!("Envoyé : {}", envoi.nom()));
    Ok(0)
}

fn commande_catalogue_servi(a: &ArgsCatalogueServi, sortie: &mut impl Write) -> Resultat<i32> {
    let valeur = a.attendu.as_deref().map(octets).transpose()?;
    let cle = catalogue::lire_cle_publique(&a.cle_publique)?;
    let vu = match a.memoire.as_deref().filter(|c| c.exists()) {
        Some(c) => Some(Signe::de_la_valeur(&octets(c)?, &cle).map_err(|r| {
            ErreurCli::plugin(format!(
                "La mémoire de la sonde ({}) est abîmée : {r}. Ne l'efface qu'après avoir lancé `rafraichir` sur le Mac qui publie.",
                c.display()
            ))
        })?),
        None => None,
    };
    let attendu = Attendu {
        valeur: valeur.as_deref(),
        dernier_vu: vu.as_ref().map(|s| &s.index),
        age: a.age_max.map(|j| (j, maintenant())),
    };
    let s = servi::controler(&a.site, &cle, &catalogue::ParCurl, &attendu, &mut patience(a.attente))?;
    for c in a.memoire.iter().chain(&a.confirme) {
        voulu::poser_durable(c, &s.valeur())?;
    }
    if a.modules {
        servi::presence(&s.index, &catalogue::ParCurl)?;
    }
    ligne(
        sortie,
        &format!(
            "Servi et vérifié : index du {}, {} plugin(s), {} retrait(s).",
            releve::instant(s.index.genere),
            s.index.fiches.len(),
            s.index.retraits.len()
        ),
    );
    Ok(0)
}

/// Lance la commande demandée par `args` (le premier est le nom du programme). Rend le code de sortie.
pub fn executer<I, T>(args: I, sortie: &mut impl Write, erreur: &mut impl Write) -> i32
where
    I: IntoIterator<Item = T>,
    T: Into<OsString> + Clone,
{
    let args: Vec<OsString> = args.into_iter().map(Into::into).collect();
    langue::regler(&args);
    let mut commande = Cli::command();
    if langue::anglais() {
        commande = aide::en_anglais(commande);
    }
    let cli = match commande.try_get_matches_from(args).and_then(|m| Cli::from_arg_matches(&m)) {
        Ok(c) => c,
        Err(e) => {
            // `--help` et `--version` sortent par ici avec le code 0 et leur texte sur la sortie standard.
            let texte = e.to_string();
            let code = e.exit_code();
            let _ = if e.use_stderr() { write!(erreur, "{texte}") } else { write!(sortie, "{texte}") };
            return code;
        }
    };
    let resultat = match &cli.commande {
        Commande::Init(a) => commande_init(a, sortie),
        Commande::Validate(a) => commande_validate(a, sortie),
        Commande::Build(a) => commande_build(a, sortie),
        Commande::Run(a) => commande_run(a, sortie),
        Commande::Render(a) => commande_render(a, sortie),
        Commande::Install(a) => {
            installer::dossier_des_plugins().and_then(|racine| installer_dans(a, &racine, sortie))
        }
        Commande::Mcp => {
            let entree = std::io::stdin().lock();
            return mcp::servir(entree, sortie, &mcp::Serveur::de_la_machine());
        }
        Commande::Theme(ArgsTheme { action: ActionTheme::Verifier(a) }) => commande_theme_verifier(a, sortie),
        Commande::Gabarit(ArgsGabarit { action: ActionGabarit::Verifier(a) }) => commande_gabarit_verifier(a, sortie),
        Commande::Catalogue(ArgsCatalogue { action }) => match action {
            ActionCatalogue::Verifier(a) => commande_catalogue_verifier(a, sortie),
            ActionCatalogue::Indexer(a) => commande_catalogue_indexer(a, sortie),
            ActionCatalogue::Signer(a) => commande_catalogue_signer(a, sortie),
            ActionCatalogue::Demande(a) => commande_catalogue_demande(a, sortie),
            ActionCatalogue::Depot(a) => commande_catalogue_depot(a, sortie),
            ActionCatalogue::Failles(a) => commande_catalogue_failles(a, sortie),
            ActionCatalogue::Reponse(a) => commande_catalogue_reponse(a, sortie),
            ActionCatalogue::Constat(a) => commande_catalogue_constat(a, sortie),
            ActionCatalogue::Relever(a) => commande_catalogue_relever(a, sortie),
            ActionCatalogue::Accepter(a) => commande_catalogue_accepter(a, sortie),
            ActionCatalogue::Jeter(a) => commande_catalogue_jeter(a, sortie),
            ActionCatalogue::Composer(a) => commande_catalogue_composer(a, sortie),
            ActionCatalogue::Retirer(a) => commande_catalogue_retirer(a, sortie),
            ActionCatalogue::Deposer(a) => commande_catalogue_deposer(a, sortie),
            ActionCatalogue::Rafraichir(a) => commande_catalogue_rafraichir(a, sortie),
            ActionCatalogue::Vouloir(a) => commande_catalogue_vouloir(a, sortie),
            ActionCatalogue::Envoyer(a) => commande_catalogue_envoyer(a, sortie),
            ActionCatalogue::Comparer(a) => commande_catalogue_comparer(a, sortie),
            ActionCatalogue::Servi(a) => commande_catalogue_servi(a, sortie),
            ActionCatalogue::Reprendre(a) => commande_catalogue_reprendre(a, sortie),
        },
    };
    match resultat {
        Ok(code) => code,
        Err(e) => {
            let _ = writeln!(erreur, "{}", e.message);
            e.code
        }
    }
}
