import AppKit
import SwiftUI
import XCTest
@testable import AtelierDashboard
@testable import MonitorEngine

// Le panneau « + N autres » d'une carte, à l'échelle du mur et sous de vrais événements : sa liste descend à la molette et au
// glisser, et un clic à côté le ferme toujours.
//
//   swift test --filter PanneauQuiDefileTests
@MainActor
final class PanneauQuiDefileTests: XCTestCase {

    private static let echelle: CGFloat = 4.0 / 3.0
    private static let zone = CGSize(width: 892, height: 416)

    private struct Scene {
        let fenetre: NSWindow
        let hote: NSView

        /// La zone qui défile du panneau ouvert ; `nil` : aucun panneau.
        @MainActor var molette: WheelNSView? { Self.chercher(hote) }
        @MainActor static func chercher(_ v: NSView) -> WheelNSView? {
            (v as? WheelNSView) ?? v.subviews.lazy.compactMap { chercher($0) }.first
        }
        @MainActor var milieu: NSPoint? {
            molette.map { let r = $0.convert($0.bounds, to: nil); return NSPoint(x: r.midX, y: r.midY) }
        }
    }

    private func monter() throws -> Scene {
        _ = NSApplication.shared
        let carte = FixturesCartesPlugin.serveurReel()
        let plan = PlanCarteDetailPlugin.calculer(PlanCarteDetailPlugin.repliee(carte, largeur: Self.zone.width), zone: Self.zone)
        let colonne = try XCTUnwrap(IdentiteCarte.colonnes(carte.colonnes).last)
        var trouve: ElementTouche?
        for p in plan.colonnes[colonne.rang].pieces {
            guard case .liste(let k, let visibles, .some, _) = p, trouve == nil else { continue }
            let piece = IdentiteCarte.pieces(carte.colonnes[colonne.rang].pieces.map(\.type))[k]
            trouve = ElementTouche(colonne: colonne.id, piece: piece.id, element: ElementSynthetique.autres(visibles: visibles))
        }
        let ouvert = try XCTUnwrap(trouve)
        let contenu = try XCTUnwrap(PanneauDetailPlugin.resoudre(ouvert, dans: carte))
        XCTAssertGreaterThan(PanneauDetailPlugin.hauteur(contenu), PanneauDetailPlugin.hauteurMax, "l'épreuve veut une liste trop longue")
        let vue = CarteDetailPluginVue(p: .day, carte: carte, fuseau: FixturesCartesPlugin.fuseau, panneauOuvert: ouvert)
            .frame(width: Self.zone.width, height: Self.zone.height).scaleEffect(Self.echelle)
            .frame(width: Self.zone.width * Self.echelle, height: Self.zone.height * Self.echelle)
        let hote = NSHostingView(rootView: vue)
        hote.frame = NSRect(x: 0, y: 0, width: Self.zone.width * Self.echelle, height: Self.zone.height * Self.echelle)
        let fenetre = NSWindow(contentRect: hote.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        fenetre.contentView = hote
        EvenementsReels.fenetre(hote, fenetre)
        EvenementsReels.attendre(0.6)
        return Scene(fenetre: fenetre, hote: hote)
    }

    func testLaListeDescendALaMolette() throws {
        let s = try monter()
        defer { s.fenetre.close() }
        let zone = try XCTUnwrap(s.molette, "le panneau ne porte pas de zone qui défile")
        XCTAssertEqual(zone.peutDefiler?(1), false, "au départ, tout en haut")
        XCTAssertEqual(zone.peutDefiler?(-1), true)
        try EvenementsReels.molette(-60, a: try XCTUnwrap(s.milieu), dans: s.fenetre)
        XCTAssertEqual(s.molette?.peutDefiler?(1), true, "la liste n'est pas descendue")
        try EvenementsReels.molette(-4000, a: try XCTUnwrap(s.milieu), dans: s.fenetre)
        XCTAssertEqual(s.molette?.peutDefiler?(-1), false, "la dernière ligne ne s'atteint pas")
    }

    func testLaListeDescendAuGlisserSansFermerLePanneau() throws {
        let s = try monter()
        defer { s.fenetre.close() }
        try EvenementsReels.glisser(de: try XCTUnwrap(s.milieu), montee: 60, dans: s.fenetre)
        let zone = try XCTUnwrap(s.molette, "le glisser a fermé le panneau")
        XCTAssertEqual(zone.peutDefiler?(1), true, "la liste n'est pas descendue")
    }

    func testUnClicACoteFermeToujours() throws {
        let s = try monter()
        defer { s.fenetre.close() }
        try EvenementsReels.clic(a: try XCTUnwrap(s.milieu), dans: s.fenetre)
        XCTAssertNotNil(s.molette, "un clic dans la liste ne la ferme pas")
        try EvenementsReels.clic(a: NSPoint(x: 6, y: Self.zone.height * Self.echelle - 6), dans: s.fenetre)
        EvenementsReels.attendre(0.6)
        XCTAssertNil(s.molette)
    }

    /// Le mur monte la vue plusieurs fois et l'événement peut arriver sans fenêtre : la zone se reconnaît quand même.
    func testLaZoneSeReconnaitAvecUneCopiePartieEtUnEvenementSansFenetre() throws {
        let s = try monter()
        defer { s.fenetre.close() }
        autoreleasepool { _ = try? monter().fenetre.close() }
        let milieu = try XCTUnwrap(s.milieu)
        XCTAssertTrue(RepereZonePanneau.contient(milieu, fenetre: s.fenetre))
        XCTAssertTrue(RepereZonePanneau.contient(s.fenetre.convertPoint(toScreen: milieu), fenetre: nil))
        XCTAssertFalse(RepereZonePanneau.contient(NSPoint(x: 6, y: 6), fenetre: s.fenetre))
    }

    func testLaListeOuverteSurvitAuNombreDeLignesVisibles() {
        func e(_ piece: String, _ element: String) -> ElementTouche { ElementTouche(colonne: "c", piece: piece, element: element) }
        let cadres = [e("file", ElementSynthetique.autres(visibles: 1)): 1, e("autre", ElementSynthetique.autres(visibles: 2)): 2]
        XCTAssertEqual(ElementSynthetique.cadre(de: e("file", ElementSynthetique.autres(visibles: 2)), dans: cadres), 1)
        XCTAssertNil(ElementSynthetique.cadre(de: e("file", "place:3"), dans: cadres))
        XCTAssertNil(ElementSynthetique.cadre(de: e("partie", ElementSynthetique.autres(visibles: 2)), dans: cadres))
    }
}
