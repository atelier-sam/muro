// ThemeJetonsTests.swift
//
// Le thème en jetons (V1 §1.4) lu par les VECTEURS D'OR : `plugin-sdk/vecteurs/themes.json`, le même fichier que
// lit le SDK Rust (`plugin-sdk/crates/dashboard-plugin/tests/themes.rs`). Une règle de thème (couleur, police
// embarquée, contraste) ne vit que si les deux langages la tiennent.

import Foundation
import Testing
@testable import MonitorEngine

enum VecteursTheme {
    /// `<racine>/plugin-sdk`, depuis `#filePath` : aucun chemin de disque écrit en dur.
    static let sdk: URL = VecteursPlugin.dossier.deletingLastPathComponent()

    static func exemple(_ nom: String) throws -> Data {
        try Data(contentsOf: sdk.appendingPathComponent("exemples/themes/\(nom).theme.json"))
    }

    /// Pose (`valeur`) ou retire (`valeur` nil) ce que désigne `chemin` : des clés d'objet et des rangs de liste.
    static func modifier(_ noeud: Any, _ chemin: ArraySlice<Any>, _ valeur: Any?) -> Any {
        guard let etape = chemin.first else { return noeud }
        let dernier = chemin.count == 1
        if let cle = etape as? String, var objet = noeud as? [String: Any] {
            if dernier { objet[cle] = valeur } else if let enfant = objet[cle] { objet[cle] = modifier(enfant, chemin.dropFirst(), valeur) }
            return objet
        }
        if let rang = etape as? Int, var liste = noeud as? [Any], liste.indices.contains(rang) {
            if dernier, let v = valeur { liste[rang] = v } else if !dernier { liste[rang] = modifier(liste[rang], chemin.dropFirst(), valeur) }
            return liste
        }
        return noeud
    }

    /// Les octets que la personne aurait déposés dans le dossier des thèmes.
    static func octets(_ c: [String: Any]) throws -> Data {
        if c["hex"] != nil || c["texte"] != nil { return try VecteursPlugin.octets(c) }
        let base = try #require(c["base"] as? String)
        let brut = try exemple(base)
        var arbre: Any = try JSONSerialization.jsonObject(with: brut)
        for m in (c["modifs"] as? [[String: Any]]) ?? [] {
            let chemin = try #require(m["chemin"] as? [Any])
            if (m["supprime"] as? Bool) == true {
                arbre = modifier(arbre, chemin[...], nil)
            } else {
                let valeur = try #require(m["valeur"])
                arbre = modifier(arbre, chemin[...], valeur)
            }
        }
        var sortie = try JSONSerialization.data(withJSONObject: arbre, options: [.sortedKeys])
        if let n = c["espaces"] as? Int { sortie.append(Data(repeating: 0x20, count: n)) }
        return sortie
    }
}

@Suite("Thème en jetons : vecteurs d'or")
struct ThemeJetonsTests {

    @Test("les vecteurs de thèmes : mêmes verdicts, mêmes codes, mêmes phrases que le SDK Rust")
    func vecteurs() throws {
        let cas = try VecteursPlugin.cas("themes.json")
        #expect(cas.count >= 60, "le fichier de vecteurs a fondu : \(cas.count) cas")
        for c in cas {
            let nom = try #require(c["nom"] as? String)
            let attendu = try #require(c["attendu"] as? [String: Any])
            let octets = try VecteursTheme.octets(c)
            if (attendu["ok"] as? Bool) == true {
                let theme: ThemeJetons
                do { theme = try ThemeJetons.lire(octets) }
                catch { Issue.record("« \(nom) » devait passer : \(error.phrase)"); continue }
                #expect(theme.nom.unicodeScalars.elementsEqual((attendu["nom"] as? String ?? "").unicodeScalars), "« \(nom) » : nom")
                #expect(theme.titres == attendu["titres"] as? String, "« \(nom) » : titres")
                #expect(theme.corps == attendu["corps"] as? String, "« \(nom) » : corps")
                // La version de CE thème (V1.9) : quand le vecteur la dit, texte exact ; `null` = « non versionné ».
                if attendu.keys.contains("version") {
                    #expect(theme.version == attendu["version"] as? String, "« \(nom) » : version « \(theme.version ?? "non versionné") »")
                }
                // La chorégraphie retenue (tâche #73) : quand le vecteur la dit, les effets retenus, moment par moment.
                if let dit = attendu["choregraphie"] as? [String: String] {
                    let lus = Dictionary(uniqueKeysWithValues: theme.choregraphie.effets.map { ($0.key.rawValue, $0.value.rawValue) })
                    #expect(lus == dit, "« \(nom) » : chorégraphie \(lus)")
                }
                for (cle, h) in (attendu["hex"] as? [String: String]) ?? [:] {
                    let morceaux = cle.split(separator: ".").map(String.init)
                    let mode = try #require(ModeTheme(rawValue: morceaux[0]))
                    let jeton = try #require(JetonTheme(rawValue: morceaux[1]))
                    #expect(theme.couleur(jeton, mode).hex == h, "« \(nom) » : \(cle)")
                }
            } else {
                do {
                    _ = try ThemeJetons.lire(octets)
                    Issue.record("« \(nom) » devait être refusé")
                } catch {
                    #expect(error.code == attendu["code"] as? String, "« \(nom) » : code (\(error.phrase))")
                    if let phrase = attendu["phrase"] as? String {
                        #expect(error.phrase.unicodeScalars.elementsEqual(phrase.unicodeScalars), "« \(nom) » : phrase « \(error.phrase) »")
                    }
                }
            }
        }
    }

