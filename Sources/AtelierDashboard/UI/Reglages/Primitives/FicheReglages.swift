import SwiftUI

// MARK: - La fiche et la version (PLAN §1.10, D-R5, D-R8)
//
// La carte de droite de la planche : un nom en Playfair italique, d'où elle vient, la version en grand, ce qu'elle dit (avis,
// duo, dépliant) et ses gestes en bas. Plugins et Thèmes la posent tous les deux : même fiche, même version.

/// Une version, comme la liste et la fiche la montrent : chiffres alignés, 600. « Discret » pour ce qui n'a pas de version
/// (« non versionné »), « refus » (ambre) quand le manifeste ou le thème est refusé.
struct VersionReglage: View {
    enum Ton { case normal, discret, refus }

    @Environment(\.jetonsReglages) private var j
    let texte: String
    var ton: Ton = .normal
    var grande = false

    var body: some View {
        let couleur: Color = switch ton {
        case .normal: j.texte
        case .discret: j.discret
        case .refus: j.ambre
        }
        Text(verbatim: texte)
            .font(grande ? TypoReglages.grosChiffre : (ton == .discret ? Typo.inter(13, graisse: .medium, chiffresAlignes: true) : TypoReglages.version))
            .tracking(0.13)
            .foregroundStyle(couleur)
            .lineLimit(1)
    }
}

/// La fiche : `.carte.fiche` de la planche (22 / 22 / 20, 14 pt entre les blocs, les gestes tout en bas).
struct FicheReglage<Corps: View, Actions: View>: View {
    @Environment(\.jetonsReglages) private var j
    let titre: String
    /// Sous le nom : d'où vient la chose (12, muet).
    var origine: String? = nil
    /// La version en grand, et le mot qui l'accompagne (« installée »).
    var version: String? = nil
    var versionTon: VersionReglage.Ton = .normal
    var legende: String? = nil
    @ViewBuilder var corps: () -> Corps
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        CarteReglages(etire: true) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: titre).font(TypoReglages.titreFiche).foregroundStyle(j.texte)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    if let origine {
                        Text(verbatim: origine).font(Typo.inter(12)).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if version != nil || legende != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        if let version { VersionReglage(texte: version, ton: versionTon, grande: true) }
                        if let legende { Text(verbatim: legende).font(Typo.inter(12)).foregroundStyle(j.muet) }
                    }
                    .accessibilityElement(children: .combine)
                }
                corps()
                Spacer(minLength: 0)
                FlowReglage(espacement: 8) { actions() }
            }
            .padding(.top, 22).padding(.horizontal, 22).padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
