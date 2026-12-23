// MiroirEntites.swift
//
// Le MIROIR des entités AFFICHÉES (V1.7 bis) : ce que l'hôte garde de ce que Home Assistant pousse, et rien de plus. PUR :
// des évènements `subscribe_entities` entrent, le miroir se met à jour et DIT ce qui a vraiment changé ; il se teste sans réseau.
//
// POURQUOI un miroir : un plugin `exec` ne garde aucun état d'un lancement à l'autre. Pour dessiner sa réponse neuve sans
// refaire de requête HTTP, il lui faut TOUT l'état affiché, pas seulement ce qui vient de changer : l'hôte lui tend donc le
// miroir entier, borné (`Evenement.octetsMax`), avec la liste de ce qui a changé.
//
// CE QU'IL GARDE : l'état de chaque entité SUIVIE (celles que la page affiche) et, parmi ses attributs, SEULEMENT ceux que le
// manifeste déclare (`abonnement.attributs`, douze au plus). Un évènement sur une entité non suivie, ou qui ne change que
// `last_updated`, ne change rien : aucun réveil du plugin, aucun redessin (« au repos, zéro »).

import Foundation

public struct MiroirEntites: Equatable, Sendable {

    public struct Entite: Equatable, Sendable {
        public var etat: String
        public var attributs: [String: ValeurHA]
        public init(etat: String, attributs: [String: ValeurHA] = [:]) {
            self.etat = etat
            self.attributs = attributs
        }
    }

    public private(set) var entites: [String: Entite] = [:]
    /// Les entités que la page affiche : un évènement sur une autre est ignoré.
    public private(set) var suivies: Set<String>
    /// Les attributs que le plugin lit (liste fermée du manifeste).
    public let attributsRetenus: Set<String>

    public init(suivies: Set<String> = [], attributs: [String] = []) {
        self.suivies = suivies
        self.attributsRetenus = Set(attributs)
    }

    // MARK: Appliquer

    /// Applique un évènement ; rend les entités dont l'état ou un attribut RETENU a changé (ou qui sont apparues ou disparues).
    @discardableResult
    public mutating func appliquer(_ e: HomeAssistantProtocole.EvenementEntites) -> Set<String> {
        var changees = Set<String>()

        for (id, brut) in e.ajoutees where suivies.contains(id) {
            let neuve = Entite(etat: brut.etat, attributs: retenir(brut.attributs))
            if entites[id] != neuve { changees.insert(id) }
            entites[id] = neuve
        }

        for (id, ch) in e.changees where suivies.contains(id) {
            var courante = entites[id] ?? Entite(etat: "")
            let avant = entites[id]
            if let s = ch.etat { courante.etat = s }
            for (k, v) in retenir(ch.attributsMaj) { courante.attributs[k] = v }
            for k in ch.attributsRetires { courante.attributs[k] = nil }
            // Un changement d'une entité qu'on ne connaît pas encore et qui ne dit pas son état ne crée rien : on attend son `a`.
            if avant == nil, ch.etat == nil { continue }
            if avant != courante { changees.insert(id) }
            entites[id] = courante
        }

        for id in e.retirees where suivies.contains(id) {
            if entites.removeValue(forKey: id) != nil { changees.insert(id) }
        }
        return changees
    }

    /// Change les entités suivies (la page a changé d'éléments) : celles qui ne le sont plus sortent du miroir. Rend ce qui est
    /// NOUVEAU à suivre (l'abonnement doit être refait pour les recevoir).
    @discardableResult
    public mutating func suivre(_ ids: Set<String>) -> Set<String> {
        let nouvelles = ids.subtracting(suivies)
        suivies = ids
        for id in entites.keys where !ids.contains(id) { entites[id] = nil }
        return nouvelles
    }

    /// Repart de zéro : la connexion est tombée, l'état d'avant n'est plus garanti (le premier évènement du nouvel abonnement
    /// remplira le miroir).
    public mutating func vider() { entites = [:] }

    private func retenir(_ a: [String: ValeurHA]) -> [String: ValeurHA] {
        a.filter { attributsRetenus.contains($0.key) }
    }

    // MARK: Ce que le plugin reçoit

    /// L'évènement tel que le plugin le lit sur son entrée (`evenement`) :
    ///
    ///     {"type":"homeassistant","changees":["light.salon"],
    ///      "entites":{"light.salon":{"s":"on","a":{"brightness":200}},"lock.porte":{"s":"locked","a":{}}}}
    ///
    /// `entites` est le miroir ENTIER (le plugin dessine toute la page), `changees` ce qui vient de bouger (il peut n'en
    /// recalculer que cela). `nil` si l'évènement dépasse `octetsMax` : l'hôte relit alors le plugin normalement.
    public func evenement(changees: Set<String>) -> Data? {
        var tout: [String: Any] = [:]
        for (id, e) in entites {
            tout[id] = ["s": e.etat, "a": e.attributs.mapValues(\.foundation)] as [String: Any]
        }
        let racine: [String: Any] = ["type": AbonnementPlugin.typeHomeAssistant, "changees": changees.sorted(), "entites": tout]
        guard JSONSerialization.isValidJSONObject(racine),
              let d = try? JSONSerialization.data(withJSONObject: racine, options: [.sortedKeys, .withoutEscapingSlashes]),
              d.count <= Self.octetsMax else { return nil }
        return d
    }

    /// Ce que l'évènement ajoute à l'entrée du plugin : l'entrée entière tient en 8 Ko (`GabaritPlugin.entreeMax`), la
    /// configuration de l'exemplaire en prend une part, l'évènement a le reste.
    public static let octetsMax = 6 * 1024
}