    @Test("chaque code de refus d'un thème a un vecteur, et aucun vecteur n'en dit un que l'hôte ne connaît pas")
    func chaqueCodeAUnVecteur() throws {
        let vus = Set(try VecteursPlugin.cas("themes.json").compactMap { ($0["attendu"] as? [String: Any])?["code"] as? String })
        #expect(vus == Set(ErreurThemeJetons.codes))
    }

    @Test("chaque règle de contraste est refusée par un vecteur, dans les deux modes")
    func chaqueRegleADesVecteurs() throws {
        let phrases = try VecteursPlugin.cas("themes.json").compactMap { ($0["attendu"] as? [String: Any])?["phrase"] as? String }
        for (jeton, sur, requis) in ThemeJetons.regles {
            let fragment = "« \(jeton.rawValue) » sur « \(sur.rawValue) »"
            #expect(phrases.contains { $0.contains(fragment) }, "aucun vecteur ne refuse \(fragment) (plancher \(requis))")
        }
        for mode in ModeTheme.allCases {
            #expect(phrases.contains { $0.contains(" en \(mode.rawValue) ; il en faut") }, "aucun vecteur de contraste en \(mode.rawValue)")
        }
    }

    @Test("l'Atelier embarqué est EXACTEMENT l'exemple du SDK : un seul visage, jamais deux copies qui divergent")
    func atelierEmbarqueEgalExemple() throws {
        let lu = try ThemeJetons.lire(VecteursTheme.exemple("atelier"))
        #expect(lu == ThemeJetons.atelier)
    }

    @Test("les deux exemples du SDK passent la lecture de l'hôte")
    func exemplesPassent() throws {
        for nom in ["atelier", "ardoise"] {
            let t = try ThemeJetons.lire(VecteursTheme.exemple(nom))
            #expect(ThemeJetons.polices.contains(t.titres) && ThemeJetons.polices.contains(t.corps), "« \(nom) » : polices")
        }
    }

    @Test("un contraste est tronqué, jamais arrondi : 4,478 se dit « 4,4 » sous un plancher de 4,5")
    func ratioTronque() {
        #expect(ThemeJetons.ratioEnTexte(4.478) == "4,4")
        #expect(ThemeJetons.ratioEnTexte(4.5) == "4,5")
        #expect(ThemeJetons.ratioEnTexte(3.0) == "3,0")
        #expect(ThemeJetons.ratioEnTexte(21.0) == "21,0")
        #expect(ThemeJetons.ratioEnTexte(1.0) == "1,0")
    }

    @Test("noir sur blanc fait vingt et un, une couleur sur elle-même fait un")
    func extremes() {
        let noir = CouleurTheme(r: 0, g: 0, b: 0), blanc = CouleurTheme(r: 255, g: 255, b: 255)
        #expect(abs(CouleurTheme.contraste(noir, blanc) - 21) < 1e-9)
        #expect(abs(CouleurTheme.contraste(blanc, noir) - 21) < 1e-9)
        #expect(abs(CouleurTheme.contraste(blanc, blanc) - 1) < 1e-12)
    }

    @Test("l'Atelier embarqué tient ses propres planchers de contraste, clair et sombre")
    func atelierTientSesPlanchers() throws {
        try ThemeJetons.atelier.verifierContrastes()
    }
}
