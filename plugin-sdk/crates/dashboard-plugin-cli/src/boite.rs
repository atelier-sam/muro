//! `run` d'un plugin `wasm` : le module rendu dans la MÊME boîte que l'app (`dashboard-plugin-hote`, mêmes bornes :
//! 2 s de calcul, 30 s en tout, 32 Mo, seize lectures), avec la configuration qu'un exemplaire recevrait
//! (`ExemplairePlugin.entreeExec`) et des lectures jugées par les règles de l'app (`lectures`).
//!
//! Les phrases d'un échec sont celles de la carte (`EchecBoite.phrase`, `ProtocoleBoite.swift`) : ce que l'auteur lit
//! ici est ce que la personne lirait sur son mur.

use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use dashboard_plugin::MethodeLecture;
use dashboard_plugin::adresse::AdresseReglee;
use dashboard_plugin::lecture_declaree::id_demande;
use dashboard_plugin::manifeste::{Manifeste, Transport};
use dashboard_plugin::point::MUSIQUE_SOURCE;
use dashboard_plugin::reglage::{Reglage, TypeReglage};
use dashboard_plugin::texte;
use dashboard_plugin_hote::{
    Abandon, Echec, EchecHttp, ErreurPlugin, FinRendu, Horloge, Moteur, ReponseHttp, Reseau, bornes, empreinte,
    rendre_a,
};
use serde_json::Value;

use crate::cli::maintenant;
use crate::collecte::{Collecte, PHRASE_ADRESSE_RECOPIEE};
use crate::dit;
use crate::erreur::{ErreurCli, Resultat};
use crate::fuseau::{self, ZoneDemandee};
use crate::lectures::{self, Enregistree, Garde};

/// L'exemplaire rendu quand on n'en nomme pas : celui que le Dashboard crée à l'installation.
pub const EXEMPLAIRE_PRINCIPAL: &str = "principal";

/// Ce qu'on demande à la boîte.
#[derive(Debug, Clone)]
pub struct DemandeBoite<'a> {
    /// Le manifeste du plugin.
    pub manifeste: &'a Manifeste,
    /// Son dossier.
    pub dossier: &'a str,
    /// L'exemplaire rendu.
    pub exemplaire: &'a str,
    /// Les réglages saisis (`--reglage cle=valeur`), dans l'ordre de la ligne de commande.
    pub saisies: &'a [String],
    /// Les réponses enregistrées (`--reponses`) ; sans elles, les lectures partent vraiment.
    pub reponses: Option<&'a Path>,
    /// L'heure que lit le plugin (`--horloge`, secondes depuis 1970) ; sans elle, celle du Mac.
    pub horloge: Option<i64>,
    /// Le fuseau que lit le plugin (`--fuseau`, `--decalage`) ; sans eux, celui du Mac.
    pub zone: ZoneDemandee,
    /// Les jetons peuvent-ils être lus dans l'environnement (`DASHBOARD_SECRET_…`) ? Jamais pour le serveur MCP : un agent
    /// n'a pas à faire partir le jeton d'une personne.
    pub jetons: bool,
}

impl DemandeBoite<'_> {
    /// L'horloge du rendu. Le fuseau est une TABLE de changements d'heure autour de l'instant du rendu (`--horloge`, ou
    /// maintenant), comme celle que l'app envoie : une heure fixe de l'autre côté d'un changement d'heure a le décalage
    /// qu'avait la pendule ce jour-là.
    fn horloge(&self) -> Resultat<Horloge> {
        let rendu_s = self.horloge.unwrap_or_else(maintenant);
        let fuseau = fuseau::construire(&self.zone, rendu_s)?;
        Ok(match self.horloge {
            Some(epoque_s) => Horloge::Fixe { epoque_s, fuseau },
            None => Horloge::Mac { fuseau },
        })
    }
}

/// Une lecture du rendu, pour le rapport : jamais un en-tête rempli (il porte le jeton), seulement les NOMS.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LectureVue {
    /// L'adresse demandée.
    pub url: String,
    /// Les en-têtes nommés par le module.
    pub entetes: Vec<String>,
    /// L'issue, en mots (« 200, 1 834 octets », « refusée : … »).
    pub issue: String,
}

impl LectureVue {
    /// La lecture en une ligne du rapport, numérotée à partir de 1.
    #[must_use]
    pub fn ligne(&self, numero: usize) -> String {
        let entetes =
            if self.entetes.is_empty() { String::new() } else { format!(" [en-têtes : {}]", self.entetes.join(", ")) };
        // Une lecture déclarée n'est pas forcément un GET, et ses en-têtes sont ceux du manifeste : son nom suffit.
        let quoi = match id_demande(&self.url) {
            Some(id) => dit!("lecture déclarée {id}", "declared read {id}"),
            None => format!("GET {}{entetes}", self.url),
        };
        format!("  {numero}. {quoi} → {}", self.issue)
    }
}

/// La phrase d'un rendu qui n'a pas abouti, suivie de ce qui l'explique : la dernière ligne du journal (comme sur le
/// mur), puis les lectures faites. Sans elles, l'auteur ne saurait pas laquelle de ses entités a répondu 500.
fn avec_contexte(phrase: String, journal: Option<&str>, lectures: &[LectureVue]) -> String {
    let mut texte = phrase;
    if let Some(l) = journal {
        texte.push_str(&dit!("\nDernière ligne du journal : ", "\nLast log line: "));
        texte.push_str(l);
    }
    if !lectures.is_empty() {
        texte.push_str(&dit!("\nLectures faites :", "\nRequests made:"));
        for (i, l) in lectures.iter().enumerate() {
            texte.push('\n');
            texte.push_str(&l.ligne(i + 1));
        }
    }
    texte
}

/// Les lignes du journal du module, sans aucune valeur de jeton de ce rendu (`run` les imprime).
fn masquer_lignes(collecte: &Collecte, lignes: &[String]) -> Vec<String> {
    lignes.iter().map(|l| collecte.masquer_texte(l)).collect()
}

/// Ce que la boîte a rendu.
#[derive(Debug, Clone)]
pub struct BilanBoite {
    /// La réponse JSON écrite par le module (l'appelant la juge par le contrat, comme l'app).
    pub octets: Vec<u8>,
    /// La durée totale.
    pub duree: Duration,
    /// Le calcul consommé.
    pub calcul: Duration,
    /// Les lectures, dans l'ordre.
    pub lectures: Vec<LectureVue>,
    /// Les lignes de journal du module.
    pub journal: Vec<String>,
    /// La configuration passée au module (elle ne porte jamais de jeton).
    pub configuration: String,
}

