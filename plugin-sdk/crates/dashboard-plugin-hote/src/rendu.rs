//! UN rendu : une instance neuve du composant, la configuration de l'exemplaire, la réponse ou la raison de l'échec.
//!
//! Une instance par rendu (PLAN § 2.1) : rien ne survit d'un rendu au suivant, ni mémoire ni état, et un rendu qui a
//! piégé ne laisse rien derrière lui. Le coût est mesuré au § 2.0 (instanciation comprise dans les 4,5 ms d'un rendu).
//!
//! Ce que le plugin demande au monde passe par `Reseau` : l'hôte de l'application le RELAIE à l'application (qui juge le
//! site, remplit les jetons, envoie ; `service`), le kit des auteurs le branche sur un client direct (§ 2.2).

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use wasmtime::{ResourceLimiter, Store, StoreHookState, Trap, UpdateDeadline};

use crate::bornes;
use crate::fuseau::Fuseau;
use crate::liaisons::dashboard::plugin::{hote as wit_hote, types as wit_types};
use crate::moteur::{ModuleCharge, Moteur};

// MARK: - Ce que le plugin demande au monde

/// Une réponse HTTP, côté hôte.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ReponseHttp {
    /// Le statut.
    pub statut: u16,
    /// Les en-têtes (nom, valeur).
    pub entetes: Vec<(String, String)>,
    /// Le corps, tel que reçu.
    pub corps: Vec<u8>,
}

/// Pourquoi une lecture n'a pas eu lieu ou n'a pas abouti (même forme que `echec-http` du WIT).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EchecHttp {
    /// La garde a refusé avant tout envoi ; la raison.
    Refusee(String),
    /// Le serveur n'a pas pu être joint ; la raison.
    Injoignable(String),
    /// Pas de réponse complète à temps.
    DelaiDepasse,
    /// Le corps dépasse 1 Mo.
    TropGrosse,
    /// Une redirection, jamais suivie ; son statut.
    Redirection(u16),
    /// Le rendu a déjà fait toutes ses lectures.
    TropDeLectures,
}

/// Une lecture que le rendu doit ABANDONNER : le plugin ne reçoit pas de réponse, son rendu s'arrête.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Abandon {
    /// L'application a annulé le rendu.
    Annule,
    /// La durée totale du rendu est atteinte.
    EcheanceTotale,
    /// L'application ne parle plus (fil fermé).
    ApplicationPartie,
}

/// Ce par quoi passe tout ce qu'un plugin demande hors de sa boîte.
pub trait Reseau: Send {
    /// La lecture numéro `numero` (1, 2, …) du rendu : GET sur `url` avec les en-têtes NOMMÉS du manifeste. `echeance`
    /// est la fin de la durée totale du rendu : l'attente ne la dépasse jamais.
    ///
    /// # Errors
    /// `Abandon` quand le rendu doit s'arrêter plutôt que recevoir une réponse.
    fn http_get(
        &mut self,
        numero: u32,
        url: &str,
        entetes: &[String],
        echeance: Instant,
    ) -> Result<Result<ReponseHttp, EchecHttp>, Abandon>;

    /// Une ligne de journal, déjà bornée. Par défaut, rien : l'application ne lit que la dernière (`Rendu::journal`).
    fn journal(&mut self, _ligne: &str) {}
}

// MARK: - L'heure que lit le plugin

/// L'heure que `heure_murale` rend au plugin pendant un rendu.
///
/// Le service du Dashboard rend toujours à l'heure du Mac. L'heure fixe sert à l'auteur (`dashboard-plugin run
/// --horloge`) : un plugin dont les ADRESSES dépendent de l'heure (« les paiements depuis le 1er du mois ») ne se rejoue
/// sur des réponses enregistrées qu'à l'heure où elles l'ont été, sinon aucune adresse ne correspond plus.
///
/// Les deux importations de l'heure (`heure-murale` et `decalage-a`) sont servies par la MÊME table de fuseau
/// ([`Fuseau`]) : le décalage d'`heure-murale` est, par construction, celui que `decalage-a` donne à son instant.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Horloge {
    /// L'horloge du Mac, lue à chaque appel, avec le fuseau du Mac.
    Mac {
        /// Le fuseau du Mac (Paris : 60 l'hiver, 120 l'été, et la date de chaque changement).
        fuseau: Fuseau,
    },
    /// Une heure qui ne bouge pas de tout le rendu.
    Fixe {
        /// Les secondes depuis le 1er janvier 1970, UTC.
        epoque_s: i64,
        /// Le fuseau lu avec cette heure.
        fuseau: Fuseau,
    },
}

