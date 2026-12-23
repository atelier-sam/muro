import Testing
import Foundation
@testable import AtelierDashboard

// Le 04/11/2026 le processus ne pouvait plus ouvrir de flux réseau : ~30 sondes ont échoué en 40 ms et le
// mur a peint 30 services « en panne » (et envoyé de fausses alertes) alors qu'ils tournaient. Le moteur
// distingue désormais « défaut de sonde » et « panne de service » (cf MonitorEngineTests/ProbeFaultTests) ;
// ces bancs verrouillent le CÔTÉ MUR : il lit les drapeaux, il ne peint plus de fausse panne, il dit
// pourquoi les états ne sont pas fiables, il ne notifie pas.
//
// Contrat avec le moteur : les noms de clés (`probe_fault`, `probe_fault_ids`, `probe_fault_relaunch`,
// `probes_suspect`, `monitor_blind`) et les valeurs de `probe_fault_relaunch` sont épinglés des DEUX côtés par
// des littéraux (ProbeFaultTests / ProbeFaultExportTests écrivent, ce fichier lit) — les deux cibles de test
// ne se voient pas.

private func json(_ system: String) -> Data {
    Data(#"{"system": \#(system), "services": {}}"#.utf8)
}

// MARK: - Lecture des drapeaux

@Suite("Mur : drapeaux du bloc system")
struct SystemFlagsTests {

    @Test("un services.json sans bloc system, ou absent, n'allume rien")
    func rienNAllume() {
        #expect(ServicesParser.systemFlags(nil) == .init())
        #expect(ServicesParser.systemFlags(Data("{}".utf8)) == .init())
        #expect(ServicesParser.systemFlags(Data("pas du json".utf8)) == .init())
    }

    @Test("clés absentes = false : un fichier d'AVANT ce contrat ne montre rien de neuf")
    func anciensFichiers() {
        let f = ServicesParser.systemFlags(json(#"{"monitor_blind": true, "mac_asleep": false}"#))
        #expect(f == .init(blind: true, asleep: false, probeFault: false, probesSuspect: false))
        #expect(ServicesParser.systemFlags(json("{}")) == .init())
    }

    @Test("probe_fault est un NOMBRE de sondes : > 0 allume, 0 éteint")
    func probeFaultEstUnNombre() {
        #expect(ServicesParser.systemFlags(json(#"{"probe_fault": 30}"#)).probeFault)
        #expect(ServicesParser.systemFlags(json(#"{"probe_fault": 1}"#)).probeFault)
        #expect(!ServicesParser.systemFlags(json(#"{"probe_fault": 0}"#)).probeFault)
    }

    @Test("probes_suspect est un booléen")
    func probesSuspect() {
        #expect(ServicesParser.systemFlags(json(#"{"probes_suspect": true}"#)).probesSuspect)
        #expect(!ServicesParser.systemFlags(json(#"{"probes_suspect": false}"#)).probesSuspect)
    }

    /// Le bloc EXACT que le moteur écrit (mêmes clés que `Backend.systemBlock`), cycle de défaut de sonde.
    @Test("le bloc réel d'un cycle en défaut de sonde se lit tel quel")
    func blocReel() {
        let bloc = """
        {"poll_interval_seconds": 30, "flap_threshold": 2, "stable_cycles": 0, "config_age_seconds": 12,
         "total_services": 33, "mac_asleep": false, "monitor_blind": false,
         "probe_fault": 30, "probes_suspect": false}
        """
        #expect(ServicesParser.systemFlags(json(bloc))
            == .init(blind: false, asleep: false, probeFault: true, probesSuspect: false))
    }

    /// Le bloc du GEL corrélé : l'ancre répond, donc PAS aveugle ; les sondes sont suspectes.
    @Test("le bloc du gel corrélé se lit « sondes suspectes », pas « aveugle »")
    func blocDuGel() {
        let bloc = #"{"monitor_blind": false, "probe_fault": 0, "probes_suspect": true, "mac_asleep": false}"#
        let f = ServicesParser.systemFlags(json(bloc))
        #expect(!f.blind)
        #expect(f.probesSuspect)
    }
}

// MARK: - Santé du flux

@Suite("Mur : flux non fiable")
struct FluxNonFiableFeedTests {

    private func feed(blind: Bool = false, stale: Bool = false,
                      probeFault: Bool = false, probesSuspect: Bool = false) -> FeedHealth {
        FeedHealth(items: [], stale: stale, ageSeconds: 0, monitorBlind: blind, macAsleep: false,
                   probeFault: probeFault, probesSuspect: probesSuspect)
    }

    @Test("non fiable = défaut de sonde OU sondes suspectes")
    func tableDeVerite() {
        #expect(feed(probeFault: true).unreliable)
        #expect(feed(probesSuspect: true).unreliable)
        #expect(feed(probeFault: true, probesSuspect: true).unreliable)
        #expect(!feed().unreliable)
    }

    /// La cécité et la péremption ont leur bannière et ne recolorent pas les services (comportement
    /// d'avant, conservé).
    @Test("cécité et péremption seules ne rendent pas les verdicts non fiables")
    func cecitePeremption() {
        #expect(!feed(blind: true).unreliable)
        #expect(!feed(stale: true).unreliable)
    }
}

// MARK: - Services « non vérifiables »

@Suite("Mur : une fausse panne n'est plus peinte")
@MainActor
struct NonVerifiablesTests {

    private func item(_ nom: String, _ s: ServiceItem.Status, meta: String = "x", log: String? = nil)
        -> ServiceItem {
        ServiceItem(name: nom, status: s, meta: meta, log: log)
    }

    @Test("flux non fiable : un « en panne » devient ambre « non vérifiable »")
    func panneDevientNonVerifiable() {
        let sortie = AppModel.marquerNonVerifiables(
            [item("Plex", .down, meta: "sonde: le Mac ne peut plus sonder (errno 12)"), item("Gitea", .ok)],
            sondesSuspectes: true)
        let plex = sortie[0]
        #expect(plex.status == .warn)
        #expect(plex.meta == "non vérifiable")
        #expect(plex.meta == AppModel.libelleNonVerifiable)
        // Le dernier verdict reste lisible dans le détail (et dit qu'on ne le croit pas).
        #expect(plex.log?.contains("errno 12") == true)
        #expect(plex.log?.contains("non fiable") == true)
    }

    @Test("le détail d'origine est conservé après le dernier verdict")
    func detailConserve() {
        let sortie = AppModel.marquerNonVerifiables(
            [item("Plex", .down, meta: "HTTP timeout", log: "timeout\ntimeout")], sondesSuspectes: true)
        #expect(sortie[0].log?.contains("timeout\ntimeout") == true)
    }

    @Test("ce qui n'est pas « en panne » ne bouge pas, et l'ordre est gardé")
    func lesAutresNeBougentPas() {
        let entree = [item("A", .down), item("B", .warn, meta: "vérification…"), item("C", .ok, meta: "12 ms")]
        let sortie = AppModel.marquerNonVerifiables(entree, sondesSuspectes: true)
        #expect(sortie.map(\.name) == ["A", "B", "C"])
        #expect(sortie[1] == entree[1])
        #expect(sortie[2] == entree[2])
    }

    /// CONTRÔLE : flux fiable, une vraie panne reste une vraie panne (rouge, alerte).
    @Test("flux fiable : la liste est rendue telle quelle, une vraie panne reste une panne")
    func fluxFiableIntact() {
        let entree = [item("Plex", .down, meta: "HTTP 503"), item("Gitea", .ok)]
        #expect(AppModel.marquerNonVerifiables(entree, sondesSuspectes: false) == entree)
    }

    @Test("plus aucun incident dans l'affichage : ni pastille rouge, ni Ambient bloqué par une fausse panne")
    func plusDIncident() {
        var d = DisplayState.mock
        d.services = AppModel.marquerNonVerifiables(
            (0..<30).map { item("S\($0)", .down) } + [item("Tcp", .ok)], sondesSuspectes: true)
        #expect(d.incident == nil)
        #expect(d.criticalIncident == nil)
        #expect(d.hasWarn)
    }

    @Test("« tout va bien » est refusé tant que le flux n'est pas fiable")
    func allClearRefuse() {
        let model = AppModel()
        model.display.services = [item("A", .ok), item("B", .ok)]
        model.feedStale = false; model.monitorBlind = false
        model.probeFault = false; model.probesSuspect = false
        #expect(model.allClear)            // contrôle : sans rien d'allumé, tout va bien

        model.probeFault = true
        #expect(!model.allClear)
        model.probeFault = false; model.probesSuspect = true
        #expect(!model.allClear)
        #expect(model.fluxNonFiable)
    }
}

// MARK: - Bannière

@Suite("Mur : bannière du flux")
struct BandeauFluxTests {

    private func cause(aveugle: Bool = false, sonde: Bool = false, suspect: Bool = false,
                       perime: Bool = false) -> BandeauFlux.Cause? {
        BandeauFlux.pour(aveugle: aveugle, defautDeSonde: sonde, sondesSuspectes: suspect,
                         perime: perime, ageSeconds: 600)?.cause
    }

    @Test("flux sain : aucune bannière")
    func sain() {
        #expect(cause() == nil)
    }

    @Test("chaque cause seule produit sa bannière")
    func chaqueCause() {
        #expect(cause(aveugle: true) == .aveugle)
        #expect(cause(sonde: true) == .defautDeSonde)
        #expect(cause(suspect: true) == .sondesSuspectes)
        #expect(cause(perime: true) == .perime)
    }

    /// Priorité : cécité > défaut de sonde > sondes suspectes > flux périmé. Les 16 combinaisons.
    @Test("priorité cécité > défaut de sonde > sondes suspectes > périmé, sur les 16 combinaisons")
    func priorite() {
        for bits in 0..<16 {
            let a = bits & 1 != 0, s = bits & 2 != 0, u = bits & 4 != 0, p = bits & 8 != 0
            let attendu: BandeauFlux.Cause? = a ? .aveugle : (s ? .defautDeSonde : (u ? .sondesSuspectes : (p ? .perime : nil)))
            #expect(cause(aveugle: a, sonde: s, suspect: u, perime: p) == attendu,
                    "aveugle=\(a) sonde=\(s) suspect=\(u) périmé=\(p)")
        }
    }

    @Test("textes du défaut de sonde, un par raison de relance, mot pour mot")
    func texteDefautDeSonde() throws {
        func detail(_ r: RaisonDeRelance?) throws -> String {
            let b = try #require(BandeauFlux.pour(aveugle: false, defautDeSonde: true, sondesSuspectes: false,
                                                  perime: false, ageSeconds: 0, relance: r))
            #expect(b.titre == "Le Mac ne peut plus sonder")
            return b.detail
        }
        #expect(try detail(.prevue)
            == "Connexions réseau de l'app épuisées : elle va se relancer. États non fiables.")
        #expect(try detail(.coupee)
            == "Connexions réseau de l'app épuisées. Relance automatique coupée : relance l'app à la main.")
        #expect(try detail(.enPause)
            == "Connexions réseau de l'app épuisées. Relance en pause (launchd) : relance l'app à la main.")
        #expect(try detail(.tropRecente)
            == "Connexions réseau de l'app épuisées. Déjà relancée il y a moins de 6 h : relance-la à la main.")
        #expect(try detail(.partielle)
            == "Certaines sondes n'ont pas pu s'ouvrir : ces services sont non vérifiables.")
        // Clé absente (ancien moteur) : AUCUNE promesse de relance.
        #expect(try detail(nil) == "Connexions réseau de l'app épuisées. États non fiables.")
    }

    /// Dette 3 : « elle va se relancer » n'est dit QUE sur `prevue`. Toute autre raison (et l'absence de
    /// raison) ne doit pas contenir la promesse.
    @Test("la promesse « elle va se relancer » n'apparaît que sur « prevue »")
    func promesseSeulementSurPrevue() throws {
        for r in [nil] + RaisonDeRelance.allCases.map(Optional.some) {
            let b = try #require(BandeauFlux.pour(aveugle: false, defautDeSonde: true, sondesSuspectes: false,
                                                  perime: false, ageSeconds: 0, relance: r))
            #expect(b.detail.contains("va se relancer") == (r == .prevue), "\(String(describing: r))")
        }
    }

    @Test("une raison de relance ne change rien aux autres causes")
    func relanceIgnoreeAilleurs() throws {
        let a = BandeauFlux.pour(aveugle: true, defautDeSonde: true, sondesSuspectes: true, perime: true,
                                 ageSeconds: 600, relance: .prevue)
        #expect(a?.cause == .aveugle)
        #expect(a?.detail == "Le Mac a perdu le réseau — états des services non fiables.")
        let u = BandeauFlux.pour(aveugle: false, defautDeSonde: false, sondesSuspectes: true, perime: false,
                                 ageSeconds: 0, relance: .coupee)
        #expect(u?.detail == "Presque tout échoue mais le serveur tourne : états non fiables.")
    }

    @Test("les valeurs de la raison de relance, mot pour mot (contrat avec le moteur)")
    func valeursDeLaRaison() {
        #expect(RaisonDeRelance.prevue.rawValue == "prevue")
        #expect(RaisonDeRelance.coupee.rawValue == "coupee")
        #expect(RaisonDeRelance.enPause.rawValue == "en_pause")
        #expect(RaisonDeRelance.tropRecente.rawValue == "trop_recente")
        #expect(RaisonDeRelance.partielle.rawValue == "partielle")
        #expect(RaisonDeRelance.allCases.count == 5)
    }

    @Test("textes des sondes suspectes, mot pour mot")
    func texteSondesSuspectes() throws {
        let b = try #require(BandeauFlux.pour(aveugle: false, defautDeSonde: false, sondesSuspectes: true,
                                              perime: false, ageSeconds: 0))
        #expect(b.titre == "Sondes en cause")
        #expect(b.detail == "Presque tout échoue mais le serveur tourne : états non fiables.")
    }

    /// Les deux bannières d'AVANT gardent leurs PHRASES d'un mot près ; seul le titre du flux périmé change, pour devenir celui
    /// que la capsule de l'Ambient portait déjà (27/11 : la pastille de l'en-tête reprend la capsule, une même chose a le même
    /// visage partout, et le titre n'a plus qu'une source).
    @Test("cécité et péremption gardent leurs phrases d'origine")
    func textesHistoriques() throws {
        let c = try #require(BandeauFlux.pour(aveugle: true, defautDeSonde: false, sondesSuspectes: false,
                                              perime: false, ageSeconds: 0))
        #expect(c.titre == "Surveillance en pause")
        #expect(c.detail == "Le Mac a perdu le réseau — états des services non fiables.")
        let p = try #require(BandeauFlux.pour(aveugle: false, defautDeSonde: false, sondesSuspectes: false,
                                              perime: true, ageSeconds: 600))
        #expect(p.titre == "États des services périmés")
        #expect(p.detail == "Le watchdog n'écrit plus — états figés depuis 10 min.")
    }

    @Test("l'âge se dit en secondes, minutes ou heures")
    func age() {
        #expect(BandeauFlux.ageLabel(30) == "30 s")
        #expect(BandeauFlux.ageLabel(600) == "10 min")
        #expect(BandeauFlux.ageLabel(7200) == "2 h")
    }
}

