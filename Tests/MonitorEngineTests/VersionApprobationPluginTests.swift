// VersionApprobationPluginTests.swift
//
// PLAN §1.9, D-V5 : l'approbation lie (id, version, SHA-256). La version est NOTÉE à côté de l'empreinte, elle n'autorise
// jamais ; elle dit ce qui a changé, et une version qui DESCEND ne s'approuve que par un geste explicite, refusé par le
// registre (pas seulement par la vue).

import Foundation
import Testing
@testable import MonitorEngine

/// Un manifeste réécrit avec une autre version : mêmes clés, octets différents (donc une autre empreinte).
private func poserVersion(_ v: String, dans p: PluginInstalle) throws {
    let url = p.dossier.appendingPathComponent("plugin.json")
    var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    json["version"] = v
    try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]).write(to: url)
}

/// Approuve le plugin tel qu'il est sur le disque MAINTENANT, comme le fait le modèle : version et capacités du manifeste.
@discardableResult
private func approuverNote(_ p: PluginInstalle, accepterDescente: Bool = false) throws -> PluginDecouvert {
    let d = p.redecouvert()
    let m = try #require(d.manifeste)
    let e = try #require(p.registre.etat(de: d).empreinte)
    try p.registre.approuver(id: d.id, empreinte: e, leEpoch: 1_790_000_000, version: m.version,
                             capacites: CapacitesPlugin(manifeste: m), accepterDescente: accepterDescente)
    return d
}

@Suite("Plugins : la version dans l'approbation")
struct VersionApprobationPluginTests {

    // MARK: Ce qui est noté

