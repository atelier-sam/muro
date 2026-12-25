// Backend.swift
//
// Backend autonome Swift : remplace headless_runner.py côté Mac.
// Orchestre :
//   - la source de configuration du produit (services.yaml ; produit privé, par SCP sur le serveur, refresh 5min)
//   - PollOrchestrator (TaskGroup parallèle, all services)
//   - StateMachine (decideTransition / inCooldown)
//   - StatePersistence (atomic save local state.json + services.json dump)
//   - TelegramClient (send_alert_with_cooldown, recovery)
//   - SleepObserver (pause/resume sur sleep/wake)
//   - RefreshWatcher (force poll via fichier sentinel)
//
// Intervalle adaptatif identique au Python : 10s pendant les transitions
// récentes, 60s en stable depuis ≥5 cycles, 30s par défaut.

import Foundation
import Observation

/// Résultat de l'application de la state machine à un service, sans aucun
/// effet Telegram. `runLoop` agrège les outcomes du cycle pour décider de
/// l'alerting (par service, consolidé, ou suppressé si moniteur aveugle).
struct ApplyOutcome: Sendable {
    let serviceId: String
    let serviceName: String
    let status: String        // "ok" | "down_pending" | "down" après ce cycle
    let isDown: Bool          // status != "ok" → instabilité (≠ panne confirmée)
    let alertDown: Bool       // a basculé en "down" CE cycle
    let alertRecovery: Bool   // est repassé "ok" depuis "down" CE cycle
    let rawStatus: String
    // Auto-restart : config + conteneur résolu (auto_restart.container ?? svc.container).
    // Nil si rien à redémarrer pour ce service.
    let autoRestart: AutoRestartConfig?
    let restartContainer: String?
}

@MainActor
@Observable
final class Backend {

    /// True quand le backend est démarré et tourne (start() appelé).
    private(set) var isRunning: Bool = false

    /// Compteur de cycles consécutifs où tous les services étaient OK. Sert
    /// au calcul de l'intervalle adaptatif.
    private(set) var stableCycles: Int = 0

    /// Dernière config chargée — exposée pour debug.
    private(set) var config: WatchdogConfig?

    /// Store runtime des états services (mutable, écrit après chaque batch).
    private var runtimeStore: RuntimeStore = RuntimeStore()

    /// Timestamp du dernier fetch SCP de la config (limite 1 fetch / 5min).
    private var lastConfigFetch: Date = .distantPast

    /// Le dernier échec de chargement écrit au journal. Sans configuration (installation neuve du produit public), le
    /// chargement est retenté à chaque cycle : la même erreur n'est dite qu'une fois.
    private var derniereErreurDeConfig: String?

    /// Task qui contient la boucle principale de poll. nil = arrêtée.
    private var pollTask: Task<Void, Never>?

    /// L'activité tenue pendant toute la vie du moteur (`ActiviteMoteur`) : sans elle, macOS bride l'app (App Nap) et les
    /// sondes URLSession partent en retard, d'où les gels « CORRELE ». nil = moteur arrêté.
    private var activite: NSObjectProtocol?

    /// True si on doit interrompre le sleep et poll tout de suite (set par
    /// le RefreshWatcher OU au wake de l'OS).
    private var refreshNow: Bool = false

    private let sleepObserver = SleepObserver()
    private let refreshWatcher = RefreshWatcher()

    /// Path partagé avec Python — UI Swift et back Swift écrivent au même
    /// endroit que le headless Python le faisait. Permet l'A/B testing.
    private static let servicesMetaPath: URL = IdentiteProduit.courante.dossierEtat.appending(path: "services.json")

    private let sourceTag = "mac"

    /// True quand le moniteur s'est déclaré aveugle (ancre réseau injoignable).
    /// Permet de n'envoyer l'avis de reprise qu'une fois, à la transition.
    private var blindActive: Bool = false

    /// Dernier envoi de l'avis « surveillance en pause » — throttle EN MÉMOIRE
    /// (le dedup via state.json distant passe par SSH, donc inutilisable quand
    /// le moniteur est justement aveugle).
    private var lastBlindNoticeTs: Date = .distantPast

    /// Panne massive consolidée en cours : verrou (évite de re-spammer par service, déclenche UN
    /// message de résolution) + membres, dont la reprise doit être MESURÉE avant de la dire résolue.
    private var panneMassive = PanneMassive()

    /// True tant que des sondes de CE processus échouent par défaut du Mac (plus de flux réseau :
    /// `CheckResult.probeFault`) — l'avis de reprise ne part qu'à la transition.
    private var probeFaultActive: Bool = false

    /// Dernier avis « sondes en défaut » — throttle EN MÉMOIRE (1/h), comme `lastBlindNoticeTs` :
    /// UN message pour toute la flotte, jamais un par service.
    private var lastProbeFaultNoticeTs: Date = .distantPast

    /// Cycles consécutifs où TOUTES les sondes à session réseau sont en défaut (cf
    /// `defautTotalDeSonde`). Alimente la relance automatique bornée (`doitSeRelancer`).
    private var cyclesDefautTotal: Int = 0

    /// Nombre de cycles de panne corrélée (>50% des checks KO dans le même cycle) —
    /// informatif/log. Une panne corrélée = problème du moniteur, pas des services.
    private var correlatedCycles: Int = 0
    /// Début de la corrélation (epoch) → escalade sur la DURÉE, pas N cycles consécutifs
    /// (T4 : une panne qui OSCILLE autour du seuil escalade quand même). 0 = pas corrélé.
    private var correlatedSinceTs: TimeInterval = 0
    /// Bons cycles consécutifs : on ne remet le chrono à zéro qu'après 3 (tolérance à
    /// l'oscillation), pas sur un seul bon cycle qui affamerait l'escalade.
    private var correlatedGoodStreak: Int = 0

    /// Durée maximale du gel « panne corrélée ». Au-delà, l'état repasse même
    /// si la corrélation persiste.
    ///
    /// POURQUOI cette borne : le gel n'avait qu'UNE sortie — trois cycles
    /// consécutifs sous 50 % d'échecs — donc INATTEIGNABLE tant que la cause
    /// dure. Mesuré le 2026-09-15 : un gel de 3 h 28 (13 164 s), pendant lequel
    /// l'écran affichait « 19 services actifs » — photographie figée du dernier
    /// bon cycle — À CÔTÉ de « déconnecté », verdict frais du disjoncteur. Deux
    /// vérités d'époques différentes présentées ensemble, sans que rien
    /// n'indique que la première était périmée.
    ///
    /// Passé l'escalade, l'alerte consolidée est déjà partie : continuer à
    /// cacher l'état ne protège plus personne, ça ment. On borne au même seuil
    /// que l'escalade pour n'avoir qu'un seul concept de durée.
    nonisolated static let maxCorrelatedFreezeSeconds: TimeInterval = 600

    /// Ce que le produit a inscrit auprès du moteur (P2f) : la source de `services.yaml`, la mesure de la flotte, le
    /// redémarrage automatique. Dans le produit privé, le module du moteur (scp et SSH sur le serveur) ; sans module, le moteur public.
    private let registre = RegistreMoteur.produit

    /// Plus grand nombre de conteneurs vus en marche lors d'un cycle SAIN.
    /// Sert de référence DÉRIVÉE : aucun seuil en dur, on se compare à ce que
    /// cette machine fait réellement tourner. La MESURE vient du module qui connaît l'hôte des conteneurs
    /// (`ExtensionMoteur.flotte`, dans le produit privé, l'alias SSH du serveur ; ⚠ jamais `cfg.monitor.anchorHost`, une cible TCP
    /// absente du YAML servi, vers laquelle un `ssh` échouait en silence).
    private var flotteSaineConnue: Int = 0

