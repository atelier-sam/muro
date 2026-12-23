// VersionSemVerTests.swift
//
// La version d'une UNITÉ (plugin, widget natif, gabarit, thème) : SemVer 2.0 strict (PLAN §1.9). Lue par les VECTEURS
// D'OR `plugin-sdk/vecteurs/semver.json`, les mêmes que ceux du SDK Rust (`tests/semver.rs`) : une règle ne vit que si
// les deux lecteurs la tiennent. Le manifeste, lui, est jugé par `manifestes.json` (cas « version : … »).

import Foundation
import Testing
@testable import MonitorEngine

enum VecteursSemVer {
    static func racine() throws -> [String: Any] {
        let data = try Data(contentsOf: VecteursPlugin.dossier.appendingPathComponent("semver.json"))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func liste(_ cle: String) throws -> [[String: Any]] {
        try #require(try racine()[cle] as? [[String: Any]], "« \(cle) » manque dans semver.json")
    }

    static func identifiants(_ brut: Any?) -> [IdentifiantPrerelease] {
        ((brut as? [Any]) ?? []).map { v in
            if let s = v as? String { return .texte(s) }
            return .numerique((v as? Int) ?? -1)
        }
    }
}

@Suite("SemVer 2.0 : vecteurs d'or")
struct VersionSemVerVecteursTests {

    @Test("chaque version valide se lit : noyau, préversion, construction")
    func valides() throws {
        let cas = try VecteursSemVer.liste("valides")
        #expect(cas.count >= 15, "le jeu de versions valides a fondu")
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let entree = try #require(c["entree"] as? String, "\(nom)")
            let v = try #require(VersionSemVer.lireOuNil(entree), "\(nom) : « \(entree) » devrait être lue")
            let noyau = try #require(c["noyau"] as? [Int])
            #expect([v.majeure, v.mineure, v.correctif] == noyau, "\(nom)")
            #expect(v.prerelease == VecteursSemVer.identifiants(c["prerelease"]), "\(nom)")
            #expect(v.construction == (c["construction"] as? [String] ?? []), "\(nom)")
            #expect(v.texte == entree, "\(nom)")
        }
    }

    @Test("chaque version invalide est refusée pour LA raison du vecteur, la première dans l'ordre")
    func invalides() throws {
        let cas = try VecteursSemVer.liste("invalides")
        #expect(cas.count >= 40, "le jeu de versions invalides a fondu")
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let entree = try #require(c["entree"] as? String, "\(nom)")
            let attendue = try #require(c["raison"] as? String, "\(nom)")
            do {
                let v = try VersionSemVer.lire(entree)
                Issue.record("\(nom) : « \(entree) » aurait dû être refusée, lue comme \(v.texte)")
            } catch {
                #expect(error.rawValue == attendue, "\(nom) : « \(entree) » → \(error.rawValue), attendu \(attendue)")
            }
        }
    }

    @Test("toute raison de refus a un vecteur, et une phrase qui dit quoi corriger")
    func raisonsCouvertes() throws {
        let vues = Set(try VecteursSemVer.liste("invalides").compactMap { $0["raison"] as? String })
        let toutes = Set(RaisonVersion.allCases.map(\.rawValue))
        #expect(vues.subtracting(toutes).isEmpty, "raison inconnue dans les vecteurs : \(vues.subtracting(toutes))")
        // `vide` est portée par le manifeste (`version_manquante`) mais le lecteur la rend aussi : elle a son vecteur.
        #expect(toutes.subtracting(vues).isEmpty, "raisons sans vecteur : \(toutes.subtracting(vues).sorted())")
        for r in RaisonVersion.allCases {
            #expect(r.phrase.count > 10 && !r.phrase.hasSuffix("."), "\(r.rawValue) : \(r.phrase)")
            #expect(!r.phrase.unicodeScalars.contains { $0.properties.isEmojiPresentation }, "\(r.rawValue)")
        }
    }

    @Test("la chaîne de précédence est strictement croissante, dans les deux sens")
    func precedence() throws {
        let chaine = try #require(try VecteursSemVer.racine()["precedence"] as? [String])
        #expect(chaine.count >= 15)
        let versions = try chaine.map { try #require(VersionSemVer.lireOuNil($0), "« \($0) »") }
        for i in versions.indices {
            for j in versions.indices {
                let attendu: OrdreVersion = i == j ? .egal : (i < j ? .avant : .apres)
                #expect(versions[i].ordre(avec: versions[j]) == attendu, "\(chaine[i]) contre \(chaine[j])")
            }
        }
        #expect(versions[1].estPlusRecente(que: versions[0]))
        #expect(!versions[0].estPlusRecente(que: versions[1]))
        #expect(!versions[0].estPlusRecente(que: versions[0]))
    }

    @Test("la construction ne compte pas : même précédence, pas la même version")
    func constructionIgnoree() throws {
        let paires = try #require(try VecteursSemVer.racine()["egales"] as? [[String]])
        #expect(!paires.isEmpty)
        for paire in paires {
            let a = try #require(VersionSemVer.lireOuNil(paire[0]), "« \(paire[0]) »")
            let b = try #require(VersionSemVer.lireOuNil(paire[1]), "« \(paire[1]) »")
            #expect(a.ordre(avec: b) == .egal, "\(paire)")
            #expect(b.ordre(avec: a) == .egal, "\(paire)")
            #expect(!a.estPlusRecente(que: b) && !b.estPlusRecente(que: a), "\(paire)")
        }
        // Le témoin : des versions qui ne diffèrent que par la construction ne sont pas égales au sens de `==`.
        #expect(VersionSemVer.lireOuNil("1.0.0+a") != VersionSemVer.lireOuNil("1.0.0+b"))
    }

    @Test("les textes se comparent en octets ASCII, jamais selon la langue")
    func asciiPasCollation() throws {
        let majuscule = try #require(VersionSemVer.lireOuNil("1.0.0-Z"))
        let minuscule = try #require(VersionSemVer.lireOuNil("1.0.0-a"))
        #expect(majuscule.ordre(avec: minuscule) == .avant, "« Z » (0x5A) précède « a » (0x61)")
    }
}

