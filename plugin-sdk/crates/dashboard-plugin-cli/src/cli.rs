//! Les sept commandes (`init`, `validate`, `build`, `run`, `render`, `theme verifier`, `gabarit verifier`). `executer`
//! prend ses arguments et ses deux sorties : tout se joue dans les tests sans lancer de processus (sauf `build`, qui
//! lance cargo). Codes de sortie : 0 tout va bien ; 1 le plugin est refusé (manifeste, réponse, lancement, fraîcheur,
//! action) ; 2 la commande est mal appelée, ou un fichier, ou le Dashboard, ne répond pas.

use std::ffi::OsString;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::Duration;

use clap::{Args, Parser, Subcommand};
use dashboard_plugin::{Composant, Forme};

use dashboard_plugin::manifeste::Transport;

use crate::boite::{self, BilanBoite, DemandeBoite};
use crate::chemins::{self, Plugin};
use crate::construire::{self, DemandeConstruction};
use crate::erreur::{ErreurCli, Resultat};
use crate::fuseau::ZoneDemandee;
use crate::init::{self, DemandeInit, Modele};
use crate::render::{self, DemandeRendu, Temporaire, Theme};
use crate::{catalogue, lecture, rapport, run};
use std::io::Read;

/// Les plugins du Dashboard : créer, vérifier, lancer, voir.
#[derive(Debug, Parser)]
#[command(name = "dashboard-plugin", version, about, propagate_version = true)]
pub struct Cli {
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
    /// Télécharge le module d'une fiche, compare son empreinte, valide son manifeste, le juge dans la boîte et dit le
    /// diff des capacités avec l'index précédent. Refuse une archive.
    Verifier(ArgsCatalogueVerifier),
    /// Vérifie toutes les fiches d'un dossier et écrit `index.json`.
    Indexer(ArgsCatalogueIndexer),
    /// Signe un `index.json` (ed25519, signature détachée en base64). La clé vient d'un fichier ou de l'entrée standard.
    Signer(ArgsCatalogueSigner),
}

/// `catalogue verifier`.
#[derive(Debug, Args)]
pub struct ArgsCatalogueVerifier {
    /// La fiche source (`plugins/<id>.toml`), ou son adresse https.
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
    /// L'index publié jusqu'ici : chaque version doit monter, et le diff des capacités est dit.
    #[arg(long)]
    pub precedent: Option<PathBuf>,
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
    #[arg(long)]
    pub nom: Option<String>,
    /// Ce que le plugin dessine : stat, list, status, gauge ou text.
    #[arg(long, default_value = "stat", value_parser = lire_composant)]
    pub composant: Composant,
    /// Les formes, la préférée d'abord, séparées par des virgules (small, medium, wide, tall, large, full).
    #[arg(long, value_delimiter = ',', value_parser = lire_forme)]
    pub formes: Vec<Forme>,
    /// D'où vient la réponse : `exec` (un programme), `fichier` (un fichier qu'on tient à jour) ou `wasm` (un module
    /// Rust que la boîte du Dashboard rend).
    #[arg(long, default_value = "exec", value_parser = lire_modele)]
    pub transport: Modele,
    /// Le dossier du crate dashboard-plugin-pdk (plugin wasm) ; par défaut celui du SDK qui contient ce programme.
    #[arg(long)]
    pub pdk: Option<PathBuf>,
    /// Écrase les fichiers qui existent.
    #[arg(long)]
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
}

/// Ce qu'un exemplaire d'un plugin wasm reçoit, et d'où viennent ses lectures (`run`, `render`).
#[derive(Debug, Args)]
pub struct ArgsBoite {
    /// Un réglage de l'exemplaire, `cle=valeur` (répétable) ; sans lui, le défaut du manifeste.
    #[arg(long = "reglage", value_name = "CLE=VALEUR")]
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
    #[arg(long)]
    pub reponse: Option<PathBuf>,
    /// L'instant jugé, en secondes depuis 1970 (pour juger la fraîcheur d'une réponse gardée).
    #[arg(long)]
    pub maintenant: Option<i64>,
}