impl Horloge {
    /// Le fuseau que les deux importations de l'heure servent.
    fn fuseau(&self) -> &Fuseau {
        match self {
            Horloge::Mac { fuseau } | Horloge::Fixe { fuseau, .. } => fuseau,
        }
    }

    /// L'instant que le plugin lit, à la seconde ; une horloge du Mac d'avant 1970 dit 0 plutôt que d'arrêter le rendu.
    fn lire(&self) -> i64 {
        match self {
            Horloge::Mac { .. } => {
                let secondes = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs());
                i64::try_from(secondes).unwrap_or(i64::MAX)
            }
            Horloge::Fixe { epoque_s, .. } => *epoque_s,
        }
    }
}

// MARK: - Ce qu'un rendu donne

/// Le bilan d'un rendu.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Rendu {
    /// Comment il a fini.
    pub fin: FinRendu,
    /// Le calcul consommé (durée moins l'attente des lectures).
    pub calcul: Duration,
    /// La durée totale.
    pub duree: Duration,
    /// Les lectures demandées.
    pub lectures: u32,
    /// La dernière ligne de journal du plugin, bornée. L'application la garde dans ses mesures et ne l'affiche jamais
    /// (un service peut y avoir fait revenir un jeton, voir le WIT) ; seul `dashboard-plugin run` l'imprime, jetons
    /// masqués.
    pub journal: Option<String>,
}

/// Comment un rendu finit.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum FinRendu {
    /// La réponse JSON du contrat, telle que le plugin l'a écrite (l'application la juge).
    Reponse(String),
    /// Le plugin dit qu'il ne peut pas rendre.
    Erreur(ErreurPlugin),
    /// La boîte a arrêté le rendu, ou n'a pas pu le lancer.
    Echec(Echec),
}

/// Ce que dit un plugin qui ne peut pas rendre (`erreur` du WIT), texte borné.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ErreurPlugin {
    /// La configuration de l'exemplaire ne convient pas.
    Configuration(String),
    /// Le service interrogé a mal répondu.
    Service(String),
    /// Autre chose.
    Interne(String),
}

/// Pourquoi la boîte n'a pas rendu. Chaque cas a un CODE stable (`code`) : c'est lui que l'application traduit en phrase.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Echec {
    /// Le module n'a pas pu être lu ; la raison.
    ModuleIllisible(String),
    /// Les octets lus n'ont pas l'empreinte approuvée.
    Empreinte,
    /// Ce n'est pas un composant valide, ou il n'exporte pas `rendre` ; la raison.
    ModuleInvalide(String),
    /// Il demande des imports que la boîte ne donne pas ; leurs noms.
    AccesRefuse(Vec<String>),
    /// Il a été écrit pour une version plus récente du contrat ; l'import en cause.
    VersionPlusRecente(String),
    /// L'instanciation a échoué ; la raison.
    Instanciation(String),
    /// Plus de 2 s de calcul.
    EcheanceCalcul,
    /// Plus de 30 s en tout.
    EcheanceTotale,
    /// Plus de 32 Mo de mémoire.
    Memoire,
    /// Pile épuisée (récursion sans fin).
    Pile,
    /// Le plugin a piégé (`unreachable`, accès hors limites, panique…) ; le piège.
    Piege(String),
    /// La réponse dépasse 256 Ko.
    ReponseTropGrosse,
    /// La configuration dépasse 64 Ko.
    ConfigTropGrosse,
    /// L'application a annulé.
    Annule,
    /// L'application ne parle plus.
    ApplicationPartie,
    /// Deux rendus sont déjà en cours.
    Occupe,
    /// Un rendu de même numéro est déjà en cours.
    Doublon,
}

