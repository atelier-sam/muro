import Foundation

// MARK: - Le parcours d'ajout d'un plugin : voir, accepter, connecter, placer (pur, testé)
//
// Une machine FERMÉE : un geste qui n'a pas de sens à une étape ne fait rien et le dit (`false`). Elle ne sait ni lire ni écrire ;
// `ModeleAjoutPlugin` fait le travail et lui annonce ce qui a réussi. Une fois finie ou quittée, elle n'accepte plus rien : un essai de
// connexion qui revient en retard ne peut pas rouvrir le parcours.

struct ParcoursAjout: Equatable, Sendable {
    enum Fin: Equatable, Sendable { case surLeMur, range }

    enum Etape: Equatable, Sendable {
        /// La carte du plugin et ce qu'il montre.
        case voir
        /// Ce qu'il pourra faire : rien ne tourne avant l'accord.
        case accord
        /// Son adresse, sa clé : seulement s'il en a besoin.
        case connecter
        /// Sa place, proposée sur le mur réel.
        case placer
        case fini(Fin)
        case quitte
    }

    enum Geste: Equatable, Sendable {
        case lireLAccord
        /// L'accord est enregistré.
        case accorde(aConnecter: Bool)
        /// La connexion a répondu, ou la personne garde ce qu'elle a tapé.
        case connexionReglee
        case termine(Fin)
        case retour
        case quitter
    }

    let plugin: String
    private(set) var etape = Etape.voir
    /// Le parcours est passé par « Connecter » : le retour y ramène.
    private(set) var aConnecter = false

    init(plugin: String) { self.plugin = plugin }

    var enCours: Bool {
        switch etape {
        case .voir, .accord, .connecter, .placer: true
        case .fini, .quitte: false
        }
    }

    /// Où en sont les deux pas dessinés en haut : combien sont faits, sur combien. `nil` : aucun pas à montrer (la fiche, la fin).
    var pas: (faits: Int, total: Int)? {
        switch etape {
        case .connecter: (1, 2)
        case .placer: aConnecter ? (2, 2) : (1, 1)
        case .voir, .accord, .fini, .quitte: nil
        }
    }

    @discardableResult
    mutating func faire(_ g: Geste) -> Bool {
        switch (etape, g) {
        case (.voir, .lireLAccord): etape = .accord
        case (.accord, .accorde(let connecter)):
            aConnecter = connecter
            etape = connecter ? .connecter : .placer
        case (.connecter, .connexionReglee): etape = .placer
        case (.placer, .termine(let fin)): etape = .fini(fin)
        case (.accord, .retour): etape = .voir
        case (.connecter, .retour): etape = .accord
        case (.placer, .retour): etape = aConnecter ? .connecter : .accord
        case (.voir, .quitter), (.accord, .quitter), (.connecter, .quitter), (.placer, .quitter): etape = .quitte
        default: return false
        }
        return true
    }
}
