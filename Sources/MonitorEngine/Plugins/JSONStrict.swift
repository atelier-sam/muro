// JSONStrict.swift
//
// Lecteur JSON STRICT (RFC 8259) pour tout ce qu'un plugin écrit. Pourquoi ne pas se contenter de
// `JSONSerialization` : le premier vecteur d'or sur une clé dupliquée l'a fait rougir — Foundation garde la
// PREMIÈRE valeur, `serde_json` (le SDK Rust) la DERNIÈRE. Deux lecteurs qui ne comprennent pas pareil le même
// fichier, c'est la définition d'une faille de différentiel : le SDK dirait « valide » d'un fichier que le
// Dashboard lit autrement. Ici la grammaire est FIXÉE et refuse tout ce qui est ambigu ; le SDK applique les
// mêmes refus (`plugin-sdk/crates/dashboard-plugin/src/json.rs`), prouvés par les mêmes vecteurs
// (`plugin-sdk/vecteurs/json.json`).
//
// Refusé : clé dupliquée, virgule finale, commentaire, `NaN`/`Infinity`, zéro en tête (`01`), `+1`, `.5`,
// `1.`, caractère de contrôle brut dans une chaîne, échappement inconnu, substitut isolé (`\ud800`), UTF-8
// invalide (surlongue, substitut, au-delà de U+10FFFF), marque d'ordre des octets, contenu après la valeur,
// nombre hors de la plage d'un Double (`1e999`), imbrication au-delà de `profondeurMax`.
//
// Arbre produit (types Swift natifs, jamais `NSNumber`) : `[String: Any]`, `[Any]`, `String`, `Int` (entier
// qui tient dans 64 bits, hors `-0`), `Double` (tout autre nombre, `-0` compris : serde_json en fait un
// flottant lui aussi), `Bool`, `NSNull`.

import Foundation

struct LecteurJSON {
    private let o: [UInt8]
    private var i = 0
    private let profondeurMax: Int

    /// - Throws: `.jsonIllisible` avec l'endroit en cause (jamais le contenu du plugin).
    static func lire(_ data: Data, profondeurMax: Int) throws(ErreurContrat) -> Any {
        let octets = [UInt8](data)
        // UTF-8 valide d'un bout à l'autre AVANT tout : une tranche coupée sur un caractère ASCII (guillemet,
        // barre oblique inverse) reste alors valide, et les chaînes se décodent sans nouvelle vérification.
        // (`String(decoding:)` remplace chaque séquence invalide par U+FFFD : si la réécriture diffère des
        // octets d'origine, il y en avait une. `String(validating:)` n'existe qu'à partir de macOS 15.)
        guard Array(String(decoding: octets, as: UTF8.self).utf8) == octets else {
            throw ErreurContrat(.jsonIllisible, "UTF-8 invalide")
        }
        var lecteur = LecteurJSON(o: octets, profondeurMax: profondeurMax)
        lecteur.espaces()
        let v = try lecteur.valeur(profondeur: 0)
        lecteur.espaces()
        guard lecteur.i == octets.count else { throw lecteur.refus("contenu après la valeur") }
        return v
    }

    private init(o: [UInt8], profondeurMax: Int) {
        self.o = o
        self.profondeurMax = profondeurMax
    }

    private func refus(_ raison: String) -> ErreurContrat {
        ErreurContrat(.jsonIllisible, "\(raison), octet \(i)")
    }

    private mutating func espaces() {
        while i < o.count, o[i] == 0x20 || o[i] == 0x09 || o[i] == 0x0A || o[i] == 0x0D { i += 1 }
    }

    private mutating func valeur(profondeur: Int) throws(ErreurContrat) -> Any {
        guard i < o.count else { throw refus("valeur attendue") }
        switch o[i] {
        case 0x7B: return try objet(profondeur: profondeur + 1)
        case 0x5B: return try tableau(profondeur: profondeur + 1)
        case 0x22: return try chaine()
        case 0x74: try litteral("true"); return true
        case 0x66: try litteral("false"); return false
        case 0x6E: try litteral("null"); return NSNull()
        case 0x2D, 0x30...0x39: return try nombre()
        default: throw refus("valeur attendue")
        }
    }

    private mutating func litteral(_ mot: StaticString) throws(ErreurContrat) {
        let attendu = mot.withUTF8Buffer { Array($0) }
        guard i + attendu.count <= o.count, Array(o[i..<(i + attendu.count)]) == attendu else {
            throw refus("mot inconnu")
        }
        i += attendu.count
    }

    private mutating func objet(profondeur: Int) throws(ErreurContrat) -> [String: Any] {
        guard profondeur <= profondeurMax else { throw refus("imbrication trop profonde") }
        i += 1   // {
        var sortie: [String: Any] = [:]
        espaces()
        if i < o.count, o[i] == 0x7D { i += 1; return sortie }
        while true {
            espaces()
            guard i < o.count, o[i] == 0x22 else { throw refus("nom de champ attendu") }
            let cle = try chaine()
            // `String` compare à l'équivalence canonique : deux écritures du même mot sont une clé dupliquée,
            // ce qui refuse un peu plus que serde_json (octet pour octet) — du côté sûr.
            guard sortie[cle] == nil else { throw refus("champ dupliqué") }
            espaces()
            guard i < o.count, o[i] == 0x3A else { throw refus("« : » attendu") }
            i += 1
            espaces()
            sortie[cle] = try valeur(profondeur: profondeur)
            espaces()
            guard i < o.count else { throw refus("objet non fermé") }
            if o[i] == 0x2C { i += 1; continue }
            if o[i] == 0x7D { i += 1; return sortie }
            throw refus("« , » ou « } » attendu")
        }
    }

