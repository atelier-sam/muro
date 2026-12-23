import Foundation

// Ce que la pastille de la barre des menus AFFICHE (●N/M et sa couleur), et rien d'autre — PUR, testé.
//
// Pourquoi une valeur à part (chantier CPU du 06/11) : le label lisait `StateStore.now`, qui avance
// chaque seconde pour faire vieillir la fraîcheur. Chaque seconde, SwiftUI invalidait donc le label,
// et AppKit réimprimait la pastille en image pour chaque écran (`NSStatusItem _updateReplicants`) :
// plus de la moitié du travail du fil principal (`sample` du 06/11), pour une pastille identique.
// `StateStore` recalcule cette valeur à chaque tick mais ne la republie que si elle CHANGE.
public struct PastilleMenu: Equatable, Sendable {
    public enum Teinte: Sendable, Equatable {
        /// Surveillance figée, aucune donnée, ou un service inconnu : on ne sait pas, jamais de faux vert.
        case neutre
        case rouge
        case orange
        case vert
    }

    public let teinte: Teinte
    public let ok: Int
    public let total: Int

    public init(teinte: Teinte, ok: Int, total: Int) {
        self.teinte = teinte; self.ok = ok; self.total = total
    }

    public static let vide = PastilleMenu(teinte: .neutre, ok: 0, total: 0)

    /// Même règle que l'ancien label : figée ou vide → neutre ; puis critique → rouge ; alerte →
    /// orange ; inconnu → neutre ; sinon vert. Une seule évaluation de `severity` par service.
    public static func calculer(services: [Service], surveillanceFigee: Bool, now: Date) -> PastilleMenu {
        let severites = services.map { $0.severity(now: now) }
        let ok = severites.filter { $0 == .nominal }.count
        let teinte: Teinte
        if surveillanceFigee || services.isEmpty { teinte = .neutre }
        else if severites.contains(.critical) { teinte = .rouge }
        else if severites.contains(.warning) { teinte = .orange }
        else if severites.contains(.unknown) { teinte = .neutre }
        else { teinte = .vert }
        return PastilleMenu(teinte: teinte, ok: ok, total: services.count)
    }
}
