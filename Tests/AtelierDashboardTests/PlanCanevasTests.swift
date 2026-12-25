import XCTest
@testable import AtelierDashboard

/// Le canevas et la grille pour chaque forme d'écran (BRIEF « écrans de toutes formes », 23/12).
final class PlanCanevasTests: XCTestCase {

    private func plan(_ l: CGFloat, _ h: CGFloat) -> PlanCanevas { .pour(CGSize(width: l, height: h)) }

    /// 16:9 : EXACTEMENT le mur d'avant, à toutes les définitions, et pour les écrans à 1 % près (1366 × 768).
    func testLaReferenceNeBougePas() {
        for (l, h) in [(960, 540), (1280, 720), (1920, 1080), (3840, 2160), (1366, 768)] as [(CGFloat, CGFloat)] {
            XCTAssertEqual(plan(l, h), .reference, "\(l) × \(h)")
        }
        XCTAssertEqual(PlanCanevas.reference.canevas, CGSize(width: 960, height: 540))
        XCTAssertEqual(PlanCanevas.reference.grille, .mur)
        XCTAssertNotEqual(plan(1920, 1000), .reference)
    }

    func testLesFormesAttendues() {
        let attendues: [(CGFloat, CGFloat, Int, Int)] = [
            (2560, 1080, 6, 2), (3440, 1440, 6, 2), (1920, 480, 11, 2), (1280, 800, 5, 2), (1024, 768, 5, 3),
            (1000, 1000, 5, 4), (480, 854, 3, 4), (1080, 1920, 3, 4),
        ]
        for (l, h, colonnes, lignes) in attendues {
            let p = plan(l, h)
            XCTAssertEqual([p.grille.colonnes, p.grille.lignes], [colonnes, lignes], "\(l) × \(h)")
        }
    }

    /// Aucune bande : le canevas agrandi couvre l'écran dans les DEUX sens. Et la grille remplit la zone de contenu.
    func testLeCanevasRemplitLEcran() {
        for (l, h) in [(2560, 1080), (1920, 480), (1280, 800), (1024, 768), (480, 854), (700, 701), (5000, 300), (300, 5000)] as [(CGFloat, CGFloat)] {
            let p = plan(l, h), e = p.echelle(dans: CGSize(width: l, height: h))
            XCTAssertEqual(p.canevas.width * e, l, accuracy: 0.01)
            XCTAssertEqual(p.canevas.height * e, h, accuracy: 0.01)
            XCTAssertEqual(p.grille.zone.width, p.canevas.width - 48, accuracy: 0.001)
            XCTAssertEqual(p.grille.zone.height, p.canevas.height - 176, accuracy: 0.001)
            let tout = p.grille.taille(colonnes: p.grille.colonnes, lignes: p.grille.lignes)
            XCTAssertEqual(tout.width, p.grille.zone.width, accuracy: 0.001)
            XCTAssertEqual(tout.height, p.grille.zone.height, accuracy: 0.001)
        }
    }

    func testLesBornes() {
        XCTAssertEqual(plan(9000, 300).grille.colonnes, 12)
        XCTAssertEqual(plan(1850, 1000).grille.colonnes, 5)
        XCTAssertEqual(plan(300, 9000).grille.lignes, 6)
        XCTAssertEqual(plan(900, 1000).grille.lignes, 2)
    }

    /// Une zone pas encore mesurée, nulle ou infinie : la référence, jamais un canevas infini ni un arrêt.
    func testTailleAbsurde() {
        let absurdes: [CGSize] = [.zero, CGSize(width: 0, height: 500), CGSize(width: 500, height: 0), CGSize(width: -4, height: 9),
                                  CGSize(width: CGFloat.infinity, height: 100), CGSize(width: CGFloat.nan, height: 100)]
        for t in absurdes { XCTAssertEqual(PlanCanevas.pour(t), .reference, "\(t)") }
        XCTAssertEqual(PlanCanevas.pour(CGSize(width: 1e12, height: 1)).grille.colonnes, 12)
    }

    /// Un contenu plein écran : centré à 1 200 au plus, réduit en entier quand il ne tient pas.
    func testContenuPlein() {
        XCTAssertEqual(plan(1920, 480).contenu(minimum: 960).taille, CGSize(width: 1200, height: 540))
        let etroit = plan(480, 854)
        let c = etroit.contenu(minimum: 960)
        XCTAssertEqual(c.taille.width * c.reduction, etroit.canevas.width, accuracy: 0.01)
        XCTAssertEqual(c.taille.height * c.reduction, etroit.canevas.height, accuracy: 0.01)
    }

    /// Le double panneau (23/12) : à partir de 1240 points de large, la page 16:9 à gauche, les cartes à droite.
    func testLeDoublePanneau() {
        XCTAssertFalse(plan(1920, 1080).doublePanneau)
        XCTAssertFalse(plan(1024, 768).doublePanneau)
        XCTAssertFalse(plan(1230, 540).doublePanneau)
        for large in [plan(2560, 1080), plan(1920, 480), plan(1240, 540)] {
            XCTAssertTrue(large.doublePanneau)
            XCTAssertEqual(large.panneauGauche, CGRect(x: 0, y: 0, width: 960, height: 540))
            XCTAssertEqual(large.panneauDroit.minX, 984)
            XCTAssertEqual(large.panneauDroit.maxX, large.canevas.width - 24, accuracy: 0.01)
            XCTAssertEqual(large.panneauDroit.height, 492)
            XCTAssertEqual(large.grillePanneau.lignes, 2)
            XCTAssertGreaterThanOrEqual(large.grillePanneau.colonnes, 1)
        }
    }
}
