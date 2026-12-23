import AppKit
import SwiftUI
import XCTest
@testable import AtelierDashboard

// Le retour d'une carte à la molette (retour du 17/12) : la décision pure avec des événements fabriqués, puis la molette
// réelle sur des vues réelles (zone défilante de l'app, `ScrollView`, mur caché sous la carte).
//
//   swift test --filter RetourMoletteTests
@MainActor
final class RetourMoletteTests: XCTestCase {

    // MARK: - La décision

    private func entree(_ dy: CGFloat, _ t: TimeInterval, debut: Bool = false, fin: Bool = false, inertie: Bool = false,
                        precis: Bool = true, avecPhase: Bool = true) -> RetourVertical.Entree {
        .init(dy: dy, precis: precis, debut: debut, fin: fin, avecPhase: avecPhase, inertie: inertie, instant: t)
    }

    private let libre: (CGFloat) -> Bool = { _ in false }
    private let defile: (CGFloat) -> Bool = { _ in true }

    func testSansZoneDefilanteLeGesteAccumuleJusquAuSeuilPuisRendUnSeulRetour() {
        var r = RetourVertical()
        XCTAssertEqual(r.traiter(entree(0, 0, debut: true), peutDefiler: libre), .rien)
        XCTAssertEqual(r.traiter(entree(-60, 0.02), peutDefiler: libre), .suivre(-0.5))
        XCTAssertEqual(r.traiter(entree(-70, 0.04), peutDefiler: libre), .retour)
        XCTAssertEqual(r.traiter(entree(-500, 0.06), peutDefiler: libre), .rien, "un retour par geste")
        XCTAssertEqual(r.traiter(entree(0, 0.08, fin: true), peutDefiler: libre), .rien)
        _ = r.traiter(entree(0, 1, debut: true), peutDefiler: libre)
        XCTAssertEqual(r.traiter(entree(-130, 1.02), peutDefiler: libre), .retour, "le geste suivant retourne à son tour")
    }

    func testSousLeSeuilLaCarteRevientALaFinDuGeste() {
        var r = RetourVertical()
        _ = r.traiter(entree(0, 0, debut: true), peutDefiler: libre)
        XCTAssertEqual(r.traiter(entree(30, 0.02), peutDefiler: libre), .suivre(0.25))
        XCTAssertEqual(r.traiter(entree(0, 0.04, fin: true), peutDefiler: libre), .relacher)
    }

    /// La règle principale : un geste qui trouve de quoi défiler est perdu pour le retour, même une fois arrivé au bord.
    func testUneLectureQuiFinitEnBasNeSortPasMaisLeGesteSuivantOui() {
        var r = RetourVertical()
        _ = r.traiter(entree(0, 0, debut: true), peutDefiler: defile)
        XCTAssertEqual(r.traiter(entree(-100, 0.02), peutDefiler: defile), .rien)
        for i in 1...5 {   // le bas est atteint pendant le geste
            XCTAssertEqual(r.traiter(entree(-100, 0.02 + Double(i) / 100), peutDefiler: libre), .rien)
        }
        _ = r.traiter(entree(0, 1, debut: true), peutDefiler: libre)
        XCTAssertEqual(r.traiter(entree(-130, 1.02), peutDefiler: libre), .retour, "au bord, le geste neuf sort")
    }

    func testLInertieNeCompteJamais() {
        var r = RetourVertical()
        _ = r.traiter(entree(0, 0, debut: true), peutDefiler: libre)
        _ = r.traiter(entree(-60, 0.02), peutDefiler: libre)
        for i in 0..<10 {
            XCTAssertEqual(r.traiter(entree(-200, 0.1 + Double(i) / 100, inertie: true), peutDefiler: libre), .rien)
        }
        XCTAssertEqual(r.accum, -60)
    }

    func testLaMoletteDeSourisCompteDesCransEtSeReouvreApresUnSilence() {
        var r = RetourVertical()
        func cran(_ t: TimeInterval, _ peut: (CGFloat) -> Bool) -> RetourVertical.Decision {
            r.traiter(entree(-8, t, precis: false, avecPhase: false), peutDefiler: peut)   // valeur accélérée
        }
        XCTAssertEqual(cran(0, defile), .rien)
        XCTAssertEqual(cran(0.1, libre), .rien, "même rafale : la lecture arrivée en bas ne sort pas")
        XCTAssertEqual(cran(1, libre), .suivre(-1.0 / 3))
        XCTAssertEqual(cran(1.1, libre), .suivre(-2.0 / 3))
        XCTAssertEqual(cran(1.2, libre), .retour)
        XCTAssertEqual(cran(1.3, libre), .rien)
    }

    func testLeDelaiEntreDeuxRetoursEstGarde() {
        var r = RetourVertical()
        var e = entree(-200, 0)
        e.delaiEcoule = false
        XCTAssertNotEqual(r.traiter(e, peutDefiler: libre), .retour)
    }

    // MARK: - La carte

    func testLaCarteSuitSansBougerSousReduireEtRevient() {
        for reduit in [false, true] {
            let p = Presentation(reduit: reduit, delaiFilet: nil)
            p.tirer(0.5)
            XCTAssertEqual(p.tirage, 0, "sans carte ouverte, rien ne bouge")
            p.ouvrir(SourceCarte(kind: .services, origine: OrigineCarte(id: .uneCarte, point: .zero)))
            p.acheve(p.etat.generation)
            XCTAssertEqual(p.phase, .ouverte)
            p.tirer(0.5)
            XCTAssertEqual(p.tirage, reduit ? 0 : Presentation.tirageMax / 2)
            p.tirer(0)
            XCTAssertEqual(p.tirage, 0)
        }
    }

