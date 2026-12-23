import SwiftUI

// MARK: - Le bouton de scène peint à ses couleurs (V1.7 bis)
//
// Un bouton « Soirée » qui a les couleurs de la soirée dit ce qu'il va faire avant qu'on le touche. Les couleurs viennent de
// `CouleursScene` (déclarées, mémorisées, sinon aucune : le bouton reste celui d'avant). Ici ne vit que le DESSIN :
//  - la maille (3 × 3 couleurs, `CouleursScene.maille`) en dégradé maillé, ou en dégradé linéaire sous macOS 14 (le paquet cible
//    macOS 14, `MeshGradient` demande 15) ;
//  - au repos la maille est ATTÉNUÉE sur le fond du bouton ; active (l'onde de la scène l'a dévoilée), elle est pleine et le
//    bouton porte une lueur dans sa couleur la plus vive ;
//  - la lueur est un rectangle flouté STATIQUE dont seule l'opacité change : jamais de flou recalculé, jamais de boucle.
// Tout est dérivé du remplissage de la scène (0 à 1, déjà animé par le ressort `carte`) : rien ici n'anime de lui-même, hors le
// fondu des couleurs quand la mémoire en apprend de nouvelles (jeton `fondu`).

/// La maille de neuf couleurs d'un bouton, rognée par celui qui l'appelle.
struct MailleScene: View {
    /// Neuf teintes, ligne par ligne (`CouleursScene.maille`) ; vide : rien n'est peint.
    let maille: [TeinteLampe]

    private static let points: [SIMD2<Float>] = [
        [0, 0], [0.5, 0], [1, 0],
        [0, 0.5], [0.5, 0.5], [1, 0.5],
        [0, 1], [0.5, 1], [1, 1],
    ]

    var body: some View {
        Group {
            if maille.count == 9 {
                if #available(macOS 15.0, *) {
                    MeshGradient(width: 3, height: 3, points: Self.points, colors: maille.map(\.couleur))
                } else {
                    LinearGradient(colors: [maille[0].couleur, maille[4].couleur, maille[8].couleur],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            } else {
                Color.clear
            }
        }
        .animationMouvement(.fondu, value: maille)
    }
}

/// Le fond d'un bouton de scène peint : la maille au repos (atténuée), la maille pleine dans le rond que l'onde dévoile.
struct FondBoutonScenePeint: View {
    let maille: [TeinteLampe]
    let claire: Bool
    /// Le rond de l'onde : son centre et son rayon dans le repère du bouton.
    let centre: CGPoint
    let rayon: CGFloat
    let taille: CGSize

    var body: some View {
        ZStack {
            MailleScene(maille: maille).opacity(CouleursScene.opaciteRepos(claire: claire))
            MailleScene(maille: maille)
                .mask(alignment: .topLeading) {
                    Circle()
                        .frame(width: 2 * rayon, height: 2 * rayon)
                        .offset(x: centre.x - rayon, y: centre.y - rayon)
                        .frame(width: taille.width, height: taille.height, alignment: .topLeading)
                }
        }
        .frame(width: taille.width, height: taille.height)
    }
}

/// La lueur d'un bouton actif : le bouton lui-même, flouté, dans sa couleur la plus vive. Statique ; seule son opacité (le
/// remplissage de la scène) bouge.
struct LueurBoutonScene: View {
    let teinte: TeinteLampe
    let forme: RoundedRectangle
    /// 0 (éteinte) à 1 (pleine).
    let force: Double

    var body: some View {
        forme.fill(teinte.couleur)
            .blur(radius: CouleursScene.rayonLueur)
            .opacity(CouleursScene.opaciteLueur * min(max(force, 0), 1))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .animationMouvement(.fondu, value: teinte)
    }
}
