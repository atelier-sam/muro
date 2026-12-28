// ActionsSysteme.swift
//
// Le geste du système fait sur un service : ouvrir son adresse. Il vivait dans `DockerActions` (les gestes SSH du serveur,
// partis avec le module privé en P2f) sans rien lui devoir.

import AppKit
import Foundation

public enum ActionsSysteme {

    /// Ouvre une URL HTTP dans le navigateur par défaut.
    public static func openURL(_ raw: String) {
        guard let url = URL(string: raw) else { return }
        NSWorkspace.shared.open(url)
    }
}
