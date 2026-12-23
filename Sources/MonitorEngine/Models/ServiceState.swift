// ServiceState.swift
//
// Modèle Codable miroir exact de la dataclass Python `ServiceState`
// (cf. `src/state.py` du moteur historique). Le `state.json` est le contrat
// stable entre le back Python (poll + alerting) et cette UI Swift.
//
// Forward-compat : chaque champ a un fallback `decodeIfPresent ?? default`.
// Si le back Python ajoute un nouveau champ, l'UI Swift l'ignore. S'il en
// retire un, l'UI utilise le default au lieu de planter.

import Foundation

/// État runtime d'un service tel que persisté par le back Python.
public struct ServiceState: Decodable, Identifiable, Hashable, Sendable {

    public enum Status: String, Decodable, Hashable, Sendable {
        case ok
        case downPending = "down_pending"
        case down

        /// Vrai pour "down" confirmé (panne réelle, alerte déjà partie).
        public var isHardDown: Bool { self == .down }

        /// Vrai si en latch (premier échec, pas encore alerté).
        public var isPending: Bool { self == .downPending }
    }

    /// Identifiant logique (clé du dict state.json). Le JSON top-level est un
    /// dict `{id: state}` ; l'id n'est PAS dans le payload du state lui-même,
    /// on l'injecte après decode (cf. StateStore.parse).
    public var id: String = ""

    public let status: Status
    public let consecutiveFailures: Int
    public let lastAlertTs: TimeInterval
    public let lastAlertSource: String
    public let lastCheckTs: TimeInterval
    public let lastRawStatus: String
    public let lastLatencyMs: Int
    public let lastStatusCode: Int?
    public let statusSinceTs: TimeInterval
    public let lastDownTs: TimeInterval
    public let totalDownCount: Int
    public let history: [HistoryEntry]
    public let uptimeBuckets: [UptimeBucket]

    enum CodingKeys: String, CodingKey {
        case status
        case consecutiveFailures = "consecutive_failures"
        case lastAlertTs = "last_alert_ts"
        case lastAlertSource = "last_alert_source"
        case lastCheckTs = "last_check_ts"
        case lastRawStatus = "last_raw_status"
        case lastLatencyMs = "last_latency_ms"
        case lastStatusCode = "last_status_code"
        case statusSinceTs = "status_since_ts"
        case lastDownTs = "last_down_ts"
        case totalDownCount = "total_down_count"
        case history
        case uptimeBuckets = "uptime_buckets"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .ok
        self.consecutiveFailures = try c.decodeIfPresent(Int.self, forKey: .consecutiveFailures) ?? 0
        self.lastAlertTs = try c.decodeIfPresent(TimeInterval.self, forKey: .lastAlertTs) ?? 0
        self.lastAlertSource = try c.decodeIfPresent(String.self, forKey: .lastAlertSource) ?? ""
        self.lastCheckTs = try c.decodeIfPresent(TimeInterval.self, forKey: .lastCheckTs) ?? 0
        self.lastRawStatus = try c.decodeIfPresent(String.self, forKey: .lastRawStatus) ?? ""
        self.lastLatencyMs = try c.decodeIfPresent(Int.self, forKey: .lastLatencyMs) ?? 0
        self.lastStatusCode = try c.decodeIfPresent(Int.self, forKey: .lastStatusCode)
        self.statusSinceTs = try c.decodeIfPresent(TimeInterval.self, forKey: .statusSinceTs) ?? 0
        self.lastDownTs = try c.decodeIfPresent(TimeInterval.self, forKey: .lastDownTs) ?? 0
        self.totalDownCount = try c.decodeIfPresent(Int.self, forKey: .totalDownCount) ?? 0
        self.history = try c.decodeIfPresent([HistoryEntry].self, forKey: .history) ?? []
        self.uptimeBuckets = try c.decodeIfPresent([UptimeBucket].self, forKey: .uptimeBuckets) ?? []
    }
}

// MARK: - HistoryEntry

/// Un point d'historique : `[ts, "ok"/"down", raw_status, latency_ms]` côté Python.
/// JSON hétérogène (tuple) → on décode manuellement via UnkeyedContainer.
public struct HistoryEntry: Decodable, Hashable, Sendable {
    public let timestamp: TimeInterval
    public let isOk: Bool
    public let rawStatus: String
    public let latencyMs: Int

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        self.timestamp = try c.decode(TimeInterval.self)
        let okStr = try c.decode(String.self)
        self.isOk = (okStr == "ok")
        self.rawStatus = try c.decode(String.self)
        self.latencyMs = try c.decode(Int.self)
    }
}

// MARK: - UptimeBucket

/// Un bucket horaire : `[hour_ts, ok_count, total_count]` côté Python.
public struct UptimeBucket: Decodable, Hashable, Sendable {
    public let hourTs: TimeInterval
    public let okCount: Int
    public let totalCount: Int

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        self.hourTs = try c.decode(TimeInterval.self)
        self.okCount = try c.decode(Int.self)
        self.totalCount = try c.decode(Int.self)
    }
}

// MARK: - Calculs dérivés (miroir des méthodes Python ServiceState.*)

extension ServiceState {

    /// % uptime rolling 24h. `nil` si pas assez de data (< 5 checks).
    public var uptimePct24h: Double? {
        let total = uptimeBuckets.reduce(0) { $0 + $1.totalCount }
        guard total >= 5 else { return nil }
        let ok = uptimeBuckets.reduce(0) { $0 + $1.okCount }
        return 100.0 * Double(ok) / Double(total)
    }

    /// Sparkline 24h, un char par heure (index 0 = il y a 23h, index 23 = courant).
    public var sparkline24h: String {
        let now = Date().timeIntervalSince1970
        let currentHour = floor(now / 3600) * 3600
        let bucketByHour = Dictionary(
            uniqueKeysWithValues: uptimeBuckets.map { ($0.hourTs, $0) }
        )
        var chars: [Character] = []
        for i in stride(from: 23, through: 0, by: -1) {
            let hourTs = currentHour - Double(i) * 3600
            guard let b = bucketByHour[hourTs], b.totalCount > 0 else {
                chars.append("·")
                continue
            }
            let pct = Double(b.okCount) / Double(b.totalCount)
            switch pct {
            case 1.0...: chars.append("█")
            case 0.95...: chars.append("▆")
            case 0.80...: chars.append("▃")
            case 0.50...: chars.append("▁")
            default: chars.append("✗")
            }
        }
        return String(chars)
    }

    /// Tendance latence : "↗" (pire), "↘" (mieux), "" (stable / pas assez de data).
    public var latencyTrend: String {
        guard history.count >= 8 else { return "" }
        let recent = history.suffix(5).filter(\.isOk).map(\.latencyMs)
        let older = history.dropLast(5).suffix(5).filter(\.isOk).map(\.latencyMs)
        guard recent.count >= 2, older.count >= 2 else { return "" }
        let recentAvg = Double(recent.reduce(0, +)) / Double(recent.count)
        let olderAvg = Double(older.reduce(0, +)) / Double(older.count)
        guard olderAvg > 0 else { return "" }
        let ratio = recentAvg / olderAvg
        if ratio > 1.2 { return "↗" }
        if ratio < 0.83 { return "↘" }
        return ""
    }
}