    /// Faut-il alerter, ou la flotte prouve-t-elle que ce sont les SONDES qui
    /// échouent et non les services ?
    ///
    /// POURQUOI : un check HTTP qui expire depuis le Mac ne dit rien de la
    /// santé d'un conteneur. Mesuré le 2026-09-15 — 29 checks sur 39 en échec,
    /// 0 conteneur en panne, serveur simplement saturé. L'utilisateur recevait les
    /// alertes des 29.
    ///
    /// Règle de sûreté, non négociable : une corroboration ABSENTE (`nil`) ou
    /// incertaine laisse TOUJOURS passer l'alerte. Seule une corroboration
    /// POSITIVE — la flotte est intacte — peut faire taire.
    nonisolated static func doitAlerter(flotte: Checks.FlotteDocker?,
                                        flotteSaineConnue: Int) -> Bool {
        guard let f = flotte else { return true }          // pas mesuré
        if f.enRedemarrage > 0 { return true }             // vraie panne
        guard flotteSaineConnue > 0 else { return true }   // pas de reference
        // Flotte intacte (>= 90 % de la reference) => les services vont bien,
        // ce sont les sondes qui echouent. On se tait.
        return Double(f.enMarche) < Double(flotteSaineConnue) * 0.9
    }

    /// Faut-il geler l'état pour ce cycle ?
    ///
    /// Pure exprès : la décision était noyée dans la boucle asynchrone, donc
    /// intestable — et c'est précisément pour ça qu'aucun banc ne couvrait le
    /// disjoncteur quand le gel de 3 h 28 est survenu.
    ///
    /// - `failFraction` : part des checks KO dans CE cycle.
    /// - `correlatedSinceTs` : début de la corrélation (0 = pas corrélé).
    /// - `now` : instant courant, injecté pour que le banc maîtrise le temps.
    nonisolated static func doitGelerLEtat(failFraction: Double,
                               correlatedSinceTs: TimeInterval,
                               now: TimeInterval) -> Bool {
        guard failFraction > 0.5 else { return false }
        // Premier cycle corrélé : on gèle, c'est le cas que la protection sert.
        guard correlatedSinceTs != 0 else { return true }
        return (now - correlatedSinceTs) < maxCorrelatedFreezeSeconds
    }

    // MARK: - Défaut de sonde ≠ panne de service

    typealias ResultatDeSonde = (service: ServiceConfig, result: CheckResult)

    /// Sépare les sondes qui ont MESURÉ de celles que le Mac n'a PAS pu lancer (`probeFault`).
    ///
    /// POURQUOI un tri en UN seul point, avant la corrélation : le 04/11/2026 ~30 sondes ont échoué
    /// en 40 ms parce que le processus n'avait plus de flux réseau. Traitées comme des échecs de
    /// service, elles ont nourri le dénominateur du gel corrélé, le quorum de la panne massive ET la
    /// machine à états (fausses alertes Telegram). Un défaut de sonde ne dit RIEN d'un service :
    /// il n'entre ni dans un dénominateur, ni dans un quorum, ni dans `applyResult`.
    nonisolated static func trierDefautsDeSonde(_ results: [ResultatDeSonde])
        -> (mesures: [ResultatDeSonde], defauts: [ResultatDeSonde]) {
        var mesures: [ResultatDeSonde] = []
        var defauts: [ResultatDeSonde] = []
        for r in results {
            if r.result.probeFault { defauts.append(r) } else { mesures.append(r) }
        }
        return (mesures, defauts)
    }

    /// Le défaut est-il TOTAL ? Toutes les sondes qui passent par une session réseau du processus
    /// (`http`, `netdata-alarms`, `plex-remote`) sont en défaut, et il y en a au moins une.
    ///
    /// « Total » ne se mesure PAS sur tous les services : les sondes `tcp` et `ssh-*` ouvrent leurs
    /// connexions autrement et continuaient de répondre le 04/11 — un « tout est en défaut » exigé sur
    /// elles ne se produirait jamais, et la relance resterait lettre morte.
    ///
    /// Limite connue : une alarme Netdata lue depuis son cache de 60 s revient « ok » et empêche un
    /// cycle d'être total. Le cache expire en 60 s, donc la relance attend au plus ~2 cycles de plus.
    /// `registre` : qui dit quels types passent par une session réseau (les types inscrits le déclarent, P2f).
    nonisolated static func defautTotalDeSonde(_ results: [ResultatDeSonde], registre: RegistreMoteur = .produit) -> Bool {
        let parSession = results.filter { $0.service.type.utiliseUneSessionReseau(registre) }
        return !parSession.isEmpty && parSession.allSatisfy { $0.result.probeFault }
    }

    /// Cycles totaux de suite avant de se relancer.
    nonisolated static let cyclesTotauxPourRelancer = 3

    /// Intervalle minimal entre deux sorties provoquées par ce chemin : un défaut qui SURVIT à la
    /// relance (cause hors du processus) ne doit jamais faire une boucle de relances.
    nonisolated static let delaiMinimumEntreRelances: TimeInterval = 6 * 3600

    /// Compteur de cycles totaux CONSÉCUTIFS : un seul cycle qui n'est pas total le remet à zéro.
    nonisolated static func cyclesTotauxApres(_ precedent: Int, defautTotal: Bool) -> Int {
        defautTotal ? precedent + 1 : 0
    }

    // MARK: - Ancre : cécité ≠ ancre impossible à sonder

    /// Le cycle est-il AVEUGLE ? Seulement quand l'ancre NE RÉPOND PAS (le Mac a perdu le réseau).
    /// Une ancre « impossible à sonder » (EMFILE, ENFILE, ENOMEM, ENOBUFS) ne dit rien du réseau : le Mac
    /// n'a pas pu OUVRIR la sonde. C'est un défaut de sonde, pas une cécité.
    ///
    /// POURQUOI : sous un épuisement de descripteurs, `socket()` échoue localement. L'ancre passait à
    /// « injoignable », CHAQUE cycle prenait la branche cécité, le compteur de défaut total revenait à
    /// zéro avant d'avoir compté, et la relance bornée ne partait jamais — pile le cas qu'elle sert.
    nonisolated static func cycleAveugle(_ ancre: Checks.EtatAncre) -> Bool { ancre == .injoignable }

    /// errno de l'ancre quand elle est un défaut de sonde du Mac, nil sinon.
    nonisolated static func defautDeLAncre(_ ancre: Checks.EtatAncre) -> Int? {
        if case .impossibleASonder(let code) = ancre { return code }
        return nil
    }

    /// Sondes que le Mac n'a pas pu lancer dans le cycle : celles des services, PLUS l'ancre si elle
    /// est elle-même un défaut. Alimente `probe_fault`, l'avis unique et les dénominateurs affichés.
    nonisolated static func nombreDeSondesEnDefaut(services: Int, ancre: Checks.EtatAncre) -> Int {
        services + (defautDeLAncre(ancre) == nil ? 0 : 1)
    }

    /// Compteur de cycles totaux après un cycle. Une cécité réelle le remet à zéro (on ne mesure rien) ;
    /// une ancre impossible à sonder, NON : le défaut compte, c'est ce qui arme la relance.
    nonisolated static func cyclesTotauxPourCycle(precedent: Int, ancre: Checks.EtatAncre,
                                                  defautTotal: Bool) -> Int {
        cycleAveugle(ancre) ? 0 : cyclesTotauxApres(precedent, defautTotal: defautTotal)
    }

