import XCTest
@testable import AtelierDashboard

// La carte « … » des raccourcis : pure. Comment un libellé se plie sans jamais couper un mot, et la carte
// paginée sans défilement. (La rangée de l'en-tête a ses propres tests : `RangeeRaccourcisPlanTests`.)
final class RaccourcisCartePlanTests: XCTestCase {

    // MARK: Plier un libellé

    /// 10 pt par caractère : un plan de test sans police.
    private let mesure: (String) -> CGFloat = { CGFloat($0.count) * 10 }

    func testUnLibelleCourtTientSurUneLigne() {
        let r = LibelleRaccourcis.ajuster("Notes", largeur: 100, lignesMax: 2, mesure: mesure)
        XCTAssertEqual(r, .init(lignes: ["Notes"], abrege: false, motTropLarge: false))
    }

    func testUnLibelleLongSePlieAuxMotsEntiers() {
        let r = LibelleRaccourcis.ajuster("Calendrier de l'atelier", largeur: 120, lignesMax: 2, mesure: mesure)
        XCTAssertEqual(r.lignes, ["Calendrier", "de l'atelier"])
        XCTAssertFalse(r.abrege)
    }

    func testUnLibelleTropLongPerdDesMotsEntiersEtFinitParDesPointsDeSuspension() {
        let r = LibelleRaccourcis.ajuster("Réglages de la station de réparation", largeur: 150, lignesMax: 2, mesure: mesure)
        XCTAssertEqual(r.lignes, ["Réglages de la", "station de…"])
        XCTAssertTrue(r.abrege)
    }

    func testUnMotPlusLargeQueLaLigneResteEntierEtLeDit() {
        let r = LibelleRaccourcis.ajuster("Anticonstitutionnellement", largeur: 150, lignesMax: 2, mesure: mesure)
        XCTAssertEqual(r.lignes, ["Anticonstitutionnellement"], "le plan ne coupe jamais un mot")
        XCTAssertTrue(r.motTropLarge, "SwiftUI le tronquera au milieu, sans le réduire")
    }

    func testUnLibelleVideOuUneLigneNulleDonneRien() {
        XCTAssertEqual(LibelleRaccourcis.ajuster("   ", largeur: 100, lignesMax: 2, mesure: mesure).lignes, [])
        XCTAssertEqual(LibelleRaccourcis.ajuster("Notes", largeur: 100, lignesMax: 0, mesure: mesure).lignes, [])
    }

    /// Propriété : quelle que soit la largeur, chaque ligne rendue (hors « … » final) est faite de MOTS ENTIERS
    /// du libellé, dans l'ordre, sans en inventer.
    func testAucunMotNEstJamaisCoupe() {
        let libelles = ["Calendrier de l'atelier", "Réglages de la station de réparation", "a b c d e f g h i j",
                        "Anticonstitutionnellement parlant", "Un très long libellé avec beaucoup de mots courts ici"]
        for libelle in libelles {
            let mots = libelle.split(separator: " ").map(String.init)
            for largeur in stride(from: CGFloat(40), through: 400, by: 10) {
                for lignesMax in 1...3 {
                    let r = LibelleRaccourcis.ajuster(libelle, largeur: largeur, lignesMax: lignesMax, mesure: mesure)
                    XCTAssertLessThanOrEqual(r.lignes.count, lignesMax, "\(libelle) / \(largeur)")
                    var rendus: [String] = r.lignes.flatMap { $0.split(separator: " ").map(String.init) }
                    if r.abrege, let dernier = rendus.last { rendus[rendus.count - 1] = String(dernier.dropLast()) }
                    XCTAssertEqual(rendus, Array(mots.prefix(rendus.count)), "\(libelle) / \(largeur) / \(lignesMax)")
                    if !r.abrege { XCTAssertEqual(rendus, mots, "rien ne manque quand rien n'est abrégé : \(libelle)") }
                }
            }
        }
    }

    // MARK: La carte « … »

    func testLaCarteNeDescendJamaisSousVingtDeuxPoints() {
        XCTAssertGreaterThanOrEqual(RaccourcisCartePlan.policeLibelle, 22)
        XCTAssertGreaterThanOrEqual(RaccourcisCartePlan.policeBarre, 22)
    }

    func testLaCarteMesureeContientNeufRaccourcisParPage() {
        // 416,5 pt au canevas (comme `RdvCartePlan`) : barre de pagination et écart retirés, 3 lignes de 3.
        let disponible = RaccourcisCartePlan.hauteurGrille(carte: 416.5)
        XCTAssertEqual(RaccourcisCartePlan.lignes(disponible: disponible), 3)
        XCTAssertEqual(RaccourcisCartePlan.parPage(disponible: disponible), 9)
    }

    func testUneCarteMinusculeAAuMoinsUneLigne() {
        XCTAssertEqual(RaccourcisCartePlan.lignes(disponible: 0), 1)
        XCTAssertEqual(RaccourcisCartePlan.lignes(disponible: -50), 1)
        XCTAssertEqual(RaccourcisCartePlan.hauteurGrille(carte: 10), 0)
    }

    /// La carte défile (19/12) : on lui donne une hauteur infinie. Le plan ne plante pas (`Int(.greatestFiniteMagnitude)` est un
    /// arrêt du processus, vécu au premier essai de la suite complète) et tout tient sur UNE page.
    func testUneHauteurInfinieTientSurUneSeulePageSansPlanter() {
        XCTAssertEqual(RaccourcisCartePlan.lignes(disponible: .greatestFiniteMagnitude), RaccourcisCartePlan.lignesMax)
        XCTAssertEqual(RaccourcisCartePlan.lignes(disponible: .infinity), RaccourcisCartePlan.lignesMax)
        let tout = Array(0..<57)
        XCTAssertEqual(RaccourcisCartePlan.pages(tout, disponible: .greatestFiniteMagnitude), [tout])
    }

    func testLesPagesNePerdentNiNeRepetentRien() {
        let d = RaccourcisCartePlan.hauteurGrille(carte: 416.5)
        for n in [0, 1, 8, 9, 10, 14, 18, 19, 40] {
            let elements = Array(0..<n)
            let pages = RaccourcisCartePlan.pages(elements, disponible: d)
            XCTAssertEqual(pages.flatMap { $0 }, elements, "n = \(n)")
            XCTAssertGreaterThanOrEqual(pages.count, 1, "toujours une page, vide s'il le faut")
            XCTAssertTrue(pages.allSatisfy { $0.count <= RaccourcisCartePlan.parPage(disponible: d) }, "n = \(n)")
            if n > 0 { XCTAssertTrue(pages.allSatisfy { !$0.isEmpty }, "n = \(n) : pas de page vide au milieu") }
        }
        XCTAssertEqual(RaccourcisCartePlan.pages(Array(0..<14), disponible: d).map(\.count), [9, 5])
        XCTAssertEqual(RaccourcisCartePlan.pages([Int](), disponible: d), [[]])
    }
}
