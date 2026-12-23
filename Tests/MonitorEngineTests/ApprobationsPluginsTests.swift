// ApprobationsPluginsTests.swift
//
// Empreintes, approbation, suspension et droit de lancer. Le point dur : un plugin jamais approuvé ne tourne
// JAMAIS, et un plugin dont le manifeste ou le programme (ou un fichier nommé dans `argv`) a changé depuis
// l'approbation est suspendu avec la liste de ce qui a changé.

import Foundation
import Testing
@testable import MonitorEngine

/// Un plugin installé dans un dossier jetable, avec son registre d'approbations.
struct PluginInstalle {
    let banc: BancPlugin
    let id: String
    let decouvert: PluginDecouvert
    let registre: ApprobationsPlugins
    var dossier: URL { decouvert.dossier }

    /// Installe `plugins/<id>/` avec un script `run.sh` qui écrit un témoin `lance` puis répond.
    ///
    /// Le témoin est écrit dans le RÉPERTOIRE DE TRAVAIL (le dossier du plugin), pas à côté de `$0` : le programme
    /// tourne depuis une copie privée (revue Codex, re-revue, HIGH TOCTOU), `$0` n'est plus dans le dossier du plugin.
    ///
    /// `schema` 2 : le manifeste peut porter `reglages` et `secrets` (V1 §1.1 et §1.2), jamais une valeur de jeton.
    init(id: String = "horloge", argvApresProgramme: [String] = [], transport: [String: Any]? = nil,
         script: String = #"touch lance; printf '{"x":1}'"#,
         schema: Int = 1, reglages: [[String: Any]] = [], secrets: [[String: Any]] = []) throws {
        banc = try BancPlugin()
        self.id = id
        let dossier = banc.racine.appendingPathComponent("plugins/\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let run = dossier.appendingPathComponent("run.sh")
        try ("#!/bin/sh\n" + script + "\n").write(to: run, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
        let transportJSON: [String: Any] = transport ?? ["type": "exec", "argv": ["{dossier}/run.sh"] + argvApresProgramme]
        var manifeste: [String: Any] = [
            "schema": schema, "id": id, "nom": "Horloge", "version": "1.0.0", "composant": "stat",
            "formes": ["small"], "transport": transportJSON,
        ]
        if !reglages.isEmpty { manifeste["reglages"] = reglages }
        if !secrets.isEmpty { manifeste["secrets"] = secrets }
        let octets = try JSONSerialization.data(withJSONObject: manifeste, options: [.sortedKeys])
        try octets.write(to: dossier.appendingPathComponent("plugin.json"))
        let trouves = DecouvertePlugins.decouvrir(dans: banc.racine.appendingPathComponent("plugins"))
        decouvert = try #require(trouves.first)
        // Les instantanés privés des lancements vont dans le banc (jamais dans le temporaire partagé) : ils partent avec lui.
        registre = ApprobationsPlugins(url: banc.racine.appendingPathComponent("registre/approbations.json"),
                                       racineInstantanes: banc.racine.appendingPathComponent("instantanes"))
    }

    /// Le dossier des copies privées de ce plugin installé (`autoriser` le crée au premier lancement).
    var racineInstantanes: URL { banc.racine.appendingPathComponent("instantanes") }

    /// Les dossiers d'instantanés présents maintenant (un par lancement non nettoyé).
    var instantanesPresents: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: racineInstantanes.path)) ?? []).sorted()
    }

    func nettoyer() { banc.nettoyer() }

    /// Relit le dossier (après une modification de fichier) : les octets du manifeste sont relus.
    func redecouvert() -> PluginDecouvert {
        DecouvertePlugins.decouvrir(dans: banc.racine.appendingPathComponent("plugins")).first { $0.id == id }!
    }

    func approuver(_ plugin: PluginDecouvert? = nil) throws {
        let p = plugin ?? decouvert
        let e = registre.etat(de: p)
        try registre.approuver(id: p.id, empreinte: try #require(e.empreinte), leEpoch: 1_790_000_000)
    }

    var temoin: URL { dossier.appendingPathComponent("lance") }

    func lancer(_ plugin: PluginDecouvert? = nil) async throws -> ResultatProcessusPlugin {
        try await ExecuteurPlugin.executer(plugin ?? decouvert, approbations: registre, home: banc.racine.path,
                                           limiteur: LimiteurExecutions(maximum: 1)).get()
    }
}

