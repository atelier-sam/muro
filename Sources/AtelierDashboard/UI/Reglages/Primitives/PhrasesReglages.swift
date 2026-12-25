import SwiftUI

// MARK: - Les phrases d'une page (PLAN §1.10, D-R1, D-R3)
//
// Deux phrases que toutes les pages posent : une NOTE (muette, sous une ligne ou au pied d'une carte) et un PROBLÈME (un point
// ambre et une phrase ambre, jamais un fond : le seul fond d'ambre est celui de l'avis de la fiche). Les poser ici évite qu'une
// page choisisse son propre gris ou son propre orange.

/// Une phrase muette. Dans une carte, elle prend le retrait des lignes (`dansCarte`).
public struct NoteReglage: View {
    @Environment(\.jetonsReglages) private var j
    let texte: String
    var dansCarte = false

    public init(texte: String, dansCarte: Bool = false) { self.texte = texte; self.dansCarte = dansCarte }

    public var body: some View {
        Text(verbatim: texte).font(TypoReglages.sous).foregroundStyle(j.muet)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, dansCarte ? 18 : 0).padding(.vertical, dansCarte ? 10 : 0)
    }
}

/// Un problème : le point ambre, puis la phrase en ambre lisible. `erreur` : les deux en rouge, quand un geste vient d'être refusé sous une
/// ligne qui était déjà là en ambre.
public struct ProblemeReglage: View {
    @Environment(\.jetonsReglages) private var j
    let texte: String
    var dansCarte = false
    var erreur = false

    public init(texte: String, dansCarte: Bool = false, erreur: Bool = false) {
        self.texte = texte; self.dansCarte = dansCarte; self.erreur = erreur
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(erreur ? j.danger : j.ambre).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(verbatim: texte).font(TypoReglages.corps).foregroundStyle(erreur ? j.danger : j.ambre).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, dansCarte ? 18 : 0).padding(.vertical, dansCarte ? 10 : 0)
    }
}