    @Test("une approbation note la version et les capacités, et un registre rouvert les relit")
    func noteEtRelit() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try approuverNote(p)
        let rouvert = ApprobationsPlugins(url: p.banc.racine.appendingPathComponent("registre/approbations.json"),
                                          racineInstantanes: p.racineInstantanes)
        let e = try #require(rouvert.enregistrement(p.id))
        #expect(e.version == "1.0.0")
        #expect(try #require(e.capacites).contains { $0.hasPrefix("lance:") })
    }

    @Test("une approbation d'avant la V1.9 se lit sans version, et rien ne la devine")
    func avantLaV19() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()        // l'ancien geste : ni version ni capacités
        let url = p.banc.racine.appendingPathComponent("registre/approbations.json")
        let racine = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let enregistrement = try #require((racine["plugins"] as? [String: Any])?[p.id] as? [String: Any])
        #expect(enregistrement["version"] == nil && enregistrement["capacites"] == nil,
                "une approbation sans version n'en écrit pas une de force")
        let rouvert = ApprobationsPlugins(url: url, racineInstantanes: p.racineInstantanes)
        #expect(rouvert.enregistrement(p.id)?.version == nil)
        #expect(rouvert.etat(de: p.decouvert).etat == .approuve, "elle approuve toujours")
    }

    @Test("un registre ÉCRIT par une version plus récente (champs inconnus) se lit sans les perdre de vue ni planter")
    func champsInconnusIgnores() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try approuverNote(p)
        let url = p.banc.racine.appendingPathComponent("registre/approbations.json")
        var racine = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var plugins = try #require(racine["plugins"] as? [String: Any])
        var e = try #require(plugins[p.id] as? [String: Any])
        e["champ_du_futur"] = ["x": 1]
        plugins[p.id] = e; racine["plugins"] = plugins
        try JSONSerialization.data(withJSONObject: racine).write(to: url)
        let rouvert = ApprobationsPlugins(url: url, racineInstantanes: p.racineInstantanes)
        #expect(rouvert.erreurLecture == nil)
        #expect(rouvert.enregistrement(p.id)?.version == "1.0.0")
    }

    // MARK: La version dit ce qui a changé, l'empreinte décide

    @Test("une version qui monte : suspendu, et la première phrase nomme les deux numéros")
    func versionMonte() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try approuverNote(p)
        try poserVersion("1.1.0", dans: p)
        guard case .suspendu(let c) = p.registre.etat(de: p.redecouvert()).etat else {
            Issue.record("une version qui monte a gardé l'approbation"); return
        }
        #expect(c == [.versionChangee(de: "1.0.0", a: "1.1.0"), .manifeste])
        #expect(c[0].phrase.contains("1.0.0") && c[0].phrase.contains("1.1.0"))
        #expect(!c[0].estUneDescente)
    }

    @Test("une version qui DESCEND : suspendu, reconnaissable comme une descente")
    func versionDescend() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try poserVersion("2.0.0", dans: p)
        try approuverNote(p)
        try poserVersion("1.0.0", dans: p)
        guard case .suspendu(let c) = p.registre.etat(de: p.redecouvert()).etat else {
            Issue.record("une version qui descend a gardé l'approbation"); return
        }
        #expect(c == [.versionDescend(de: "2.0.0", a: "1.0.0"), .manifeste])
        #expect(c[0].estUneDescente && !c[1].estUneDescente)
        #expect(c[0].phrase == "Version plus ancienne que celle que tu avais approuvée (2.0.0 → 1.0.0). L'approuver demande un geste à part.")
    }

    @Test("le manifeste change sans que la version change : seul « le manifeste a changé » est dit")
    func memeVersionAutreManifeste() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try approuverNote(p)
        let url = p.dossier.appendingPathComponent("plugin.json")
        try (try Data(contentsOf: url) + Data("\n".utf8)).write(to: url)
        #expect(p.registre.etat(de: p.redecouvert()).etat == .suspendu([.manifeste]))
    }

    @Test("une approbation sans version ne devine rien : une version qui change ne dit que « le manifeste a changé »")
    func sansVersionNotee() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        try poserVersion("3.0.0", dans: p)
        #expect(p.registre.etat(de: p.redecouvert()).etat == .suspendu([.manifeste]))
    }

    @Test("la version ne fait JAMAIS autorité : même empreinte, un autre numéro noté, et c'est l'empreinte qui juge")
    func lEmpreinteSeuleAutorise() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        let e = try #require(p.registre.etat(de: p.decouvert).empreinte)
        // Une approbation qui note 9.9.9 pour un manifeste qui dit 1.0.0 et dont l'empreinte est la bonne.
        try p.registre.approuver(id: p.id, empreinte: e, leEpoch: 1, version: "9.9.9")
        #expect(p.registre.etat(de: p.decouvert).etat == .approuve)
        #expect(p.registre.autoriser(p.decouvert, home: "/").isSuccess)
    }

    @Test("une descente ne se lance pas : `autoriser` la refuse avec la phrase de la descente d'abord")
    func descenteNeSeLancePas() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try poserVersion("2.0.0", dans: p)
        try approuverNote(p)
        try poserVersion("1.0.0", dans: p)
        guard case .failure(.etat(.suspendu(let c))) = p.registre.autoriser(p.redecouvert(), home: "/") else {
            Issue.record("une version plus ancienne a obtenu l'autorisation de lancer"); return
        }
        #expect(c.first == .versionDescend(de: "2.0.0", a: "1.0.0"))
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path))
    }

    // MARK: Le refus de la descente

    @Test("approuver une version plus ancienne SANS le geste est refusé, rien n'est écrit, la phrase nomme les deux numéros")
    func descenteRefuseeSansGeste() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try poserVersion("2.0.0", dans: p)
        try approuverNote(p)
        let avant = try #require(p.registre.enregistrement(p.id))
        try poserVersion("1.0.0", dans: p)
        #expect(throws: ErreurApprobation.versionDescend(approuvee: "2.0.0", courante: "1.0.0")) { try approuverNote(p) }
        #expect(p.registre.enregistrement(p.id) == avant, "le refus a écrit quelque chose")
        let phrase = ErreurApprobation.versionDescend(approuvee: "2.0.0", courante: "1.0.0").phrase
        #expect(phrase.hasPrefix("La version 1.0.0 est plus ancienne que la 2.0.0 que tu avais approuvée"),
                "la plus récente est celle qu'on propose, la plus ancienne celle de l'accord : \(phrase)")
        guard case .suspendu = p.registre.etat(de: p.redecouvert()).etat else { Issue.record("la descente refusée a levé la suspension"); return }
    }

    @Test("avec le geste explicite, la version plus ancienne est approuvée et NOTÉE : le registre ne ment pas sur ce qui a été approuvé")
    func descenteAccepteeAvecGeste() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try poserVersion("2.0.0", dans: p)
        try approuverNote(p)
        try poserVersion("1.0.0", dans: p)
        try approuverNote(p, accepterDescente: true)
        #expect(p.registre.enregistrement(p.id)?.version == "1.0.0")
        #expect(p.registre.etat(de: p.redecouvert()).etat == .approuve)
        // Et le geste n'ouvre PAS la suivante : redescendre encore demande un nouveau geste.
        try poserVersion("0.9.0", dans: p)
        #expect(throws: ErreurApprobation.versionDescend(approuvee: "1.0.0", courante: "0.9.0")) { try approuverNote(p) }
    }

    @Test("ce qui n'est pas une descente passe sans geste : même version, correctif, mineure, construction seule, sortie de préversion")
    func cequiNestPasUneDescente() throws {
        let cas: [(avant: String, apres: String)] = [
            ("1.0.0", "1.0.0"), ("1.0.0", "1.0.1"), ("1.0.9", "1.1.0"), ("9.9.9", "10.0.0"),
            ("2.0.0+a", "2.0.0+b"), ("2.0.0+z", "2.0.0+a"), ("1.0.0-rc.1", "1.0.0"), ("1.0.0-rc.1", "1.0.0-rc.2"),
        ]
        for c in cas {
            let p = try PluginInstalle(); defer { p.nettoyer() }
            try poserVersion(c.avant, dans: p)
            try approuverNote(p)
            try poserVersion(c.apres, dans: p)
            #expect(throws: Never.self, "« \(c.avant) » → « \(c.apres) » n'est pas une descente") { try approuverNote(p) }
            #expect(p.registre.enregistrement(p.id)?.version == c.apres)
        }
    }

    @Test("ce qui EST une descente est refusé : correctif, mineure, majeure (comparés en nombres), préversion d'une version stable")
    func cequiEstUneDescente() throws {
        let cas: [(avant: String, apres: String)] = [
            ("1.0.1", "1.0.0"), ("1.1.0", "1.0.9"), ("2.0.0", "1.9.9"), ("10.0.0", "9.9.9"), ("1.0.0", "1.0.0-rc.1"),
            ("1.0.0-rc.2", "1.0.0-rc.1"), ("1.0.0-rc.10", "1.0.0-rc.9"),
        ]
        for c in cas {
            let p = try PluginInstalle(); defer { p.nettoyer() }
            try poserVersion(c.avant, dans: p)
            try approuverNote(p)
            try poserVersion(c.apres, dans: p)
            #expect(throws: ErreurApprobation.versionDescend(approuvee: c.avant, courante: c.apres),
                    "« \(c.avant) » → « \(c.apres) » devrait être refusé") { try approuverNote(p) }
        }
    }

    @Test("la descente ne se juge que contre une approbation : refusé, oublié ou jamais vu, il n'y a rien à descendre")
    func rienAAbaisserSansApprobation() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try poserVersion("2.0.0", dans: p)
        try approuverNote(p)
        // Refusé : la version notée n'est plus une approbation.
        try p.registre.refuser(id: p.id, manifeste: try #require(p.registre.etat(de: p.redecouvert()).empreinte).manifeste, leEpoch: 1)
        try poserVersion("1.0.0", dans: p)
        #expect(throws: Never.self) { try approuverNote(p) }
        // Oublié : plus d'enregistrement du tout.
        try poserVersion("2.0.0", dans: p)
        try approuverNote(p)
        try p.registre.oublier(id: p.id)
        try poserVersion("1.0.0", dans: p)
        #expect(throws: Never.self) { try approuverNote(p) }
    }

    @Test("un appelant qui ne donne pas la version ne fait pas juger la descente (et n'inscrit pas de version) : seul le modèle la donne")
    func sansVersionPasDeJugement() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try poserVersion("2.0.0", dans: p)
        try approuverNote(p)
        try poserVersion("1.0.0", dans: p)
        let e = try #require(p.registre.etat(de: p.redecouvert()).empreinte)
        #expect(throws: Never.self) { try p.registre.approuver(id: p.id, empreinte: e, leEpoch: 1) }
        #expect(p.registre.enregistrement(p.id)?.version == nil)
    }

    // MARK: La comparaison

    @Test("sens : monte, descend, identique, inconnu — la construction ne compte pas, la précédence est numérique")
    func sens() {
        typealias P = PolitiqueVersionPlugin
        #expect(P.sens(approuvee: "1.0.0", courante: "1.0.1") == .monte)
        #expect(P.sens(approuvee: "1.0.1", courante: "1.0.0") == .descend)
        #expect(P.sens(approuvee: "1.0.0", courante: "1.0.0+x") == .identique)
        #expect(P.sens(approuvee: "9.0.0", courante: "10.0.0") == .monte)
        #expect(P.sens(approuvee: "1.0.0", courante: "1.0.0-alpha") == .descend)
        #expect(P.sens(approuvee: nil, courante: "1.0.0") == .inconnu)
        #expect(P.sens(approuvee: "1.0", courante: "1.0.0") == .inconnu)
        #expect(P.sens(approuvee: "1.0.0", courante: "beta") == .inconnu)
    }
}

