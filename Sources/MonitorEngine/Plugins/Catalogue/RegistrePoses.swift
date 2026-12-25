// RegistrePoses.swift
//
// Ce que la bibliothèque a posé sur ce Mac, noté par l'app au moment où elle le pose, HORS du dossier des plugins. Sert quand l'index
// n'est plus là pour le prouver (hors ligne, version dépassée) : on sait encore d'où vient ce dossier et qui l'a publié, sans aller
// jusqu'au sceau. Comme le registre des approbations, ce fichier n'est pas signé.

import Foundation

public struct PoseBibliotheque: Codable, Equatable, Sendable {
    public let version: String
    /// Les empreintes de `plugin.json` et du module, telles que l'app les a écrits.
    public let manifeste: String
    public let module: String
    public let auteur: String
    public let source: String
}

public struct RegistrePoses: Sendable {
    public let fichier: URL
    private static let tailleMax = 1024 * 1024

    public init(fichier: URL) { self.fichier = fichier }

    /// Une note qui ne s'écrit pas ne coûte qu'une phrase : le plugin se dira « Non vérifié ».
    public func noter(_ m: ModuleVerifie) {
        var tous = lire()
        tous[m.fiche.id] = PoseBibliotheque(version: m.fiche.version, manifeste: EmpreintesPlugin.sha256(m.manifeste), module: m.fiche.sha256,
                                            auteur: m.fiche.auteur, source: m.fiche.source)
        let encodeur = JSONEncoder()
        encodeur.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let d = try? encodeur.encode(tous) else { return }
        try? FileManager.default.createDirectory(at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: fichier, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fichier.path)
    }

    /// La pose notée, si ce qui est dans le dossier est encore ce qui a été posé.
    public func pose(_ id: String, empreinte: EmpreintePlugin?) -> PoseBibliotheque? {
        guard let empreinte, let p = lire()[id], p.manifeste == empreinte.manifeste, !empreinte.fichiers.isEmpty,
              empreinte.fichiers.values.allSatisfy({ $0 == p.module }),
              // Les règles de l'index : l'auteur est montré, la source s'ouvre au toucher.
              PublicationCatalogue.compteGitHub(p.auteur), IndexCatalogue.adresseHttps(p.source) else { return nil }
        return p
    }

    private func lire() -> [String: PoseBibliotheque] {
        guard let d = try? Data(contentsOf: fichier), d.count <= Self.tailleMax else { return [:] }
        return (try? JSONDecoder().decode([String: PoseBibliotheque].self, from: d)) ?? [:]
    }
}
