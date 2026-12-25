// RetraitsInstalles.swift
//
// Ce qu'un retrait de l'index fait aux plugins de CE Mac. Quatre règles :
//
//  1. un plugin posé par la bibliothèque (marque `.catalogue`) dont la version est retirée s'ARRÊTE, et la raison est dite. Rien
//     n'est supprimé : son dossier et ses réglages restent ;
//  2. l'arrêt est NOTÉ dans le registre des approbations (`ApprobationsPlugins`), pas seulement déduit de l'index : il tient
//     sans réseau, après une relance, et même si la copie de l'index est effacée ;
//  3. l'app ne relance jamais seule. Une nouvelle version passe par l'approbation complète ; un retrait LEVÉ par un index plus
//     récent laisse éteinte la version qu'il visait, la personne la rallume. Une autre version, qu'elle a approuvée depuis, n'est
//     pas touchée ;
//  4. un MODULE retiré s'arrête partout, d'où qu'il vienne : dossier d'un autre nom, autre version, sans marque, posé à la main. Le
//     registre garde toutes les empreintes retirées, pas seulement celles des plugins présents : un module donné plus tard, hors
//     ligne, est refusé avant l'accord. Changer un octet du module change son empreinte : ceci arrête la redistribution du même
//     fichier, pas un auteur décidé à recommencer.
//
// Une marque illisible reste celle de la bibliothèque : le retrait se juge sur la version du manifeste.
// L'identifiant et la version, eux, ne concernent pas un plugin que la personne a déposé elle-même : la bibliothèque ne répond des
// noms que pour ce qu'elle a posé.

import Foundation

/// Un plugin arrêté : la version visée, pourquoi, et l'index qui l'a dit.
public struct ArretPlugin: Codable, Equatable, Sendable {
    public let version: String
    public let raison: TextesPublies
    /// L'instant du retrait (secondes depuis 1970).
    public let le: Int
    /// `genere` de l'index qui l'a annoncé : seul un index plus récent peut le lever.
    public let vu: Int
    /// Arrêté par l'empreinte de son module, et non par son nom. Absent des notes d'avant.
    public let parModule: Bool?

    public init(version: String, raison: TextesPublies, le: Int, vu: Int, parModule: Bool? = nil) {
        self.version = version; self.raison = raison; self.le = le; self.vu = vu; self.parModule = parModule
    }

    public var phrase: String {
        // Le nom et la version du dossier ne sont pas ceux que la bibliothèque a retirés : ne pas les dire.
        parModule == true ? L("La bibliothèque a retiré ce plugin, quel que soit son nom : \(raison.enService)")
            : L("La bibliothèque a retiré la version \(version) : \(raison.enService)")
    }
}

/// Toutes les empreintes que l'index retire, avec la raison à dire.
public struct ModulesRetires: Codable, Equatable, Sendable {
    public struct Retrait: Codable, Equatable, Sendable {
        public let raison: TextesPublies
        public let le: Int
    }

    /// `genere` de l'index qui les a dites : un index plus ancien n'y change rien.
    public let vu: Int
    public let par: [String: Retrait]

    public init(_ index: IndexCatalogue) {
        vu = index.genere
        // Deux retraits peuvent citer le même module : le premier parle.
        par = Dictionary(index.retraits.flatMap { r in r.modules.map { ($0, Retrait(raison: r.raison, le: r.le)) } },
                         uniquingKeysWith: { premier, _ in premier })
    }

    /// L'arrêt d'un plugin dont un fichier a une de ces empreintes.
    func arret(_ empreinte: EmpreintePlugin, version: String) -> ArretPlugin? {
        empreinte.fichiers.values.sorted().lazy.compactMap { par[$0] }.first.map {
            ArretPlugin(version: version, raison: $0.raison, le: $0.le, vu: vu, parModule: true)
        }
    }
}

/// Ce que la lecture d'un index change au registre.
public struct ChangementsRetraits: Equatable, Sendable {
    public var arrets: [String: ArretPlugin] = [:]
    public var leves: Set<String> = []
    /// Les empreintes retirées, quand elles ne sont plus celles du registre. Elles remplacent les siennes.
    public var modules: ModulesRetires?
    public var estVide: Bool { arrets.isEmpty && leves.isEmpty && modules == nil }

    /// `installes` : la version de chaque plugin présent que la bibliothèque a posé (`MarqueCatalogue.version`). `sansMarque` : ceux que la personne a posés
    /// elle-même. Une note qui reste pour l'un d'eux vient d'un plugin d'avant, au même identifiant : elle se lève. Pur.
    public static func calculer(index: IndexCatalogue, installes: [String: String], sansMarque: Set<String> = [],
                                notes: [String: ArretPlugin], modules: ModulesRetires? = nil) -> ChangementsRetraits {
        var c = ChangementsRetraits(leves: sansMarque.intersection(notes.keys))
        let retires = ModulesRetires(index)
        if retires.par != modules?.par ?? [:], retires.vu >= modules?.vu ?? 0 { c.modules = retires }
        for (id, version) in installes {
            let note = notes[id].flatMap { $0.version == version ? $0 : nil }
            if let r = index.retrait(id, version: version) {
                if note == nil || note?.raison != r.raison || note?.le != r.le {
                    c.arrets[id] = ArretPlugin(version: version, raison: r.raison, le: r.le, vu: index.genere)
                }
            } else if let note, index.genere > note.vu {
                c.leves.insert(id)
            }
        }
        return c
    }
}
