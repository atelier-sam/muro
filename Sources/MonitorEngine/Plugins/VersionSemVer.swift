// VersionSemVer.swift
//
// La VERSION D'UNE UNITÉ livrée (un plugin, un widget natif, un gabarit de musique, un thème) : du SemVer 2.0, lu
// STRICTEMENT (PLAN §1.9, 23/11 : « chaque widget/plugin doit être versionné de toute manière »).
//
// ⚠ Ce n'est PAS la version du contrat (`versionContratPlugin`, le `schema` : ce que l'hôte comprend). La version
// d'une unité dit ce que son auteur a livré ; les deux se montrent séparées dans Réglages.
//
// Règles, écrites à la lettre de https://semver.org/spec/v2.0.0.html :
//  - `majeure.mineure.correctif`, puis `-préversion` et `+construction` facultatives ; aucun « v », aucune espace.
//  - un nombre n'a pas de zéro de tête (`01` est refusé), y compris un identifiant NUMÉRIQUE de préversion.
//  - identifiants de préversion et de construction : `[0-9A-Za-z-]`, non vides, séparés par des points.
//  - deux bornes à nous, pour que tout tienne dans un entier : 64 caractères au plus, et 9 chiffres au plus par nombre.
// La précédence suit le §11 : la construction ne compte pas, une préversion est plus ancienne que sa version, un
// identifiant numérique est plus ancien qu'un alphanumérique. `VersionSemVer` n'est donc volontairement PAS
// `Comparable` : `1.0.0+a` et `1.0.0+b` ont la même précédence sans être égales.
//
// Le SDK Rust (`plugin-sdk/crates/dashboard-plugin/src/semver.rs`) est le jumeau écrit à la main ; les deux lisent
// `plugin-sdk/vecteurs/semver.json` et rendent la même raison de refus.

import Foundation

/// Pourquoi un texte n'est pas une version SemVer 2.0. Les clés (`rawValue`) sont PARTAGÉES avec le SDK Rust.
public enum RaisonVersion: String, Error, Sendable, CaseIterable {
    case vide
    case tropLongue = "trop_longue"
    case espace
    case prefixeV = "prefixe_v"
    case troisNombres = "trois_nombres"
    case nombreIllisible = "nombre_illisible"
    case zeroDeTete = "zero_de_tete"
    case nombreTropGrand = "nombre_trop_grand"
    case prereleaseVide = "prerelease_vide"
    case constructionVide = "construction_vide"
    case caractereInterdit = "caractere_interdit"

    /// Ce qui ne va pas ET comment le corriger, en une proposition (jamais « invalide » tout court).
    public var phrase: String {
        switch self {
        case .vide: "la version est vide"
        case .tropLongue: "la version dépasse \(VersionSemVer.longueurMax) caractères"
        case .espace: "la version ne porte ni espace ni retour à la ligne"
        case .prefixeV: "retire le « v » du début"
        case .troisNombres: "il faut trois nombres séparés par des points, comme 1.2.3"
        case .nombreIllisible: "majeure, mineure et correctif sont des nombres entiers"
        case .zeroDeTete: "un nombre ne commence pas par un zéro (1, pas 01)"
        case .nombreTropGrand: "un nombre de la version a \(VersionSemVer.chiffresMax) chiffres au plus"
        case .prereleaseVide: "la préversion après « - » est vide (1.0.0-beta.1)"
        case .constructionVide: "la construction après « + » est vide (1.0.0+b5)"
        case .caractereInterdit: "après « - » et « + », seuls les chiffres, les lettres sans accent et le tiret sont permis"
        }
    }
}

/// Un identifiant de préversion : un nombre (comparé en valeur) ou un texte (comparé octet à octet, en ASCII).
public enum IdentifiantPrerelease: Equatable, Hashable, Sendable {
    case numerique(Int)
    case texte(String)
}

/// Le verdict d'une comparaison de précédence.
public enum OrdreVersion: Equatable, Sendable {
    case avant, egal, apres
}