    /// Faut-il sortir pour que launchd relance l'app ? Pure, donc testable sans processus.
    ///
    /// Un horodatage dans le FUTUR (horloge reculée, fichier copié) compte comme « récent » :
    /// dans le doute on ne sort pas.
    nonisolated static func doitSeRelancer(cyclesTotaux: Int, derniereSortie: Date?,
                                           maintenant: Date) -> Bool {
        guard cyclesTotaux >= cyclesTotauxPourRelancer else { return false }
        return delaiEcoule(derniereSortie: derniereSortie, maintenant: maintenant)
    }

    /// Le délai minimal entre deux relances est-il écoulé ? (Jamais relancé = oui.) Borne STRICTE ;
    /// un horodatage dans le futur compte comme récent. Partagé par la décision et par la raison.
    nonisolated static func delaiEcoule(derniereSortie: Date?, maintenant: Date) -> Bool {
        guard let derniere = derniereSortie else { return true }
        return maintenant.timeIntervalSince(derniere) > delaiMinimumEntreRelances
    }

    /// Pourquoi l'app se relancera (ou non) si le défaut dure. Pure, et COHÉRENTE avec la décision :
    /// `.prevue` ⇔ le défaut est total ET la relance est permise ET le délai est écoulé, c'est-à-dire
    /// exactement les trois conditions de `doitSeRelancer` + `permise` (hors compteur de cycles, qui ne
    /// fait qu'attendre). Le mur affiche cette raison : il ne promet « elle va se relancer » que si c'est vrai.
    ///
    /// Ordre : `partielle` d'abord (un défaut partiel n'arme jamais la relance, quel que soit le reste),
    /// puis `coupee`, `enPause`, `tropRecente`.
    nonisolated static func raisonDeRelance(defautTotal: Bool, reglageActif: Bool, pauseLaunchd: Bool,
                                            derniereSortie: Date?, maintenant: Date)
        -> ProbeFaultRelaunch.Raison {
        guard defautTotal else { return .partielle }
        guard reglageActif else { return .coupee }
        guard !pauseLaunchd else { return .enPause }
        guard delaiEcoule(derniereSortie: derniereSortie, maintenant: maintenant) else { return .tropRecente }
        return .prevue
    }

    /// Part des sondes MESURÉES en échec dans le cycle. Le dénominateur est le nombre de sondes qui
    /// ont mesuré, jamais le nombre de services : 30 défauts de sonde + 3 mesures OK = 0 %, pas 91 %.
    nonisolated static func fractionEnEchec(_ mesures: [ResultatDeSonde]) -> Double {
        guard !mesures.isEmpty else { return 0 }
        return Double(mesures.filter { !$0.result.ok }.count) / Double(mesures.count)
    }

    /// Ce que le moteur sait dire d'un cycle à l'écran. UNE table pour les drapeaux du bloc `system`,
    /// pour qu'un cas ne puisse plus dire autre chose que ce qu'il est.
    enum VerdictDeCycle: Sendable {
        /// L'ancre réseau ne répond pas : le moniteur ne voit rien.
        case cecite
        /// Plus de la moitié des sondes mesurées échouent, l'ancre répond : état gelé.
        case gelCorrele
        /// Panne massive apparente mais la flotte est intacte : les sondes sont en cause.
        case pannesDeSondesEtouffees
        /// Cycle ordinaire.
        case mesure
    }

    /// `monitor_blind` = cécité RÉELLE (ancre). Le gel corrélé écrivait aussi `monitor_blind: true`,
    /// donc le mur disait « le moniteur est aveugle » alors que l'ancre répondait : il écrit
    /// désormais `probes_suspect`.
    nonisolated static func drapeaux(pour verdict: VerdictDeCycle)
        -> (monitorBlind: Bool, probesSuspect: Bool) {
        switch verdict {
        case .cecite: return (true, false)
        case .gelCorrele, .pannesDeSondesEtouffees: return (false, true)
        case .mesure: return (false, false)
        }
    }

    /// Bloc `system` de services.json — pur, pour que les clés que lit le mur soient testées.
    ///
    /// `monitor_blind` = l'ancre réseau ne répond pas (cécité réelle). `probe_fault` = nombre de
    /// sondes que le Mac n'a pas pu lancer ; `probes_suspect` = presque tout échoue MAIS le serveur
    /// tourne (gel corrélé ou panne massive étouffée) : états non fiables, sans être une cécité.
    /// `probe_fault_ids` = les SERVICES en défaut (jamais l'ancre, qui n'en est pas un) : le mur ne
    /// recolore que ceux-là, un vrai « en panne » d'un autre service reste une panne.
    /// `probe_fault_relaunch` = pourquoi l'app se relancera ou non (`ProbeFaultRelaunch.Raison`).
    nonisolated static func systemBlock(pollIntervalSeconds: Int, flapThreshold: Int,
                                        stableCycles: Int, configAgeSeconds: Int?,
                                        totalServices: Int, macAsleep: Bool,
                                        monitorBlind: Bool, probeFault: Int,
                                        probesSuspect: Bool,
                                        probeFaultIds: [String] = [],
                                        probeFaultRelaunch: ProbeFaultRelaunch.Raison? = nil) -> [String: Any] {
        var bloc: [String: Any] = [
            "poll_interval_seconds": pollIntervalSeconds,
            "flap_threshold": flapThreshold,
            "stable_cycles": stableCycles,
            // NSNull, pas `nil as Any` : JSONSerialization refuse un Optional vide et le fichier entier
            // ne s'écrivait plus (le mur le voyait alors périmé).
            "config_age_seconds": configAgeSeconds.map { $0 as Any } ?? NSNull(),
            "total_services": totalServices,
            "mac_asleep": macAsleep,
            "monitor_blind": monitorBlind,
            "probe_fault": probeFault,
            "probes_suspect": probesSuspect,
            // Les services dont la sonde n'a PAS pu être lancée ce cycle (triés : un fichier stable).
            // Toujours présent (liste vide hors défaut) ; un fichier d'AVANT n'a pas la clé = liste vide.
            "probe_fault_ids": probeFaultIds.sorted(),
        ]
        // Présent seulement quand un défaut existe : sinon il n'y a rien à promettre ni à expliquer.
        if let raison = probeFaultRelaunch { bloc["probe_fault_relaunch"] = raison.rawValue }
        return bloc
    }

    /// Formateur ISO pour préfixer les logs d'un timestamp — indispensable
    /// pour dater un futur incident dans swift-stderr.log.
    private static let logFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Chemin du log fichier du moteur — INDISPENSABLE dans l'app fusionnée :
    /// lancée via `open` (LaunchServices), elle n'a pas de stderr visible. On
    /// trace donc aussi sur disque pour rester débuggable.
    private static let engineLogURL: URL = IdentiteProduit.courante.dossierEtat.appending(path: "engine.log")

    /// Log horodaté sur stderr ET fichier (`engine.log` dans le dossier d'état du moteur).
    private func log(_ msg: String) {
        let ts = Self.logFormatter.string(from: Date())
        let line = "[\(ts)] [backend] \(msg)\n"
        FileHandle.standardError.write(Data(line.utf8))
        guard let data = line.data(using: .utf8) else { return }
        JournalMoteur.tourner(Self.engineLogURL)
        if let h = try? FileHandle(forWritingTo: Self.engineLogURL) {
            defer { try? h.close() }
            _ = try? h.seekToEnd(); try? h.write(contentsOf: data)
        } else {
            try? data.write(to: Self.engineLogURL)
        }
    }

