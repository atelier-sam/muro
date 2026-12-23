import SwiftUI

// Un texte qui CHANGE DE TAILLE en douceur, sans sauter (10/12 : « quand je mets en pause une musique, la page
// saute au niveau de l'affichage de l'heure »). L'heure de l'Ambient passait de 46 à 96 points d'un coup : une police ne
// s'interpole pas, SwiftUI pose la nouvelle taille à la première image, et tout ce qui est dessous (le jour, le bloc
// musique) saute de 60 points avec elle.
//
// POURQUOI une échelle et pas une taille de police animée : interpoler la police redessine le texte à une taille neuve à
// chaque image, et chaque taille neuve laisse un bitmap de plus dans le cache de glyphes de CoreGraphics (la fuite de la
// tâche #21, cf `ChiffreAnime.swift`). Ici le texte garde UNE police (la plus grande), rendue à `echelle` par un
// `scaleEffect` posé SOUS le `drawingGroup` de `chiffreAnime` : le GPU le rastérise net à chaque échelle, au repos comme
// pendant le passage. Ce cadre-ci annonce à la mise en page la taille À L'ÉCHELLE, interpolée dans la même transaction :
// ce qui suit glisse avec le texte au lieu de sauter.
//
// Usage (un seul enfant) :
//
//     CadreALEchelle(echelle: e) {
//         Text(heure).font(Typo.serif(96)).scaleEffect(e, anchor: .topLeading).chiffreAnime(heure)
//     }
//     .animationMouvement(jeton, value: e)
//
// L'enfant est posé à sa taille naturelle, ancré en haut à gauche : il déborde (transparent) en bas et à droite du cadre
// quand l'échelle est sous 1. Il ne reçoit donc pas de clic (`allowsHitTesting(false)` côté appelant si besoin).
struct CadreALEchelle: Layout {
    /// 1 = taille naturelle de l'enfant.
    var echelle: Double

    var animatableData: Double {
        get { echelle }
        set { echelle = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let enfant = subviews.first else { return .zero }
        return Self.taille(naturelle: enfant.sizeThatFits(.unspecified), echelle: echelle)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
    }

    /// La place prise : la taille naturelle à l'échelle (pur, testé).
    static func taille(naturelle: CGSize, echelle: Double) -> CGSize {
        CGSize(width: naturelle.width * echelle, height: naturelle.height * echelle)
    }
}
