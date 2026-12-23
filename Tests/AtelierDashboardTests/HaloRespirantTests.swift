import AppKit
import QuartzCore
import XCTest
@testable import AtelierDashboard

// Le halo de l'incident critique peut tourner des JOURS (pictanim-fr, 06/11 : 2,4 j). Sa cadence est donc
// plafonnée : en `.animation` nu, il redessinait la fenêtre à chaque image de l'écran (14 à 32 % de CPU).
@MainActor
final class HaloRespirantTests: XCTestCase {

    func testLaCadenceEstPlafonneeEntre12Et24ImagesParSeconde() {
        let ips = 1.0 / BreathingGlow.intervalle
        XCTAssertLessThanOrEqual(ips, 24, "au-delà, le halo d'un incident qui dure recoûte du CPU pour rien")
        XCTAssertGreaterThanOrEqual(ips, 12, "en dessous, la respiration saccade")
    }

    func testLeSouffleResteEntre0Et1EtBoucleEnEnviron3Secondes() {
        let periode = Double.pi            // sin(2t) : une période de π s
        for i in 0...200 {
            let t = Double(i) * 0.05
            let s = BreathingGlow.souffle(t)
            XCTAssertGreaterThanOrEqual(s, 0); XCTAssertLessThanOrEqual(s, 1)
            XCTAssertEqual(s, BreathingGlow.souffle(t + periode), accuracy: 1e-9)
        }
    }

    // MARK: - Forme Core Animation (15/11) : plus aucune image calculée par l'app

    func testLAnimationCoreAnimationRespireAuMemeRythmeQueLeSouffle() {
        XCTAssertEqual(HaloRespirant.demiPeriode * 2, Double.pi, accuracy: 1e-9,
                       "inspiration + expiration (autoreverses) = la période de souffle(t)")
    }

    func testLesBornesDesAnimationsSontCellesDeLaFormeSwiftUI() {
        for m in [HaloRespirant.Mesure.opaciteLueur, .rayonLueur, .opaciteContour] {
            XCTAssertEqual(m.valeur(0), m.bornes.expire, accuracy: 1e-9)
            XCTAssertEqual(m.valeur(1), m.bornes.inspire, accuracy: 1e-9)
        }
        // Valeurs historiques de la forme SwiftUI (captures inchangées).
        XCTAssertEqual(HaloRespirant.Mesure.opaciteLueur.valeur(0.5), 0.18 + 0.42 * 0.5, accuracy: 1e-9)
        XCTAssertEqual(HaloRespirant.Mesure.rayonLueur.valeur(0.5), 6 + 16 * 0.5, accuracy: 1e-9)
        XCTAssertEqual(HaloRespirant.Mesure.opaciteContour.valeur(0.5), 0.25 + 0.45 * 0.5, accuracy: 1e-9)
    }

    func testLaLueurAnimeOpaciteEtRayonDeLExpireALInspire() throws {
        let vue = VueHaloRespirant(role: .lueur)
        vue.basculer(anime: true)
        let groupe = try XCTUnwrap(vue.trace.animation(forKey: HaloRespirant.cleAnimation) as? CAAnimationGroup)
        XCTAssertTrue(groupe.autoreverses)
        XCTAssertEqual(groupe.repeatCount, .infinity)
        XCTAssertFalse(groupe.isRemovedOnCompletion, "sinon le halo s'arrête au premier passage hors écran")
        let cles = (groupe.animations ?? []).compactMap { ($0 as? CABasicAnimation)?.keyPath }
        XCTAssertEqual(Set(cles), ["shadowOpacity", "shadowRadius"])
        let rayon = try XCTUnwrap((groupe.animations ?? []).compactMap { $0 as? CABasicAnimation }
            .first { $0.keyPath == "shadowRadius" })
        XCTAssertEqual(rayon.fromValue as? Double, 6)
        XCTAssertEqual(rayon.toValue as? Double, 22)
    }

    func testLeContourAnimeSonOpacite() throws {
        let vue = VueHaloRespirant(role: .contour)
        vue.basculer(anime: true)
        let groupe = try XCTUnwrap(vue.trace.animation(forKey: HaloRespirant.cleAnimation) as? CAAnimationGroup)
        XCTAssertEqual((groupe.animations ?? []).compactMap { ($0 as? CABasicAnimation)?.keyPath }, ["opacity"])
    }

    func testUnePageQuOnNeRegardePasNAAucuneAnimationEnVolEtGardeLeHaloAMiRespiration() {
        let vue = VueHaloRespirant(role: .lueur)
        vue.basculer(anime: true)
        vue.basculer(anime: false)
        XCTAssertNil(vue.trace.animation(forKey: HaloRespirant.cleAnimation))
        XCTAssertEqual(Double(vue.trace.shadowOpacity), HaloRespirant.Mesure.opaciteLueur.valeur(0.5), accuracy: 1e-6)
        XCTAssertEqual(vue.trace.shadowRadius, HaloRespirant.Mesure.rayonLueur.valeur(0.5), accuracy: 1e-9)
    }

    func testRebasculerSansChangementNeRelancePasLAnimation() {
        // SwiftUI rappelle updateNSView à chaque changement de la carte : relancer ferait sauter le halo.
        let vue = VueHaloRespirant(role: .contour)
        vue.basculer(anime: true)
        let avant = vue.trace.animation(forKey: HaloRespirant.cleAnimation)
        vue.configurer(couleur: .red, rayonCoin: 12, anime: true)
        XCTAssertTrue(vue.trace.animation(forKey: HaloRespirant.cleAnimation) === avant)
    }

    func testLeHaloNeVoleJamaisUnClic() {
        // Posé PAR-DESSUS la carte d'incident (contour) : le bouton « Copier en prompt IA » doit répondre.
        let vue = VueHaloRespirant(role: .contour)
        vue.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        XCTAssertNil(vue.hitTest(NSPoint(x: 100, y: 50)))
    }
}