impl Echec {
    /// Le code stable, partagé avec l'application.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Echec::ModuleIllisible(_) => "module-illisible",
            Echec::Empreinte => "empreinte",
            Echec::ModuleInvalide(_) => "module-invalide",
            Echec::AccesRefuse(_) => "acces-refuse",
            Echec::VersionPlusRecente(_) => "version-plus-recente",
            Echec::Instanciation(_) => "instanciation",
            Echec::EcheanceCalcul => "echeance-calcul",
            Echec::EcheanceTotale => "echeance-totale",
            Echec::Memoire => "memoire",
            Echec::Pile => "pile",
            Echec::Piege(_) => "piege",
            Echec::ReponseTropGrosse => "reponse-trop-grosse",
            Echec::ConfigTropGrosse => "config-trop-grosse",
            Echec::Annule => "annule",
            Echec::ApplicationPartie => "application-partie",
            Echec::Occupe => "occupe",
            Echec::Doublon => "doublon",
        }
    }

    /// Le détail, quand le cas en porte un (jamais une valeur venue de l'application : un jeton n'y passe pas).
    #[must_use]
    pub fn detail(&self) -> Option<String> {
        match self {
            Echec::ModuleIllisible(d)
            | Echec::ModuleInvalide(d)
            | Echec::VersionPlusRecente(d)
            | Echec::Instanciation(d)
            | Echec::Piege(d) => Some(d.clone()),
            Echec::AccesRefuse(noms) => Some(noms.join(", ")),
            _ => None,
        }
    }
}

// MARK: - L'état d'un rendu (les données du `Store`)

/// Pourquoi l'hôte ARRÊTE un rendu en cours. Un type à lui, pour être reconnu (`downcast_ref`) dans l'erreur que wasmtime
/// rend, quel que soit l'endroit d'où l'arrêt est parti (échéance, import, mémoire).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Arret {
    EcheanceCalcul,
    EcheanceTotale,
    Memoire,
    Annule,
    ApplicationPartie,
}

impl std::fmt::Display for Arret {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Arret::EcheanceCalcul => "échéance de calcul",
            Arret::EcheanceTotale => "échéance totale",
            Arret::Memoire => "mémoire épuisée",
            Arret::Annule => "annulé",
            Arret::ApplicationPartie => "application partie",
        })
    }
}

impl std::error::Error for Arret {}

impl From<Abandon> for Arret {
    fn from(a: Abandon) -> Self {
        match a {
            Abandon::Annule => Arret::Annule,
            Abandon::EcheanceTotale => Arret::EcheanceTotale,
            Abandon::ApplicationPartie => Arret::ApplicationPartie,
        }
    }
}

/// La mémoire de TOUTE l'instance (un composant peut porter plusieurs modules, donc plusieurs mémoires) : la somme des
/// croissances, pas chaque mémoire à part.
#[derive(Debug, Default)]
pub(crate) struct Limiteur {
    total: usize,
}

impl ResourceLimiter for Limiteur {
    fn memory_growing(&mut self, current: usize, desired: usize, _maximum: Option<usize>) -> wasmtime::Result<bool> {
        let nouveau = self.total.saturating_add(desired.saturating_sub(current));
        if nouveau > bornes::MEMOIRE {
            // Une erreur, pas `Ok(false)` : refuser en silence laisserait l'allocateur du plugin mourir sur un
            // `unreachable` qu'on ne saurait plus distinguer d'une panique.
            return Err(wasmtime::Error::new(Arret::Memoire));
        }
        self.total = nouveau;
        Ok(true)
    }

    fn table_growing(&mut self, _current: usize, desired: usize, _maximum: Option<usize>) -> wasmtime::Result<bool> {
        Ok(desired <= bornes::ELEMENTS_TABLE)
    }

    fn instances(&self) -> usize {
        bornes::INSTANCES
    }

    fn tables(&self) -> usize {
        bornes::TABLES
    }

    fn memories(&self) -> usize {
        bornes::MEMOIRES
    }
}

/// Les données du `Store` d'un rendu.
pub(crate) struct Etat {
    reseau: Box<dyn Reseau>,
    limiteur: Limiteur,
    debut: Instant,
    /// Le temps passé à attendre les lectures : retiré du calcul.
    attente: Duration,
    lectures: u32,
    lignes_journal: u32,
    derniere_ligne: Option<String>,
    horloge: Horloge,
    annulation: Arc<AtomicBool>,
}

