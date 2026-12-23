import SwiftUI

// MARK: - Les réglages atteignables (PLAN §1.10, D-R11 : « aucun réglage perdu »)
//
// Chaque réglage que la personne peut toucher dans la fenêtre porte un identifiant (`ReglageId`), posé par la primitive qui le
// dessine (`.reglage(...)`). La vue REMONTE les identifiants qu'elle montre (une préférence SwiftUI) : un test rend chaque page
// et chaque fiche, collecte ce qui est vraiment dessiné, et le compare à `ReglagesAtteignables` (la liste d'AVANT, figée à la
// main depuis l'ancienne fenêtre). Un réglage oublié dans la refonte, ou dessiné deux fois, rougit.

public struct ReglageId: Hashable, Comparable, Sendable, ExpressibleByStringLiteral {
    let id: String
    init(_ id: String) { self.id = id }
    public init(stringLiteral value: String) { self.id = value }
    public static func < (a: ReglageId, b: ReglageId) -> Bool { a.id < b.id }
}

/// Les identifiants posés sous une vue : un ensemble, fusionné de bas en haut.
struct CleReglagesMontres: PreferenceKey {
    static let defaultValue: Set<ReglageId> = []
    static func reduce(value: inout Set<ReglageId>, nextValue: () -> Set<ReglageId>) { value.formUnion(nextValue()) }
}

extension View {
    /// Déclare que cette vue est la porte d'un réglage. Aucune apparence : un identifiant d'accessibilité et une préférence.
    public func reglage(_ id: ReglageId) -> some View {
        // `transformPreference`, pas `preference(key:value:)` : un réglage posé sur une LIGNE qui contient d'autres réglages
        // (la ligne d'un raccourci et son bouton « Retirer ») doit AJOUTER le sien à ceux de ses enfants. Avec
        // `preference(key:value:)`, les identifiants des enfants disparaissaient de la remontée (mesuré par
        // `ReglagesAtteignablesTests` : « raccourcis.retirer » n'arrivait jamais à la racine).
        transformPreference(CleReglagesMontres.self) { $0.insert(id) }
            .accessibilityIdentifier("reglage.\(id.id)")
    }
}