/// `run`.
#[derive(Debug, Args)]
pub struct ArgsRun {
    /// Le dossier du plugin, ou son plugin.json.
    pub plugin: PathBuf,
    /// Le délai, en secondes (10 sur le Dashboard). Un module wasm a les bornes de la boîte (30 s en tout).
    #[arg(long, default_value_t = 10, value_parser = clap::value_parser!(u64).range(1..=120))]
    pub delai: u64,
    /// Écrit aussi la réponse brute, telle que le plugin l'a donnée.
    #[arg(long)]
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
    #[arg(long)]
    pub reponse: Option<PathBuf>,
    /// La forme à dessiner ; par défaut la première du manifeste.
    #[arg(long, value_parser = lire_forme)]
    pub forme: Option<Forme>,
    /// clair ou sombre.
    #[arg(long, default_value = "clair", value_parser = lire_theme)]
    pub theme: Theme,
    /// L'instant jugé (secondes depuis 1970) ; par défaut celui de la réponse. Un instant tardif montre le plugin muet.
    #[arg(long)]
    pub maintenant: Option<i64>,
    /// Le PNG à écrire ; par défaut `<id>-<forme>-<theme>.png` dans le dossier courant.
    #[arg(long)]
    pub sortie: Option<PathBuf>,
    /// Le binaire du Dashboard ; sinon la variable ATELIER_DASHBOARD_BIN, sinon l'app installée.
    #[arg(long)]
    pub hote: Option<PathBuf>,
    /// Plugin wasm sans --reponse : réglages, exemplaire, réponses enregistrées.
    #[command(flatten)]
    pub boite: ArgsBoite,
}

fn lire_composant(s: &str) -> Result<Composant, String> {
    Composant::depuis_str(s).ok_or_else(|| {
        format!("« {s} » n'est pas un composant ({}).", Composant::TOUS.map(Composant::as_str).join(", "))
    })
}

fn lire_forme(s: &str) -> Result<Forme, String> {
    Forme::depuis_str(s)
        .ok_or_else(|| format!("« {s} » n'est pas une forme ({}).", Forme::TOUTES.map(Forme::as_str).join(", ")))
}

fn lire_modele(s: &str) -> Result<Modele, String> {
    match s {
        "exec" => Ok(Modele::Exec),
        "fichier" | "file" => Ok(Modele::Fichier),
        "wasm" => Ok(Modele::Wasm),
        autre => Err(format!("« {autre} » n'est pas un modèle (exec, fichier ou wasm).")),
    }
}

