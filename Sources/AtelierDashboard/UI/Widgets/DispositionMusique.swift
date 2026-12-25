import SwiftUI

// Le dessin de la transformation paroles ↔ lecteur : une mise en page dont l'avancement `p` est ANIMABLE (0 = lecteur,
// 1 = paroles). SwiftUI l'interpole image par image dans la transaction de la porte (`.ambientParoles`) ; à chaque image
// la mise en page relit le plan pur (`PlanDispositionMusique`) et pose chaque rôle à sa place du moment. Le rendu de chaque
// rôle (échelle, opacité, remontée) suit le MÊME avancement (`EffetRoleMusique`) : position et rendu ne se désaccordent
// jamais. Sous « Réduire les animations », `MusicBlock` ne fait pas voyager : deux dispositions figées en fondu.

/// Le rôle d'une sous-vue de `DispositionMusique`. Une sous-vue sans rôle n'est pas posée (elle ne se dessine pas).
private struct CleRoleMusique: LayoutValueKey {
    static let defaultValue: RoleMusique? = nil
}

extension View {
    /// Range la vue dans la disposition de l'Ambient musique, sous `role`, rendue à l'avancement `p` (la cible : SwiftUI
    /// interpole l'avancement de la mise en page et celui de ce rendu dans la même transaction).
    func roleMusique(_ role: RoleMusique, p: Double, debout: Bool = false) -> some View {
        modifier(EffetRoleMusique(role: role, p: p, debout: debout)).layoutValue(key: CleRoleMusique.self, value: role)
    }
}

/// Échelle (ancrée en haut à gauche : le point que la mise en page pose), opacité et remontée d'un rôle. Un rôle à moitié
/// effacé ne reçoit plus ni clic ni VoiceOver : la barre de progression invisible des paroles ne se laisse pas toucher.
private struct EffetRoleMusique: ViewModifier, @preconcurrency Animatable {
    let role: RoleMusique
    var p: Double
    let debout: Bool
    var animatableData: Double {
        get { p }
        set { p = newValue }
    }

    func body(content: Content) -> some View {
        let rendu = PlanDispositionMusique.rendu(role, p: p, debout: debout)
        content
            .scaleEffect(rendu.echelle, anchor: .topLeading)
            .offset(y: rendu.decalage)
            .opacity(rendu.opacite)
            .allowsHitTesting(rendu.opacite > 0.5)
            .accessibilityHidden(rendu.opacite < 0.5)
    }
}

struct DispositionMusique: Layout {
    var p: Double
    var debout = false
    var animatableData: Double {
        get { p }
        set { p = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        Self.taille(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = Self.plan(taille: bounds.size, subviews: subviews, debout: debout)
        for vue in subviews {
            guard let role = vue[CleRoleMusique.self] else { continue }
            let placement = plan.placement(role, p: p)
            vue.place(at: CGPoint(x: bounds.minX + placement.origine.x, y: bounds.minY + placement.origine.y),
                      anchor: .topLeading,
                      proposal: ProposedViewSize(width: placement.largeurProposee, height: placement.hauteurProposee))
        }
    }

    /// La place du bloc : celle qu'on lui propose (il remplit la scène sous la barre), sa taille idéale sinon. Une
    /// proposition infinie (une pile qui sonde la souplesse de ses enfants) reçoit l'idéale, jamais l'infini.
    static func taille(_ proposal: ProposedViewSize) -> CGSize {
        func finie(_ v: CGFloat?, _ defaut: CGFloat) -> CGFloat {
            guard let v, v.isFinite else { return defaut }
            return max(0, v)
        }
        return CGSize(width: finie(proposal.width, PlanDispositionMusique.largeurIdeale),
                      height: finie(proposal.height, PlanDispositionMusique.hauteurIdeale))
    }

    /// Mesure chaque texte à la largeur de SA disposition, puis rend le plan. Le titre du lecteur est mesuré en dernier :
    /// la hauteur qu'on lui laisse dépend de tout le reste de la colonne (`hauteurMaxTitreLecteur`).
    private static func plan(taille: CGSize, subviews: Subviews, debout: Bool) -> PlanDispositionMusique {
        var vues: [RoleMusique: LayoutSubview] = [:]
        for vue in subviews { if let role = vue[CleRoleMusique.self] { vues[role] = vue } }
        let largeurs = PlanDispositionMusique(taille: taille, debout: debout)
        func mesure(_ role: RoleMusique, largeur: CGFloat?, hauteur: CGFloat? = nil) -> CGSize {
            vues[role]?.sizeThatFits(ProposedViewSize(width: largeur, height: hauteur)) ?? .zero
        }
        var m = PlanDispositionMusique.Mesures()
        m.badge = mesure(.badge, largeur: nil)
        m.titreParoles = mesure(.titreParoles, largeur: largeurs.largeurIdentite)
        m.artisteLecteur = mesure(.artisteLecteur, largeur: largeurs.largeurColonneLecteur)
        m.artisteParoles = mesure(.artisteParoles, largeur: largeurs.largeurIdentite)
        m.progression = mesure(.progression, largeur: largeurs.largeurColonneLecteur).height
        m.playlist = vues[.playlist] == nil ? nil : mesure(.playlist, largeur: largeurs.largeurColonneLecteur).height
        m.commandes = mesure(.commandes, largeur: largeurs.largeurColonneLecteur).height
        m.reserveTitre = mesure(.reserveTitre, largeur: largeurs.largeurIdentite).height
        let sansTitre = PlanDispositionMusique(taille: taille, mesures: m, debout: debout)
        m.titreLecteur = mesure(.titreLecteur, largeur: largeurs.largeurColonneLecteur,
                                hauteur: sansTitre.hauteurMaxTitreLecteur)
        return PlanDispositionMusique(taille: taille, mesures: m, debout: debout)
    }
}