    /// Met à jour le timestamp d'alerte local après un envoi par service réussi.
    private func markAlertSent(serviceId: String) {
        var s = runtimeStore.get(serviceId)
        s.lastAlertTs = Date().timeIntervalSince1970
        s.lastAlertSource = sourceTag
        runtimeStore.set(serviceId, s)
    }

    // MARK: - Alerting par service (regroupé)

    /// Alertes down et « revenu » des services confiés à l'alerting par service ce cycle. La décision est pure
    /// (`PlanAlertes`) ; ici seulement les E/S : UNE lecture du cooldown partagé pour le lot, les envois, et l'issue de
    /// chacun reportée sur les drapeaux (persistés au `saveLocal` de fin de cycle).
    private func alerterParService(_ outcomes: [ApplyOutcome], cfg: WatchdogConfig) async {
        let catalogue = CatalogueAlertes(services: cfg.servicesMac)
        let reglages = ReglagesAlertes(cooldownSecondes: cfg.telegram.cooldownSeconds,
                                       retourNotifie: cfg.telegram.recoveryNotify, source: sourceTag)
        let mesures = outcomes.map(\.serviceId)

        // Dit une fois, à la rechute : le délai se juge ensuite en silence, cycle après cycle.
        let rechutes = outcomes.filter(\.alertDown).map(\.serviceId).filter {
            let s = runtimeStore.get($0)
            return s.pendingDownAlert && PlanAlertes.attendLaFinDuDelai(s, maintenant: Date().timeIntervalSince1970, reglages: reglages)
        }
        if !rechutes.isEmpty { log(Self.ligneEnAttente(rechutes, catalogue: catalogue)) }

        switch PlanAlertes.decisionDown(store: runtimeStore, mesures: mesures, catalogue: catalogue,
                                        maintenant: Date().timeIntervalSince1970, reglages: reglages) {
        case .rien:
            break
        case .retenir(let ids, let depuis):
            log("ALERT retenue (regroupement, \(Int(depuis))s/\(Int(reglages.fenetreSecondes))s, d'autres services "
                + "tombent) : \(ids.map(catalogue.nom).joined(separator: ", "))")
        case .envoyer(let ids):
            let enCooldown = await TelegramClient.servicesEnCooldown(
                ids, cooldownSeconds: reglages.cooldownSecondes,
                planchersLocaux: Dictionary(ids.map { ($0, runtimeStore.get($0).lastAlertTs) },
                                            uniquingKeysWith: { a, _ in a }))
            if !enCooldown.isEmpty {
                log(Self.ligneEnAttente(Array(enCooldown.keys), catalogue: catalogue))
            }
            let messages = PlanAlertes.messagesDown(ids: ids, enCooldown: enCooldown, store: &runtimeStore,
                                                    catalogue: catalogue, reglages: reglages)
            await envoyer(messages, catalogue: catalogue)
        }

        switch PlanAlertes.decisionRetour(store: runtimeStore, mesures: mesures, catalogue: catalogue,
                                          maintenant: Date().timeIntervalSince1970, reglages: reglages) {
        case .rien:
            break
        case .retenir(let ids, let depuis):
            log("RECOVERY retenue (regroupement, \(Int(depuis))s/\(Int(reglages.fenetreSecondes))s, la panne commune "
                + "n'est pas finie) : \(ids.map(catalogue.nom).joined(separator: ", "))")
        case .envoyer(let ids):
            let messages = PlanAlertes.messagesRetour(ids: ids, store: &runtimeStore, catalogue: catalogue,
                                                      maintenant: Date().timeIntervalSince1970, reglages: reglages)
            await envoyer(messages, catalogue: catalogue)
        }

        // Auto-restart UNIQUEMENT au passage initial en down (pas sur les rejouées), si configuré ET pas en mode
        // panne massive (cette fonction n'est appelée que sous le quorum : pas de restarts en cascade pendant une
        // coupure réseau du moniteur). Indépendant de la retenue : redémarrer n'attend pas le message.
        for o in outcomes where o.alertDown {
            guard let ar = o.autoRestart, ar.enabled, let container = o.restartContainer else { continue }
            // Aucun module ne redémarre de conteneur (build sans module) : dit au journal, rien n'est lancé ni envoyé.
            guard let redemarreur = registre.redemarreur else {
                log("AUTORESTART \(o.serviceName) [\(container)] indisponible : aucun module ne redémarre de conteneur")
                continue
            }
            let (ok, msg) = await redemarreur.tenter(
                hote: ar.host, conteneur: container, cooldownSeconds: ar.cooldownSeconds
            )
            log("AUTORESTART \(o.serviceName) [\(container)@\(ar.host)] -> \(ok ? "OK" : "ECHEC") : \(msg)")
            let icon = ok ? "🔄" : "⚠️"
            _ = await TelegramClient.post(text: "\(icon) Auto-restart \(o.serviceName) [\(container)] : \(msg)",
                                          event: .autoRestart)
        }
    }

    private static func ligneEnAttente(_ ids: [String], catalogue: CatalogueAlertes) -> String {
        "ALERT en attente (délai entre deux alertes : part à sa fin si la panne dure) : "
            + catalogue.trier(ids).map(catalogue.nom).joined(separator: ", ")
    }

    /// Envoie les messages prévus et reporte l'issue de chacun. Les lignes du journal gardent les préfixes d'avant
    /// (« ALERT sent: », « RECOVERY sent: ») pour les comptes ; un message groupé dit « groupée » et son nombre.
    private func envoyer(_ messages: [MessagePrevu], catalogue: CatalogueAlertes) async {
        for m in messages {
            let issue = await TelegramClient.envoyer(texte: m.texte, ids: m.ids, source: sourceTag,
                                                     event: m.genre == .down ? .down : .recovery)
            PlanAlertes.appliquer(issue, a: m, store: &runtimeStore,
                                  maintenant: Date().timeIntervalSince1970, source: sourceTag)
            let noms = m.ids.map(catalogue.nom).joined(separator: ", ")
            let prefixe = m.genre == .down ? "ALERT" : "RECOVERY"
            switch issue {
            case .sent:
                log(m.groupe ? "\(prefixe) groupée sent (\(m.ids.count)): \(noms)" : "\(prefixe) sent: \(noms)")
            case .failedToSend:
                log("\(prefixe) en attente (envoi échoué, sera rejouée): \(noms)")
            case .skippedCooldown, .skippedDisabled:
                log("\(prefixe) non envoyée (notification coupée) : \(noms)")
            }
        }
    }

    // MARK: - Lifecycle

    func start() async {
        guard !isRunning else { return }
        isRunning = true
        activite = ProcessInfo.processInfo.beginActivity(options: ActiviteMoteur.options, reason: ActiviteMoteur.raison)

        // Charge le state local d'abord (peut être pré-rempli par Python).
        runtimeStore = (try? StatePersistence.loadLocal()) ?? RuntimeStore()

        // Setup observers
        sleepObserver.onSleep = { [weak self] in
            self?.log("sleep détecté — poll en pause")
        }
        sleepObserver.onWake = { [weak self] in
            self?.log("wake — refresh immédiat")
            self?.refreshNow = true
        }
        sleepObserver.start()

        refreshWatcher.onRefresh = { [weak self] in
            self?.log("refresh.request reçu")
            self?.refreshNow = true
        }
        refreshWatcher.start()

        pollTask = Task { [weak self] in
            await self?.runLoop()
        }
        log("started")
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        sleepObserver.stop()
        refreshWatcher.stop()
        if let a = activite { ProcessInfo.processInfo.endActivity(a); activite = nil }
        isRunning = false
    }

    // MARK: - Main loop