fn lire_theme(s: &str) -> Result<Theme, String> {
    match s {
        "clair" => Ok(Theme::Clair),
        "sombre" => Ok(Theme::Sombre),
        autre => Err(format!("« {autre} » n'est pas un thème (clair ou sombre).")),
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

fn commande_init(a: &ArgsInit, sortie: &mut impl Write) -> Resultat<i32> {
    let ecrits = init::initialiser(&DemandeInit {
        dossier: a.dossier.clone(),
        id: a.id.clone(),
        nom: a.nom.clone(),
        composant: a.composant,
        formes: a.formes.clone(),
        modele: a.transport,
        pdk: a.pdk.clone(),
        forcer: a.forcer,
    })?;
    ligne(sortie, &format!("Plugin créé dans « {} » :", a.dossier.display()));
    let racine = std::path::absolute(&a.dossier).unwrap_or_else(|_| a.dossier.clone());
    for f in &ecrits {
        let nom = f.strip_prefix(&racine).map_or_else(|_| f.display().to_string(), |r| r.display().to_string());
        ligne(sortie, &format!("  {nom}"));
    }
    let d = a.dossier.display();
    ligne(sortie, "");
    if a.transport == Modele::Wasm {
        ligne(sortie, &format!("Ensuite : `dashboard-plugin build {d}`, puis `run {d}`, puis `render {d}`."));
        ligne(sortie, &format!("Il faut Rust et sa cible des modules : `rustup target add {}`.", construire::CIBLE));
    } else {
        ligne(sortie, &format!("Ensuite : `dashboard-plugin validate {d}`, puis `run {d}`, puis `render {d}`."));
    }
    if a.transport == Modele::Fichier {
        ligne(
            sortie,
            "Le fichier reponse.json vieillit : relance ecrire.sh (à la main, par cron ou un LaunchAgent) à chaque relecture.",
        );
    }
    ligne(
        sortie,
        "Pour l'installer : copie le dossier dans le dossier des plugins du Dashboard, puis Réglages > Plugins.",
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
        return Err(ErreurCli::plugin(format!(
            "{} action(s) demandée(s) ne sont pas permises par le manifeste : le Dashboard ne les ouvrirait pas.",
            rapport.actions_refusees
        )));
    }
    if rapport.objets_refuses > 0 {
        return Err(ErreurCli::plugin(format!(
            "{} objet(s) riche(s) citent une commande que le manifeste refuse : le Dashboard les dessinerait sans geste.",
            rapport.objets_refuses
        )));
    }
    Ok(())
}

fn commande_validate(a: &ArgsValidate, sortie: &mut impl Write) -> Resultat<i32> {
    let (_, manifeste, dossier) = charger(&a.plugin)?;
    for l in rapport::manifeste(&manifeste, &dossier) {
        ligne(sortie, &l);
    }
    ligne(sortie, "Manifeste valide.");
    let Some(chemin) = &a.reponse else { return Ok(0) };
    let octets = lecture::octets_de(chemin)?;
    let r = lecture::reponse(&octets, &manifeste)?;
    ligne(sortie, "");
    let rapport = rapport::reponse(&r, &manifeste, a.maintenant.unwrap_or_else(maintenant), a.maintenant.is_some());
    dire_rapport(sortie, &rapport);
    refus_du_rapport(&rapport)?;
    if rapport.juge && !rapport.frais {
        return Err(ErreurCli::plugin(
            "La réponse n'est pas fraîche à l'instant demandé : le Dashboard grise ce plugin.",
        ));
    }
    ligne(sortie, "Réponse valide.");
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
        Err(ErreurCli::appel(format!(
            "--reglage, --exemplaire, --reponses, --horloge, --decalage et --fuseau ne servent qu'aux plugins wasm ; \
             celui-ci est un plugin {}.",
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
    })
}

fn dire_bilan(sortie: &mut impl Write, b: &BilanBoite) {
    ligne(
        sortie,
        &format!(
            "Rendu dans la boîte en {} ms (calcul {} ms, {} lecture(s), {} octets).",
            b.duree.as_millis(),
            b.calcul.as_millis(),
            b.lectures.len(),
            b.octets.len()
        ),
    );
    ligne(sortie, &format!("Configuration reçue : {}", b.configuration));
    for (i, l) in b.lectures.iter().enumerate() {
        ligne(sortie, &l.ligne(i + 1));
    }
    for j in &b.journal {
        ligne(sortie, &format!("  journal : {j}"));
    }
}

fn commande_run(a: &ArgsRun, sortie: &mut impl Write) -> Resultat<i32> {
    let (plugin, manifeste, dossier) = charger(&a.plugin)?;
    refuser_boite_hors_wasm(&a.boite, &manifeste)?;
    let r = if est_wasm(&manifeste) {
        let b = rendre_wasm(&a.boite, &manifeste, &dossier)?;
        if a.brut {
            ligne(sortie, String::from_utf8_lossy(&b.octets).trim_end());
            ligne(sortie, "");
        }
        // Les lectures et le journal d'abord : quand le contrat refuse la réponse, l'auteur voit ce qui l'a produite.
        dire_bilan(sortie, &b);
        lecture::reponse(&b.octets, &manifeste)?
    } else {
        let lu = run::lire_transport(&manifeste, &dossier, Duration::from_secs(a.delai))?;
        if a.brut {
            ligne(sortie, String::from_utf8_lossy(&lu.octets).trim_end());
            ligne(sortie, "");
        }
        let r = lecture::reponse(&lu.octets, &manifeste)?;
        ligne(
            sortie,
            &format!("Lu en {} ms ({}, {} octets).", lu.duree.as_millis(), plugin.manifeste.display(), lu.octets.len()),
        );
        r
    };
    // À l'heure fixe, la réponse se juge à cette heure-là : celle du Mac la dirait du futur, ou périmée.
    let rapport = rapport::reponse(&r, &manifeste, a.boite.horloge.unwrap_or_else(maintenant), true);
    dire_rapport(sortie, &rapport);
    refus_du_rapport(&rapport)?;
    if !rapport.frais {
        return Err(ErreurCli::plugin(if a.boite.horloge.is_some() {
            "La réponse qu'on vient de lire n'est pas fraîche : generated_at_epoch doit être l'heure de la mesure, celle \
             que le plugin lit (--horloge)."
        } else {
            "La réponse qu'on vient de lire n'est pas fraîche : generated_at_epoch doit être l'heure de la mesure, sur l'horloge de ce Mac."
        }));
    }
    Ok(0)
}

fn commande_render(a: &ArgsRender, sortie: &mut impl Write) -> Resultat<i32> {
    let (plugin, manifeste, dossier) = charger(&a.plugin)?;
    if let Some(f) = a.forme
        && !manifeste.formes.contains(&f)
    {
        let declarees = manifeste.formes.iter().map(|f| f.as_str()).collect::<Vec<_>>().join(", ");
        return Err(ErreurCli::plugin(format!(
            "Ce plugin ne déclare pas la forme « {} » ; il déclare : {declarees}.",
            f.as_str()
        )));
    }
    refuser_boite_hors_wasm(&a.boite, &manifeste)?;
    // La réponse est vérifiée ICI, avant de lancer l'hôte : un refus du contrat se dit sans rien ouvrir.
    let octets = match &a.reponse {
        Some(chemin) => lecture::octets_de(chemin)?,
        None if est_wasm(&manifeste) => rendre_wasm(&a.boite, &manifeste, &dossier)?.octets,
        None => run::lire_transport(&manifeste, &dossier, Duration::from_secs(10))?.octets,
    };
    lecture::reponse(&octets, &manifeste)?;
    let temporaire = Temporaire::ecrire(&octets)?;

    let forme = a.forme.or_else(|| manifeste.formes.first().copied()).map_or("?", Forme::as_str);
    let nom = format!("{}-{forme}-{}.png", manifeste.id, a.theme.as_str());
    let png = std::path::absolute(a.sortie.clone().unwrap_or_else(|| PathBuf::from(nom)))
        .map_err(|e| ErreurCli::appel(format!("Chemin de sortie illisible : {e}.")))?;
    let hote = render::choisir_hote(a.hote.as_deref(), std::env::var_os(render::VARIABLE_HOTE));
    render::rendre(&DemandeRendu {
        manifeste: &plugin.manifeste,
        reponse: temporaire.chemin(),
        forme: a.forme,
        theme: a.theme,
        maintenant: a.maintenant,
        sortie: &png,
        hote: &hote,
    })?;
    ligne(sortie, &format!("Carte dessinée : {}", png.display()));
    Ok(0)
}

fn commande_build(a: &ArgsBuild, sortie: &mut impl Write) -> Resultat<i32> {
    let (plugin, manifeste, _) = charger(&a.plugin)?;
    let c = construire::construire(&DemandeConstruction {
        manifeste: &manifeste,
        dossier: &plugin.dossier,
        hors_ligne: a.hors_ligne,
    })?;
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

fn precedent(chemin: Option<&PathBuf>) -> Resultat<Option<dashboard_plugin::catalogue::Index>> {
    chemin.map(|c| catalogue::lire_index(c)).transpose()
}

fn commande_catalogue_verifier(a: &ArgsCatalogueVerifier, sortie: &mut impl Write) -> Resultat<i32> {
    let source = catalogue::charger_fiche_source(&a.fiche, &catalogue::ParCurl)?;
    let avant = precedent(a.precedent.as_ref())?;
    let v = catalogue::verifier_fiche(&source, &catalogue::ParCurl, avant.as_ref(), true)?;
    for l in catalogue::rapport(&v) {
        ligne(sortie, &l);
    }
    ligne(sortie, "Fiche valide : la demande de fusion peut être relue.");
    Ok(0)
}

fn commande_catalogue_indexer(a: &ArgsCatalogueIndexer, sortie: &mut impl Write) -> Resultat<i32> {
    let avant = precedent(a.precedent.as_ref())?;
    let (index, verifications) = catalogue::indexer(
        &a.dossier,
        a.genere.unwrap_or_else(maintenant),
        &catalogue::ParCurl,
        avant.as_ref(),
        true,
    )?;
    for v in &verifications {
        for l in catalogue::rapport(v) {
            ligne(sortie, &l);
        }
        ligne(sortie, "");
    }
    std::fs::write(&a.sortie, index.en_json()).map_err(|e| ErreurCli::ecriture(&a.sortie, &e))?;
    ligne(sortie, &format!("Index écrit : {} ({} plugin(s)). Signe-le ensuite : `catalogue signer`.", a.sortie.display(), index.fiches.len()));
    Ok(0)
}

fn commande_catalogue_signer(a: &ArgsCatalogueSigner, sortie: &mut impl Write) -> Resultat<i32> {
    let octets = std::fs::read(&a.index).map_err(|e| ErreurCli::lecture(&a.index, &e))?;
    // On ne signe que ce que l'app lira : un index refusé ne reçoit jamais de signature.
    dashboard_plugin::catalogue::Index::depuis_json(&octets)
        .map_err(|e| ErreurCli::plugin(format!("L'index est refusé, il n'est pas signé : {e}.")))?;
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

/// Lance la commande demandée par `args` (le premier est le nom du programme). Rend le code de sortie.
pub fn executer<I, T>(args: I, sortie: &mut impl Write, erreur: &mut impl Write) -> i32
where
    I: IntoIterator<Item = T>,
    T: Into<OsString> + Clone,
{
    let cli = match Cli::try_parse_from(args) {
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
        Commande::Theme(ArgsTheme { action: ActionTheme::Verifier(a) }) => commande_theme_verifier(a, sortie),
        Commande::Gabarit(ArgsGabarit { action: ActionGabarit::Verifier(a) }) => commande_gabarit_verifier(a, sortie),
        Commande::Catalogue(ArgsCatalogue { action }) => match action {
            ActionCatalogue::Verifier(a) => commande_catalogue_verifier(a, sortie),
            ActionCatalogue::Indexer(a) => commande_catalogue_indexer(a, sortie),
            ActionCatalogue::Signer(a) => commande_catalogue_signer(a, sortie),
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
