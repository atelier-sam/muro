// PointsPlugin.swift
//
// Les POINTS D'EXTENSION (contrat v2, PLAN V2 §2.4) : un module du Dashboard OUVRE un point nommé et versionné, un
// plugin le REMPLIT ou le LIT, sans toucher au code du module. Même contrat que
// `plugin-sdk/crates/dashboard-plugin/src/point.rs` : mêmes vecteurs d'or (`manifestes-v2.json`), mêmes codes.
//
// Le seul point de cette version est `musique.source@1`, le contrat de `SourceMusique` :
//  - `remplit` : le plugin EST une source de musique (sa réponse porte `musique`, ses gestes sont ses commandes
//    `lecture`, `pause`, `suivant`, `precedent`) ; elle apparaît dans le choix de fournisseur du module Musique ;
//  - `lit` : le plugin reçoit la lecture EN COURS, quelle que soit la source, sur son entrée (`exec`, `wasm`). Il ne
//    joint jamais le fournisseur et ne voit aucun jeton ;
//  - `commande` : un plugin qui lit peut DEMANDER un geste (`{"type": "musique", "geste": "pause"}`), au toucher de la
//    personne seulement. Lire et commander sont deux capacités distinctes à l'approbation.

import Foundation

public struct PointsPlugin: Equatable, Sendable {
    public let remplit: [String]
    public let lit: [String]
    public let commande: [String]

    public init(remplit: [String] = [], lit: [String] = [], commande: [String] = []) {
        self.remplit = remplit; self.lit = lit; self.commande = commande
    }

    /// Le point de la source de musique.
    public static let musiqueSource = "musique.source@1"
    /// Les points que ce Dashboard ouvre.
    public static let connus: Set<String> = [musiqueSource]
    /// Noms permis par rôle.
    public static let maxParRole = 4
    /// Longueur d'un nom de point.
    public static let borneNom = 64

    public static let aucun = PointsPlugin()

    public var estVide: Bool { remplit.isEmpty && lit.isEmpty && commande.isEmpty }
    public func remplit(_ point: String) -> Bool { remplit.contains(point) }
    public func lit(_ point: String) -> Bool { lit.contains(point) }
    public func commande(_ point: String) -> Bool { commande.contains(point) }

    /// Les seuls rôles non vides : l'arbre d'un manifeste sans point ne change pas.
    var normalise: [String: Any] {
        var n: [String: Any] = [:]
        if !remplit.isEmpty { n["remplit"] = remplit }
        if !lit.isEmpty { n["lit"] = lit }
        if !commande.isEmpty { n["commande"] = commande }
        return n
    }

    private static func refus(_ detail: String) -> ErreurContrat { ErreurContrat(.pointInvalide, detail) }

    /// `domaine.nom@version` : au moins deux segments de minuscules et chiffres (une lettre en tête) séparés par des
    /// points, puis `@` et une version majeure de 1 à 9999 sans zéro en tête ; 64 caractères au plus.
    public static func nomBienForme(_ s: String) -> Bool {
        let o = Array(s.utf8)
        guard !o.isEmpty, o.count <= borneNom else { return false }
        let parties = o.split(separator: UInt8(ascii: "@"), omittingEmptySubsequences: false)
        guard parties.count == 2 else { return false }
        let version = parties[1]
        guard (1...4).contains(version.count), version.allSatisfy({ (0x30...0x39).contains($0) }),
              version.first != UInt8(ascii: "0") else { return false }
        let segments = parties[0].split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        guard segments.count >= 2 else { return false }
        return segments.allSatisfy { g in
            guard let tete = g.first, (0x61...0x7A).contains(tete) else { return false }
            return g.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) }
        }
    }

    private static func lireRole(_ o: [String: Any], _ role: String) throws(ErreurContrat) -> [String] {
        guard let brut = o[role] else { return [] }
        guard let liste = JSONLu.tableau(brut) else { throw refus("points.\(role)") }
        if liste.count > maxParRole { throw refus("points.\(role) : \(liste.count) noms") }
        var noms: [String] = []
        for element in liste {
            guard let nom = JSONLu.chaine(element), nomBienForme(nom) else {
                throw refus("points.\(role) : « \(JSONLu.chaine(element).map { ReglagePlugin.extrait($0, 40) } ?? "") »")
            }
            guard connus.contains(nom) else { throw ErreurContrat(.pointInconnu, ReglagePlugin.extrait(nom, 40)) }
            if !noms.contains(nom) { noms.append(nom) }
        }
        return noms
    }

    /// `points` d'un manifeste de schéma 2 (absent = aucun), lu une fois le transport jugé. Ordre des refus (celui du
    /// SDK Rust) : remplit, lit, commande ; `lit` demande exec ou wasm ; `commande` ⊂ `lit` ; ni remplit ni lit le même.
    static func lire(_ brut: Any?, transport: TransportPlugin) throws(ErreurContrat) -> PointsPlugin {
        guard let brut else { return .aucun }
        guard let o = JSONLu.objet(brut) else { throw refus("points") }
        let points = PointsPlugin(remplit: try lireRole(o, "remplit"), lit: try lireRole(o, "lit"),
                                  commande: try lireRole(o, "commande"))
        if !points.lit.isEmpty {
            switch transport {
            case .exec, .wasm: break
            case .http, .file: throw refus("lit demande un transport exec ou wasm, pas \(transport.nom)")
            }
        }
        if let p = points.commande.first(where: { !points.lit($0) }) { throw refus("\(p) : commande sans lit") }
        if let p = points.remplit.first(where: { points.lit($0) }) { throw refus("\(p) : remplit et lit") }
        return points
    }
}