@Suite("Plugins : empreintes sha256")
struct EmpreintesPluginTests {

    @Test("vecteurs sha256 connus")
    func vecteurs() {
        #expect(EmpreintesPlugin.sha256(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(EmpreintesPlugin.sha256(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test("un fichier se hache par blocs et donne le même résultat qu'en une fois")
    func fichierParBlocs() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let url = banc.racine.appendingPathComponent("gros.bin")
        let octets = Data((0..<(2_500_000)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        try octets.write(to: url)
        #expect(try EmpreintesPlugin.sha256(fichier: url.path) == EmpreintesPlugin.sha256(octets))
    }

    @Test("un lien symbolique est suivi : c'est le contenu lancé qui compte")
    func lienSuivi() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let cible = banc.racine.appendingPathComponent("cible"), lien = banc.racine.appendingPathComponent("lien")
        try Data("contenu".utf8).write(to: cible)
        try FileManager.default.createSymbolicLink(at: lien, withDestinationURL: cible)
        #expect(try EmpreintesPlugin.sha256(fichier: lien.path) == EmpreintesPlugin.sha256(Data("contenu".utf8)))
    }

    @Test("introuvable, dossier, trop gros : trois refus distincts")
    func refus() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        #expect(throws: ErreurEmpreinte.introuvable("/nonexistent/x")) { try EmpreintesPlugin.sha256(fichier: "/nonexistent/x") }
        #expect(throws: ErreurEmpreinte.pasUnFichier(banc.racine.path)) { try EmpreintesPlugin.sha256(fichier: banc.racine.path) }
        // Un fichier creux d'un octet au-dessus du plafond : refusé sans être lu.
        let gros = banc.racine.appendingPathComponent("creux")
        FileManager.default.createFile(atPath: gros.path, contents: nil)
        let h = try FileHandle(forWritingTo: gros)
        try h.truncate(atOffset: UInt64(EmpreintesPlugin.fichierMax + 1)); try h.close()
        #expect(throws: ErreurEmpreinte.tropGros(gros.path, plafondMo: 64)) { try EmpreintesPlugin.sha256(fichier: gros.path) }
        // Témoin : au plafond exact, ça passe.
        let h2 = try FileHandle(forWritingTo: gros)
        try h2.truncate(atOffset: UInt64(EmpreintesPlugin.fichierMax)); try h2.close()
        #expect(throws: Never.self) { try EmpreintesPlugin.sha256(fichier: gros.path) }
    }

    // MARK: Contre-revue de 270269e, N3 — `/usr/local/bin/node` (74 Mo) : identifié, puis refusé à l'empreinte