    // MARK: - La molette réelle

    private final class Retours { var n = 0; var resultats: [ResultatRetour] = [] }

    private struct Scene { let fenetre: NSWindow; let wheel: WheelNav; let retours: Retours }

    private func monter<V: View>(_ vue: V, agir: (@MainActor () -> ResultatRetour)? = nil) -> Scene {
        _ = NSApplication.shared
        let hote = NSHostingView(rootView: vue.frame(width: 400, height: 300))
        hote.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let fenetre = NSWindow(contentRect: hote.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        fenetre.contentView = hote
        EvenementsReels.fenetre(hote, fenetre)
        let wheel = WheelNav(), retours = Retours()
        wheel.detailOpen = true
        wheel.pleinCadre = { false }
        wheel.onCloseDetail = {
            MainActor.assumeIsolated { retours.n += 1; if let agir { retours.resultats.append(agir()) } }
        }
        wheel.start()
        EvenementsReels.attendre(0.4)
        return Scene(fenetre: fenetre, wheel: wheel, retours: retours)
    }

    /// Un cran, puis assez de silence pour que le suivant soit un autre geste (et passe le délai entre deux retours).
    private func geste(_ points: Int32, _ x: CGFloat, _ yDepuisLeHaut: CGFloat, _ s: Scene) throws {
        try EvenementsReels.molette(points, a: NSPoint(x: x, y: 300 - yDepuisLeHaut), dans: s.fenetre)
        EvenementsReels.attendre(0.5)
    }

    private struct CarteDeLApp: View {
        var body: some View {
            VStack(spacing: 0) {
                Color.blue.frame(height: 50)
                DragScroll { Color.red.frame(height: 1000) }
            }
            .background(Color.white)
        }
    }

    func testDansLaZoneDefilanteDeLAppSeulUnGesteNeufAuBordSort() throws {
        let s = monter(CarteDeLApp())
        defer { s.wheel.stop(); s.fenetre.close() }
        try geste(-200, 200, 200, s)
        XCTAssertEqual(s.retours.n, 0, "elle défile")
        try geste(-4000, 200, 200, s)
        XCTAssertEqual(s.retours.n, 0, "arrivée en bas pendant le geste")
        try geste(-200, 200, 200, s)
        XCTAssertEqual(s.retours.n, 1, "au bord, le geste suivant sort")
        try geste(-200, 200, 25, s)
        XCTAssertEqual(s.retours.n, 2, "hors de toute zone défilante")
    }

    func testAuBordHautUneListeSortVersLeHautMaisPasVersLeBas() throws {
        let s = monter(ScrollView { Color.green.frame(height: 1000) }.background(Color.white))
        defer { s.wheel.stop(); s.fenetre.close() }
        // Sur la vraie liste, sans lui envoyer de cran : un cran fabriqué livré à un `NSScrollView` retarde la file principale
        // du banc (le retour n'arrivait qu'au cran suivant).
        func occupee(_ dy: CGFloat) -> Bool {
            ZonesDeMolette.occupee(fenetre: s.fenetre, point: NSPoint(x: 200, y: 150), dy: dy)
        }
        XCTAssertFalse(occupee(1), "en haut, rien à lire au-dessus : le geste peut sortir")
        XCTAssertTrue(occupee(-1), "il reste à lire vers le bas")
        let zone = try XCTUnwrap(defilant(s.fenetre.contentView))
        zone.contentView.scroll(to: NSPoint(x: 0, y: 700))
        EvenementsReels.attendre(0.3)
        XCTAssertTrue(occupee(1), "en bas, il reste à lire au-dessus")
        XCTAssertFalse(occupee(-1), "en bas, le geste suivant peut sortir")
    }

    private func defilant(_ vue: NSView?) -> NSScrollView? {
        guard let vue else { return nil }
        return (vue as? NSScrollView) ?? vue.subviews.lazy.compactMap { self.defilant($0) }.first
    }

    func testLeMurQuiDefileSousLaCarteNeRetientRien() throws {
        let s = monter(ZStack {
            DragScroll { Color.red.frame(height: 1000) }
            Color.white.contentShape(Rectangle())
        })
        defer { s.wheel.stop(); s.fenetre.close() }
        try geste(-200, 200, 150, s)
        XCTAssertEqual(s.retours.n, 1)
    }

    func testUnNiveauParGesteDansLaCartePuisLaCarte() throws {
        var niveaux = 1
        let p = Presentation(reduit: true, delaiFilet: nil, retourInterne: { _ in
            guard niveaux > 0 else { return false }
            niveaux -= 1
            return true
        })
        p.ouvrir(SourceCarte(kind: .services, origine: OrigineCarte(id: .uneCarte, point: .zero)))
        let s = monter(Color.white, agir: { p.retour() })
        defer { s.wheel.stop(); s.fenetre.close() }
        try geste(-200, 200, 150, s)
        XCTAssertEqual(s.retours.resultats, [.niveauRemonte])
        try geste(-200, 200, 150, s)
        XCTAssertEqual(s.retours.resultats, [.niveauRemonte, .fermee])
    }

    func testNiArrangementNiRechercheNeFermentLaCarte() throws {
        let s = monter(Color.white)
        defer { s.wheel.stop(); s.fenetre.close() }
        s.wheel.arrangement = true
        try geste(-200, 200, 150, s)
        s.wheel.arrangement = false
        s.wheel.rechercheActive = true
        try geste(-200, 200, 150, s)
        XCTAssertEqual(s.retours.n, 0)
        s.wheel.rechercheActive = false
        try geste(-200, 200, 150, s)
        XCTAssertEqual(s.retours.n, 1, "le témoin : le même geste ferme sinon")
    }
}
