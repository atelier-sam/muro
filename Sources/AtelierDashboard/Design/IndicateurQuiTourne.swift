// IndicateurQuiTourne.swift
//
// L'attente « en cours » de l'app : un arc dans la couleur qu'on lui donne, qui tourne. Né dans le résumé du réveil
// (Scenes.swift), partagé depuis le 25/11 avec le rond ⊕ de la conversation jetable : le `ProgressView` de macOS
// ignore `tint` et restait gris pâle sur le fond terracotta, illisible à 90 cm. Une même attente, un même visage.

import SwiftUI

/// Un arc qui tourne, immobile sous « Réduire les animations » (`rotationContinue`). Quelques secondes à l'écran
/// seulement (une ouverture, un chargement) : jamais une animation de fond.
/// `package` depuis P2d (le rond ⊕ de la page Agents, module privé des sessions).
public struct IndicateurQuiTourne: View {
    let couleur: Color
    /// Diamètre de l'arc ; le trait suit (2,5 pt à 16 pt de diamètre).
    var diametre: CGFloat = 16

    public init(couleur: Color, diametre: CGFloat = 16) { self.couleur = couleur; self.diametre = diametre }

    public var body: some View {
        Circle().trim(from: 0, to: 0.7)
            .stroke(couleur, style: StrokeStyle(lineWidth: max(2.5, diametre * 2.5 / 16), lineCap: .round))
            .frame(width: diametre, height: diametre)
            .rotationContinue(periode: 0.9)
    }
}
