import AppKit
import Observation
import SwiftUI

// Une vue qui doit échapper à la mise à l'échelle du mur (une vue web : un écran distant, un appareil de test) se pose
// ICI, hors du canevas 960 × 540 que `RootView` agrandit (`scaleEffect`). Sous cette échelle, une vue AppKit imbriquée
// lirait les points de la souris au mauvais endroit (cf `DragScroll`) et dessinerait moins net. La couche reçoit
// l'échelle et la taille de l'écran : elle agrandit elle-même ses textes.
//
// Une seule à la fois. Tant qu'elle est là, ce qui se tape ou se roule va à elle : ni la molette ni le clavier ne changent
// de page ni ne ferment la carte (`WheelNav`, `KeyNav`, Échap de `RootView`) ; les boutons latéraux de la souris et le
// bouton « Retour » remontent d'UN niveau (`retour`).

@MainActor
@Observable
public final class PleinCadreNatif {
    public static let partage = PleinCadreNatif()

    struct Surface {
        let porteur: UUID
        let retour: @MainActor () -> Void
        let contenu: @MainActor (CGFloat) -> AnyView
    }

    private(set) var surface: Surface?

    /// Des vues natives posées DANS la page (les appareils côte à côte), hors échelle elles aussi, mais qui ne prennent
    /// ni la molette, ni le clavier, ni « Retour » : elles ne couvrent que leurs cases. Effacées tant qu'une surface est là.
    private(set) var incrustation: (porteur: UUID, contenu: @MainActor (CGFloat) -> AnyView)?

    public init() {}

    public func incruster(_ porteur: UUID, contenu: @escaping @MainActor (CGFloat) -> AnyView) {
        incrustation = (porteur, contenu)
    }

    public func desincruster(_ porteur: UUID) {
        guard incrustation?.porteur == porteur else { return }
        incrustation = nil
    }

    public var ouvert: Bool { surface != nil }

    /// Pose (ou remplace) la surface de `porteur`. `contenu` reçoit l'échelle du mur.
    public func poser(_ porteur: UUID, retour: @escaping @MainActor () -> Void,
                       contenu: @escaping @MainActor (CGFloat) -> AnyView) {
        surface = Surface(porteur: porteur, retour: retour, contenu: contenu)
    }

    /// Retire la surface de `porteur` : jamais celle d'un autre (une page qui disparaît après qu'une autre a posé).
    public func retirer(_ porteur: UUID) {
        guard surface?.porteur == porteur else { return }
        surface = nil
    }

    /// RETOUR d'un niveau : ferme la surface. `false` s'il n'y en a pas (le retour est alors pour la carte).
    @discardableResult
    func retour() -> Bool {
        guard let s = surface else { return false }
        surface = nil
        s.retour()
        return true
    }
}

/// La couche que `RootView` pose au-dessus de son canevas, à la taille que celui-ci occupe à l'écran. `visible` : la
/// carte est ouverte et rien d'autre ne couvre le mur (fermée ou en train de se fermer, la surface est retirée de l'arbre
/// et ce qu'elle tenait est détruit).
struct CouchePleinCadre: View {
    let modele: PleinCadreNatif
    let echelle: CGFloat
    var canevas: CGSize = RepereCanevas.mur
    let visible: Bool

    var body: some View {
        ZStack {
            if visible, modele.surface == nil, let i = modele.incrustation {
                i.contenu(echelle)
                    .frame(width: canevas.width * echelle, height: canevas.height * echelle,
                           alignment: .topLeading)
                    .apparition(.fondu)
            }
            if visible, let s = modele.surface {
                s.contenu(echelle)
                    .frame(width: canevas.width * echelle, height: canevas.height * echelle)
                    .apparition(.fondu)
            }
        }
        .animationMouvement(.fondu, value: visible && modele.ouvert)
        .animationMouvement(.fondu, value: visible && modele.incrustation != nil)
    }
}
