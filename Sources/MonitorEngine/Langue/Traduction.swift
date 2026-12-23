// Traduction.swift
//
// Le français est la langue du code : la phrase écrite sur place EST la clé, `L("Aucun plugin installé")`. Une seule table,
// l'anglais, chargée au lancement par le produit qui la propose. Pas de `String(localized:)` : il lit `Bundle.module`, qui
// s'arrête net dans une `.app` (voir `Fonts.swift`), et suit la langue du Mac même pour l'app de l'atelier, qui est française.
//
// Une phrase absente de la table sort en FRANÇAIS, jamais vide ni sous forme de clé technique : on lit une phrase pas encore
// traduite, on ne lit pas un trou.

import Foundation
import os

public enum Langue: String, Sendable, CaseIterable {
    case francais = "fr", anglais = "en"

    /// Le français si c'est la première langue du Mac, l'anglais pour toutes les autres.
    public static func preferee(_ langues: [String] = Locale.preferredLanguages) -> Langue {
        guard let premiere = langues.first?.lowercased() else { return .anglais }
        return premiere == "fr" || premiere.hasPrefix("fr-") || premiere.hasPrefix("fr_") ? .francais : .anglais
    }

    /// Pour les dates et les nombres. L'anglais garde la région du Mac (12 h ou 24 h, ordre du jour et du mois).
    public func locale(region: String? = Locale.current.region?.identifier) -> Locale {
        switch self {
        case .francais: Locale(identifier: "fr_FR")
        case .anglais: Locale(identifier: "en_\(region ?? "US")")
        }
    }
}

/// Une phrase du code, avec ses valeurs à part : `"Il reste \(n) min"` a pour clé `Il reste %@ min`.
public struct Phrase: ExpressibleByStringInterpolation, Sendable, Equatable {
    public let cle: String
    public let valeurs: [String]

    public init(stringLiteral value: String) { cle = value; valeurs = [] }
    public init(stringInterpolation i: Interpolation) { cle = i.cle; valeurs = i.valeurs }

    public struct Interpolation: StringInterpolationProtocol {
        var cle = "", valeurs: [String] = []
        public init(literalCapacity: Int, interpolationCount: Int) { valeurs.reserveCapacity(interpolationCount) }
        public mutating func appendLiteral(_ s: String) { cle += s }
        public mutating func appendInterpolation<T>(_ v: T) { cle += Phrase.trou; valeurs.append(String(describing: v)) }
    }

    static let trou = "%@"

    /// Remplit les trous du `modele` : `%@` prend la valeur suivante, `%2$@` la deuxième (l'anglais change parfois l'ordre).
    /// Une valeur n'est jamais relue comme un modèle. `nil` : le modèle ne nomme pas toutes les valeurs, ou en demande une de trop.
    static func remplir(_ modele: String, _ valeurs: [String]) -> String? {
        var sortie = "", reste = Substring(modele), suivante = 0, vues = Set<Int>()
        while let pour = reste.firstIndex(of: "%") {
            sortie += reste[..<pour]
            let apres = reste[reste.index(after: pour)...]
            let chiffres = apres.prefix { $0.isASCII && $0.isNumber }
            let suite = apres[chiffres.endIndex...]
            let rang: Int
            if chiffres.isEmpty, suite.hasPrefix("@") {
                rang = suivante; suivante += 1
                reste = suite.dropFirst()
            } else if let n = Int(chiffres), suite.hasPrefix("$@") {
                rang = n - 1
                reste = suite.dropFirst(2)
            } else {
                sortie += "%"; reste = apres
                continue
            }
            guard valeurs.indices.contains(rang) else { return nil }
            sortie += valeurs[rang]; vues.insert(rang)
        }
        return vues.count == valeurs.count ? sortie + reste : nil
    }

    func dite(table: [String: String]) -> String {
        if let traduite = table[cle], let phrase = Self.remplir(traduite, valeurs) { return phrase }
        return Self.remplir(cle, valeurs) ?? cle
    }
}

/// La langue en service. Le produit la pose au lancement, avant la première phrase ; sans rien, le français.
public enum Traduction {
    private struct Etat: Sendable { var langue = Langue.francais; var table: [String: String] = [:] }
    private static let etat = OSAllocatedUnfairLock(initialState: Etat())

    public static var langue: Langue { etat.withLock { $0.langue } }
    public static var locale: Locale { langue.locale() }

    /// Une date écrite pour la personne. Le français garde `motif` tel quel ; l'anglais en reprend les éléments dans l'ordre de
    /// la région (« Sunday, May 31 », « Sunday 31 May »).
    public static func regler(_ f: DateFormatter, motif: String) { regler(f, motif: motif, langue: langue, locale: locale) }

    static func regler(_ f: DateFormatter, motif: String, langue: Langue, locale: Locale) {
        f.locale = locale
        f.dateFormat = langue == .francais ? motif
            : DateFormatter.dateFormat(fromTemplate: motif.filter { $0 != " " }, options: 0, locale: locale) ?? motif
    }

    /// `table` : phrase française → phrase traduite ; ignorée pour le français.
    public static func poser(_ langue: Langue, table: [String: String]) {
        etat.withLock { $0 = Etat(langue: langue, table: langue == .francais ? [:] : table) }
    }

    /// Un fichier `.strings` (texte ou compilé par SwiftPM). `nil` : absent ou illisible.
    public static func lire(_ fichier: URL) -> [String: String]? {
        guard let octets = try? Data(contentsOf: fichier) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: octets, format: nil)) as? [String: String]
    }

    /// Un mot venu d'une donnée du produit (le nom d'une unité au registre), traduit s'il est dans la table.
    public static func mot(_ francais: String) -> String { dire(Phrase(stringLiteral: francais)) }

    static func dire(_ p: Phrase) -> String { p.dite(table: etat.withLock { $0.table }) }
}

/// Une phrase que la personne lit, dans la langue en service.
public func L(_ phrase: Phrase) -> String { Traduction.dire(phrase) }