impl Etat {
    fn calcul(&self) -> Duration {
        self.debut.elapsed().saturating_sub(self.attente)
    }
}

/// Une ligne bornée : caractères de contrôle remplacés par une espace, `max` caractères au plus. L'application assainit
/// encore (`TextePlugin`) ; ce premier passage garde le fil court.
pub(crate) fn borner(texte: &str, max: usize) -> String {
    texte.chars().take(max).map(|c| if c.is_control() { ' ' } else { c }).collect()
}

/// Les noms d'en-têtes d'un `http-get`, séparés par une virgule : huit au plus, 64 caractères chacun, aucun vide. La
/// longueur se juge AVANT le découpage, pour ne jamais fabriquer de vecteur d'une chaîne démesurée. `None` : refusé.
pub(crate) fn decouper_noms(noms: &str) -> Option<Vec<String>> {
    if noms.is_empty() {
        return Some(Vec::new());
    }
    if noms.len() > bornes::ENTETES_NOMMES * (bornes::NOM_ENTETE + 1) {
        return None;
    }
    let decoupe: Vec<String> = noms.split(',').map(str::to_owned).collect();
    let valide = decoupe.len() <= bornes::ENTETES_NOMMES
        && decoupe.iter().all(|n| !n.is_empty() && n.len() <= bornes::NOM_ENTETE);
    valide.then_some(decoupe)
}

impl wit_types::Host for Etat {}

impl wit_hote::Host for Etat {
    fn http_get(
        &mut self,
        url: String,
        noms: String,
    ) -> wasmtime::Result<Result<wit_hote::ReponseHttp, wit_hote::EchecHttp>> {
        if self.lectures >= bornes::LECTURES {
            return Ok(Err(wit_hote::EchecHttp::TropDeLectures));
        }
        if url.len() > bornes::URL {
            return Ok(Err(wit_hote::EchecHttp::Refusee("L'adresse dépasse 2 048 caractères.".to_owned())));
        }
        let Some(entetes) = decouper_noms(&noms) else {
            return Ok(Err(wit_hote::EchecHttp::Refusee("Trop d'en-têtes nommés, ou un nom trop long.".to_owned())));
        };
        self.lectures += 1;
        let echeance = self.debut + bornes::DUREE_TOTALE;
        let debut_attente = Instant::now();
        let resultat = self.reseau.http_get(self.lectures, &url, &entetes, echeance);
        self.attente += debut_attente.elapsed();
        match resultat {
            Err(abandon) => Err(wasmtime::Error::new(Arret::from(abandon))),
            Ok(Err(echec)) => Ok(Err(echec.into())),
            Ok(Ok(reponse)) => {
                // L'application tient déjà la borne : la redire ici, c'est ne pas dépendre d'elle pour la mémoire du plugin.
                if reponse.corps.len() > bornes::CORPS {
                    return Ok(Err(wit_hote::EchecHttp::TropGrosse));
                }
                Ok(Ok(wit_hote::ReponseHttp {
                    statut: reponse.statut,
                    entetes: reponse
                        .entetes
                        .into_iter()
                        .filter(|(nom, _)| !nom.eq_ignore_ascii_case("set-cookie"))
                        .take(bornes::ENTETES_REPONSE)
                        .map(|(nom, valeur)| wit_hote::Entete { nom: nom.to_ascii_lowercase(), valeur })
                        .collect(),
                    corps: reponse.corps,
                }))
            }
        }
    }

    fn journal(&mut self, message: String) -> wasmtime::Result<()> {
        if self.lignes_journal >= bornes::LIGNES_JOURNAL {
            return Ok(());
        }
        self.lignes_journal += 1;
        let ligne = borner(&message, bornes::LIGNE_JOURNAL);
        self.reseau.journal(&ligne);
        self.derniere_ligne = Some(ligne);
        Ok(())
    }

    fn heure_murale(&mut self) -> wasmtime::Result<wit_hote::Instant> {
        // À la seconde (voir le WIT). Le décalage vient de `decalage_a` : une seule source pour les deux importations.
        let epoque_s = self.horloge.lire();
        Ok(wit_hote::Instant { epoque_s, decalage_minutes: self.horloge.fuseau().decalage_a(epoque_s) })
    }

