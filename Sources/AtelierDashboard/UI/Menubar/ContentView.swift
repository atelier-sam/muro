// ContentView.swift
//
// Vue racine du popover MenuBarExtra. Layout :
//   ┌────────────────────────────────────────┐
//   │ HeaderView : statut global             │
//   ├────────────────────────────────────────┤
//   │ ScrollView                             │
//   │   ServiceRowView × N (sortés sévérité) │
//   ├────────────────────────────────────────┤
//   │ FooterView : système + actions admin   │
//   └────────────────────────────────────────┘
//
// Toast overlay : banner top auto-dismiss après 2.5s, déclenché par les
// actions admin (Refresh, Copier, Restart Docker, etc.).
//
// Note fusion (2026-06-18) : le paramètre du magasin du serveur et la grille de charts
// du serveur ont été retirés — le dashboard mural porte déjà ses propres graphes
// du serveur. Le popover menubar = état des services + actions conteneur.

import MonitorEngine
import SwiftUI

struct ContentView: View {
    @Bindable var store: StateStore
    let toaster: ToastCenter
    /// Les réglages de l'app : la fenêtre de Réglages (UNE seule, ⌘,) en a besoin pour s'ouvrir d'ici.
    let settings: SettingsStore

    /// 440 → 520 à l'ajout du bouton « Projets » : la ligne d'actions mesure 482 pt avec lui (394 pt
    /// sans), pour 412 pt utiles à 440 — les libellés auraient été tronqués.
    private let popoverWidth: CGFloat = 520
    /// Hauteur max de la liste, persistée. Défaut 700 (était 520, jugé trop bas).
    /// Réglable depuis le menu « … » → « Hauteur de la liste ».
    @AppStorage("watchdog.popover.list_height") private var listMaxHeight: Double = 700

    var body: some View {
        VStack(spacing: 0) {
            HeaderView(
                services: store.services,
                lastUpdateTs: store.lastUpdateTs,
                now: store.now,
                monitorStale: store.monitorStale,
                feedAgeSeconds: store.feedAgeSeconds
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .overlay(alignment: .topTrailing) {
                // Les voyants discrets des unités (P1c : celui de la synchronisation des cookies), visibles UNIQUEMENT
                // s'ils ont quelque chose à signaler ; cliquables.
                HStack(spacing: 6) {
                    ForEach(Array(RegistreUnites.voyantsBarreDesMenus(settings).enumerated()), id: \.offset) { _, voyant in
                        voyant
                    }
                }
                .padding(.top, 6)
                .padding(.trailing, 6)
            }

            Divider()

            if let err = store.lastError, store.services.isEmpty {
                EmptyStateView(message: err)
                    .frame(maxWidth: .infinity, minHeight: 100)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.services) { svc in
                            ServiceRowView(service: svc, toaster: toaster, now: store.now)
                            Divider().padding(.leading, 44)
                        }
                    }
                }
                // `.frame(maxHeight:)` ignoré quand le contenu est plus court
                // que le max (SwiftUI prend juste la taille du contenu). On
                // force minHeight ET maxHeight au même réglage utilisateur →
                // la liste prend EXACTEMENT cette hauteur, scroll si besoin,
                // espace vide en bas sinon.
                .frame(height: CGFloat(listMaxHeight))
            }

            Divider()

            FooterView(store: store, toaster: toaster, settings: settings)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
        }
        .frame(width: popoverWidth)
        .background(.regularMaterial)
        .overlay(alignment: .top) {
            if let toast = toaster.current {
                ToastBanner(toast: toast)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animationMouvement(.petit, value: toaster.current)
    }
}

// MARK: - FooterView

private struct FooterView: View {
    @Bindable var store: StateStore
    let toaster: ToastCenter
    let settings: SettingsStore

    @AppStorage("watchdog.popover.list_height") private var listMaxHeight: Double = 700

    @State private var showAdminMenu = false

