// IconeRaccourciVue.swift
//
// Le pictogramme d'un raccourci (icône de l'application ou symbole SF) et la mesure d'un libellé dans la
// police du mur. Servent la carte « … » (`RaccourcisCarte`) et la rangée de l'en-tête (`RangeeRaccourcis`).

import SwiftUI
import AppKit

/// L'icône d'un raccourci : celle de l'application (NSWorkspace), ou un symbole SF.
struct IconeRaccourciVue: View {
    let p: Palette
    let icone: Icone
    let cote: CGFloat
    var absente: Bool = false
    var applications: ApplicationsInstallees = .partage

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            fond
                .frame(width: cote, height: cote)
                .saturation(absente ? 0 : 1)
                .opacity(absente ? 0.45 : 1)
            if absente {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: max(12, cote * 0.3)))
                    .foregroundStyle(p.gold)
                    .offset(x: 3, y: 3)
            }
        }
        .frame(width: cote, height: cote)
    }

    @ViewBuilder private var fond: some View {
        switch icone {
        case .app(let id):
            if let image = applications.icone(id) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                // Application introuvable : l'icône générique d'une application manquante.
                symbole("questionmark.app.dashed")
            }
        case .symbole(let nom):
            symbole(nom)
        }
    }

    private func symbole(_ nom: String) -> some View {
        Image(systemName: nom)
            .font(.system(size: cote * 0.46, weight: .semibold))
            .foregroundStyle(p.accent)
            .frame(width: cote, height: cote)
            .background(p.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: cote * 0.24))
    }
}

// MARK: - Mesure d'un libellé (la police réelle du mur)

enum LibelleRaccourci {
    /// Largeur d'un texte dans la police du mur, avec 4 % de marge : le plan promet des lignes qui tiennent,
    /// SwiftUI ne doit jamais avoir à replier ni tronquer un mot de plus.
    static func largeur(_ texte: String, taille: CGFloat) -> CGFloat {
        let police = (Fonts.registered ? NSFont(name: "Inter", size: taille) : nil)
            ?? NSFont.systemFont(ofSize: taille, weight: .medium)
        return ceil((texte as NSString).size(withAttributes: [.font: police]).width * 1.04)
    }
}
