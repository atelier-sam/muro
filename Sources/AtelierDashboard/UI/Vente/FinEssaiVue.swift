// FinEssaiVue.swift
//
// La carte qui prend la place du mur quand l'essai est terminé. Derrière elle, flous, les emplacements du mur que la personne a
// rangé : des formes, jamais leur contenu. Météo, agenda et plugins continuent d'être relus derrière la carte, exprès : dès
// l'achat, le mur revient à jour. Une disposition en largeur, une en hauteur.

import SwiftUI
import MonitorEngine

/// Le mur, ou la carte de fin à sa place. Le mur est DÉMONTÉ (avec sa molette et ses touches) : son rangement et ses données
/// restent dans leurs modèles, il revient tel quel, par le même ressort que la carte qui part.
struct MurOuFin<Fin: View, Mur: View>: View {
    let arrete: Bool
    @ViewBuilder let fin: () -> Fin
    @ViewBuilder let mur: () -> Mur

    var body: some View {
        ZStack {
            if arrete { fin().apparition(.remontee()) } else { mur().apparition(.fondu) }
        }
        .porte(.finEssai, value: arrete)
    }
}

/// Le mur suit la licence : c'est ici, et nulle part ailleurs, que la fin de l'essai le remplace. Sans modèle (un produit qui
/// ne se vend pas), le mur, toujours.
struct MurSelonLicence<Mur: View>: View {
    let p: Palette
    let licence: ModeleLicence?
    let page: () -> AffichageMur.Page
    @ViewBuilder let mur: () -> Mur

    var body: some View {
        MurOuFin(arrete: licence?.murArrete ?? false) {
            if let licence {
                FinEssaiVue(p: p, licence: licence, page: page(), aUneCle: { ClicDock.ouvrirReglagesA?(CibleReglages(.licence)) })
            }
        } mur: { mur() }
        .environment(\.joursDEssai, licence?.pastille)
    }
}

struct FinEssaiVue: View {
    let p: Palette
    let licence: ModeleLicence
    /// La première page du mur : ses emplacements seulement.
    let page: AffichageMur.Page
    let aUneCle: () -> Void

    @Environment(\.planCanevas) private var plan

    private var debout: Bool { plan.enHauteur }

    var body: some View {
        ZStack {
            FondFinEssai(p: p, page: page)
            Group {
                if debout {
                    VStack(alignment: .leading, spacing: 44) { texte; achat }.padding(.horizontal, 40)
                } else {
                    HStack(spacing: 56) {
                        texte.frame(maxWidth: .infinity, alignment: .leading)
                        achat.frame(width: 356)
                    }
                    .padding(.horizontal, 72)
                    .frame(maxWidth: 1040)
                }
            }
        }
        .frame(width: plan.canevas.width, height: plan.canevas.height)
        .clipped()
    }

