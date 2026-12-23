// PolitiqueAbonnement.swift
//
// Les deux RÈGLES DE TEMPS de l'abonnement, PURES (pas d'horloge, pas de sommeil : on leur DONNE l'heure) :
//
//  - `ReconnexionAbonnement` : le retard avant de rouvrir une connexion tombée, 1, 2, 4… 60 s (jamais plus, jamais en rafale) ;
//  - `AntireboundEvenements` : un changement ISOLÉ réveille le plugin TOUT DE SUITE (un interrupteur répond au doigt) ; une
//    rafale (« une scène lancée change dix lampes en 200 ms ») donne cette lecture immédiate, puis UNE relecture finale, 300 ms
//    après le dernier changement : deux redessins, jamais dix (bord montant ET bord descendant, décision du 23/11/2026 ; le
//    bord descendant seul retardait tout changement de 300 ms, ce qui rendait « sous 300 ms » impossible).
//
// POURQUOI pures : un retard ou un délai qui dort ne se teste pas ; une règle qui prend l'heure en argument, si. La passerelle
// (`PasserelleAbonnement`) n'a plus qu'à dormir jusqu'à la date que ces règles donnent, UNE fois, sans interrogation périodique.

import Foundation

/// Le retard avant la prochaine ouverture : 1 s, puis le double à chaque échec de suite, plafonné à 60 s. Une connexion qui a
/// tenu (`reussite`) remet le compte à zéro.
public struct ReconnexionAbonnement: Equatable, Sendable {
    public static let premier: TimeInterval = 1
    public static let plafond: TimeInterval = 60

    public private(set) var echecsDeSuite = 0

    public init() {}

    /// Le retard à attendre avant la prochaine tentative, et compte l'échec.
    public mutating func echec() -> TimeInterval {
        let retard = Self.retard(apres: echecsDeSuite)
        echecsDeSuite += 1
        return retard
    }

    /// La connexion a abouti (jeton accepté, abonnement confirmé).
    public mutating func reussite() { echecsDeSuite = 0 }

    /// Le retard après `n` échecs de suite : 1, 2, 4, 8, 16, 32, 60, 60…
    public static func retard(apres n: Int) -> TimeInterval {
        guard n > 0 else { return premier }
        // Au-delà de 6 doublements, le plafond est atteint : pas de décalage de 64 bits qui déborde.
        guard n < 7 else { return plafond }
        return min(plafond, premier * Double(1 << n))
    }
}

/// L'antirebond des évènements, à DEUX bords.
///
///  - BORD MONTANT : un changement qui arrive après un calme d'au moins `delai` (rien servi depuis) est dû TOUT DE SUITE
///    (`echeance == maintenant`) : un interrupteur touché se lit sans attendre.
///  - BORD DESCENDANT : un changement qui arrive moins de `delai` après le dernier service attend. Chaque évènement de la
///    rafale recule l'échéance à `delai` après lui, sans dépasser `attenteMax` après le premier changement en attente (un flot
///    continu ne retient pas la page indéfiniment). La rafale finit donc par UNE relecture, qui lit tout.
///
/// Invariant : deux services sont toujours séparés d'au moins `delai` (une rafale ne peut pas faire plus d'une relecture par
/// `delai`, jamais une par évènement), et un changement isolé ne fait qu'UN service, sans relecture « finale » derrière lui.
public struct AntireboundEvenements: Equatable, Sendable {
    public static let delaiParDefaut: TimeInterval = 0.3
    public static let attenteMaxParDefaut: TimeInterval = 1.0

    public let delai: TimeInterval
    public let attenteMax: TimeInterval
    public private(set) var enAttente: Set<String> = []
    private var premier: Date?
    private var dernierService: Date?
    public private(set) var echeance: Date?

    public init(delai: TimeInterval = AntireboundEvenements.delaiParDefaut,
                attenteMax: TimeInterval = AntireboundEvenements.attenteMaxParDefaut) {
        self.delai = delai
        self.attenteMax = max(attenteMax, delai)
    }

    public var estVide: Bool { enAttente.isEmpty }

    /// Note des entités changées à l'instant `maintenant`. Rien de changé : rien ne se passe (aucune échéance). Après un
    /// calme, l'échéance est `maintenant` même (le service est dû tout de suite : l'appelant le prélève aussitôt).
    public mutating func noter(_ ids: Set<String>, a maintenant: Date) {
        guard !ids.isEmpty else { return }
        let nouveauGroupe = enAttente.isEmpty
        enAttente.formUnion(ids)
        if nouveauGroupe {
            premier = maintenant
            let calme = dernierService.map { maintenant.timeIntervalSince($0) >= delai } ?? true
            if calme {
                echeance = maintenant
                return
            }
        }
        let depart = premier ?? maintenant
        echeance = min(maintenant.addingTimeInterval(delai), depart.addingTimeInterval(attenteMax))
    }

    /// Les entités à servir si l'échéance est passée, et l'antirebond se vide ; `nil` sinon.
    public mutating func prelever(a maintenant: Date) -> Set<String>? {
        guard let e = echeance, maintenant >= e, !enAttente.isEmpty else { return nil }
        let sortie = enAttente
        enAttente = []
        premier = nil
        echeance = nil
        dernierService = maintenant
        return sortie
    }

    /// Oublie ce qui attendait (la connexion est tombée : l'état sera relu en entier à la reconnexion, et le premier
    /// changement d'après repart au bord montant).
    public mutating func vider() {
        enAttente = []
        premier = nil
        echeance = nil
        dernierService = nil
    }
}
