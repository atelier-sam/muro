import Foundation
import MonitorEngine

// L'IDENTITÉ des places, des lignes et des pièces d'une carte de plugin : ce qui permet à l'hôte de dire « CETTE place a
// changé d'état, CELLE-LÀ vient d'arriver, celle-ci est partie, ces deux-là ont échangé leur rang ».
//
// POURQUOI (17/12 : « quand une nouvelle place se libère ou s'ajoute, il n'y a aucune animation ») : tous les
// `ForEach` du moteur de rendu des cartes étaient `id: \.offset`. Pour SwiftUI, la 3e place est toujours « la 3e » : une
// place libérée en tête faisait changer TOUTES les suivantes de contenu, rien n'arrivait ni ne partait, donc rien ne
// pouvait s'animer. L'animation est garantie PAR L'HÔTE (jamais par chaque plugin) ; l'auteur ne fournit que des données,
// plus une clé facultative (`cle`, 64 caractères, contrat v2) quand un titre ne suffit pas à reconnaître un élément.
//
// L'identité, dans l'ordre :
//   1. `cle` si le plugin l'a écrite : `c:<cle>` (le décodeur a déjà retiré les doublons d'une même pièce) ;
//   2. sinon le TITRE et le rang d'occurrence de ce titre : `t:<titre>#<n>` (« Karn » deux fois : `#0`, `#1`) ;
//   3. sinon la POSITION : `i:<index>` (une place sans titre ni clé n'a rien d'autre pour se reconnaître).
// Trois préfixes : une identité d'un genre ne peut jamais en égaler une d'un autre. Une clé déjà prise dans la liste
// (un test, un appelant qui n'est pas passé par le décodeur) retombe sur le titre : SwiftUI plante sur deux identités
// égales dans un même `ForEach`, jamais ici.

/// Un élément et l'identité sous laquelle SwiftUI le suit.
struct Identifie<Element>: Identifiable {
    let id: String
    /// Sa position dans la liste d'origine (un plan par colonne se lit à ce rang).
    let rang: Int
    let element: Element
}

extension Identifie: Equatable where Element: Equatable {}

enum IdentiteCarte {

    /// Une identité par élément, de la plus précise à la plus pauvre (voir en-tête). `cle` et `titre` sont lus sur l'élément.
    static func identifier<E>(_ elements: [E], cle: (E) -> String?, titre: (E) -> String?) -> [Identifie<E>] {
        var prises = Set<String>()
        var occurrences: [String: Int] = [:]
        var resultat: [Identifie<E>] = []
        for (rang, e) in elements.enumerated() {
            var id: String?
            if let c = cle(e), prises.insert("c:" + c).inserted { id = "c:" + c }
            if id == nil {
                if let t = titre(e), !t.isEmpty {
                    let n = occurrences[t, default: 0]
                    occurrences[t] = n + 1
                    id = "t:\(t)#\(n)"
                } else {
                    id = "i:\(rang)"
                }
                prises.insert(id!)
            }
            resultat.append(Identifie(id: id!, rang: rang, element: e))
        }
        return resultat
    }

    static func places(_ places: [PlaceCarte]) -> [Identifie<PlaceCarte>] {
        identifier(places, cle: \.cle, titre: \.titre)
    }

    static func lignes(_ lignes: [LigneCarte]) -> [Identifie<LigneCarte>] {
        identifier(lignes, cle: \.cle, titre: \.titre)
    }

    /// Les lignes d'une TUILE (`LignePlugin`) : le contrat de la tuile n'a pas de clé, le texte et son rang d'occurrence suffisent.
    static func lignesTuile(_ lignes: [LignePlugin]) -> [Identifie<LignePlugin>] {
        identifier(lignes, cle: { _ in nil }, titre: \.texte)
    }

    /// Les ronds d'une ligne de tuile : sans titre ni clé, la position (un rond de plus ou de moins arrive ou part en bout).
    static func ronds(_ places: [PlaceLignePlugin]) -> [Identifie<PlaceLignePlugin>] {
        identifier(places, cle: { _ in nil }, titre: { _ in nil })
    }

    /// Les colonnes d'une carte : le titre (« Mac », « Serveur ») et son rang d'occurrence.
    static func colonnes(_ colonnes: [ColonneCarte]) -> [Identifie<ColonneCarte>] {
        identifier(colonnes, cle: { _ in nil }, titre: \.titre)
    }

    /// Les pièces d'une colonne : le genre de la pièce et son rang d'occurrence dans la colonne (`places#0`, `phrase#1`).
    static func pieces(_ genres: [String]) -> [Identifie<String>] {
        identifier(genres, cle: { _ in nil }, titre: { $0 })
    }
}
