import SwiftUI

// MARK: - Le mur sans aucune carte (#72, A6) : l'heure en grand et une phrase, jamais un vide muet
//
// Un mur neuf n'a aucune carte tant que l'accueil n'en a pas posé (`MigrationDispositionMur.aComposer`). La page 1 montre alors
// l'heure en grand, puis :
//  - pendant l'accueil : « Je te propose quelques cartes sur l'écran du Mac. » (le petit écran ne demande rien, il dit où
//    regarder : l'invite de macOS et le clavier sont là-bas) ;
//  - après : « Appui long pour arranger le mur. » (et l'appui long, sans carte sous le doigt, ouvre bien le mode : `RootView`).
// La phrase est celle du plan (`PlanAccueil.phraseMurSansCarte`). Rien sous 22 pt sur le mur.

/// L'accueil est-il ouvert ? Posé par la racine depuis `EtatAccueil` ; faux par défaut (captures, aperçus).
private struct CleAccueilOuvert: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var accueilOuvert: Bool {
        get { self[CleAccueilOuvert.self] }
        set { self[CleAccueilOuvert.self] = newValue }
    }
}

struct MurSansCarte: View {
    let p: Palette
    let d: DisplayState
    @Environment(\.accueilOuvert) private var accueilOuvert

    var body: some View {
        VStack(spacing: 18) {
            Text(verbatim: d.clock)
                .font(Typo.number(132)).foregroundStyle(p.text).lineLimit(1)
                .chiffreAnime(d.clock)
            Text(verbatim: PlanAccueil.phraseMurSansCarte(accueilOuvert: accueilOuvert))
                .font(Typo.sans(24)).foregroundStyle(p.textMuted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
