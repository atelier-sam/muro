// UptimeGaugeView.swift
//
// Gauge circulaire pour le % d'uptime 24h. Utilise Gauge SwiftUI natif
// (macOS 13+) qui s'adapte automatiquement au dark mode et au thème accent.

import SwiftUI
import MonitorEngine

struct UptimeGaugeView: View {
    let uptimePercent: Double?    // 0...100, nil si pas assez de data
    var size: CGFloat = 60

    private var color: Color {
        guard let p = uptimePercent else { return .secondary }
        switch p {
        case 99...: return .green
        case 95..<99: return .orange
        default: return .red
        }
    }

    private var label: String {
        guard let p = uptimePercent else { return "—" }
        return String(format: "%.1f%%", p)
    }

    var body: some View {
        ZStack {
            // Track de fond.
            Circle()
                .stroke(Color.secondary.opacity(0.2), lineWidth: 5)

            // Arc de progression.
            Circle()
                .trim(from: 0, to: (uptimePercent ?? 0) / 100)
                .stroke(
                    color,
                    style: StrokeStyle(lineWidth: 5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animationMouvement(.fondu, value: uptimePercent)

            // Label centré.
            VStack(spacing: 0) {
                Text(label)
                    .font(.system(size: size * 0.22, weight: .semibold, design: .rounded))
                    .foregroundStyle(color)
                Text("24h")
                    .font(.system(size: size * 0.14))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(L("Uptime sur 24 heures"))
        .accessibilityValue(label)
    }
}
