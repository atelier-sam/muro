import SwiftUI
import MonitorEngine

/// Pastille ●N/M de la barre des menus (ex-watchdog MenuBarLabel), portée dans
/// l'app fusionnée. Lit le `StateStore` qui file-poll l'état écrit par le moteur
/// in-process. Couleur = vérité honnête (croise status + fraîcheur, recalculée chaque
/// seconde par le store dans `PastilleMenu`) : gris si surveillance figée / aucune donnée, jamais de faux vert.
struct MenuBarStatusLabel: View {
    var store: StateStore

    /// Le label ne lit QUE `store.pastille` (jamais `store.now`, qui avance chaque seconde) : AppKit
    /// réimprime la pastille pour chaque écran à chaque invalidation, elle ne doit changer que quand
    /// ce qu'elle affiche change (chantier CPU du 06/11, cf `PastilleMenu`).
    var body: some View {
        let p = store.pastille
        HStack(spacing: 4) {
            // Le logo de l'app (le tracé de pouls de son icône) : sans lui, la personne ne reconnaissait pas la pastille comme
            // l'app (30/11, puis 14/12 : « On ne voit toujours pas de logo »).
            Image(systemName: "waveform.path.ecg")
            // Essai terminé : plus rien n'est surveillé, un compte mentirait.
            let arrete = ModeleLicence.partage?.murArrete ?? false
            if !arrete { Image(systemName: "circle.fill").foregroundStyle(Self.couleur(p.teinte)) }
            if p.total > 0, !arrete {
                Text("\(p.ok)/\(p.total)").monospacedDigit()
            }
        }
    }

    static func couleur(_ t: PastilleMenu.Teinte) -> Color {
        switch t {
        case .neutre: .secondary
        case .rouge: .red
        case .orange: .orange
        case .vert: .green
        }
    }
}
