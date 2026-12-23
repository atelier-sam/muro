import XCTest
@testable import AtelierDashboard

/// Les paroles ne se réveillent qu'aux débuts de ligne, plus un battement lent (23/11 : sous un calendrier
/// `.animation`, le mur repassait à chaque image de l'écran, ≈ 143 fois par seconde).
final class PlanParolesTests: XCTestCase {
    private func paroles(_ debuts: [Double]) -> Lyrics {
        Lyrics(lines: debuts.enumerated().map { i, s in
            LyricLine(id: i, start: s, end: s + 1, words: [LyricWord(text: "l\(i)", start: s, end: s + 1)])
        }, wordLevel: false, trackID: "t")
    }

    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    func testUnReveilJusteApresChaqueDebutDeLigneAVenir() {
        let dates = PlanParoles.reveils(paroles([1, 5, 9.5]), position: 4, maintenant: t0)
        let decalages = dates.map { $0.timeIntervalSince(t0) }
        XCTAssertFalse(decalages.contains { abs($0 - (1 - 4 + PlanParoles.marge)) < 1e-9 }, "une ligne passée ne réveille rien")
        XCTAssertTrue(decalages.contains { abs($0 - (1 + PlanParoles.marge)) < 1e-9 })
        XCTAssertTrue(decalages.contains { abs($0 - (5.5 + PlanParoles.marge)) < 1e-9 })
    }

    func testLeReveilVoitDejaLaNouvelleLigne() {
        let p = paroles([1, 5])
        let dates = PlanParoles.reveils(p, position: 0, maintenant: t0)
        let premier = dates[0].timeIntervalSince(t0)
        XCTAssertEqual(p.index(at: 0 + premier), 0, "réveillé avant le début, la ligne d'avant resterait affichée")
    }

    func testPeuDeReveilsParMinute() {
        // Une ligne toutes les 3 s pendant une minute : 20 lignes + 30 battements, jamais une image par trame.
        let p = paroles(stride(from: 0.5, to: 60, by: 3).map { $0 })
        let dates = PlanParoles.reveils(p, position: 0, maintenant: t0)
        XCTAssertLessThanOrEqual(dates.count, 20 + Int(PlanParoles.horizon / PlanParoles.relecture))
        XCTAssertEqual(dates, dates.sorted(), "TimelineView(.explicit) attend des dates croissantes")
    }

    func testJamaisUnCalendrierVide() {
        // Fin du morceau ou paroles vides : le battement reste, un saut en arrière recalera les paroles.
        XCTAssertFalse(PlanParoles.reveils(paroles([]), position: 0, maintenant: t0).isEmpty)
        XCTAssertFalse(PlanParoles.reveils(paroles([1]), position: 500, maintenant: t0).isEmpty)
    }

    func testDesLignesDansLeDesordreSontToutesPrises() {
        let dates = PlanParoles.reveils(paroles([9, 2]), position: 0, maintenant: t0)
        let decalages = Set(dates.map { ($0.timeIntervalSince(t0) * 1000).rounded() })
        XCTAssertTrue(decalages.contains(((2 + PlanParoles.marge) * 1000).rounded()))
        XCTAssertTrue(decalages.contains(((9 + PlanParoles.marge) * 1000).rounded()))
    }
}
