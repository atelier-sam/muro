// CommandesRichesTests.swift
//
// Les COMMANDES RICHES (contrat v2, V1.7) : une réponse décrit une lampe, un interrupteur, une scène, un thermostat, un
// volet ; le Dashboard les dessine. Ce fichier prouve ce que l'hôte accepte, écarte et refuse, avec les MÊMES vecteurs
// d'or que le SDK Rust (`commandes-riches.json`, attendus calculés à la main) :
//
//  - un élément mal écrit est écarté seul, jamais la réponse entière ; vingt-quatre au plus ; un identifiant répété :
//    le premier garde la place ;
//  - une commande citée doit exister au manifeste et avoir la forme du geste (sans valeur pour un bouton, un entier de 0 à
//    100 pour un variateur ou un volet, les bornes du MANIFESTE pour un thermostat) : sinon l'élément reste, sans geste,
//    avec sa phrase ;
//  - le texte du bouton d'une scène est celui du manifeste, jamais celui de la réponse ;
//  - une réponse de schéma 1 n'a pas d'objets riches : le champ est ignoré, comme tout champ inconnu de sa version.

import AppKit
import Foundation
import Testing
@testable import MonitorEngine

private enum VecteursRiches {
    static var racine: [String: Any] {
        get throws {
            let data = try Data(contentsOf: VecteursPlugin.dossier.appendingPathComponent("commandes-riches.json"))
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
    }

    /// Les commandes du manifeste d'un vecteur : celles du cas s'il en écrit (même une liste vide), sinon celles du fichier.
    /// Un `parametre` en fait une commande à valeur (le corps cite `{valeur.v}`).
    static func commandes(_ c: [String: Any], _ racine: [String: Any]) throws -> [CommandePlugin] {
        let liste = try #require((c["commandes"] ?? racine["commandes"]) as? [[String: Any]])
        let brutes: [[String: Any]] = liste.map { k in
            var o: [String: Any] = ["id": k["id"] as Any, "libelle": k["libelle"] as Any, "methode": "POST",
                                    "url": "http://nas.local:8123/api/x"]
            if let p = k["parametre"] {
                o["corps"] = ["v": "{valeur.v}"]
                o["parametres"] = ["v": p]
            }
            // Des `domaines` en font une commande sur l'élément touché.
            if let d = k["domaines"] {
                var corps = o["corps"] as? [String: Any] ?? [:]
                corps["entity_id"] = "{element.entite}"
                o["corps"] = corps
                o["domaines"] = d
                o["url"] = "http://nas.local:8123/api/services/\((d as? [String])?.first ?? "?")/toggle"
            }
            return o
        }
        return try manifesteV2(commandes: brutes).commandes
    }

    static func octets(_ c: [String: Any]) throws -> Data {
        let o: [String: Any] = ["schema": c["schema"] ?? 2, "generated_at_epoch": 1_700_000_000, "status": "ok",
                                "donnees": ["valeur": "1"], "commandes_riches": c["riches"] ?? NSNull()]
        return try JSONSerialization.data(withJSONObject: o)
    }
}

@Suite("Commandes riches : lecture, confrontation au manifeste")
struct CommandesRichesTests {

    @Test("vecteurs d'or : ce que l'hôte garde, écarte et refuse (les mêmes que le SDK Rust)")
    func vecteursDOr() throws {
        let racine = try VecteursRiches.racine
        let tous = try #require(racine["cas"] as? [[String: Any]])
        #expect(tous.count >= 115, "le fichier de vecteurs a perdu des cas")
        let composant = ComposantPlugin.stat
        for c in tous {
            let nom = c["nom"] as? String ?? "?"
            let commandes = try VecteursRiches.commandes(c, racine)
            let lue: ReponsePlugin
            do { lue = try ReponsePlugin.depuis(json: VecteursRiches.octets(c), composant: composant) }
            catch { Issue.record("\(nom) : réponse refusée : \(error)"); continue }
            let obtenu = lue.resoudreRiches(commandes: commandes).commandesRiches.map(\.normalise)
            let attendu = (c["attendu"] as? [String: Any])?["ok"]
            #expect(VecteursPlugin.egaux(obtenu, attendu), "\(nom) : arbre différent : \(obtenu)")
        }
    }

