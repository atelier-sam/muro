import XCTest
@testable import AtelierDashboard

// Le modèle de widget est pur → testable hors SwiftUI (cf docs/DESIGN.md).
final class WidgetModelTests: XCTestCase {

    func testFormeSpans() {
        // Contrat public des six formes (BRIEF 2026-11-09, D5), en cases de la grille 5 × 2.
        let attendu: [Forme: (Int, Int)] = [.small: (1, 1), .medium: (2, 1), .wide: (3, 1),
                                            .tall: (2, 2), .large: (3, 2), .full: (5, 2), .colonne: (1, 2)]
        XCTAssertEqual(Set(attendu.keys), Set(Forme.allCases), "une forme sans empreinte attendue : compléter la table")
        for (forme, (colonnes, lignes)) in attendu {
            XCTAssertEqual(forme.cases.colonnes, colonnes, "\(forme)")
            XCTAssertEqual(forme.cases.lignes, lignes, "\(forme)")
            XCTAssertEqual(forme.aire, colonnes * lignes, "\(forme)")
        }
    }

    func testFormesSontCodablesParLeurNom() throws {
        // Le nom est le contrat : un plugin les écrira dans son manifeste (P4).
        for forme in Forme.allCases {
            let json = try JSONEncoder().encode(forme)
            XCTAssertEqual(String(data: json, encoding: .utf8), "\"\(forme.rawValue)\"")
            XCTAssertEqual(try JSONDecoder().decode(Forme.self, from: json), forme)
        }
        XCTAssertEqual(Forme.allCases.map(\.rawValue), ["small", "medium", "wide", "tall", "large", "full", "colonne"])
    }

    func testThemeSwitchesOnHour() {
        XCTAssertEqual(Theme.current(hour: 10), .day)
        XCTAssertEqual(Theme.current(hour: 23), .night)
        XCTAssertEqual(Theme.current(hour: 3), .night)
    }
}

extension Theme: Equatable {}
