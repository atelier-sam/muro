// HomeAssistantProtocole.swift
//
// Le protocole WebSocket de Home Assistant, côté CLIENT, en fonctions PURES (V1.7 bis, le temps réel de la page Maison) :
// former les messages que l'hôte envoie, lire ceux qu'il reçoit. Aucun réseau ici, aucune horloge : se teste avec des
// messages écrits à la main, tirés de la documentation officielle (developers.home-assistant.io, « WebSocket API »).
//
//   serveur → {"type":"auth_required","ha_version":"2025.1.0"}
//   client  → {"type":"auth","access_token":"…"}
//   serveur → {"type":"auth_ok","ha_version":"2025.1.0"}            (ou auth_invalid)
//   client  → {"id":1,"type":"subscribe_entities","entity_ids":["light.salon","lock.porte"]}
//   serveur → {"id":1,"type":"result","success":true,"result":null}
//   serveur → {"id":1,"type":"event","event":{"a":{"light.salon":{"s":"on","a":{"brightness":200},"c":"…","lc":1.7,"lu":1.7}}}}
//   serveur → {"id":1,"type":"event","event":{"c":{"light.salon":{"+":{"s":"off","a":{"brightness":0},"lu":1.8},"-":{"a":["effect"]}}}}}
//   serveur → {"id":1,"type":"event","event":{"r":["light.cave"]}}
//   client  → {"id":2,"type":"ping"}          serveur → {"id":2,"type":"pong"}
//
// Les évènements sont COMPRESSÉS (`subscribe_entities`) : clés `s` (état), `a` (attributs), `c` (contexte), `lc`
// (dernier changement), `lu` (dernière mise à jour). `a` d'un évènement est l'ajout d'entités entières, `c` leurs
// changements (`+` : ce qui est nouveau ou modifié ; `-` : les attributs retirés), `r` les entités retirées.
//
// RÈGLES DE SÛRETÉ :
//  - le jeton n'entre que dans `auth(jeton:)`, qui rend le texte à ENVOYER : aucune autre fonction ne le voit, aucune
//    erreur ne le porte, aucun type ici n'a de description qui l'imprime ;
//  - ce qu'un serveur écrit est une DONNÉE bornée : un message de plus de `messageMax` octets n'est pas lu, une valeur
//    d'attribut trop profonde ou trop longue est laissée de côté (jamais tronquée : tronquée, elle dirait autre chose) ;
//  - un message qu'on ne comprend pas ne casse rien : il est `.autre` (ou `.illisible` quand ce n'est pas du JSON).

import Foundation

/// Une valeur JSON d'attribut d'entité, sans `NSNumber` : comparable (le miroir sait si quelque chose a VRAIMENT changé)
/// et transmissible (`foundation`).
public indirect enum ValeurHA: Equatable, Sendable {
    case nul
    case booleen(Bool)
    case entier(Int)
    case nombre(Double)
    case texte(String)
    case liste([ValeurHA])
    case objet([String: ValeurHA])

    /// Profondeur d'imbrication retenue (un attribut `rgb_color` est une liste de trois entiers : 1).
    public static let profondeurMax = 3
    /// Longueur d'un texte retenu, en caractères.
    public static let texteMax = 256
    /// Éléments d'une liste ou clés d'un objet retenus.
    public static let largeurMax = 32

    /// Lit une valeur Foundation ; `nil` quand elle dépasse les bornes ou n'est pas du JSON.
    static func depuis(_ brut: Any, profondeur: Int = 0) -> ValeurHA? {
        guard profondeur <= profondeurMax else { return nil }
        switch brut {
        case is NSNull: return .nul
        case let n as NSNumber:
            // `NSNumber` mêle booléens et nombres : seul le type Core Foundation les distingue.
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .booleen(n.boolValue) }
            let d = n.doubleValue
            guard d.isFinite else { return nil }
            if d == d.rounded(), abs(d) < 9_007_199_254_740_992, !CFNumberIsFloatType(n) { return .entier(n.intValue) }
            return .nombre(d)
        case let s as String:
            return s.count <= texteMax ? .texte(s) : nil
        case let l as [Any]:
            guard l.count <= largeurMax else { return nil }
            var sortie: [ValeurHA] = []
            for x in l {
                guard let v = depuis(x, profondeur: profondeur + 1) else { return nil }
                sortie.append(v)
            }
            return .liste(sortie)
        case let o as [String: Any]:
            guard o.count <= largeurMax else { return nil }
            var sortie: [String: ValeurHA] = [:]
            for (k, x) in o {
                guard let v = depuis(x, profondeur: profondeur + 1) else { return nil }
                sortie[k] = v
            }
            return .objet(sortie)
        default:
            return nil
        }
    }

    /// La valeur Foundation, pour `JSONSerialization`.
    public var foundation: Any {
        switch self {
        case .nul: NSNull()
        case .booleen(let b): b
        case .entier(let i): i
        case .nombre(let d): d
        case .texte(let s): s
        case .liste(let l): l.map(\.foundation)
        case .objet(let o): o.mapValues(\.foundation)
        }
    }
}

public enum HomeAssistantProtocole {

    /// Au-delà, un message du serveur n'est pas lu : la mémoire de l'hôte ne dépend pas de ce qu'un serveur écrit.
    public static let messageMax = 1024 * 1024
    /// Entités qu'un abonnement suit (un exemplaire a 24 éléments au plus).
    public static let entitesMax = 48

    // MARK: Ce que le serveur dit

    /// L'état d'une entité tel que HA le donne dans `a` : l'état et TOUS ses attributs (le miroir filtrera).
    public struct EtatBrut: Equatable, Sendable {
        public var etat: String
        public var attributs: [String: ValeurHA]
        public init(etat: String, attributs: [String: ValeurHA] = [:]) {
            self.etat = etat
            self.attributs = attributs
        }
    }

