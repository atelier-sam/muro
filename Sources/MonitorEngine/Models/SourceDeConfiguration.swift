// SourceDeConfiguration.swift
//
// D'OÙ le moteur lit `services.yaml` (P2f, « publication : unités de l'atelier en modules »). Avant, le cœur ne savait
// le lire qu'en le copiant du serveur domestique par scp (`ConfigLoader`) : sans cache, aucun service chez quelqu'un
// d'autre. Depuis, c'est un PROTOCOLE :
//  - la source scp du serveur (avec sa copie locale, ses 5 min, son comportement hors ligne) vit dans le module
//    du moteur privé (source distante) et s'inscrit par `ExtensionMoteur` ;
//  - le cœur a une source LOCALE (un fichier, `SourceConfigurationLocale`), celle d'une build sans module ; l'app privée
//    ne l'utilise pas.
// La même source fournit le TRANSPORT de l'écran de visibilité (`DepotVisibiliteServices`) : l'écran écrit là où le
// moteur lit, jamais ailleurs.

import Foundation
import Yams

/// Erreurs de lecture de la configuration.
public enum ConfigError: Error, LocalizedError, Sendable {
    case yamlParseFailed(String)
    case scpFailed(String)
    case noCacheAvailable
    /// Source locale : le fichier n'existe pas (une build sans module, avant que la personne écrive sa config).
    case configurationLocaleAbsente(String)

    public var errorDescription: String? {
        switch self {
        case .yamlParseFailed(let msg): return "YAML parse failed: \(msg)"
        case .scpFailed(let msg): return "SCP failed: \(msg)"
        case .noCacheAvailable: return "Impossible de charger services.yaml : ni cache ni SCP"
        case .configurationLocaleAbsente(let chemin): return "Aucune configuration des services : \(chemin) n'existe pas"
        }
    }
}

/// Où le moteur lit sa configuration, et où l'écran de visibilité l'écrit.
public protocol SourceDeConfiguration: Sendable {
    /// La copie que le moteur LIT (son âge va dans services.json, `config_age_seconds` ; l'écran de visibilité la met à
    /// jour après une écriture pour que le moteur la relise au relevé suivant).
    var copieLocale: URL { get }
    /// Charge la config. `forcerLaRelecture` : refaire la copie même si elle est fraîche (sans effet pour un fichier).
    func charger(forcerLaRelecture: Bool) async throws -> WatchdogConfig
    /// Le fichier source, lu et écrit en bloc par l'écran de visibilité.
    var transportEdition: any TransportServicesYAML { get }
    /// Où vit le fichier source, dit dans une phrase (« sur le serveur ») : P4, le cœur ne nomme plus la machine de
    /// l'atelier, la source le dit elle-même (écran de visibilité, erreurs d'écriture).
    var ouVitLeFichier: String { get }
    /// Le fichier source comme sujet d'une phrase (« Le fichier du serveur »).
    var leFichier: String { get }
    /// La copie locale EST la configuration (un fichier posé sur ce Mac) : absente, aucun service n'est à surveiller. La copie
    /// d'un fichier distant (le serveur), absente, n'a seulement pas encore été faite : elle ne dit rien (P4b).
    var copieAbsenteDitAucunService: Bool { get }
}

extension SourceDeConfiguration {
    /// Une source du cœur : le fichier est sur ce Mac.
    public var ouVitLeFichier: String { "sur ce Mac" }
    public var leFichier: String { "Le fichier services.yaml" }
    public var copieAbsenteDitAucunService: Bool { false }
}

// MARK: - Rien à surveiller (P4b)

/// Le mur doit-il dire « Aucun service surveillé » et comment en ajouter, plutôt qu'un « Connexion aux services… » qui ne finirait
/// jamais ? Une installation neuve du produit public n'a pas de `services.yaml` : le moteur attend une configuration et
/// n'écrit aucun état, la tuile tournait sans fin (P4b, 01/12). Pur, testé (`ServicesAConfigurerTests`).
public enum ServicesAConfigurer {
    /// Vrai seulement si le moteur ne rapporte AUCUN service ET que la configuration n'en déclare aucun pour ce Mac : copie
    /// absente quand elle EST la source (`copieAbsente`), ou fichier lu sans service `monitored_by: [mac]`. Un fichier
    /// illisible ne dit pas « aucun » (il dit « illisible », ailleurs) : faux.
    public static func verdict(rapportes: Int, copie: Data?, copieAbsenteDitAucunService: Bool) -> Bool {
        guard rapportes == 0 else { return false }
        guard let copie else { return copieAbsenteDitAucunService }
        guard let config = try? WatchdogConfig.depuisYAML(copie) else { return false }
        return config.servicesMac.isEmpty
    }

