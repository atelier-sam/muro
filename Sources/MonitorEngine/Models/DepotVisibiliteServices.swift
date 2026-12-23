// DepotVisibiliteServices.swift
//
// Où `VisibiliteServices` lit et écrit : le services.yaml que le moteur relit, par la SOURCE DE CONFIGURATION du
// produit (`SourceDeConfiguration` ; dans le produit privé, celui du serveur par scp, même copie locale que le moteur, via
// le module privé du moteur), mais avec les garde-fous qui manquaient au helper Python :
//
//  - on lit TOUJOURS la version fraîche du serveur avant de modifier, jamais la copie locale (qui peut avoir
//    jusqu'à 5 min de retard : une édition faite entre-temps à la main serait écrasée) ;
//  - la version d'avant est gardée à côté (`services.yaml.avant-visibilite`) avant toute écriture ;
//  - après l'écriture, le fichier distant est RELU et doit être identique à ce qu'on a écrit ; sinon l'erreur
//    est dite (jamais un « ok » sur un fichier qui n'a pas changé) ;
//  - la copie locale est mise à jour dans la foulée, pour que le moteur voie le changement au relevé suivant
//    au lieu d'attendre la fin des 5 minutes de son cache (`SourceDeConfiguration.copieModifieeApres`) ;
//  - deux bascules rapprochées ne se croisent pas : lire-modifier-écrire passe une à une.
//
// Écriture sur place (scp directement sur le fichier, comme le faisait le helper) : le fichier est susceptible
// d'être monté tel quel dans un conteneur, un `mv` d'un fichier temporaire changerait son inode et le conteneur
// continuerait de lire l'ancien.

import Foundation

/// Le fichier services.yaml distant, lu et écrit en bloc. Isolé pour être remplacé par un faux dans les tests.
public protocol TransportServicesYAML: Sendable {
    func lire() async throws -> String
    func ecrire(_ contenu: String) async throws
}

// Le transport scp vers le serveur (`TransportScp`) vit dans le module privé depuis P2f : c'est la SOURCE DE
// CONFIGURATION du produit qui le fournit (`SourceDeConfiguration.transportEdition`), pour que l'écran écrive là où le
// moteur lit.

public actor DepotVisibiliteServices {

    /// Ce que l'écran montre : la liste, et d'où elle vient.
    public struct Releve: Equatable, Sendable {
        public let lignes: [VisibiliteServices.Ligne]
        /// Vrai si le serveur n'a pas répondu et que la liste vient de la copie locale : on peut la lire, pas
        /// la modifier.
        public let depuisLaCopieLocale: Bool
        public let raison: String?
    }

    private let transport: any TransportServicesYAML
    private let cache: URL
    private let sauvegarde: URL
    private var derniere: Task<Void, Never> = Task {}

    /// `transport` et `cache` : par défaut ceux de la source de configuration du produit (produit privé, scp vers le serveur et
    /// la copie locale que le moteur relit).
    public init(transport: (any TransportServicesYAML)? = nil, cache: URL? = nil) {
        let source = RegistreMoteur.produit.source
        let cache = cache ?? source.copieLocale
        self.transport = transport ?? source.transportEdition
        self.cache = cache
        self.sauvegarde = Self.sauvegarde(de: cache)
        self.leFichier = source.leFichier
    }

    /// Le fichier comme sujet des phrases d'erreur, dit par la source du produit (« Le fichier du serveur »).
    private let leFichier: String

    /// Où la version d'avant une écriture est gardée, à côté de la copie `cache` (l'écran de visibilité le dit).
    public static func sauvegarde(de cache: URL) -> URL {
        cache.deletingLastPathComponent().appending(path: "services.yaml.avant-visibilite")
    }

    public nonisolated var cheminSauvegarde: URL { sauvegarde }

    // MARK: Lire

    /// La liste fraîche du serveur ; à défaut, la copie locale (dite comme telle).
    public func lire() async throws -> Releve {
        try await enFile { [self] in
            do {
                let texte = try await transport.lire()
                let lignes = try VisibiliteServices.lister(yaml: texte)
                ecrireCache(texte)
                return Releve(lignes: lignes, depuisLaCopieLocale: false, raison: nil)
            } catch let erreur as VisibiliteServices.Erreur {
                guard case .transport(let raison) = erreur,
                      let local = try? String(contentsOf: cache, encoding: .utf8),
                      let lignes = try? VisibiliteServices.lister(yaml: local) else { throw erreur }
                return Releve(lignes: lignes, depuisLaCopieLocale: true, raison: raison)
            }
        }
    }

    // MARK: Changer

    /// Rend le service surveillé (ou non) par le Mac, et la liste qui en résulte.
    public func regler(id: String, visible: Bool) async throws -> [VisibiliteServices.Ligne] {
        try await enFile { [self] in
            let avant = try await transport.lire()
            let apres = try VisibiliteServices.regler(yaml: avant, id: id, visible: visible)
            if apres != avant {
                try Data(avant.utf8).write(to: sauvegarde, options: .atomic)
                try await transport.ecrire(apres)
                let relu = try await transport.lire()
                guard relu == apres else {
                    if relu == avant {
                        throw VisibiliteServices.Erreur.transport("\(leFichier) n'a pas changé : l'écriture n'a pas été prise en compte.")
                    }
                    throw VisibiliteServices.Erreur.transport(
                        "\(leFichier) a changé pendant l'écriture (une autre édition). Vérifie services.yaml ; l'état d'avant est gardé dans \(sauvegarde.path).")
                }
            }
            ecrireCache(apres)
            return try VisibiliteServices.lister(yaml: apres)
        }
    }

    // MARK: Interne

    /// Une opération à la fois : sans cela, deux bascules rapprochées liraient la même version et la seconde
    /// écraserait la première. (Un acteur est ré-entrant à chaque `await`, il ne suffit pas.)
    private func enFile<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let precedente = derniere
        let tache = Task<T, Error> {
            await precedente.value
            return try await operation()
        }
        derniere = Task { _ = await tache.result }
        return try await tache.value
    }

    /// La copie locale suit, sans rien casser : un échec ici n'empêche rien (le moteur la rafraîchira seul).
    private nonisolated func ecrireCache(_ texte: String) {
        try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(texte.utf8).write(to: cache, options: .atomic)
    }
}
