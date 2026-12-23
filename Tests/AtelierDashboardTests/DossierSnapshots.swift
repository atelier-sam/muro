import Foundation

/// Dossier de sortie des captures : `build/snapshots/<nom>` À CÔTÉ DU DÉPÔT, calculé depuis ce
/// fichier source. Il était écrit en dur (`/Volumes/Crucial/…`) dans onze tests : le disque a été
/// remplacé le 14/10 et chacun écrivait vers un chemin disparu. Le dépôt peut changer de disque ou
/// de nom, ce chemin le suit.
enum DossierSnapshots {
    /// Racine du dépôt : Tests/AtelierDashboardTests/DossierSnapshots.swift → trois niveaux plus haut.
    static let depot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static let racine = depot.appendingPathComponent("build/snapshots", isDirectory: true)

    static func url(_ nom: String) -> URL { racine.appendingPathComponent(nom, isDirectory: true) }
}
