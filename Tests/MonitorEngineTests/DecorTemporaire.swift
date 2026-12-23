// DecorTemporaire.swift
//
// Un dossier temporaire et des faux exécutables `/bin/sh`, pour les épreuves du cœur qui tuent un fils à l'échéance
// (`EcheancesSansFileGlobaleTests`, avec `FauxQuiDort`). Le même `Decor` vit, plus riche (il sait bâtir un
// `OuvrirSessionClient`), dans `Tests/ModuleSessionsClaudeTests/OuvrirSessionClientTests.swift` : le lanceur de sessions a
// quitté le cœur avec le lot L7 de la publication (17/12), et un banc de tests ne se partage pas entre deux cibles.

import Foundation

final class Decor: @unchecked Sendable {
    let dossier: URL

    init() throws {
        // Chemin court : certains tests créent des liens et des sockets.
        dossier = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("decor-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
    }

    /// Écrit un script `/bin/sh` exécutable et rend son URL.
    func faux(_ corps: String, nom: String = "faux") throws -> URL {
        let url = dossier.appendingPathComponent(nom)
        try ("#!/bin/sh\n" + corps + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func nettoyer() { try? FileManager.default.removeItem(at: dossier) }
}