// MARK: - La configuration d'un exemplaire

/// Une valeur de réglage, telle que l'app la garde et la passe.
#[derive(Debug, Clone, PartialEq)]
enum ValeurReglage {
    Texte(String),
    Nombre(f64),
    Booleen(bool),
}

impl ValeurReglage {
    /// L'arbre JSON (`ValeurReglage.json` dans l'app) : un nombre entier reste un entier (`8123`, pas `8123.0`).
    fn json(&self) -> Value {
        match self {
            ValeurReglage::Texte(s) => Value::String(s.clone()),
            ValeurReglage::Booleen(b) => Value::Bool(*b),
            ValeurReglage::Nombre(n) => match entier(*n) {
                Some(i) => Value::from(i),
                None => serde_json::Number::from_f64(*n).map_or(Value::Null, Value::Number),
            },
        }
    }

    /// L'écriture dans un gabarit (`ValeurReglage.enTexte`).
    fn en_texte(&self) -> String {
        match self {
            ValeurReglage::Texte(s) => s.clone(),
            ValeurReglage::Booleen(b) => b.to_string(),
            ValeurReglage::Nombre(n) => entier(*n).map_or_else(|| n.to_string(), |i| i.to_string()),
        }
    }
}

/// Le nombre en entier quand il en est un (et tient sous 1e15, comme dans l'app).
#[allow(clippy::cast_possible_truncation, clippy::float_cmp, reason = "le test d'égalité EST la question posée")]
fn entier(n: f64) -> Option<i64> {
    // `then_some` calcule la conversion même quand la condition est fausse : sans danger, `as` sature (NaN → 0).
    (n.is_finite() && n == n.round() && n.abs() < 1e15).then_some(n as i64)
}

fn lire_valeur(r: &Reglage, brut: &str) -> Result<ValeurReglage, String> {
    match r.type_ {
        TypeReglage::Texte => Ok(ValeurReglage::Texte(brut.to_owned())),
        TypeReglage::Choix => {
            if r.choix.iter().any(|c| c == brut) {
                Ok(ValeurReglage::Texte(brut.to_owned()))
            } else {
                Err(dit!(
                    "« {brut} » n'est pas l'un des choix ({})",
                    "\"{brut}\" isn't one of the choices ({})",
                    r.choix.join(", ")
                ))
            }
        }
        TypeReglage::Adresse => {
            // Gardée comme la personne l'écrit, protocole compris ; elle doit se lire (`AdresseReglee.lire`).
            let rogne = brut.trim();
            if AdresseReglee::lire(rogne).is_some() {
                Ok(ValeurReglage::Texte(rogne.to_owned()))
            } else {
                Err(dit!(
                    "« {brut} » ne se lit pas comme une adresse (nas.local:8123 ou https://ha.exemple.fr)",
                    "\"{brut}\" isn't an address (nas.local:8123 or https://ha.example.com)"
                ))
            }
        }
        TypeReglage::Nombre => brut
            .trim()
            .replace(',', ".")
            .parse::<f64>()
            .ok()
            .filter(|n| n.is_finite())
            .map(ValeurReglage::Nombre)
            .ok_or_else(|| dit!("« {brut} » n'est pas un nombre", "\"{brut}\" isn't a number")),
        TypeReglage::Booleen => match brut.trim().to_ascii_lowercase().as_str() {
            "oui" | "true" | "1" => Ok(ValeurReglage::Booleen(true)),
            "non" | "false" | "0" => Ok(ValeurReglage::Booleen(false)),
            _ => Err(dit!("« {brut} » n'est ni oui ni non", "\"{brut}\" is neither true nor false")),
        },
    }
}

fn depuis_defaut(r: &Reglage) -> Option<ValeurReglage> {
    match (r.type_, r.defaut.as_ref()?) {
        (TypeReglage::Nombre, Value::Number(n)) => n.as_f64().map(ValeurReglage::Nombre),
        (TypeReglage::Booleen, Value::Bool(b)) => Some(ValeurReglage::Booleen(*b)),
        (_, Value::String(s)) => Some(ValeurReglage::Texte(s.clone())),
        _ => None,
    }
}

/// Les valeurs EFFECTIVES de l'exemplaire : la saisie, sinon le défaut du manifeste. Un réglage requis sans l'une ni
/// l'autre arrête tout, comme dans l'app (« un exemplaire ne se lance pas tant qu'un réglage requis n'a ni valeur ni
/// défaut »).
fn valeurs_effectives(m: &Manifeste, saisies: &[String]) -> Resultat<BTreeMap<String, ValeurReglage>> {
    let mut saisi: BTreeMap<&str, &str> = BTreeMap::new();
    for s in saisies {
        let Some((cle, valeur)) = s.split_once('=') else {
            return Err(ErreurCli::appel(dit!(
                "--reglage « {s} » : il faut cle=valeur.",
                "Setting \"{s}\": write key=value."
            )));
        };
        if !m.reglages.iter().any(|r| r.cle == cle) {
            let connus = m.reglages.iter().map(|r| r.cle.as_str()).collect::<Vec<_>>().join(", ");
            let connus = if connus.is_empty() { dit!("aucun", "none") } else { connus };
            return Err(ErreurCli::appel(dit!(
                "--reglage « {cle} » : ce plugin ne le déclare pas (réglages : {connus}).",
                "Setting \"{cle}\": this plugin doesn't declare it (settings: {connus})."
            )));
        }
        saisi.insert(cle, valeur);
    }
    let mut valeurs = BTreeMap::new();
    for r in &m.reglages {
        let valeur = match saisi.get(r.cle.as_str()) {
            Some(brut) => Some(
                lire_valeur(r, brut)
                    .map_err(|e| ErreurCli::appel(dit!("--reglage {} : {e}.", "Setting {}: {e}.", r.cle)))?,
            ),
            None => depuis_defaut(r),
        };
        match valeur {
            Some(v) => {
                valeurs.insert(r.cle.clone(), v);
            }
            None if r.requis => {
                return Err(ErreurCli::appel(dit!(
                    "Le réglage « {} » ({}) est requis et n'a pas de défaut : --reglage {}=…",
                    "Setting \"{}\" ({}) is required and has no default: give it a value ({}=…).",
                    r.cle,
                    r.libelle,
                    r.cle
                )));
            }
            None => {}
        }
    }
    Ok(valeurs)
}