    @Test("N3 : le plafond est un paramètre de la lecture, et la phrase du refus dit celui qui a joué")
    func plafondParametre() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let f = banc.racine.appendingPathComponent("f.bin"), g = banc.racine.appendingPathComponent("g.bin")
        FileManager.default.createFile(atPath: f.path, contents: Data(count: 1_048_576))      // 1 Mio
        FileManager.default.createFile(atPath: g.path, contents: Data(count: 1_048_577))      // 1 Mio + 1 octet
        #expect(throws: Never.self) { _ = try EmpreintesPlugin.lire(fichier: f.path, plafond: 1_048_576) }          // au plafond : passe
        let e = ErreurEmpreinte.tropGros(g.path, plafondMo: 1)
        #expect(throws: e) { _ = try EmpreintesPlugin.lire(fichier: g.path, plafond: 1_048_576) }                  // un octet de plus : refus
        #expect(e.phrase.contains("1 Mo"), "la phrase ne dit pas le plafond qui a joué : \(e.phrase)")
        #expect(ErreurEmpreinte.tropGros("/x", plafondMo: 256).phrase.contains("256 Mo"))
        // Les deux plafonds : un fichier copié reste à 64 Mo ; un fichier épinglé (jamais copié) en a un plus large,
        // sans quoi un interpréteur d'éditeur de 74 Mo, identifié, ne serait jamais approuvable.
        #expect(EmpreintesPlugin.fichierMax == 64 * 1024 * 1024)
        #expect(EmpreintesPlugin.epingleMax == 256 * 1024 * 1024)
    }

    @Test("N3 : un interpréteur épinglé de 74 Mo s'empreint et se prépare, un fichier COPIÉ du même poids reste refusé à 64 Mo")
    func interpreteurEpingleDeSoixanteQuatorzeMo() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let d = banc.racine.path
        let octets = 74_034_640                                  // la taille de /usr/local/bin/node de cette machine
        /// Une copie de /usr/bin/true (un vrai Mach-O) étendue de zéros jusqu'à `taille` : creuse, quasi gratuite à écrire.
        func natifDe(_ nom: String, taille: Int) throws -> String {
            let chemin = d + "/" + nom
            try fm.copyItem(atPath: "/usr/bin/true", toPath: chemin)
            let h = try FileHandle(forWritingTo: URL(fileURLWithPath: chemin))
            try h.truncate(atOffset: UInt64(taille)); try h.close()
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: chemin)
            return chemin
        }
        // Un interpréteur du dossier (shebang) : rôle INTERPRÉTEUR, épinglé, jamais copié.
        let gros = try natifDe("interp", taille: octets)
        let run = d + "/run"
        try "#!\(gros)\nrien\n".write(toFile: run, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run)
        // L'empreinte : avant, `tropGros` (le même plafond que pour une copie) alors que l'identification avait accepté.
        let e = try EmpreintesPlugin.calculer(octetsManifeste: Data("m".utf8), transportResolu: .exec(argv: [run]), dossier: d)
        #expect(e.fichiers[gros] != nil && e.fichiers[run] != nil, "l'empreinte ne couvre pas l'interpréteur épinglé : \(e.fichiers.keys)")
        // L'instantané : la même règle, sur le même fichier (une seule décision pour les deux lectures).
        let identification = try LancementIdentifiable.identifier(argv: [run], dossier: d).get()
        let prep = try InstantanesPlugins.preparer(identification: identification, argv: [run], dossier: d,
                                                   racine: banc.racine.appendingPathComponent("instantanes", isDirectory: true))
        defer { if let prive = prep.dossierPrive { InstantanesPlugins.nettoyer(prive) } }
        #expect(prep.fichiers[gros] == e.fichiers[gros], "l'empreinte du lancement et l'empreinte courante diffèrent")
        #expect(prep.epingles.contains { $0.chemin == gros }, "l'interpréteur n'est pas épinglé")

        // Témoin négatif : un programme natif du dossier (forme A) de la même taille est COPIÉ : 64 Mo, refusé aux deux endroits.
        let copie = try natifDe("programme", taille: octets)
        let attendu = ErreurEmpreinte.tropGros(copie, plafondMo: 64)
        #expect(throws: attendu) {
            _ = try EmpreintesPlugin.calculer(octetsManifeste: Data("m".utf8), transportResolu: .exec(argv: [copie]), dossier: d)
        }
        let idCopie = try LancementIdentifiable.identifier(argv: [copie], dossier: d).get()
        #expect(throws: attendu) {
            _ = try InstantanesPlugins.preparer(identification: idCopie, argv: [copie], dossier: d,
                                                racine: banc.racine.appendingPathComponent("instantanes2", isDirectory: true))
        }
        // Et l'épinglé a son plafond : un octet au-dessus, refusé sans être lu, avec SA phrase (256 Mo).
        let trop = try natifDe("trop-gros", taille: EmpreintesPlugin.epingleMax + 1)
        let runTrop = d + "/run-trop"
        try "#!\(trop)\nrien\n".write(toFile: runTrop, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: runTrop)
        #expect(throws: ErreurEmpreinte.tropGros(trop, plafondMo: 256)) {
            _ = try EmpreintesPlugin.calculer(octetsManifeste: Data("m".utf8), transportResolu: .exec(argv: [runTrop]), dossier: d)
        }
    }

    @Test("fichiers en jeu : le programme et le script que la grammaire désigne (le premier argument d'un interpréteur), jamais les autres arguments")
    func fichiersEnJeu() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let script = banc.racine.appendingPathComponent("s.py")
        try Data("x".utf8).write(to: script)
        let dossier = banc.racine.path
        let en = try EmpreintesPlugin.fichiersEnJeu(
            .exec(argv: ["/usr/bin/python3", script.path, "relatif.py", "/absent/x", "--json", banc.racine.path]), dossier: dossier)
        #expect(en == ["/usr/bin/python3", script.path])
        #expect(try EmpreintesPlugin.fichiersEnJeu(.http(url: "https://exemple.fr/"), dossier: dossier) == [])
        #expect(try EmpreintesPlugin.fichiersEnJeu(.file(chemin: "/tmp/x"), dossier: dossier) == [])
    }

    @Test("changements : manifeste, modifié, ajouté, retiré, dans un ordre stable")
    func changements() {
        let a = EmpreintePlugin(manifeste: "m1", fichiers: ["/a": "1", "/b": "2", "/c": "3"])
        let c = EmpreintePlugin(manifeste: "m2", fichiers: ["/a": "1", "/b": "X", "/d": "4"])
        #expect(EmpreintesPlugin.changements(approuvee: a, courante: c)
                == [.manifeste, .fichierModifie("/b"), .fichierRetire("/c"), .fichierAjoute("/d")])
        #expect(EmpreintesPlugin.changements(approuvee: a, courante: a).isEmpty)
    }
}

