import SwiftUI
import XCTest
@testable import AtelierDashboard

/// L'heure qui roule : quelles colonnes bougent, dans quel ordre, et qu'un changement pendant un autre ne perd rien.
final class ChiffresRubanTests: XCTestCase {

    private func bouge(_ de: String, _ vers: String) -> [(chiffre: String, delai: Double)] {
        let avant = PlanRuban(de), apres = avant.vers(vers)
        return apres.colonnes.filter { c in avant.colonnes.contains { $0.id == c.id && $0.rang != c.rang } }.map { ($0.texte, $0.delai) }
    }

    func testSeulLeChiffreQuiChangeBouge() {
        XCTAssertEqual(bouge("12:31", "12:37").map(\.chiffre), ["7"])
        XCTAssertEqual(bouge("14:32", "14:32").count, 0)
        // Le deux-points n'est jamais une colonne qui roule.
        XCTAssertEqual(PlanRuban("14:32").colonnes.map(\.texte), ["1", "4", ":", "3", "2"])
        XCTAssertTrue(PlanRuban("14:32").colonnes[2].ruban.isEmpty)
    }

    func testLaRetenuePartDeLaDroite() {
        let b = bouge("14:59", "15:00")
        XCTAssertEqual(b.map(\.chiffre), ["5", "0", "0"])
        XCTAssertEqual(b.map(\.delai), [0.10, 0.05, 0])
    }

    func testLAncienEtLeNouveauSeSuiventSurLeRuban() throws {
        let c = try XCTUnwrap(PlanRuban("09:09").vers("09:10").colonnes.last)
        XCTAssertEqual(c.rang, 1)
        XCTAssertEqual(c.ruban, [0: "9", 1: "0"])
    }

    func testUneColonneDePlusSOuvreAGaucheDesHeures() {
        let avant = PlanRuban("9:59"), apres = avant.vers("10:00")
        let neuves = apres.colonnes.filter { c in !avant.colonnes.contains { $0.id == c.id } }
        XCTAssertEqual(neuves.map(\.id), [.chiffre(groupe: 0, rang: 1)])
        XCTAssertEqual(apres.colonnes.first?.id, neuves.first?.id)
        XCTAssertEqual(bouge("9:59", "10:00").map(\.chiffre), ["0", "0", "0"])
        XCTAssertEqual(apres.vers("9:59").colonnes.map(\.id), avant.colonnes.map(\.id))
    }

    func testUneTemperatureGardeSonDegre() {
        XCTAssertEqual(PlanRuban("-1°").vers("0°").colonnes.map(\.id), [.chiffre(groupe: 0, rang: 0), .signes(apres: 1)])
        XCTAssertEqual(bouge("9°", "8°").map(\.chiffre), ["8"])
    }

    func testDesChangementsRapprochesNePerdentAucunChiffre() throws {
        var plan = PlanRuban("0")
        for n in 1...40 { plan = plan.vers("\(n % 10)") }
        let c = try XCTUnwrap(plan.colonnes.first)
        XCTAssertEqual(c.rang, 40)
        XCTAssertEqual(c.ruban[40], "0")
        XCTAssertEqual(c.ruban.count, PlanRuban.memoire, "le ruban ne grandit pas sans fin")
    }

    func testLOuvertureCompteDepuisZeroDeGaucheADroite() {
        let depart = PlanRuban(depuisZero: "10:24"), lance = depart.lance()
        XCTAssertEqual(depart.colonnes.filter { !$0.ruban.isEmpty }.map { $0.ruban[$0.rang] }, ["0", "0", "0", "0"])
        let chiffres = lance.colonnes.filter { !$0.ruban.isEmpty }
        XCTAssertEqual(chiffres.map { $0.ruban[$0.rang] }, ["1", "0", "2", "4"])
        XCTAssertEqual(chiffres.map(\.rang), [1, 10, 2, 4], "un zéro fait un tour entier")
        for (k, c) in chiffres.enumerated() { XCTAssertEqual(c.delai, Double(k) * 0.06, accuracy: 1e-9) }
    }

    /// Au repos, le ruban a la place d'un `Text` aux chiffres alignés : la mise en page autour ne bouge pas.
    @MainActor func testAuReposLeRubanALaPlaceDuTexte() {
        Fonts.register()
        for corps in [CGFloat(15), 48, 96] {
            let texte = NSHostingView(rootView: Text(verbatim: "14:32").font(Typo.serif(corps)).monospacedDigit().fixedSize()).fittingSize
            let ruban = NSHostingView(rootView: ChiffresRuban("14:32", police: Typo.serif(corps))).fittingSize
            XCTAssertEqual(ruban.height, texte.height, accuracy: 1)
            XCTAssertEqual(ruban.width, texte.width, accuracy: max(2.5, corps * 0.05))
        }
    }

    func testLesTaillesDUneTuileSArretentAuMinimum() {
        XCTAssertEqual(ChiffresRubanAjustes.echelles(0.6), [1, 0.85, 0.72, 0.6])
        XCTAssertEqual(ChiffresRubanAjustes.echelles(0.3).last, 0.3)
    }
}
