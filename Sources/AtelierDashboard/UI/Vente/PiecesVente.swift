// PiecesVente.swift
//
// Ce que la carte de fin d'essai et la page Licence partagent : le grand bouton, les phrases et les prix. Et la pastille de
// l'en-tête du mur, les quatre derniers jours.

import SwiftUI
import MonitorEngine

/// Le grand bouton de la maquette : plein (l'accent) ou doux (la surface profonde), sur toute la largeur.
struct StyleBoutonVente: ButtonStyle {
    let p: Palette
    var plein = true
    var police: CGFloat = 18

    @Environment(\.isEnabled) private var actif

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.sans(police, weight: .semibold))
            .foregroundStyle(plein ? .white : p.text)
            .lineLimit(1).fixedSize()
            .frame(maxWidth: .infinity)
            .padding(.vertical, police * 0.85).padding(.horizontal, police * 0.6)
            .background(plein ? p.accent : p.surfaceDeep, in: RoundedRectangle(cornerRadius: police * 0.83, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(!actif ? 0.5 : (configuration.isPressed ? 0.88 : 1))
            .animationMouvement(.petit, value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

@MainActor enum PhrasesVente {
    static func prix(_ euros: Int) -> String { Traduction.langue == .francais ? "\(euros)\u{00A0}€" : "€\(euros)" }

    /// Le même Mac après un changement de carte mère, ou un autre : la licence ne fait pas la différence, la phrase non plus.
    static var titreMacInconnu: String { L("Ta licence ne reconnaît pas ce Mac") }
    static var phraseMacInconnu: String {
        L("Entre ta clé pour ouvrir \(IdentiteProduit.courante.nomAffiche) ici. Tes cartes et tes réglages sont gardés.")
    }

    static func titreEssai(restants: Int) -> String {
        switch restants {
        case 0: L("Dernier jour d'essai")
        case 1: L("Encore 1 jour d'essai")
        default: L("Encore \(restants) jours d'essai")
        }
    }

    static func pastille(restants: Int) -> String {
        switch restants {
        case 0: L("Essai : dernier jour")
        case 1: L("Essai : 1 jour")
        default: L("Essai : \(restants) jours")
        }
    }

    /// « trois », « three » : le nombre de places d'une clé, en lettres.
    static func enLettres(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .spellOut
        f.locale = Traduction.locale
        return f.string(from: n as NSNumber) ?? "\(n)"
    }

    static func titrePlein(places: Int) -> String {
        places == 1 ? L("Cette clé est déjà sur un Mac") : L("Cette clé est déjà sur \(enLettres(places)) Mac")
    }

    static func placesDeLaCle(_ n: Int) -> String {
        n == 1 ? L("Cette clé marche sur un seul Mac. Libère celui-ci avant de le vendre ou de le donner.")
            : L("Une clé marche sur \(enLettres(n)) Mac. Libère celui-ci avant de le vendre ou de le donner.")
    }

    static func jour(_ date: Date) -> String {
        let f = DateFormatter()
        Traduction.regler(f, motif: "d MMMM")
        return f.string(from: date)
    }
}

/// Le menu de la barre : celui de l'app, ou celui de la fin d'essai.
struct MenuSelonLicence<Menu: View>: View {
    let licence: ModeleLicence?
    let reglages: (CibleReglages) -> Void
    @ViewBuilder let menu: () -> Menu

    var body: some View {
        if let licence, licence.murArrete { MenuFinEssai(licence: licence, reglages: reglages) } else { menu() }
    }
}

/// Le menu de la barre quand l'essai est terminé : quatre gestes, rien d'autre.
struct MenuFinEssai: View {
    let licence: ModeleLicence
    let reglages: (CibleReglages) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ligne(L("Acheter \(IdentiteProduit.courante.nomAffiche)"), "cart") { licence.acheter() }
            ligne(L("J'ai déjà une clé"), "key") { reglages(CibleReglages(.licence)) }
            Divider().padding(.vertical, 4)
            ligne(L("Réglages"), "gearshape") { reglages(.general) }
            ligne(L("Quitter"), "power") { NSApplication.shared.terminate(nil) }
        }
        .padding(8)
        .frame(width: 240)
        .background(.regularMaterial)
    }

    private func ligne(_ titre: String, _ symbole: String, _ geste: @escaping () -> Void) -> some View {
        Button(action: geste) {
            // Une largeur d'icône commune : les quatre libellés partent du même bord.
            HStack(spacing: 8) { Image(systemName: symbole).frame(width: 18); Text(verbatim: titre) }.font(.system(size: 13))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// « Essai : 3 jours », dans l'en-tête du mur. Toucher ouvre la page Licence.
struct PastilleEssai: View {
    let p: Palette
    let restants: Int

    /// Ce qu'elle retire à la rangée de raccourcis sur un canevas qui n'est pas la référence : deux boutons et leurs écarts.
    static let place: CGFloat = 112

    var body: some View {
        Button { ClicDock.ouvrirReglagesA?(CibleReglages(.licence)) } label: {
            HStack(spacing: 8) {
                Circle().fill(p.gold).frame(width: 10, height: 10)
                Text(verbatim: PhrasesVente.pastille(restants: restants))
                    .font(Typo.sans(15, weight: .semibold)).foregroundStyle(p.text).lineLimit(1)
            }
            .padding(.horizontal, 14).frame(height: 44)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct JoursDEssaiCle: EnvironmentKey { static let defaultValue: Int? = nil }

extension EnvironmentValues {
    /// Les jours d'essai qui restent, seulement quand l'en-tête doit le dire.
    var joursDEssai: Int? {
        get { self[JoursDEssaiCle.self] }
        set { self[JoursDEssaiCle.self] = newValue }
    }
}