// MARK: - Le verdict (préparation du catalogue V5)

@Suite("Plugins : le verdict de version (préparation V5, rien n'autorise)")
struct PolitiqueVersionPluginTests {

    private let sha = EmpreintePlugin(manifeste: "aaa", fichiers: ["/x": "1"])
    private let autre = EmpreintePlugin(manifeste: "bbb", fichiers: ["/x": "1"])
    private func enr(version: String?, capacites: [String]? = nil, decision: EnregistrementPlugin.Decision = .approuve) -> EnregistrementPlugin {
        EnregistrementPlugin(decision: decision, empreinte: sha, leEpoch: 1, version: version, capacites: capacites)
    }
    private func verdict(_ e: EnregistrementPlugin?, version: String, empreinte: EmpreintePlugin? = nil,
                         capacites: [String] = ["lance:/a"]) -> PolitiqueVersionPlugin.Verdict {
        PolitiqueVersionPlugin.verdict(approuve: e, version: version, empreinte: empreinte ?? sha,
                                       capacites: CapacitesPlugin(elements: capacites))
    }

    @Test("jamais approuvé, refusé ou oublié : rien à comparer, rien à redemander à ce titre")
    func jamais() {
        #expect(verdict(nil, version: "1.0.0") == .jamaisApprouve)
        #expect(verdict(enr(version: "1.0.0", decision: .refuse), version: "1.0.0") == .jamaisApprouve)
        #expect(!PolitiqueVersionPlugin.Verdict.jamaisApprouve.redemande)
    }

