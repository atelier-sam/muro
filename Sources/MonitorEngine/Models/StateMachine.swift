// StateMachine.swift
//
// Port direct de src/state.py côté Swift. Implémente :
//   - ServiceRuntimeState : version mutable de ServiceState (lecture + écriture)
//   - RuntimeStore        : dict d'états indexés par service id, sérialisable JSON
//   - decideTransition()  : pure function, miroir de decide_transition() Python
//   - inCooldown()        : pure function, miroir de in_cooldown() Python
//   - saveLocalAtomic()   : write tmp + rename atomic
//
// Compatibilité : le format JSON écrit doit être 100% identique à celui de
// Python pour qu'un swap back-Python ↔ back-Swift soit indolore. Les clés
// JSON (snake_case) sont préservées.

import Foundation

// MARK: - ServiceRuntimeState (mutable, Codable)

/// Version mutable d'un état service. Sérialisable JSON avec les MÊMES clés
/// que ServiceState (côté lecture). On encode/decode via CodingKeys snake_case.
public struct ServiceRuntimeState: Codable, Equatable, Sendable {
    var status: String = "ok"  // "ok" | "down_pending" | "down"
    var consecutiveFailures: Int = 0
    /// OK consécutifs pendant un "down" — débounce la recovery (anti-spam flap) :
    /// on ne déclare "revenu" qu'après N OK d'affilée, pas sur un bref OK.
    var consecutiveSuccesses: Int = 0
    var lastAlertTs: TimeInterval = 0
    var lastAlertSource: String = ""
    /// Alerte « down » à ENVOYER mais pas encore livrée (échec réseau au moment du down).
    /// Ré-essayée chaque cycle tant que le service est down → l'alerte n'est jamais perdue.
    var pendingDownAlert: Bool = false
    /// L'utilisateur a été PRÉVENU que ce service est tombé (alerte down envoyée pour cet épisode, seule ou dans un message
    /// groupé ou consolidé) et pas encore qu'il est revenu. Le « revenu » ne part QUE si ce drapeau est vrai, puis
    /// le remet à faux : un épisode, au plus une alerte et un revenu (cf `PlanAlertes`).
    ///
    /// POURQUOI un drapeau persisté : le « revenu » partait à chaque transition down→ok, alors que l'alerte down de
    /// l'épisode avait pu être sautée (cooldown d'une heure). Le 29/11, un site surveillé : UNE alerte à 01:36, puis
    /// six « revenu » (01:50, 02:30, 02:38, 02:47, 02:53, 03:09). Écrit dans l'état local comme le reste : un redémarrage
    /// de l'app ne perd ni n'invente un « revenu ».
    var downAlertSent: Bool = false
    var lastCheckTs: TimeInterval = 0
    var lastRawStatus: String = ""
    var lastLatencyMs: Int = 0
    var lastStatusCode: Int? = nil
    var statusSinceTs: TimeInterval = 0
    var lastDownTs: TimeInterval = 0
    var totalDownCount: Int = 0
    var history: [HistoryRow] = []          // [(ts, "ok"/"down", raw, latency)]
    var uptimeBuckets: [BucketRow] = []     // [(hourTs, okCount, totalCount)]

    enum CodingKeys: String, CodingKey {
        case status
        case consecutiveFailures = "consecutive_failures"
        case consecutiveSuccesses = "consecutive_successes"
        case lastAlertTs = "last_alert_ts"
        case lastAlertSource = "last_alert_source"
        case pendingDownAlert = "pending_down_alert"
        case downAlertSent = "down_alert_sent"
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

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.status = try c.decodeIfPresent(String.self, forKey: .status) ?? "ok"
        self.consecutiveFailures = try c.decodeIfPresent(Int.self, forKey: .consecutiveFailures) ?? 0
        self.consecutiveSuccesses = try c.decodeIfPresent(Int.self, forKey: .consecutiveSuccesses) ?? 0
        self.lastAlertTs = try c.decodeIfPresent(TimeInterval.self, forKey: .lastAlertTs) ?? 0
        self.lastAlertSource = try c.decodeIfPresent(String.self, forKey: .lastAlertSource) ?? ""
        self.pendingDownAlert = try c.decodeIfPresent(Bool.self, forKey: .pendingDownAlert) ?? false
        self.lastCheckTs = try c.decodeIfPresent(TimeInterval.self, forKey: .lastCheckTs) ?? 0
        self.lastRawStatus = try c.decodeIfPresent(String.self, forKey: .lastRawStatus) ?? ""
        self.lastLatencyMs = try c.decodeIfPresent(Int.self, forKey: .lastLatencyMs) ?? 0
        self.lastStatusCode = try c.decodeIfPresent(Int.self, forKey: .lastStatusCode)
        self.statusSinceTs = try c.decodeIfPresent(TimeInterval.self, forKey: .statusSinceTs) ?? 0
        self.lastDownTs = try c.decodeIfPresent(TimeInterval.self, forKey: .lastDownTs) ?? 0
        self.totalDownCount = try c.decodeIfPresent(Int.self, forKey: .totalDownCount) ?? 0
        self.history = try c.decodeIfPresent([HistoryRow].self, forKey: .history) ?? []
        self.uptimeBuckets = try c.decodeIfPresent([BucketRow].self, forKey: .uptimeBuckets) ?? []
        // Un état écrit AVANT le drapeau (mise à jour de l'app pendant une panne) : on le déduit au lieu de le
        // mettre à faux, sinon le « revenu » d'une alerte déjà envoyée se perdrait. `lastAlertTs` local n'est
        // posé qu'à l'envoi d'une alerte down, `lastDownTs` à la confirmation de l'épisode : l'alerte de CET
        // épisode est partie ssi la première date est au moins la seconde.
        self.downAlertSent = try c.decodeIfPresent(Bool.self, forKey: .downAlertSent)
            ?? (status == "down" && lastAlertTs > 0 && lastAlertTs >= lastDownTs)
    }

