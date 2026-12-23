// ServiceMeta.swift
//
// Métadonnées statiques d'un service, telles que dumpées par le back Python
// dans `services.json` du dossier d'état du moteur. Contient nom humain, type, target,
// criticité — tout ce qui n'est PAS dans le state.json runtime.

import Foundation

/// Métadonnées d'un service (config statique).
public struct ServiceMeta: Decodable, Hashable, Sendable {
    public var id: String = ""           // injecté depuis la clé du dict parent
    public let name: String
    public let type: ServiceType
    public let critical: Bool
    public let url: String?
    public let host: String?
    public let port: Int?
    public let container: String?
    /// ssh-json : chemin du contrat de santé sur l'hôte distant.
    public let path: String?
    /// ssh-json : sonde lue dans ce contrat (nil = entrée « agrégateur »).
    public let checkKey: String?
    public let webUrl: String?         // URL WebUI optionnelle (≠ url de check)
    public let monitoredBy: [String]

    /// Le même type ouvert que le moteur (P2f) : libellé et symbole des types de l'atelier viennent de leur module.
    public typealias ServiceType = TypeDeService

    enum CodingKeys: String, CodingKey {
        case name, type, critical, url, host, port, container, path
        case checkKey = "key"
        case monitoredBy = "monitored_by"
        case webUrl = "web_url"
    }

    /// String descriptive de la cible (URL pour HTTP, host:port pour TCP, container).
    public var targetLabel: String { cible(RegistreMoteur.produit) }

    func cible(_ registre: RegistreMoteur) -> String {
        switch type {
        case .http: return url ?? "?"
        case .tcp:
            guard let h = host, let p = port else { return "?" }
            return "\(h):\(p)"
        case .json:
            return url.map { "réponse JSON de \($0)" } ?? "fichier JSON \((path as NSString?)?.lastPathComponent ?? "?")"
        default:
            return registre.sonde(type)?.cible(self) ?? "type de sonde inconnu : \(type.rawValue)"
        }
    }
}
