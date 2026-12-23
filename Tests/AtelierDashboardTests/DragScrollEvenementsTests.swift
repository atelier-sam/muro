import AppKit
import SwiftUI
import XCTest
@testable import AtelierDashboard

// `DragScroll` sous de VRAIS événements (molette, clic, clic-glisser), à l'échelle 1 et à l'échelle du mur ; le déplacement
// est MESURÉ sur une vue AppKit posée en tête du contenu.
//
//   swift test --filter DragScrollEvenementsTests
@MainActor
final class DragScrollEvenementsTests: XCTestCase {

    private static let echelleDuMur: CGFloat = 4.0 / 3.0

    private final class Repere: NSView {}

    private struct VueRepere: NSViewRepresentable {
        func makeNSView(context: Context) -> Repere { Repere() }
        func updateNSView(_ v: Repere, context: Context) {}
    }

    private final class Touches {
        var boutons: [Int] = []
        var dessus = 0
    }

    /// Huit boutons côte à côte en tête du contenu, puis du vide ; un bouton AU-DESSUS de la zone défilante, comme les
    /// onglets et « Retour » d'une carte. `echelle` : le mur met son canevas à l'échelle de l'écran (`RootView`).
    private struct Page: View {
        let hauteur: CGFloat
        let echelle: CGFloat
        let touches: Touches
        var body: some View {
            VStack(spacing: 0) {
                Button { touches.dessus += 1 } label: { Color.blue.frame(width: 400, height: 40) }.buttonStyle(.plain)
                DragScroll {
                    VStack(alignment: .leading, spacing: 0) {
                        VueRepere().frame(width: 100, height: 20)
                        HStack(spacing: 0) {
                            ForEach(0..<8, id: \.self) { i in
                                Button { touches.boutons.append(i) } label: { Color.red.frame(width: 40, height: 100) }
                                    .buttonStyle(.plain).frame(width: 50)
                            }
                        }
                        Color.gray.frame(width: 100, height: max(0, hauteur - 120))
                    }
                }
                .frame(width: 400, height: 260)
            }
            .frame(width: 400, height: 300)
            .scaleEffect(echelle)
            .frame(width: 400 * echelle, height: 300 * echelle)
        }
    }

