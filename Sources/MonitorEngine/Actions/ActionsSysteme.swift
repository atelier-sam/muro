// ActionsSysteme.swift
//
// Deux gestes du système que la barre des menus fait sur un service : ouvrir son adresse, copier sa cible. Ils vivaient
// dans `DockerActions` (les gestes SSH du serveur, partis avec le module privé en P2f) sans rien lui devoir.

import AppKit
import Foundation

public enum ActionsSysteme {

    /// Ouvre une URL HTTP dans le navigateur par défaut.
    public static func openURL(_ raw: String) {
        guard let url = URL(string: raw) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Copie une chaîne dans le presse-papiers du système.
    public static func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