    @Test("une approbation sans version : « version non notée », jamais devinée")
    func nonNotee() {
        #expect(verdict(enr(version: nil), version: "1.0.0") == .versionNonNotee)
        #expect(verdict(enr(version: "n'importe quoi"), version: "1.0.0") == .versionNonNotee)
        #expect(PolitiqueVersionPlugin.Verdict.versionNonNotee.redemande)
    }

    @Test("même version, même empreinte : identique, rien à redemander")
    func identique() {
        #expect(verdict(enr(version: "1.0.0"), version: "1.0.0") == .identique)
        #expect(!PolitiqueVersionPlugin.Verdict.identique.redemande)
    }

    @Test("même version, empreinte différente : l'auteur a retouché sans monter son numéro")
    func memeVersionAutreContenu() {
        #expect(verdict(enr(version: "1.0.0"), version: "1.0.0", empreinte: autre) == .memeVersionAutreContenu(version: "1.0.0"))
        // Seule la construction change : même précédence, mais ce n'est pas « identique » (le texte a changé).
        #expect(verdict(enr(version: "1.0.0+a"), version: "1.0.0+b", empreinte: autre) == .memeVersionAutreContenu(version: "1.0.0+b"))
    }

    @Test("une mise à jour dit ce qu'elle change aux capacités : égales, en hausse, en baisse, ou non notées")
    func miseAJour() {
        let notees = ["lance:/a", "ouvre:https://exemple.fr"]
        #expect(verdict(enr(version: "1.0.0", capacites: notees), version: "1.0.1", empreinte: autre,
                        capacites: notees) == .miseAJour(de: "1.0.0", a: "1.0.1", capacites: .egales))
        #expect(verdict(enr(version: "1.0.0", capacites: notees), version: "1.1.0", empreinte: autre,
                        capacites: notees + ["jeton:t->nas.local"])
                == .miseAJour(de: "1.0.0", a: "1.1.0", capacites: .enHausse(ajouts: ["jeton:t->nas.local"])))
        #expect(verdict(enr(version: "1.0.0", capacites: notees), version: "1.1.0", empreinte: autre,
                        capacites: ["lance:/a"])
                == .miseAJour(de: "1.0.0", a: "1.1.0", capacites: .enBaisse(retirees: ["ouvre:https://exemple.fr"])))
        #expect(verdict(enr(version: "1.0.0"), version: "1.0.1", empreinte: autre)
                == .miseAJour(de: "1.0.0", a: "1.0.1", capacites: nil))
        #expect(PolitiqueVersionPlugin.Verdict.miseAJour(de: "1.0.0", a: "1.0.1", capacites: .egales).redemande,
                "à capacités égales l'empreinte a changé : on redemande, aucun catalogue n'autorise en silence")
    }

    @Test("une descente exige un geste explicite, rien d'autre")
    func descente() {
        let v = verdict(enr(version: "2.0.0"), version: "1.0.0", empreinte: autre)
        #expect(v == .descente(de: "2.0.0", a: "1.0.0"))
        #expect(v.exigeGesteExplicite && v.redemande)
        #expect(!PolitiqueVersionPlugin.Verdict.identique.exigeGesteExplicite)
        #expect(!PolitiqueVersionPlugin.Verdict.miseAJour(de: "1.0.0", a: "2.0.0", capacites: nil).exigeGesteExplicite)
    }
}

