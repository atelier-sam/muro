import XCTest
@testable import AtelierDashboard

/// Le clic sur l'icône du Dock (retour du 30/11 : « Quand je clique sur l'application, le Mac ne le reconnaît pas »).
final class ClicDockTests: XCTestCase {

    /// Le cas vécu : le mur est ouvert sur le petit écran, le clic doit montrer quelque chose là où il regarde.
    func testMurOuvertLeClicOuvreLesReglages() {
        XCTAssertEqual(ClicDock.geste(murVisible: true, murReduit: false, banc: false), .ouvrirReglages)
    }

    func testMurFermeLeClicLeRouvre() {
        XCTAssertEqual(ClicDock.geste(murVisible: false, murReduit: false, banc: false), .rouvrirMur)
    }

    /// Réduit dans le Dock : on le ramène, jamais un second mur ni les Réglages par-dessus un mur caché.
    func testMurReduitLeClicLeRamene() {
        XCTAssertEqual(ClicDock.geste(murVisible: false, murReduit: true, banc: false), .ramenerMur)
    }

    /// Un banc n'ouvre rien de lui-même (mêmes gardes que `GardeBancTests`).
    func testUnBancLaisseAppKitFaire() {
        XCTAssertEqual(ClicDock.geste(murVisible: true, murReduit: false, banc: true), .parDefaut)
        XCTAssertEqual(ClicDock.geste(murVisible: false, murReduit: false, banc: true), .parDefaut)
    }
}
