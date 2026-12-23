// ServiceDetailView.swift
//
// Panel détaillé d'un service quand sa row est expanded.
// Layout :
//   ┌──────────────────────────────────────────────────────────────────┐
//   │   ╭──────╮   Type      : HTTP · critique                    [X]  │
//   │   │ 99.8 │   Cible     : https://example.org/                    │
//   │   │  24h │   Check     : 14:23 (5s)                              │
//   │   ╰──────╯   Status    : HTTP 200                                │
//   │              Incidents : 3 fails · ×2 pannes                     │
//   │  ┌─────────────────────────────────────────────────────────────┐ │
//   │  │ 🟦 Docker stats                                             │ │
//   │  │   CPU 0.5%  ·  MEM 290MB / 62GB                             │ │
//   │  │   NET 18MB ↓ / 670MB ↑  ·  I/O 2.6GB / 21MB                 │ │
//   │  └─────────────────────────────────────────────────────────────┘ │
//   │  ┌────────────────────┐    ┌────────────────────┐                │
//   │  │ Uptime 24h         │    │ Latence (10 last)  │                │
//   │  │ ▆▆█████▆▆▃▃▆█████  │    │ ╱╲╱╲              │                │
//   │  └────────────────────┘    └────────────────────┘                │
//   │  [Ouvrir]  [Copier URL]  [Logs]  [Restart]                       │
//   └──────────────────────────────────────────────────────────────────┘

import MonitorEngine
import SwiftUI

struct ServiceDetailView: View {
    let service: Service
    let toaster: ToastCenter
    let onClose: () -> Void

