import XCTest
import SwiftUI
import AppKit
@testable import AtelierDashboard

// L'heure de l'Ambient glisse de 96 à 46 points à la pause et à la reprise (retour du 10/12 : « la page saute au niveau de
// l'affichage de l'heure »). `CadreALEchelle` doit (1) prendre AU REPOS la même place que l'ancien texte à sa vraie taille
// (sinon tout l'Ambient bouge d'un cran, en lecture comme en pause) et (2) passer par toutes les tailles intermédiaires.
@MainActor
final class CadreALEchelleTests: XCTestCase {

    private func place<V: View>(_ vue: V) -> CGSize { NSHostingView(rootView: vue.fixedSize()).fittingSize }

    private func heureALEchelle(_ e: Double) -> some View {
        CadreALEchelle(echelle: e) {
            Text(verbatim: "21:47").font(Typo.serif(AmbientScene.horlogeRepos)).scaleEffect(e, anchor: .topLeading)
        }
    }

    func testLaTailleEstLaTailleNaturelleALEchelle() {
        XCTAssertEqual(CadreALEchelle.taille(naturelle: CGSize(width: 200, height: 128), echelle: 0.5),
                       CGSize(width: 100, height: 64))
        XCTAssertEqual(CadreALEchelle.taille(naturelle: CGSize(width: 200, height: 128), echelle: 1),
                       CGSize(width: 200, height: 128))
    }

    /// Au repos, l'heure prend la place qu'elle prenait avant le correctif, en lecture (46) comme en pause (96), à 1,5 pt
    /// près (le texte réduit n'arrondit pas ses lignes comme le texte rendu à 46).
    func testAuReposLaPlaceEstCelleDuTexteASaVraieTaille() {
        let lecture = AmbientScene.horlogeLecture / AmbientScene.horlogeRepos
        let attenduLecture = place(Text(verbatim: "21:47").font(Typo.serif(AmbientScene.horlogeLecture)))
        let attenduPause = place(Text(verbatim: "21:47").font(Typo.serif(AmbientScene.horlogeRepos)))
        let mesureLecture = place(heureALEchelle(Double(lecture)))
        let mesurePause = place(heureALEchelle(1))
        XCTAssertEqual(mesureLecture.height, attenduLecture.height, accuracy: 1.5)
        XCTAssertEqual(mesureLecture.width, attenduLecture.width, accuracy: 1.5)
        XCTAssertEqual(mesurePause.height, attenduPause.height, accuracy: 0.5)
        XCTAssertEqual(mesurePause.width, attenduPause.width, accuracy: 0.5)
    }

    /// À mi-chemin, la place est entre les deux : la mise en page suit l'échelle, elle ne saute pas d'un bout à l'autre.
    func testAMiCheminLaPlaceEstEntreLesDeux() {
        let petite = place(heureALEchelle(0.48)).height
        let moyenne = place(heureALEchelle(0.74)).height
        let grande = place(heureALEchelle(1)).height
        XCTAssertGreaterThan(moyenne, petite + 10)
        XCTAssertLessThan(moyenne, grande - 10)
    }
}
