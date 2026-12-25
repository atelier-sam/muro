import Foundation
import MonitorEngine

// MARK: - Les suggestions de lieu pendant la frappe : la règle, PURE (1/12 : « une suggestion automatique du lieu en
//         fonction de ce que l'on écrit »)
//
// Ce type ne connaît ni le temps, ni le réseau, ni SwiftUI : il reçoit des frappes, des réponses et des touches, et dit ce
// qu'il faut montrer. Le minuteur (300 ms après la dernière frappe) et l'appel au géocodage vivent dans `RechercheLieuModele`,
// qui ne fait que les lui passer ; la vue ne fait que dessiner. Ainsi chaque règle se prouve sans attendre ni joindre personne.
//
// Les règles :
//  - rien sous 2 caractères (`GeocodageMeteo.texteCherche`) : aucune demande, une phrase dit pourquoi rien ne bouge ;
//  - chaque frappe qui change le texte prend un JETON neuf ; une réponse ne s'applique que si elle porte le jeton COURANT.
//    Une réponse d'une ancienne frappe ne remplace donc jamais la liste, même si l'annulation de sa requête est arrivée trop
//    tard (une requête déjà partie peut répondre après son annulation : l'annulation seule ne suffit pas) ;
//  - « aucun lieu » ne se dit que sur une VRAIE réponse vide du service ; une panne se dit en phrase, jamais une liste vide ;
//  - au clavier : ↓/↑ déplacent la ligne désignée, Entrée choisit la ligne désignée (la première si aucune : c'est le bouton
//    plein, le même geste à la souris et au clavier), Échap ferme la liste (le texte reste ; ↓ la rouvre).
//
// Alternative écartée : comparer le texte de la réponse au texte du champ (ce que faisait la recherche de P3). Deux frappes qui
// reviennent au même texte (« Lyo », « Lyon », « Lyo ») rendaient valable une réponse d'une frappe dépassée ; le jeton ne dépend
// que de l'ordre des frappes.

public struct SuggestionsLieu: Equatable, Sendable {
    public enum Etat: Equatable, Sendable {
        /// Rien de tapé.
        case repos
        /// Moins de 2 caractères : aucune requête.
        case tropCourt
        /// Une recherche est demandée (en attente de la fin de la frappe, ou en vol).
        case enCours(String)
        case lieux(String, [GeocodageMeteo.LieuTrouve])
        case aucun(String)
        case echec(String)
    }

    /// Ce qu'il faut demander au géocodage (après l'attente de fin de frappe), et le jeton qui le désigne.
    public struct Demande: Equatable, Sendable {
        public let jeton: Int
        public let texte: String
    }

    public enum Touche: Equatable, Sendable { case haut, bas, entree, echap }

    /// Ce qu'une touche a fait.
    public enum Geste: Equatable, Sendable {
        /// La touche ne concerne pas la liste : la laisser au champ ou au système (Échap sans liste, Entrée sans lieu…).
        case ignore
        /// La touche a déplacé la désignation, ou fermé la liste.
        case gere
        /// Ce lieu est choisi.
        case choisi(LieuMeteo)
    }

    public private(set) var etat: Etat = .repos
    /// Le texte du champ tel que la personne l'a tapé.
    public private(set) var saisie = ""
    /// Le jeton de la dernière frappe : seule la réponse qui le porte s'applique.
    public private(set) var jeton = 0
    /// La ligne désignée au clavier (nil = aucune : Entrée prend la première).
    public private(set) var designee: Int?
    /// Échap a fermé la liste (le texte et les lieux restent ; ↓ la rouvre, une frappe aussi).
    public private(set) var fermee = false

    /// Les lieux montrés au plus, et la phrase quand aucun ne porte ce nom (nil = celle d'ici) : la recherche du produit les dit.
    private let nombre: Int
    private let phraseAucun: String?

    public init(nombre: Int = GeocodageMeteo.nombreMaximal, phraseAucun: String? = nil) {
        self.nombre = nombre; self.phraseAucun = phraseAucun
    }

    /// Une frappe. Rend la demande à envoyer après l'attente, nil s'il n'y a rien à chercher.
    public mutating func saisir(_ texte: String) -> Demande? {
        guard texte != saisie else { return nil }
        saisie = texte
        jeton &+= 1
        designee = nil
        fermee = false
        if texte.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { etat = .repos; return nil }
        guard let cherche = GeocodageMeteo.texteCherche(texte) else { etat = .tropCourt; return nil }
        etat = .enCours(cherche)
        return Demande(jeton: jeton, texte: cherche)
    }

    /// La réponse du géocodage pour `demande`. Rend false si elle est périmée (une frappe est venue après) : elle est jetée.
    @discardableResult
    public mutating func recevoir(_ reponse: GeocodageMeteo.Reponse, pour demande: Demande) -> Bool {
        guard demande.jeton == jeton, case .enCours = etat else { return false }
        designee = nil
        etat = switch reponse {
        case .lieux(let l): .lieux(demande.texte, Array(l.prefix(nombre)))
        case .aucun: .aucun(demande.texte)
        case .echec(let phrase): .echec(phrase)
        }
        return true
    }

    /// Une touche pressée dans le champ.
    public mutating func touche(_ t: Touche) -> Geste {
        guard case .lieux(_, let tous) = etat, !tous.isEmpty else { return .ignore }
        switch t {
        case .bas:
            if fermee { fermee = false; designee = 0; return .gere }
            designee = min((designee ?? -1) + 1, tous.count - 1)
            return .gere
        case .haut:
            guard !fermee else { return .ignore }
            designee = max((designee ?? tous.count) - 1, 0)
            return .gere
        case .entree:
            guard !fermee else { return .ignore }
            return .choisi(tous[designee ?? 0].lieu)
        case .echap:
            guard !fermee else { return .ignore }
            fermee = true
            designee = nil
            return .gere
        }
    }

    /// Le lieu est choisi (ou la page se ferme) : tout revient au repos. Le jeton avance : une réponse encore en vol est jetée.
    public mutating func effacer() {
        saisie = ""
        jeton &+= 1
        designee = nil
        fermee = false
        etat = .repos
    }

    // MARK: Ce que la vue dessine

    /// Les lieux montrés sous le champ (vide hors `.lieux`, ou quand Échap a fermé la liste).
    public var lieux: [GeocodageMeteo.LieuTrouve] {
        guard !fermee, case .lieux(_, let l) = etat else { return [] }
        return l
    }

    /// La ligne qu'Entrée choisirait (celle qui porte le bouton plein), nil sans liste.
    public var ligneDEntree: Int? { lieux.isEmpty ? nil : (designee ?? 0) }

    /// La phrase sous le champ, nil = rien à dire (des lieux sont proposés, ou rien n'est tapé).
    public var phrase: String? {
        switch etat {
        case .repos: nil
        case .lieux(_, let l): fermee ? l.count > 1 ? L("\(l.count) lieux trouvés : ↓ pour revoir la liste.") : L("1 lieu trouvé : ↓ pour revoir la liste.") : nil
        case .tropCourt: L("Encore une lettre : la recherche commence à 2 caractères.")
        case .enCours(let t): L("Recherche de « \(t) »…")
        case .aucun(let t): phraseAucun ?? L("Aucun lieu ne s'appelle « \(t) ».")
        case .echec(let p): p
        }
    }

    /// La phrase dit un problème (pour sa teinte).
    public var phraseEstUnEchec: Bool {
        if case .echec = etat { return true }
        return false
    }
}