/// Une version SemVer 2.0 lue et vérifiée.
public struct VersionSemVer: Equatable, Hashable, Sendable {
    /// Taille du texte, en scalaires Unicode.
    public static let longueurMax = 64
    /// Chiffres d'un nombre (majeure, mineure, correctif, identifiant numérique de préversion).
    public static let chiffresMax = 9

    public let majeure: Int
    public let mineure: Int
    public let correctif: Int
    public let prerelease: [IdentifiantPrerelease]
    public let construction: [String]
    /// Le texte lu, tel quel (une version valide est déjà sa propre écriture).
    public let texte: String

    /// `1.2.3`, sans préversion ni construction.
    public var noyau: String { "\(majeure).\(mineure).\(correctif)" }
    public var estPrerelease: Bool { !prerelease.isEmpty }

    /// Lit et vérifie un texte. Le PREMIER refus est rendu, dans l'ordre du SDK Rust.
    public static func lire(_ s: String) throws(RaisonVersion) -> VersionSemVer {
        let sc = Array(s.unicodeScalars)
        if sc.isEmpty { throw .vide }
        if sc.count > longueurMax { throw .tropLongue }
        if sc.contains(where: { $0.properties.isWhitespace || $0.properties.generalCategory == .control }) { throw .espace }
        if (sc[0] == "v" || sc[0] == "V"), sc.count > 1, estChiffre(sc[1]) { throw .prefixeV }

        // La construction se coupe en premier (elle peut porter des tirets), puis la préversion.
        var reste = sc[...]
        var construction: ArraySlice<Unicode.Scalar>?
        if let plus = reste.firstIndex(of: "+") {
            construction = reste[(plus + 1)...]
            reste = reste[..<plus]
        }
        var prerelease: ArraySlice<Unicode.Scalar>?
        if let tiret = reste.firstIndex(of: "-") {
            prerelease = reste[(tiret + 1)...]
            reste = reste[..<tiret]
        }

        let parties = decouper(reste)
        guard parties.count == 3 else { throw .troisNombres }
        var nombres: [Int] = []
        for p in parties {
            if p.isEmpty { throw .troisNombres }
            if !p.allSatisfy(estChiffre) { throw .nombreIllisible }
            nombres.append(try nombre(p))
        }

        var identifiants: [IdentifiantPrerelease] = []
        if let prerelease {
            for p in decouper(prerelease) {
                if p.isEmpty { throw .prereleaseVide }
                if !p.allSatisfy(estIdentifiant) { throw .caractereInterdit }
                if p.allSatisfy(estChiffre) { identifiants.append(.numerique(try nombre(p))) }
                else { identifiants.append(.texte(texte(p))) }
            }
        }

        var identifiantsConstruction: [String] = []
        if let construction {
            for p in decouper(construction) {
                if p.isEmpty { throw .constructionVide }
                if !p.allSatisfy(estIdentifiant) { throw .caractereInterdit }
                identifiantsConstruction.append(texte(p))
            }
        }
        return VersionSemVer(
            majeure: nombres[0], mineure: nombres[1], correctif: nombres[2],
            prerelease: identifiants, construction: identifiantsConstruction, texte: s)
    }

    /// Comme `lire`, ou nil : pour qui n'a pas besoin de la raison.
    public static func lireOuNil(_ s: String) -> VersionSemVer? { try? lire(s) }

    /// Le refus de la version FACULTATIVE d'un thème ou d'un gabarit : `detail` est la fin de la phrase (« Le thème est mal
    /// écrit : <detail>. »), mot pour mot celle de `lire_facultative` côté SDK Rust.
    public struct RefusVersionFacultative: Error, Equatable, Sendable { public let detail: String }

    /// La version FACULTATIVE d'un thème ou d'un gabarit (V1.9, PLAN §1.9 D-V6) : absente, c'est nil (les fichiers de la
    /// personne existent déjà, ils restent valides et sont dits « non versionnés ») ; écrite, c'est du SemVer 2.0 strict ou un
    /// refus qui dit LA version lue (40 caractères au plus) et la correction. Jamais tronquée ni assainie.
    public static func lireFacultative(_ brut: Any?) throws(RefusVersionFacultative) -> String? {
        guard let brut else { return nil }
        guard let version = JSONLu.chaine(brut) else {
            throw RefusVersionFacultative(detail: "« version » s'écrit entre guillemets, comme \"1.0.0\"")
        }
        do { _ = try lire(version) }
        catch {
            throw RefusVersionFacultative(
                detail: "la version « \(ReglagePlugin.extrait(version, 40)) » n'est pas du SemVer 2.0 : \(error.phrase)")
        }
        return version
    }

