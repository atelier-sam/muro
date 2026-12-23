import AppKit
import SwiftUI
import XCTest
@testable import AtelierDashboard

// Les briques communes des vues Core Animation qui montrent du texte (`CouchesCA.swift`). Le point qui coûte cher s'il
// est faux : la DÉFINITION des images. Le mur est un canevas de 960 x 540 que SwiftUI agrandit (`scaleEffect`, jusqu'à
// 1,33 sur la dalle 1280 x 720) : une image de texte photographiée à la densité de la fenêtre seule serait étirée, donc
// floue, sur l'écran réel, alors qu'une image photographiée trop grande serait réduite pour rien.
@MainActor
final class CouchesCATests: XCTestCase {

    private func trouver<V: NSView>(_ type: V.Type, dans vue: NSView) -> V? {
        if let v = vue as? V { return v }
        for sous in vue.subviews { if let v = trouver(type, dans: sous) { return v } }
        return nil
    }

    private func hote<Contenu: View>(_ contenu: Contenu, taille: CGSize) -> (NSWindow, NSHostingView<Contenu>) {
        let vue = NSHostingView(rootView: contenu)
        let fenetre = NSWindow(contentRect: CGRect(origin: .zero, size: taille), styleMask: .borderless, backing: .buffered, defer: false)
        fenetre.isReleasedWhenClosed = false
        fenetre.contentView = vue
        vue.frame = CGRect(origin: .zero, size: taille)
        vue.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        vue.layoutSubtreeIfNeeded()
        return (fenetre, vue)
    }

    private struct Zoome: View {
        let zoom: CGFloat
        var body: some View {
            ChiffresCA(texte: "1:23", taille: 13, couleur: .black, anime: false)
                .frame(width: 80, height: 24)
                .scaleEffect(zoom)
                .frame(width: 400, height: 200)
        }
    }

    /// Le zoom du canevas est mesuré par la vue elle-même (`echelleReelle`), pas supposé : sans lui les images seraient
    /// photographiées à la seule densité de la fenêtre.
    func testLEchelleReelleSuitLeZoomDuCanevas() throws {
        let (f1, h1) = hote(Zoome(zoom: 1), taille: CGSize(width: 400, height: 200))
        defer { f1.close() }
        let (f2, h2) = hote(Zoome(zoom: 1.5), taille: CGSize(width: 400, height: 200))
        defer { f2.close() }
        let v1 = try XCTUnwrap(trouver(VueChiffresCA.self, dans: h1), "la vue Core Animation n'est pas dans l'arbre")
        let v2 = try XCTUnwrap(trouver(VueChiffresCA.self, dans: h2))
        let densite = f1.backingScaleFactor
        XCTAssertEqual(v1.echelleReelle, max(1, (densite * 4).rounded() / 4), accuracy: 1e-9, "sans zoom : la densité de la fenêtre")
        XCTAssertEqual(v2.echelleReelle, max(1, (densite * 1.5 * 4).rounded() / 4), accuracy: 1e-9,
                       "sous `scaleEffect(1.5)` : la densité fois le zoom (sinon l'image serait étirée, donc floue)")
    }

    func testLEchelleReelleNeDescendJamaisSousUn() {
        let vue = VueChiffresCA(frame: CGRect(x: 0, y: 0, width: 80, height: 24))
        XCTAssertGreaterThanOrEqual(vue.echelleReelle, 1)
    }

    /// Les glyphes sont rephotographiés quand la définition change (la fenêtre passe d'un écran à l'autre, le zoom du
    /// canevas change), jamais en continu : un seul passage, sans roulade.
    func testUneAutreDefinitionRephotographieLesGlyphesSansRouler() throws {
        let (f, h) = hote(Zoome(zoom: 1), taille: CGSize(width: 400, height: 200))
        defer { f.close() }
        let vue = try XCTUnwrap(trouver(VueChiffresCA.self, dans: h))
        XCTAssertEqual(vue.texte, "1:23")
        let avant = vue.conteneur.sublayers ?? []
        XCTAssertEqual(avant.count, 4)
        vue.echelleChangee()
        XCTAssertEqual(vue.conteneur.sublayers?.count, 4, "même nombre de couches : rien ne s'empile")
        XCTAssertEqual(vue.roulades, 0)
    }
}
