// ServiceFreshnessTests.swift
//
// Honnêteté de l'affichage (F7/F8) : la VÉRITÉ couleur d'un service croise son
// status AVEC la fraîcheur de son dernier check. Un check jamais fait ou périmé
// ne doit JAMAIS peindre un faux vert — c'était le bug « tout va bien pendant
// une panne ». Et un échec doit révéler SA NATURE (timeout = surcharge probable,
// ≠ injoignable) plutôt qu'un « déconnecté » indifférencié.

import Testing
import Foundation
@testable import MonitorEngine

private func meta(_ id: String, critical: Bool = false) -> ServiceMeta {
    let json = """
    {"name":"\(id)","type":"http","critical":\(critical),"url":"https://\(id)","monitored_by":[]}
    """
    var m = try! JSONDecoder().decode(ServiceMeta.self, from: Data(json.utf8))
    m.id = id
    return m
}

private func state(status: String, lastCheckTs: TimeInterval, raw: String = "",
                   statusCode: Int? = nil) -> ServiceState {
    let codeField = statusCode.map { ",\"last_status_code\":\($0)" } ?? ""
    let json = """
    {"status":"\(status)","last_check_ts":\(lastCheckTs),"last_raw_status":"\(raw)"\(codeField)}
    """
    return try! JSONDecoder().decode(ServiceState.self, from: Data(json.utf8))
}

/// Base temporelle arbitraire mais loin de l'epoch (évite les faux « périmés »).
private let T0: TimeInterval = 1_000_000
private func at(_ offset: TimeInterval) -> Date { Date(timeIntervalSince1970: T0 + offset) }

// MARK: - F7 : jamais sondé / périmé ≠ vert

@Test func neverProbedIsUnknownNotGreen() {
    // state == nil → jamais sondé.
    let svc = Service(id: "x", meta: meta("x"), state: nil)
    #expect(svc.freshness(now: at(0)) == .neverProbed)
    #expect(svc.severity(now: at(0)) == .unknown)   // surtout PAS .nominal

    // state présent mais last_check_ts == 0 → jamais réellement sondé non plus.
    let svc2 = Service(id: "y", meta: meta("y"), state: state(status: "ok", lastCheckTs: 0))
    #expect(svc2.freshness(now: at(0)) == .neverProbed)
    #expect(svc2.severity(now: at(0)) == .unknown)
}

@Test func freshOkIsNominal() {
    let svc = Service(id: "x", meta: meta("x"), state: state(status: "ok", lastCheckTs: T0))
    #expect(svc.freshness(now: at(10)) == .fresh)       // 10s < seuil
    #expect(svc.severity(now: at(10)) == .nominal)
}

@Test func staleOkBecomesUnknownNeverFalseGreen() {
    // Dernier état connu "ok" mais check trop vieux → on ne PEUT plus l'affirmer.
    let svc = Service(id: "x", meta: meta("x"), state: state(status: "ok", lastCheckTs: T0))
    let age = Service.staleThreshold + 60
    #expect(svc.freshness(now: at(age)) == .stale(ageSeconds: Int(age)))
    #expect(svc.severity(now: at(age)) == .unknown)     // le faux vert qu'on bannit
}

@Test func staleDownKeepsAlarmFailLoud() {
    // Une alerte connue NE doit pas disparaître au profit d'« inconnu » : on la
    // garde (fail-loud) même si le check est périmé.
    let crit = Service(id: "c", meta: meta("c", critical: true),
                       state: state(status: "down", lastCheckTs: T0))
    let nonCrit = Service(id: "n", meta: meta("n", critical: false),
                          state: state(status: "down", lastCheckTs: T0))
    let age = Service.staleThreshold + 60
    #expect(crit.severity(now: at(age)) == .critical)
    #expect(nonCrit.severity(now: at(age)) == .warning)
}

@Test func freshCriticalDownIsCritical() {
    let svc = Service(id: "c", meta: meta("c", critical: true),
                      state: state(status: "down", lastCheckTs: T0))
    #expect(svc.severity(now: at(5)) == .critical)
}

@Test func neverProbedDownStaysAlarmFailLoud() {
    // [3] : un état persisté en panne mais jamais re-sondé (last_check_ts==0,
    // ex. state.json externe / Python) NE doit PAS être masqué en « inconnu ».
    let crit = Service(id: "c", meta: meta("c", critical: true),
                       state: state(status: "down", lastCheckTs: 0))
    let nonCrit = Service(id: "n", meta: meta("n", critical: false),
                          state: state(status: "down", lastCheckTs: 0))
    #expect(crit.freshness(now: at(0)) == .neverProbed)
    #expect(crit.severity(now: at(0)) == .critical)     // alarme conservée
    #expect(nonCrit.severity(now: at(0)) == .warning)
}

@Test func downPendingFreshIsWarning() {
    let svc = Service(id: "x", meta: meta("x"),
                      state: state(status: "down_pending", lastCheckTs: T0))
    #expect(svc.severity(now: at(10)) == .warning)
}