    /// La précédence du §11 : la construction est ignorée.
    public func ordre(avec autre: VersionSemVer) -> OrdreVersion {
        for (a, b) in [(majeure, autre.majeure), (mineure, autre.mineure), (correctif, autre.correctif)] where a != b {
            return a < b ? .avant : .apres
        }
        switch (prerelease.isEmpty, autre.prerelease.isEmpty) {
        case (true, true): return .egal
        case (true, false): return .apres
        case (false, true): return .avant
        case (false, false): break
        }
        for (a, b) in zip(prerelease, autre.prerelease) {
            let o = Self.comparer(a, b)
            if o != .egal { return o }
        }
        if prerelease.count == autre.prerelease.count { return .egal }
        return prerelease.count < autre.prerelease.count ? .avant : .apres
    }

    /// Strictement plus récente que `autre` (précédence, construction ignorée).
    public func estPlusRecente(que autre: VersionSemVer) -> Bool { ordre(avec: autre) == .apres }

    // MARK: Interne

    private static func comparer(_ a: IdentifiantPrerelease, _ b: IdentifiantPrerelease) -> OrdreVersion {
        switch (a, b) {
        case let (.numerique(x), .numerique(y)): return x == y ? .egal : (x < y ? .avant : .apres)
        case (.numerique, .texte): return .avant
        case (.texte, .numerique): return .apres
        case let (.texte(x), .texte(y)):
            if x == y { return .egal }
            // ASCII octet à octet, jamais la collation de `String` (qui plie les accents et la casse selon la langue).
            return Array(x.utf8).lexicographicallyPrecedes(Array(y.utf8)) ? .avant : .apres
        }
    }

    private static func estChiffre(_ s: Unicode.Scalar) -> Bool { s.value >= 0x30 && s.value <= 0x39 }

    /// `[0-9A-Za-z-]`
    private static func estIdentifiant(_ s: Unicode.Scalar) -> Bool {
        estChiffre(s) || (s.value >= 0x41 && s.value <= 0x5A) || (s.value >= 0x61 && s.value <= 0x7A) || s.value == 0x2D
    }

    /// Coupe sur les points (une tranche vide donne UNE partie vide, comme `str::split` côté Rust).
    private static func decouper(_ s: ArraySlice<Unicode.Scalar>) -> [ArraySlice<Unicode.Scalar>] {
        var parties: [ArraySlice<Unicode.Scalar>] = []
        var debut = s.startIndex
        for i in s.indices where s[i] == "." {
            parties.append(s[debut..<i])
            debut = i + 1
        }
        parties.append(s[debut...])
        return parties
    }

    private static func texte(_ s: ArraySlice<Unicode.Scalar>) -> String {
        var vue = String.UnicodeScalarView()
        vue.append(contentsOf: s)
        return String(vue)
    }

    /// Un nombre de chiffres déjà vérifiés : sans zéro de tête, au plus `chiffresMax` chiffres.
    private static func nombre(_ s: ArraySlice<Unicode.Scalar>) throws(RaisonVersion) -> Int {
        if s.count > 1, s[s.startIndex] == "0" { throw .zeroDeTete }
        if s.count > chiffresMax { throw .nombreTropGrand }
        guard let n = Int(texte(s)) else { throw .nombreTropGrand }
        return n
    }

    private init(majeure: Int, mineure: Int, correctif: Int, prerelease: [IdentifiantPrerelease], construction: [String], texte: String) {
        self.majeure = majeure; self.mineure = mineure; self.correctif = correctif
        self.prerelease = prerelease; self.construction = construction; self.texte = texte
    }
}
