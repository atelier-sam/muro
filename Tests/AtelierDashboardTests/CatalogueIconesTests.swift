import XCTest
import AppKit
@testable import AtelierDashboard

// La liste fermée des pictogrammes : un nom que le système ne connaît pas dessinerait un trou sur le mur.
final class CatalogueIconesTests: XCTestCase {

    func testChaqueSymboleExisteSurCeSysteme() {
        for nom in CatalogueIcones.symboles {
            XCTAssertNotNil(NSImage(systemSymbolName: nom, accessibilityDescription: nil), "« \(nom) » n'est pas un symbole SF")
        }
    }

    func testPasDeDoublonEtAssezDeChoix() {
        XCTAssertEqual(Set(CatalogueIcones.symboles).count, CatalogueIcones.symboles.count)
        XCTAssertGreaterThanOrEqual(CatalogueIcones.symboles.count, 24)
    }

    func testLesIconesDesRaccourcisParDefautSontProposees() {
        // « link » est l'icône d'une adresse neuve (`SaisieAdresse`) : elle doit figurer dans le choix.
        XCTAssertTrue(CatalogueIcones.estProposee("link"))
        XCTAssertFalse(CatalogueIcones.estProposee("nom.invente"))
    }
}
