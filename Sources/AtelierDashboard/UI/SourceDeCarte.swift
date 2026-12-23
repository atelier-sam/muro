import SwiftUI

// Une vue qui peut ouvrir une carte plein cadre déclare ici où elle est (chantier « Animations de base », phase C).
//
// `.sourceDeCarte(id)` écrit le cadre de la vue, dans le repère du canevas, au registre (`RegistreSources`) à chaque fois
// qu'il change, et le retire quand la vue quitte l'arbre. Le morph le LIT au geste : à l'ouverture pour partir de la
// source, à la fermeture pour y revenir À SA POSITION DU MOMENT (la page a pu glisser).
//
// Ce modificateur généralise `BoutonAncre` (qui ne mesurait que le centre, dans l'état de chaque bouton) : une seule
// primitive pour les tuiles du mur, la pastille du serveur, les raccourcis, « Tous les projets », les tuiles d'agents.
//
// Rien d'observé : l'écriture au registre n'invalide aucune vue (un glissement de page l'écrit à chaque image).

private struct RegistreSourcesKey: EnvironmentKey {
    /// Sans registre (cartes de capture, tests de vues isolées) : la source n'est pas mesurée, la carte se contente du
    /// point touché.
    static let defaultValue: RegistreSources? = nil
}

extension EnvironmentValues {
    var registreSources: RegistreSources? {
        get { self[RegistreSourcesKey.self] }
        set { self[RegistreSourcesKey.self] = newValue }
    }
}

private struct SourceDeCarte: ViewModifier {
    let id: SourceId
    let rayon: CGFloat?
    @Environment(\.registreSources) private var registre
    /// Une entrée par vue : un raccourci figure sur les trois pages qui ont une rangée.
    @State private var instance = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("canvas")) }) { cadre in
                registre?.poser(id, instance: instance, CadreSource(cadre: cadre, rayon: rayon))
            }
            .onDisappear { registre?.retirer(id, instance: instance) }
    }
}

extension View {
    /// Cette vue est un endroit d'où une carte s'ouvre. `rayon` : celui de ses coins ; `nil` pour une capsule ou un rond
    /// (la moitié du petit côté).
    /// `package` depuis P2d (les tuiles de la page Agents, module privé des sessions).
    public func sourceDeCarte(_ id: SourceId, rayon: CGFloat? = nil) -> some View {
        modifier(SourceDeCarte(id: id, rayon: rayon))
    }
}