    @State private var dockerStats: DockerStatsState = .idle

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // ── Top row : gauge à gauche + KV pairs + bouton X à droite ──
            HStack(alignment: .top, spacing: 16) {
                UptimeGaugeView(uptimePercent: service.state?.uptimePct24h, size: 70)

                VStack(alignment: .leading, spacing: 4) {
                    detailRow(label: L("Type"), value: typeLabel)
                    detailRow(label: L("Cible"), value: service.meta.targetLabel, mono: true)
                    detailRow(label: L("Check"), value: checkLabel)
                    if let status = httpStatusLabel {
                        detailRow(label: L("Status"), value: status, mono: true, color: httpStatusColor)
                    }
                    if let inc = incidentsLabel {
                        detailRow(label: L("Incid."), value: inc, color: .red)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 14))
                }
                .buttonStyle(.borderless)
                .help(L("Fermer le détail"))
            }

            // ── Stats Docker (uniquement pour ssh-docker) ──
            if montreLesStatsDuConteneur {
                dockerStatsBlock
            }

            // ── Charts row : uptime sparkline + latence ──
            if let state = service.state, (!state.uptimeBuckets.isEmpty || !state.history.isEmpty) {
                chartsSection(state: state)
            }

            // ── Action buttons ──
            actionButtons
                .padding(.top, 4)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background(.regularMaterial.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task {
            // Lazy-load stats Docker la première fois qu'on monte ce détail.
            if montreLesStatsDuConteneur, case .idle = dockerStats {
                await refreshDockerStats()
            }
        }
    }

    // MARK: - Sous-vues

    private func detailRow(label: String, value: String, mono: Bool = false, color: Color = .secondary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 50, alignment: .leading)
            Text(value)
                .font(mono ? .system(size: 11, design: .monospaced) : .system(size: 11))
                .foregroundStyle(color)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder
    private var dockerStatsBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "shippingbox.fill")
                    .foregroundStyle(.blue)
                    .font(.system(size: 11))
                Text(L("Stats Docker"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await refreshDockerStats() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .help(L("Rafraîchir les stats"))
            }

            switch dockerStats {
            case .idle, .loading:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("Chargement via SSH…"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            case .loaded(let s):
                VStack(alignment: .leading, spacing: 2) {
                    Text("CPU \(s.cpuPercent)  ·  MEM \(s.memoryUsage)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("NET \(s.netIO)  ·  I/O \(s.blockIO)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            case .error(let msg):
                Text(msg)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(Color.blue.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private func chartsSection(state: ServiceState) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // Uptime 24h sparkline
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Uptime 24h"))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                SparklineView(buckets: state.uptimeBuckets)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Latence récente
            if !state.history.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Latence (\(state.history.count) checks)"))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                    LatencyChartView(history: state.history)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 6) {
            // Bouton "Ouvrir" : web_url (prioritaire) ou url HTTP du check.
            // Affiché pour tout type qui expose une URL — y compris ssh-docker
            // si web_url est renseigné dans services.yaml.
            if let openUrl = service.meta.webUrl ?? service.meta.url {
                actionButton(L("Ouvrir"), icon: "safari") {
                    ActionsSysteme.openURL(openUrl)
                    toaster.show(L("Ouvert dans le navigateur"), style: .info)
                }
                actionButton(L("Copier URL"), icon: "doc.on.doc") {
                    ActionsSysteme.copyToPasteboard(openUrl)
                    toaster.show(L("URL copiée"), style: .success)
                }
            } else if service.meta.type == .tcp {
                let target = service.meta.targetLabel
                actionButton(L("Copier"), icon: "doc.on.doc") {
                    ActionsSysteme.copyToPasteboard(target)
                    toaster.show(L("Cible copiée"), style: .success)
                }
            }
            // Logs + Restart : disponibles pour tout service ayant un container,
            // peu importe son type (un service HTTP peut être un container).
            if let c = service.meta.container, let actions = Self.actionsConteneur {
                actionButton(L("Logs"), icon: "doc.text") {
                    actions.ouvrirJournal(conteneur: c)
                    toaster.show(L("Terminal logs ouvert : \(c)"), style: .info)
                }
                actionButton(L("Restart"), icon: "arrow.clockwise.circle") {
                    toaster.show(L("Restart de \(c) en cours…"), style: .info, duration: 15)
                    Task {
                        let msg = await actions.redemarrer(conteneur: c)
                        let isSuccess = msg.contains("OK") || msg.contains(c)
                        toaster.show(msg, style: isSuccess ? .success : .error)
                    }
                }
            }
            Spacer()
        }
    }

    private func actionButton(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(label)
            }
            .font(.system(size: 11))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    // MARK: - Formatters

    private var typeLabel: String {
        service.meta.type.label + (service.meta.critical ? " · critique" : "")
    }

    private var checkLabel: String {
        guard let ts = service.state?.lastCheckTs, ts > 0 else { return "jamais" }
        let date = Date(timeIntervalSince1970: ts)
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let relFmt = RelativeDateTimeFormatter()
        relFmt.unitsStyle = .short
        return f.string(from: date) + " (" + relFmt.localizedString(for: date, relativeTo: Date()) + ")"
    }

    /// Affiche le code HTTP avec code couleur : 2xx vert, 3xx gris, 4xx orange, 5xx rouge.
    private var httpStatusLabel: String? {
        guard let s = service.state, !s.lastRawStatus.isEmpty else { return nil }
        if let code = s.lastStatusCode {
            return "\(s.lastRawStatus) · \(code)"
        }
        return s.lastRawStatus
    }

    private var httpStatusColor: Color {
        guard let code = service.state?.lastStatusCode else { return .secondary }
        switch code {
        case 200..<300: return .green
        case 300..<400: return .secondary
        case 400..<500: return .orange
        case 500..<600: return .red
        default: return .secondary
        }
    }

    private var incidentsLabel: String? {
        guard let s = service.state else { return nil }
        let hasInc = s.consecutiveFailures > 0 || s.totalDownCount > 0 || s.lastAlertTs > 0
        guard hasInc else { return nil }
        var bits: [String] = []
        if s.consecutiveFailures > 0 { bits.append("\(s.consecutiveFailures) fails") }
        if s.totalDownCount > 0 { bits.append(L("×\(s.totalDownCount) pannes")) }
        if s.lastAlertTs > 0 {
            let relFmt = RelativeDateTimeFormatter()
            relFmt.unitsStyle = .short
            bits.append("alerte " + relFmt.localizedString(
                for: Date(timeIntervalSince1970: s.lastAlertTs),
                relativeTo: Date()
            ))
        }
        return bits.joined(separator: " · ")
    }

    // MARK: - Actions

    /// Les gestes sur le conteneur, fournis par un module (P2f : produit privé, SSH sur le serveur) ; nil = aucun.
    private static var actionsConteneur: (any ActionsConteneur)? { RegistreMoteur.produit.actionsConteneur }

    /// Les stats du conteneur s'affichent pour les types qui le déclarent (`ssh-docker` dans le produit privé), si un module sait les lire.
    private var montreLesStatsDuConteneur: Bool {
        Self.actionsConteneur != nil
            && RegistreMoteur.produit.sonde(service.meta.type)?.montreLesStatsDuConteneur == true
    }

    private func refreshDockerStats() async {
        guard let c = service.meta.container, let actions = Self.actionsConteneur else { return }
        dockerStats = .loading
        dockerStats = await actions.statistiques(conteneur: c)
    }
}
