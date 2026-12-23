// CartePluginTests.swift
//
// La CARTE DÉTAILLÉE d'un plugin (tâche #82) : ce que l'hôte garde, écarte et ignore, avec les MÊMES vecteurs d'or que
// le SDK Rust (`cartes.json`, attendus écrits à la main) :
//
//  - une carte, même mal écrite, ne fait jamais refuser la réponse : la tuile reste dessinée ;
//  - une pièce mal écrite ou inconnue est écartée seule, et notée pour être dite en phrase ;
//  - la liste fermée des icônes est la même des deux côtés, et chaque icône existe sur ce Mac ;
//  - une réponse de schéma 1 n'a pas de carte.

import AppKit
import Foundation
import Testing
@testable import MonitorEngine

private enum VecteursCartes {
    static var racine: [String: Any] {
        get throws {
            let data = try Data(contentsOf: VecteursPlugin.dossier.appendingPathComponent("cartes.json"))
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
    }

    /// La réponse d'un vecteur : `carte` n'est écrite que si le cas en a la clé (même `null`).
    static func octets(_ c: [String: Any]) throws -> Data {
        var o: [String: Any] = ["schema": c["schema"] ?? 2, "generated_at_epoch": 1_700_000_000, "status": "ok",
                                "donnees": ["valeur": "1"]]
        if let carte = c["carte"] { o["carte"] = carte }
        return try JSONSerialization.data(withJSONObject: o)
    }
}

@Suite("Carte détaillée d'un plugin : lecture tolérante et bornée")
struct CartePluginTests {

    @Test("vecteurs d'or : ce que l'hôte garde, écarte et ignore (les mêmes que le SDK Rust)")
    func vecteursDOr() throws {
        let tous = try #require(try VecteursCartes.racine["cas"] as? [[String: Any]])
        #expect(tous.count >= 76, "le fichier de vecteurs de cartes a perdu des cas")
        for c in tous {
            let nom = c["nom"] as? String ?? "?"
            let r: ReponsePlugin
            do { r = try ReponsePlugin.depuis(json: try VecteursCartes.octets(c), composant: .stat) } catch {
                Issue.record("\(nom) : réponse refusée (\(error))"); continue
            }
            let attendu = c["attendu"]
            if attendu is NSNull {
                #expect(r.carte == nil, "\(nom) : pas de carte attendue")
            } else {
                let obtenu = r.carte?.normalise
                #expect(VecteursPlugin.egaux(obtenu, attendu), "\(nom) : arbre différent : \(String(describing: obtenu))")
            }
        }
    }

    @Test("la liste fermée des icônes est celle du vecteur, et chacune existe sur ce Mac")
    func icones() throws {
        let attendues = try #require(try VecteursCartes.racine["icones"] as? [String])
        #expect(CartePlugin.icones == attendues)
        for nom in CartePlugin.icones {
            #expect(NSImage(systemSymbolName: nom, accessibilityDescription: nil) != nil, "« \(nom) » n'existe pas sur ce Mac")
        }
    }

    @Test("la carte écrite par l'hôte (normalise) se relit à l'identique, sans les pièces écartées")
    func ecriteSeRelit() throws {
        var relues = 0
        for c in try #require(try VecteursCartes.racine["cas"] as? [[String: Any]]) {
            let nom = c["nom"] as? String ?? "?"
            guard let r = try? ReponsePlugin.depuis(json: try VecteursCartes.octets(c), composant: .stat),
                  let carte = r.carte else { continue }
            let attendue = CartePlugin(phrase: carte.phrase, frise: carte.frise, colonnes: carte.colonnes, pied: carte.pied)
            let ecrit = try JSONSerialization.data(withJSONObject: r.normalise)
            let relue = try ReponsePlugin.depuis(json: ecrit, composant: .stat).carte
            if attendue.phrase == nil, attendue.frise == nil, attendue.colonnes.isEmpty, attendue.pied.isEmpty {
                #expect(relue == nil, "\(nom) : rien à ouvrir")
            } else {
                #expect(relue == attendue, "\(nom) : écrite puis relue")
            }
            relues += 1
        }
        #expect(relues >= 60, "trop peu de cartes relues (\(relues)) : le test ne regarde plus rien")
    }