    /// Le même verdict sur la source du produit : la copie n'est lue que si le moteur ne rapporte rien.
    public static func verdict(rapportes: Int, source: any SourceDeConfiguration) -> Bool {
        guard rapportes == 0 else { return false }
        let copie = FileManager.default.fileExists(atPath: source.copieLocale.path)
            ? (try? Data(contentsOf: source.copieLocale)) ?? Data([0xFF]) : nil   // illisible : jamais « aucun »
        return verdict(rapportes: 0, copie: copie, copieAbsenteDitAucunService: source.copieAbsenteDitAucunService)
    }
}

extension SourceDeConfiguration {
    /// Vrai si la copie locale a été écrite après `date` (cf `SourcesDeConfiguration.modifieeApres`).
    public func copieModifieeApres(_ date: Date) -> Bool {
        SourcesDeConfiguration.modifieeApres(date, copie: copieLocale)
    }
}

public enum SourcesDeConfiguration {
    /// Vrai si `copie` a été écrite après `date`. L'écran de visibilité (`DepotVisibiliteServices`) la met à jour dès
    /// qu'il change un service : le moteur la relit alors au prochain relevé au lieu d'attendre la fin de ses 5 minutes,
    /// ce qui rendait « pris en compte sous 30 s » faux.
    public static func modifieeApres(_ date: Date, copie: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: copie.path),
              let mtime = attrs[.modificationDate] as? Date else { return false }
        return mtime > date
    }

    /// Âge de `copie` en secondes, nil si elle n'existe pas.
    public static func age(_ copie: URL, maintenant: Date = Date()) -> Int? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: copie.path),
              let mtime = attrs[.modificationDate] as? Date else { return nil }
        return max(0, Int(maintenant.timeIntervalSince(mtime)))
    }
}

extension WatchdogConfig {
    /// Décode `services.yaml`. Une seule implémentation pour toutes les sources (Yams reste une dépendance du cœur).
    public static func depuisYAML(_ data: Data) throws -> WatchdogConfig {
        guard let texte = String(data: data, encoding: .utf8) else {
            throw ConfigError.yamlParseFailed("non-UTF8 content")
        }
        do {
            return try YAMLDecoder().decode(WatchdogConfig.self, from: texte)
        } catch {
            throw ConfigError.yamlParseFailed("\(error)")
        }
    }
}

// MARK: - La source locale du cœur

/// Un `services.yaml` posé sur ce Mac, lu tel quel à chaque chargement. Pas de copie : le fichier EST la copie.
public struct SourceConfigurationLocale: SourceDeConfiguration {
    public let fichier: URL

    /// Par défaut à côté de l'état du moteur (`StatePersistence.stateURL`).
    public init(fichier: URL? = nil) {
        self.fichier = fichier ?? StatePersistence.stateURL.deletingLastPathComponent().appending(path: "services.yaml")
    }

    public var copieLocale: URL { fichier }
    /// Le fichier EST la configuration : absent, rien n'est à surveiller.
    public var copieAbsenteDitAucunService: Bool { true }

    public func charger(forcerLaRelecture: Bool) async throws -> WatchdogConfig {
        guard FileManager.default.fileExists(atPath: fichier.path) else {
            throw ConfigError.configurationLocaleAbsente(fichier.path)
        }
        return try WatchdogConfig.depuisYAML(try Data(contentsOf: fichier))
    }

    public var transportEdition: any TransportServicesYAML { TransportFichierLocal(fichier: fichier) }
}

/// L'écran de visibilité sur un fichier local : lire et écrire le fichier lui-même.
public struct TransportFichierLocal: TransportServicesYAML {
    public let fichier: URL

    public func lire() async throws -> String {
        guard let data = try? Data(contentsOf: fichier), let texte = String(data: data, encoding: .utf8) else {
            throw VisibiliteServices.Erreur.transport("\(fichier.path) est illisible ou absent.")
        }
        return texte
    }

    public func ecrire(_ contenu: String) async throws {
        do {
            try Data(contenu.utf8).write(to: fichier)
        } catch {
            throw VisibiliteServices.Erreur.transport("\(fichier.path) n'a pas pu être écrit : \(error.localizedDescription)")
        }
    }
}
