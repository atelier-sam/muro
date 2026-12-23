// ServiceRowView.swift
//
// Une row dans la liste. Layout :
//   ┌─────────────────────────────────────────────────────────────┐
//   │ [●] Service name                          [→ open]  [⌃]    │
//   │     HTTP 200 · 819ms ↗                                       │
//   └─────────────────────────────────────────────────────────────┘
//
// Click row → toggle accordion détail.
// Click bouton raccourci (→) → action principale du type :
//   - HTTP        → ouvre l'URL
//   - TCP         → copie host:port dans clipboard
//   - ssh-docker  → ouvre Terminal avec docker logs -f
//
// Les services critiques sont déjà en haut grâce au tri du store →
// pas de badge "CRIT" textuel redondant. Le tri parle pour lui-même.

import MonitorEngine
import SwiftUI

struct ServiceRowView: View {
    let service: Service
    let toaster: ToastCenter
    /// Horloge ticquée par le store → fait vieillir la fraîcheur sans nouveau
    /// fichier (sinon la péremption ne s'afficherait jamais si le back meurt).
    var now: Date = Date()
    @State private var isExpanded: Bool = false
    @State private var isHovered: Bool = false

    /// Source de vérité PAR SERVICE pour les boutons inline (Settings →
    /// Services → toggles par row). Défaut : tous visibles.
    private let buttonVis = ButtonVisibilityStore.shared

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(rowBackground)

            if isExpanded {
                ServiceDetailView(
                    service: service,
                    toaster: toaster,
                    onClose: {
                        Mouvement.changer(.petit) {
                            isExpanded = false
                        }
                    }
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: .top)),
                    removal: .opacity
                ))
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            StatusBadgeView(
                status: service.displayStatus,
                critical: service.meta.critical,
                size: 18,
                freshness: service.freshness(now: now)
            )
            .frame(width: 22, alignment: .center)

            // Nom + status mono → zone "tap pour expand"
            Button {
                Mouvement.changer(.petit) {
                    isExpanded.toggle()
                }
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(service.meta.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if !statusLine.isEmpty {
                        Text(statusLine)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(statusColor)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }

            // ── Boutons raccourci action(s) ──
            // Plusieurs boutons côte à côte (Ouvrir + Logs + Restart selon
            // ce qui s'applique), pour éviter à l'utilisateur de déplier le
            // panel pour les actions courantes.
            ForEach(shortcutActions, id: \.icon) { shortcut in
                Button(action: shortcut.action) {
                    Image(systemName: shortcut.icon)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(shortcut.tooltip)
            }

            // Chevron pour expand (cliquable, mais le tap sur la row suffit aussi)
            Button {
                Mouvement.changer(.petit) {
                    isExpanded.toggle()
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .animationMouvement(.petit, value: isExpanded)
        }
    }

    @ViewBuilder
    private var rowBackground: some View {
        if isExpanded {
            Color.accentColor.opacity(0.08)
        } else if isHovered {
            Color.accentColor.opacity(0.06)
        } else {
            Color.clear
        }
    }

    // MARK: - Action raccourci (selon type service)

    private struct ShortcutAction {
        let icon: String
        let tooltip: String
        let action: () -> Void
    }

    /// Liste des boutons d'action affichés à droite du nom du service.
    /// Ordre : Ouvrir (si URL) → Logs (si container) → Restart (si container).
    /// Pour les services TCP pur sans container : Copier la cible.
    private var shortcutActions: [ShortcutAction] {
        var actions: [ShortcutAction] = []
        let sid = service.meta.id
        _ = buttonVis.version  // observe — force re-render quand un toggle change
        let showOpenButton = buttonVis.isVisible(.open, for: sid)
        let showLogsButton = buttonVis.isVisible(.logs, for: sid)
        let showRestartButton = buttonVis.isVisible(.restart, for: sid)

        if showOpenButton, let openUrl = service.meta.webUrl ?? service.meta.url {
            actions.append(ShortcutAction(
                icon: "arrow.up.right.square",
                tooltip: L("Ouvrir \(openUrl)"),
                action: {
                    ActionsSysteme.openURL(openUrl)
                    toaster.show(L("Ouvert dans le navigateur"), style: .info)
                }
            ))
        }
        if let c = service.meta.container, let gestes = RegistreMoteur.produit.actionsConteneur {
            if showLogsButton {
                actions.append(ShortcutAction(
                    icon: "terminal",
                    tooltip: L("Logs docker -f de \(c)"),
                    action: {
                        gestes.ouvrirJournal(conteneur: c)
                        toaster.show(L("Terminal logs ouvert : \(c)"), style: .info)
                    }
                ))
            }
            if showRestartButton {
                actions.append(ShortcutAction(
                    icon: "arrow.clockwise.circle",
                    tooltip: L("Restart container \(c)"),
                    action: {
                        toaster.show(L("Restart de \(c) en cours…"), style: .info, duration: 15)
                        Task {
                            let msg = await gestes.redemarrer(conteneur: c)
                            let ok = msg.contains("OK") || msg.contains(c)
                            toaster.show(msg, style: ok ? .success : .error)
                        }
                    }
                ))
            }
        }
        if actions.isEmpty, service.meta.type == .tcp {
            let target = service.meta.targetLabel
            actions.append(ShortcutAction(
                icon: "doc.on.clipboard",
                tooltip: L("Copier \(target)"),
                action: {
                    ActionsSysteme.copyToPasteboard(target)
                    toaster.show(L("Cible copiée : \(target)"), style: .success)
                }
            ))
        }
        return actions
    }

    // MARK: - Status text + color

    private var statusLine: String {
        // Fraîcheur d'abord : un état périmé / jamais sondé prime sur le raw
        // status (qu'on ne peut plus garantir vrai).
        switch service.freshness(now: now) {
        case .neverProbed:
            return L("jamais vérifié")
        case .stale(let age):
            let raw = service.state?.lastRawStatus ?? "—"
            return L("non vérifié depuis \(ageLabel(age)) · dernier : \(raw)")
        case .fresh:
            break
        }
        guard let s = service.state, !s.lastRawStatus.isEmpty else {
            return service.meta.targetLabel
        }
        let trend = s.latencyTrend
        let trendSuffix = trend.isEmpty ? "" : " \(trend)"
        // F8 : qualifier la panne (timeout = surcharge probable, ≠ injoignable).
        let hint = service.failureHint.map { " · \($0)" } ?? ""
        return "\(s.lastRawStatus)  ·  \(s.lastLatencyMs)ms\(trendSuffix)\(hint)"
    }

    /// "90s" / "5min" / "2h" — durée compacte.
    private func ageLabel(_ seconds: Int) -> String {
        if seconds < 90 { return "\(seconds)s" }
        if seconds < 5400 { return "\(seconds / 60)min" }
        return "\(seconds / 3600)h"
    }

    private var statusColor: Color {
        switch service.severity(now: now) {
        case .nominal: return .secondary
        case .warning: return .orange
        case .critical: return .red
        case .unknown: return .secondary
        }
    }
}
