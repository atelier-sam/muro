// InstallationCatalogue.swift
//
// Installer un plugin du catalogue (PLAN §5, V5 ; décision 4 du brief), dans cet ordre et sans raccourci :
//
//  1. télécharger le `.wasm` de la fiche (16 Mio au plus, `EmpreintesPlugin.moduleMax`, le plafond de la boîte) ;
//  2. refuser une archive, puis tout ce qui n'est pas un module WebAssembly ;
//  3. SHA-256 du module == celui de la fiche SIGNÉE (différent = refus, rien n'est écrit) ;
//  4. le manifeste que le module porte (`SectionManifesteWasm`) se lit par les règles du contrat ET égale celui de la fiche ;
//  5. écrire `plugin.json` (les octets du module) et le module dans un dossier CACHÉ du dossier des plugins (la découverte ne
//     suit pas les dossiers cachés), puis le mettre à sa place d'un seul renommage.
//
// Rien ici n'APPROUVE : le plugin posé est découvert comme n'importe quel plugin du dossier, et passe par l'approbation
// EXISTANTE (`ApprobationsPlugins`, empreintes recalculées sur le disque). Une mise à jour change l'empreinte du module :
// le plugin est suspendu jusqu'au geste de la personne (approbation complète, ou confirmation simple si ses capacités ne
// montent pas, `PropositionCatalogue`).
//
// Un plugin que la personne a mis elle-même dans son dossier (sans la marque `.catalogue`) n'est JAMAIS remplacé : son
// dossier peut contenir son code source.

import Foundation

/// Un module téléchargé et vérifié, prêt à poser.
public struct ModuleVerifie: Equatable, Sendable {
    public let fiche: FicheCatalogue
    public let module: Data
    /// Le `plugin.json` porté par le module, octet pour octet.
    public let manifeste: Data
}

public enum InstallationCatalogue {
    /// La marque d'un dossier posé par le catalogue (cachée, jamais lue comme code, jamais empreinte) : la fiche installée.
    public static let marque = ".catalogue"

    /// Étapes 1 à 4.
    public static func telechargerEtVerifier(_ fiche: FicheCatalogue, telecharger: TelechargeurCatalogue) async
        -> Result<ModuleVerifie, ErreurCatalogue> {
        guard let url = URL(string: fiche.wasm), IndexCatalogue.adresseHttps(fiche.wasm) else {
            return .failure(ErreurCatalogue(.wasmInvalide, fiche.id))
        }
        let octets: Data
        switch await telecharger(url, EmpreintesPlugin.moduleMax) {
        case .failure(let e): return .failure(e)
        case .success(let d): octets = d
        }
        return verifier(octets, fiche: fiche)
    }

    /// Étapes 2 à 4, sur des octets déjà là (pur).
    public static func verifier(_ octets: Data, fiche: FicheCatalogue) -> Result<ModuleVerifie, ErreurCatalogue> {
        if let a = SectionManifesteWasm.archive([UInt8](octets.prefix(512))) { return .failure(ErreurCatalogue(.archive, a)) }
        let sha = EmpreintesPlugin.sha256(octets)
        guard sha == fiche.sha256 else {
            return .failure(ErreurCatalogue(.empreinteDifferente, "\(sha.prefix(12)) au lieu de \(fiche.sha256.prefix(12))"))
        }
        let section: Data
        switch SectionManifesteWasm.lire(octets) {
        case .failure(let e): return .failure(e)
        case .success(let s): section = s
        }
        let porte: ManifestePlugin
        do { porte = try ManifestePlugin.depuis(json: section) } catch {
            return .failure(ErreurCatalogue(.manifesteInvalide, "manifeste du module : \(error.code.rawValue)"))
        }
        guard porte == fiche.manifeste else {
            return .failure(ErreurCatalogue(.manifesteDifferent, "le module porte un autre manifeste que la fiche"))
        }
        guard case .wasm = porte.transport else { return .failure(ErreurCatalogue(.transportNonWasm, porte.transport.nom)) }
        return .success(ModuleVerifie(fiche: fiche, module: octets, manifeste: section))
    }

    /// Ce que la marque d'un dossier dit. Seul un fichier qui n'existe pas vaut « pas de marque ».
    public static func lireMarque(dossier: URL) -> MarqueCatalogue {
        let fichier = dossier.appending(path: marque)
        var infos = stat()
        if lstat(fichier.path, &infos) != 0, errno == ENOENT || errno == ENOTDIR { return .absente }
        if let d = try? Data(contentsOf: fichier), d.count < 4096, let o = try? JSONDecoder().decode(OrigineCatalogue.self, from: d) {
            return .lue(o)
        }
        guard case .valide(let m, _) = DecouvertePlugins.lireManifeste(dossier: dossier, id: dossier.lastPathComponent) else {
            return .illisible(version: nil)
        }
        return .illisible(version: m.version)
    }

    /// Étape 5 : pose le module dans `racine/<id>/`. Lève si un plugin de même identifiant, qui n'est pas du catalogue, y est.
    @discardableResult
    public static func installer(_ m: ModuleVerifie, dans racine: URL) throws(ErreurCatalogue) -> URL {
        let fm = FileManager.default
        let id = m.fiche.id
        guard case .wasm(let nomModule, _) = m.fiche.manifeste.transport else { throw ErreurCatalogue(.transportNonWasm, id) }
        let cible = racine.appending(path: id, directoryHint: .isDirectory)
        if fm.fileExists(atPath: cible.path), lireMarque(dossier: cible) == .absente {
            throw ErreurCatalogue(.pasDuCatalogue, id)
        }
        let jeton = UUID().uuidString.prefix(8)
        let neuf = racine.appending(path: ".installation-\(id)-\(jeton)", directoryHint: .isDirectory)
        let ancien = racine.appending(path: ".ancien-\(id)-\(jeton)", directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: neuf, withIntermediateDirectories: true)
            try m.manifeste.write(to: neuf.appending(path: DecouvertePlugins.nomManifeste), options: .atomic)
            try m.module.write(to: neuf.appending(path: nomModule), options: .atomic)
            try JSONEncoder().encode(OrigineCatalogue(m.fiche)).write(to: neuf.appending(path: Self.marque), options: .atomic)
            if fm.fileExists(atPath: cible.path) {
                try fm.moveItem(at: cible, to: ancien)
                do { try fm.moveItem(at: neuf, to: cible) } catch {
                    // Remettre l'ancien à sa place : le plugin d'avant reste plutôt que rien.
                    try? fm.moveItem(at: ancien, to: cible)
                    throw error
                }
                try? fm.removeItem(at: ancien)
            } else {
                try fm.moveItem(at: neuf, to: cible)
            }
        } catch {
            try? fm.removeItem(at: neuf)
            throw ErreurCatalogue(.ecriture, (error as NSError).localizedDescription)
        }
        return cible
    }
}
