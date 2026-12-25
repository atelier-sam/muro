// HeaderView.swift
//
// Bandeau global du popover. Layout vertical :
//   ┌───────────────────────────────────────┐
//   │ ● 24/24  Tout OK                      │
//   │   Mise à jour il y a 0s               │
//   └───────────────────────────────────────┘
//
// Note fusion (2026-06-18) : la grille 2×2 de charts du serveur (CPU/RAM/disque/
// cache) a été RETIRÉE de ce header. Le dashboard mural porte déjà ses propres
// graphes du serveur ; le popover menubar se concentre sur l'état des services.

import MonitorEngine
import SwiftUI

struct HeaderView: View {
    let services: [Service]
    let lastUpdateTs: Date?
    /// Horloge ticquée par le store (fait vieillir la fraîcheur).
    var now: Date = Date()
    /// Surveillance figée (back probablement mort) → bandeau honnête.
    var monitorStale: Bool = false
    var feedAgeSeconds: TimeInterval? = nil

    // Comptes basés sur la VÉRITÉ couleur (severity), pas displayStatus seul :
    // un service jamais sondé / périmé n'est plus compté « ok ».
    private var okCount: Int { services.filter { $0.severity(now: now) == .nominal }.count }
    private var criticalDownCount: Int {
        services.filter { $0.severity(now: now) == .critical }.count
    }
    private var warnCount: Int {
        services.filter { $0.severity(now: now) == .warning }.count
    }
    /// Vraies pannes = critiques + dégradés (≠ « inconnu », qui n'est pas une panne).
    private var downCount: Int { criticalDownCount + warnCount }
    private var unknownCount: Int {
        services.filter { $0.severity(now: now) == .unknown }.count
    }
    private var total: Int { services.count }

    private var summary: (icon: String, color: Color, text: String) {
        if monitorStale {
            let age = feedAgeSeconds.map { L(" (figé \(Int($0))s)") } ?? ""
            return ("eye.slash.fill", .secondary, L("Surveillance en pause\(age)"))
        }
        if total == 0 {
            // Aucun service chargé : back jamais démarré ou config illisible.
            // Honnêteté : surtout pas un « Tout OK » vert sur du vide.
            return ("questionmark.circle.fill", .secondary,
                    lastUpdateTs == nil ? L("En attente du back…") : L("Aucun service chargé"))
        }
        if criticalDownCount > 0 {
            return ("xmark.octagon.fill", .red, L("\(criticalDownCount) critique en panne"))
        }
        if downCount > 0 {
            return ("exclamationmark.triangle.fill", .orange, L("\(downCount) en alerte"))
        }
        if unknownCount > 0 {
            return ("questionmark.circle.fill", .secondary, unknownCount > 1 ? L("\(unknownCount) non vérifiés") : L("1 non vérifié"))
        }
        return ("checkmark.circle.fill", .green, L("Tout OK"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Ligne statut services
            HStack(spacing: 10) {
                Image(systemName: summary.icon)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(summary.color)
                    .font(.system(size: 22))
                    .pulsationSymbole(actif: downCount > 0)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("\(okCount)/\(total)")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(summary.color)
                            .monospacedDigit()
                        Text(summary.text)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                    Text(updateLabel)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    private var updateLabel: String {
        guard let ts = lastUpdateTs else { return L("En attente du back…") }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return L("Mise à jour ") + f.localizedString(for: ts, relativeTo: Date())
    }
}
