import XCTest
import MonitorEngine
@testable import AtelierDashboard

final class LangueDuProduitTests: XCTestCase {
    func testUnProduitQuiNeProposeQueLeFrancaisResteEnFrancais() {
        XCTAssertEqual(LangueEnService.choisir([.francais], preferee: .anglais), .francais)
        XCTAssertEqual(LangueEnService.choisir([], preferee: .anglais), .francais)
    }

    func testUnProduitBilingueSuitLeMac() {
        XCTAssertEqual(LangueEnService.choisir([.francais, .anglais], preferee: .anglais), .anglais)
        XCTAssertEqual(LangueEnService.choisir([.francais, .anglais], preferee: .francais), .francais)
    }

    func testLaTableAnglaiseEstDansLeBundle() throws {
        let table = try XCTUnwrap(LangueEnService.table(.anglais))
        XCTAssertEqual(table["Plus tard"], "Later")
        XCTAssertNil(LangueEnService.table(.francais))
    }
}

final class EvenementsAlertesTests: XCTestCase {
    func testUnProduitSansModuleDeCookiesNeProposePasSonEvenement() {
        XCTAssertFalse(EvenementsAlertes.proposes(declares: []).contains(.cookieSync))
        XCTAssertEqual(EvenementsAlertes.proposes(declares: []).count, TelegramEvent.allCases.count - 1)
        XCTAssertEqual(EvenementsAlertes.proposes(declares: [.cookieSync]), TelegramEvent.allCases)
    }
}

@MainActor final class MisesAJourTests: XCTestCase {
    func testLaPhraseDitPourquoiIlNYAPasDeRecherche() {
        XCTAssertTrue(MisesAJour.phrase(disponible: false, derniere: Date()).contains("construite à la main"))
        XCTAssertTrue(MisesAJour.phrase(disponible: true, derniere: nil).contains("Aucune recherche"))
        XCTAssertTrue(MisesAJour.phrase(disponible: true, derniere: Date()).hasPrefix("Dernière recherche"))
    }

    /// L'app de l'atelier s'installe à la main : ni carte, ni commande.
    func testLAppDeLAtelierNAPasDeMisesAJour() { XCTAssertNil(MisesAJour.service) }
}
