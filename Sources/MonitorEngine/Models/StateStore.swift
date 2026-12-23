// StateStore.swift
//
// @Observable wrapper qui poll DEUX fichiers JSON :
//   - <dossier d'état>/state.json    : runtime (status, checks, latency)
//   - <dossier d'état>/services.json : config statique (nom, type, critical)
// Le dossier d'état est celui du PRODUIT (`IdentiteProduit.dossierEtat`, P4) : le produit privé garde le dossier historique du moteur.
//
// Publie une vue jointe `services: [Service]` triée par criticité puis status.
// Re-parse uniquement si le mtime de l'un des deux fichiers a changé →
// polling 1s reste quasi-gratuit (~5 KB total à parser quand il y a du delta).

import Foundation
import Observation

@MainActor
@Observable
public final class StateStore {

    /// Services joints (meta + state), triés. Source unique pour l'UI.
    public private(set) var services: [Service] = []

    /// Bloc system du back Python (poll, stable cycles, age config, etc.).
    public private(set) var systemInfo: SystemInfo?

    /// Dernière erreur (non-bloquante : l'UI continue d'afficher la copie
    /// précédente et montre l'erreur en footer).
    public private(set) var lastError: String?

    /// Timestamp de la dernière lecture réussie.
    public private(set) var lastUpdateTs: Date?

    /// Horloge interne ticquée à chaque cycle du timer (même sans changement de
    /// fichier). Les vues lisent `now` pour faire VIEILLIR la fraîcheur des
    /// services : sans ça, si le back meurt, `services` ne change plus et SwiftUI
    /// ne recalculerait jamais la péremption → faux vert figé.
    public private(set) var now: Date = Date()

    /// Ce que la pastille de la barre des menus affiche. Recalculée à chaque tick, republiée SEULEMENT
    /// quand elle change : le label ne lit qu'elle, jamais `now` (cf `PastilleMenu`).
    public private(set) var pastille: PastilleMenu = .vide

    private var lastStateMtime: Date?
    private var lastMetaMtime: Date?

    /// Dernier dict meta parsé. Persisté entre reloads pour ne pas re-parser
    /// quand seul state.json change (cas typique).
    private var metaById: [String: ServiceMeta] = [:]

    private let stateURL: URL
    private let metaURL: URL
    private var timer: Timer?

    public init(
        stateURL: URL = StateStore.defaultStateURL,
        metaURL: URL = StateStore.defaultMetaURL
    ) {
        self.stateURL = stateURL
        self.metaURL = metaURL
    }

    nonisolated public static var defaultStateURL: URL {
        IdentiteProduit.courante.dossierEtat.appending(path: "state.json")
    }

    nonisolated public static var defaultMetaURL: URL {
        IdentiteProduit.courante.dossierEtat.appending(path: "services.json")
    }

