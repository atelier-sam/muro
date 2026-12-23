// PropositionCatalogue.swift
//
// Ce que la galerie PROPOSE pour une fiche, au vu de ce qui est installé et de ce que la personne a approuvé (PLAN §5, V5 ;
// décision 5 du brief). Pur, testé, et RELU par le modèle juste avant d'écrire : la règle vit ici, pas dans la vue.
//
//  - rien n'est jamais automatique : la galerie propose, la personne fait le geste ;
//  - une mise à jour dont les capacités MONTENT (un site, un jeton, une commande, une connexion de plus) passe par
//    l'approbation COMPLÈTE, avec ce qui s'ajoute en rouge ;
//  - capacités égales ou en baisse, par rapport à ce que la personne a APPROUVÉ : une confirmation simple, qui vaut accord ;
//  - ce qu'on ne sait pas comparer (approbation d'avant la V1.9, plugin jamais approuvé, coupé ou refusé) : approbation
//    complète. Le doute ne se résout jamais vers le geste le plus léger ;
//  - une version du catalogue plus ANCIENNE que celle installée n'est pas proposée (une descente reste le geste explicite de
//    l'écran d'approbation, jamais une proposition) ;
//  - un plugin de même identifiant ajouté par la personne elle-même : rien n'est proposé, le catalogue ne l'écrase pas.

import Foundation

public enum PropositionCatalogue: Equatable, Sendable {
    /// Pas installé : « Installer », puis l'approbation complète.
    case installer
    /// Installé, même version et même module.
    case aJour
    /// Une version plus récente au catalogue.
    case miseAJour(de: String, a: String, evolution: CapacitesPlugin.Evolution?, confirmation: Confirmation)
    /// Le catalogue a une version plus ancienne que celle installée : rien n'est proposé.
    case plusAncienne(installee: String, catalogue: String)
    /// Un plugin du même identifiant que la personne a posé elle-même.
    case pasDuCatalogue

    public enum Confirmation: Equatable, Sendable {
        /// « Mettre à jour » vaut accord : rien de plus n'est demandé.
        case simple
        /// L'écran d'approbation complet, avec le diff.
        case complete
    }

    /// Ce qui est installé de ce plugin, tel que le dossier et le registre le disent.
    public struct Installe: Equatable, Sendable {
        /// nil : un dossier de même nom sans marque du catalogue (posé par la personne).
        public let origineCatalogue: (version: String, sha256: String)?
        /// L'accord du registre, s'il y en a un.
        public let accord: EnregistrementPlugin?

        public init(origineCatalogue: (version: String, sha256: String)?, accord: EnregistrementPlugin?) {
            self.origineCatalogue = origineCatalogue; self.accord = accord
        }

        public static func == (a: Installe, b: Installe) -> Bool {
            a.origineCatalogue?.version == b.origineCatalogue?.version && a.origineCatalogue?.sha256 == b.origineCatalogue?.sha256
                && a.accord == b.accord
        }
    }

    public static func proposer(_ fiche: FicheCatalogue, installe: Installe?) -> PropositionCatalogue {
        guard let installe else { return .installer }
        guard let origine = installe.origineCatalogue else { return .pasDuCatalogue }
        switch PolitiqueVersionPlugin.sens(approuvee: origine.version, courante: fiche.version) {
        case .descend:
            return .plusAncienne(installee: origine.version, catalogue: fiche.version)
        case .identique where origine.sha256 == fiche.sha256:
            return .aJour
        case .identique, .monte, .inconnu:
            // Même numéro, autre module (republication) : c'est une mise à jour comme une autre, jugée sur ses capacités.
            let capacites = CapacitesPlugin(manifeste: fiche.manifeste)
            let evolution = installe.accord.flatMap { a -> CapacitesPlugin.Evolution? in
                guard a.decision == .approuve, a.actif, let notees = a.capacites else { return nil }
                return capacites.evolution(depuis: CapacitesPlugin(elements: notees))
            }
            let confirmation: Confirmation
            switch evolution {
            case .egales?, .enBaisse?: confirmation = .simple
            case .enHausse?, nil: confirmation = .complete
            }
            return .miseAJour(de: origine.version, a: fiche.version, evolution: evolution, confirmation: confirmation)
        }
    }

    /// Ce qui s'ajoute, à dire en rouge (vide sans hausse).
    public var ajouts: [String] {
        if case .miseAJour(_, _, .enHausse(let a)?, _) = self { return a }
        return []
    }
}
