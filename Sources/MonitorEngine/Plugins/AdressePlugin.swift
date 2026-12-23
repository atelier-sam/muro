// AdressePlugin.swift
//
// Lecture STRICTE d'une adresse venue d'un plugin. Le piège classique d'un filtre d'adresses est le
// différentiel d'analyseurs : le filtre lit « https://sûr.fr@pirate.fr » avec ses règles, le système ouvre
// avec les siennes, et ce n'est pas le même site. Ici l'analyseur est ÉTROIT : ASCII seulement, un schéma,
// `//`, un site (lettres minuscules, chiffres, tirets, points) et un port éventuel. Tout le reste est
// REFUSÉ, jamais « corrigé » : identifiant ou mot de passe (`@`), barre oblique inverse, espace, pourcentage
// dans le site, crochets (IPv6), site vide ou terminé par un point, site non ASCII (un nom accentué s'écrit
// en punycode). Le SDK Rust applique exactement les mêmes règles (mêmes vecteurs d'or).
//
// Une adresse qui passe ce filtre est ENCORE confrontée à `URLComponents` avant l'ouverture (cf.
// `FiltreActionsPlugin`) : deux analyseurs qui s'accordent, sinon refus.

import Foundation

public struct AdressePlugin: Equatable, Sendable {
    public let brut: String
    /// En minuscules.
    public let schema: String
    /// En minuscules, sans port.
    public let hote: String
    public let port: Int?

    /// Schémas qui ne sont JAMAIS permis, même déclarés dans un manifeste : `file:` ouvrirait n'importe quel
    /// fichier du Mac, `javascript:` et `data:` portent du code ou du contenu à l'adresse même.
    public static let schemasInterdits: Set<String> = ["file", "javascript", "data", "vbscript", "blob", "about"]

    static func estAlnumMinuscule(_ c: UInt32) -> Bool { (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) }

    /// Minuscules ASCII SEULES (A-Z). `lowercased()` de Swift et `to_lowercase()` de Rust transforment aussi
    /// des lettres non ASCII — le signe Kelvin (U+212A) devient « k » — et ce serait un moyen de passer un
    /// filtre qui ne regarde que l'ASCII. Ici, un caractère non ASCII reste tel quel, donc refusé plus loin.
    public static func minusculesASCII(_ s: String) -> String {
        var v = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            v.append(c.value >= 0x41 && c.value <= 0x5A ? Unicode.Scalar(c.value + 0x20)! : c)
        }
        return String(v)
    }

    /// `^[a-z][a-z0-9+.-]{0,31}$`
    public static func schemaValide(_ s: String) -> Bool {
        let u = Array(s.unicodeScalars)
        guard (1...32).contains(u.count), u[0].value >= 0x61, u[0].value <= 0x7A else { return false }
        return u.allSatisfy { estAlnumMinuscule($0.value) || $0 == "+" || $0 == "." || $0 == "-" }
    }

    /// Un nom de site : étiquettes de minuscules, chiffres et tirets (ni au début ni à la fin), 63 au plus,
    /// 253 en tout. Pas de point final.
    static func hoteValide(_ s: String) -> Bool {
        guard !s.isEmpty, s.unicodeScalars.count <= 253 else { return false }
        for etiquette in s.split(separator: ".", omittingEmptySubsequences: false) {
            let u = Array(etiquette.unicodeScalars)
            guard (1...63).contains(u.count), u.first != "-", u.last != "-" else { return false }
            guard u.allSatisfy({ estAlnumMinuscule($0.value) || $0 == "-" }) else { return false }
        }
        return true
    }

    /// Un motif de site d'un manifeste : un site, ou `*.site` pour ses sous-domaines.
    public static func motifHoteValide(_ s: String) -> Bool {
        if s.hasPrefix("*.") { return hoteValide(String(s.dropFirst(2))) }
        return hoteValide(s)
    }

    /// `hote` est-il couvert par `motif` ? `*.exemple.fr` couvre `a.exemple.fr` et `a.b.exemple.fr`, jamais
    /// `exemple.fr` ni `exemple.fr.pirate.com`.
    public static func correspond(hote: String, motif: String) -> Bool {
        if motif.hasPrefix("*.") {
            let racine = String(motif.dropFirst(1))   // « .exemple.fr »
            return hote.count > racine.count && hote.hasSuffix(racine)
        }
        return hote == motif
    }

    /// `^[A-Za-z0-9][A-Za-z0-9.-]{0,127}$` avec au moins un point (« com.apple.Notes »).
    public static func identifiantApplicationValide(_ s: String) -> Bool {
        let u = Array(s.unicodeScalars)
        guard (3...128).contains(u.count), s.contains(".") else { return false }
        func alnum(_ c: Unicode.Scalar) -> Bool {
            (c.value >= 0x41 && c.value <= 0x5A) || (c.value >= 0x61 && c.value <= 0x7A) || (c.value >= 0x30 && c.value <= 0x39)
        }
        guard alnum(u[0]) else { return false }
        return u.allSatisfy { alnum($0) || $0 == "." || $0 == "-" }
    }

    /// Analyse stricte ; `nil` = refusée (aucune phrase ici : l'appelant dit pourquoi, `FiltreActionsPlugin`).
    public static func analyser(_ brut: String) -> AdressePlugin? {
        let scalaires = Array(brut.unicodeScalars)
        guard (1...TextePlugin.Borne.url).contains(scalaires.count) else { return nil }
        // ASCII imprimable seulement, ni espace, ni barre oblique inverse.
        for c in scalaires where c.value <= 0x20 || c.value >= 0x7F || c == "\\" { return nil }

        guard let deuxPoints = scalaires.firstIndex(of: ":") else { return nil }
        let schema = minusculesASCII(String(String.UnicodeScalarView(scalaires[..<deuxPoints])))
        guard schemaValide(schema) else { return nil }
        let apres = scalaires[(deuxPoints + 1)...]
        guard apres.starts(with: ["/", "/"]) else { return nil }

        let autorite = apres.dropFirst(2).prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        guard !autorite.isEmpty else { return nil }
        // Ni identifiant ni mot de passe, ni pourcentage, ni crochets dans l'autorité.
        for c in autorite where c == "@" || c == "%" || c == "[" || c == "]" { return nil }

        var hote = String(String.UnicodeScalarView(autorite))
        var port: Int?
        if let i = autorite.lastIndex(of: ":") {
            let chiffres = autorite[(i + 1)...]
            guard (1...5).contains(chiffres.count), chiffres.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }),
                  let p = Int(String(String.UnicodeScalarView(chiffres))), (1...65_535).contains(p) else { return nil }
            port = p
            hote = String(String.UnicodeScalarView(autorite[..<i]))
        }
        hote = minusculesASCII(hote)
        guard hoteValide(hote) else { return nil }
        return AdressePlugin(brut: brut, schema: schema, hote: hote, port: port)
    }
}
