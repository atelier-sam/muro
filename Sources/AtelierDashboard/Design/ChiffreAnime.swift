import SwiftUI

// Le défilement des chiffres (`.contentTransition(.numericText())`), sans la fuite de glyphes.
//
// POURQUOI cette primitive existe (tâche #21, AtelierDashboard à 24 Go de RAM le 09/11) : un chiffre qui change sous
// `.numericText()` est interpolé IMAGE PAR IMAGE pendant toute la transition, et SwiftUI dessine ces images de texte
// avec CoreGraphics sur le PROCESSEUR (`CGDrawingLayer.draw` → `RBInterpolatedDisplayListContents` →
// `CGGlyphBuilderLockBitmaps`). Chaque image interpolée a une taille et une position de glyphe qu'aucune autre n'a :
// CoreGraphics en garde un bitmap de plus dans son cache (« Malloc Small », blocs de 2 560 octets), image après
// image, jusqu'à ce qu'il se purge en dents de scie (la sonde de l'app l'a vu : 25 à 30 Mo/min jusqu'à ~500 Mo).
//
// Mesuré au banc (`FuiteGlyphesTemoinTests`, vraies vues, fenêtre réelle, empreinte `phys_footprint`, 40 s, un
// processus par vue), SANS puis AVEC `.drawingGroup()` :
//   - pastille CPU/RAM du serveur, mise à jour chaque seconde : +112 Mo (CPU 105 %) puis +0 Mo (CPU 24 %) ;
//   - temps écoulé du bloc musique, chaque seconde : +165 Mo (CPU 101 %) puis +0,4 Mo (CPU 32 %) ;
//   - six compteurs d'une seconde : +62 Mo (CPU 102 %) puis +1 Mo (CPU 28 %) ; la même chose sous
//     `.contentTransition(.identity)` : plat (22 → 22 Mo, CPU 32 %).
// `.compositingGroup()` n'y change rien (+59 Mo/min) : il groupe, il ne change pas le chemin de dessin.
// `.drawingGroup()` si : le sous-arbre est rastérisé par le GPU (Metal), le processeur ne dessine plus de glyphe
// et le cache de CoreGraphics ne reçoit plus rien. La transition reste celle d'Apple, les chiffres défilent
// (`ChiffreAnimeRenduTests.testLaTransitionDefileToujours`).
//
// CE QUI CHANGE À L'ÉCRAN, mesuré (`ChiffreAnimeRenduTests`) : la géométrie ne bouge pas (bords de l'encre à
// ≤ 2 px près, aucun rognage, ligne de base et `Spacer` intacts) ; le bord des glyphes n'est pas rastérisé
// pareil (CoreGraphics épaissit un peu le texte clair sur fond sombre, Metal non) : masse d'encre de -3,3 % à
// +3,2 % selon la forme, jamais au pixel près.
//
// RÈGLE (AGENTS.md) : jamais de `.contentTransition(.numericText())` brut dans `Sources/` ; passer par ce fichier.
// `ChiffreAnimeGardeTests` le vérifie dans les sources, `FuiteGlyphesTemoinTests` le mesure à l'exécution.
//
// « Réduire les animations » (`\.mouvementReduit`) : le chiffre ne défile plus, il se fond (`.opacity`, 0,15 s). Jamais
// d'échelle continue sur un texte avec effet : ce fichier est la SEULE porte d'un texte qui s'anime en valeur.
extension View {

    /// Un chiffre qui défile quand `valeur` change, en `duree` secondes (par défaut la durée du jeton `fondu`). À poser
    /// sur le `Text` (ou le groupe de textes) qui porte le chiffre, à la place de
    /// `.contentTransition(.numericText()).animation(…, value:)`. La durée reste un paramètre : les bancs de fuite et de
    /// rendu (`FuiteGlyphesTemoinTests`, `ChiffreAnimeRenduTests`) la fixent pour comparer deux rastériseurs.
    /// `package` depuis P2d (la tuile Agents, module privé des sessions), comme `chiffreDefilant`.
    public func chiffreAnime<V: Equatable>(_ valeur: V, duree: Double = Mouvement.Jeton.fondu.duree) -> some View {
        modifier(ChiffreAnime(valeur: valeur, duree: duree))
    }

    /// Un chiffre qui défile avec l'animation que lui passe le parent (`Mouvement.changer`, `.animationMouvement` en
    /// amont), sans animation propre. Même rastérisation GPU que `chiffreAnime`.
    public func chiffreDefilant() -> some View {
        modifier(ChiffreDefilant())
    }
}

private struct ChiffreAnime<V: Equatable>: ViewModifier {
    let valeur: V
    let duree: Double
    @Environment(\.mouvementReduit) private var reduit
    /// Le carrousel garde les QUATRE pages montées, et chaque image d'une animation SwiftUI repasse TOUT l'arbre : un
    /// chiffre qui défile sur une page qu'on ne regarde pas (ou app occultée) coûte autant que sur celle qu'on regarde
    /// (`PagesVivantes`). Hors page vivante le chiffre change d'un coup, sans défilement : personne ne le voit.
    @Environment(\.animationsVivantes) private var vivantes

    func body(content: Content) -> some View {
        content
            .contentTransition(reduit ? .opacity : .numericText())
            .animation(vivantes ? Mouvement.courbe(duree: duree, reduit: reduit) : nil, value: valeur)
            .drawingGroup()
    }
}

private struct ChiffreDefilant: ViewModifier {
    @Environment(\.mouvementReduit) private var reduit

    func body(content: Content) -> some View {
        content
            .contentTransition(reduit ? .opacity : .numericText())
            .drawingGroup()
    }
}