    private var texte: some View {
        VStack(alignment: .leading, spacing: debout ? 20 : 16) {
            // Espace insécable : « Mac » ne reste jamais seul sur sa ligne.
            Text(titre.replacingOccurrences(of: " Mac", with: "\u{00A0}Mac"))
                .font(Typo.sans(debout ? 56 : 46, weight: .semibold)).tracking(debout ? -1.4 : -1.15)
                .foregroundStyle(p.text)
                .accessibilityAddTraits(.isHeader)
            Text(paragraphe)
                .font(Typo.sans(debout ? 27 : 19)).lineSpacing(debout ? 7 : 5)
                .foregroundStyle(FondFinEssai.paragraphe(p))
                .frame(maxWidth: debout ? nil : 340, alignment: .leading)
            if licence.retiree {
                BoutonDeCle(titre: L("M'écrire"), echelle: debout ? 1.9 : 1.25) { licence.ecrire() }
                    .environment(\.jetonsReglages, JetonsReglages(palette: p))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    var titre: String { licence.dUnAutreMac ? PhrasesVente.titreMacInconnu : L("Ton mur t'attend.") }

    var paragraphe: String {
        if licence.dUnAutreMac { return PhrasesVente.phraseMacInconnu }
        if licence.retiree {
            return L("La licence de ce Mac n'est plus valable. Si c'est une erreur, écris-moi. Tes cartes et tes réglages sont gardés.")
        }
        return debout ? L("Les 14 jours d'essai sont passés. Tes cartes et tes réglages sont gardés.")
            : L("Les 14 jours d'essai sont passés. Tes cartes et tes réglages sont gardés, exactement comme tu les as laissés.")
    }

    @ViewBuilder private var prix: some View {
        Text(verbatim: PhrasesVente.prix(licence.vente.prix))
            .font(Typo.number(debout ? 84 : 64)).tracking(debout ? -3.4 : -2.5).foregroundStyle(p.text).fixedSize()
        Text(L("une seule fois")).font(Typo.sans(debout ? 27 : 17, weight: .medium)).foregroundStyle(p.textMuted).fixedSize()
    }

    private func boutonAchat(plein: Bool) -> some View {
        Button(L("Acheter \(IdentiteProduit.courante.nomAffiche)")) { licence.acheter() }
            .buttonStyle(StyleBoutonVente(p: p, plein: plein, police: debout ? 28 : 18))
    }

    private func boutonCle(_ titre: String, plein: Bool) -> some View {
        Button(titre, action: aUneCle).buttonStyle(StyleBoutonVente(p: p, plein: plein, police: debout ? 28 : 18))
    }

    private var achat: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Debout, ou trop étroit pour les deux : « une seule fois » passe entier sous le prix.
            if debout {
                VStack(alignment: .leading, spacing: 8) { prix }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { prix }
                    VStack(alignment: .leading, spacing: 8) { prix }
                }
            }
            // Qui a déjà payé, licence inconnue ici, entre d'abord sa clé ; racheter reste possible, en second.
            if licence.dUnAutreMac {
                boutonCle(L("Entrer ma clé"), plein: true).padding(.top, debout ? 22 : 14)
                boutonAchat(plein: false).padding(.top, debout ? 16 : 10)
            } else {
                boutonAchat(plein: true).padding(.top, debout ? 22 : 14)
                boutonCle(L("J'ai déjà une clé"), plein: false).padding(.top, debout ? 16 : 10)
            }
            Text(debout ? L("Trois Mac, à vie, mises à jour comprises.")
                        : L("Trois Mac, à vie, mises à jour comprises. Remboursé sous 14 jours si ça ne va pas."))
                .font(Typo.sans(debout ? 24 : 15)).lineSpacing(debout ? 6 : 4).foregroundStyle(p.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, debout ? 22 : 14)
        }
        .padding(debout ? 36 : 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        // L'ombre est celle de la carte seule : posée sur l'ensemble, chaque texte et chaque bouton aurait la sienne.
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous).fill(p.surface)
                .shadow(color: p.estClair ? p.ombre.opacity(0.12) : .clear, radius: 25, y: 18)
        }
    }
}

/// Le mur flou derrière le texte : ses emplacements (dans l'encre pâle du thème : la surface d'une carte se perdait
/// dans le voile, le mur semblait vide au-delà de la musique), la pochette à la place de la musique, puis un voile de la couleur du fond.
struct FondFinEssai: View {
    let p: Palette
    let page: AffichageMur.Page
    var pochette = AnyShapeStyle(LinearGradient(
        stops: [.init(color: Color(hex: "3b2a55"), location: 0), .init(color: Color(hex: "c25a6a"), location: 0.6),
                .init(color: Color(hex: "f0a35e"), location: 1)], startPoint: .topLeading, endPoint: .bottomTrailing))

    static let opacite = 0.5, voile = 0.72

    var body: some View {
        p.bg
            // Un `Canvas` : le flou est peint une fois avec le dessin, aucun filtre ne tourne ensuite.
            .overlay {
                Canvas { contexte, taille in
                    contexte.opacity = Self.opacite
                    contexte.addFilter(.saturation(0.8))
                    contexte.addFilter(.blur(radius: 22))
                    // La place de la grille sous l'en-tête du mur (`DashboardScene`) : marge 24, en-tête 96, écart 16.
                    let origine = CGPoint(x: (taille.width - page.grille.zone.width) / 2, y: 136)
                    contexte.drawLayer { couche in
                        for placement in page.placements {
                            let cadre = page.grille.cadre(placement).offsetBy(dx: origine.x, dy: origine.y)
                            couche.fill(Path(roundedRect: cadre, cornerRadius: Radius.widget),
                                        with: placement.ref == .natif(.spotify) ? .style(pochette) : .color(p.textDim))
                        }
                    }
                }
            }
            .overlay(p.bg.opacity(Self.voile))
            .accessibilityHidden(true)
    }

    /// L'encre du paragraphe : le texte secondaire (à mi-chemin du texte en clair, comme la maquette), renforcé jusqu'à tenir 4,5:1
    /// sur ce fond, que la pochette soit noire ou blanche. Entre les deux, toute image tient.
    static func paragraphe(_ p: Palette) -> Color {
        // Au calcul la pochette pèse 14 % ; le rendu réel en laisse passer jusqu'à 17 (mesuré, pochette blanche en sombre).
        let part = 0.22
        let fonds = [Color.black, .white].map { p.bg.entre($0, part) }
        var t = p.estClair ? 0.5 : 0
        while t < 1 {
            let encre = p.textMuted.entre(p.text, t)
            if fonds.allSatisfy({ JetonsReglages.contraste(encre, $0) >= JetonsReglages.plancherTexte }) { return encre }
            t += 0.05
        }
        return p.text
    }
}
