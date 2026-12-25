import MonitorEngine
import SwiftUI

/// « Afficher les paroles ? » : posée une fois, à la place des paroles, dans un produit qui les propose sur choix
/// (`ParolesSurChoix`). Présente dans l'environnement tant que la personne n'a pas répondu.
struct QuestionParoles: Sendable {
    static let titre = L("Afficher les paroles ?")
    static let explication = L("Le titre et l'artiste partent chez LRCLIB et GitHub.")
    static let oui = L("Oui")
    static let non = L("Non merci")

    let repondre: @MainActor @Sendable (Bool) -> Void
}

extension EnvironmentValues {
    @Entry var questionParoles: QuestionParoles?
}
