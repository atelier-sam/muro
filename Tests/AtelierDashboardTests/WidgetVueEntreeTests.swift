import XCTest
import SwiftUI
import AppKit
@testable import AtelierDashboard

// L'ENTRÉE D'UNE TUILE SUR UNE PAGE QUE PERSONNE NE REGARDE (M1, point 4). `WidgetView` joue un fondu d'entrée
// (`appeared`, 0 → 1). Le carrousel garde ses pages montées : une tuile qui change de FOYER dans la grille (une alerte range
// les places) pendant que la page n'est pas regardée est une vue neuve, et son fondu repartait quand même : si la bascule
// auto amenait la page au même instant, la tuile arrivait voilée (filmé : `TuileMusiqueBasculeBancTests`, cas
// « rdv-et-pause », 41 images sous 70 % de plein, 185 ms, pire part pleine 0,00). La règle de la base de code est déjà
// « hors page vivante, la valeur change d'un coup » (`AnimationMouvement`) : la tuile se pose pleine.
//
// Le banc filme le vrai mur et demande l'écran ; ce test-ci joue seul : il monte UNE tuile de musique dans une fenêtre, page
// non vivante (`animationsVivantes` faux), et lit la plus forte luminosité de l'image (le titre blanc) quelques dizaines de
// millisecondes après le montage, contre la même image une fois tout posé. Une tuile qui se fond en est à une fraction.

@MainActor
final class WidgetVueEntreeTests: XCTestCase {

    private struct Hote: View {
        @Namespace private var ns
        let d: DisplayState
        let vivante: Bool
        var body: some View {
            WidgetView(kind: .spotify, p: .night, d: d, ns: ns, forme: .large)
                .environment(\.animationsVivantes, vivante)
                .environment(\.colorScheme, .dark)
                .frame(width: 520, height: 320)
                .background(Palette.night.bg)
        }
    }

    /// La plus forte luminosité de l'image (0…1) : le titre blanc de la tuile, s'il est peint à pleine opacité.
    private func luminanceMax(_ hote: NSView) throws -> Double {
        let rep = try XCTUnwrap(hote.bitmapImageRepForCachingDisplay(in: hote.bounds))
        hote.cacheDisplay(in: hote.bounds, to: rep)
        let image = try XCTUnwrap(rep.cgImage)
        var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ctx = CGContext(data: &buf, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var plus = 0
        for o in stride(from: 0, to: buf.count, by: 4) {
            let s = Int(buf[o]) + Int(buf[o + 1]) + Int(buf[o + 2])
            if s > plus { plus = s }
        }
        return Double(plus) / (3 * 255)
    }

    private func etat() -> DisplayState {
        var d = DisplayState.mock
        d.now = NowPlaying(title: "Les quais au petit jour", artist: "Orchestre du Canal", album: "Lumières d'écluse",
                           progress: 0.3, elapsed: "1:10", duration: "3:41", isPlaying: true, device: "Mac mini",
                           artURL: nil, playlist: "Atelier, fin d'après-midi", upNext: [], volume: 60, durationSeconds: 221)
        return d
    }

    /// Monte la tuile dans une vraie fenêtre (invisible : 2 % d'opacité) et rend sa luminosité juste après le montage, puis une
    /// fois tout posé.
    private func jouer(vivante: Bool) throws -> (tot: Double, final: Double) {
        Fonts.register()
        _ = NSApplication.shared
        Mouvement.preference.forcer(false)
        defer { Mouvement.preference.relire() }
        let hote = NSHostingView(rootView: Hote(d: etat(), vivante: vivante))
        hote.frame = NSRect(x: 0, y: 0, width: 520, height: 320)
        hote.appearance = NSAppearance(named: .darkAqua)
        let fenetre = NSWindow(contentRect: hote.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        fenetre.appearance = hote.appearance
        fenetre.contentView = hote
        fenetre.isReleasedWhenClosed = false
        fenetre.ignoresMouseEvents = true
        fenetre.alphaValue = 0.02
        fenetre.orderFrontRegardless()
        defer { fenetre.contentView = nil; fenetre.orderOut(nil); fenetre.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        let tot = try luminanceMax(hote)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        return (tot, try luminanceMax(hote))
    }

    /// Page non regardée : la tuile est PLEINE dès le montage (aucun fondu à attendre).
    func testUneTuileQuiArriveSurUnePageNonRegardeeEstPeinteTouteDeSuite() throws {
        let r = try jouer(vivante: false)
        XCTAssertGreaterThan(r.final, 0.6, "la tuile n'est pas peinte du tout (le titre blanc manque) : le test ne mesure rien")
        XCTAssertGreaterThanOrEqual(r.tot, 0.85 * r.final,
                                    "la tuile arrive voilée sur une page que personne ne regarde (luminosité \(r.tot) contre \(r.final) une fois posée)")
    }
}