@Suite("SemVer 2.0 : le manifeste")
struct VersionSemVerManifesteTests {

    private func manifeste(version: String) -> Data {
        Data(#"{"schema":1,"id":"horloge","nom":"Horloge","version":\#(version),"composant":"stat","formes":["small"],"transport":{"type":"exec","argv":["/usr/local/bin/horloge"]}}"#.utf8)
    }

    @Test("0.1.0 passe")
    func passe() throws {
        let m = try ManifestePlugin.depuis(json: manifeste(version: #""0.1.0""#))
        #expect(m.version == "0.1.0")
        #expect(VersionSemVer.lireOuNil(m.version) != nil)
    }

    @Test("v1, 1.0 et beta sont refusés avec une phrase qui nomme la version et dit quoi faire")
    func refuses() {
        let attendus: [(String, String)] = [("v1", "retire le « v »"), ("1.0", "trois nombres"), ("beta", "trois nombres")]
        for (version, correction) in attendus {
            let e = #expect(throws: ErreurContrat.self) { try ManifestePlugin.depuis(json: manifeste(version: "\"\(version)\"")) }
            #expect(e?.code == .versionInvalide, "\(version)")
            let phrase = e?.phrase ?? ""
            #expect(phrase.contains("« \(version) »"), "la phrase nomme la version en cause : \(phrase)")
            #expect(phrase.contains(correction), "la phrase dit quoi corriger : \(phrase)")
            #expect(phrase.contains("SemVer"), "\(phrase)")
        }
    }

    @Test("une version qui n'est pas un texte est refusée, une version absente ou vide reste « manquante »")
    func pasUnTexte() {
        let nombre = #expect(throws: ErreurContrat.self) { try ManifestePlugin.depuis(json: manifeste(version: "1")) }
        #expect(nombre?.code == .versionInvalide)
        let nul = #expect(throws: ErreurContrat.self) { try ManifestePlugin.depuis(json: manifeste(version: "null")) }
        #expect(nul?.code == .versionInvalide)
        let vide = #expect(throws: ErreurContrat.self) { try ManifestePlugin.depuis(json: manifeste(version: #""""#)) }
        #expect(vide?.code == .versionManquante)
    }

    @Test("une version trop longue est refusée, jamais tronquée")
    func jamaisTronquee() {
        let longue = "1.0.0-" + String(repeating: "a", count: 59)
        let e = #expect(throws: ErreurContrat.self) { try ManifestePlugin.depuis(json: manifeste(version: "\"\(longue)\"")) }
        #expect(e?.code == .versionInvalide)
        #expect(e?.detail?.contains("64") == true, "le détail dit la borne : \(e?.detail ?? "nil")")
    }
}
