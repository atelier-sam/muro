import CoreGraphics
import Foundation

// Où est, MAINTENANT, l'endroit d'où une carte s'est ouverte (chantier « Animations de base », phase C).
//
// Le morph relie une carte à sa source : à l'ouverture le cadre de la source, à la FERMETURE le cadre qu'elle a à ce
// moment-là (la page peut avoir glissé, une tuile avoir changé de place, la source avoir disparu). Retenir le point
// touché à l'ouverture ne suffit donc pas : chaque source écrit son cadre ici quand il change, et le retire quand elle
// quitte l'arbre. Le registre généralise `BoutonAncre` (qui ne gardait que le centre, dans un `@State` de chaque bouton).
//
// PAS observé, exprès : un cadre qui bouge (un glissement de page l'écrit à chaque image) ne doit jamais redessiner
// quoi que ce soit. On le LIT au geste (ouvrir, fermer), c'est tout.
//
// Les cadres sont dans le repère du canevas (960 × 540, `coordinateSpace(name: "canvas")`).

/// Le cadre d'une source et le rayon de ses coins.
struct CadreSource: Equatable, Sendable {
    var cadre: CGRect
    /// `nil` : une capsule ou un rond (le rayon est la moitié du petit côté).
    var rayon: CGFloat?

    var rayonEffectif: CGFloat { rayon ?? min(cadre.width, cadre.height) / 2 }
}

@MainActor
final class RegistreSources {
    /// Plusieurs vues peuvent porter la même identité (un raccourci figure sur les trois pages qui ont une rangée) :
    /// une entrée par vue (`instance`), et la lecture prend celle qui est le plus À L'ÉCRAN.
    private var cadres: [SourceId: [UUID: CadreSource]] = [:]

    /// Le canevas : une source qui en sort (une page voisine du carrousel) n'est pas une source.
    var canevas = CGRect(origin: .zero, size: RepereCanevas.mur)

    /// Part minimale du cadre qui doit être dans le canevas pour que la source compte comme VUE.
    static let partVisibleMinimale: CGFloat = 0.9

    init() {}

    func poser(_ id: SourceId, instance: UUID, _ source: CadreSource) {
        cadres[id, default: [:]][instance] = source
    }

    func retirer(_ id: SourceId, instance: UUID) {
        cadres[id]?[instance] = nil
        if cadres[id]?.isEmpty == true { cadres[id] = nil }
    }

    /// Le cadre MESURÉ de la source, ou `nil` si elle n'existe pas, n'a pas de surface, ou n'est pas à l'écran. Un cadre
    /// périmé (la page qui le portait est partie) est rendu `nil` ICI, à la lecture : le retrait de la vue peut arriver
    /// après le geste de fermeture, et une carte ne doit pas viser une tuile qui n'est plus là.
    func cadre(de id: SourceId) -> CadreSource? {
        // Une carte du panneau de droite qui n'est plus montée (elle est passée à gauche) : sa tuile du mur la remplace.
        guard let candidates = cadres[id], !candidates.isEmpty else { return id.tuileDeRepli.flatMap(cadre(de:)) }
        let valides = candidates.values.compactMap { source -> (CadreSource, CGFloat)? in
            let c = source.cadre
            guard c.width > 1, c.height > 1, c.minX.isFinite, c.minY.isFinite, c.width.isFinite, c.height.isFinite
            else { return nil }
            let part = partVisible(c)
            return part >= Self.partVisibleMinimale ? (source, part) : nil
        }
        // Le plus visible ; à égalité, le plus à gauche (un ordre stable, pas celui du dictionnaire).
        return valides.max { a, b in
            a.1 != b.1 ? a.1 < b.1 : a.0.cadre.minX > b.0.cadre.minX
        }?.0
    }

    func estMesuree(_ id: SourceId) -> Bool { cadre(de: id) != nil }

    /// Le nombre d'entrées (tests : rien ne s'accumule quand les vues partent).
    var effectif: Int { cadres.values.reduce(0) { $0 + $1.count } }

    private func partVisible(_ c: CGRect) -> CGFloat {
        let dedans = c.intersection(canevas)
        guard !dedans.isNull, c.width * c.height > 0 else { return 0 }
        return (dedans.width * dedans.height) / (c.width * c.height)
    }
}