    // MARK: Mutations (miroir des methods Python ServiceState.*)

    mutating func pushHistory(ts: TimeInterval, ok: Bool, rawStatus: String, latencyMs: Int) {
        history.append(HistoryRow(timestamp: ts, isOk: ok, rawStatus: rawStatus, latencyMs: latencyMs))
        if history.count > 10 {
            history.removeFirst(history.count - 10)
        }
    }

    mutating func recordUptime(ts: TimeInterval, ok: Bool) {
        let hourTs = floor(ts / 3600) * 3600
        let cutoff = ts - 86400
        uptimeBuckets.removeAll { $0.hourTs < cutoff }
        if var last = uptimeBuckets.last, last.hourTs == hourTs {
            last.totalCount += 1
            if ok { last.okCount += 1 }
            uptimeBuckets[uptimeBuckets.count - 1] = last
        } else {
            uptimeBuckets.append(BucketRow(hourTs: hourTs, okCount: ok ? 1 : 0, totalCount: 1))
        }
    }
}

// MARK: - HistoryRow / BucketRow — Codable hétérogène

/// `[ts, "ok"/"down", raw_status, latency_ms]` côté JSON.
struct HistoryRow: Codable, Equatable {
    let timestamp: TimeInterval
    let isOk: Bool
    let rawStatus: String
    let latencyMs: Int

    init(timestamp: TimeInterval, isOk: Bool, rawStatus: String, latencyMs: Int) {
        self.timestamp = timestamp
        self.isOk = isOk
        self.rawStatus = rawStatus
        self.latencyMs = latencyMs
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        self.timestamp = try c.decode(TimeInterval.self)
        let s = try c.decode(String.self)
        self.isOk = (s == "ok")
        self.rawStatus = try c.decode(String.self)
        self.latencyMs = try c.decode(Int.self)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(timestamp)
        try c.encode(isOk ? "ok" : "down")
        try c.encode(rawStatus)
        try c.encode(latencyMs)
    }
}

/// `[hour_ts, ok_count, total_count]` côté JSON.
struct BucketRow: Codable, Equatable {
    let hourTs: TimeInterval
    var okCount: Int
    var totalCount: Int

    init(hourTs: TimeInterval, okCount: Int, totalCount: Int) {
        self.hourTs = hourTs
        self.okCount = okCount
        self.totalCount = totalCount
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        self.hourTs = try c.decode(TimeInterval.self)
        self.okCount = try c.decode(Int.self)
        self.totalCount = try c.decode(Int.self)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(hourTs)
        try c.encode(okCount)
        try c.encode(totalCount)
    }
}

// MARK: - RuntimeStore (collection d'états)

/// Dict {service_id: ServiceRuntimeState} sérialisable JSON.
/// C'est la version Swift de StateStore Python.
public struct RuntimeStore: Codable, Sendable {
    var states: [String: ServiceRuntimeState] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        // Top-level = dict (pas wrapper). On lit comme [String: ServiceRuntimeState].
        // Un état illisible ne coûte que SON service, qui repart à neuf : avant, une seule valeur du mauvais type vidait
        // l'état de tous, donc les pannes en cours et les « revenu » dus.
        let c = try decoder.singleValueContainer()
        self.states = try c.decode([String: EtatLisible].self).compactMapValues(\.etat)
    }

    private struct EtatLisible: Decodable {
        let etat: ServiceRuntimeState?
        init(from decoder: Decoder) throws { etat = try? ServiceRuntimeState(from: decoder) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(states)
    }

    mutating func get(_ id: String) -> ServiceRuntimeState {
        if let s = states[id] { return s }
        let new = ServiceRuntimeState()
        states[id] = new
        return new
    }

    mutating func set(_ id: String, _ state: ServiceRuntimeState) {
        states[id] = state
    }
}

// MARK: - Transitions (pure functions)