/// La configuration passée à `rendre` : l'entrée d'un plugin `exec`, sans fin de ligne, clés triées. Un manifeste de
/// schéma 1 reçoit `{}`. Un manifeste qui LIT `musique.source@1` reçoit `"musique":{"lecture":null}`, comme du Dashboard
/// quand rien ne joue (V2 §2.4e) : la clé est toujours là pour lui, l'auteur voit la vraie forme.
fn configuration(m: &Manifeste, exemplaire: &str, valeurs: &BTreeMap<String, ValeurReglage>) -> String {
    if m.schema < 2 {
        return "{}".to_owned();
    }
    // Une adresse passe par son SITE seul, protocole écrit ou non : c'est ce qu'un module a toujours reçu.
    let site = |cle: &str, v: &ValeurReglage| match v {
        ValeurReglage::Texte(s) if m.reglages.iter().any(|r| r.cle == cle && r.type_ == TypeReglage::Adresse) => {
            AdresseReglee::lire(s).map(|a| Value::String(a.site()))
        }
        _ => None,
    };
    let reglages: BTreeMap<&str, Value> =
        valeurs.iter().map(|(k, v)| (k.as_str(), site(k, v).unwrap_or_else(|| v.json()))).collect();
    let mut arbre: BTreeMap<&str, Value> = BTreeMap::new();
    if m.points.lit(MUSIQUE_SOURCE) {
        arbre.insert("musique", serde_json::json!({ "lecture": null }));
    }
    arbre.insert("exemplaire", Value::String(exemplaire.to_owned()));
    arbre.insert("reglages", serde_json::to_value(reglages).unwrap_or(Value::Null));
    arbre.insert("schema", Value::from(m.schema));
    serde_json::to_string(&arbre).unwrap_or_else(|_| "{}".to_owned())
}

// MARK: - Le réseau de l'auteur

enum Source {
    Enregistrees(BTreeMap<String, Enregistree>),
    Vraies,
}

struct ReseauAuteur {
    jetons: bool,
    garde: Garde,
    source: Source,
    /// Les jetons posés par les lectures de CE rendu : le module n'en voit jamais la valeur, même renvoyée par son service
    /// (`collecte.rs`). Une collecte par rendu, comme `CollecteSecrets` côté app.
    collecte: Arc<Collecte>,
    /// Les lectures `POST` déjà parties pendant ce rendu, par leur adresse réservée (`lecture:etats`).
    posts: Mutex<BTreeSet<String>>,
    vues: Arc<Mutex<Vec<LectureVue>>>,
    journal: Arc<Mutex<Vec<String>>>,
}

/// Le jeton fictif d'une lecture ENREGISTRÉE : la réponse ne part nulle part, il n'y a rien à protéger ni à demander,
/// mais l'en-tête se forme et se juge comme pour de vrai.
const JETON_DES_ENREGISTREMENTS: &str = "jeton-des-reponses-enregistrees";

impl Reseau for ReseauAuteur {
    fn http_get(
        &mut self,
        _numero: u32,
        url: &str,
        entetes: &[String],
        echeance: Instant,
    ) -> Result<Result<ReponseHttp, EchecHttp>, Abandon> {
        if Instant::now() >= echeance {
            return Err(Abandon::EcheanceTotale);
        }
        let issue = self.lire(url, entetes, echeance);
        // Le rapport imprime l'adresse et l'issue : ce qui s'y recopie d'un jeton est masqué comme pour le module.
        let vue = LectureVue {
            url: self.collecte.masquer_texte(url),
            entetes: entetes.to_vec(),
            issue: self.collecte.masquer_texte(&dire_issue(&issue)),
        };
        self.vues.lock().unwrap_or_else(PoisonError::into_inner).push(vue);
        Ok(issue)
    }

    fn journal(&mut self, ligne: &str) {
        self.journal.lock().unwrap_or_else(PoisonError::into_inner).push(ligne.to_owned());
    }
}

impl ReseauAuteur {
    /// Une lecture, du jugement de la garde à la réponse masquée. Deux gardes contre l'écho d'un jeton (`collecte.rs`) :
    /// l'adresse qui en porte un n'est pas envoyée (avant les jetons de cette lecture, puis avec eux), et la réponse
    /// (corps et en-têtes) en est débarrassée avant d'arriver au module.
    fn lire(&self, url: &str, entetes: &[String], echeance: Instant) -> Result<ReponseHttp, EchecHttp> {
        // Avant tout : une adresse qui recopie un jeton déjà posé par ce rendu ne touche ni la garde ni le réseau.
        if self.collecte.adresse_contient_une_valeur(url) {
            return Err(EchecHttp::Refusee(PHRASE_ADRESSE_RECOPIEE.to_owned()));
        }
        let enregistre = matches!(self.source, Source::Enregistrees(_));
        // Le jeton est noté au moment où la garde le demande, c'est-à-dire APRÈS qu'elle a jugé le site.
        let jeton = |nom: &str| {
            let valeur = self
                .jetons
                .then(|| lectures::jeton_de_l_environnement(nom))
                .flatten()
                .or_else(|| enregistre.then(|| JETON_DES_ENREGISTREMENTS.to_owned()));
            if let Some(v) = &valeur {
                self.collecte.ajouter(v);
            }
            valeur
        };
        let requete = self.garde.demander(url, entetes, &jeton).map_err(EchecHttp::Refusee)?;
        // Un `POST` peut agir sur le serveur : une fois par rendu et par lecture (`PostsDuRendu` dans l'app).
        if requete.methode == MethodeLecture::Post
            && !self.posts.lock().unwrap_or_else(PoisonError::into_inner).insert(url.to_owned())
        {
            return Err(EchecHttp::Refusee(dit!(
                "cette lecture POST est déjà partie pendant ce rendu : une fois suffit",
                "this POST read has already been sent during this render: once is enough"
            )));
        }
        // Le jeton de CETTE lecture est maintenant noté : une adresse qui le porte est refusée avant d'être envoyée.
        if self.collecte.adresse_contient_une_valeur(&requete.url) {
            return Err(EchecHttp::Refusee(PHRASE_ADRESSE_RECOPIEE.to_owned()));
        }
        let reponse = match &self.source {
            // Une lecture déclarée s'enregistre sous l'adresse où elle part, ou sous celle que le module demande
            // (`lecture:etats`) quand le serveur importe peu.
            Source::Enregistrees(table) => match table.get(&requete.url).or_else(|| table.get(url)) {
                Some(e) => lectures::servir_enregistree(e),
                None => Err(EchecHttp::Refusee(format!(
                    "aucune réponse enregistrée pour cette adresse (--reponses) : {url}"
                ))),
            },
            Source::Vraies => lectures::lire_par_curl(&requete, lectures::attente_jusqu_a(echeance)),
        }?;
        Ok(self.collecte.masquer_reponse(reponse))
    }
}

