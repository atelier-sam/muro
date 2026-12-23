// LancementIdentifiableTests.swift
//
// Revue Codex du 09/11 (HIGH) : `["/usr/bin/python3", "script.py"]` n'empreintait que Python. Le script, qui est
// le vrai code et que le dossier du plugin laisse modifier, changeait sans qu'aucune approbation soit redemandée.
// Puis la revue indépendante du 12/11 de 5841944 : la liste de refus d'options était un jeu sans fin (cinq
// contournements reproduits), on est passé à une GRAMMAIRE FERMÉE. Ces tests tiennent ce qu'elle approuve (un exécutable
// du dossier + arguments libres, ou un interpréteur de la liste + son script du dossier, empreint) et le refus de tout
// le reste, avec sa raison. Les contournements du rapport, un par un, sont dans `GrammaireLancementTests`.

import Darwin
import Foundation
import Testing
@testable import MonitorEngine

/// Un plugin dont le « python3 » est un faux interpréteur du dossier : un LIEN nommé `python3` vers `/bin/sh`. Le
/// realpath (`/bin/sh`) est un interpréteur de la liste, le nom écrit est `python3` (le shim d'Xcode l'exige), et le faux
/// se lance pour de vrai, sans dépendre d'un Python installé : le « script.py » est du shell.
func installerPython(_ argvApres: [String], script: String? = "touch lance; printf '{\"x\":1}'") throws -> PluginInstalle {
    let p = try PluginInstalle(transport: ["type": "exec", "argv": ["{dossier}/py3/python3"] + argvApres])
    let bin = p.dossier.appendingPathComponent("py3", isDirectory: true)
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(atPath: bin.appendingPathComponent("python3").path, withDestinationPath: "/bin/sh")
    if let script { try (script + "\n").write(to: p.dossier.appendingPathComponent("script.py"), atomically: true, encoding: .utf8) }
    return p
}

/// Un exécutable natif (Mach-O) du dossier d'un banc : une copie des octets de `/usr/bin/true`, jamais lancée par ces tests
/// d'identification (un binaire de plate-forme copié est tué par AMFI).
@discardableResult
func natifDuDossier(_ nom: String, dans banc: BancPlugin) throws -> String {
    let destination = banc.racine.appendingPathComponent(nom)
    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: destination.path)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
    return destination.path
}

@Suite("Plugins : un lancement montre le code qu'il fait tourner", .serialized)
struct LancementIdentifiableTests {

    // MARK: Le script d'un interpréteur est empreint

