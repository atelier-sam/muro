import SwiftUI
import MonitorEngine

// MARK: - L'aperçu du mur dans les Réglages
//
// La VRAIE `GrilleVue` (celle du mur : mêmes cartes, mêmes formes), réduite, sur un état de démonstration
// FICTIF (`ScenariosDemo`). Aucune donnée de la personne n'y passe : la fenêtre de Réglages se capture, se
// partage. Les placements sont ceux de la disposition de la personne, passés par les alertes de la situation
// choisie : changer une forme ou une case déplace les cartes sous les yeux, comme sur le mur.

struct ApercuMurVue: View {
    let p: Palette
    let d: DisplayState
    let placements: [Placement]
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    /// 0,72 par défaut : la zone de contenu du mur (912 × 364 pt) tient en 657 × 262 pt, avec ses cartes lisibles.
    /// La fenêtre de Réglages en prend moins (`ReglagesWidgetsVue.echelleApercu`) pour laisser de la place à l'éditeur.
    var echelle: CGFloat = ApercuMurVue.echelleParDefaut
    @Namespace private var ns

    static let echelleParDefaut: CGFloat = 0.72
    static let marge: CGFloat = 14

    var body: some View {
        let g = GeometrieGrille.mur
        GrilleVue(p: p, d: d, ns: ns, placements: placements, geometrie: g, modules: modules)
            .frame(width: g.zone.width, height: g.zone.height, alignment: .topLeading)
            .scaleEffect(echelle, anchor: .topLeading)
            .frame(width: g.zone.width * echelle, height: g.zone.height * echelle, alignment: .topLeading)
            .padding(Self.marge)
            .background(p.bg, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
            // L'aperçu se regarde : un clic ne doit ni ouvrir une carte ni lancer une action.
            .allowsHitTesting(false)
            .accessibilityLabel(L("Aperçu du mur"))
    }
}