    fn decalage_a(&mut self, epoque_s: i64) -> wasmtime::Result<i32> {
        Ok(self.horloge.fuseau().decalage_a(epoque_s))
    }
}

impl From<EchecHttp> for wit_hote::EchecHttp {
    fn from(e: EchecHttp) -> Self {
        match e {
            EchecHttp::Refusee(r) => wit_hote::EchecHttp::Refusee(borner(&r, bornes::LIGNE_JOURNAL)),
            EchecHttp::Injoignable(r) => wit_hote::EchecHttp::Injoignable(borner(&r, bornes::LIGNE_JOURNAL)),
            EchecHttp::DelaiDepasse => wit_hote::EchecHttp::DelaiDepasse,
            EchecHttp::TropGrosse => wit_hote::EchecHttp::TropGrosse,
            EchecHttp::Redirection(s) => wit_hote::EchecHttp::Redirection(s),
            EchecHttp::TropDeLectures => wit_hote::EchecHttp::TropDeLectures,
        }
    }
}

// MARK: - Le rendu

/// Ce que l'horloge décide quand un rendu atteint sa tranche : continuer, ou l'arrêter et dire pourquoi. L'ordre compte :
/// une annulation l'emporte (l'application ne veut plus la réponse), puis la durée totale, puis le calcul.
fn verdict(etat: &Etat) -> wasmtime::Result<UpdateDeadline> {
    if etat.annulation.load(Ordering::Relaxed) {
        return Err(wasmtime::Error::new(Arret::Annule));
    }
    if etat.debut.elapsed() >= bornes::DUREE_TOTALE {
        return Err(wasmtime::Error::new(Arret::EcheanceTotale));
    }
    if etat.calcul() >= bornes::CALCUL {
        return Err(wasmtime::Error::new(Arret::EcheanceCalcul));
    }
    Ok(UpdateDeadline::Continue(bornes::TICS_PAR_TRANCHE))
}

/// Le nom d'une erreur de wasmtime, sur une ligne.
fn premiere_ligne(e: &wasmtime::Error) -> String {
    borner(e.to_string().lines().next().unwrap_or("erreur inconnue"), bornes::LIGNE_JOURNAL)
}

/// Ce qu'une erreur de wasmtime veut dire pour la personne.
fn classer(e: &wasmtime::Error) -> Echec {
    if let Some(arret) = e.downcast_ref::<Arret>() {
        return match arret {
            Arret::EcheanceCalcul => Echec::EcheanceCalcul,
            Arret::EcheanceTotale => Echec::EcheanceTotale,
            Arret::Memoire => Echec::Memoire,
            Arret::Annule => Echec::Annule,
            Arret::ApplicationPartie => Echec::ApplicationPartie,
        };
    }
    match e.downcast_ref::<Trap>() {
        Some(Trap::StackOverflow) => Echec::Pile,
        Some(piege) => Echec::Piege(borner(&piege.to_string(), bornes::LIGNE_JOURNAL)),
        None => Echec::Piege(premiere_ligne(e)),
    }
}

/// Lance UN rendu de `module` sur `config`, dans une instance neuve, sous toutes les bornes de `bornes`.
///
/// `annulation` : à `true`, le rendu s'arrête au plus tard à sa prochaine tranche (un pas de l'horloge : 10 ms, ~90 ms
/// quand macOS regroupe les réveils, cf. `bornes::TICS_PAR_TRANCHE`) ou dès qu'une lecture rend la
/// main. Ne panique jamais et ne rend jamais d'erreur : tout finit dans `Rendu::fin`.
///
/// Le plugin lit l'heure du Mac (`Horloge::Mac`) avec `fuseau` ; [`rendre_a`] lui donne une autre heure.
#[must_use]
pub fn rendre(
    moteur: &Moteur,
    module: &ModuleCharge,
    config: &str,
    fuseau: Fuseau,
    reseau: Box<dyn Reseau>,
    annulation: Arc<AtomicBool>,
) -> Rendu {
    rendre_a(moteur, module, config, Horloge::Mac { fuseau }, reseau, annulation)
}

