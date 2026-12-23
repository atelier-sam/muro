import XCTest
@testable import AtelierDashboard

final class ServicesParserTests: XCTestCase {
    // now = 1 000 000. Entrées « fraîches » à ~999 991 (âge ~9 s) ; orphan à ts=1 (âge >24h → exclu).
    let state = """
    {
      "comms-backend": {"consecutive_failures": 2, "last_check_ts": 999991, "history": [[999980.0,"ok","HTTP 200",20],[999991.0,"fail","ECONNREFUSED :8787",0]]},
      "atelier": {"consecutive_failures": 0, "last_check_ts": 999991, "history": [[999991.0,"ok","HTTP 200",120]]},
      "slow-svc": {"consecutive_failures": 0, "last_check_ts": 999991, "history": [[999971.0,"ok","HTTP 200",2000],[999981.0,"ok","HTTP 200",2200],[999991.0,"ok","HTTP 200",1800]]},
      "spike-svc": {"consecutive_failures": 0, "last_check_ts": 999991, "history": [[999971.0,"ok","HTTP 200",80],[999981.0,"ok","HTTP 200",90],[999991.0,"ok","HTTP 200",1700]]},
      "orphan-svc": {"consecutive_failures": 0, "last_check_ts": 1, "history": [[1.0,"ok","HTTP 200",50]]}
    }
    """
    let config = #"{"comms-backend":{"name":"comms-backend"},"atelier":{"name":"exemple.fr"}}"#
    let now = Date(timeIntervalSince1970: 1_000_000)

    func testIncidentFirstAndStatuses() {
        let items = ServicesParser.parse(state: Data(state.utf8), config: Data(config.utf8), now: now)
        // orphan-svc (non vérifié depuis ~1970) est EXCLU → 4 services.
        XCTAssertEqual(items.count, 4)
        XCTAssertNil(items.first(where: { $0.name == "orphan-svc" }))
        XCTAssertEqual(items.first?.name, "comms-backend")
        XCTAssertEqual(items.first?.status, .down)
        XCTAssertEqual(items.first(where: { $0.name == "exemple.fr" })?.status, .ok)
        // Lenteur SOUTENUE (3 derniers checks > 1500ms) → warn.
        XCTAssertEqual(items.first(where: { $0.name == "slow-svc" })?.status, .warn)
        // Pic PONCTUEL (un seul check lent) → reste ok (anti faux « 20 à surveiller »).
        XCTAssertEqual(items.first(where: { $0.name == "spike-svc" })?.status, .ok)
    }

    func testStaleEntryBecomesWarn() {
        // last_check_ts vieux de 10 min mais < 24h → « non vérifié », warn (jamais vert).
        let s = #"{"x":{"consecutive_failures":0,"last_check_ts":999400,"history":[[999400.0,"ok","HTTP 200",50]]}}"#
        let items = ServicesParser.parse(state: Data(s.utf8), config: nil, now: Date(timeIntervalSince1970: 1_000_000))
        XCTAssertEqual(items.first?.status, .warn)
    }

    func testWarnPrefixIsAmberWithReasonNotLatency() {
        // Un check OK pour le moteur (aucune alerte Telegram) mais qui a quelque
        // chose à dire : convention rawStatus "warn: …" (cf MonitorEngine/HealthFile).
        // Le widget doit afficher la RAISON, pas « 40 ms ↑ » qui n'apprend rien.
        let s = """
        {"atelier-ops-deploy": {"status":"ok","consecutive_failures":0,"last_check_ts":999991,
          "history": [[999991.0,"ok","warn: Nouvelle version en attente · le cron déploie sous 5 min",40]]}}
        """
        let items = ServicesParser.parse(state: Data(s.utf8), config: nil, now: now)
        XCTAssertEqual(items.first?.status, .warn)
        // Ligne glanceable : la tête de phrase seulement (lineLimit(1) sur 5").
        XCTAssertEqual(items.first?.meta, "Nouvelle version en attente")
        // Le détail chiffré reste accessible dans la vue dépliée.
        XCTAssertEqual(items.first?.log, "Nouvelle version en attente · le cron déploie sous 5 min")
    }

    func testGreenProbeStaysGreen() {
        // Même sonde, statut nominal : vert, et la latence reprend sa place.
        let s = """
        {"atelier-ops-runner": {"status":"ok","consecutive_failures":0,"last_check_ts":999991,
          "history": [[999991.0,"ok","Runner CI à l'écoute",40]]}}
        """
        let items = ServicesParser.parse(state: Data(s.utf8), config: nil, now: now)
        XCTAssertEqual(items.first?.status, .ok)
        XCTAssertEqual(items.first?.meta, "40 ms")
    }

    func testNameFallsBackToId() {
        let items = ServicesParser.parse(state: Data(state.utf8), config: nil, now: now)
        XCTAssertNotNil(items.first(where: { $0.name == "comms-backend" }))
    }
}

extension ServiceItem.Status: Equatable {}