fn dire_issue(issue: &Result<ReponseHttp, EchecHttp>) -> String {
    match issue {
        Ok(r) => dit!("{}, {} octets", "{}, {} bytes", r.statut, r.corps.len()),
        Err(EchecHttp::Refusee(raison)) => dit!("refusée : {raison}", "refused: {raison}"),
        Err(EchecHttp::Injoignable(raison)) => dit!("injoignable : {raison}", "unreachable: {raison}"),
        Err(EchecHttp::DelaiDepasse) => dit!("pas de réponse à temps", "no answer in time"),
        Err(EchecHttp::TropGrosse) => dit!("corps de plus de 1 Mo", "body over 1 MB"),
        Err(EchecHttp::Redirection(s)) => dit!("redirection {s}, jamais suivie", "redirect {s}, never followed"),
        Err(EchecHttp::TropDeLectures) => dit!("seize lectures déjà faites", "sixteen requests already made"),
    }
}

// MARK: - Le rendu

/// La phrase de la carte pour un échec de la boîte (`EchecBoite.phrase`).
#[must_use]
pub fn phrase_echec(e: &Echec) -> String {
    let suite = e
        .detail()
        .map(|d| texte::assainir_ligne(&d, 120))
        .filter(|d| !d.is_empty())
        .map(|d| format!(" ({d})"))
        .unwrap_or_default();
    match e {
        Echec::ModuleIllisible(_) => {
            dit!("Le module du plugin n'a pas pu être lu{suite}.", "The plugin's module couldn't be read{suite}.")
        }
        Echec::Empreinte => dit!(
            "Le module a changé depuis son approbation : il n'est pas lancé.",
            "The module changed since it was approved: it isn't run."
        ),
        Echec::ModuleInvalide(_) => {
            dit!(
                "Ce fichier n'est pas un module WebAssembly que la boîte sait lancer{suite}.",
                "This file isn't a WebAssembly module the sandbox can run{suite}."
            )
        }
        Echec::AccesRefuse(_) => dit!(
            "Le module demande un accès que la boîte ne donne pas{suite}.",
            "The module asks for access the sandbox doesn't give{suite}."
        ),
        Echec::VersionPlusRecente(_) => {
            dit!(
                "Le module est écrit pour une version plus récente du Dashboard{suite}.",
                "The module was written for a newer version of the app{suite}."
            )
        }
        Echec::Instanciation(_) => dit!("Le module n'a pas pu démarrer{suite}.", "The module couldn't start{suite}."),
        Echec::EcheanceCalcul => dit!(
            "Le plugin a calculé plus de 2 s : il a été arrêté.",
            "The plugin computed for more than 2 s: it was stopped."
        ),
        Echec::EcheanceTotale => {
            dit!(
                "Le plugin n'a pas fini en {} s : il a été arrêté.",
                "The plugin didn't finish within {} s: it was stopped.",
                bornes::DUREE_TOTALE.as_secs()
            )
        }
        Echec::Memoire => dit!(
            "Le plugin a demandé plus de 32 Mo de mémoire : il a été arrêté.",
            "The plugin asked for more than 32 MB of memory: it was stopped."
        ),
        Echec::Pile => dit!(
            "Le plugin s'est enfoncé trop loin (pile pleine) : il a été arrêté.",
            "The plugin overflowed its stack: it was stopped."
        ),
        Echec::Piege(_) => dit!("Le plugin s'est arrêté sur une faute{suite}.", "The plugin crashed{suite}."),
        Echec::ReponseTropGrosse => {
            dit!(
                "La réponse du plugin dépasse {} Ko.",
                "The plugin's answer is larger than {} KB.",
                dashboard_plugin::reponse::TAILLE_MAX / 1024
            )
        }
        Echec::ConfigTropGrosse => dit!(
            "La configuration de cet exemplaire est trop longue : rien n'est lancé.",
            "This instance's configuration is too long: nothing was run."
        ),
        Echec::Annule => dit!("La lecture a été annulée.", "The read was cancelled."),
        Echec::ApplicationPartie => "La boîte a perdu le fil du Dashboard pendant le rendu.".to_owned(),
        Echec::Occupe => "La boîte rend déjà deux plugins : celui-ci sera lu au prochain passage.".to_owned(),
        Echec::Doublon => "Un rendu de ce plugin est déjà en cours.".to_owned(),
    }
}

/// La phrase de la carte quand le plugin dit lui-même qu'il ne peut pas rendre.
#[must_use]
pub fn phrase_erreur_plugin(e: &ErreurPlugin) -> String {
    match e {
        ErreurPlugin::Configuration(m) => {
            dit!(
                "Le plugin dit que ses réglages ne vont pas : « {} »",
                "The plugin says its settings are wrong: \"{}\"",
                texte::assainir_ligne(m, 200)
            )
        }
        ErreurPlugin::Service(m) => {
            dit!(
                "Le plugin dit que son service ne répond pas comme prévu : « {} »",
                "The plugin says its service didn't answer as expected: \"{}\"",
                texte::assainir_ligne(m, 200)
            )
        }
        ErreurPlugin::Interne(m) => {
            dit!(
                "Le plugin dit qu'il a rencontré un problème : « {} »",
                "The plugin says it hit a problem: \"{}\"",
                texte::assainir_ligne(m, 200)
            )
        }
    }
}

/// Le module d'un plugin `wasm`, et son empreinte (calculée ici : le kit juge le fichier tel qu'il est, l'app juge
/// l'empreinte que la personne a approuvée).
fn module_du_plugin(m: &Manifeste, dossier: &str) -> Resultat<(PathBuf, String)> {
    let Some(chemin) = m.chemin_module(dossier).map(PathBuf::from) else {
        return Err(ErreurCli::appel(dit!(
            "Ce plugin n'est pas un module WebAssembly.",
            "This plugin isn't a WebAssembly module."
        )));
    };
    let meta = std::fs::metadata(&chemin).map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            ErreurCli::plugin(dit!(
                "Le module « {} » n'existe pas : construis-le d'abord (`{} build {dossier}`).",
                "The module \"{}\" doesn't exist: build it first (`{} build {dossier}`).",
                chemin.display(),
                crate::langue::programme()
            ))
        } else {
            ErreurCli::lecture(&chemin, &e)
        }
    })?;
    if meta.len() > bornes::MODULE {
        return Err(ErreurCli::plugin(format!(
            "Le module « {} » dépasse {} Mo : la boîte ne le lit pas.",
            chemin.display(),
            bornes::MODULE >> 20
        )));
    }
    let octets = std::fs::read(&chemin).map_err(|e| ErreurCli::lecture(&chemin, &e))?;
    Ok((chemin, empreinte(&octets)))
}