    @Test("revue Codex HIGH : un script RELATIF est empreint, le modifier suspend le plugin et rien ne tourne")
    func scriptRelatifEmpreint() async throws {
        let p = try installerPython(["script.py"]); defer { p.nettoyer() }
        let script = p.dossier.path + "/script.py"
        let avant = try #require(p.registre.etat(de: p.decouvert).empreinte)
        // Avant le correctif : seul l'interpréteur était là, et le script pouvait changer en silence.
        #expect(avant.fichiers[script] != nil, "le script relatif n'est pas dans l'empreinte")
        #expect(avant.fichiers.count == 2)
        try p.registre.approuver(id: p.id, empreinte: avant, leEpoch: 1)

        // Témoin positif : le plugin approuvé tourne, et son script a bien écrit le témoin.
        let r = try await p.lancer()
        #expect(r.fin == .sortie(0))
        #expect(FileManager.default.fileExists(atPath: p.temoin.path))
        try FileManager.default.removeItem(at: p.temoin)

        // Le script change : suspendu pour CE fichier, et le script modifié ne tourne pas.
        try "touch lance; printf pirate\n".write(to: p.dossier.appendingPathComponent("script.py"), atomically: true, encoding: .utf8)
        guard case .failure(.etat(.suspendu(let c))) = p.registre.autoriser(p.decouvert, home: "/") else {
            Issue.record("un script relatif modifié a gardé l'approbation"); return
        }
        #expect(c == [.fichierModifie(script)])
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path), "le script modifié a tourné")
    }

    @Test("une approbation d'avant le correctif (interpréteur seul) ne vaut plus : le script est « ajouté »")
    func ancienneApprobationSansLeScript() throws {
        let p = try installerPython(["script.py"]); defer { p.nettoyer() }
        let complete = try #require(p.registre.etat(de: p.decouvert).empreinte)
        // La clé de l'interpréteur est son chemin RÉEL (`/bin/sh`, vers où mène `py3/python3`), plus le lien du dossier (N1bis).
        let interprete = "/bin/sh"
        let ancienne = EmpreintePlugin(manifeste: complete.manifeste, fichiers: [interprete: try #require(complete.fichiers[interprete])])
        try p.registre.approuver(id: p.id, empreinte: ancienne, leEpoch: 1)
        guard case .failure(.etat(.suspendu(let c))) = p.registre.autoriser(p.decouvert, home: "/") else {
            Issue.record("une approbation sans le script a gardé son droit"); return
        }
        #expect(c == [.fichierAjoute(p.dossier.path + "/script.py")])
    }

    @Test("script.py, ./script.py et {dossier}/script.py sont UNE empreinte, sous le chemin absolu")
    func memeCleQuelleQueSoitLaForme() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        try Data("x".utf8).write(to: banc.racine.appendingPathComponent("script.py"))
        let attendu = banc.racine.path + "/script.py"
        for arg in ["script.py", "./script.py", attendu, banc.racine.path + "/./script.py", "//" + String(attendu.dropFirst())] {
            let r = LancementIdentifiable.fichiers(argv: ["/usr/bin/python3", arg], dossier: banc.racine.path)
            #expect((try? r.get()) == ["/usr/bin/python3", attendu], "forme « \(arg) »")
        }
    }

    @Test("« .. » est résolu par le noyau : c'est le fichier qu'il ouvrira, pas celui que le texte suggère")
    func pointsPointsParLeNoyau() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let d = banc.racine.path
        try fm.createDirectory(at: banc.racine.appendingPathComponent("a/b", isDirectory: true), withIntermediateDirectories: true)
        try Data("celui du noyau".utf8).write(to: banc.racine.appendingPathComponent("a/x.py"))
        try Data("celui du texte".utf8).write(to: banc.racine.appendingPathComponent("x.py"))
        try fm.createSymbolicLink(atPath: d + "/lien", withDestinationPath: "a/b")
        // Par le texte, `lien/../x.py` serait `x.py` ; pour le noyau, `lien` est `a/b` et son parent est `a` : `a/x.py`.
        let r = try LancementIdentifiable.fichiers(argv: ["/usr/bin/python3", "lien/../x.py"], dossier: d).get()
        let reel = try #require(realpath(d + "/a/x.py", nil))
        defer { free(reel) }
        #expect(r == ["/usr/bin/python3", String(cString: reel)])
        // Un « .. » qui ne mène à rien d'existant n'identifie rien.
        guard case .failure(let e) = LancementIdentifiable.fichiers(argv: ["/usr/bin/python3", "../absent.py"], dossier: d) else {
            Issue.record("un script qui n'existe pas a été identifié"); return
        }
        #expect(e.phrase.contains("aucun script"))
    }

    @Test("un programme absent n'est pas jugé ici : l'empreinte dit « introuvable », et ses arguments ne sont pas lus")
    func programmeAbsent() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        try Data("x".utf8).write(to: banc.racine.appendingPathComponent("conf.json"))
        let d = banc.racine.path
        #expect((try? LancementIdentifiable.fichiers(argv: ["/opt/atelier/absent", "--config=conf.json", "conf.json"], dossier: d).get())
                == ["/opt/atelier/absent"])
    }

    // MARK: Les refus : une phrase chacun

    @Test("refus : interpréteur nu, script absent ou adresse, programme sans chemin absolu, argv vide ; chacun dit sa raison")
    func refus() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        try Data("x".utf8).write(to: banc.racine.appendingPathComponent("script.py"))
        try FileManager.default.createDirectory(at: banc.racine.appendingPathComponent("dir"), withIntermediateDirectories: false)
        let cas: [(argv: [String], extrait: String)] = [
            (["/usr/bin/python3"], "interpréteur"),
            (["/usr/bin/python3", "absent.py"], "aucun script"),
            (["/usr/bin/python3", "https://exemple.fr/x.py"], "aucun script"),
            (["/usr/bin/perl", "dir"], "aucun script"),
            (["/usr/bin/perl", "."], "aucun script"),
            (["/usr/bin/ruby", ""], "aucun script"),
            (["python3", "script.py"], "chemin absolu"),
            ([], "aucun programme"),
            (["/usr/bin/env", "python3", "script.py"], "env"),
            (["/usr/bin/env", "-i", "FOO=1", "/usr/bin/python3", "script.py"], "env"),
            (["/usr/bin/env", "-S", "/usr/bin/perl -MFoo script.py"], "env"),
            (["/usr/bin/env"], "env"),
        ]
        for (argv, extrait) in cas {
            switch LancementIdentifiable.fichiers(argv: argv, dossier: banc.racine.path) {
            case .success(let f): Issue.record("« \(argv.joined(separator: " ")) » aurait dû être refusé, il empreint \(f)")
            case .failure(let e):
                #expect(e.phrase.contains(extrait), "« \(argv.joined(separator: " ")) » : « \(e.phrase) » ne dit pas « \(extrait) »")
                guard case .codeNonIdentifiable = e else { Issue.record("mauvaise erreur : \(e)"); continue }
            }
        }
    }

    /// Toute option d'interpréteur avant le script, qu'elle charge du code, en exécute ou n'ait l'air de rien (un seul
    /// motif, la grammaire : la première chose après l'interpréteur est son script, ou une option de la liste blanche).
    private static let optionsAvantLeScript: [[String]] = [
        ["/usr/bin/perl", "-e", "print 1"], ["/usr/bin/perl", "-E", "say 1"], ["/usr/bin/perl", "-eprint"],
        ["/usr/bin/perl", "-MFoo", "script.py"], ["/usr/bin/perl", "-I.", "script.py"], ["/usr/bin/perl", "-I", "lib", "script.py"],
        ["/usr/bin/perl", "-lMFoo", "script.py"], ["/usr/bin/perl", "-x", "script.py"], ["/usr/bin/perl", "-lne", "print"],
        ["/usr/bin/python3", "-c", "print(1)"], ["/usr/bin/python3", "-m", "http.server"], ["/usr/bin/python3", "-Bm", "foo"],
        ["/usr/bin/python3", "-W", "ignore", "script.py"], ["/usr/bin/python3", "-Wignore", "script.py"],
        ["/usr/bin/python3", "-X", "dev", "script.py"], ["/usr/bin/python3", "--", "script.py"], ["/usr/bin/python3", "--version"],
        ["/usr/bin/ruby", "-e", "puts 1"], ["/usr/bin/ruby", "-rjson", "script.py"], ["/usr/bin/ruby", "-I", "lib", "script.py"],
        ["/usr/bin/ruby", "-eputs 1"],
    ]

    @Test("toute option d'interpréteur avant le script est refusée, collée, en grappe ou à valeur ; la liste blanche seule passe")
    func optionAvantLeScript() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        try Data("x".utf8).write(to: banc.racine.appendingPathComponent("script.py"))
        let d = banc.racine.path, s = d + "/script.py"
        for argv in Self.optionsAvantLeScript {
            switch LancementIdentifiable.fichiers(argv: argv, dossier: d) {
            case .success(let f): Issue.record("« \(argv.joined(separator: " ")) » aurait dû être refusé, il empreint \(f)")
            case .failure(let e): #expect(e.phrase.contains("option") || e.phrase.contains("aucun script"), "« \(e.phrase) »")
            }
        }
        // node : seulement si cette machine en a un au chemin de la liste fermée.
        for node in ["/usr/local/bin/node"] where FileManager.default.fileExists(atPath: node) {
            for options in [["-r", "x"], ["--require=x"], ["-e", "1"], ["--eval=1"], ["--import", "x"], ["--run", "x"]] {
                refuse(LancementIdentifiable.fichiers(argv: [node] + options + ["script.py"], dossier: d), "« node \(options[0]) »")
            }
            #expect((try? LancementIdentifiable.fichiers(argv: [node, "--no-warnings", "script.py"], dossier: d).get()) == [node, s])
        }
        // Témoins positifs : les options de la liste blanche (exactes, sans valeur), puis le script, puis ce qu'on veut.
        let sains: [(argv: [String], attendu: [String])] = [
            (["/usr/bin/python3", "-u", "-B", "script.py", "--mode", "rapide"], ["/usr/bin/python3", s]),
            (["/usr/bin/python3", "-I", "-E", "-s", "-S", "script.py"], ["/usr/bin/python3", s]),
            (["/usr/bin/python3", "script.py", "-m", "foo", "-c", "x", "--", "-W"], ["/usr/bin/python3", s]),
            (["/usr/bin/perl", "-w", "-T", "script.py"], ["/usr/bin/perl", s]),
            (["/usr/bin/ruby", "-w", "script.py", "-e", "x"], ["/usr/bin/ruby", s]),
        ]
        for (argv, attendu) in sains {
            #expect((try? LancementIdentifiable.fichiers(argv: argv, dossier: d).get()) == attendu, "« \(argv.joined(separator: " ")) »")
        }
    }

    private func refuse(_ r: Result<[String], ErreurEmpreinte>, _ contexte: String) {
        if case .success(let f) = r { Issue.record("\(contexte) aurait dû être refusé, il empreint \(f)") }
    }

    @Test("revue Codex HIGH 1 : la prémisse est réelle, perl charge bien un module nommé APRÈS -e (la raison du refus des options)")
    func perlChargeApresLeCode() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        // `Foo.pm` écrit un témoin quand il est chargé. Ce que Codex avait confirmé à la main : sans ce test, le
        // refus ci-dessus pourrait protéger d'un danger imaginaire.
        try Data("package Foo; open(my $f, '>', 'foo-charge'); close($f); 1;".utf8)
            .write(to: banc.racine.appendingPathComponent("Foo.pm"))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", "print qq(ok)", "-I.", "-MFoo"]
        p.currentDirectoryURL = banc.racine
        p.standardOutput = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        #expect(FileManager.default.fileExists(atPath: banc.racine.appendingPathComponent("foo-charge").path),
                "perl n'a pas chargé Foo.pm : le contournement n'existe pas sur cette machine")
    }

    @Test("revue Codex HIGH 1 : la famille se lit sur la CIBLE du lien (realpath), jamais sur le nom écrit dans le manifeste")
    func familleParLaCible() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        try Data("x".utf8).write(to: banc.racine.appendingPathComponent("script.py"))
        // `runner/python3` → `chaine/python3` → l'interpréteur réel : deux liens (le nom reste `python3`, que le shim exige).
        let d = banc.racine.path
        for (dossier, vrai) in [("python", "/usr/bin/python3"), ("perl", "/usr/bin/perl")] {
            let nom = (vrai as NSString).lastPathComponent
            try fm.createDirectory(atPath: "\(d)/chaine-\(dossier)", withIntermediateDirectories: true)
            try fm.createDirectory(atPath: "\(d)/runner-\(dossier)", withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: "\(d)/chaine-\(dossier)/\(nom)", withDestinationPath: vrai)
            try fm.createSymbolicLink(atPath: "\(d)/runner-\(dossier)/\(nom)", withDestinationPath: "\(d)/chaine-\(dossier)/\(nom)")
        }
        let python = "\(d)/runner-python/python3", perl = "\(d)/runner-perl/perl"
        // Le contournement de Codex : `["{dossier}/runner", "-m", "foo"]`. Avant, « runner » n'était d'aucune famille.
        let refus: [[String]] = [
            [python, "-m", "foo"], [python, "-c", "print(1)"], [perl, "-e", "print 1", "-MFoo"],
            [python],                  // un interpréteur nu, sous un autre nom
            [python, "absent.py"],
        ]
        for argv in refus {
            switch LancementIdentifiable.fichiers(argv: argv, dossier: d) {
            case .success(let f): Issue.record("« \(argv.joined(separator: " ")) » aurait dû être refusé, il empreint \(f)")
            case .failure(let e): guard case .codeNonIdentifiable = e else { Issue.record("mauvaise erreur : \(e)"); continue }
            }
        }
        // Témoin positif : le même lien, avec son script, est approuvable. La clé de l'interpréteur est son chemin RÉEL (deux liens
        // plus loin), c'est lui qu'on lancera : jamais le lien du dossier (N1bis).
        #expect((try? LancementIdentifiable.fichiers(argv: [python, "script.py"], dossier: d).get()) == ["/usr/bin/python3", "\(d)/script.py"])
        #expect((try? LancementIdentifiable.fichiers(argv: [perl, "script.py"], dossier: d).get()) == ["/usr/bin/perl", "\(d)/script.py"])
    }

    // MARK: Un programme qu'on ne sait pas classer n'est pas approuvable

    @Test("revue Codex HIGH 1 : ni exécutable natif ni script à shebang dans le dossier : refusé, avec sa raison")
    func programmeInclassable() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let d = banc.racine.path
        // Un fichier exécutable en texte brut sans `#!`, et un fichier vide : le noyau ne sait pas les lancer, et
        // rien ne dit quel code y tournerait.
        try Data("echo bonjour\n".utf8).write(to: banc.racine.appendingPathComponent("outil"))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: "\(d)/outil")
        fm.createFile(atPath: "\(d)/vide", contents: Data())
        try Data("\u{7F}ELF....".utf8).write(to: banc.racine.appendingPathComponent("elf"))
        for programme in ["\(d)/outil", "\(d)/vide", "\(d)/elf"] {
            switch LancementIdentifiable.fichiers(argv: [programme, "--json"], dossier: d) {
            case .success(let f): Issue.record("« \(programme) » aurait dû être refusé, il empreint \(f)")
            case .failure(let e):
                guard case .codeNonIdentifiable = e else { Issue.record("mauvaise erreur : \(e)"); continue }
                #expect(e.phrase.contains("ni un exécutable natif ni un script"), "« \(e.phrase) »")
            }
        }
        // Témoins positifs : un binaire natif (Mach-O) et un script à shebang DU DOSSIER ; un programme absent (l'empreinte
        // dira « introuvable » : ce n'est pas à cette règle de le dire) ; un dossier (l'empreinte dira « pas un fichier »).
        let script = try banc.script("run.sh", "echo bonjour")
        let natif = try natifDuDossier("bin/outil", dans: banc)
        #expect((try? LancementIdentifiable.fichiers(argv: [natif, "--json"], dossier: d).get()) == [natif])
        #expect((try? LancementIdentifiable.fichiers(argv: [script], dossier: d).get()) == [script, "/bin/sh"])
        #expect((try? LancementIdentifiable.fichiers(argv: ["/opt/atelier/absent", "--json"], dossier: d).get()) == ["/opt/atelier/absent"])
        #expect((try? LancementIdentifiable.fichiers(argv: ["\(d)/bin"], dossier: d).get()) == ["\(d)/bin"])
    }

    @Test("revue Codex HIGH 1 : à l'approbation, un programme inclassable est « non approuvé », sans empreinte proposée")
    func programmeInclassableNonApprouvable() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        // Le script `run.sh` perd son `#!` : plus rien ne dit comment le lancer.
        try Data("touch lance\n".utf8).write(to: p.dossier.appendingPathComponent("run.sh"))
        let e = p.registre.etat(de: p.decouvert)
        #expect(e.etat == .nonApprouve)
        #expect(e.empreinte == nil)
        guard case .codeNonIdentifiable(let phrase) = e.probleme else { Issue.record("attendu : codeNonIdentifiable, \(String(describing: e.probleme))"); return }
        #expect(phrase.contains("ni un exécutable natif ni un script"))
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path))
    }

    @Test("accepté : un exécutable du dossier, un script à shebang du dossier, un interpréteur de la liste et son script")
    func acceptes() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        try Data("x".utf8).write(to: banc.racine.appendingPathComponent("script.py"))
        let d = banc.racine.path, s = d + "/script.py"
        let natif = try natifDuDossier("bin/stat-rust", dans: banc)
        let sh = try banc.script("run.sh", "echo bonjour")
        let cas: [(argv: [String], attendu: [String])] = [
            (["/usr/bin/python3", "script.py"], ["/usr/bin/python3", s]),
            (["/usr/bin/python3", "-B", "-u", "script.py", "--x"], ["/usr/bin/python3", s]),
            (["/usr/bin/python3", "script.py", "--", "script.py"], ["/usr/bin/python3", s]),
            (["/usr/bin/perl", "script.py"], ["/usr/bin/perl", s]),
            (["/usr/bin/ruby", "script.py", "-rjson"], ["/usr/bin/ruby", s]),
            ([natif, "--json"], [natif]),
            ([natif, "script.py", "--config=script.py"], [natif]),
            ([sh, "script.py"], [sh, "/bin/sh"]),
        ]
        for (argv, attendu) in cas {
            #expect((try? LancementIdentifiable.fichiers(argv: argv, dossier: d).get()) == attendu, "« \(argv.joined(separator: " ")) »")
        }
    }

    // MARK: À l'approbation

    @Test("à l'approbation : un interpréteur nu n'est pas approuvable, l'état est « non approuvé » avec la raison")
    func interpreteNuNonApprouvable() throws {
        let p = try installerPython([], script: nil); defer { p.nettoyer() }
        let e = p.registre.etat(de: p.decouvert)
        #expect(e.etat == .nonApprouve)
        #expect(e.empreinte == nil, "une empreinte est proposée pour un code qu'on ne voit pas")
        guard case .codeNonIdentifiable(let phrase) = e.probleme else { Issue.record("attendu : codeNonIdentifiable, \(String(describing: e.probleme))"); return }
        #expect(phrase.contains("interpréteur"))
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.empreinte(try #require(e.probleme))))
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path))
    }

    @Test("approuvé, puis le script disparaît : suspendu avec la raison, jamais lancé")
    func scriptDisparuApresApprobation() throws {
        let p = try installerPython(["script.py"]); defer { p.nettoyer() }
        try p.approuver()
        try FileManager.default.removeItem(at: p.dossier.appendingPathComponent("script.py"))
        guard case .failure(.etat(.suspendu(let c))) = p.registre.autoriser(p.decouvert, home: "/") else {
            Issue.record("un script disparu a gardé l'approbation"); return
        }
        guard case .incalculable(let phrase)? = c.first else { Issue.record("attendu : incalculable, \(c)"); return }
        #expect(phrase.contains("aucun script"))
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path))
    }

    @Test("un argument libre vit dans le manifeste : le changer suspend le plugin, le laisser tel quel le garde approuvé")
    func argumentLibreCouvertParLeManifeste() throws {
        let p = try installerPython(["script.py", "un"]); defer { p.nettoyer() }
        try p.approuver()
        #expect(p.registre.autoriser(p.decouvert, home: "/").isSuccess)
        // Le même manifeste, une lettre de plus dans l'argument.
        let url = p.dossier.appendingPathComponent("plugin.json")
        let texte = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\"un\"", with: "\"deux\"")
        try texte.write(to: url, atomically: true, encoding: .utf8)
        guard case .failure(.etat(.suspendu(let c))) = p.registre.autoriser(p.redecouvert(), home: "/") else {
            Issue.record("un argument modifié a gardé l'approbation"); return
        }
        #expect(c == [.manifeste])
    }
}
