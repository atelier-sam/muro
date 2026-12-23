import XCTest
@testable import AtelierDashboard

final class AnneauQuotaTests: XCTestCase {
    private typealias Plan = AnneauQuotaPlan

    func testDureesEtClasses() {
        let cas: [(String, Double, ClasseFenetre)] = [
            ("5 h", 5, .court), ("5h", 5, .court), ("1 heure", 1, .court),
            ("24 h", 24, .court), ("jour", 24, .court), ("25 HEURES", 25, .longue),
            ("7 j", 168, .longue), ("semaine", 168, .longue), ("1sem", 168, .longue),
            ("10 jours", 240, .longue), ("11 j", 264, .mois), ("2 semaines", 336, .mois),
            ("mois", 720, .mois), ("30 j", 720, .mois), ("2mois", 1440, .mois)
        ]
        for (nom, heures, classe) in cas {
            XCTAssertEqual(Plan.duree(de: nom), heures * 3600, nom)
            XCTAssertEqual(Plan(fenetres: [.init(nom: nom, pct: 1)]).pistes.first?.classe, classe, nom)
        }
        XCTAssertNil(Plan.duree(de: "abc"))
        XCTAssertNil(Plan.duree(de: "5 h 7 j"))
    }

    func testTriAvantLimiteEtMaximumGlobal() {
        let plan = Plan(fenetres: [
            .init(nom: "abc", pct: 96), .init(nom: "7 j", pct: 30),
            .init(nom: "1 h", pct: nil), .init(nom: "5 h", pct: 20), .init(nom: "mois", pct: 40)
        ])
        XCTAssertEqual(plan.pistes.map(\.rang), [0, 1, 2])
        XCTAssertEqual(plan.pistes.map(\.classe), [.court, .longue, .mois])
        XCTAssertEqual(plan.pistes.map(\.fraction), [0.2, 0.3, 0.4])
        XCTAssertEqual(plan.centre, "96")
        XCTAssertTrue(plan.alerte)
        XCTAssertTrue(plan.descriptionFenetres.contains("abc 96 %"))
    }

    func testSansReleve() {
        for fenetres: [FenetreQuota] in [[], [.init(nom: "jour", pct: nil)]] {
            let plan = Plan(fenetres: fenetres)
            XCTAssertTrue(plan.pistes.isEmpty)
            XCTAssertEqual(plan.centre, "–")
            XCTAssertFalse(plan.alerte)
            XCTAssertEqual(plan.descriptionFenetres, "sans relevé")
        }
    }

    func testBornesEtVisibilite() {
        let plan = Plan(fenetres: [
            .init(nom: "abc", pct: 140), .init(nom: "12 h", pct: 0), .init(nom: "5h", pct: 0.5)
        ])
        XCTAssertEqual(plan.pistes.map(\.fraction), [0.02, 0, 1])
        XCTAssertEqual(plan.pistes.last?.classe, .autre)
        XCTAssertEqual(plan.centre, "100")
    }

    func testSeuilAvantArrondi() {
        let plan = Plan(fenetres: [.init(nom: "jour", pct: 89.9)])
        XCTAssertEqual(plan.centre, "90")
        XCTAssertFalse(plan.alerte)
        XCTAssertTrue(Plan(fenetres: [.init(nom: "jour", pct: 90)]).alerte)
    }

    func testRayons() {
        XCTAssertEqual(Plan.trait(taille: 32), 4)
        XCTAssertEqual(Plan.trait(taille: 52), 5.2)
        let rayons = (0...2).map { Plan.rayon(rang: $0, taille: 52) }
        XCTAssertGreaterThan(rayons[0], rayons[1])
        XCTAssertGreaterThan(rayons[1], rayons[2])
        XCTAssertGreaterThan(rayons[2], 0)
    }
}
