// PolitiqueVersionPlugin.swift
//
// Ce que la VERSION d'un plugin change à son approbation (PLAN §1.9, D-V5). Pur : lit une approbation et un manifeste,
// ne rend qu'un verdict. Il n'autorise rien et ne propose rien (aucun catalogue n'existe encore : V5) ; il dit ce que
// l'écran d'approbation doit dire, et prépare ce qu'un catalogue demandera (« est-ce une mise à jour, à capacités
// égales ? »).
//
// Trois règles tenues ici et nulle part ailleurs :
//  1. L'approbation lie (id, version, SHA-256). L'empreinte seule autorise ou suspend, comme avant : une version qui
//     change change le manifeste, donc son empreinte, donc redemande. Rien ne passe parce que « c'est la 1.0.1 ».
//  2. Une version qui DESCEND (précédence SemVer, construction ignorée) n'est jamais approuvée sans un geste explicite
//     (`ErreurApprobation.versionDescend` : le registre refuse, l'écran pose une case à part). Un retour en arrière
//     est le chemin d'une mise à jour qu'on annule, mais aussi d'un dépôt compromis qui republie une vieille version.
//  3. Une approbation d'avant la V1.9 ne note pas de version : elle ne la devine pas, elle ne bloque rien (`inconnue`).

import Foundation

public enum PolitiqueVersionPlugin {

    /// Où est la version d'aujourd'hui par rapport à celle que la personne a approuvée.
    public enum Sens: Equatable, Sendable {
        /// L'une des deux n'est pas une version SemVer lisible (approbation d'avant la V1.9, registre retouché).
        case inconnu
        case identique
        case monte
        case descend
    }

    public static func sens(approuvee: String?, courante: String?) -> Sens {
        guard let a = approuvee.flatMap(VersionSemVer.lireOuNil), let c = courante.flatMap(VersionSemVer.lireOuNil) else {
            return .inconnu
        }
        switch c.ordre(avec: a) {
        case .egal: return .identique
        case .apres: return .monte
        case .avant: return .descend
        }
    }

    public enum Verdict: Equatable, Sendable {
        /// Aucune approbation de ce plugin (jamais vu, refusé, oublié) : rien à comparer.
        case jamaisApprouve
        /// Approuvé avant que le registre note les versions : on ne devine pas ce qui a été approuvé.
        case versionNonNotee
        /// Même version ET même empreinte : rien n'a changé.
        case identique
        /// Même version, empreinte différente : l'auteur a retouché sans monter son numéro.
        case memeVersionAutreContenu(version: String)
        /// Une version plus récente. `capacites` : ce que ça change à ce que le plugin peut faire, ou `nil` quand
        /// l'approbation ne notait pas ses capacités (celle d'avant la V1.9).
        case miseAJour(de: String, a: String, capacites: CapacitesPlugin.Evolution?)
        /// Une version plus ancienne que celle approuvée.
        case descente(de: String, a: String)

        /// L'écran d'approbation doit-il revenir ? Tout sauf `identique` (et ce qui n'a rien à redemander).
        public var redemande: Bool {
            switch self {
            case .identique, .jamaisApprouve: false
            default: true
            }
        }

        /// Un geste explicite de la personne, À PART du bouton d'approbation, est-il exigé ?
        public var exigeGesteExplicite: Bool {
            if case .descente = self { return true }
            return false
        }
    }

    /// `approuve` : l'enregistrement du registre ; `version`, `empreinte` et `capacites` : ceux du plugin tel qu'il est
    /// sur le disque maintenant.
    public static func verdict(approuve: EnregistrementPlugin?, version: String, empreinte: EmpreintePlugin,
                               capacites: CapacitesPlugin) -> Verdict {
        guard let e = approuve, e.decision == .approuve else { return .jamaisApprouve }
        guard let notee = e.version, VersionSemVer.lireOuNil(notee) != nil else { return .versionNonNotee }
        switch sens(approuvee: notee, courante: version) {
        case .inconnu:
            // La version d'AUJOURD'HUI n'est pas lisible : un manifeste valide n'en a pas d'autre, mais le verdict ne
            // suppose pas son appelant.
            return .versionNonNotee
        case .descend:
            return .descente(de: notee, a: version)
        case .monte:
            return .miseAJour(de: notee, a: version, capacites: e.capacites.map { capacites.evolution(depuis: CapacitesPlugin(elements: $0)) })
        case .identique:
            if e.empreinte == empreinte, notee == version { return .identique }
            // Même précédence (la construction `+x` ne compte pas) ou même numéro : ce qui change est le contenu, ou
            // seulement l'étiquette de construction. Le texte de la version le dit tel qu'il est écrit.
            return .memeVersionAutreContenu(version: version)
        }
    }
}

/// Un refus du registre qui n'est pas une erreur d'écriture : la phrase se lit telle quelle.
public enum ErreurApprobation: Error, Equatable, Sendable {
    /// La version que la personne s'apprête à approuver est plus ancienne que celle qu'elle avait approuvée, et elle
    /// n'a pas fait le geste explicite qui l'accepte.
    case versionDescend(approuvee: String, courante: String)
    /// La bibliothèque a retiré cette version : aucun geste ne l'approuve.
    case versionRetiree(ArretPlugin)

    public var phrase: String {
        switch self {
        case .versionRetiree(let a): a.phrase
        case .versionDescend(let a, let c):
            "La version \(c) est plus ancienne que la \(a) que tu avais approuvée : rien n'est approuvé. "
                + "Pour revenir en arrière, coche « J'accepte une version plus ancienne » puis approuve."
        }
    }
}