/// Décide la nouvelle status + si on doit déclencher alert/recovery.
/// Miroir EXACT de `decide_transition()` Python. Pure : pas d'effet de bord.
func decideTransition(
    state: ServiceRuntimeState,
    checkOk: Bool,
    flapThreshold: Int,
    recoveryThreshold: Int = 1
) -> (newStatus: String, alertDown: Bool, alertRecovery: Bool) {
    var newStatus = state.status
    var alertDown = false
    var alertRecovery = false

    if checkOk {
        if state.status == "down" {
            // Débounce de la recovery (anti-spam flap) : on ne déclare "revenu"
            // qu'après `recoveryThreshold` OK CONSÉCUTIFS. Un bref OK pendant un
            // flap NE recovery PAS → le service reste "down" (1 seul down déjà
            // alerté, silence pendant le flap, 1 seul recovery au vrai retour).
            // Défaut 1 = comportement historique (tests) ; la prod passe ≥2.
            if state.consecutiveSuccesses + 1 >= recoveryThreshold {
                newStatus = "ok"
                alertRecovery = true
            }
            // sinon : reste "down", l'OK est compté (consecutiveSuccesses) par applyResult
        } else if state.status == "down_pending" {
            newStatus = "ok"  // faux positif, rétract
        }
    } else {
        if state.status == "ok" {
            newStatus = "down_pending"
        } else if state.status == "down_pending" {
            if state.consecutiveFailures + 1 >= flapThreshold {
                newStatus = "down"
                alertDown = true
            }
        }
    }

    return (newStatus, alertDown, alertRecovery)
}

/// État d'un service après UNE mesure, et ce qu'elle a déclenché. Pure : le Backend (`applyResult`) et le banc
/// qui rejoue le journal du 29/11 passent par la même fonction, pour que le banc ne puisse pas mesurer une autre
/// machine que celle qui tourne. N'envoie rien, ne touche à aucun drapeau d'alerte (cf `PlanAlertes`).
func appliquerMesure(
    _ etat: ServiceRuntimeState,
    ok: Bool,
    rawStatus: String,
    latencyMs: Int,
    statusCode: Int?,
    flapThreshold: Int,
    recoveryThreshold: Int,
    maintenant: TimeInterval
) -> (etat: ServiceRuntimeState, alertDown: Bool, alertRecovery: Bool) {
    var state = etat
    if ok {
        state.consecutiveFailures = 0
    } else {
        state.consecutiveSuccesses = 0   // un échec casse la série d'OK (débounce recovery)
    }

    let (newStatus, alertDown, alertRecovery) = decideTransition(
        state: state, checkOk: ok, flapThreshold: flapThreshold, recoveryThreshold: recoveryThreshold
    )

    if !ok {
        state.consecutiveFailures += 1
    } else {
        state.consecutiveSuccesses += 1
    }
    if newStatus != state.status {
        state.statusSinceTs = maintenant
    }
    state.status = newStatus
    state.lastCheckTs = maintenant
    state.lastRawStatus = rawStatus
    state.lastLatencyMs = latencyMs
    state.lastStatusCode = statusCode
    state.pushHistory(ts: maintenant, ok: ok, rawStatus: rawStatus, latencyMs: latencyMs)
    state.recordUptime(ts: maintenant, ok: ok)

    if alertDown {
        state.lastDownTs = maintenant
        state.totalDownCount += 1
    }
    return (state, alertDown, alertRecovery)
}

/// True si une alerte a été envoyée < cooldownSeconds.
func inCooldown(state: ServiceRuntimeState, cooldownSeconds: TimeInterval, now: Date = Date()) -> Bool {
    guard state.lastAlertTs > 0 else { return false }
    return (now.timeIntervalSince1970 - state.lastAlertTs) < cooldownSeconds
}

// MARK: - Persistance atomic

enum StatePersistence {

    /// Path du state.json — partagé avec le Python.
    static var stateURL: URL {
        IdentiteProduit.courante.dossierEtat.appending(path: "state.json")
    }

    /// Charge le state.json. Fichier absent → store vide.
    /// `depuis` : par défaut celui du produit (`stateURL`) ; une épreuve peut nommer le fichier qu'elle lit.
    static func loadLocal(depuis stateURL: URL = Self.stateURL) throws -> RuntimeStore {
        guard FileManager.default.fileExists(atPath: stateURL.path) else {
            return RuntimeStore()
        }
        let data = try Data(contentsOf: stateURL)
        if data.isEmpty { return RuntimeStore() }
        do {
            return try JSONDecoder().decode(RuntimeStore.self, from: data)
        } catch {
            // state.json corrompu → on repart vierge (mimic Python).
            return RuntimeStore()
        }
    }

    /// Écrit en atomic : tmp + rename. Encoded avec keys snake_case sortées
    /// pour cohérence avec output Python.
    static func saveLocal(_ store: RuntimeStore, to url: URL = stateURL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(store)

        let tmpURL = url.deletingLastPathComponent()
            .appending(path: "state.\(Int(Date().timeIntervalSince1970 * 1000)).tmp")
        try data.write(to: tmpURL, options: .atomic)

        // Replace atomic. Sur macOS, FileManager.replaceItemAt() est l'API correcte.
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmpURL)
    }
}