    @Test("chaque code de refus a un vecteur et une phrase qui finit par un point")
    func chaqueCodeAUnVecteur() throws {
        var vus = Set<String>()
        for c in try #require(try VecteursRiches.racine["cas"] as? [[String: Any]]) {
            let ok = try #require((c["attendu"] as? [String: Any])?["ok"] as? [[String: Any]])
            for e in ok { if let code = (e["refus"] as? [String: Any])?["code"] as? String { vus.insert(code) } }
        }
        for code in CodeRiche.allCases {
            #expect(vus.contains(code.rawValue), "refus sans vecteur : \(code.rawValue)")
            let phrase = RefusRiche(code: code, detail: "x").phrase
            #expect(phrase.count > 10 && phrase.hasSuffix("."), "\(code.rawValue) : \(phrase)")
        }
        #expect(vus.isSubset(of: Set(CodeRiche.allCases.map(\.rawValue))), "code inconnu dans les vecteurs : \(vus)")
    }

    @Test("ce qu'un plugin écrit se relit à l'identique (avant la confrontation au manifeste)")
    func aller_retour() throws {
        let racine = try VecteursRiches.racine
        for c in try #require(racine["cas"] as? [[String: Any]]) {
            let lue = try ReponsePlugin.depuis(json: VecteursRiches.octets(c), composant: .stat)
            guard !lue.commandesRiches.isEmpty else { continue }
            let ecrit = try JSONSerialization.data(withJSONObject: lue.normalise)
            let relue = try ReponsePlugin.depuis(json: ecrit, composant: .stat)
            #expect(relue.commandesRiches == lue.commandesRiches, "\(c["nom"] as? String ?? "?") : écrit puis relu")
        }
    }

    @Test("la liste fermée des icônes d'un accessoire est celle du vecteur, et chaque nom existe sur ce Mac")
    func iconesDeLAccessoire() throws {
        let data = try Data(contentsOf: VecteursPlugin.dossier.appendingPathComponent("accessoires-icones.json"))
        let racine = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let permises = try #require(racine["permises"] as? [String])
        #expect(permises == IconeAccessoire.permises, "la liste Swift et le vecteur partagé ont divergé")
        #expect(racine["generique"] as? String == IconeAccessoire.generique)
        #expect(Set(permises).count == permises.count, "une icône écrite deux fois")
        for nom in permises {
            #expect(IconeAccessoire.nom(nom) == nom)
            #expect(NSImage(systemSymbolName: nom, accessibilityDescription: nil) != nil, "SF Symbol introuvable : \(nom)")
        }
        #expect(IconeAccessoire.nom("autre.chose") == "generique")
        #expect(IconeAccessoire.nom(nil) == "generique")
    }

    @Test("vingt-quatre éléments au plus : les premiers gardent la place")
    func vingtQuatreAuPlus() throws {
        let elements: [[String: Any]] = (0..<30).map {
            ["composant": "interrupteur", "id": "p\($0)", "libelle": "Prise \($0)", "etat": ["allume": true]]
        }
        let octets = try JSONSerialization.data(withJSONObject: [
            "schema": 2, "generated_at_epoch": 1_700_000_000, "status": "ok", "donnees": ["valeur": "1"],
            "commandes_riches": elements] as [String: Any])
        let lue = try ReponsePlugin.depuis(json: octets, composant: .stat)
        #expect(lue.commandesRiches.count == RichePlugin.maxElements)
        #expect(lue.commandesRiches.first?.id == "p0")
        #expect(lue.commandesRiches.last?.id == "p23")
    }

    @Test("le texte d'un bouton de scène vient du manifeste, jamais de la réponse")
    func libelleDuBoutonVientDuManifeste() throws {
        let commandes = try manifesteV2(commandes: [
            ["id": "calme", "libelle": "Calme", "methode": "POST", "url": "http://nas.local:8123/api/a"],
            ["id": "film", "libelle": "Film", "methode": "POST", "url": "http://nas.local:8123/api/b"],
        ]).commandes
        let octets = try JSONSerialization.data(withJSONObject: [
            "schema": 2, "generated_at_epoch": 1_700_000_000, "status": "ok", "donnees": ["valeur": "1"],
            "commandes_riches": [["composant": "scene", "id": "amb", "libelle": "Ambiances",
                                  "boutons": ["calme", "film"], "etat": ["active": "film"]]]] as [String: Any])
        let lue = try ReponsePlugin.depuis(json: octets, composant: .stat).resoudreRiches(commandes: commandes)
        guard case .scene(let boutons, let active)? = lue.commandesRiches.first?.genre else {
            Issue.record("la scène a disparu"); return
        }
        #expect(boutons.map(\.libelle) == ["Calme", "Film"])
        #expect(active == "film")
        #expect(lue.commandesRiches.first?.refus == nil)
    }
}