    public func start(interval: TimeInterval = 1.0) {
        stop()
        reload()
        majPastille()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.now = Date()   // tick → fait vieillir la fraîcheur même si rien ne change
                self?.reload()
                self?.majPastille()
            }
        }
    }

    /// Lu ici, hors d'un `body` : ces lectures n'abonnent aucune vue à `now`.
    private func majPastille() {
        let p = PastilleMenu.calculer(services: services, surveillanceFigee: monitorStale, now: now)
        if p != pastille { pastille = p }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Demande un poll immédiat au back Python via fichier sentinel.
    /// Le watcher Python check ce fichier toutes les 0.5s.
    @discardableResult
    public func requestRefresh() -> Bool {
        let url = IdentiteProduit.courante.dossierEtat.appending(path: "refresh.request")
        do {
            try Data().write(to: url)
            return true
        } catch {
            return false
        }
    }

    /// Timestamp de la dernière panne TOUS services confondus (pour footer).
    public var globalLastDownTs: TimeInterval? {
        let ts = services.compactMap { $0.state?.lastDownTs }.filter { $0 > 0 }
        return ts.max()
    }

    /// Âge (s) depuis le dernier écrit de state.json — proxy « le back tourne ? ».
    /// nil tant qu'on n'a jamais réussi à lire le fichier.
    public var feedAgeSeconds: TimeInterval? {
        guard let m = lastStateMtime else { return nil }
        return now.timeIntervalSince(m)
    }

    /// Vrai si state.json est figé depuis bien plus que l'intervalle de poll →
    /// le back est probablement mort/bloqué (surveillance figée, donc on ne sait
    /// plus rien). Suspendu quand le Mac dort : la pause de poll est alors
    /// légitime, pas une panne du moniteur.
    public var monitorStale: Bool {
        if systemInfo?.macAsleep == true { return false }
        guard let age = feedAgeSeconds else { return false }
        let poll = TimeInterval(systemInfo?.pollIntervalSeconds ?? 30)
        return age > max(90, poll * 3)
    }

    /// Génère un rapport texte pour le clipboard (debug / partage rapide).
    public var debugReport: String {
        var lines: [String] = []
        lines.append("== Watchdog rapport — \(Date().formatted()) ==")
        if let sys = systemInfo {
            lines.append("System : \(sys.summaryLine)")
        }
        if monitorStale, let age = feedAgeSeconds {
            lines.append("⚠️ SURVEILLANCE FIGÉE — state.json pas écrit depuis \(Int(age))s (back mort ?)")
        }
        lines.append("")
        for svc in services {
            // Emoji = VÉRITÉ couleur (croise status + fraîcheur), pas displayStatus
            // seul : un service jamais sondé / périmé sort en ⚪️, jamais en 🟢.
            let statusEmoji: String
            switch svc.severity(now: now) {
            case .nominal: statusEmoji = "🟢"
            case .warning: statusEmoji = "🟠"
            case .critical: statusEmoji = "🔴"
            case .unknown: statusEmoji = "⚪️"
            }
            let freshTag: String
            switch svc.freshness(now: now) {
            case .fresh: freshTag = ""
            case .neverProbed: freshTag = " [JAMAIS SONDÉ]"
            case .stale(let age): freshTag = " [PÉRIMÉ \(age)s]"
            }
            let critTag = svc.meta.critical ? " [CRIT]" : ""
            let raw = svc.state?.lastRawStatus ?? "—"
            let lat = svc.state?.lastLatencyMs ?? 0
            let fails = svc.state?.consecutiveFailures ?? 0
            let total = svc.state?.totalDownCount ?? 0
            lines.append("\(statusEmoji) \(svc.meta.name)\(critTag)\(freshTag)")
            lines.append("    \(svc.meta.targetLabel)")
            lines.append("    \(raw)  ·  \(lat)ms  ·  fails=\(fails)  ·  ×\(total) pannes")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Reload

    private func reload() {
        let stateChanged = checkStateChanged()
        let metaChanged = checkMetaChanged()

        // Aucune des deux sources n'a bougé : skip.
        guard stateChanged || metaChanged else { return }

        do {
            if metaChanged {
                try reloadMeta()
            }
            if stateChanged {
                try reloadStateAndJoin()
            } else if metaChanged {
                // Meta a changé mais pas state : re-join avec le state courant
                // (qu'on doit re-lire car on ne garde pas la copie brute).
                try reloadStateAndJoin()
            }
            lastUpdateTs = Date()
            lastError = nil
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            lastError = "Fichier absent — back Python pas encore démarré ?"
        } catch {
            lastError = "Erreur lecture : \(error.localizedDescription)"
        }
    }

    private func checkStateChanged() -> Bool {
        guard let mtime = try? mtimeOf(stateURL) else { return false }
        if mtime != lastStateMtime {
            lastStateMtime = mtime
            return true
        }
        return false
    }

    private func checkMetaChanged() -> Bool {
        guard let mtime = try? mtimeOf(metaURL) else { return false }
        if mtime != lastMetaMtime {
            lastMetaMtime = mtime
            return true
        }
        return false
    }

    private func mtimeOf(_ url: URL) throws -> Date? {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return attrs[.modificationDate] as? Date
    }

    private func reloadMeta() throws {
        let data = try Data(contentsOf: metaURL)
        let payload = try JSONDecoder().decode(ServicesMetaPayload.self, from: data)
        // Réinjecte l'id depuis la clé du dict.
        metaById = payload.services.reduce(into: [:]) { acc, pair in
            var m = pair.value
            m.id = pair.key
            acc[pair.key] = m
        }
        systemInfo = payload.system
    }

    private func reloadStateAndJoin() throws {
        let data = try Data(contentsOf: stateURL)
        let stateDict = try JSONDecoder().decode([String: ServiceState].self, from: data)

        // Pour chaque meta connue, on join avec son state (ou nil si jamais polled).
        // Les services présents dans state.json mais ABSENTS de services.json sont
        // ignorés (config a peut-être été nettoyée mais runtime pas encore).
        var joined: [Service] = []
        for (id, meta) in metaById {
            var stateCopy = stateDict[id]
            if stateCopy != nil {
                stateCopy!.id = id
            }
            joined.append(Service(id: id, meta: meta, state: stateCopy))
        }
        services = joined.sorted(by: Self.sortOrder)
    }

    /// Ordre d'affichage : critiques en panne d'abord, puis non-critiques en
    /// panne, puis tous les OK alphabétiques. Critiques OK passent en premier
    /// au sein des OK.
    ///
    /// NB : le tri ne tourne qu'au reparse (changement de mtime), pas à chaque
    /// tick. C'est volontaire : si le feed est figé, TOUS les services vieillissent
    /// au même rythme → ils basculent « inconnu » ensemble (même rang) → aucun
    /// ré-ordonnancement utile ; et si le feed est vivant, le reparse re-trie à
    /// chaque écriture. Re-trier chaque seconde risquerait au contraire un
    /// scintillement (sort non-stable sur des rangs égaux). Les badges/compteurs,
    /// eux, disent la vérité en continu via `now`.
    private static func sortOrder(_ a: Service, _ b: Service) -> Bool {
        // 1. Severity (critical > warning > nominal). Plus sévère = avant.
        let severityRank: (Service.Severity) -> Int = {
            switch $0 {
            case .critical: return 0
            case .warning: return 1
            case .unknown: return 2   // « on ne sait pas » : à surfacer au-dessus des OK
            case .nominal: return 3
            }
        }
        let sa = severityRank(a.statusSeverity)
        let sb = severityRank(b.statusSeverity)
        if sa != sb { return sa < sb }

        // 2. Au sein du même severity, critical d'abord (utile dans .nominal).
        if a.meta.critical != b.meta.critical {
            return a.meta.critical && !b.meta.critical
        }

        // 3. Alphabétique sur le nom humain.
        return a.meta.name.localizedCaseInsensitiveCompare(b.meta.name) == .orderedAscending
    }
}
