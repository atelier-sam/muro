// CompteEssai.swift
//
// Le compte des jours de l'essai. PUR : l'heure est une entrée.
//
// On compte les tranches de 24 heures où l'app a VRAIMENT tourné, pas l'écart entre deux dates : une horloge qui saute en 2030
// puis revient n'a mangé qu'un jour, et ce jour est rendu. Des tranches absolues, pas des jours de calendrier : changer de
// fuseau ne compte rien.
//
// Une horloge REculée compte un jour, sinon la remettre chaque matin à la même date rendrait l'essai sans fin. Le recul doit
// durer (`reculConfirme`) : un Mac qui démarre avec une mauvaise date et se corrige par le réseau ne paie rien.

import Foundation

struct CompteEssai: Codable, Equatable, Sendable {
    static let duree = 14
    static let jour: TimeInterval = 86_400
    /// En dessous, c'est la synchronisation ordinaire de l'horloge.
    static let toleranceRecul: TimeInterval = 3600
    /// Un saut plus grand est peut-être une erreur : on garde de quoi le rendre.
    static let grandSaut: TimeInterval = 2 * jour

    struct Saut: Codable, Equatable, Sendable { var dernier: Date; var ouvert: Date }
    enum Observation: Equatable, Sendable { case rien, change, reculAConfirmer }

    /// Le premier lancement, gardé pour information : aucun calcul ne le lit.
    var debut: Date
    /// Les jours comptés, celui en cours compris : 1 au premier lancement, 15 = terminé.
    var utilises: Int
    /// Le début de la tranche de 24 heures en cours.
    var ouvert: Date
    /// La date la plus tardive vue.
    var dernier: Date
    var saut: Saut?
    /// Un seul saut rendu par essai : avancer et reculer l'horloge un jour sur deux n'en fabrique pas d'autres.
    var sautRendu = false

    init(debut: Date) { self.debut = debut; utilises = 1; ouvert = debut; dernier = debut }

    var termine: Bool { utilises > Self.duree }
    var joursComptes: Int { min(utilises, Self.duree) }
    /// Les jours qui restent APRÈS celui en cours.
    var restants: Int { Self.duree - joursComptes }

    /// Lit l'heure. `reculConfirme` : l'horloge était déjà en retard à la lecture d'avant, quelques minutes plus tôt.
    mutating func voir(_ maintenant: Date, reculConfirme: Bool = false) -> Observation {
        let avant = self
        if maintenant < dernier.addingTimeInterval(-Self.toleranceRecul) {
            if let s = saut, !sautRendu, maintenant >= s.dernier.addingTimeInterval(-Self.toleranceRecul) {
                utilises -= 1
                ouvert = s.ouvert; dernier = s.dernier
                saut = nil; sautRendu = true
            } else if termine {
                return .rien
            } else if reculConfirme {
                utilises += 1
                ouvert = maintenant; dernier = maintenant; saut = nil
                return .change
            } else {
                return .reculAConfirmer
            }
        }
        guard !termine else { return self == avant ? .rien : .change }
        let ecoule = maintenant.timeIntervalSince(ouvert)
        if ecoule >= Self.jour {
            if maintenant.timeIntervalSince(dernier) > Self.grandSaut { saut = Saut(dernier: dernier, ouvert: ouvert) }
            utilises += 1
            ouvert.addTimeInterval((ecoule / Self.jour).rounded(.down) * Self.jour)
        }
        dernier = max(dernier, maintenant)
        return self == avant ? .rien : .change
    }

    /// Pour un banc, qui n'écrit rien : un jour qu'il compterait serait oublié à la fermeture, et l'essai n'y finirait jamais.
    /// Il compte donc chaque jour écoulé depuis la dernière écriture, vu ou non.
    mutating func rattraper(_ maintenant: Date) {
        let tranches = (maintenant.timeIntervalSince(ouvert) / Self.jour).rounded(.down)
        guard tranches > 0 else { return }
        utilises = Int(min(Double(Self.duree + 1), Double(utilises) + tranches))
        ouvert.addTimeInterval(tranches * Self.jour)
        dernier = max(dernier, maintenant)
    }

    /// Un compte relu du disque : hors de ces bornes il n'a pas été écrit par l'app. Une tranche ouverte APRÈS la dernière date
    /// vue n'existe pas (à l'arrondi près), et ne compterait plus jamais un jour ; un saut sans jour à rendre ferait tomber le
    /// compte à zéro.
    var plausible: Bool {
        func dansLOrdre(_ ouvert: Date, _ dernier: Date) -> Bool { ouvert.timeIntervalSince(dernier) < 1 }
        return (1...Self.duree + 1).contains(utilises) && dansLOrdre(ouvert, dernier)
            && (saut.map { utilises > 1 && dansLOrdre($0.ouvert, $0.dernier) } ?? true)
            && [debut, ouvert, dernier].allSatisfy { $0.timeIntervalSince1970.isFinite && abs($0.timeIntervalSince1970) < 1e11 }
    }
}
