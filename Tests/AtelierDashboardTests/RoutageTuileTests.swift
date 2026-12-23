import XCTest
@testable import AtelierDashboard

// Toucher la tuile musique mène à la page plein cadre, jamais à la carte « Lecture » (retour du 28/11 : « ça ouvre le widget de
// lecture en cours sur le Mac, pas le widget de la musique Spotify, qui est beaucoup plus détaillé »).
final class RoutageTuileTests: XCTestCase {

    func testLaMusiqueMeneASaPagePleinCadre() {
        XCTAssertEqual(RoutageTuile.destination(.spotify), .page(.ambient))
    }

    func testLesAutresTuilesGardentLeurCarte() {
        for kind in WidgetKind.allCases where kind != .spotify {
            XCTAssertEqual(RoutageTuile.destination(kind), .carte, "\(kind) : sa carte, comme avant")
        }
    }

    /// La page visée existe toujours dans le carrousel : une destination absente ne glisserait nulle part.
    func testLaPagePleinCadreExisteToujours() {
        XCTAssertNotNil(DashPage(rawValue: "ambient"))
    }
}