@Suite("Plugins : approbation et droit de lancer", .serialized)
struct ApprobationsPluginsTests {

    // MARK: Le verdict, pur

    @Test("table du verdict")
    func tableDuVerdict() {
        let e = EmpreintePlugin(manifeste: "m", fichiers: ["/p": "1"])
        let approuve = EnregistrementPlugin(decision: .approuve, empreinte: e, leEpoch: 1)
        #expect(EvaluationApprobation.evaluer(nil, courante: e) == .nonApprouve)
        #expect(EvaluationApprobation.evaluer(approuve, courante: e) == .approuve)
        var coupe = approuve; coupe.actif = false
        #expect(EvaluationApprobation.evaluer(coupe, courante: e) == .desactive)
        #expect(EvaluationApprobation.evaluer(approuve, courante: EmpreintePlugin(manifeste: "M", fichiers: ["/p": "1"]))
                == .suspendu([.manifeste]))
        #expect(EvaluationApprobation.evaluer(approuve, courante: EmpreintePlugin(manifeste: "m", fichiers: ["/p": "2"]))
                == .suspendu([.fichierModifie("/p")]))
        // Le changement prime sur l'interrupteur : un plugin coupé ET modifié redemande, il ne dort pas.
        #expect(EvaluationApprobation.evaluer(coupe, courante: EmpreintePlugin(manifeste: "M", fichiers: ["/p": "1"]))
                == .suspendu([.manifeste]))
        let refuse = EnregistrementPlugin(decision: .refuse, empreinte: EmpreintePlugin(manifeste: "m"), leEpoch: 1, actif: false)
        #expect(EvaluationApprobation.evaluer(refuse, courante: e) == .refuse)
        #expect(EvaluationApprobation.evaluer(refuse, courante: EmpreintePlugin(manifeste: "autre")) == .nonApprouve)
        #expect(EvaluationApprobation.evaluer(approuve, courante: nil, incalculable: .introuvable("/p")).lancable == false)
    }

    @Test("seul « approuvé » est lançable")
    func seulApprouveLance() {
        #expect(EtatApprobation.approuve.lancable)
        for e in [EtatApprobation.nonApprouve, .desactive, .refuse, .suspendu([.manifeste])] { #expect(!e.lancable) }
    }

    // MARK: Jamais lancé sans approbation

    @Test("un plugin jamais approuvé n'est pas lançable, et le témoin positif l'est une fois approuvé")
    func jamaisApprouveJamaisLance() async throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        guard case .failure(let refus) = p.registre.autoriser(p.decouvert, home: p.banc.racine.path) else {
            Issue.record("un plugin non approuvé a obtenu l'autorisation de lancer"); return
        }
        #expect(refus == .etat(.nonApprouve))
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path), "le plugin a tourné sans approbation")
        // Témoin positif : le même plugin, approuvé, tourne.
        try p.approuver()
        let r = try await p.lancer()
        #expect(r.fin == .sortie(0))
        #expect(String(decoding: r.stdout, as: UTF8.self) == #"{"x":1}"#)
        #expect(FileManager.default.fileExists(atPath: p.temoin.path))
    }

    @Test("refusé ou désactivé : pas lançable")
    func refuseOuDesactive() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.registre.refuser(id: p.id, manifeste: p.registre.etat(de: p.decouvert).empreinte!.manifeste, leEpoch: 1)
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.etat(.refuse)))
        try p.approuver()
        #expect(p.registre.autoriser(p.decouvert, home: "/").isSuccess)
        try p.registre.regler(id: p.id, actif: false)
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.etat(.desactive)))
        try p.registre.regler(id: p.id, actif: true)
        #expect(p.registre.autoriser(p.decouvert, home: "/").isSuccess)
    }

    // MARK: Suspension au moindre changement

    @Test("le programme change : suspendu, rien ne tourne, et la raison est dite")
    func programmeModifie() async throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let run = p.dossier.appendingPathComponent("run.sh")
        try ("#!/bin/sh\ntouch lance; printf pirate\n").write(to: run, atomically: true, encoding: .utf8)
        guard case .failure(.etat(.suspendu(let c))) = p.registre.autoriser(p.decouvert, home: "/") else {
            Issue.record("un programme modifié a gardé son approbation"); return
        }
        #expect(c == [.fichierModifie(run.path)])
        #expect(c.first?.phrase.contains("run.sh") == true)
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path), "le programme modifié a tourné")
        // Ré-approuver ce qui est là maintenant rétablit le lancement.
        try p.approuver()
        #expect(p.registre.autoriser(p.decouvert, home: "/").isSuccess)
    }

    @Test("le manifeste change : suspendu, même si le programme est identique")
    func manifesteModifie() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        // Même contenu sémantique, un octet de plus : l'empreinte porte sur les OCTETS.
        let url = p.dossier.appendingPathComponent("plugin.json")
        try (try Data(contentsOf: url) + Data("\n".utf8)).write(to: url)
        let relu = p.redecouvert()
        guard case .failure(.etat(.suspendu(let c))) = p.registre.autoriser(relu, home: "/") else {
            Issue.record("un manifeste modifié a gardé son approbation"); return
        }
        #expect(c == [.manifeste])
    }

    @Test("un argument LIBRE n'est pas un fichier en jeu, même s'il porte le nom d'un fichier : seul le programme est empreint (revue du 12/11, constat 6)")
    func argumentLibreNEstPasEmpreint() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let lire = banc.racine.appendingPathComponent("lire.txt")
        try Data("v1".utf8).write(to: lire)
        let p = try PluginInstalle(argvApresProgramme: [lire.path, "disk"]); defer { p.nettoyer() }
        // `{dossier}/run.sh <fichier> disk` : un exécutable du dossier, suivi d'arguments libres. Seuls run.sh et l'interpréteur de
        // son shebang (/bin/sh) sont empreints ; le fichier nommé et le mot « disk » ne le sont pas, ni copiés, ni réécrits (ce
        // sont des mots du manifeste, couverts par l'empreinte du manifeste : le changer suspend le plugin, voir
        // `argumentLibreCouvertParLeManifeste`).
        let avant = try #require(p.registre.etat(de: p.decouvert).empreinte)
        #expect(Set(avant.fichiers.keys) == [p.dossier.appendingPathComponent("run.sh").path, "/bin/sh"])
        try p.registre.approuver(id: p.id, empreinte: avant, leEpoch: 1)
        #expect(p.registre.autoriser(p.decouvert, home: "/").isSuccess)
        // La limite assumée, dite dans docs/plugins.md : le contenu d'un fichier que le programme lira de lui-même n'est pas couvert.
        try Data("v2".utf8).write(to: lire)
        #expect(p.registre.autoriser(p.decouvert, home: "/").isSuccess)
    }

    @Test("le programme disparaît après l'approbation : suspendu, jamais lancé")
    func programmeDisparu() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        try FileManager.default.removeItem(at: p.dossier.appendingPathComponent("run.sh"))
        guard case .failure(.etat(.suspendu(let c))) = p.registre.autoriser(p.decouvert, home: "/") else {
            Issue.record("un programme disparu a gardé son approbation"); return
        }
        #expect(c.first?.phrase.contains("introuvable") == true)
    }

    @Test("jamais approuvé et programme introuvable : l'approbation est impossible, avec sa raison")
    func approbationImpossible() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try FileManager.default.removeItem(at: p.dossier.appendingPathComponent("run.sh"))
        let e = p.registre.etat(de: p.decouvert)
        #expect(e.etat == .nonApprouve)
        #expect(e.empreinte == nil)
        guard case .introuvable = e.probleme else { Issue.record("attendu : introuvable"); return }
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.empreinte(try #require(e.probleme))))
    }

    @Test("un transport http ou file s'approuve mais ne se lance pas")
    func httpEtFileNeSeLancentPas() throws {
        let p = try PluginInstalle(transport: ["type": "http", "url": "https://exemple.fr/etat.json"]); defer { p.nettoyer() }
        try p.approuver()
        #expect(p.registre.etat(de: p.decouvert).etat == .approuve)
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.transportNonExec))
    }

    @Test("un manifeste invalide n'est jamais lançable")
    func manifesteInvalide() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let d = banc.racine.appendingPathComponent("plugins/casse", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("{pas du json".utf8).write(to: d.appendingPathComponent("plugin.json"))
        let trouve = try #require(DecouvertePlugins.decouvrir(dans: banc.racine.appendingPathComponent("plugins")).first)
        guard case .invalide = trouve.lecture else { Issue.record("attendu : invalide"); return }
        let registre = ApprobationsPlugins(url: banc.racine.appendingPathComponent("r.json"))
        #expect(registre.autoriser(trouve, home: "/").isFailure(.etat(.nonApprouve)))
    }

    // MARK: Le registre

    @Test("le registre survit à un redémarrage, en 0600 dans un dossier 0700")
    func persistance() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        try p.registre.regler(id: p.id, actif: false)
        let relu = ApprobationsPlugins(url: p.banc.racine.appendingPathComponent("registre/approbations.json"))
        #expect(relu.erreurLecture == nil)
        #expect(relu.enregistrement(p.id) == p.registre.enregistrement(p.id))
        #expect(relu.enregistrement(p.id)?.actif == false)
        let fichier = p.banc.racine.appendingPathComponent("registre/approbations.json").path
        let perm = try FileManager.default.attributesOfItem(atPath: fichier)[.posixPermissions] as? Int
        #expect(perm == 0o600)
        let permDossier = try FileManager.default.attributesOfItem(atPath: (fichier as NSString).deletingLastPathComponent)[.posixPermissions] as? Int
        #expect(permDossier == 0o700)
        try p.registre.oublier(id: p.id)
        #expect(ApprobationsPlugins(url: URL(fileURLWithPath: fichier)).enregistrement(p.id) == nil)
    }

    // MARK: Le droit de passer devant sur un échec (D7)

    @Test("D7 : approuvé sans rien dire, un plugin n'a PAS le droit de passer devant sur un échec")
    func alerteEchecEteinteParDefaut() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        #expect(p.registre.enregistrement(p.id)?.alerteEchec == false)
        #expect(p.registre.echecsAutorises().isEmpty)
        // Témoin positif : la même approbation avec le droit donné le rend visible.
        try p.registre.approuver(id: p.id, empreinte: try #require(p.registre.etat(de: p.decouvert).empreinte),
                                 leEpoch: 1_790_000_000, alerteEchec: true)
        #expect(p.registre.echecsAutorises() == [p.id])
    }

    @Test("D7 : le droit se donne et se retire, et ne survit ni à la désactivation ni au refus ni à l'oubli")
    func alerteEchecSeDonneEtSeRetire() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.registre.regler(id: p.id, alerteEchec: true)
        #expect(p.registre.echecsAutorises().isEmpty, "un plugin jamais approuvé n'a aucun droit à donner")
        #expect(p.registre.enregistrement(p.id) == nil)
        try p.approuver()
        try p.registre.regler(id: p.id, alerteEchec: true)
        #expect(p.registre.echecsAutorises() == [p.id])
        try p.registre.regler(id: p.id, actif: false)
        #expect(p.registre.echecsAutorises().isEmpty, "un plugin désactivé ne passe devant personne")
        try p.registre.regler(id: p.id, actif: true)
        #expect(p.registre.echecsAutorises() == [p.id])
        try p.registre.regler(id: p.id, alerteEchec: false)
        #expect(p.registre.echecsAutorises().isEmpty)
        try p.registre.regler(id: p.id, alerteEchec: true)
        try p.registre.refuser(id: p.id, manifeste: "abc", leEpoch: 2)
        #expect(p.registre.echecsAutorises().isEmpty, "un refus emporte le droit")
        try p.registre.regler(id: p.id, alerteEchec: true)
        #expect(p.registre.enregistrement(p.id)?.alerteEchec == false, "pas de droit sur un plugin refusé")
        try p.approuver()
        try p.registre.regler(id: p.id, alerteEchec: true)
        try p.registre.oublier(id: p.id)
        #expect(p.registre.echecsAutorises().isEmpty)
    }

    @Test("D7 : le droit survit à un redémarrage ; un registre d'avant D7 (sans le champ) vaut « éteint »")
    func alerteEchecPersiste() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        try p.registre.regler(id: p.id, alerteEchec: true)
        let url = p.banc.racine.appendingPathComponent("registre/approbations.json")
        #expect(ApprobationsPlugins(url: url).echecsAutorises() == [p.id])
        // Un registre écrit avant D7 : le même fichier, le champ retiré.
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var plugins = try #require(json["plugins"] as? [String: [String: Any]])
        plugins[p.id]?["alerteEchec"] = nil
        json["plugins"] = plugins
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let ancien = ApprobationsPlugins(url: url)
        #expect(ancien.erreurLecture == nil, "un registre d'avant D7 reste lisible")
        #expect(ancien.enregistrement(p.id)?.decision == .approuve)
        #expect(ancien.enregistrement(p.id)?.alerteEchec == false)
        #expect(ancien.echecsAutorises().isEmpty)
    }

    @Test("un registre illisible ne vaut jamais approbation : mis de côté, tout redemande")
    func registreIllisible() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let url = banc.racine.appendingPathComponent("approbations.json")
        try Data("{ceci n'est pas le registre".utf8).write(to: url)
        let registre = ApprobationsPlugins(url: url)
        #expect(registre.erreurLecture != nil)
        #expect(registre.tous().isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("illisible").path))
        // Une version inconnue vaut illisible aussi.
        let v2 = banc.racine.appendingPathComponent("v2.json")
        try Data(#"{"version":2,"plugins":{}}"#.utf8).write(to: v2)
        #expect(ApprobationsPlugins(url: v2).erreurLecture != nil)
        // Témoin : un registre bien formé est lu.
        let bon = banc.racine.appendingPathComponent("bon.json")
        try Data(#"{"version":1,"plugins":{}}"#.utf8).write(to: bon)
        #expect(ApprobationsPlugins(url: bon).erreurLecture == nil)
    }
}

