// PollOrchestrator.swift
//
// Lance les checks de tous les services en parallèle via TaskGroup.
// Phase B (actuelle) : mode dry-run — exécute les checks mais n'applique
// PAS la state machine ni les alertes Telegram. Sert à valider que les
// résultats Swift sont en parité avec ceux du back Python.
//
// Phases C-E (à venir) : sera intégré au PollWorker qui ajoute state machine
// + persistance + Telegram + interval adaptatif.

import Foundation

/// Résultat d'un cycle de poll complet en mode dry-run.
struct PollBatch: Sendable {
    let cycleStart: Date
    let cycleEnd: Date
    let results: [(service: ServiceConfig, result: CheckResult)]

    var durationMs: Int {
        Int(cycleEnd.timeIntervalSince(cycleStart) * 1000)
    }

    var okCount: Int { results.filter { $0.result.ok }.count }
    var downCount: Int { results.count - okCount }
}

enum PollOrchestrator {

    /// Lance un cycle de poll complet. Tous les services sont check en
    /// parallèle via TaskGroup — plus rapide qu'en série (équivalent du
    /// ThreadPoolExecutor max_workers=12 côté Python).
    static func runCycle(services: [ServiceConfig], registre: RegistreMoteur = .produit) async -> PollBatch {
        let cycleStart = Date()

        var results: [(service: ServiceConfig, result: CheckResult)] = []
        results.reserveCapacity(services.count)

        await withTaskGroup(of: (ServiceConfig, CheckResult).self) { group in
            for svc in services {
                group.addTask {
                    let r = await Checks.runCheck(svc, registre: registre)
                    return (svc, r)
                }
            }
            for await pair in group {
                results.append(pair)
            }
        }

        // Trier par id pour avoir un ordre déterministe (utile au diff Python/Swift).
        results.sort { $0.service.id < $1.service.id }

        return PollBatch(
            cycleStart: cycleStart,
            cycleEnd: Date(),
            results: results
        )
    }

    /// Lance un cycle complet et imprime un rapport texte en stderr.
    /// Utilisé pour le mode validation dry-run en Phase B.
    static func runDryRunCycle(registre: RegistreMoteur = .produit) async throws {
        let config = try await registre.source.charger(forcerLaRelecture: false)
        let services = config.servicesMac

        FileHandle.standardError.write(Data(
            "[DRYRUN] start cycle \(Date()) — \(services.count) services\n".utf8
        ))

        let batch = await runCycle(services: services, registre: registre)

        var lines: [String] = []
        lines.append("[DRYRUN] cycle done in \(batch.durationMs)ms — OK \(batch.okCount)/\(services.count)")
        for (svc, res) in batch.results {
            let mark = res.ok ? "✓" : "✗"
            let lat = String(format: "%4dms", res.latencyMs)
            let crit = svc.critical ? "C" : "."
            lines.append("[DRYRUN] \(mark) [\(crit)] \(lat)  \(svc.id.padding(toLength: 30, withPad: " ", startingAt: 0)) \(res.rawStatus)")
        }
        FileHandle.standardError.write(Data((lines.joined(separator: "\n") + "\n").utf8))
    }
}