    var body: some View {
        VStack(spacing: 6) {
            // Ligne 1 : info système (poll, stable, config age, dernière panne)
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 10))
                Text(systemSummary)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }

            // Ligne 2 : boutons d'action
            HStack(spacing: 8) {
                Button {
                    if store.requestRefresh() {
                        toaster.show(L("Refresh demandé au back…"), style: .info)
                    } else {
                        toaster.show(L("Échec écriture refresh.request"), style: .error)
                    }
                } label: {
                    Label(L("Refresh"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(L("Force le back Python à poll immédiatement"))

                Button {
                    let presse = NSPasteboard.general
                    presse.clearContents()
                    presse.setString(store.debugReport, forType: .string)
                    toaster.show(L("Rapport copié (\(store.services.count) services)"), style: .success)
                } label: {
                    Label(L("Copier"), systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(L("Copie un rapport texte de tous les services dans le clipboard"))

                // Les boutons des unités (P1c : le gestionnaire de secrets, les Projets…), déclarés dans leurs fichiers.
                ForEach(Array(RegistreUnites.boutonsBarreDesMenus.enumerated()), id: \.offset) { _, action in
                    Button {
                        action.action(toaster)
                    } label: {
                        Label(action.libelle, systemImage: action.symbole)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(action.desactivee())
                    .help(action.aide ?? "")
                }

                // Bouton Réglages : la même fenêtre que ⌘, (une seule, cf. FenetreReglages).
                Button {
                    FenetreReglages.show(cible: .general, settings: settings)
                } label: {
                    Label(L("Réglages"), systemImage: "gearshape")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(L("Ouvrir les Réglages (⌘,)"))

                Menu {
                    Button {
                        FenetreReglages.show(cible: .services, settings: settings)
                    } label: {
                        Label(L("Services surveillés…"), systemImage: "checklist")
                    }
                    // #72 : le mur s'arrange sur lui-même (aussi par un appui long sur une carte).
                    Button {
                        DemandeArrangement.demander()
                    } label: {
                        Label(L("Arranger le mur"), systemImage: "square.grid.2x2")
                    }
                    Button {
                        FenetrePartage.ouvrir()
                    } label: {
                        Label(L("Partager mon mur…"), systemImage: "square.and.arrow.up")
                    }
                    // #72 A6 (L1) : l'accueil, aussi d'ici (le mur reste composé : rien ne se rouvre seul au lancement suivant).
                    Button {
                        FenetreAccueil.montrer(settings: settings)
                    } label: {
                        Label(L("Revoir l'accueil"), systemImage: "hand.wave")
                    }
                    // Les entrées des unités (P1c), section par section : la première suit « Services surveillés… »,
                    // les suivantes sont séparées par une ligne.
                    let sections = RegistreUnites.sectionsMenuBarreDesMenus
                    ForEach(Array(sections.enumerated()), id: \.offset) { i, section in
                        if i > 0 { Divider() }
                        ForEach(Array(section.enumerated()), id: \.offset) { _, action in
                            Button {
                                action.action(toaster)
                            } label: {
                                Label(action.libelle, systemImage: action.symbole)
                            }
                            .disabled(action.desactivee())
                        }
                    }
                    Divider()
                    Button(role: .destructive) {
                        NSApplication.shared.terminate(nil)
                    } label: {
                        Label(L("Quitter Watchdog"), systemImage: "power")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .controlSize(.small)
                .fixedSize()
                .help(L("Plus d'actions"))

                Spacer()
            }
        }
    }

    private var systemSummary: String {
        var bits: [String] = []
        if let sys = store.systemInfo {
            bits.append(sys.summaryLine)
        }
        if let downTs = store.globalLastDownTs, downTs > 0 {
            let f = RelativeDateTimeFormatter()
            f.unitsStyle = .short
            bits.append(L("Dernière panne ") + f.localizedString(
                for: Date(timeIntervalSince1970: downTs),
                relativeTo: Date()
            ))
        } else if !store.services.isEmpty {
            bits.append(L("Aucune panne"))
        }
        return bits.joined(separator: " · ")
    }
}

// MARK: - ToastBanner

private struct ToastBanner: View {
    let toast: ToastCenter.Toast

    private var color: Color {
        switch toast.style {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    private var icon: String {
        switch toast.style {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(toast.message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.thickMaterial, in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.3), lineWidth: 1))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    }
}

// MARK: - EmptyStateView

private struct EmptyStateView: View {
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "questionmark.bubble.fill")
                .symbolRenderingMode(.hierarchical)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .padding(.vertical, 24)
    }
}
