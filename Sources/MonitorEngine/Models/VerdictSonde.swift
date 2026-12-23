// VerdictSonde.swift
//
// Le verdict d'une sonde avant qu'il devienne un `CheckResult`, et la convention de l'AMBRE. Sortis de `HealthFile`
// (le contrat de santé de l'atelier, parti avec son module en P2f) parce que des sondes du cœur s'en servent aussi :
// `json` (le contrat des plugins), le verdict d'un type de sonde inconnu, et l'interface (`ServicesFileClient`) qui
// reconnaît l'ambre.

import Foundation

/// Verdict prêt à devenir un `CheckResult` (le check n'ajoute que la latence).
public struct HealthOutcome: Sendable, Equatable {
    public var ok: Bool
    public var rawStatus: String
    public var error: String?

    public init(ok: Bool, rawStatus: String, error: String?) {
        self.ok = ok
        self.rawStatus = rawStatus
        self.error = error
    }

    /// Préfixe conventionnel d'un statut « ambre » : le moteur reste OK (donc pas d'alerte Telegram) mais le dashboard
    /// affiche orange + la raison. Reconnu par `ServicesParser` côté UI.
    public static let prefixeAmbre = "warn: "
}