    @Test("les places d'une ligne de liste (schéma 2) : mêmes vecteurs que le SDK")
    func placesDUneLigne() throws {
        let tous = try #require(try VecteursCartes.racine["lignes"] as? [[String: Any]])
        #expect(tous.count >= 8, "le fichier de vecteurs a perdu des cas de lignes")
        for c in tous {
            let nom = c["nom"] as? String ?? "?"
            let o: [String: Any] = ["schema": c["schema"] ?? 2, "generated_at_epoch": 1_700_000_000, "status": "ok",
                                    "donnees": ["lignes": [c["ligne"] as Any]]]
            let r = try ReponsePlugin.depuis(json: try JSONSerialization.data(withJSONObject: o), composant: .list)
            let lignes = (r.normalise["donnees"] as? [String: Any])?["lignes"] as? [Any]
            #expect(VecteursPlugin.egaux(lignes?.first, c["attendu"]), "\(nom) : ligne différente : \(String(describing: lignes))")
        }
    }

    @Test("une pièce écartée se dit en phrase, inconnue ou mal écrite")
    func phraseDesEcartees() {
        #expect(EcarteeCarte(zone: "pied", piece: "graphe", inconnue: true).phrase
                == "Une pièce « graphe » est inconnue de cette app : elle n'est pas dessinée.")
        #expect(EcarteeCarte(zone: "colonne", piece: "places", inconnue: false).phrase
                == "Une pièce « places » est mal écrite par le plugin : elle est écartée.")
    }
}

@Suite("Clé facultative d'une place ou d'une ligne (contrat v2)")
struct CleCartePluginTests {

    private func carte(_ pieces: [[String: Any]]) throws -> CartePlugin {
        let o: [String: Any] = ["schema": 2, "generated_at_epoch": 1_700_000_000, "status": "ok", "donnees": ["valeur": "1"],
                                "carte": ["colonnes": [["titre": "Mac", "pieces": pieces]]]]
        let r = try ReponsePlugin.depuis(json: try JSONSerialization.data(withJSONObject: o), composant: .stat)
        return try #require(r.carte)
    }

    private func places(_ c: CartePlugin) -> [PlaceCarte] {
        guard case .places(_, let p)? = c.colonnes.first?.pieces.first else { return [] }
        return p
    }

    @Test("une clé bien écrite est gardée (espaces retirés) ; mal typée, vide ou trop longue, elle tombe SEULE")
    func cleGardeeOuRetiree() throws {
        let c = try carte([["type": "places", "places": [
            ["etat": "prise", "cle": "  job-1 "],
            ["etat": "prise", "cle": 7],
            ["etat": "prise", "cle": "   "],
            ["etat": "prise", "cle": String(repeating: "a", count: 65)],
            ["etat": "prise", "cle": String(repeating: "b", count: 64)],
        ]]])
        let p = places(c)
        #expect(p.count == 5, "aucune place n'est écartée pour une clé fautive")
        #expect(p[0].cle == "job-1")
        #expect(p[1].cle == nil && p[2].cle == nil && p[3].cle == nil)
        #expect(p[4].cle?.count == 64)
    }

    @Test("deux clés égales dans une même pièce : la seconde perd la sienne, l'autre pièce garde la sienne")
    func doublons() throws {
        let c = try carte([
            ["type": "places", "places": [["etat": "prise", "cle": "x"], ["etat": "libre", "cle": "x"]]],
            ["type": "liste", "lignes": [["titre": "A", "cle": "x"], ["titre": "B", "cle": "x"]]],
        ])
        let p = places(c)
        #expect(p[0].cle == "x" && p[1].cle == nil)
        guard case .liste(_, let l, _, _)? = c.colonnes.first?.pieces.last else { Issue.record("pas de liste"); return }
        #expect(l[0].cle == "x" && l[1].cle == nil, "chaque pièce a ses propres clés")
    }
}
