import XCTest
import AppKit
@testable import AtelierDashboard

// La porte des fenêtres (`Design/Fenetres.swift`, phase D) : la décision d'animer le cadre est PURE, et une fenêtre pas encore
// visible reçoit son cadre d'un coup. Rien n'est affiché : la fenêtre du test n'est jamais montrée.

@MainActor
final class FenetresTests: XCTestCase {

    func testOnNeFaitGlisserQueCeQuOnVoitEtJamaisSousReduire() {
        XCTAssertTrue(Fenetres.animerLeCadre(visible: true, reduit: false))
        XCTAssertFalse(Fenetres.animerLeCadre(visible: true, reduit: true), "« Réduire les animations » : le cadre se pose d'un coup")
        XCTAssertFalse(Fenetres.animerLeCadre(visible: false, reduit: false), "pas visible : rien à voir bouger")
        XCTAssertFalse(Fenetres.animerLeCadre(visible: false, reduit: true))
    }

    func testUneFenetrePasEncoreVisibleRecoitSonCadreImmediatement() {
        let fenetre = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless],
                               backing: .buffered, defer: true)
        fenetre.isReleasedWhenClosed = false
        defer { fenetre.close() }
        XCTAssertFalse(fenetre.isVisible)
        let cadre = NSRect(x: 40, y: 50, width: 640, height: 360)
        Fenetres.poser(fenetre, cadre: cadre, reduit: false)
        XCTAssertEqual(fenetre.frame, cadre, "non visible : posé d'un coup, sans attendre une animation")
    }
}