    private func runLoop() async {
        while !Task.isCancelled {
            // Si le Mac dort, on attend qu'il se réveille (pas de poll inutile).
            if sleepObserver.isAsleep {
                try? await Task.sleep(for: .seconds(5))
                continue
            }

            // Refresh config si > 5min depuis le dernier fetch ou si pas de config.
            await refreshConfigIfNeeded()

            guard let cfg = config else {
                // Pas de config disponible — wait + retry.
                try? await Task.sleep(for: .seconds(10))
                continue
            }

            let services = cfg.servicesMac
            let cycleStart = Date()

            // Poll de tous les services + sonde de l'ancre réseau, en parallèle.
            async let anchorTask = Checks.etatDeLAncre(
                host: cfg.monitor.anchorHost,
                port: cfg.monitor.anchorPort,
                timeoutSeconds: cfg.monitor.anchorTimeoutSeconds
            )
            let batch = await PollOrchestrator.runCycle(services: services)
            let ancre = await anchorTask

            // Arrêt du moteur PENDANT le cycle : toutes les sondes en vol reviennent « HTTP cancelled ».
            // Ce n'est pas une panne de 33 services : on jette le cycle, on ne touche ni état ni alerte.
            if Task.isCancelled { return }

            // ── Disjoncteur self-santé ────────────────────────────────────
            // Ancre injoignable → le moniteur est aveugle, ses checks ne
            // valent rien. On NE touche PAS l'état des services et on
            // n'alerte pas : juste un avis throttlé (max 1/h).
            if Self.cycleAveugle(ancre) {
                log("BLIND — ancre \(cfg.monitor.anchorHost):\(cfg.monitor.anchorPort) "
                    + "injoignable ; \(batch.downCount)/\(services.count) checks KO ignorés")
                // Avis throttlé en mémoire (max 1/h). post() échouera de
                // toute façon sans réseau — il passera dès qu'il revient.
                if Date().timeIntervalSince(lastBlindNoticeTs) > 3600 {
                    if await TelegramClient.post(
                        text: TelegramClient.formatBlindMessage(anchor: cfg.monitor.anchorHost),
                        event: .blind
                    ) {
                        lastBlindNoticeTs = Date()
                        log("avis 'surveillance en pause' envoyé")
                    }
                }
                blindActive = true
                // cécité : on ne mesure rien, ce n'est pas un cycle de défaut total
                cyclesDefautTotal = Self.cyclesTotauxPourCycle(precedent: cyclesDefautTotal, ancre: ancre,
                                                              defautTotal: false)
                stableCycles = 0
                dumpServicesMeta(config: cfg, anyDownCount: 0, verdict: .cecite)
                await waitCancellable(seconds: TimeInterval(cfg.pollIntervalSeconds))
                continue
            }

            // Moniteur en ligne. Si on sortait d'une cécité, le signaler une fois.
            if blindActive {
                log("réseau retrouvé — surveillance reprise")
                _ = await TelegramClient.post(text: TelegramClient.formatBlindRecoveryMessage(),
                                              event: .blindRecovery)
                blindActive = false
            }

            // ── Défaut de sonde ≠ panne de service ────────────────────────
            // Les sondes que le Mac n'a PAS pu lancer (plus de flux réseau : ENOMEM…) sortent ICI,
            // avant la corrélation et le quorum : elles n'y comptent ni comme échec ni comme
            // succès, et n'atteignent jamais la machine à états. Un seul avis pour toute la flotte.
            let (mesures, defauts) = Self.trierDefautsDeSonde(batch.results)
            // Un membre de la panne massive qui n'est plus sondé du tout (service retiré ou désactivé)
            // ne pourra jamais être « mesuré OK » : il ne doit pas garder la panne ouverte à jamais.
            panneMassive.elaguer(sondes: batch.results.map(\.service.id))
            // L'ancre peut être elle-même un défaut de sonde (le Mac n'a pas pu OUVRIR la sonde) : elle
            // compte avec les autres, et on ne sait alors rien du réseau (cf `cycleAveugle`).
            let ancreEnDefaut = Self.defautDeLAncre(ancre)
            let nbDefauts = Self.nombreDeSondesEnDefaut(services: defauts.count, ancre: ancre)
            let raisonRelance = await suivreDefautsDeSonde(batch: batch, defauts: defauts, ancre: ancre, cfg: cfg)
            // Les SERVICES dont la sonde n'a pas pu être lancée (jamais l'ancre) : le mur ne recolore qu'eux.
            let idsEnDefaut = defauts.map(\.service.id)
            let mesuresKO = mesures.filter { !$0.result.ok }.count

            // ── Disjoncteur "panne corrélée" ──────────────────────────────
            // Si >50% des services MESURÉS échouent dans le MÊME cycle, c'est le
            // moniteur (réseau du Mac qui blipe), pas N pannes réelles
            // simultanées. On NE bascule PAS l'état → le menubar garde le
            // dernier état connu (fini le "3/24" en rafale). Si la panne
            // corrélée persiste au-delà du gel (600 s), elle passe par le chemin
            // normal : quorum, corroboration par la flotte, UNE alerte consolidée.
            let rawFailFraction = Self.fractionEnEchec(mesures)
            let cycleEstCorrele = rawFailFraction > 0.5
            // Le gel est BORNÉ : passé maxCorrelatedFreezeSeconds l'état repasse,
            // sinon l'écran reste figé indéfiniment sur une photographie périmée.
            let maintenant = Date().timeIntervalSince1970
            let ageDuGel = correlatedSinceTs == 0 ? 0 : maintenant - correlatedSinceTs
            let gele = Self.doitGelerLEtat(failFraction: rawFailFraction,
                                           correlatedSinceTs: correlatedSinceTs,
                                           now: maintenant)
            if cycleEstCorrele && !gele {
                log("CORRELE — gel borne atteint (\(Int(ageDuGel))s >= "
                    + "\(Int(Self.maxCorrelatedFreezeSeconds))s) -> etat LIBERE, "
                    + "l ecran reflete de nouveau la mesure")
            }
            if gele {
                correlatedCycles += 1
                correlatedGoodStreak = 0
                let nowTs = Date().timeIntervalSince1970
                if correlatedSinceTs == 0 { correlatedSinceTs = nowTs }
                let sustained = nowTs - correlatedSinceTs
                log("CORRELE — \(mesuresKO)/\(mesures.count) checks KO en un cycle "
                    + "(depuis \(Int(sustained))s) -> etat gele, menubar inchange ; "
                    + ActiviteMoteur.resumeKO(mesures))
                // PAS d'escalade ici : le gel est borné à `maxCorrelatedFreezeSeconds` (600 s), donc
                // « gelé ET corrélé depuis ≥ 600 s » n'arrive jamais (revue codex du 08/10 : cette
                // escalade était du code mort). Une panne corrélée qui DURE sort du gel et passe par le
                // chemin normal (quorum → corroboration par la flotte Docker → alerte consolidée) : toute
                // alerte est corroborée (449b9cc), une escalade d'ici l'aurait contourné.
                stableCycles = 0
                // `probes_suspect`, PAS `monitor_blind` : l'ancre répond (on est passé devant la
                // cécité), ce sont les sondes qui sont suspectes. Écrire `monitor_blind` ici faisait
                // dire au mur « le moniteur est aveugle » alors qu'il voyait le réseau.
                dumpServicesMeta(config: cfg, anyDownCount: 0, verdict: .gelCorrele,
                                 probeFault: nbDefauts, probeFaultIds: idsEnDefaut,
                                 probeFaultRelaunch: raisonRelance)
                await waitCancellable(seconds: TimeInterval(cfg.pollIntervalSeconds))
                continue
            }
            // Cycle « bon » : on ne déclare la corrélation finie qu'après 3 bons cycles
            // consécutifs (tolérance — sinon l'oscillation remet le chrono à zéro et
            // l'escalade n'arrive jamais).
            // `cycleEstCorrele` est nécessaire ici depuis que le gel est borné :
            // un cycle MAUVAIS peut désormais atteindre ce point (gel expiré), et
            // le compter comme « bon » relancerait la sortie sur des échecs.
            if correlatedSinceTs != 0 && !cycleEstCorrele {
                correlatedGoodStreak += 1
                if correlatedGoodStreak >= 3 {
                    correlatedSinceTs = 0; correlatedGoodStreak = 0; correlatedCycles = 0
                }
            } else if cycleEstCorrele {
                // Gel expiré : un mauvais cycle rompt la série, sinon bons et mauvais alternés réarmaient un gel de 600 s.
                correlatedGoodStreak = 0
            }

            // State machine sur chaque résultat — SANS effet Telegram : le
            // backend décide ensuite l'alerting par service ou consolidé.
            // Seules les sondes MESURÉES y entrent (cf `trierDefautsDeSonde`).
            let outcomes = mesures.map {
                applyResult(svc: $0.service, result: $0.result, config: cfg)
            }
            // Les transitions deviennent des drapeaux AVANT toute branche (panne massive, étouffée, par service) : une
            // alerte confirmée pendant un cycle de masse dont le message n'a pas pu partir reste « à envoyer », au lieu
            // d'être perdue quand le cycle suivant redescend sous le quorum.
            PlanAlertes.noterTransitions(
                outcomes.map { TransitionDuCycle(id: $0.serviceId, alerteDown: $0.alertDown,
                                                 alerteRetour: $0.alertRecovery) },
                dans: &runtimeStore)

            // `down_pending` compte comme instable (→ stableCycles) mais PAS
            // comme panne : seul un "down" confirmé (seuil de flap atteint)
            // entre dans le quorum « panne massive ». Sinon un blip d'un seul
            // cycle suffirait à déclencher une fausse alerte consolidée.
            let notOk = outcomes.filter { $0.isDown }
            let confirmedDown = outcomes.filter { $0.status == "down" }
            // Dénominateur = sondes MESURÉES : un défaut de sonde n'est ni une panne ni un succès.
            let downFraction = mesures.isEmpty
                ? 0.0
                : Double(confirmedDown.count) / Double(mesures.count)

            // Log COMPLET de chaque cycle — capture tout ce qui se passe
            // (= ce que le menubar affiche). Sert à diagnostiquer les
            // récurrences : on voit cycle par cycle quels services tombent.
            let okCount = outcomes.filter { $0.status == "ok" }.count
            // Référence dérivée : on ne retient la flotte que sur un cycle
            // PARFAIT, sinon on mémoriserait une flotte déjà dégradée.
            // Un cycle avec des sondes en défaut n'est pas PARFAIT : la référence n'y est pas fiable.
            if confirmedDown.isEmpty && mesuresKO == 0 && nbDefauts == 0,
               let mesurer = registre.flotte, let f = await mesurer(10),
               f.enMarche > flotteSaineConnue {
                flotteSaineConnue = f.enMarche
                log("flotte saine memorisee : \(f.enMarche) conteneurs")
            }
            let pendingCount = outcomes.filter { $0.status == "down_pending" }.count
            let failNames = mesures.filter { !$0.result.ok }
                .map { $0.service.name }.joined(separator: ", ")
            log("cycle ancre=\(ancreEnDefaut.map { "non sondable (errno \($0))" } ?? "OK") "
                + "ok=\(okCount) pending=\(pendingCount) "
                + "down=\(confirmedDown.count) checksKO=\(mesuresKO)"
                + (nbDefauts == 0 ? "" : " sondesEnDefaut=\(nbDefauts)")
                + (failNames.isEmpty ? "" : " [KO: \(failNames)]"))

            // Issue d'une panne massive EN COURS, lue sur la mesure de ce cycle (nil = pas de panne massive).
            let issueDePanne = panneMassive.issue(
                statuts: Dictionary(outcomes.map { ($0.serviceId, $0.status) }, uniquingKeysWith: { $1 }))

            if downFraction > cfg.monitor.blindQuorumFraction {
                // Corroboration par la FLOTTE avant d'alerter : l'ancre TCP ne
                // prouve que la pile réseau, pas la capacité à servir.
                // Aucun module pour la mesurer = pas mesurée (nil) : l'alerte passe, jamais l'inverse.
                let flotte: Checks.FlotteDocker? = await registre.flotte?(10)
                // Une ancre impossible à sonder ne prouve PAS que le Mac a du réseau : « panne massive
                // RÉELLE (ancre OK) » ne peut pas être affirmée, on ne l'alerte pas.
                let ancreMuette = ancreEnDefaut != nil
                if ancreMuette || !Self.doitAlerter(flotte: flotte,
                                                    flotteSaineConnue: flotteSaineConnue) {
                    log(ancreMuette
                        ? "MASS OUTAGE ETOUFFE — \(confirmedDown.count)/\(mesures.count) checks KO mais "
                          + "l'ancre est impossible à sonder (errno \(ancreEnDefaut ?? 0)) -> PAS d alerte"
                        : "MASS OUTAGE ETOUFFE — \(confirmedDown.count)/\(mesures.count) "
                          + "checks KO mais flotte intacte (\(flotte?.enMarche ?? -1) "
                          + "conteneurs, reference \(flotteSaineConnue), 0 en redemarrage) "
                          + "-> sondes en cause, PAS d alerte")
                    // La MESURE se publie même quand l'alerte est étouffée : les écrans lisent
                    // state.json, pas ce magasin en mémoire. Sans ce save, ils gardaient la
                    // photographie d'avant tant que les sondes échouaient (833 cycles étouffés au
                    // journal jusqu'au 30/09 ; revue codex du 08/10).
                    try? StatePersistence.saveLocal(runtimeStore)
                    stableCycles = 0
                    // Les sondes sont en cause (la flotte est intacte) : états non fiables au mur.
                    dumpServicesMeta(config: cfg, anyDownCount: confirmedDown.count,
                                     verdict: .pannesDeSondesEtouffees, probeFault: nbDefauts,
                                     probeFaultIds: idsEnDefaut, probeFaultRelaunch: raisonRelance)
                    await waitCancellable(seconds: TimeInterval(cfg.pollIntervalSeconds))
                    continue
                }
                // Panne massive RÉELLE (ancre OK) → une seule alerte consolidée.
                log("MASS OUTAGE — \(confirmedDown.count)/\(mesures.count) services down (ancre OK)")
                let mo = await TelegramClient.sendAlertWithCooldown(
                    serviceId: "__mass_outage__",
                    text: TelegramClient.formatMassOutageMessage(
                        downServiceNames: confirmedDown.map(\.serviceName),
                        total: mesures.count
                    ),
                    cooldownSeconds: cfg.telegram.cooldownSeconds, source: sourceTag,
                    event: .massOutage,
                    localFloorTs: runtimeStore.get("__mass_outage__").lastAlertTs
                )
                if mo == .sent { markAlertSent(serviceId: "__mass_outage__") }
                // Latch sauf échec réseau pur (sinon on rejoue au prochain cycle, T1).
                // Les membres se CUMULENT d'un cycle de déclaration à l'autre (cf `PanneMassive.declarer`).
                if mo != .failedToSend {
                    panneMassive.declarer(down: confirmedDown.map(\.serviceId), annoncee: mo == .sent)
                    // Ces services sont dits par CE message : leur alerte retenue (regroupement) ou rejouée ne part
                    // plus à part, et leur retour se dira dans la résolution consolidée. Jamais deux messages.
                    PlanAlertes.absorberDansPanneMassive(confirmedDown.map(\.serviceId), annoncee: mo == .sent,
                                                         store: &runtimeStore)
                }
            } else {
                if issueDePanne == .resolue {
                    // VRAIMENT résolu : chaque membre a été MESURÉ ok dans ce cycle → résolution consolidée,
                    // SI la panne a été annoncée (sinon ce serait un « revenu » sans alerte).
                    log("mass outage résolu (\(panneMassive.membres.count) membre(s) mesurés ok, 0 service down)")
                    if panneMassive.annoncee {
                        let dit = await TelegramClient.post(
                            text: TelegramClient.formatMassRecoveryMessage(total: mesures.count),
                            event: .massRecovery
                        )
                        // Partie : les membres n'ont plus de « revenu » à dire. Pas partie : ceux que l'utilisateur croit en
                        // panne gardent leur drapeau, le plan ci-dessous leur fait un « revenu » (rejoué si besoin).
                        if dit { PlanAlertes.clorePanneMassive(revenus: Array(panneMassive.membres), store: &runtimeStore) }
                    } else {
                        log("mass outage jamais annoncée (cooldown) -> pas de « résolue »")
                    }
                    panneMassive.cloturer()
                } else if issueDePanne == .partielle {
                    // T3 : on est REDESCENDU sous le seuil de masse MAIS des services restent
                    // down → ce n'est PAS « résolu ». On sort du mode panne massive (retour à
                    // l'alerting par-service) SANS annoncer une fausse résolution.
                    // Échappés comme partout : un « < » dans un nom ferait refuser le message entier par Telegram.
                    let names = confirmedDown.map { TelegramClient.echapper($0.serviceName) }.joined(separator: ", ")
                    log("mass outage partiellement résorbé — \(confirmedDown.count) encore down → alerting par-service")
                    if panneMassive.annoncee {
                        let dit = await TelegramClient.post(
                            text: "⚠️ Panne partiellement résorbée — \(confirmedDown.count)/\(mesures.count) service(s) "
                                + "encore down : \(names)",
                            event: .massRecovery
                        )
                        if dit {
                            let statuts = Dictionary(outcomes.map { ($0.serviceId, $0.status) }, uniquingKeysWith: { $1 })
                            PlanAlertes.clorePanneMassive(
                                revenus: panneMassive.membres.filter { statuts[$0] == "ok" }, store: &runtimeStore)
                            // Ceux qu'il nomme « encore down » sont prévenus : ni alerte à part, un « revenu » plus tard.
                            PlanAlertes.absorberDansPanneMassive(confirmedDown.map(\.serviceId), annoncee: true,
                                                                 store: &runtimeStore)
                        }
                    }
                    panneMassive.cloturer()
                } else if issueDePanne == .enAttente {
                    // La panne massive n'est ni résolue ni abandonnée (des membres sont restés sans mesure). On ne dit
                    // RIEN d'elle, et ses membres sont écartés de l'alerting par service (`alerteParService`) : leur
                    // reprise sera dite une fois, dans la résolution consolidée.
                    let okIds = Set(outcomes.filter { $0.status == "ok" }.map(\.serviceId))
                    let sansMesure = panneMassive.membres.subtracting(okIds)
                    log("mass outage en attente — \(sansMesure.count)/\(panneMassive.membres.count) membre(s) "
                        + "sans mesure ok ce cycle (sonde en défaut ?) -> ni résolu ni alerte, verrou conservé")
                }
                // Régime par service, regroupé (cf `PlanAlertes`). Il joue aussi au cycle d'une résolution : une
                // transition d'un service hors panne massive dans ce cycle-là se perdait (branches exclusives).
                await alerterParService(
                    outcomes.filter { panneMassive.alerteParService($0.serviceId, issue: issueDePanne) }, cfg: cfg)
            }

            // Save state local atomic (après l'alerting → lastAlertTs inclus).
            try? StatePersistence.saveLocal(runtimeStore)

            // Des sondes en défaut ne prouvent pas la stabilité : pas de cycle « stable » compté.
            stableCycles = (notOk.isEmpty && nbDefauts == 0) ? (stableCycles + 1) : 0
            dumpServicesMeta(config: cfg, anyDownCount: confirmedDown.count, verdict: .mesure,
                             probeFault: nbDefauts, probeFaultIds: idsEnDefaut,
                             probeFaultRelaunch: raisonRelance)

            let interval = computeNextInterval(config: cfg)
            let elapsed = Date().timeIntervalSince(cycleStart)
            await waitCancellable(seconds: max(0, interval - elapsed))
        }
    }