@Suite("Plugins : découverte")
struct DecouvertePluginsTests {

    private func ecrire(_ racine: URL, _ dossier: String, _ manifeste: String?) throws {
        let d = racine.appendingPathComponent(dossier, isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        if let manifeste { try Data(manifeste.utf8).write(to: d.appendingPathComponent("plugin.json")) }
    }

    private func manifeste(id: String) -> String {
        #"{"schema":1,"id":"\#(id)","nom":"X","version":"1.0.0","composant":"stat","formes":["small"],"transport":{"type":"http","url":"https://exemple.fr/"}}"#
    }

    @Test("un dossier par plugin, triés ; cachés, fichiers et dossier absent ignorés")
    func decouverte() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let racine = banc.racine.appendingPathComponent("plugins", isDirectory: true)
        #expect(DecouvertePlugins.decouvrir(dans: racine).isEmpty)   // dossier absent
        try ecrire(racine, "bravo", manifeste(id: "bravo"))
        try ecrire(racine, "alpha", manifeste(id: "alpha"))
        try ecrire(racine, ".cache", manifeste(id: "cache"))
        try Data().write(to: racine.appendingPathComponent("fichier.txt"))
        let ids = DecouvertePlugins.decouvrir(dans: racine).map(\.id)
        #expect(ids == ["alpha", "bravo"])
    }

