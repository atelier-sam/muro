// TexteExact.swift
//
// Un texte venu d'un plugin, comparé OCTET PAR OCTET, comme le fait Rust. `String` compare à l'équivalence canonique : pour lui,
// « é » (U+00E9) et « é » (e + U+0301) sont le même mot. Le SDK acceptait donc, et la bibliothèque aurait signé, un document que
// l'app refusait (« champ dupliqué ») : une seule fiche écrite ainsi rendait l'index entier illisible, retraits compris.

import Foundation

public struct TexteExact: Hashable, Comparable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let texte: String

    public init(_ texte: String) { self.texte = texte }
    public init(stringLiteral texte: String) { self.texte = texte }

    public var description: String { texte }

    public static func == (a: Self, b: Self) -> Bool { a.texte.utf8.elementsEqual(b.texte.utf8) }
    public static func < (a: Self, b: Self) -> Bool { a.texte.utf8.lexicographicallyPrecedes(b.texte.utf8) }

    public func hash(into h: inout Hasher) {
        for o in texte.utf8 { h.combine(o) }
        // La fin est marquée : deux textes hachés à la suite ne se confondent pas avec un seul.
        h.combine(UInt8(0xFF))
    }

    /// Ce texte contient-il ces octets ? `String.contains` compare des caractères : « . » suivi d'une marque combinante lui échappe.
    static func contient(_ s: String, _ motif: String) -> Bool {
        let texte = Array(s.utf8), m = Array(motif.utf8)
        guard texte.count >= m.count else { return false }
        return (0...(texte.count - m.count)).contains { texte[$0..<($0 + m.count)].elementsEqual(m) }
    }
}

/// Un objet JSON lu par `LecteurJSON`.
typealias ObjetJSON = [TexteExact: Any]

extension Dictionary where Key == TexteExact {
    subscript(_ cle: String) -> Value? {
        get { self[TexteExact(cle)] }
        set { self[TexteExact(cle)] = newValue }
    }
}

extension Dictionary where Key == TexteExact {
    /// Pour `JSONSerialization`. Un `[String: Any]` perdrait l'une de deux clés qui ne diffèrent que par l'écriture d'un accent ;
    /// `NSString`, lui, les distingue.
    var pourFoundation: NSDictionary {
        let d = NSMutableDictionary()
        for (cle, valeur) in self { d[cle.texte as NSString] = JSONLu.pourFoundation(valeur) }
        return d
    }
}