    private struct Scene {
        let fenetre: NSWindow
        let repere: NSView
        let touches: Touches
        let echelle: CGFloat
        /// Le haut du repère dans la fenêtre (origine en bas) : il monte quand le contenu défile.
        @MainActor var y: CGFloat { repere.convert(repere.bounds, to: nil).maxY }
        /// Un point du canevas (origine en HAUT à gauche) en coordonnées de fenêtre.
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * echelle, y: (300 - y) * echelle) }
    }

    private func repere(_ vue: NSView) -> Repere? {
        (vue as? Repere) ?? vue.subviews.lazy.compactMap { self.repere($0) }.first
    }

    private func monter(hauteur: CGFloat, echelle: CGFloat) throws -> Scene {
        _ = NSApplication.shared
        let touches = Touches()
        let taille = NSSize(width: 400 * echelle, height: 300 * echelle)
        let hote = NSHostingView(rootView: Page(hauteur: hauteur, echelle: echelle, touches: touches))
        hote.frame = NSRect(origin: .zero, size: taille)
        let fenetre = NSWindow(contentRect: hote.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        fenetre.contentView = hote
        EvenementsReels.fenetre(hote, fenetre)
        EvenementsReels.attendre(0.4)
        return Scene(fenetre: fenetre, repere: try XCTUnwrap(repere(hote)), touches: touches, echelle: echelle)
    }

    func testLaMoletteFaitDefilerLeContenu() throws {
        for echelle in [1, Self.echelleDuMur] {
            let s = try monter(hauteur: 1000, echelle: echelle)
            defer { s.fenetre.close() }
            let avant = s.y
            try EvenementsReels.molette(-120, a: s.point(200, 170), dans: s.fenetre)
            XCTAssertEqual(s.y - avant, 120 * echelle, accuracy: 2, "120 points de molette, 120 points de canevas")
            try EvenementsReels.molette(-4000, a: s.point(390, 290), dans: s.fenetre)
            XCTAssertEqual(s.y - avant, 740 * echelle, accuracy: 2, "jamais plus loin que le bas")
            try EvenementsReels.molette(4000, a: s.point(10, 45), dans: s.fenetre)
            XCTAssertEqual(s.y, avant, accuracy: 2, "ni plus haut que le haut")
            try EvenementsReels.molette(-120, a: s.point(200, 20), dans: s.fenetre)
            XCTAssertEqual(s.y, avant, accuracy: 1, "hors de la zone, rien ne défile")
        }
    }

    func testLeClicGlisserFaitDefilerDepuisToutePartieDeLaZone() throws {
        for echelle in [1, Self.echelleDuMur] {
            for (x, y) in [(10.0, 280.0), (200.0, 200.0), (390.0, 280.0), (390.0, 120.0)] {
                let s = try monter(hauteur: 1000, echelle: echelle)
                defer { s.fenetre.close() }
                let avant = s.y
                try EvenementsReels.glisser(de: s.point(x, y), montee: 90, dans: s.fenetre)
                XCTAssertGreaterThanOrEqual(s.y - avant, 80, "glisser depuis (\(x), \(y)) à l'échelle \(echelle)")
                XCTAssertEqual(s.touches.boutons, [], "un glisser n'est pas un clic")
            }
        }
    }

    func testChaqueClicVaASonBouton() throws {
        for echelle in [1, Self.echelleDuMur] {
            let s = try monter(hauteur: 1000, echelle: echelle)
            defer { s.fenetre.close() }
            for i in 0..<8 { try EvenementsReels.clic(a: s.point(CGFloat(i) * 50 + 25, 40 + 20 + 50), dans: s.fenetre) }
            XCTAssertEqual(s.touches.boutons, Array(0..<8), "à l'échelle \(echelle)")
        }
    }

    /// Ce qui a défilé au-dessus de la zone ne prend pas les clics de ce qui s'y trouve.
    func testLeContenuSortiParLeHautNePrendPasLesClics() throws {
        let s = try monter(hauteur: 1000, echelle: Self.echelleDuMur)
        defer { s.fenetre.close() }
        try EvenementsReels.molette(-70, a: s.point(200, 170), dans: s.fenetre)
        try EvenementsReels.clic(a: s.point(25, 20), dans: s.fenetre)
        XCTAssertEqual(s.touches.dessus, 1)
        XCTAssertEqual(s.touches.boutons, [])
    }

    /// Une liste défilante posée DANS la zone garde sa molette (les journaux de la carte Services) : c'est à elle
    /// qu'AppKit livre le cran. (Un cran fabriqué ne fait pas rouler un `NSScrollView` : on vérifie son destinataire.)
    func testUneListeInterieureGardeSaMolette() throws {
        _ = NSApplication.shared
        let echelle = Self.echelleDuMur
        let vue = DragScroll {
            VStack(alignment: .leading, spacing: 0) {
                VueRepere().frame(width: 100, height: 20)
                ScrollView { Color.green.frame(width: 300, height: 600) }.frame(width: 300, height: 100)
                Color.gray.frame(width: 100, height: 800)
            }
        }
        .frame(width: 400, height: 300).scaleEffect(echelle).frame(width: 400 * echelle, height: 300 * echelle)
        let hote = NSHostingView(rootView: vue)
        hote.frame = NSRect(x: 0, y: 0, width: 400 * echelle, height: 300 * echelle)
        let fenetre = NSWindow(contentRect: hote.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        fenetre.contentView = hote
        EvenementsReels.fenetre(hote, fenetre)
        EvenementsReels.attendre(0.4)
        defer { fenetre.close() }
        let dehors = try XCTUnwrap(repere(hote))
        func y() -> CGFloat { dehors.convert(dehors.bounds, to: nil).maxY }
        func dansUneListe(_ point: NSPoint) -> Bool {
            var v = hote.superview?.hitTest(point)
            while let vue = v { if vue is NSScrollView { return true }; v = vue.superview }
            return false
        }
        let avant = y()
        // Au milieu de la liste (canevas : x 150, y 70 depuis le haut).
        let surLaListe = NSPoint(x: 150 * echelle, y: (300 - 70) * echelle)
        try EvenementsReels.molette(-60, a: surLaListe, dans: fenetre)
        XCTAssertTrue(dansUneListe(surLaListe), "le cran n’atteint pas la liste")
        XCTAssertEqual(y(), avant, accuracy: 1, "la page ne bouge pas")
        // À côté de la liste, la page prend le cran.
        let aCote = NSPoint(x: 350 * echelle, y: (300 - 70) * echelle)
        try EvenementsReels.molette(-60, a: aCote, dans: fenetre)
        XCTAssertFalse(dansUneListe(aCote))
        XCTAssertEqual(y() - avant, 60 * echelle, accuracy: 2)
    }

    func testUnContenuQuiTientNeBougePas() throws {
        let s = try monter(hauteur: 200, echelle: Self.echelleDuMur)
        defer { s.fenetre.close() }
        let avant = s.y
        try EvenementsReels.molette(-120, a: s.point(200, 170), dans: s.fenetre)
        try EvenementsReels.glisser(de: s.point(200, 250), montee: 90, dans: s.fenetre)
        XCTAssertEqual(s.y, avant, accuracy: 1)
    }
}
