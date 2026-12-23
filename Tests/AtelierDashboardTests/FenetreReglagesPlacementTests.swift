import XCTest
import AppKit
@testable import AtelierDashboard

/// Les Réglages s'ouvrent sur l'écran du pointeur (retour du 30/11 : « Et c'est où, réglage ? Je ne vois toujours rien. » :
/// la fenêtre s'ouvrait sur le petit écran du mur). Écrans d'un poste réel en points AppKit (origine en bas à gauche) :
/// le DELL principal 3440 × 1440 en (0, 0), le Wokyis 1280 × 720 dessous.
final class FenetreReglagesPlacementTests: XCTestCase {
    let dell = (cadre: NSRect(x: 0, y: 0, width: 3440, height: 1440), visible: NSRect(x: 0, y: 0, width: 3440, height: 1415))
    let wokyis = (cadre: NSRect(x: 585, y: -720, width: 1280, height: 720), visible: NSRect(x: 585, y: -720, width: 1280, height: 720))
    let surLeMur = NSRect(x: 675, y: -690, width: 1100, height: 650)

    /// Le cas vécu : fenêtre sur le mur, pointeur sur le grand écran → elle vient au centre du grand écran.
    func testFenetreSurLeMurPointeurSurLeGrandEcranElleVient() {
        let cadre = FenetreReglages.cadreSousLePointeur(cadre: surLeMur, ecrans: [dell, wokyis], pointeur: NSPoint(x: 3000, y: 10))
        XCTAssertEqual(cadre, NSRect(x: 1170, y: 383, width: 1100, height: 650))
    }

    /// Déjà sur l'écran du pointeur : on ne la bouge pas (la personne l'a peut-être placée lui-même).
    func testDejaSurLecranDuPointeurOnNeLaBougePas() {
        let ici = NSRect(x: 100, y: 200, width: 1100, height: 650)
        XCTAssertNil(FenetreReglages.cadreSousLePointeur(cadre: ici, ecrans: [dell, wokyis], pointeur: NSPoint(x: 3000, y: 10)))
    }

    /// Pointeur sur le mur (on y touche) : elle va sur le mur, là où il est.
    func testPointeurSurLeMurElleVaSurLeMur() {
        let ici = NSRect(x: 100, y: 200, width: 1100, height: 650)
        let cadre = FenetreReglages.cadreSousLePointeur(cadre: ici, ecrans: [dell, wokyis], pointeur: NSPoint(x: 900, y: -100))
        XCTAssertEqual(cadre, NSRect(x: 675, y: -685, width: 1100, height: 650))
    }

    /// Écran plus petit que la fenêtre : réduite à sa zone visible, jamais à cheval sur deux écrans.
    func testEcranPlusPetitQueLaFenetre() {
        let petit = (cadre: NSRect(x: 4000, y: 0, width: 800, height: 600), visible: NSRect(x: 4000, y: 0, width: 800, height: 575))
        let cadre = FenetreReglages.cadreSousLePointeur(cadre: surLeMur, ecrans: [dell, petit], pointeur: NSPoint(x: 4100, y: 10))
        XCTAssertEqual(cadre, NSRect(x: 4000, y: 0, width: 800, height: 575))
    }

    func testPointeurHorsDeTousLesEcrans() {
        XCTAssertNil(FenetreReglages.cadreSousLePointeur(cadre: surLeMur, ecrans: [dell], pointeur: NSPoint(x: -50, y: -50)))
    }
}