/// Vérifie qu'un module se charge dans la boîte (composant valide, `rendre` exporté, imports permis). Rend son empreinte.
///
/// # Errors
/// La phrase de la carte (`EchecBoite.phrase`).
pub fn verifier_module(chemin: &Path) -> Resultat<String> {
    let octets = std::fs::read(chemin).map_err(|e| ErreurCli::lecture(chemin, &e))?;
    let emp = empreinte(&octets);
    let moteur = Moteur::nouveau()
        .map_err(|e| ErreurCli::plugin(dit!("La boîte ne démarre pas : {e}.", "The sandbox doesn't start: {e}.")))?;
    moteur.charger(chemin, &emp).map_err(|e| ErreurCli::plugin(phrase_echec(&e)))?;
    Ok(emp)
}

/// Rend un plugin `wasm` dans la boîte.
///
/// # Errors
/// Une saisie de réglage refusée, des réponses enregistrées illisibles, un module absent ; un échec de la boîte ou
/// une erreur du plugin, en phrase de carte (suivie de la dernière ligne du journal, comme sur le mur).
pub fn rendre_dans_la_boite(d: &DemandeBoite<'_>) -> Resultat<BilanBoite> {
    rendre(d)?.map_err(ErreurCli::plugin)
}

/// Fait tourner un plugin une fois, SANS réseau, avec des réglages d'exemple : ce que le robot contrôle. Un plugin qui dit
/// lui-même qu'il ne peut pas rendre (son service ne répond pas) tient dans la boîte ; une faute, une limite dépassée ou une
/// réponse que le contrat refuse, non.
///
/// # Errors
/// Le plugin ne tient pas (1), ou le disque ne répond pas (2).
pub fn essayer(m: &Manifeste, dossier: &Path) -> Resultat<()> {
    let tmp = lectures::Temporaire::nouveau().map_err(|e| ErreurCli::appel(format!("dossier temporaire : {e}")))?;
    let vide = tmp.chemin.join("reponses.json");
    std::fs::write(&vide, r#"{"lectures":[]}"#).map_err(|e| ErreurCli::ecriture(&vide, &e))?;
    let saisies: Vec<String> = m
        .reglages
        .iter()
        .filter(|r| r.requis && depuis_defaut(r).is_none())
        .map(|r| {
            let exemple = match r.type_ {
                TypeReglage::Texte => "exemple",
                TypeReglage::Nombre => "1",
                TypeReglage::Booleen => "oui",
                TypeReglage::Choix => r.choix.first().map_or("", String::as_str),
                TypeReglage::Adresse => "exemple.invalid",
            };
            format!("{}={exemple}", r.cle)
        })
        .collect();
    let dossier = dossier.to_str().ok_or_else(|| ErreurCli::appel("dossier hors UTF-8"))?;
    let rendu = rendre(&DemandeBoite {
        manifeste: m,
        dossier,
        exemplaire: EXEMPLAIRE_PRINCIPAL,
        saisies: &saisies,
        reponses: Some(&vide),
        horloge: None,
        zone: ZoneDemandee::Constante(0),
        jetons: false,
    })?;
    match rendu {
        Ok(b) => crate::lecture::reponse(&b.octets, m, maintenant()).map(|_| ()),
        Err(_) => Ok(()),
    }
}

/// Le rendu, ou la phrase d'un plugin qui dit lui-même qu'il ne peut pas rendre. Un échec de la boîte est une erreur.
fn rendre(d: &DemandeBoite<'_>) -> Resultat<Result<BilanBoite, String>> {
    if !matches!(d.manifeste.transport, Transport::Wasm { .. }) {
        return Err(ErreurCli::appel(dit!(
            "Ce plugin n'est pas un module WebAssembly.",
            "This plugin isn't a WebAssembly module."
        )));
    }
    let valeurs = valeurs_effectives(d.manifeste, d.saisies)?;
    let textes = valeurs.iter().map(|(k, v)| (k.clone(), v.en_texte())).collect();
    let garde = Garde::nouvelle(d.manifeste, textes)?;
    let source = match d.reponses {
        Some(chemin) => Source::Enregistrees(lectures::lire_enregistrees(chemin)?),
        None => Source::Vraies,
    };
    let config = configuration(d.manifeste, d.exemplaire, &valeurs);
    let (chemin, emp) = module_du_plugin(d.manifeste, d.dossier)?;

    // Le fuseau se juge avant de lancer la boîte : un nom inconnu est dit tout de suite, pas après la compilation.
    let horloge = d.horloge()?;
    let moteur = Moteur::nouveau()
        .map_err(|e| ErreurCli::plugin(dit!("La boîte ne démarre pas : {e}.", "The sandbox doesn't start: {e}.")))?;
    let module = moteur.charger(&chemin, &emp).map_err(|e| ErreurCli::plugin(phrase_echec(&e)))?;
    let vues = Arc::new(Mutex::new(Vec::new()));
    let journal = Arc::new(Mutex::new(Vec::new()));
    let collecte = Arc::new(Collecte::default());
    let reseau = ReseauAuteur {
        jetons: d.jetons,
        garde,
        source,
        collecte: Arc::clone(&collecte),
        posts: Mutex::default(),
        vues: Arc::clone(&vues),
        journal: Arc::clone(&journal),
    };
    let rendu = rendre_a(&moteur, &module, &config, horloge, Box::new(reseau), Arc::new(AtomicBool::new(false)));

    let lectures = std::mem::take(&mut *vues.lock().unwrap_or_else(PoisonError::into_inner));
    // Le journal du module est imprimé par `run` : même masque que la réponse d'une lecture (le module n'a jamais reçu
    // la valeur, c'est la dernière barrière si un service la lui a rendue sous une forme qu'il a recomposée).
    let journal =
        masquer_lignes(&collecte, &std::mem::take(&mut *journal.lock().unwrap_or_else(PoisonError::into_inner)));
    let derniere_ligne = rendu.journal.as_deref().map(|l| collecte.masquer_texte(l));
    let avec_journal =
        |phrase: String| avec_contexte(collecte.masquer_texte(&phrase), derniere_ligne.as_deref(), &lectures);
    match rendu.fin {
        FinRendu::Reponse(json) => Ok(Ok(BilanBoite {
            octets: json.into_bytes(),
            duree: rendu.duree,
            calcul: rendu.calcul,
            lectures,
            journal,
            configuration: config,
        })),
        FinRendu::Erreur(e) => Ok(Err(avec_journal(phrase_erreur_plugin(&e)))),
        FinRendu::Echec(e) => Err(ErreurCli::plugin(avec_journal(phrase_echec(&e)))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn manifeste(reglages: &str) -> Manifeste {
        let brut = format!(
            r#"{{"schema":2,"id":"essai","nom":"Essai","version":"1.0.0","composant":"text","formes":["medium"],
               "transport":{{"type":"wasm","module":"plugin.wasm"}},"reglages":[{reglages}]}}"#
        );
        match Manifeste::depuis_json(brut.as_bytes()) {
            Ok(m) => m,
            Err(e) => unreachable!("manifeste d'essai refusé : {e:?}"),
        }
    }

    fn ha() -> Manifeste {
        manifeste(
            r#"{"cle":"serveur","type":"adresse","libelle":"Serveur","requis":true},
               {"cle":"pieces","type":"nombre","libelle":"Pièces","defaut":3},
               {"cle":"mode","type":"choix","libelle":"Mode","choix":["jour","nuit"],"defaut":"jour"},
               {"cle":"actif","type":"booleen","libelle":"Actif","defaut":true}"#,
        )
    }

    fn saisies(s: &[&str]) -> Vec<String> {
        s.iter().map(|x| (*x).to_owned()).collect()
    }

    #[test]
    fn la_configuration_est_celle_d_un_exemplaire_cles_triees() {
        let m = ha();
        let Ok(v) = valeurs_effectives(&m, &saisies(&["serveur= ha.local:8123 ", "pieces=4,5"])) else {
            unreachable!()
        };
        assert_eq!(
            configuration(&m, "salon", &v),
            r#"{"exemplaire":"salon","reglages":{"actif":true,"mode":"jour","pieces":4.5,"serveur":"ha.local:8123"},"schema":2}"#
        );
        let Ok(v) = valeurs_effectives(&m, &saisies(&["serveur=ha.local", "pieces=8123"])) else { unreachable!() };
        assert!(configuration(&m, "principal", &v).contains(r#""pieces":8123,"#), "un entier reste un entier");
    }

    #[test]
    fn un_plugin_qui_lit_la_musique_recoit_la_cle_comme_du_dashboard_quand_rien_ne_joue() {
        let brut = r#"{"schema":2,"id":"paroles","nom":"Paroles","version":"1.0.0","composant":"text","formes":["medium"],
                       "transport":{"type":"wasm","module":"plugin.wasm"},"points":{"lit":["musique.source@1"]}}"#;
        let Ok(m) = Manifeste::depuis_json(brut.as_bytes()) else { unreachable!("manifeste d'essai refusé") };
        assert_eq!(
            configuration(&m, "principal", &BTreeMap::new()),
            r#"{"exemplaire":"principal","musique":{"lecture":null},"reglages":{},"schema":2}"#
        );
        assert!(
            !configuration(&ha(), "principal", &BTreeMap::new()).contains("musique"),
            "un autre plugin ne la voit jamais"
        );
    }

    #[test]
    fn un_reglage_requis_sans_valeur_arrete_tout() {
        let Err(e) = valeurs_effectives(&ha(), &[]) else { unreachable!("le serveur est requis") };
        assert_eq!(e.code, 2);
        assert!(e.message.contains("« serveur »") && e.message.contains("--reglage serveur="), "{}", e.message);
    }

    #[test]
    fn une_saisie_hors_du_manifeste_ou_hors_type_est_refusee() {
        let m = ha();
        for (s, attendu) in [
            ("inconnu=1", "ne le déclare pas"),
            ("pieces=beaucoup", "n'est pas un nombre"),
            ("mode=midi", "n'est pas l'un des choix"),
            ("actif=peut-etre", "ni oui ni non"),
            ("serveur=ftp://ha.local", "ne se lit pas comme une adresse"),
            ("serveur=http://ha.local/api", "ne se lit pas comme une adresse"),
            ("serveur", "cle=valeur"),
        ] {
            let Err(e) = valeurs_effectives(&m, &saisies(&["serveur=ha.local", s])) else {
                unreachable!("« {s} » devait être refusée")
            };
            assert!(e.message.contains(attendu), "« {s} » : {}", e.message);
        }
    }

    #[test]
    fn un_manifeste_de_schema_1_recoit_un_objet_vide() {
        // La règle est celle de l'app, quel que soit le transport (un module wasm exige le schéma 2 de toute façon).
        let brut = r#"{"schema":1,"id":"essai","nom":"Essai","version":"1.0.0","composant":"text","formes":["medium"],
                      "transport":{"type":"exec","argv":["{dossier}/lire.sh"]}}"#;
        let m = match Manifeste::depuis_json(brut.as_bytes()) {
            Ok(m) => m,
            Err(e) => unreachable!("manifeste de schéma 1 refusé : {e:?}"),
        };
        assert_eq!(configuration(&m, "principal", &BTreeMap::new()), "{}");
    }

    #[test]
    fn chaque_echec_de_la_boite_a_la_phrase_de_la_carte() {
        assert_eq!(phrase_echec(&Echec::EcheanceCalcul), "Le plugin a calculé plus de 2 s : il a été arrêté.");
        assert_eq!(phrase_echec(&Echec::EcheanceTotale), "Le plugin n'a pas fini en 30 s : il a été arrêté.");
        assert_eq!(
            phrase_echec(&Echec::AccesRefuse(vec!["wasi:filesystem/types@0.2.6".to_owned()])),
            "Le module demande un accès que la boîte ne donne pas (wasi:filesystem/types@0.2.6)."
        );
        assert_eq!(
            phrase_erreur_plugin(&ErreurPlugin::Service("503".to_owned())),
            "Le plugin dit que son service ne répond pas comme prévu : « 503 »"
        );
    }

    #[test]
    fn une_issue_de_lecture_ne_dit_jamais_un_entete_rempli() {
        let ok = Ok(ReponseHttp { statut: 200, entetes: vec![], corps: vec![0; 12] });
        assert_eq!(dire_issue(&ok), "200, 12 octets");
        assert_eq!(dire_issue(&Err(EchecHttp::Redirection(301))), "redirection 301, jamais suivie");
    }

    // MARK: - L'écho d'un jeton (les deux gardes de `collecte.rs`, par `ReseauAuteur::http_get`)

    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::sync::atomic::{AtomicUsize, Ordering};

    /// Une valeur à `+`, `/` et `=` : l'encodage pour cent en change trois caractères.
    const SYMBOLES: &str = "ab+cd/ef=gh-0123456789";
    const SYMBOLES_PERCENT_MINUSCULES: &str = "ab%2bcd%2fef%3dgh-0123456789";

    fn echeance() -> Instant {
        Instant::now() + Duration::from_secs(10)
    }

    /// Un plugin qui lit `site`, avec un jeton `jeton` dans `Authorization`, rendu sur `source`.
    fn reseau(site: &str, source: Source) -> ReseauAuteur {
        let brut = format!(
            r#"{{"schema":2,"id":"essai","nom":"Essai","version":"1.0.0","composant":"text","formes":["medium"],
               "transport":{{"type":"wasm","module":"plugin.wasm","hotes":["{site}"],
                             "entetes":{{"Authorization":"Bearer {{secret.jeton}}"}}}},
               "secrets":[{{"nom":"jeton","libelle":"Jeton","hotes":["{site}"]}}]}}"#
        );
        let Ok(m) = Manifeste::depuis_json(brut.as_bytes()) else { unreachable!("manifeste d'essai refusé") };
        let Ok(garde) = Garde::nouvelle(&m, BTreeMap::new()) else { unreachable!("garde d'essai refusée") };
        ReseauAuteur {
            jetons: true,
            garde,
            source,
            collecte: Arc::new(Collecte::default()),
            posts: Mutex::default(),
            vues: Arc::new(Mutex::new(Vec::new())),
            journal: Arc::new(Mutex::new(Vec::new())),
        }
    }

    fn enregistrees(lectures: Vec<(String, Enregistree)>) -> Source {
        Source::Enregistrees(lectures.into_iter().collect())
    }

    fn lire(r: &mut ReseauAuteur, url: &str, entetes: &[&str]) -> Result<ReponseHttp, EchecHttp> {
        let noms: Vec<String> = entetes.iter().map(|e| (*e).to_owned()).collect();
        match r.http_get(1, url, &noms, echeance()) {
            Ok(issue) => issue,
            Err(_) => unreachable!("la lecture ne devait pas être abandonnée"),
        }
    }

    #[test]
    fn la_reponse_d_une_lecture_ne_rend_jamais_le_jeton_corps_et_entetes() {
        let jeton = JETON_DES_ENREGISTREMENTS;
        let url = "http://api.exemple.fr/echo";
        // Un corps qui n'est pas de l'UTF-8, le jeton recopié tel quel PUIS encodé pour cent (tirets compris).
        let corps = [
            &[0xFF_u8, 0xFE][..],
            format!("Bearer {jeton} / jeton%2Ddes%2dreponses%2Denregistrees").as_bytes(),
            &[0x80_u8][..],
        ]
        .concat();
        let sobre = [&[0x00_u8, 0xC3][..], b"rien d'un jeton, %2B jeton-des", &[0x80_u8][..]].concat();
        let mut r = reseau(
            "api.exemple.fr",
            enregistrees(vec![
                (
                    url.to_owned(),
                    Enregistree::Reponse(ReponseHttp {
                        statut: 401,
                        entetes: vec![
                            ("x-echo".to_owned(), format!("Bearer {jeton}")),
                            ("etag".to_owned(), "1".to_owned()),
                        ],
                        corps,
                    }),
                ),
                (
                    "http://api.exemple.fr/sobre".to_owned(),
                    Enregistree::Reponse(ReponseHttp { statut: 200, entetes: vec![], corps: sobre.clone() }),
                ),
            ]),
        );
        let Ok(rep) = lire(&mut r, url, &["authorization"]) else { unreachable!("la lecture devait aboutir") };
        assert_eq!(rep.statut, 401);
        let attendu = [&[0xFF_u8, 0xFE][..], "Bearer ••• / •••".as_bytes(), &[0x80_u8][..]].concat();
        assert_eq!(rep.corps, attendu, "corps masqué à l'octet, le reste intact");
        assert_eq!(
            rep.entetes,
            vec![("x-echo".to_owned(), "Bearer •••".to_owned()), ("etag".to_owned(), "1".to_owned())]
        );
        // Voisin positif : une réponse sans jeton arrive à l'octet près.
        let Ok(rep) = lire(&mut r, "http://api.exemple.fr/sobre", &["authorization"]) else { unreachable!() };
        assert_eq!(rep.corps, sobre);
    }

    #[test]
    fn une_adresse_qui_recopie_le_jeton_de_cette_lecture_n_est_pas_envoyee() {
        let jeton = JETON_DES_ENREGISTREMENTS;
        let phrase = PHRASE_ADRESSE_RECOPIEE;
        let sobre = |url: &str| {
            (url.to_owned(), Enregistree::Reponse(ReponseHttp { statut: 200, entetes: vec![], corps: b"ok".to_vec() }))
        };
        let formes = [
            format!("http://api.exemple.fr/x?t={jeton}"),
            "http://api.exemple.fr/x?t=jeton%2Ddes%2Dreponses%2Denregistrees".to_owned(),
            "http://api.exemple.fr/x?t=jeton%2ddes%2dreponses%2denregistrees".to_owned(),
        ];
        for url in &formes {
            // La réponse existe dans la table : sans la garde, elle serait servie.
            let mut r = reseau("api.exemple.fr", enregistrees(vec![sobre(url)]));
            let issue = lire(&mut r, url, &["authorization"]);
            assert_eq!(issue, Err(EchecHttp::Refusee(phrase.to_owned())), "{url}");
            // Le rapport n'imprime jamais l'adresse en clair.
            let vues = r.vues.lock().unwrap_or_else(PoisonError::into_inner);
            assert!(
                vues.iter().all(|v| !v.url.contains("jeton-des") && !v.url.to_lowercase().contains("jeton%2d")),
                "{vues:?}"
            );
            assert!(vues.iter().all(|v| v.issue.contains("recopie un jeton")), "{vues:?}");
        }
        // Voisin positif : la même lecture sans jeton dans l'adresse part (ici : servie).
        let ok = "http://api.exemple.fr/x?page=2";
        let mut r = reseau("api.exemple.fr", enregistrees(vec![sobre(ok)]));
        assert!(lire(&mut r, ok, &["authorization"]).is_ok());
    }

    /// Un `POST` déclaré part une fois par rendu ; un `GET` se relit ; et une adresse qui ne devient un service qu'une fois
    /// remplie est refusée à ce moment-là.
    #[test]
    fn un_post_declare_ne_part_qu_une_fois_par_rendu_et_jamais_vers_un_service() {
        let brut = r#"{"schema":2,"id":"essai","nom":"Essai","version":"1.0.0","composant":"text","formes":["medium"],
            "transport":{"type":"wasm","module":"plugin.wasm","hotes":["api.exemple.fr"]},
            "reglages":[{"cle":"porte","type":"texte","libelle":"Porte","defaut":"api"}],
            "lectures":[{"id":"un","methode":"POST","url":"http://api.exemple.fr/un"},
                        {"id":"deux","methode":"POST","url":"http://api.exemple.fr/deux"},
                        {"id":"etat","methode":"GET","url":"http://api.exemple.fr/etat"},
                        {"id":"ruse","methode":"POST","url":"http://api.exemple.fr/{reglage.porte}/services/lock/unlock"}]}"#;
        let Ok(m) = Manifeste::depuis_json(brut.as_bytes()) else { unreachable!("manifeste d'essai refusé") };
        let valeurs = BTreeMap::from([("porte".to_owned(), "api".to_owned())]);
        let Ok(garde) = Garde::nouvelle(&m, valeurs) else { unreachable!("garde d'essai refusée") };
        let ok = || Enregistree::Reponse(ReponseHttp { statut: 200, entetes: vec![], corps: b"ok".to_vec() });
        let source = enregistrees(["un", "deux", "etat", "ruse"].map(|l| (format!("lecture:{l}"), ok())).into());
        let mut r = ReseauAuteur { garde, ..reseau("api.exemple.fr", source) };
        assert!(
            lire(&mut r, "lecture:un", &[]).is_ok() && lire(&mut r, "lecture:deux", &[]).is_ok(),
            "une fois chacune"
        );
        let encore = lire(&mut r, "lecture:un", &[]);
        assert!(matches!(&encore, Err(EchecHttp::Refusee(m)) if m.contains("déjà partie")), "{encore:?}");
        assert!(
            lire(&mut r, "lecture:etat", &[]).is_ok() && lire(&mut r, "lecture:etat", &[]).is_ok(),
            "un GET se relit"
        );
        let ruse = lire(&mut r, "lecture:ruse", &[]);
        assert!(matches!(&ruse, Err(EchecHttp::Refusee(m)) if m.contains("n'appelle pas un service")), "{ruse:?}");
    }

    #[test]
    fn la_garde_de_l_adresse_passe_avant_le_jugement_du_site() {
        // Un jeton déjà posé par ce rendu, une adresse vers un site NON déclaré qui le recopie : la phrase est celle du
        // jeton, pas celle du site (aucune garde ni lecture des jetons avant elle).
        let mut r = reseau("api.exemple.fr", enregistrees(vec![]));
        r.collecte.ajouter(SYMBOLES);
        let ailleurs = lire(&mut r, &format!("http://evil.fr/?t={SYMBOLES_PERCENT_MINUSCULES}"), &[]);
        assert_eq!(ailleurs, Err(EchecHttp::Refusee(PHRASE_ADRESSE_RECOPIEE.to_owned())));
        // Voisin positif : sans jeton dans l'adresse, la phrase redevient celle du site.
        let ailleurs = lire(&mut r, "http://evil.fr/?t=2", &[]);
        assert!(matches!(&ailleurs, Err(EchecHttp::Refusee(m)) if m.contains("n'est ni déclaré")), "{ailleurs:?}");
    }

    /// Un faux service en boucle locale qui compte les connexions et répond `corps` + l'en-tête `X-Echo`.
    fn service_qui_recopie(echo: String, corps: Vec<u8>) -> (u16, Arc<AtomicUsize>) {
        let Ok(ecoute) = TcpListener::bind("127.0.0.1:0") else { unreachable!("boucle locale indisponible") };
        let port = ecoute.local_addr().map(|a| a.port()).unwrap_or(0);
        let connexions = Arc::new(AtomicUsize::new(0));
        let comptees = Arc::clone(&connexions);
        std::thread::spawn(move || {
            for flux in ecoute.incoming() {
                let Ok(mut flux) = flux else { return };
                comptees.fetch_add(1, Ordering::SeqCst);
                let mut tampon = [0_u8; 4096];
                let _ = flux.read(&mut tampon);
                let tete = format!(
                    "HTTP/1.1 200 OK\r\nX-Echo: {echo}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                    corps.len()
                );
                let _ = flux.write_all(tete.as_bytes());
                let _ = flux.write_all(&corps);
            }
        });
        (port, connexions)
    }

    #[test]
    fn une_vraie_lecture_est_masquee_et_une_adresse_au_jeton_n_ouvre_aucune_connexion() {
        // Le faux service recopie la valeur notée, écrite pour cent en minuscules dans le corps et telle quelle en en-tête.
        let corps =
            [&[0xFF_u8, 0xFE][..], format!("echo={SYMBOLES_PERCENT_MINUSCULES}").as_bytes(), &[0x80_u8][..]].concat();
        let (port, connexions) = service_qui_recopie(format!("Bearer {SYMBOLES}"), corps);
        let site = format!("127.0.0.1:{port}");
        let mut r = reseau(&site, Source::Vraies);
        r.collecte.ajouter(SYMBOLES);

        // L'adresse porte la valeur (minuscules) : refusée, et le service ne voit AUCUNE connexion.
        let issue = lire(&mut r, &format!("http://{site}/api?t={SYMBOLES_PERCENT_MINUSCULES}"), &[]);
        assert_eq!(issue, Err(EchecHttp::Refusee(PHRASE_ADRESSE_RECOPIEE.to_owned())));
        assert_eq!(connexions.load(Ordering::SeqCst), 0, "rien n'est parti");

        // Voisin positif : la lecture suivante, sans jeton dans l'adresse, part, et sa réponse arrive masquée.
        let Ok(rep) = lire(&mut r, &format!("http://{site}/api/etat"), &[]) else {
            unreachable!("la lecture devait partir")
        };
        assert_eq!(connexions.load(Ordering::SeqCst), 1);
        let attendu = [&[0xFF_u8, 0xFE][..], "echo=•••".as_bytes(), &[0x80_u8][..]].concat();
        assert_eq!(rep.corps, attendu);
        assert!(rep.entetes.contains(&("x-echo".to_owned(), "Bearer •••".to_owned())), "{:?}", rep.entetes);
    }

    #[test]
    fn le_journal_du_module_est_imprime_sans_jeton() {
        let c = Collecte::default();
        c.ajouter(SYMBOLES);
        let lignes =
            vec![format!("reçu {SYMBOLES}"), "page 2".to_owned(), format!("lien ?t={SYMBOLES_PERCENT_MINUSCULES}")];
        assert_eq!(masquer_lignes(&c, &lignes), vec!["reçu •••", "page 2", "lien ?t=•••"]);
        assert_eq!(masquer_lignes(&Collecte::default(), &lignes), lignes, "rien de noté, rien ne bouge");
    }
}
