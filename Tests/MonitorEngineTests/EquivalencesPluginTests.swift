// EquivalencesPluginTests.swift
//
// Les clés anglaises du contrat des plugins, par les vecteurs que lit aussi le SDK Rust (`tests/equivalences.rs`) : la table est
// la même des deux côtés, et un document anglais donne le même arbre que son jumeau français. Puis ce que ce changement ne doit
// pas toucher : l'approbation d'un plugin déjà accepté.

import Foundation
import Testing
@testable import MonitorEngine

@Suite("Clés anglaises du contrat")
struct EquivalencesPluginTests {

    private static func lire(_ c: [String: Any], _ document: Any) throws -> [String: Any] {
        let octets = try JSONSerialization.data(withJSONObject: document)
        if c["document"] as? String == "manifeste" { return try ManifestePlugin.depuis(json: octets).normalise }
        if let m = c["manifeste"] {
            let manifeste = try ManifestePlugin.depuis(json: try JSONSerialization.data(withJSONObject: m))
            return try ReponsePlugin.depuis(json: octets, manifeste: manifeste, lueA: try #require(c["lue_a"] as? Int)).normalise
        }
        let composant = try #require(ComposantPlugin(rawValue: c["composant"] as? String ?? ""))
        return try ReponsePlugin.depuis(json: octets, composant: composant).normalise
    }

    @Test("la table est celle des vecteurs, donc celle du SDK Rust")
    func table() throws {
        let data = try Data(contentsOf: VecteursPlugin.dossier.appendingPathComponent("equivalences.json"))
        let racine = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(EquivalencesPlugin.table.split(separator: "\n").map(String.init) == racine["table"] as? [String])
    }

    @Test("un document anglais se lit comme son jumeau français, et la même clé deux fois est refusée")
    func documents() throws {
        let cas = try VecteursPlugin.cas("equivalences.json")
        #expect(cas.count >= 80, "le fichier de vecteurs a perdu des cas")
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let attendu = try #require(c["attendu"] as? [String: Any])
            do {
                let lu = try Self.lire(c, try #require(c["entree"]))
                let voulu = try attendu["comme"].map { try Self.lire(c, $0) } ?? attendu["ok"] as? [String: Any]
                #expect(attendu["erreur"] == nil, "\(nom) : accepté, devait être refusé")
                #expect(VecteursPlugin.egaux(lu, voulu), "\(nom) : arbre différent : \(lu)")
            } catch let e as ErreurContrat {
                #expect(attendu["erreur"] as? String == e.code.rawValue, "\(nom) : \(e.code.rawValue) (\(e.detail ?? "-"))")
            }
        }
    }

    /// Un plugin approuvé AVANT les clés anglaises : son `plugin.json` est écrit ici à l'octet près, son
    /// empreinte est celle d'alors (calculée à part, par `shasum`), et le registre porte cette approbation. Il doit rester
    /// approuvé. À l'inverse, réécrire une clé en anglais ne change rien à l'arbre lu, mais change les octets : suspendu.
    @Test("un plugin français déjà approuvé le reste ; ses clés réécrites en anglais le suspendent")
    func approbationGardee() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let racine = banc.racine.appendingPathComponent("plugins"), dossier = racine.appendingPathComponent("horloge")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let ancien = #"{"schema":1,"id":"horloge","nom":"Horloge","version":"1.0.0","composant":"stat","formes":["small"],"transport":{"type":"file","chemin":"/tmp/horloge.json"},"relecture_s":60}"#
        let manifeste = dossier.appendingPathComponent("plugin.json")
        try Data(ancien.utf8).write(to: manifeste)
        let registre = ApprobationsPlugins(url: banc.racine.appendingPathComponent("approbations.json"),
                                           racineInstantanes: banc.racine.appendingPathComponent("instantanes"))
        try registre.approuver(id: "horloge", empreinte: EmpreintePlugin(manifeste: "797a8fd2ffc0677a9a694424d424f6d4ba2ee956b3ba774feecba61528167d19"), leEpoch: 1_790_000_000)

        func etat() throws -> (EtatApprobation, ManifestePlugin) {
            let p = try #require(DecouvertePlugins.decouvrir(dans: racine).first)
            return (registre.etat(de: p).etat, try #require(p.manifeste))
        }
        let (avant, lu) = try etat()
        #expect(avant == .approuve)

        try Data(ancien.replacingOccurrences(of: #""nom""#, with: #""name""#).utf8).write(to: manifeste)
        let (apres, relu) = try etat()
        #expect(relu == lu, "le même plugin, écrit autrement")
        #expect(!apres.lancable, "les octets ont changé : la personne approuve à nouveau")
    }
}
