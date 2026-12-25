// DecouvertePlugins.swift
//
// Où vivent les plugins et comment on les trouve. Un plugin = un dossier
// `~/Library/Application Support/AtelierDashboard/plugins/<id>/` qui contient `plugin.json`. Le nom du dossier
// EST l'identifiant : un manifeste qui dit autre chose est refusé (sinon deux dossiers pourraient se disputer
// une même approbation).
//
// La découverte ne lance rien, ne lit que `plugin.json` (64 Ko au plus) et ne suit pas les dossiers cachés.

import Foundation

public enum LectureManifeste: Sendable, Equatable {
    case valide(ManifestePlugin, octets: Data)
    case invalide(String)
}

public struct PluginDecouvert: Sendable, Equatable {
    /// Le nom du dossier.
    public let id: String
    public let dossier: URL
    public let lecture: LectureManifeste

    public var manifeste: ManifestePlugin? {
        if case .valide(let m, _) = lecture { return m }
        return nil
    }

    public init(id: String, dossier: URL, lecture: LectureManifeste) {
        self.id = id; self.dossier = dossier; self.lecture = lecture
    }
}

public enum DecouvertePlugins {
    public static let nomManifeste = "plugin.json"

    /// `~/Library/Application Support/AtelierDashboard/plugins`
    public static func dossierParDefaut(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/\(IdentiteProduit.courante.nomCourt)/plugins", isDirectory: true)
    }

    /// `~/Library/Application Support/AtelierDashboard/plugins-approbations.json` : hors du dossier des plugins,
    /// pour qu'un plugin ne l'ait pas sous la main.
    public static func registreParDefaut(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/\(IdentiteProduit.courante.nomCourt)/plugins-approbations.json")
    }

    /// Les plugins du dossier, triés par identifiant. Dossier absent = aucun plugin.
    public static func decouvrir(dans racine: URL) -> [PluginDecouvert] {
        let fm = FileManager.default
        guard let noms = try? fm.contentsOfDirectory(atPath: racine.path) else { return [] }
        var trouves: [PluginDecouvert] = []
        for nom in noms.sorted() where !nom.hasPrefix(".") {
            let dossier = racine.appendingPathComponent(nom, isDirectory: true)
            var estDossier: ObjCBool = false
            guard fm.fileExists(atPath: dossier.path, isDirectory: &estDossier), estDossier.boolValue else { continue }
            trouves.append(PluginDecouvert(id: nom, dossier: dossier, lecture: lireManifeste(dossier: dossier, id: nom)))
        }
        return trouves
    }

    static func lireManifeste(dossier: URL, id: String) -> LectureManifeste {
        let chemin = dossier.appendingPathComponent(nomManifeste).path
        var etat = stat()
        guard stat(chemin, &etat) == 0 else { return .invalide("Pas de fichier plugin.json dans ce dossier.") }
        guard (etat.st_mode & S_IFMT) == S_IFREG else { return .invalide("plugin.json n'est pas un fichier ordinaire.") }
        guard etat.st_size <= ManifestePlugin.tailleMax else {
            return .invalide(ErreurContrat(.tailleExcessive, "\(etat.st_size) octets").phrase)
        }
        guard let octets = FileManager.default.contents(atPath: chemin) else { return .invalide("plugin.json est illisible.") }
        do {
            let manifeste = try ManifestePlugin.depuis(json: octets)
            guard manifeste.id == id else {
                return .invalide("Le dossier s'appelle « \(id) » mais le manifeste dit « \(manifeste.id) » : les deux doivent être identiques.")
            }
            return .valide(manifeste, octets: octets)
        } catch {
            return .invalide(error.phrase)
        }
    }
}
