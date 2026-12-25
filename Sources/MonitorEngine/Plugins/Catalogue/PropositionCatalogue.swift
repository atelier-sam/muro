// PropositionCatalogue.swift
//
// Ce que la galerie PROPOSE pour une fiche, au vu de ce qui est installé et de ce que la personne a approuvé (PLAN §5, V5 ;
// décision 5 du brief). Pur, testé, et RELU par le modèle juste avant d'écrire : la règle vit ici, pas dans la vue.
//
//  - rien n'est jamais automatique : la galerie propose, la personne fait le geste ;
//  - une mise à jour dont les capacités MONTENT (un site, un jeton, une commande, une connexion de plus) passe par
//    l'approbation COMPLÈTE, avec ce qui s'ajoute en rouge ;
//  - capacités égales ou en baisse, par rapport à ce que la personne a APPROUVÉ : une confirmation simple, qui vaut accord. Elle
//    nomme un réglage à taper de plus, s'il y en a un ;
//  - un autre auteur, un autre dépôt, un jeton demandé sous un autre nom depuis l'accord : l'approbation COMPLÈTE, quelles que
//    soient les capacités ;
//  - une marque `.catalogue` illisible : la bibliothèque l'a posé, on ne sait plus de qui. Une version plus récente demande
//    l'approbation COMPLÈTE ;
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
        public let marque: MarqueCatalogue
        /// L'accord du registre, s'il y en a un.
        public let accord: EnregistrementPlugin?
        /// La version présente est arrêtée par un retrait : la suivante se relit en entier, quoi qu'elle demande.
        public let retire: Bool

        public init(marque: MarqueCatalogue, accord: EnregistrementPlugin?, retire: Bool = false) {
            self.marque = marque; self.accord = accord; self.retire = retire
        }

        /// L'accord auquel une nouvelle version se compare : en service, et qui a noté ce que la personne voyait.
        var accordComparable: (capacites: [String], publication: PublicationApprouvee)? {
            guard let a = accord, a.decision == .approuve, a.actif, !retire, let c = a.capacites, let p = a.publication else { return nil }
            return (c, p)
        }

        /// Ce que cette fiche change à la publication que la personne a acceptée ; sans accord comparable, seulement ce que la marque
        /// ne sait plus dire.
        public func changements(vers fiche: FicheCatalogue) -> [ChangementPublication] {
            let inconnue: [ChangementPublication] = if case .illisible = marque { [.origineInconnue] } else { [] }
            return inconnue + (accordComparable?.publication.changements(auteur: fiche.auteur, source: fiche.source,
                                                                         manifeste: fiche.manifeste) ?? [])
        }
    }

    public static func proposer(_ fiche: FicheCatalogue, installe: Installe?) -> PropositionCatalogue {
        guard let installe else { return .installer }
        guard installe.marque != .absente else { return .pasDuCatalogue }
        let ici = installe.marque.version ?? "?"
        switch PolitiqueVersionPlugin.sens(approuvee: ici, courante: fiche.version) {
        case .descend:
            return .plusAncienne(installee: ici, catalogue: fiche.version)
        // Marque illisible : le même numéro suffit. Reposer la même version ne redirait pas de qui venait l'accord.
        case .identique where (installe.marque.origine?.sha256 ?? fiche.sha256) == fiche.sha256:
            return .aJour
        case .identique, .monte, .inconnu:
            // Même numéro, autre module (republication) : c'est une mise à jour comme une autre, jugée sur ses capacités.
            let capacites = CapacitesPlugin(manifeste: fiche.manifeste)
            let evolution = installe.accordComparable.map { capacites.evolution(depuis: CapacitesPlugin(elements: $0.capacites)) }
            let confirmation: Confirmation
            switch evolution {
            case .egales?, .enBaisse?: confirmation = installe.changements(vers: fiche).contains(where: \.toutRelire) ? .complete : .simple
            case .enHausse?, nil: confirmation = .complete
            }
            return .miseAJour(de: ici, a: fiche.version, evolution: evolution, confirmation: confirmation)
        }
    }

    /// Ce qui s'ajoute, à dire en rouge (vide sans hausse).
    public var ajouts: [String] {
        if case .miseAJour(_, _, .enHausse(let a)?, _) = self { return a }
        return []
    }
}