// MARK: - Les capacités

@Suite("Plugins : les capacités d'un manifeste")
struct CapacitesPluginTests {

    private func manifeste(transport: TransportPlugin = .exec(argv: ["{dossier}/run.sh", "--x"]),
                           actions: [ActionAutorisee] = [], secrets: [SecretPlugin] = [], commandes: [CommandePlugin] = [],
                           abonnement: AbonnementPlugin? = nil) -> ManifestePlugin {
        ManifestePlugin(id: "p", nom: "P", version: "1.0.0", composant: .stat, formes: [.small], transport: transport,
                        actionsAutorisees: actions, secrets: secrets, commandes: commandes, abonnement: abonnement)
    }

    @Test("chaque pouvoir est une phrase : programme, adresse lue, fichier lu")
    func transports() {
        #expect(CapacitesPlugin(manifeste: manifeste()).elements == ["lance:{dossier}/run.sh"])
        #expect(CapacitesPlugin(manifeste: manifeste(transport: .http(url: "https://a.fr/x"))).elements == ["lit:https://a.fr/x"])
        #expect(CapacitesPlugin(manifeste: manifeste(transport: .file(chemin: "/tmp/f"))).elements == ["lit:fichier:/tmp/f"])
    }

    @Test("actions, jetons (un par site), commandes et écoute : tout ce qui peut sortir du plugin est listé")
    func tout() {
        let c = CapacitesPlugin(manifeste: manifeste(
            actions: [.url(schemas: ["https"], hotes: ["a.fr", "b.fr"]), .app(ids: ["com.apple.Music"])],
            secrets: [SecretPlugin(nom: "jeton", libelle: "J", hotes: .liste(["nas:8123", "autre:80"])),
                      SecretPlugin(nom: "autre", libelle: "A", hotes: .adresse("serveur"))],
            commandes: [CommandePlugin(id: "allume", libelle: "Allumer", methode: .post, url: "http://nas/api")],
            abonnement: AbonnementPlugin(hote: .site("nas:8123"), secret: "jeton", securise: true)))
        #expect(c.elements == [
            "commande:allume POST http://nas/api", "ecoute:homeassistant:nas:8123:wss", "jeton:autre->adresse:serveur",
            "jeton:jeton->autre:80", "jeton:jeton->nas:8123", "lance:{dossier}/run.sh", "libelle:allume Allumer", "ouvre:app:com.apple.Music", "ouvre:https://a.fr", "ouvre:https://b.fr",
        ])
    }

    @Test("l'ordre et les doublons ne changent pas la liste ; le nom, les formes, la cadence n'y sont pas")
    func ordreEtDoublons() {
        let a = CapacitesPlugin(elements: ["b", "a", "b"]), b = CapacitesPlugin(elements: ["a", "b"])
        #expect(a == b)
        let m1 = manifeste(), m2 = ManifestePlugin(id: "p", nom: "Un autre nom", version: "9.9.9", composant: .gauge,
                                                    formes: [.wide], transport: .exec(argv: ["{dossier}/run.sh", "--y"]), relectureSecondes: 600)
        #expect(CapacitesPlugin(manifeste: m1) == CapacitesPlugin(manifeste: m2), "la version, le nom et la cadence ne sont pas des pouvoirs")
    }

    @Test("évolution : égales, en hausse (même si autre chose disparaît), en baisse")
    func evolution() {
        let avant = CapacitesPlugin(elements: ["a", "b"])
        #expect(CapacitesPlugin(elements: ["b", "a"]).evolution(depuis: avant) == .egales)
        #expect(CapacitesPlugin(elements: ["a", "b", "c"]).evolution(depuis: avant) == .enHausse(ajouts: ["c"]))
        #expect(CapacitesPlugin(elements: ["a", "c"]).evolution(depuis: avant) == .enHausse(ajouts: ["c"]),
                "un site de plus compte, même si un autre a disparu")
        #expect(CapacitesPlugin(elements: ["a"]).evolution(depuis: avant) == .enBaisse(retirees: ["b"]))
    }
}
