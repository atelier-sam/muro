// EngineRuntime.swift
//
// Façade PUBLIQUE du moteur de surveillance pour l'app fusionnée. Possède le
// Backend (checks + state machine + alerting Telegram + écriture
// de `{state,services}.json` dans le dossier d'état du moteur) et le démarre.
//
// Depuis la fusion (chantier 2026-06-18), le moteur tourne DANS l'app
// AtelierDashboard — plus de process watchdog séparé. Le Backend lance sa propre
// `Task` de poll (indépendante du cycle de vie des fenêtres) : la surveillance
// et les alertes continuent même fenêtre fermée. L'UI lit l'état via les
// fichiers JSON comme aujourd'hui (le pont in-memory live est une étape future).

import Foundation

@MainActor
public final class EngineRuntime {
    private let backend = Backend()

    public init() {}

    public var isRunning: Bool { backend.isRunning }

    /// Démarre la surveillance (idempotent : start() garde `guard !isRunning`).
    public func start() async { await backend.start() }

    public func stop() { backend.stop() }
}
