// ExecuteurPluginTests.swift
//
// Revue Codex du 09/11 (HIGH 2) : l'approbation était vérifiée AVANT l'attente d'un jeton. Un plugin qui faisait la
// queue (deux lancements à la fois, pour tout le Dashboard) partait donc avec une autorisation périmée : désactivé,
// refusé ou modifié pendant l'attente, il tournait quand même. Ces tests tiennent l'ordre — jeton d'abord,
// approbation ensuite — et l'annulation d'une attente.

import Foundation
import Testing
@testable import MonitorEngine

/// Attend (au plus 5 s) qu'une condition asynchrone devienne vraie : la file d'un limiteur se remplit hors de
/// notre vue, et un test qui dort un temps fixe est un test qui ment.
private func attendre(_ condition: @escaping () async -> Bool) async -> Bool {
    for _ in 0..<500 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

@Suite("Plugins exec : le jeton d'abord, l'approbation ensuite", .serialized)
struct ExecuteurPluginTests {

    /// Un plugin approuvé qui fait la queue derrière un jeton tenu. `pendant` agit PENDANT l'attente ; on rend le
    /// résultat du plugin quand le jeton lui est passé.
    private func faireLaQueue(_ p: PluginInstalle, pendant: () throws -> Void) async throws
        -> Result<ResultatProcessusPlugin, RefusLancement> {
        let limiteur = LimiteurExecutions(maximum: 1)
        #expect(await limiteur.acquerir(), "le jeton de départ")
        let tache = Task {
            await ExecuteurPlugin.executer(p.decouvert, approbations: p.registre, home: p.banc.racine.path, limiteur: limiteur)
        }
        #expect(await attendre { await limiteur.instantane.enFile == 1 }, "le plugin n'a pas rejoint la file")
        try pendant()
        await limiteur.relacher()
        return await tache.value
    }

    @Test("témoin positif : un plugin approuvé et inchangé qui a fait la queue tourne")
    func inchangeTourne() async throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let r = try await faireLaQueue(p) {}.get()
        #expect(r.fin == .sortie(0))
        #expect(FileManager.default.fileExists(atPath: p.temoin.path))
    }

    @Test("revue Codex HIGH : le programme est remplacé PENDANT la file, il ne part pas")
    func remplaceEnFile() async throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let run = p.dossier.appendingPathComponent("run.sh")
        let r = try await faireLaQueue(p) {
            try "#!/bin/sh\ntouch lance; printf pirate\n".write(to: run, atomically: true, encoding: .utf8)
        }
        guard case .failure(.etat(.suspendu(let c))) = r else { Issue.record("a lancé, ou mauvais refus : \(r)"); return }
        #expect(c == [.fichierModifie(run.path)])
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path), "le programme remplacé a tourné")
    }

    @Test("revue Codex MED : le manifeste est modifié PENDANT la file, il ne part pas (le manifeste est relu après le jeton)")
    func manifesteModifieEnFile() async throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let url = p.dossier.appendingPathComponent("plugin.json")
        // Le contournement de Codex : `PluginDecouvert.lecture` garde les octets lus à la découverte, et `autoriser`
        // jugeait CES octets-là. Une modification de plugin.json pendant la file ne suspendait donc rien : l'ancienne
        // commande approuvée partait, avant la prochaine découverte.
        let r = try await faireLaQueue(p) {
            try (try Data(contentsOf: url) + Data("\n".utf8)).write(to: url)
        }
        guard case .failure(.etat(.suspendu(let c))) = r else { Issue.record("a lancé, ou mauvais refus : \(r)"); return }
        #expect(c == [.manifeste])
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path), "le plugin a tourné malgré un manifeste modifié")
    }

    @Test("revue Codex MED : le manifeste disparaît ou devient illisible PENDANT la file, il ne part pas")
    func manifesteAbsentOuCasseEnFile() async throws {
        let gestes: [(String, (URL) throws -> Void)] = [
            ("supprimé", { try FileManager.default.removeItem(at: $0) }),
            ("cassé", { try Data("{pas du json".utf8).write(to: $0) }),
        ]
        for (nom, geste) in gestes {
            let p = try PluginInstalle(); defer { p.nettoyer() }
            try p.approuver()
            let url = p.dossier.appendingPathComponent("plugin.json")
            let r = try await faireLaQueue(p) { try geste(url) }
            guard case .failure(.etat(.suspendu(let c))) = r else { Issue.record("« \(nom) » : a lancé, ou mauvais refus : \(r)"); continue }
            #expect(c == [.manifeste], "« \(nom) »")
            #expect(!FileManager.default.fileExists(atPath: p.temoin.path), "« \(nom) » : le plugin a tourné")
        }
    }

    @Test("revue Codex HIGH : désactivé, refusé ou oublié PENDANT la file, il ne part pas")
    func decisionEnFile() async throws {
        let decisions: [(String, (PluginInstalle) throws -> Void, EtatApprobation)] = [
            ("désactivé", { try $0.registre.regler(id: $0.id, actif: false) }, .desactive),
            ("refusé", { try $0.registre.refuser(id: $0.id, manifeste: try #require($0.registre.etat(de: $0.decouvert).empreinte).manifeste, leEpoch: 2) }, .refuse),
            ("oublié", { try $0.registre.oublier(id: $0.id) }, .nonApprouve),
        ]
        for (nom, geste, attendu) in decisions {
            let p = try PluginInstalle(); defer { p.nettoyer() }
            try p.approuver()
            let r = try await faireLaQueue(p) { try geste(p) }
            guard case .failure(.etat(let etat)) = r else { Issue.record("« \(nom) » : a lancé, ou mauvais refus : \(r)"); continue }
            #expect(etat == attendu, "« \(nom) »")
            #expect(!FileManager.default.fileExists(atPath: p.temoin.path), "« \(nom) » : le plugin a tourné")
        }
    }

    @Test("une attente annulée quitte la file : rien ne part, aucun jeton n'est perdu")
    func annuleEnFile() async throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let limiteur = LimiteurExecutions(maximum: 1)
        #expect(await limiteur.acquerir())
        let tache = Task {
            await ExecuteurPlugin.executer(p.decouvert, approbations: p.registre, home: p.banc.racine.path, limiteur: limiteur)
        }
        #expect(await attendre { await limiteur.instantane.enFile == 1 })
        tache.cancel()
        // Il quitte la file SANS attendre que le jeton se libère.
        #expect(await attendre { await limiteur.instantane.enFile == 0 }, "l'attente annulée est restée dans la file")
        let r = try await tache.value.get()
        #expect(r.fin == .annule)
        #expect(r.pid == nil)
        #expect(await limiteur.instantane.tenus == 1, "seul le jeton de départ est tenu")
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path))
        // Le jeton rendu, le suivant passe : rien n'a fui.
        await limiteur.relacher()
        #expect(await limiteur.instantane.tenus == 0)
        let suivant = try await ExecuteurPlugin.executer(p.decouvert, approbations: p.registre, home: p.banc.racine.path, limiteur: limiteur).get()
        #expect(suivant.fin == .sortie(0))
    }

    @Test("une attente annulée au milieu de la file laisse sa place au suivant, dans l'ordre")
    func annuleAuMilieu() async throws {
        let a = try PluginInstalle(id: "un"), b = try PluginInstalle(id: "deux")
        defer { a.nettoyer(); b.nettoyer() }
        try a.approuver(); try b.approuver()
        let limiteur = LimiteurExecutions(maximum: 1)
        #expect(await limiteur.acquerir())
        let tacheA = Task { await ExecuteurPlugin.executer(a.decouvert, approbations: a.registre, home: a.banc.racine.path, limiteur: limiteur) }
        #expect(await attendre { await limiteur.instantane.enFile == 1 })
        let tacheB = Task { await ExecuteurPlugin.executer(b.decouvert, approbations: b.registre, home: b.banc.racine.path, limiteur: limiteur) }
        #expect(await attendre { await limiteur.instantane.enFile == 2 })
        tacheA.cancel()
        #expect(await attendre { await limiteur.instantane.enFile == 1 })
        await limiteur.relacher()
        let rB = try await tacheB.value.get()
        #expect(rB.fin == .sortie(0), "le suivant n'est pas passé")
        #expect(FileManager.default.fileExists(atPath: b.temoin.path))
        let rA = try await tacheA.value.get()
        #expect(rA.fin == .annule)
        #expect(!FileManager.default.fileExists(atPath: a.temoin.path))
    }

    @Test("le limiteur : une tâche déjà annulée n'obtient aucun jeton")
    func limiteurRefuseLesAnnulees() async {
        let limiteur = LimiteurExecutions(maximum: 2)
        let tache = Task {
            try? await Task.sleep(for: .seconds(30))   // rend la main aussitôt sur une tâche annulée
            return await limiteur.acquerir()
        }
        tache.cancel()
        #expect(await tache.value == false)
        #expect(await limiteur.instantane.tenus == 0)
    }
}
