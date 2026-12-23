// ActiviteMoteurTests.swift
//
// L'activité que le moteur tient contre App Nap (enquête du 1/12 : 14 053 gels « CORRELE », sondes URLSession parties en
// retard dans une app bridée) et le résumé des sondes KO de la ligne « CORRELE ». Pur : aucun réseau, aucun fichier.

import Testing
import Foundation
import Yams
@testable import MonitorEngine

private func service(_ id: String) throws -> ServiceConfig {
    try YAMLDecoder().decode(ServiceConfig.self, from: "id: \(id)\ntype: http\nurl: http://127.0.0.1:1/\nmonitored_by: [mac]\n")
}

private let ok = CheckResult(ok: true, statusCode: 200, latencyMs: 12, error: nil, rawStatus: "HTTP 200")
private let delai = CheckResult(ok: false, statusCode: nil, latencyMs: 8000, error: "timeout", rawStatus: "HTTP timeout")

@Suite("Activité du moteur contre App Nap")
struct ActiviteMoteurTests {

    @Test("pas d'App Nap ni de minuteries regroupées, mais le Mac garde le droit de dormir")
    func lesOptionsTiennentLaPrioriteSansEmpecherLeSommeil() {
        let o = ActiviteMoteur.options
        #expect(o.contains(.userInitiatedAllowingIdleSystemSleep))
        #expect(o.contains(.latencyCritical))
        // `userInitiated` (sans « AllowingIdleSystemSleep ») contient l'interdiction de dormir : jamais.
        #expect(!o.contains(.idleSystemSleepDisabled))
        #expect(!o.contains(.idleDisplaySleepDisabled), "le moteur ne garde jamais l'écran allumé")
    }

    @Test("le résumé nomme les sondes KO, triées, avec leur statut brut, et borne la liste")
    func leResumeNommeLesSondesKO() throws {
        let mesures = [(try service("gitea"), delai), (try service("analytics"), delai), (try service("cuisine"), ok)]
        #expect(ActiviteMoteur.resumeKO(mesures) == "KO : analytics (HTTP timeout), gitea (HTTP timeout)")

        let beaucoup = try (0..<11).map { (try service(String(format: "s%02d", $0)), delai) }
        let r = ActiviteMoteur.resumeKO(beaucoup, maximum: 8)
        #expect(r.hasPrefix("KO : s00 (HTTP timeout), s01"))
        #expect(r.hasSuffix("s07 (HTTP timeout) +3"))
    }

    @Test("aucune sonde KO se dit, jamais une liste vide")
    func aucuneSondeKO() throws {
        #expect(ActiviteMoteur.resumeKO([(try service("gitea"), ok)]) == "aucune sonde KO")
    }
}