// MARK: - Le moteur nomme les services en défaut (revue Codex, 04/11/2026)
//
// AVANT : dès que `probe_fault > 0`, le mur passait TOUS les services « en panne » en ambre et coupait
// TOUTES les notifications. Une seule sonde en défaut masquait donc un vrai 503. Désormais le moteur écrit
// `probe_fault_ids` : seuls ces services sont « non vérifiables », le reste garde son verdict.

private let maintenant = Date(timeIntervalSince1970: 1_000_000)

/// plex : dernier verdict VERT (périmé de fait : sa sonde n'a pas pu tourner) ; gitea : vrai 503 ;
/// netdata : vert, sondé normalement.
private let etat = """
{
  "plex":    {"status":"ok",   "consecutive_failures":0, "last_check_ts":999991, "history":[[999991.0,"ok","HTTP 200",12]]},
  "gitea":   {"status":"down", "consecutive_failures":3, "last_check_ts":999991, "history":[[999991.0,"fail","HTTP 503",30]]},
  "netdata": {"status":"ok",   "consecutive_failures":0, "last_check_ts":999991, "history":[[999991.0,"ok","HTTP 200",8]]}
}
"""
private let noms = #""services": {"plex":{"name":"Plex"},"gitea":{"name":"Gitea"},"netdata":{"name":"Netdata"}}"#