@Test func negativeAgeClockSkewTreatedAsFresh() {
    // Décalage d'horloge (now < last_check_ts) → âge négatif : on reste « fresh »,
    // jamais un faux « périmé ». at(-100) = now AVANT le dernier check.
    let svc = Service(id: "x", meta: meta("x"), state: state(status: "ok", lastCheckTs: T0))
    #expect(svc.freshness(now: at(-100)) == .fresh)
    #expect(svc.severity(now: at(-100)) == .nominal)
}

// MARK: - F8 : nature de l'échec (timeout = surcharge ≠ injoignable)

@Test func timeoutFailureIsFlaggedAsOverload() {
    let svc = Service(id: "x", meta: meta("x"),
                      state: state(status: "down", lastCheckTs: T0, raw: "HTTP timeout"))
    #expect(svc.failureKind == .timeout)
    #expect(svc.failureHint == "lent — surchargé ?")
}

@Test func unreachableFailureIsDistinctFromTimeout() {
    let svc = Service(id: "x", meta: meta("x"),
                      state: state(status: "down", lastCheckTs: T0, raw: "HTTP 000 (unreachable)"))
    #expect(svc.failureKind == .unreachable)
    #expect(svc.failureHint == "injoignable")
}

@Test func tcpTimeoutIsUnreachableNotOverload() {
    // [2] : un timeout TCP brut = pas de SYN-ACK = injoignable, PAS « lent ».
    let svc = Service(id: "x", meta: meta("x"),
                      state: state(status: "down", lastCheckTs: T0, raw: "TCP timeout"))
    #expect(svc.failureKind == .unreachable)
    #expect(svc.failureHint == "injoignable")
}

@Test func tcpRefusedIsUnreachable() {
    // [7] : connexion refusée = cible clairement injoignable.
    let svc = Service(id: "x", meta: meta("x"),
                      state: state(status: "down", lastCheckTs: T0, raw: "TCP refused"))
    #expect(svc.failureKind == .unreachable)
    #expect(svc.failureHint == "injoignable")
}

@Test func dockerStoppedIsUnreachable() {
    // [6] : conteneur arrêté = injoignable.
    let svc = Service(id: "x", meta: meta("x", critical: false),
                      state: state(status: "down", lastCheckTs: T0, raw: "docker exited"))
    #expect(svc.failureKind == .unreachable)
    #expect(svc.failureHint == "injoignable")
}

@Test func dockerSSHErrorHasNoHint() {
    // « SSH error » = le MONITEUR n'a pas pu vérifier → nature inconnue, pas de
    // hint trompeur (le raw l'explique déjà).
    let svc = Service(id: "x", meta: meta("x"),
                      state: state(status: "down", lastCheckTs: T0, raw: "docker SSH error"))
    #expect(svc.failureKind == .other)
    #expect(svc.failureHint == nil)
}

@Test func httpServerErrorCodeIsHttpErrorNotUnreachable() {
    // Un code HTTP reçu (502) = la cible RÉPOND → erreur applicative, pas réseau.
    // Pas de hint « injoignable » trompeur (le code brut est déjà parlant).
    let svc = Service(id: "x", meta: meta("x"),
                      state: state(status: "down", lastCheckTs: T0, raw: "HTTP 502", statusCode: 502))
    #expect(svc.failureKind == .httpError)
    #expect(svc.failureHint == nil)
}

@Test func okServiceHasNoFailureKind() {
    let svc = Service(id: "x", meta: meta("x"),
                      state: state(status: "ok", lastCheckTs: T0, raw: "HTTP 200"))
    #expect(svc.failureKind == nil)
    #expect(svc.failureHint == nil)
}

// MARK: - T2 : plancher de cooldown local (survit à l'indispo distante)

@Test func localFloorEnforcesCooldownWhenRemoteEmpty() {
    // Simule readRemoteState vide (SSH du serveur KO) : state.lastAlertTs == 0.
    // Sans plancher, inCooldown serait false → re-spam. Avec le plancher, on
    // retient le dernier envoi local et la cooldown tient.
    var s = ServiceRuntimeState()      // lastAlertTs = 0 (remote vide)
    let localFloorTs = T0              // on a alerté localement à T0
    if localFloorTs > s.lastAlertTs { s.lastAlertTs = localFloorTs }

    let soon = Date(timeIntervalSince1970: T0 + 60)    // 60s après → dans le cooldown
    #expect(inCooldown(state: s, cooldownSeconds: 300, now: soon) == true)

    let later = Date(timeIntervalSince1970: T0 + 600)  // 600s après → cooldown expiré
    #expect(inCooldown(state: s, cooldownSeconds: 300, now: later) == false)
}

@Test func localFloorNeverWeakensRemoteCooldown() {
    // Le plancher ne fait qu'AUGMENTER lastAlertTs : un remote plus récent
    // l'emporte, le plancher ne peut jamais autoriser un envoi supplémentaire.
    var s = ServiceRuntimeState()
    s.lastAlertTs = T0 + 100           // remote a alerté plus récemment
    let localFloorTs = T0              // plancher plus vieux
    if localFloorTs > s.lastAlertTs { s.lastAlertTs = localFloorTs }
    #expect(s.lastAlertTs == T0 + 100) // inchangé : le remote (plus récent) gagne
}
