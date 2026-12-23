// StatusBadgeView.swift
//
// SF Symbol coloré + animation pulse pour les états transitoires.
// macOS 14+ : l'effet de pulsation d'un symbole anime tout seul, on profite (par `.pulsationSymbole`, qui l'arrête
// sous « Réduire les animations »).

import MonitorEngine
import SwiftUI

struct StatusBadgeView: View {
    let status: ServiceState.Status
    let critical: Bool
    var size: CGFloat = 18
    /// Fraîcheur du dernier check : un état périmé / jamais sondé l'emporte sur
    /// `status` pour ne jamais peindre un faux vert (F7).
    var freshness: Service.Freshness = .fresh

    /// Vrai si on n'a PAS de mesure fiable courante → rendu gris « inconnu ».
    /// Une alerte connue (down/pending) reste affichée même périmée (fail-loud).
    private var isUnknown: Bool {
        switch freshness {
        case .fresh: return false
        case .neverProbed: return true
        case .stale: return status == .ok   // périmé + dernier état "ok" = on ne sait plus
        }
    }

    private var symbolName: String {
        if isUnknown { return "questionmark.circle.fill" }
        switch status {
        case .ok: return "checkmark.circle.fill"
        case .down: return critical ? "xmark.octagon.fill" : "exclamationmark.triangle.fill"
        case .downPending: return "exclamationmark.circle.fill"
        }
    }

    private var color: Color {
        if isUnknown { return .secondary }
        switch status {
        case .ok: return .green
        case .down: return critical ? .red : .orange
        case .downPending: return .orange
        }
    }

    /// On anime les états transitoires (pending) avec un pulse subtil pour
    /// signaler qu'on est dans un latch / en attente de confirmation.
    private var shouldPulse: Bool {
        status == .downPending && !isUnknown
    }

    var body: some View {
        Image(systemName: symbolName)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(color)
            .font(.system(size: size))
            .pulsationSymbole(actif: shouldPulse)
    }
}

/// Petit badge pour signaler la criticité d'un service ("crit").
struct CriticalBadgeView: View {
    var body: some View {
        Text("CRIT")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(.red)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color.red, lineWidth: 1)
            )
            .accessibilityLabel(L("Service critique"))
    }
}
