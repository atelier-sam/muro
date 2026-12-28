// ToastCenter.swift
//
// Centre de notifications éphémères (la page Agents et ses cartes en
// affichent ; le canal de l'app, lui, ne va qu'au journal). @Observable +
// @MainActor : les vues qui ont besoin de show() le reçoivent par injection.
//
// Auto-dismiss après 2.5s. Stack non géré : un nouveau show() écrase le
// précédent (cas typique : restart enchaîné, on veut voir le dernier).

import Foundation
import Observation
import os
import MonitorEngine

@MainActor
@Observable
public final class ToastCenter {

    /// `package` depuis P2d (le centre, son bandeau, `show`, `current`, le journal) : le modèle des projets
    /// (module privé des sessions) a son propre centre et peint ses bandeaux.
    public init() {}

    public enum Style: Sendable {
        case info
        case success
        case warning
        case error
    }

    public struct Toast: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let message: String
        public let style: Style
    }

    public private(set) var current: Toast?

    private var dismissTask: Task<Void, Never>?

    /// Journal des bandeaux d'avertissement et d'erreur. Un bandeau disparaît en quelques secondes et l'app ne le
    /// gardait nulle part : le 22/11, « Gestion serveur » affichait une erreur que personne n'a pu relire ensuite.
    /// Lecture : `log show --last 1d --predicate 'subsystem == "<identifiant du produit>" AND category == "bandeau"'`.
    /// Le texte est public : ce sont nos propres phrases (le lanceur, le terminal, les sources), jamais un contenu.
    nonisolated public static let journal = IdentiteProduit.journal("bandeau")

    public func show(_ message: String, style: Style = .info, duration: TimeInterval = 2.5) {
        switch style {
        case .error: Self.journal.error("\(message, privacy: .public)")
        case .warning: Self.journal.warning("\(message, privacy: .public)")
        case .info, .success: break
        }
        dismissTask?.cancel()
        current = Toast(message: message, style: style)
        let id = current?.id
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            if self?.current?.id == id {
                self?.current = nil
            }
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        current = nil
    }
}