    private mutating func tableau(profondeur: Int) throws(ErreurContrat) -> [Any] {
        guard profondeur <= profondeurMax else { throw refus("imbrication trop profonde") }
        i += 1   // [
        var sortie: [Any] = []
        espaces()
        if i < o.count, o[i] == 0x5D { i += 1; return sortie }
        while true {
            espaces()
            sortie.append(try valeur(profondeur: profondeur))
            espaces()
            guard i < o.count else { throw refus("tableau non fermé") }
            if o[i] == 0x2C { i += 1; continue }
            if o[i] == 0x5D { i += 1; return sortie }
            throw refus("« , » ou « ] » attendu")
        }
    }

    // MARK: Chaînes

    private mutating func chaine() throws(ErreurContrat) -> String {
        i += 1   // "
        var sortie: [UInt8] = []
        while true {
            guard i < o.count else { throw refus("chaîne non fermée") }
            let c = o[i]
            switch c {
            case 0x22:
                i += 1
                return String(decoding: sortie, as: UTF8.self)
            case 0x5C:
                i += 1
                guard i < o.count else { throw refus("échappement tronqué") }
                let e = o[i]
                i += 1
                switch e {
                case 0x22: sortie.append(0x22)
                case 0x5C: sortie.append(0x5C)
                case 0x2F: sortie.append(0x2F)
                case 0x62: sortie.append(0x08)
                case 0x66: sortie.append(0x0C)
                case 0x6E: sortie.append(0x0A)
                case 0x72: sortie.append(0x0D)
                case 0x74: sortie.append(0x09)
                case 0x75: sortie.append(contentsOf: Array(try scalaireEchappe().utf8))
                default: i -= 1; throw refus("échappement inconnu")
                }
            case 0x00..<0x20:
                throw refus("caractère de contrôle dans une chaîne")
            default:
                sortie.append(c)
                i += 1
            }
        }
    }

    private mutating func quatreChiffresHex() throws(ErreurContrat) -> UInt32 {
        guard i + 4 <= o.count else { throw refus("\\u tronqué") }
        var n: UInt32 = 0
        for _ in 0..<4 {
            let c = o[i]
            let v: UInt32
            switch c {
            case 0x30...0x39: v = UInt32(c - 0x30)
            case 0x41...0x46: v = UInt32(c - 0x41 + 10)
            case 0x61...0x66: v = UInt32(c - 0x61 + 10)
            default: throw refus("chiffre hexadécimal attendu")
            }
            n = n << 4 | v
            i += 1
        }
        return n
    }

    /// Après « \u » : un scalaire, ou une paire de substituts bien formée. Un substitut seul est refusé.
    private mutating func scalaireEchappe() throws(ErreurContrat) -> String {
        let premier = try quatreChiffresHex()
        var valeur = premier
        switch premier {
        case 0xD800...0xDBFF:
            guard i + 1 < o.count, o[i] == 0x5C, o[i + 1] == 0x75 else { throw refus("substitut isolé") }
            i += 2
            let second = try quatreChiffresHex()
            guard (0xDC00...0xDFFF).contains(second) else { throw refus("substitut isolé") }
            valeur = 0x10000 + ((premier - 0xD800) << 10) + (second - 0xDC00)
        case 0xDC00...0xDFFF:
            throw refus("substitut isolé")
        default: break
        }
        guard let s = Unicode.Scalar(valeur) else { throw refus("scalaire invalide") }
        return String(Character(s))
    }

    // MARK: Nombres

    private func chiffre(_ k: Int) -> Bool { k < o.count && o[k] >= 0x30 && o[k] <= 0x39 }

    private mutating func nombre() throws(ErreurContrat) -> Any {
        let debut = i
        if o[i] == 0x2D { i += 1 }
        guard i < o.count else { throw refus("nombre tronqué") }
        if o[i] == 0x30 {
            i += 1
        } else if o[i] >= 0x31 && o[i] <= 0x39 {
            while chiffre(i) { i += 1 }
        } else {
            throw refus("chiffre attendu")
        }
        var flottant = false
        if i < o.count, o[i] == 0x2E {
            i += 1
            guard chiffre(i) else { throw refus("chiffre attendu après la virgule") }
            while chiffre(i) { i += 1 }
            flottant = true
        }
        if i < o.count, o[i] == 0x65 || o[i] == 0x45 {
            i += 1
            if i < o.count, o[i] == 0x2B || o[i] == 0x2D { i += 1 }
            guard chiffre(i) else { throw refus("chiffre attendu dans l'exposant") }
            while chiffre(i) { i += 1 }
            flottant = true
        }
        let texte = String(decoding: o[debut..<i], as: UTF8.self)
        // « -0 » est un flottant (serde_json le lit ainsi, pour garder son signe) ; un entier hors des 64 bits
        // aussi. Aucun des deux n'est un entier de contrat.
        if !flottant, texte != "-0", let n = Int(texte) { return n }
        guard let d = Double(texte), d.isFinite else { throw refus("nombre hors plage") }
        return d
    }
}
