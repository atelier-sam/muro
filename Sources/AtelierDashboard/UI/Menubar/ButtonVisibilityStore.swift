// ButtonVisibilityStore.swift
//
// Source de vérité pour la visibilité des boutons d'action (Ouvrir / Logs /
// Restart) PAR SERVICE. Persisté dans UserDefaults sous une clé par service +
// par type de bouton. Défaut : tous les boutons visibles.
//
// Pattern @Observable (Swift 5.9+) : les vues qui observent le store sont
// re-renderées automatiquement quand un toggle est modifié (signal explicite
// via `version`, parce qu'UserDefaults n'est pas tracké tout seul).

import Foundation
import Observation

enum ButtonKind: String, CaseIterable {
    case open, logs, restart
}

@Observable
@MainActor
final class ButtonVisibilityStore {
    static let shared = ButtonVisibilityStore()

    /// Compteur qui change à chaque toggle → force les vues observatrices
    /// à re-évaluer leurs `isVisible(...)`. @Observable tracke ça pour nous.
    private(set) var version: Int = 0

    /// Clé UserDefaults pour un service + un type de bouton.
    private func key(_ kind: ButtonKind, for serviceId: String) -> String {
        "watchdog.ui.btn.\(serviceId).\(kind.rawValue)"
    }

    /// Lecture (défaut = true si jamais réglé pour ce service).
    nonisolated func isVisible(_ kind: ButtonKind, for serviceId: String) -> Bool {
        UserDefaults.standard.object(forKey: "watchdog.ui.btn.\(serviceId).\(kind.rawValue)")
            as? Bool ?? true
    }

    /// Toggle un bouton pour un service. Notifie les observateurs.
    func setVisible(_ kind: ButtonKind, for serviceId: String, _ value: Bool) {
        UserDefaults.standard.set(value, forKey: key(kind, for: serviceId))
        version &+= 1
    }
}