    @Test("le dossier et l'identifiant du manifeste doivent être identiques")
    func dossierEtIdentifiant() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let racine = banc.racine.appendingPathComponent("plugins", isDirectory: true)
        try ecrire(racine, "alpha", manifeste(id: "autre"))
        let p = try #require(DecouvertePlugins.decouvrir(dans: racine).first)
        guard case .invalide(let phrase) = p.lecture else { Issue.record("attendu : invalide"); return }
        #expect(phrase.contains("alpha") && phrase.contains("autre"))
        try ecrire(racine, "bon", manifeste(id: "bon"))
        #expect(DecouvertePlugins.decouvrir(dans: racine).first { $0.id == "bon" }?.manifeste?.id == "bon")
    }

    @Test("sans plugin.json, ou avec un plugin.json trop gros : invalide, sans être lu en entier")
    func manifesteAbsentOuGros() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let racine = banc.racine.appendingPathComponent("plugins", isDirectory: true)
        try ecrire(racine, "vide", nil)
        try ecrire(racine, "gros", String(repeating: " ", count: ManifestePlugin.tailleMax + 1))
        let lus = DecouvertePlugins.decouvrir(dans: racine)
        for p in lus { guard case .invalide = p.lecture else { Issue.record("\(p.id) devait être invalide"); return } }
        #expect(lus.count == 2)
    }
}

// MARK: - Aides

extension Result where Failure == RefusLancement {
    var isSuccess: Bool { if case .success = self { true } else { false } }
    func isFailure(_ attendu: RefusLancement) -> Bool { if case .failure(let e) = self { e == attendu } else { false } }
}
