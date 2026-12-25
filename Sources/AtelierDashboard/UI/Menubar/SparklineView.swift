// SparklineView.swift
//
// Graphique uptime 24h — un BarMark par heure, couleur dérivée du % OK.
// Utilise SwiftUI Charts (macOS 13+) : pas de canvas custom, on profite des
// animations + tooltips natifs gratuitement.

import Charts
import MonitorEngine
import SwiftUI

/// Bar chart uptime 24h. Une barre par bucket horaire.
struct SparklineView: View {
    let buckets: [UptimeBucket]
    var height: CGFloat = 38

    private struct Point: Identifiable {
        let id: Int          // index horaire (0 = il y a 23h, 23 = courant)
        let hourLabel: String
        let pct: Double      // 0...1
        let count: Int
    }

    private var points: [Point] {
        let now = Date().timeIntervalSince1970
        let currentHour = floor(now / 3600) * 3600
        let bucketByHour = Dictionary(uniqueKeysWithValues: buckets.map { ($0.hourTs, $0) })
        var out: [Point] = []
        for i in 0..<24 {
            let hourTs = currentHour - Double(23 - i) * 3600
            let label = Self.hourLabel(from: hourTs)
            if let b = bucketByHour[hourTs], b.totalCount > 0 {
                let pct = Double(b.okCount) / Double(b.totalCount)
                out.append(Point(id: i, hourLabel: label, pct: pct, count: b.totalCount))
            } else {
                // Bucket vide : barre transparente, juste le tracé minimum.
                out.append(Point(id: i, hourLabel: label, pct: 0, count: 0))
            }
        }
        return out
    }

    var body: some View {
        Chart(points) { p in
            BarMark(
                x: .value(L("Heure"), p.id),
                y: .value("Pct", max(p.pct, 0.04))  // floor pour qu'on voie qq chose même à 0%
            )
            .foregroundStyle(color(for: p))
            .cornerRadius(1.5)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...1)
        .frame(height: height)
        .accessibilityLabel(L("Uptime 24h"))
    }

    private func color(for p: Point) -> Color {
        guard p.count > 0 else { return Color.secondary.opacity(0.15) }
        switch p.pct {
        case 1.0...: return .green
        case 0.95...: return .green.opacity(0.7)
        case 0.80...: return .orange
        case 0.50...: return .orange.opacity(0.7)
        default: return .red
        }
    }

    private static func hourLabel(from ts: TimeInterval) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH'h'"
        return f.string(from: Date(timeIntervalSince1970: ts))
    }
}

/// Mini line chart de la latence des 10 derniers checks.
struct LatencyChartView: View {
    let history: [HistoryEntry]
    var height: CGFloat = 38

    private struct Point: Identifiable {
        let id: Int
        let latencyMs: Int
        let isOk: Bool
    }

    private var points: [Point] {
        history.enumerated().map { idx, e in
            Point(id: idx, latencyMs: e.latencyMs, isOk: e.isOk)
        }
    }

    private var maxLatency: Int {
        max(history.map(\.latencyMs).max() ?? 0, 50)
    }

    var body: some View {
        Chart(points) { p in
            AreaMark(
                x: .value("idx", p.id),
                y: .value("ms", p.latencyMs)
            )
            .foregroundStyle(
                LinearGradient(
                    colors: [.accentColor.opacity(0.5), .accentColor.opacity(0.05)],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .interpolationMethod(.catmullRom)

            LineMark(
                x: .value("idx", p.id),
                y: .value("ms", p.latencyMs)
            )
            .foregroundStyle(p.isOk ? Color.accentColor : Color.red)
            .interpolationMethod(.catmullRom)
            .lineStyle(.init(lineWidth: 1.5))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...Double(maxLatency))
        .frame(height: height)
        .accessibilityLabel(L("Latence récente"))
    }
}