    /// Tient le registre des défauts de sonde du cycle : avis unique, avis de reprise, et relance
    /// automatique bornée. N'écrit AUCUN état de service (cf `trierDefautsDeSonde`).
    ///
    /// Rend pourquoi l'app se relancera ou non (nil = aucun défaut) : le moteur l'ÉCRIT dans services.json
    /// (`probe_fault_relaunch`), le mur ne le déduit pas.
    @discardableResult
    private func suivreDefautsDeSonde(batch: PollBatch, defauts: [ResultatDeSonde],
                                      ancre: Checks.EtatAncre, cfg: WatchdogConfig)
        async -> ProbeFaultRelaunch.Raison? {
        let nbDefauts = Self.nombreDeSondesEnDefaut(services: defauts.count, ancre: ancre)
        guard nbDefauts > 0 else {
            cyclesDefautTotal = 0
            if probeFaultActive {
                probeFaultActive = false
                log("sondes rétablies — le Mac mesure de nouveau ses services")
                _ = await TelegramClient.post(text: TelegramClient.formatProbeFaultRecoveryMessage(),
                                              event: .probeFaultRecovery)
            }
            return nil
        }

        let total = Self.defautTotalDeSonde(batch.results)
        cyclesDefautTotal = Self.cyclesTotauxPourCycle(precedent: cyclesDefautTotal, ancre: ancre,
                                                      defautTotal: total)
        let code = defauts.compactMap(\.result.probeErrno).first ?? Self.defautDeLAncre(ancre)
        // L'ancre est une sonde de plus : elle compte au numérateur et au dénominateur affichés.
        let totalSondes = batch.results.count + 1
        let reglageActif = ProbeFaultRelaunch.actif()
        let pauseLaunchd = FileManager.default.fileExists(atPath: ProbeFaultRelaunch.sentinellePause.path)
        let relancePermise = ProbeFaultRelaunch.permise(reglageActif: reglageActif, pauseLaunchd: pauseLaunchd)
        let derniereSortie = ProbeFaultRelaunch.derniereSortie()
        let raison = Self.raisonDeRelance(defautTotal: total, reglageActif: reglageActif,
                                          pauseLaunchd: pauseLaunchd, derniereSortie: derniereSortie,
                                          maintenant: Date())
        log("DEFAUT DE SONDE — \(nbDefauts)/\(totalSondes) sondes que le Mac ne peut plus lancer"
            + (code.map { " (errno \($0))" } ?? "")
            + (total ? ", défaut total \(cyclesDefautTotal)/\(Self.cyclesTotauxPourRelancer)" : "")
            + " -> aucun état de service touché, aucune alerte service")
        probeFaultActive = true

        // UN avis pour toute la flotte (max 1/h). Échec d'envoi (très probable : le même défaut
        // touche Telegram) → on réessaie au cycle suivant, sans jamais bloquer la relance.
        if Date().timeIntervalSince(lastProbeFaultNoticeTs) > 3600 {
            if await TelegramClient.post(
                text: TelegramClient.formatProbeFaultMessage(
                    count: nbDefauts, total: totalSondes, errno: code,
                    relaunch: raison == .prevue),
                event: .probeFault
            ) {
                lastProbeFaultNoticeTs = Date()
                log("avis 'sondes en défaut' envoyé")
            }
        }

        guard Self.doitSeRelancer(cyclesTotaux: cyclesDefautTotal,
                                  derniereSortie: derniereSortie,
                                  maintenant: Date()) else { return raison }
        guard relancePermise else {
            log("RELANCE refusée — désactivée par le réglage ou launchd en pause (~/.atelier-dashboard-nowatch)")
            cyclesDefautTotal = 0
            return raison
        }
        await relancerLApp(cycles: cyclesDefautTotal)
        return raison
    }

