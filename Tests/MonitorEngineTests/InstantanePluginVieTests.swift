// InstantanePluginVieTests.swift
//
// L'instantané privé des lancements (`InstantanePlugin.swift`) : ce qu'il copie et ce qu'il épingle, la disposition
// de la copie, sa fin de vie (jamais de fichier d'origine touché, rien qui traîne) et le balayage des restes d'un
// Dashboard mort. Les tests de CONTOURNEMENT (le pirate qui remplace un fichier) sont dans `InstantanePluginTests`.

import Foundation
import Testing
@testable import MonitorEngine

private func mode(_ chemin: String) -> Int {
    var s = stat()
    return lstat(chemin, &s) == 0 ? Int(s.st_mode & 0o7777) : -1
}

private func estLien(_ chemin: String) -> Bool {
    var s = stat()
    return lstat(chemin, &s) == 0 && (s.st_mode & S_IFMT) == S_IFLNK
}

@Suite("Plugins : l'instantané privé d'un lancement", .serialized)
struct InstantanePluginVieTests {

    // MARK: Identification : où argv nomme chaque fichier

    @Test("identifier : un interpréteur de la liste et son script disent leur position ; ce qui suit le script reste libre")
    func identification() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        try Data("x".utf8).write(to: banc.racine.appendingPathComponent("script.py"))
        try Data("{}".utf8).write(to: banc.racine.appendingPathComponent("conf.json"))
        let f = try LancementIdentifiable.identifier(argv: ["/usr/bin/python3", "script.py", "--cfg=conf.json", "conf.json", "--out=absent"], dossier: d).get()
        // Le fichier de configuration nommé APRÈS le script n'est qu'un mot : ni empreint ni réécrit (constat 6).
        #expect(f.map(\.chemin) == ["/usr/bin/python3", d + "/script.py"])
        #expect(f[0].role == .interpreteur)
        #expect(f[0].emplacements == [.init(index: 0, programme: true)])
        #expect(f[1].role == .fichier)
        #expect(f[1].emplacements == [.init(index: 1, programme: false)])
        // Une option de la liste blanche avant le script : le script est à l'index 3, la position suit le texte.
        let g = try LancementIdentifiable.identifier(argv: ["/usr/bin/python3", "-u", "-B", "script.py"], dossier: d).get()
        #expect(g[1].emplacements == [.init(index: 3, programme: false)])
    }

    @Test("identifier : un exécutable natif du dossier est un fichier (copiable) ; ses arguments, même du nom d'un fichier, ne sont rien")
    func identificationNatifEtArguments() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        try Data("x".utf8).write(to: banc.racine.appendingPathComponent("a.txt"))
        let natif = try natifDuDossier("bin/outil", dans: banc)
        let f = try LancementIdentifiable.identifier(argv: [natif, "a.txt", "./a.txt"], dossier: d).get()
        #expect(f.map(\.chemin) == [natif])
        #expect(f[0].role == .fichier)
        #expect(f[0].emplacements == [.init(index: 0, programme: true)])
    }

    @Test("identifier : le script du dossier est un fichier, son interpréteur de shebang un interpréteur SANS position dans argv")
    func identificationShebang() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let script = try banc.script("run.sh", "echo bonjour")
        let f = try LancementIdentifiable.identifier(argv: [script, "disk"], dossier: banc.racine.path).get()
        #expect(f.map(\.chemin) == [script, "/bin/sh"])
        #expect(f[0].role == .fichier)
        #expect(f[0].emplacements == [.init(index: 0, programme: true)])
        #expect(f[1].role == .interpreteur)
        #expect(f[1].emplacements.isEmpty, "l'interpréteur d'un shebang n'est pas dans argv")
    }

    @Test("`fichiers` reste la vue des chemins : même liste que `identifier`")
    func fichiersEstLaVueDesChemins() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        try Data("x".utf8).write(to: banc.racine.appendingPathComponent("script.py"))
        let argv = ["/usr/bin/python3", "script.py", "./script.py"]
        #expect(try LancementIdentifiable.fichiers(argv: argv, dossier: banc.racine.path).get()
                == (try LancementIdentifiable.identifier(argv: argv, dossier: banc.racine.path).get().map(\.chemin)))
    }

    // MARK: Copier ou épingler

    @Test("un fichier du système n'est pas modifiable par la personne (épinglé), un fichier du banc l'est (copié)")
    func modifiable() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        #expect(!InstantanesPlugins.modifiableParLUtilisateur("/bin/echo"))
        #expect(!InstantanesPlugins.modifiableParLUtilisateur("/usr/bin/true"))
        #expect(!InstantanesPlugins.modifiableParLUtilisateur("/etc/hosts"))
        let url = banc.racine.appendingPathComponent("x")
        try Data("x".utf8).write(to: url)
        #expect(InstantanesPlugins.modifiableParLUtilisateur(url.path))
        // Un fichier en lecture seule dans un dossier modifiable se remplace par un `mv` : il est modifiable.
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path)
        #expect(InstantanesPlugins.modifiableParLUtilisateur(url.path))
        #expect(InstantanesPlugins.modifiableParLUtilisateur(banc.racine.path + "/absent"), "un chemin absent n'est pas un système : la lecture dira « introuvable »")
    }

    @Test("une copie est en lecture seule dans un dossier 0700 : 0500 pour le programme, 0400 pour le script d'un interpréteur")
    func droitsDeLaCopie() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        defer { a.nettoyer() }
        let programme = a.parametres.argv[0]
        #expect(mode(programme) == 0o500, "le programme copié")
        #expect(mode((programme as NSString).deletingLastPathComponent) == 0o700, "le dossier privé du lancement")
        #expect(mode(p.racineInstantanes.path) == 0o700, "la racine des instantanés")
        #expect(a.parametres.argv[0] != p.dossier.path + "/run.sh", "argv[0] désigne encore l'original")
        #expect((programme as NSString).lastPathComponent == "run.sh", "le nom est gardé")

        // Le script d'un interpréteur n'est pas le programme que le noyau lance : sans bit d'exécution.
        let q = try installerPython(["script.py"]); defer { q.nettoyer() }
        try q.approuver()
        let b = try q.registre.autoriser(q.decouvert, home: q.banc.racine.path).get()
        defer { b.nettoyer() }
        #expect(mode(b.parametres.argv[1]) == 0o400, "le script copié")
        // L'interpréteur n'est jamais copié, et lancé par son chemin RÉEL (`/bin/sh`, où mène le lien `py3/python3`), pas par le lien (N1bis).
        #expect(b.parametres.argv[0] == "/bin/sh", "l'interpréteur a été copié ou garde le lien : \(b.parametres.argv)")
    }

    @Test("le fichier d'un interpréteur du système n'est jamais copié, et son script reste dans le dossier du plugin")
    func interpreteurSystemeJamaisCopie() throws {
        let p = try PluginInstalle(transport: ["type": "exec", "argv": ["/usr/bin/perl", "script.pl"]]); defer { p.nettoyer() }
        try Data("print 1;".utf8).write(to: p.dossier.appendingPathComponent("script.pl"))
        try p.approuver()
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        defer { a.nettoyer() }
        #expect(a.parametres.argv[0] == "/usr/bin/perl")
        let copie = a.parametres.argv[1]
        #expect(copie.hasPrefix(p.racineInstantanes.path) && copie.hasSuffix("/script.pl"))
        #expect(a.parametres.epingles.contains { $0.chemin == "/usr/bin/perl" })
    }

    @Test("revue du 12/11, constat 7 : la copie d'un fichier d'AILLEURS que le dossier du plugin est refusée, avec sa raison, sans rien laisser")
    func fichierHorsDuDossierRefuse() throws {
        let autre = try BancPlugin(); defer { autre.nettoyer() }
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let donnees = autre.racine.appendingPathComponent("donnees.json")
        try Data(#"{"a":1}"#.utf8).write(to: donnees)
        let racine = banc.racine.appendingPathComponent("instantanes")
        // La grammaire le refuse déjà (`LancementIdentifiable`) ; l'instantané le refuse AUSSI : un oubli de l'une ne fait
        // jamais sortir une copie du dossier du plugin (l'ancien `.hors-dossier/<n>/` n'existe plus).
        let id = [FichierEnJeu(chemin: donnees.path, role: .fichier, emplacements: [.init(index: 0, programme: true)])]
        do {
            _ = try InstantanesPlugins.preparer(identification: id, argv: [donnees.path], dossier: banc.racine.path, racine: racine)
            Issue.record("un fichier d'ailleurs a été copié")
        } catch {
            guard case .illisible(let chemin, let raison) = error else { Issue.record("refus d'une autre nature : \(error)"); return }
            #expect(chemin == donnees.path)
            #expect(raison.contains("n'est pas dans le dossier du plugin"), "la raison ne le dit pas : \(raison)")
        }
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: racine.path)) ?? []).isEmpty, "un refus a laissé un dossier privé")
    }

    @Test("relatifAuDossier : par le texte, par le realpath du dossier contenant, et jamais un chemin qui sort ou remonte")
    func relatifAuDossier() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let d = banc.racine.path
        try fm.createDirectory(atPath: d + "/sous", withIntermediateDirectories: true)
        try Data("x".utf8).write(to: URL(fileURLWithPath: d + "/sous/a.py"))
        #expect(InstantanesPlugins.relatifAuDossier(d + "/sous/a.py", dossier: d) == "sous/a.py")
        // Le même fichier, écrit par le realpath du dossier (`/private/var` pour `/var`) : le nom écrit est gardé.
        let reel = try #require(realpath(d, nil)); defer { free(reel) }
        #expect(InstantanesPlugins.relatifAuDossier(String(cString: reel) + "/sous/a.py", dossier: d) == "sous/a.py")
        #expect(InstantanesPlugins.relatifAuDossier("/etc/hosts", dossier: d) == nil)
        #expect(InstantanesPlugins.relatifAuDossier(d + "/../a.py", dossier: d) == nil)
        #expect(InstantanesPlugins.relatifAuDossier(d, dossier: d) == nil)
        // Un voisin dont le nom commence comme le dossier n'est pas dedans (`plugin` / `plugin-autre`).
        #expect(InstantanesPlugins.relatifAuDossier(d + "-autre/a.py", dossier: d) == nil)
    }

    // MARK: Disposition : les voisins

    @Test("un script d'un sous-dossier garde son chemin relatif, et les voisins de CHAQUE dossier de la chaîne sont reflétés")
    func voisinsDUnSousDossier() throws {
        let p = try installerPython(["src/main.py"], script: nil); defer { p.nettoyer() }
        let src = p.dossier.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try "touch lance; cat \"$(dirname \"$0\")/aide.txt\"; cat \"$(dirname \"$0\")/../racine.txt\"\n"
            .write(to: src.appendingPathComponent("main.py"), atomically: true, encoding: .utf8)
        try Data("aide;".utf8).write(to: src.appendingPathComponent("aide.txt"))
        try Data("racine".utf8).write(to: p.dossier.appendingPathComponent("racine.txt"))
        try p.approuver()
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        defer { a.nettoyer() }
        let copie = a.parametres.argv[1]
        #expect(copie.hasSuffix("/src/main.py"), "le chemin relatif n'est pas gardé : \(copie)")
        let dossierCopie = (copie as NSString).deletingLastPathComponent
        #expect(estLien(dossierCopie + "/aide.txt"), "le voisin de src/ n'est pas reflété")
        #expect(estLien(((dossierCopie as NSString).deletingLastPathComponent) + "/racine.txt"), "le voisin de la racine n'est pas reflété")
        let r = ProcessusPlugin.lancer(a.parametres)
        #expect(r.fin == .sortie(0))
        #expect(String(decoding: r.stdout, as: UTF8.self) == "aide;racine")
    }

    // MARK: Fin de vie

    @Test("une copie existe pendant le lancement ; nettoyer() la retire, deux fois sans danger, et le voisin d'origine reste")
    func nettoyageNeSuitPasLesLiens() throws {
        let p = try PluginInstalle(script: #"touch lance; cat "$(dirname "$0")/donnees.txt""#); defer { p.nettoyer() }
        let voisin = p.dossier.appendingPathComponent("donnees.txt")
        try Data("voisin".utf8).write(to: voisin)
        let dossierVoisin = p.dossier.appendingPathComponent("lib", isDirectory: true)
        try FileManager.default.createDirectory(at: dossierVoisin, withIntermediateDirectories: true)
        try Data("dedans".utf8).write(to: dossierVoisin.appendingPathComponent("x.txt"))
        try p.approuver()
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        #expect(p.instantanesPresents.count == 1, "pas d'instantané pendant le lancement : \(p.instantanesPresents)")
        let prive = (a.parametres.argv[0] as NSString).deletingLastPathComponent
        #expect(estLien(prive + "/lib"), "le dossier voisin est reflété par UN lien")
        a.nettoyer()
        #expect(p.instantanesPresents.isEmpty, "l'instantané n'a pas été retiré : \(p.instantanesPresents)")
        a.nettoyer()   // sans danger
        #expect(FileManager.default.fileExists(atPath: voisin.path), "le nettoyage a suivi un lien et détruit l'original")
        #expect(FileManager.default.fileExists(atPath: dossierVoisin.appendingPathComponent("x.txt").path), "le nettoyage a vidé le dossier voisin")
        #expect(FileManager.default.fileExists(atPath: p.dossier.appendingPathComponent("run.sh").path))
    }

    @Test("le deinit est le filet : une autorisation abandonnée ne laisse pas d'instantané")
    func deinitNettoie() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        do {
            let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
            _ = a.parametres
            #expect(p.instantanesPresents.count == 1)
        }
        #expect(p.instantanesPresents.isEmpty, "l'autorisation abandonnée a laissé un instantané")
    }

    @Test("ExecuteurPlugin nettoie à la fin du lancement : rien ne traîne, réussi ou non")
    func executeurNettoie() async throws {
        let p = try PluginInstalle(script: "exit 3"); defer { p.nettoyer() }
        try p.approuver()
        let r = try await p.lancer()
        #expect(r.fin == .sortie(3))
        #expect(p.instantanesPresents.isEmpty, "le lancement fini a laissé un instantané : \(p.instantanesPresents)")
    }

    @Test("un plugin refusé (jamais approuvé, désactivé) ne copie rien : aucun dossier n'est créé")
    func refuseNeCopieRien() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.etat(.nonApprouve)))
        try p.approuver()
        try p.registre.regler(id: p.id, actif: false)
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.etat(.desactive)))
        #expect(!FileManager.default.fileExists(atPath: p.racineInstantanes.path), "un plugin refusé a laissé une copie")
    }

    @Test("préparer échoue sur un fichier absent : la phrase le dit et rien ne reste sur le disque")
    func preparerAbandonneProprement() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let racine = banc.racine.appendingPathComponent("instantanes")
        let present = banc.racine.appendingPathComponent("present.sh")
        try Data("#!/bin/sh\n".utf8).write(to: present)
        let id = [FichierEnJeu(chemin: present.path, role: .fichier, emplacements: [.init(index: 0, programme: true)]),
                  FichierEnJeu(chemin: banc.racine.path + "/absent.txt", role: .fichier, emplacements: [.init(index: 1, programme: false)])]
        #expect(throws: ErreurEmpreinte.introuvable(banc.racine.path + "/absent.txt")) {
            _ = try InstantanesPlugins.preparer(identification: id, argv: [present.path, "absent.txt"], dossier: banc.racine.path, racine: racine)
        }
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: racine.path)) ?? []).isEmpty, "un échec a laissé un dossier privé")
    }

    @Test("une racine des instantanés qui est un LIEN n'est pas un abri : le lancement est suspendu pour cette raison")
    func racinePasSure() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        // Un dossier ailleurs, et la racine qui n'est qu'un lien vers lui (posé par quelqu'un d'autre ou par un plugin).
        let ailleurs = p.banc.racine.appendingPathComponent("ailleurs", isDirectory: true)
        try FileManager.default.createDirectory(at: ailleurs, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: p.racineInstantanes.path, withDestinationPath: ailleurs.path)
        guard case .failure(.etat(.suspendu(let c))) = p.registre.autoriser(p.decouvert, home: "/") else {
            Issue.record("une racine qui est un lien a servi d'abri"); return
        }
        guard case .incalculable(let phrase)? = c.first else { Issue.record("mauvaise raison : \(c)"); return }
        #expect(phrase.contains("pas sûr"), "la phrase ne dit pas pourquoi : \(phrase)")
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path))
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: ailleurs.path)) ?? []).isEmpty, "une copie a été posée derrière le lien")
    }

    @Test("une racine à nous mais ouverte aux autres est refermée (0700), et le plugin part")
    func racineOuverteRefermee() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        try FileManager.default.createDirectory(at: p.racineInstantanes, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: p.racineInstantanes.path)
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        defer { a.nettoyer() }
        #expect(mode(p.racineInstantanes.path) == 0o700)
    }

    // MARK: Balayage

    @Test("balayer retire les dossiers d'un processus mort, jamais celui d'un processus vivant ni un nom étranger")
    func balayage() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let racine = banc.racine.appendingPathComponent("instantanes", isDirectory: true)
        let fm = FileManager.default
        // La racine, comme `creerDossierPrive` la laisse : à nous, fermée aux autres (0700). `balayer` ne touche rien d'autre.
        try fm.createDirectory(at: racine, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let mort = racine.appendingPathComponent("4000000-\(UUID().uuidString)")      // au-delà du plus grand numéro de processus
        let vivant = racine.appendingPathComponent("\(getpid())-\(UUID().uuidString)")
        let etranger = racine.appendingPathComponent("notes-personnelles")
        for d in [mort, vivant, etranger] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: d.appendingPathComponent("f"))
        }
        // Un dossier de processus mort qui contient un lien : le lien est retiré, sa cible reste.
        let cible = banc.racine.appendingPathComponent("original.txt")
        try Data("a garder".utf8).write(to: cible)
        try fm.createSymbolicLink(atPath: mort.appendingPathComponent("lien").path, withDestinationPath: cible.path)

        _ = ApprobationsPlugins(url: banc.racine.appendingPathComponent("registre/approbations.json"), racineInstantanes: racine)

        #expect(!fm.fileExists(atPath: mort.path), "le reste d'un Dashboard mort est resté")
        #expect(fm.fileExists(atPath: vivant.path), "le dossier d'un processus vivant a été balayé")
        #expect(fm.fileExists(atPath: etranger.path), "un nom étranger a été balayé")
        #expect(fm.fileExists(atPath: cible.path), "le balayage a suivi un lien")
    }

    @Test("revue du 12/11, constat 11 : balayer ne supprime rien dans une racine ou une entrée qui n'est pas à nous (couture `uid:`)")
    func balayerRefuseCeQuiNEstPasANous() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let racine = banc.racine.appendingPathComponent("instantanes", isDirectory: true)
        try fm.createDirectory(at: racine, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let mort = racine.appendingPathComponent("4000000-\(UUID().uuidString)")
        try fm.createDirectory(at: mort, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: mort.appendingPathComponent("f"))

        // Un autre propriétaire ne se fabrique pas sans être root : la couture dit « je suis quelqu'un d'autre », la racine
        // (et l'entrée) sont alors celles d'un étranger, et rien n'y est supprimé.
        InstantanesPlugins.balayer(racine: racine, uid: getuid() &+ 1)
        #expect(fm.fileExists(atPath: mort.path), "une racine d'un autre propriétaire a été balayée")

        // Témoin positif : avec le bon uid, le même dossier est balayé (le test ne prouve pas autre chose qu'un refus de propriétaire).
        InstantanesPlugins.balayer(racine: racine)
        #expect(!fm.fileExists(atPath: mort.path), "avec le bon propriétaire, le reste d'un Dashboard mort n'a pas été retiré")
    }

    // `balayer` joue deux contrôles de suite (la racine, puis chaque entrée) : un autre propriétaire dans une racine à nous
    // ne se fabrique pas sans être root, et le contrôle de l'entrée masquerait celui de la racine. Chaque condition est donc
    // jugée SEULE, par sa fonction, avec la couture `uid:`.
    @Test("revue du 12/11, constat 11 : racineSure juge un dossier réel, à nous, fermé aux autres, CHACUNE de ces conditions seule")
    func racineSureConditionParCondition() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let moi = getuid()
        func dossier(_ nom: String, mode: Int) throws -> String {
            let u = banc.racine.appendingPathComponent(nom, isDirectory: true)
            try fm.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: mode])
            return u.path
        }
        let sure = try dossier("sure", mode: 0o700)
        #expect(InstantanesPlugins.racineSure(sure, uid: moi), "une racine réelle, à nous, 0700, n'est pas jugée sûre")
        // Un autre propriétaire (le seul changement : la couture).
        #expect(!InstantanesPlugins.racineSure(sure, uid: moi &+ 1), "la racine d'un autre propriétaire est jugée sûre")
        // Ouverte aux autres, par le groupe, par le monde, ou par les deux : chacune refuse (le masque est 0o077 entier).
        for (nom, mode) in [("ouverte", 0o755), ("groupe", 0o750), ("monde", 0o705), ("lecture-groupe", 0o740)] {
            #expect(!InstantanesPlugins.racineSure(try dossier(nom, mode: mode), uid: moi), "une racine \(String(mode, radix: 8)) est jugée sûre")
        }
        // Un fichier ordinaire 0600 à nous : tout est bon SAUF qu'il n'est pas un dossier.
        let fichier = banc.racine.appendingPathComponent("fichier")
        try Data("x".utf8).write(to: fichier)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fichier.path)
        #expect(!InstantanesPlugins.racineSure(fichier.path, uid: moi), "un fichier ordinaire est jugé sûr comme racine")
        // Un LIEN à nous, d'un mode qui passerait le masque (`lchmod`) : jamais suivi, jamais une racine.
        let lien = banc.racine.appendingPathComponent("lien").path
        try fm.createSymbolicLink(atPath: lien, withDestinationPath: sure)
        #expect(lchmod(lien, 0o700) == 0)
        #expect(!InstantanesPlugins.racineSure(lien, uid: moi), "un lien vers un dossier sûr est jugé sûr : removeItem irait dans sa cible")
        #expect(!InstantanesPlugins.racineSure(banc.racine.appendingPathComponent("absent").path, uid: moi), "un chemin absent est jugé sûr")
    }

    @Test("revue du 12/11, constat 11 : entreeRetirable juge un dossier réel à nous, jamais un lien, un fichier ni l'entrée d'un autre")
    func entreeRetirableConditionParCondition() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let moi = getuid()
        let entree = banc.racine.appendingPathComponent("entree", isDirectory: true)
        try fm.createDirectory(at: entree, withIntermediateDirectories: true)
        #expect(InstantanesPlugins.entreeRetirable(entree.path, uid: moi), "un dossier réel à nous n'est pas retirable")
        #expect(!InstantanesPlugins.entreeRetirable(entree.path, uid: moi &+ 1), "l'entrée d'un autre propriétaire est retirable")
        // Un lien à nous (lstat : jamais suivi) : il a bien notre propriétaire, et n'est pas un dossier.
        let lien = banc.racine.appendingPathComponent("lien-entree").path
        try fm.createSymbolicLink(atPath: lien, withDestinationPath: entree.path)
        #expect(!InstantanesPlugins.entreeRetirable(lien, uid: moi), "un lien est retirable comme un dossier (removeItem ne le suit pas, mais ce n'est pas un instantané)")
        // Un fichier à nous : pas un dossier.
        let fichier = banc.racine.appendingPathComponent("fichier-entree")
        try Data("x".utf8).write(to: fichier)
        #expect(!InstantanesPlugins.entreeRetirable(fichier.path, uid: moi), "un fichier ordinaire est retirable")
        #expect(!InstantanesPlugins.entreeRetirable(banc.racine.appendingPathComponent("absent").path, uid: moi), "un chemin absent est retirable")
    }

    // MARK: La lecture

    @Test("lire(copieVers:) écrit les octets mêmes qui sont hachés, sur plusieurs blocs")
    func lireCopieLesOctetsHaches() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let source = banc.racine.appendingPathComponent("gros.bin"), copie = banc.racine.appendingPathComponent("copie.bin")
        let octets = Data((0..<2_500_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        try octets.write(to: source)
        let fd = open(copie.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        #expect(fd >= 0)
        defer { close(fd) }
        let l = try EmpreintesPlugin.lire(fichier: source.path, copieVers: fd)
        #expect(l.sha256 == EmpreintesPlugin.sha256(octets))
        #expect(try Data(contentsOf: copie) == octets)
    }

    @Test("l'épingle voit un fichier remplacé, réécrit ou disparu, et laisse passer le fichier inchangé")
    func epingle() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let url = banc.racine.appendingPathComponent("f.sh")
        try Data("un".utf8).write(to: url)
        let l = try EmpreintesPlugin.lire(fichier: url.path)
        let e = EpinglePlugin(chemin: url.path, identite: l.identite)
        #expect(e.ecart() == nil)
        try Data("deux".utf8).write(to: url)                      // réécrit sur place
        #expect(e.ecart()?.contains("f.sh") == true)
        let l2 = try EmpreintesPlugin.lire(fichier: url.path)
        let e2 = EpinglePlugin(chemin: url.path, identite: l2.identite)
        #expect(e2.ecart() == nil)
        try FileManager.default.removeItem(at: url)
        #expect(e2.ecart()?.contains("disparu") == true)
    }

    @Test("l'épingle voit une réécriture de MÊME taille dont la date de modification a été remise : le ctime ne se règle pas")
    func epingleVoitLeCtime() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let url = banc.racine.appendingPathComponent("f.sh")
        try Data("un".utf8).write(to: url)
        var avant = stat()
        let rcAvant = stat(url.path, &avant)
        try #require(rcAvant == 0)
        let e = EpinglePlugin(chemin: url.path, identite: try EmpreintesPlugin.lire(fichier: url.path).identite)

        usleep(20_000)   // le ctime change à chaque écriture : de quoi le distinguer de celui de la création
        let f = try FileHandle(forWritingTo: url)
        try f.write(contentsOf: Data("ux".utf8))               // sur place : même inode, même taille
        try f.close()
        var temps = [avant.st_atimespec, avant.st_mtimespec]   // la date de modification d'AVANT, à la nanoseconde
        let rcTemps = utimensat(AT_FDCWD, url.path, &temps, 0)
        try #require(rcTemps == 0)

        // La prémisse : tout ce qu'un faussaire peut régler est remis, seul le ctime a bougé.
        var apres = stat()
        let rcApres = stat(url.path, &apres)
        try #require(rcApres == 0)
        #expect(apres.st_ino == avant.st_ino && apres.st_size == avant.st_size)
        #expect(apres.st_mtimespec.tv_sec == avant.st_mtimespec.tv_sec && apres.st_mtimespec.tv_nsec == avant.st_mtimespec.tv_nsec)
        #expect(e.ecart()?.contains("f.sh") == true, "une réécriture à l'identique (taille, inode, mtime) est passée : le ctime n'est pas regardé")
    }

    @Test("lire refuse un fichier qui change PENDANT sa lecture, grossi ou réécrit à taille égale (octets mêlés)",
          arguments: ["grossit", "réécrit"])
    func lireRefuseUnFichierQuiChange(cas: String) throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let url = banc.racine.appendingPathComponent("gros.bin")
        try Data(repeating: 7, count: 3 << 20).write(to: url)   // trois blocs d'un Mio : le rappel tombe AVANT la fin
        var fait = false
        let entreLesBlocs = {
            guard !fait else { return }
            fait = true
            usleep(20_000)
            guard let f = try? FileHandle(forWritingTo: url) else { return }
            if cas == "grossit" { _ = try? f.seekToEnd(); try? f.write(contentsOf: Data([1])) } else { try? f.write(contentsOf: Data([9, 9, 9])) }
            try? f.close()
        }
        do {
            _ = try EmpreintesPlugin.lire(fichier: url.path, apresChaqueBloc: entreLesBlocs)
            Issue.record("« \(cas) » : un fichier qui a changé pendant la lecture a été empreint")
        } catch {
            guard case .illisible(_, let raison) = error else { Issue.record("refus d'une autre nature : \(error)"); return }
            #expect(raison.contains("changé pendant"), "la raison ne dit pas le changement : \(raison)")
        }
        #expect(fait, "le rappel d'essai n'a pas été joué : le test ne prouve rien")
    }
}
