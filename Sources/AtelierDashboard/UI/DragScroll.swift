import SwiftUI
import AppKit

// Conteneur défilable « la souris = un doigt » : clic + glisser fait défiler le
// contenu verticalement (comme sur tactile), EN PLUS de la molette. Demande : « pouvoir
// naviguer verticalement comme si ma souris était un doigt, en cliquant ».
//
// - Le glisser pan le contenu (DragGesture, seuil 8 px → les TAP/clics et les
//   gestes précis des enfants — barre de seek, boutons — gardent la priorité).
// - La molette défile aussi (`WheelNSView`, posée PAR-DESSUS et transparente à tout sauf à un cran vertical ; elle cède
//   le cran à une zone `ScrollView` qui dépasse à l'intérieur, les journaux de la carte Services par exemple).
// - Un `DragScroll` ne s'imbrique pas dans un autre : celui du dessus prendrait la molette.
//
// ⚠ Le contenu reste dans l'arbre SwiftUI de la page : JAMAIS dans un `NSHostingView` à lui. Le mur met son canevas
// 960 × 540 à l'échelle de l'écran (`RootView`, 4/3 sur la station) ; une vue hébergée imbriquée lisait alors les points
// de la souris sans cette échelle (21/12, mesuré : un clic tombait sur le voisin ou dans le vide, un glisser parti du quart
// droit ne défilait rien). Preuve : `DragScrollEvenementsTests`, à l'échelle du mur.
public struct DragScroll<Content: View>: View {
    @ViewBuilder var content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    @State private var offset: CGFloat = 0      // ≤ 0 : 0 = haut, négatif = défilé vers le bas
    @State private var startOffset: CGFloat = 0
    @State private var contentH: CGFloat = 0
    @State private var viewH: CGFloat = 0

    private var maxOff: CGFloat { max(0, contentH - viewH) }
    private func clamp(_ y: CGFloat) -> CGFloat { min(0, max(-maxOff, y)) }
    /// Un contenu qui raccourcit (ou une zone qui grandit) ne laisse pas de vide sous la dernière ligne.
    private func rattraper() { offset = clamp(offset); startOffset = offset }

    public var body: some View {
        GeometryReader { geo in
            content
                .background(GeometryReader { c in
                    Color.clear
                        .onAppear { contentH = c.size.height }
                        .onChange(of: c.size.height) { _, h in contentH = h; rattraper() }
                })
                .frame(width: geo.size.width, alignment: .topLeading)
                .offset(y: offset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(Rectangle())
                // Seuil 8 px : un clic franc va à l'enfant (bouton, lien, seek) ;
                // un mouvement entamé fait défiler comme un doigt.
                .gesture(DragGesture(minimumDistance: 8)
                    .onChanged { v in offset = clamp(startOffset + v.translation.height) }
                    .onEnded { v in
                        // Petite inertie proportionnelle à la vitesse de relâchement.
                        let flick = v.predictedEndTranslation.height - v.translation.height
                        Mouvement.changer(.defilement) { offset = clamp(offset + flick * 0.5) }
                        startOffset = offset
                    })
                .onAppear { viewH = geo.size.height }
                .onChange(of: geo.size.height) { _, h in viewH = h; rattraper() }
        }
        .overlay(EcouteMolette(peutDefiler: { dy in dy > 0 ? offset < -0.5 : offset > -maxOff + 0.5 },
                               onWheel: { dy in offset = clamp(offset + dy); startOffset = offset }))
        // Rien à défiler : rien à couper en haut ni en bas non plus, l'ombre de la pochette se tranchait net.
        // Avant la première mesure (`viewH` nul), on coupe au plus juste : l'instantané d'une carte longue ne déborde pas.
        .clipShape(CoupeElargie(lateral: 34, vertical: viewH > 0 && maxOff == 0 ? 34 : 0))
    }
}

/// La zone de coupe d'un `DragScroll`, élargie vers les marges de la carte : une ombre y finit, un contenu qui défile non.
private struct CoupeElargie: Shape {
    var lateral: CGFloat
    var vertical: CGFloat
    func path(in r: CGRect) -> Path { Path(r.insetBy(dx: -lateral, dy: -vertical)) }
}

private struct EcouteMolette: NSViewRepresentable {
    var peutDefiler: (CGFloat) -> Bool
    var onWheel: (CGFloat) -> Void

    func makeNSView(context: Context) -> WheelNSView {
        let v = WheelNSView()
        v.onWheel = onWheel
        v.peutDefiler = peutDefiler
        return v
    }

    func updateNSView(_ v: WheelNSView, context: Context) { v.onWheel = onWheel; v.peutDefiler = peutDefiler }
}

/// La zone que la molette fait défiler. Elle ne se laisse toucher que par un cran VERTICAL : clics, glissers et crans
/// horizontaux (fermeture, navigation) vont au contenu dessous. AppKit convertit bien son cadre à travers la mise à
/// l'échelle du mur.
final class WheelNSView: NSView {
    var onWheel: ((CGFloat) -> Void)?
    /// Le contenu peut-il encore avancer dans ce sens (`dy` de la molette) ? Lu par le retour à la molette d'une carte
    /// (`ZonesDeMolette`) : au bord, le geste suivant sort de la carte.
    var peutDefiler: ((CGFloat) -> Bool)?

    private static func vertical(_ e: NSEvent) -> Bool {
        e.type == .scrollWheel && e.scrollingDeltaY != 0 && abs(e.scrollingDeltaY) >= abs(e.scrollingDeltaX)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let e = NSApp.currentEvent, Self.vertical(e), super.hitTest(point) != nil,
              !zoneInterieureSous(e.locationInWindow) else { return nil }
        return self
    }

    override func scrollWheel(with e: NSEvent) {
        guard Self.vertical(e) else { super.scrollWheel(with: e); return }
        // Trackpad = points (précis) ; molette souris = « lignes » → on amplifie.
        onWheel?(e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 24)
    }

    /// Une zone défilante qui dépasse, posée dans le cadre de celle-ci, sous le pointeur : le cran est pour elle.
    private func zoneInterieureSous(_ point: NSPoint) -> Bool {
        guard let racine = window?.contentView else { return false }
        let cadre = convert(bounds, to: nil).insetBy(dx: -1, dy: -1)
        func cherche(_ v: NSView) -> Bool {
            if let zone = v as? NSScrollView, !zone.isHidden, let document = zone.documentView,
               document.frame.height > zone.contentView.bounds.height + 1 {
                let sien = zone.convert(zone.bounds, to: nil)
                if sien.contains(point), cadre.contains(sien) { return true }
            }
            return v.subviews.contains(where: cherche)
        }
        return cherche(racine)
    }
}
