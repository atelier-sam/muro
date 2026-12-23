import CoreGraphics

/// La géométrie de la pile de paroles, PURE et testée : où tombe chaque ligne pour une ligne active donnée, quelle
/// ligne est visible, dans quel état est chaque ligne. Lue par les DEUX formes de la pile, la forme SwiftUI
/// (`LyricsLignes`, captures et « Réduire les animations ») et la forme Core Animation (`ParolesCA`), pour qu'elles
/// montrent la même chose : un seul calcul du centrage, jamais deux copies qui divergent.
///
/// Une ligne a une hauteur NATURELLE (son texte, un ou deux retours à la ligne). La ligne active gagne une RESPIRATION
/// de `respiration` points au-dessus et au-dessous : sa boîte est plus haute, les voisines s'écartent d'autant.
enum PlanParolesCA {
    /// Espace entre deux lignes.
    static let ecart: CGFloat = 10
    /// Respiration de la ligne active (haut et bas), qui laisse la place du zoom.
    static let respiration: CGFloat = 8
    /// Zoom de la ligne active, ancré à son bord gauche (aucun mot qui saute : zéro reflow).
    static let echelleActive: CGFloat = 1.18
    /// Corps du texte d'une ligne.
    static let taillePolice: CGFloat = 24
    /// Hauteur supposée d'une ligne pas encore mesurée.
    static let hauteurParDefaut: CGFloat = 36
    /// Marge, au-delà de la vue, dans laquelle une ligne garde son image : le zoom et l'ombre débordent un peu.
    static let margeVisible: CGFloat = 60

    /// Opacité du texte selon l'état de la ligne.
    static let opaciteActive: Float = 1
    static let opaciteChantee: Float = 0.32
    static let opaciteAVenir: Float = 0.45
    /// Ombre douce de la ligne active (la teinte du texte).
    static let ombreOpacite: Float = 0.3
    static let ombreRayon: CGFloat = 7

    enum Etat: Equatable { case chantee, active, aVenir }

    static func etat(_ ligne: Int, active: Int) -> Etat {
        ligne == active ? .active : (ligne < active ? .chantee : .aVenir)
    }

    static func opacite(_ etat: Etat) -> Float {
        switch etat {
        case .active: opaciteActive
        case .chantee: opaciteChantee
        case .aVenir: opaciteAVenir
        }
    }

    static func echelle(_ etat: Etat) -> CGFloat { etat == .active ? echelleActive : 1 }
    static func ombre(_ etat: Etat) -> Float { etat == .active ? ombreOpacite : 0 }

    /// Les hauteurs de BOÎTE : la hauteur naturelle, plus la respiration (haut et bas) de la ligne active.
    static func boites(naturelles: [CGFloat], active: Int) -> [CGFloat] {
        naturelles.enumerated().map { i, h in i == active ? h + 2 * respiration : h }
    }

    /// Le décalage vertical de la pile qui CENTRE la ligne active dans une vue de hauteur `hauteurVue`, d'après les
    /// hauteurs NATURELLES (le texte seul). Avant la première ligne (`active < 0`), la première est DÉJÀ centrée : quand
    /// elle devient active elle ne monte pas, seuls son zoom et sa couleur changent (correctif du 24/11).
    /// Le calcul est `PlacementParoles`, celui aussi des paroles d'un gabarit (interligne et respiration qui varient) :
    /// un seul centrage, jamais deux copies qui divergent.
    static func decalage(naturelles: [CGFloat], active: Int, hauteurVue: CGFloat) -> CGFloat {
        PlacementParoles.decalage(active: active, hauteurs: naturelles, cadre: hauteurVue, interligne: ecart,
                                  respiration: respiration)
    }

    /// Le HAUT DU TEXTE de chaque ligne, dans le repère de la vue (y vers le bas), pile centrée sur `active`.
    static func hauts(naturelles: [CGFloat], active: Int, hauteurVue: CGFloat) -> [CGFloat] {
        let boites = boites(naturelles: naturelles, active: active)
        var y = decalage(naturelles: naturelles, active: active, hauteurVue: hauteurVue)
        var resultat: [CGFloat] = []
        resultat.reserveCapacity(boites.count)
        for i in boites.indices {
            resultat.append(y + (i == active ? respiration : 0))
            y += boites[i] + ecart
        }
        return resultat
    }

    /// Les lignes qui touchent la vue (agrandie de `margeVisible`) : les seules dont on garde une image. Une pile de
    /// soixante lignes n'en porte que six à dix à la fois.
    static func visibles(hauts: [CGFloat], naturelles: [CGFloat], hauteurVue: CGFloat) -> Set<Int> {
        var ensemble = Set<Int>()
        for i in hauts.indices where i < naturelles.count {
            let haut = hauts[i] - margeVisible, bas = hauts[i] + naturelles[i] + margeVisible
            if bas >= 0, haut <= hauteurVue { ensemble.insert(i) }
        }
        return ensemble
    }
}