    /// Sortie propre pour que `dashboard-relaunch.sh` (launchd) relance l'app avec des flux neufs.
    /// Ordre imposé : avis Telegram (le processus ne pourra plus le dire), état sauvé, horodatage
    /// écrit, PUIS `exit(0)`. Sans horodatage écrit on ne sort pas : le garde-fou des 6 h ne
    /// tiendrait plus et une cause extérieure au processus ferait une boucle de relances.
    private func relancerLApp(cycles: Int) async {
        log("RELANCE — \(cycles) cycles de défaut total de suite : l'app se relance")
        _ = await TelegramClient.post(text: TelegramClient.formatProbeFaultRelaunchMessage(cycles: cycles),
                                      event: .probeFault)
        try? StatePersistence.saveLocal(runtimeStore)
        guard ProbeFaultRelaunch.ecrireSortie(Date()) else {
            log("RELANCE annulée — horodatage non écrit (garde-fou 6 h impossible à tenir)")
            cyclesDefautTotal = 0
            return
        }
        exit(0)
    }

    /// Applique la state machine à un résultat de check. N'envoie AUCUN
    /// message Telegram : met seulement à jour le `runtimeStore` et renvoie
    /// la décision. C'est `runLoop` qui décide ensuite quoi notifier (par
    /// service, ou consolidé en cas de panne massive).
    private func applyResult(
        svc: ServiceConfig,
        result: CheckResult,
        config: WatchdogConfig
    ) -> ApplyOutcome {
        // Garde de dernier recours : `trierDefautsDeSonde` écarte les défauts AVANT. Si l'un arrivait
        // ici quand même, il ne doit ni compter comme échec (fausse alerte) ni comme succès (faux
        // « rétabli ») : l'état est laissé tel quel.
        if result.probeFault {
            assertionFailure("un défaut de sonde ne doit jamais atteindre applyResult")
            let courant = runtimeStore.get(svc.id)
            return ApplyOutcome(
                serviceId: svc.id, serviceName: svc.name, status: courant.status,
                isDown: false, alertDown: false, alertRecovery: false,
                rawStatus: result.rawStatus, autoRestart: nil, restartContainer: nil
            )
        }
        let (state, alertDown, alertRecovery) = appliquerMesure(
            runtimeStore.get(svc.id), ok: result.ok, rawStatus: result.rawStatus,
            latencyMs: result.latencyMs, statusCode: result.statusCode,
            flapThreshold: config.flapThresholdChecks, recoveryThreshold: config.recoveryThresholdChecks,
            maintenant: Date().timeIntervalSince1970
        )
        let newStatus = state.status
        runtimeStore.set(svc.id, state)
        let resolvedContainer = svc.autoRestart?.container ?? svc.container
        return ApplyOutcome(
            serviceId: svc.id,
            serviceName: svc.name,
            status: newStatus,
            isDown: newStatus != "ok",
            alertDown: alertDown,
            alertRecovery: alertRecovery,
            rawStatus: result.rawStatus,
            autoRestart: svc.autoRestart,
            restartContainer: resolvedContainer
        )
    }

