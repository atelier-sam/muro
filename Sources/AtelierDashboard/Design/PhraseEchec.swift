import SwiftUI
import Observation

// La phrase d'échec qu'une rangée de raccourcis, la carte des raccourcis ou une carte de plugin pose près de ce qu'on vient de
// toucher (« Le gestionnaire de secrets n'est plus installé. »). Elle était écrite trois fois, mot pour mot (`erreur`, `generation`, `dire`), et
// chaque copie effaçait la phrase À SEC quand on retouchait avant l'échéance (`erreur = nil` nu : audit I2, I3, I4). Une seule
// primitive, donc : la phrase arrive et repart par le même geste animé (`Mouvement.changer(.fonduCourt)`), jamais autrement.

@MainActor @Observable
final class PhraseEchec {

    /// Durée de la phrase à l'écran.
    static let dureeParDefaut: Duration = .seconds(8)

    /// La phrase affichée (nil = aucune). La vue la lit ; seuls `dire`, `effacer` et `poser` l'écrivent.
    private(set) var phrase: String?

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let duree: Duration

    init(duree: Duration = PhraseEchec.dureeParDefaut) { self.duree = duree }

    /// Dit la phrase, qui s'efface seule à SON échéance : deux échecs identiques de suite ne se coupent pas l'un l'autre
    /// (chaque phrase a son numéro, seule l'échéance de la dernière efface).
    func dire(_ nouvelle: String) {
        generation += 1
        let numero = generation
        Mouvement.changer(.fonduCourt) { phrase = nouvelle }
        Task { @MainActor [weak self, duree] in
            try? await Task.sleep(for: duree)
            guard let self, self.generation == numero else { return }
            self.effacer()
        }
    }

    /// Retire la phrase quand elle est là, en fondu : une retouche avant l'échéance la fait céder, elle ne disparaît pas sec.
    func effacer() {
        guard phrase != nil else { return }
        Mouvement.changer(.fonduCourt) { phrase = nil }
    }

    /// Pose la phrase SANS mouvement ni échéance : les captures, qui montrent l'état d'échec sans cliquer.
    func poser(_ nouvelle: String) { phrase = nouvelle }
}