    /// Un changement d'entité (`c`) : l'état s'il a changé, les attributs ajoutés ou modifiés (`+`), les retirés (`-`).
    public struct ChangementBrut: Equatable, Sendable {
        public var etat: String?
        public var attributsMaj: [String: ValeurHA]
        public var attributsRetires: [String]
        public init(etat: String? = nil, attributsMaj: [String: ValeurHA] = [:], attributsRetires: [String] = []) {
            self.etat = etat
            self.attributsMaj = attributsMaj
            self.attributsRetires = attributsRetires
        }
    }

    /// Le contenu d'un évènement `subscribe_entities`. Un évènement porte une des trois clés, ou plusieurs.
    public struct EvenementEntites: Equatable, Sendable {
        public var ajoutees: [String: EtatBrut]
        public var changees: [String: ChangementBrut]
        public var retirees: [String]
        public init(ajoutees: [String: EtatBrut] = [:], changees: [String: ChangementBrut] = [:], retirees: [String] = []) {
            self.ajoutees = ajoutees
            self.changees = changees
            self.retirees = retirees
        }
    }

    public enum Message: Equatable, Sendable {
        case authRequise
        case authOk
        /// Le serveur refuse le jeton. Le message du serveur n'est pas gardé : on ne fait pas remonter ce qu'un serveur écrit.
        case authInvalide
        case resultat(id: Int, succes: Bool)
        case evenement(id: Int, EvenementEntites)
        case pong(id: Int)
        /// Du JSON valide que ce client ne connaît pas (`supported_features`, un type futur) : on l'ignore.
        case autre
        /// Pas du JSON, ou pas un objet, ou trop gros.
        case illisible
    }

    /// Lit UN message du serveur.
    public static func lire(_ texte: String) -> Message {
        guard texte.utf8.count <= messageMax, let donnees = texte.data(using: .utf8),
              let racine = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any] else { return .illisible }
        guard let type = racine["type"] as? String else { return .autre }
        switch type {
        case "auth_required": return .authRequise
        case "auth_ok": return .authOk
        case "auth_invalid": return .authInvalide
        case "result":
            guard let id = entier(racine["id"]) else { return .autre }
            return .resultat(id: id, succes: (racine["success"] as? Bool) == true)
        case "pong":
            guard let id = entier(racine["id"]) else { return .autre }
            return .pong(id: id)
        case "event":
            guard let id = entier(racine["id"]), let e = racine["event"] as? [String: Any] else { return .autre }
            return .evenement(id: id, evenementEntites(e))
        default:
            return .autre
        }
    }

    private static func entier(_ v: Any?) -> Int? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.intValue
    }

    private static func evenementEntites(_ e: [String: Any]) -> EvenementEntites {
        var sortie = EvenementEntites()
        if let a = e["a"] as? [String: Any] {
            for (id, brut) in a {
                guard let o = brut as? [String: Any], let s = o["s"] as? String else { continue }
                sortie.ajoutees[id] = EtatBrut(etat: s, attributs: attributs(o["a"]))
            }
        }
        if let c = e["c"] as? [String: Any] {
            for (id, brut) in c {
                guard let o = brut as? [String: Any] else { continue }
                var ch = ChangementBrut()
                if let plus = o["+"] as? [String: Any] {
                    ch.etat = plus["s"] as? String
                    ch.attributsMaj = attributs(plus["a"])
                }
                if let moins = o["-"] as? [String: Any], let l = moins["a"] as? [Any] {
                    ch.attributsRetires = l.compactMap { $0 as? String }
                }
                sortie.changees[id] = ch
            }
        }
        if let r = e["r"] as? [Any] { sortie.retirees = r.compactMap { $0 as? String } }
        return sortie
    }

    /// Les attributs d'une entité ; une valeur hors bornes est laissée de côté (jamais tronquée).
    private static func attributs(_ brut: Any?) -> [String: ValeurHA] {
        guard let o = brut as? [String: Any] else { return [:] }
        var sortie: [String: ValeurHA] = [:]
        for (k, v) in o { if let valeur = ValeurHA.depuis(v) { sortie[k] = valeur } }
        return sortie
    }

    // MARK: Ce que le client dit

    /// Le message d'authentification : la SEULE fonction qui voit le jeton. Le texte rendu part au serveur et nulle part ailleurs.
    public static func auth(jeton: String) -> String {
        ecrire(["type": "auth", "access_token": jeton])
    }

    /// L'abonnement filtré : seules les entités AFFICHÉES, jamais « tout » (un HA a des centaines d'entités).
    public static func abonner(id: Int, entites: [String]) -> String {
        ecrire(["id": id, "type": "subscribe_entities", "entity_ids": Array(entites.prefix(entitesMax))])
    }

    public static func desabonner(id: Int, abonnement: Int) -> String {
        ecrire(["id": id, "type": "unsubscribe_events", "subscription": abonnement])
    }

    public static func ping(id: Int) -> String {
        ecrire(["id": id, "type": "ping"])
    }

    private static func ecrire(_ o: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: L'adresse

    /// `ws://site/api/websocket` (ou `wss://`). `hote` est un site déjà jugé (`AdresseReglage`), jamais un chemin.
    public static func adresse(hote: String, securise: Bool) -> URL? {
        guard !hote.isEmpty, !hote.contains("/"), !hote.contains("@"), !hote.contains("?"), !hote.contains("#") else { return nil }
        return URL(string: "\(securise ? "wss" : "ws")://\(hote)/api/websocket")
    }
}