    // MARK: - Intervalle adaptatif

    /// Calcule le prochain delay. Mirror de _compute_next_poll_interval Python.
    private func computeNextInterval(config: WatchdogConfig) -> TimeInterval {
        let base = TimeInterval(config.pollIntervalSeconds)
        // Accélère pendant 5 min après une transition (compte recent_changes).
        let now = Date().timeIntervalSince1970
        let recentChanges = runtimeStore.states.values.filter {
            $0.status == "down_pending" ||
            ($0.statusSinceTs > 0 && (now - $0.statusSinceTs) < 300)
        }.count
        if recentChanges > 0 {
            return max(10, base / 2)
        }
        if stableCycles >= 5 {
            return min(60, base * 2)
        }
        return base
    }

    /// Attend `seconds` mais interrompt sur refreshNow OU cancellation.
    private func waitCancellable(seconds: TimeInterval) async {
        let endTime = Date().addingTimeInterval(seconds)
        while Date() < endTime {
            if Task.isCancelled { return }
            if refreshNow {
                refreshNow = false
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    // MARK: - Config refresh

    private func refreshConfigIfNeeded() async {
        let age = Date().timeIntervalSince(lastConfigFetch)
        // Une copie locale écrite depuis (écran de visibilité des services) se relit tout de suite.
        let needFetch = (config == nil) || (age > 300) || registre.source.copieModifieeApres(lastConfigFetch)
        guard needFetch else { return }
        do {
            let newConfig = try await registre.source.charger(forcerLaRelecture: false)
            config = newConfig
            lastConfigFetch = Date()
            derniereErreurDeConfig = nil
        } catch {
            let erreur = "\(error)"
            guard erreur != derniereErreurDeConfig else { return }
            derniereErreurDeConfig = erreur
            log("config load failed: \(erreur)")
        }
    }

    // MARK: - Dump services.json

    private func dumpServicesMeta(config: WatchdogConfig, anyDownCount: Int,
                                  verdict: VerdictDeCycle, probeFault: Int = 0,
                                  probeFaultIds: [String] = [],
                                  probeFaultRelaunch: ProbeFaultRelaunch.Raison? = nil) {
        let (monitorBlind, probesSuspect) = Self.drapeaux(pour: verdict)
        var servicesBlock: [String: [String: Any]] = [:]
        for svc in config.servicesMac {
            servicesBlock[svc.id] = [
                "name": svc.name,
                "type": svc.type.rawValue,
                "critical": svc.critical,
                "url": svc.url as Any,
                "host": svc.host as Any,
                "port": svc.port as Any,
                "container": svc.container as Any,
                "path": svc.path as Any,
                "key": svc.checkKey as Any,
                "web_url": svc.webUrl as Any,
                "monitored_by": svc.monitoredBy,
            ]
        }

        let configAge = SourcesDeConfiguration.age(registre.source.copieLocale)

        let systemBlock = Self.systemBlock(
            pollIntervalSeconds: config.pollIntervalSeconds,
            flapThreshold: config.flapThresholdChecks,
            stableCycles: stableCycles,
            configAgeSeconds: configAge,
            totalServices: config.servicesMac.count,
            macAsleep: sleepObserver.isAsleep,
            monitorBlind: monitorBlind,
            probeFault: probeFault,
            probesSuspect: probesSuspect,
            probeFaultIds: probeFaultIds,
            probeFaultRelaunch: probeFaultRelaunch
        )

        let payload: [String: Any] = ["system": systemBlock, "services": servicesBlock]
        guard let data = try? JSONSerialization.data(
            withJSONObject: payload,
            options: [.prettyPrinted, .sortedKeys]
        ) else { return }

        let url = Self.servicesMetaPath
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: .atomic)
    }
}