/// [`rendre`], le plugin lisant l'heure de `horloge`. Mêmes bornes, même bilan.
#[must_use]
pub fn rendre_a(
    moteur: &Moteur,
    module: &ModuleCharge,
    config: &str,
    horloge: Horloge,
    reseau: Box<dyn Reseau>,
    annulation: Arc<AtomicBool>,
) -> Rendu {
    let debut = Instant::now();
    let bilan = |fin: FinRendu, etat: Option<&Etat>| Rendu {
        fin,
        calcul: etat.map_or_else(|| debut.elapsed(), Etat::calcul),
        duree: debut.elapsed(),
        lectures: etat.map_or(0, |e| e.lectures),
        journal: etat.and_then(|e| e.derniere_ligne.clone()),
    };
    if config.len() > bornes::CONFIG {
        return bilan(FinRendu::Echec(Echec::ConfigTropGrosse), None);
    }

    let mut store = Store::new(
        moteur.engine(),
        Etat {
            reseau,
            limiteur: Limiteur::default(),
            debut,
            attente: Duration::ZERO,
            lectures: 0,
            lignes_journal: 0,
            derniere_ligne: None,
            horloge,
            annulation,
        },
    );
    store.limiter(|etat| &mut etat.limiteur);
    store.set_epoch_deadline(bornes::TICS_PAR_TRANCHE);
    store.epoch_deadline_callback(|etat: StoreHookState<'_, Etat>| verdict(etat.data()));

    let plugin = match module.pre().instantiate(&mut store) {
        Ok(p) => p,
        Err(e) => {
            let echec = match classer(&e) {
                // Un piège à l'instanciation n'est pas un piège du rendu : c'est le composant qui ne se monte pas.
                Echec::Piege(raison) => Echec::Instanciation(raison),
                autre => autre,
            };
            return bilan(FinRendu::Echec(echec), Some(store.data()));
        }
    };
    let fin = match plugin.call_rendre(&mut store, config) {
        Err(e) => FinRendu::Echec(classer(&e)),
        Ok(Ok(reponse)) if reponse.len() > bornes::REPONSE => FinRendu::Echec(Echec::ReponseTropGrosse),
        Ok(Ok(reponse)) => FinRendu::Reponse(reponse),
        Ok(Err(erreur)) => FinRendu::Erreur(match erreur {
            wit_types::Erreur::Configuration(t) => ErreurPlugin::Configuration(borner(&t, bornes::TEXTE_ERREUR)),
            wit_types::Erreur::Service(t) => ErreurPlugin::Service(borner(&t, bornes::TEXTE_ERREUR)),
            wit_types::Erreur::Interne(t) => ErreurPlugin::Interne(borner(&t, bornes::TEXTE_ERREUR)),
        }),
    };
    bilan(fin, Some(store.data()))
}

#[cfg(test)]
mod tests {
    use super::decouper_noms;

    #[test]
    fn les_noms_se_decoupent_aux_virgules() {
        assert_eq!(decouper_noms(""), Some(vec![]));
        assert_eq!(decouper_noms("authorization"), Some(vec!["authorization".to_owned()]));
        assert_eq!(decouper_noms("authorization,accept"), Some(vec!["authorization".to_owned(), "accept".to_owned()]));
    }

    #[test]
    fn un_nom_vide_trop_long_ou_un_neuvieme_est_refuse() {
        assert_eq!(decouper_noms("a,,b"), None);
        assert_eq!(decouper_noms(","), None);
        assert_eq!(decouper_noms(&"x".repeat(65)), None);
        assert_eq!(decouper_noms(&(0..9).map(|i| format!("x-{i}")).collect::<Vec<_>>().join(",")), None);
        assert_eq!(
            decouper_noms(&(0..8).map(|i| format!("x-{i}")).collect::<Vec<_>>().join(",")).map(|v| v.len()),
            Some(8)
        );
    }

    #[test]
    fn une_chaine_demesuree_est_refusee_a_sa_longueur() {
        // 8 × 65 octets au plus : au-delà, rien n'est découpé.
        assert_eq!(decouper_noms(&"a,".repeat(1 << 20)), None);
    }
}
