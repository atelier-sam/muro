import SwiftUI

/// La phrase complète de l'état du flux, en tête de la carte Services : ce que l'ancien bandeau du Dashboard disait (l'icône
/// de la cause, le titre, la phrase, y compris ce que le moteur dit de la relance du Mac), à l'endroit où l'on arrive en
/// touchant la pastille des services de l'en-tête. Rien n'est coupé : la carte est pleine page, la phrase passe à la ligne
/// au lieu de se tronquer sur une ligne comme dans le bandeau.
///
/// Même teinte ambre que la capsule (`Palette.couleur(.doute)`) : une même chose a le même visage partout.
struct FluxPhrase: View {
    let p: Palette
    let flux: BandeauFlux

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: flux.icone)
                .font(.system(size: 20)).foregroundStyle(p.couleur(.doute))
            VStack(alignment: .leading, spacing: 3) {
                Text(flux.titre).font(Typo.sans(17, weight: .semibold)).foregroundStyle(p.text)
                Text(flux.detail).font(Typo.sans(15)).foregroundStyle(p.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.couleur(.doute).opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}