private func config(systeme: String) -> Data {
    Data(#"{"system": \#(systeme), \#(noms)}"#.utf8)
}

private func statut(_ items: [ServiceItem], _ nom: String) -> ServiceItem.Status? {
    items.first { $0.name == nom }?.status
}

@Suite("Mur : seuls les services en défaut sont non vérifiables")
struct DefautParServiceTests {

    @Test("probe_fault_ids absent : aucun service marqué (le mur ne devine pas lesquels)")
    func sansIds() {
        let items = ServicesParser.parse(state: Data(etat.utf8), config: config(systeme: #"{"probe_fault": 1}"#),
                                         now: maintenant)
        #expect(statut(items, "Plex") == .ok)
        #expect(statut(items, "Gitea") == .down)
    }

    /// LE TÉMOIN de Codex 1. Avec le remappage global d'avant (`probe_fault > 0` ⇒ tout « en panne » en
    /// ambre), Gitea (vrai 503) sortait ambre ici.
    @Test("un service en défaut est non vérifiable, un VRAI 503 à côté reste rouge")
    func vraiePanneResteRouge() {
        let items = ServicesParser.parse(state: Data(etat.utf8), config: config(systeme: #"{"probe_fault": 1}"#),
                                         now: maintenant, defautDeSondeIds: ["plex"])
        #expect(statut(items, "Gitea") == .down)
        #expect(items.first { $0.name == "Gitea" }?.meta == "HTTP 503")
        #expect(statut(items, "Plex") == .warn)
        #expect(items.first { $0.name == "Plex" }?.meta == "non vérifiable")
        #expect(statut(items, "Netdata") == .ok)
    }

    /// Dette 1 de la revue : « ne laisse pas un vert périmé passer pour une mesure ».
    @Test("un service en défaut dont le dernier état était VERT n'est plus vert, son dernier verdict est gardé")
    func vertPerimeNePasseplus() throws {
        let items = ServicesParser.parse(state: Data(etat.utf8), config: nil, now: maintenant,
                                         defautDeSondeIds: ["plex"])
        let plex = try #require(items.first { $0.name == "plex" })
        #expect(plex.status == .warn)
        #expect(plex.meta == ServiceItem.libelleNonVerifiable)
        #expect(plex.log?.contains("Dernier verdict (non fiable) : 12 ms") == true)
    }

    @Test("un service en défaut dont le dernier état était « en panne » passe aussi non vérifiable")
    func panneEnDefaut() throws {
        let items = ServicesParser.parse(state: Data(etat.utf8), config: nil, now: maintenant,
                                         defautDeSondeIds: ["gitea"])
        let g = try #require(items.first { $0.name == "gitea" })
        #expect(g.status == .warn)
        #expect(g.log?.contains("HTTP 503") == true)
    }

    @Test("un identifiant inconnu du fichier d'état ne marque rien et ne casse rien")
    func idInconnu() {
        let items = ServicesParser.parse(state: Data(etat.utf8), config: nil, now: maintenant,
                                         defautDeSondeIds: ["n-existe-pas"])
        #expect(items.filter { $0.status == .warn }.isEmpty)
    }

    @Test("la lecture du bloc system rend les identifiants et la raison, ignore l'inconnu")
    func lectureDuBloc() {
        let f = ServicesParser.systemFlags(config(systeme: """
        {"probe_fault": 2, "probe_fault_ids": ["plex", 3, "netdata"], "probe_fault_relaunch": "en_pause"}
        """))
        #expect(f.probeFaultIds == ["plex", "netdata"])
        #expect(f.probeFaultRelaunch == .enPause)
        // Valeur qu'un moteur plus récent pourrait écrire : aucune promesse, pas de plantage.
        #expect(ServicesParser.systemFlags(config(systeme: #"{"probe_fault_relaunch": "demain"}"#))
            .probeFaultRelaunch == nil)
        // Clés absentes (fichier d'avant) : vide.
        let vide = ServicesParser.systemFlags(config(systeme: #"{"probe_fault": 1}"#))
        #expect(vide.probeFaultIds.isEmpty)
        #expect(vide.probeFaultRelaunch == nil)
    }

    @Test("le remappage global ne sert plus que pour des sondes SUSPECTES")
    @MainActor
    func remappageGlobalReserve() {
        let entree = [ServiceItem(name: "Gitea", status: .down, meta: "HTTP 503", log: nil)]
        #expect(AppModel.marquerNonVerifiables(entree, sondesSuspectes: false) == entree)
        #expect(AppModel.marquerNonVerifiables(entree, sondesSuspectes: true)[0].status == .warn)
    }
}

@Suite("Mur : du fichier à l'écran avec un défaut de sonde")
@MainActor
struct DefautDeSondeDeBoutEnBoutTests {

    private func lecture(systeme: String, configAge: TimeInterval = 5) -> FeedHealth {
        ServicesFileClient.lire(state: Data(etat.utf8), config: config(systeme: systeme), now: maintenant,
                                stateAge: 5, configAge: configAge)
    }

    /// Le scénario de Codex : UNE sonde en défaut (Plex), un vrai 503 (Gitea). L'écran garde l'incident
    /// et la notification reste permise.
    @Test("une sonde en défaut + un vrai 503 : l'incident reste, la notification reste permise")
    func vrai503NonMasque() {
        let model = AppModel()
        model.adopter(lecture(systeme: #"{"probe_fault": 1, "probe_fault_ids": ["plex"], "probe_fault_relaunch": "partielle"}"#))
        #expect(model.display.services.first { $0.name == "Gitea" }?.status == .down)
        #expect(model.display.services.first { $0.name == "Plex" }?.status == .warn)
        #expect(model.display.incident?.name == "Gitea")
        #expect(model.incidentsNotifiables)
        #expect(model.probeFault)
        #expect(!model.allClear)                       // on ne dit pas « tout va bien » : Plex est invérifiable
        #expect(model.probeFaultRelaunch == .partielle)
    }

    /// Contrôle : des sondes SUSPECTES (presque tout échoue, le serveur tourne) gardent le comportement
    /// global — aucun incident peint, rien notifié.
    @Test("des sondes suspectes : remappage global et notifications coupées, comme avant")
    func suspectesGlobal() {
        let model = AppModel()
        model.adopter(lecture(systeme: #"{"probes_suspect": true}"#))
        #expect(model.display.services.first { $0.name == "Gitea" }?.status == .warn)
        #expect(model.display.incident == nil)
        #expect(!model.incidentsNotifiables)
    }

    @Test("cécité, flux périmé : notifications coupées ; défaut de sonde seul : permises")
    func notificationsPermises() {
        let model = AppModel()
        #expect(model.incidentsNotifiables)
        model.monitorBlind = true;  #expect(!model.incidentsNotifiables); model.monitorBlind = false
        model.feedStale = true;     #expect(!model.incidentsNotifiables); model.feedStale = false
        model.probesSuspect = true; #expect(!model.incidentsNotifiables); model.probesSuspect = false
        model.probeFault = true;    #expect(model.incidentsNotifiables)
    }
}

@Suite("Mur : un drapeau lu dans un fichier mort ne vaut rien")
struct FichierMortTests {

    private func lecture(systeme: String, stateAge: TimeInterval = 5, configAge: TimeInterval?) -> FeedHealth {
        ServicesFileClient.lire(state: Data(etat.utf8), config: config(systeme: systeme), now: maintenant,
                                stateAge: stateAge, configAge: configAge)
    }
    private let tout = #"""
    {"monitor_blind": true, "mac_asleep": true, "probe_fault": 3, "probes_suspect": true,
     "probe_fault_ids": ["plex"], "probe_fault_relaunch": "prevue"}
    """#

    /// Contrôle : un services.json FRAIS est cru, drapeaux compris.
    @Test("services.json frais : les drapeaux sont lus")
    func frais() {
        let f = lecture(systeme: tout, configAge: 30)
        #expect(!f.stale)
        #expect(f.monitorBlind && f.macAsleep && f.probeFault && f.probesSuspect)
        #expect(f.probeFaultRelaunch == .prevue)
        #expect(f.items.first { $0.name == "Plex" }?.status == .warn)
    }

    @Test("services.json périmé : tous les drapeaux sont ignorés et le flux est dit périmé")
    func perime() {
        let f = lecture(systeme: tout, configAge: 300)
        #expect(f.stale)
        #expect(!f.monitorBlind && !f.macAsleep && !f.probeFault && !f.probesSuspect)
        #expect(f.probeFaultRelaunch == nil)
        // Les services ne sont pas marqués d'après un fichier mort : Plex garde son dernier verdict.
        #expect(f.items.first { $0.name == "Plex" }?.status == .ok)
        // L'état que ça produit : « États des services périmés » (le titre de la capsule de l'Ambient, repris par la pastille
        // de l'en-tête le 27/11), pas « le Mac ne peut plus sonder ».
        let b = BandeauFlux.pour(aveugle: f.monitorBlind, defautDeSonde: f.probeFault,
                                 sondesSuspectes: f.probesSuspect, perime: f.stale, ageSeconds: f.ageSeconds,
                                 relance: f.probeFaultRelaunch)
        #expect(b?.cause == .perime)
        #expect(b?.titre == "États des services périmés")
    }

    @Test("la borne est à 120 s : 120 s pile est encore cru, 121 s non")
    func borne() {
        #expect(!lecture(systeme: tout, configAge: 120).stale)
        #expect(lecture(systeme: tout, configAge: 120).probeFault)
        #expect(lecture(systeme: tout, configAge: 121).stale)
        #expect(!lecture(systeme: tout, configAge: 121).probeFault)
    }

    /// Pourquoi l'âge de services.json et non celui de state.json : pendant une cécité le moteur est
    /// VIVANT (il écrit services.json à chaque cycle) mais ne réécrit pas state.json. La bannière doit
    /// rester « surveillance en pause », pas devenir « États des services périmés ».
    @Test("cécité réelle : state.json ancien mais services.json frais → la cécité reste dite")
    func cecitePendantQueStateDort() {
        let f = lecture(systeme: #"{"monitor_blind": true}"#, stateAge: 400, configAge: 10)
        #expect(f.monitorBlind)
        let b = BandeauFlux.pour(aveugle: f.monitorBlind, defautDeSonde: f.probeFault,
                                 sondesSuspectes: f.probesSuspect, perime: f.stale, ageSeconds: f.ageSeconds)
        #expect(b?.cause == .aveugle)
    }

    @Test("state.json périmé seul : flux périmé (comme avant), drapeaux lus")
    func stateSeulPerime() {
        let f = lecture(systeme: #"{"probe_fault": 1}"#, stateAge: 400, configAge: 10)
        #expect(f.stale)
        #expect(f.probeFault)
    }

    @Test("services.json absent : pas de drapeaux, pas de péremption de ce côté")
    func configAbsente() {
        let f = ServicesFileClient.lire(state: Data(etat.utf8), config: nil, now: maintenant,
                                        stateAge: 5, configAge: nil)
        #expect(!f.stale)
        #expect(!f.probeFault && !f.monitorBlind && !f.probesSuspect)
    }

    @Test("l'âge affiché est le plus vieux des deux fichiers")
    func ageLePlusVieux() {
        #expect(lecture(systeme: tout, stateAge: 50, configAge: 600).ageSeconds == 600)
        #expect(lecture(systeme: tout, stateAge: 900, configAge: 10).ageSeconds == 900)
    }
}
