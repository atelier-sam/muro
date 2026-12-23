import XCTest
@testable import AtelierDashboard

/// Le calcul à la main des courbes de mouvement (planches de film) : si lui ment, tout le film ment.
final class CourbesMouvementTests: XCTestCase {

    func testToutesLesCourbesPartentDeZeroEtArriventALaCible() {
        for jeton in Mouvement.Jeton.allCases {
            let f = jeton.forme
            XCTAssertEqual(CourbesMouvement.valeur(f, a: 0), 0, accuracy: 1e-9, "\(jeton) part de 0")
            XCTAssertEqual(CourbesMouvement.a(fraction: 1, f), 1, accuracy: 0.006, "\(jeton) finit sur sa cible")
            let duree = CourbesMouvement.duree(f)
            XCTAssertGreaterThan(duree, 0, "\(jeton)")
            XCTAssertLessThan(duree, 3, "\(jeton) se pose en moins de 3 s")
        }
    }

    func testLesCourbesNeRecuLentJamais() {
        // Une courbe d'arrivée n'a pas de retour en arrière avant son premier dépassement : de 0 à 25, 50, 75 %, elle monte.
        for jeton in [Mouvement.Jeton.carte, .petit, .reglage, .fond, .fondu] {
            let f = jeton.forme
            let valeurs = [0, 0.25, 0.5, 0.75].map { CourbesMouvement.a(fraction: $0, f) }
            XCTAssertEqual(valeurs, valeurs.sorted(), "\(jeton) : \(valeurs)")
        }
    }

    func testUnRessortSousAmortiDepasseUnPeuSansRebondirLongtemps() {
        // `carte` (0,42 s, 0,82) : un dépassement d'environ 1,3 % (e^(-πζ/√(1-ζ²)) ≈ 0,013), pas plus.
        let f = Mouvement.Jeton.carte.forme
        let duree = CourbesMouvement.duree(f)
        var pic = 0.0
        var t = 0.0
        while t < duree { pic = max(pic, CourbesMouvement.valeur(f, a: t)); t += 0.002 }
        XCTAssertGreaterThan(pic, 1.0)
        XCTAssertLessThan(pic, 1.03)
    }

    func testEaseInOutPasseParLeMilieuAMiTemps() {
        XCTAssertEqual(CourbesMouvement.valeur(.entreSortie(duree: 1), a: 0.5), 0.5, accuracy: 0.01)
        // easeOut démarre vite : à mi-temps elle a fait plus de la moitié.
        XCTAssertGreaterThan(CourbesMouvement.valeur(.sortie(duree: 1), a: 0.5), 0.6)
    }
}
