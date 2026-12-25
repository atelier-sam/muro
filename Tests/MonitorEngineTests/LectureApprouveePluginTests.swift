// LectureApprouveePluginTests.swift
//
// L'entrée unique de l'application (`LecteurPlugin.lireApprouve`) : un plugin jamais approuvé n'est NI lancé NI
// lu, quel que soit son transport. Chaque refus a son témoin positif (le même plugin, une fois approuvé, répond),
// sinon un test qui échoue toujours passerait pour une garde.

import Foundation
import Testing
@testable import MonitorEngine

private func reponse(statut: String = "ok", valeur: String = "42") -> String {
    #"{"schema":1,"generated_at_epoch":\#(Int(Date().timeIntervalSince1970)),"status":"\#(statut)","donnees":{"valeur":"\#(valeur)"}}"#
}

@Suite("Plugins : lecture d'un plugin approuvé")
struct LectureApprouveePluginTests {

    @Test("exec : non approuvé, le programme n'est pas lancé (témoin absent) ; approuvé, il répond")
    func exec() async throws {
        let p = try PluginInstalle(script: #"touch lance; printf '\#(reponse())'"#)
        defer { p.nettoyer() }
        let avant = await LecteurPlugin.lireApprouve(p.decouvert, approbations: p.registre, home: p.banc.racine.path)
        guard case .failure(.nonLancable) = avant else { Issue.record("attendu nonLancable, obtenu \(avant)"); return }
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path), "le plugin a été lancé sans approbation")

        try p.approuver()
        let apres = await LecteurPlugin.lireApprouve(p.decouvert, approbations: p.registre, home: p.banc.racine.path)
        guard case .success(let r) = apres, case .stat(let d) = r.donnees else { Issue.record("attendu une réponse, obtenu \(apres)"); return }
        #expect(d.valeur == "42" && r.statut == .ok)
        #expect(FileManager.default.fileExists(atPath: p.temoin.path))
    }

    @Test("file : non approuvé, le fichier n'est pas lu ; approuvé, il l'est")
    func fichier() async throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let donnees = banc.racine.appendingPathComponent("etat.json")
        try Data(reponse().utf8).write(to: donnees)
        let p = try PluginInstalle(transport: ["type": "file", "chemin": donnees.path]); defer { p.nettoyer() }
        let avant = await LecteurPlugin.lireApprouve(p.decouvert, approbations: p.registre, home: p.banc.racine.path)
        guard case .failure(.nonLancable(let phrase)) = avant else { Issue.record("attendu nonLancable, obtenu \(avant)"); return }
        #expect(phrase.contains("pas été approuvé"))

        try p.approuver()
        let apres = await LecteurPlugin.lireApprouve(p.decouvert, approbations: p.registre, home: p.banc.racine.path)
        guard case .success = apres else { Issue.record("attendu une réponse, obtenu \(apres)"); return }
    }

    @Test("http : non approuvé, aucune connexion n'est ouverte ; approuvé, la réponse est lue")
    func http() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { serveur.arreter() }
        let p = try PluginInstalle(transport: ["type": "http", "url": serveur.url]); defer { p.nettoyer() }
        let avant = await LecteurPlugin.lireApprouve(p.decouvert, approbations: p.registre, home: p.banc.racine.path)
        guard case .failure(.nonLancable) = avant else { Issue.record("attendu nonLancable, obtenu \(avant)"); return }
        #expect(serveur.connexions == 0 && serveur.requetes == 0, "une requête est partie sans approbation")

        try p.approuver()
        let apres = await LecteurPlugin.lireApprouve(p.decouvert, approbations: p.registre, home: p.banc.racine.path)
        guard case .success = apres else { Issue.record("attendu une réponse, obtenu \(apres)"); return }
        #expect(serveur.requetes == 1)
    }

    @Test("suspendu, refusé, désactivé : jamais lu, et la phrase dit pourquoi")
    func etatsNonLancables() async throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let donnees = banc.racine.appendingPathComponent("etat.json")
        try Data(reponse().utf8).write(to: donnees)
        let p = try PluginInstalle(transport: ["type": "file", "chemin": donnees.path]); defer { p.nettoyer() }
        try p.approuver()

        // Désactivé par l'interrupteur.
        try p.registre.regler(id: p.id, actif: false)
        var r = await LecteurPlugin.lireApprouve(p.decouvert, approbations: p.registre, home: p.banc.racine.path)
        guard case .failure(.nonLancable(let desactive)) = r else { Issue.record("désactivé : \(r)"); return }
        #expect(desactive.contains("désactivé"))
        try p.registre.regler(id: p.id, actif: true)

        // Suspendu : le manifeste a changé après l'approbation.
        let manifeste = p.dossier.appendingPathComponent("plugin.json")
        var texte = try String(contentsOf: manifeste, encoding: .utf8)
        texte = texte.replacingOccurrences(of: "\"Horloge\"", with: "\"Horloge bis\"")
        try Data(texte.utf8).write(to: manifeste)
        r = await LecteurPlugin.lireApprouve(p.redecouvert(), approbations: p.registre, home: p.banc.racine.path)
        guard case .failure(.nonLancable(let suspendu)) = r else { Issue.record("suspendu : \(r)"); return }
        #expect(suspendu.contains("suspendu") && suspendu.contains("Sa description technique a changé."))

        // Refusé.
        try p.registre.refuser(id: p.id, manifeste: p.registre.etat(de: p.redecouvert()).empreinte!.manifeste, leEpoch: 1)
        r = await LecteurPlugin.lireApprouve(p.redecouvert(), approbations: p.registre, home: p.banc.racine.path)
        guard case .failure(.nonLancable(let refuse)) = r else { Issue.record("refusé : \(r)"); return }
        #expect(refuse.contains("refusé"))
    }

    @Test("un manifeste invalide n'est pas lisible : rien n'est lancé")
    func manifesteInvalide() async throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let dossier = banc.racine.appendingPathComponent("plugins/casse", isDirectory: true)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        try Data("{ pas du json".utf8).write(to: dossier.appendingPathComponent("plugin.json"))
        let trouve = try #require(DecouvertePlugins.decouvrir(dans: banc.racine.appendingPathComponent("plugins")).first)
        let registre = ApprobationsPlugins(url: banc.racine.appendingPathComponent("registre.json"))
        let r = await LecteurPlugin.lireApprouve(trouve, approbations: registre, home: banc.racine.path)
        guard case .failure(.nonLancable) = r else { Issue.record("attendu nonLancable, obtenu \(r)"); return }
    }
}
