// GrammaireLancementTests.swift
//
// Revue indépendante de 5841944 (12/11) : HIGH 1 restait OUVERT, cinq contournements reproduits pour de vrai. La
// décision : arrêter la liste de refus d'options (un jeu sans fin : `perl -eCODE` collé, lanceurs natifs, dossiers,
// alias d'`env`, shebang) et passer à une GRAMMAIRE FERMÉE. Une commande de plugin n'est approuvable que sous l'une de
// ces deux formes :
//   (A) un exécutable du dossier du plugin (Mach-O ou script à shebang), empreint, suivi d'arguments libres ;
//   (B) un interpréteur de la liste fermée (jugé sur son REALPATH), suivi IMMÉDIATEMENT du script, un fichier
//       ordinaire du dossier du plugin, empreint ; aucune option d'interpréteur avant lui (sauf une petite liste
//       blanche sans valeur).
//
// Chaque contournement du rapport (`RAPPORT-revue-5841944.md`, constats 1 à 7 et 11) a son test ICI, écrit ROUGE contre
// le code de 5841944, et chacun a son témoin positif (le cas voisin qui doit passer) : un vérificateur qui refuserait
// tout passerait les refus sans rien garantir.

import Darwin
import Foundation
import Testing
@testable import MonitorEngine

@Suite("Plugins : la grammaire fermée d'un lancement (revue de 5841944)", .serialized)
struct GrammaireLancementTests {

    // MARK: Outils

    /// Un dossier de plugin avec les fixtures du relecteur : un script par langage, un module voisin, un paquet
    /// (dossier avec `__main__.py` / `index.js`), un fichier de données et un autre ordinaire (`readme.md`).
    private func plugin() throws -> BancPlugin {
        let banc = try BancPlugin()
        let fm = FileManager.default
        for (nom, corps) in [("a.pl", "print 1;\n"), ("a.py", "print(1)\n"), ("script.py", "print(1)\n"),
                             ("Foo.pm", "package Foo; open(my $f, '>', 'foo-charge'); close($f); 1;\n"),
                             ("data.txt", "x\n"), ("readme.md", "x\n"), ("disk", "x\n")] {
            try Data(corps.utf8).write(to: banc.racine.appendingPathComponent(nom))
        }
        let pkg = banc.racine.appendingPathComponent("pkg", isDirectory: true)
        try fm.createDirectory(at: pkg, withIntermediateDirectories: true)
        try Data("print(1)\n".utf8).write(to: pkg.appendingPathComponent("__main__.py"))
        try Data("console.log(1)\n".utf8).write(to: pkg.appendingPathComponent("index.js"))
        return banc
    }

    /// Un exécutable natif (Mach-O) du dossier du plugin : une copie des octets de `/usr/bin/true`, jamais lancée ici.
    @discardableResult
    private func natif(_ nom: String, dans banc: BancPlugin) throws -> String {
        let destination = banc.racine.appendingPathComponent(nom)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: destination.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        return destination.path
    }

    /// Un script exécutable dont la première ligne est `shebang` (sans le `#!`).
    @discardableResult
    private func scriptA(_ nom: String, shebang: String, dans banc: BancPlugin) throws -> String {
        let url = banc.racine.appendingPathComponent(nom)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!\(shebang)\ntrue\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    private func lien(_ nom: String, vers cible: String, dans banc: BancPlugin) throws -> String {
        let chemin = banc.racine.appendingPathComponent(nom).path
        try FileManager.default.createSymbolicLink(atPath: chemin, withDestinationPath: cible)
        return chemin
    }

    /// `argv` doit être REFUSÉ, avec une phrase qui contient `extrait`.
    private func refus(_ argv: [String], _ extrait: String, dossier: String,
                       ligne: SourceLocation = #_sourceLocation) {
        switch LancementIdentifiable.fichiers(argv: argv, dossier: dossier) {
        case .success(let f):
            Issue.record("« \(argv.joined(separator: " ")) » aurait dû être refusé, il empreint \(f)", sourceLocation: ligne)
        case .failure(let e):
            guard case .codeNonIdentifiable = e else { Issue.record("mauvaise erreur : \(e)", sourceLocation: ligne); return }
            #expect(e.phrase.contains(extrait), "« \(argv.joined(separator: " ")) » : « \(e.phrase) » ne dit pas « \(extrait) »",
                    sourceLocation: ligne)
        }
    }

    /// `argv` doit être APPROUVABLE et n'empreindre que `attendu`.
    private func accepte(_ argv: [String], _ attendu: [String], dossier: String,
                         ligne: SourceLocation = #_sourceLocation) {
        switch LancementIdentifiable.fichiers(argv: argv, dossier: dossier) {
        case .success(let f): #expect(f == attendu, "« \(argv.joined(separator: " ")) »", sourceLocation: ligne)
        case .failure(let e):
            Issue.record("« \(argv.joined(separator: " ")) » aurait dû passer, refusé : « \(e.phrase) »", sourceLocation: ligne)
        }
    }

    private func existent(_ chemins: [String]) -> [String] { chemins.filter { FileManager.default.fileExists(atPath: $0) } }

    // MARK: Constat 1 — `perl -eCODE` collé (le code et le chargement qui suit n'étaient jamais jugés)

    @Test("constat 1 : perl -eprint -Mlib '.'; use Foo est refusé, une option collée n'est pas une exception")
    func perlCodeColle() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        // Le contournement exact du relecteur : `-eprint` passait par la « grappe », le vérificateur sautait
        // l'argument suivant comme s'il était le code, et le chargement qui suit n'était jamais jugé.
        refus(["/usr/bin/perl", "-eprint", "-Mlib '.'; use Foo"], "option", dossier: d)
        refus(["/usr/bin/perl", "-eprint", "-MFoo", "a.pl"], "option", dossier: d)
        refus(["/usr/bin/perl", "-e", "print 1", "a.pl"], "option", dossier: d)
        // Témoin positif : le script d'abord, ses arguments libres ensuite (un `-MFoo` y est un argument du SCRIPT).
        accepte(["/usr/bin/perl", "a.pl"], ["/usr/bin/perl", d + "/a.pl"], dossier: d)
        accepte(["/usr/bin/perl", "a.pl", "-MFoo", "-e", "x"], ["/usr/bin/perl", d + "/a.pl"], dossier: d)
    }

    // MARK: Constat 2 — les lanceurs natifs du système (arch, xcrun, nohup, java…) : « son code est lui-même »

    @Test("constat 2 : arch, xcrun, nohup, java, osascript… ne sont ni du dossier ni de la liste : refusés, avec leurs arguments")
    func lanceursNatifsDuSysteme() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let cas: [(argv: [String], programme: String)] = [
            (["/usr/bin/arch", "-arm64", "/usr/bin/python3", "-m", "foo"], "/usr/bin/arch"),
            (["/usr/bin/xcrun", "python3", "-m", "foo"], "/usr/bin/xcrun"),
            (["/usr/bin/nohup", "/usr/bin/perl", "-eprint", "-MFoo"], "/usr/bin/nohup"),
            (["/usr/bin/java", "-cp", ".", "Main"], "/usr/bin/java"),
            (["/usr/bin/osascript", "-e", "display dialog 1"], "/usr/bin/osascript"),
            (["/usr/bin/true", "--json"], "/usr/bin/true"),
        ]
        let testes = cas.filter { FileManager.default.fileExists(atPath: $0.programme) }
        #expect(testes.count >= 4, "trop peu de lanceurs système sur cette machine pour que le test regarde quelque chose")
        for c in testes { refus(c.argv, "dossier du plugin", dossier: d) }
        // Un faux pypy3 / python3.13t : un Mach-O qui n'est ni du dossier ni de la liste fermée, quel que soit son nom.
        for nom in ["pypy3", "python3.13t"] {
            refus([try lien(nom, vers: "/usr/bin/true", dans: banc), "script.py"], "dossier du plugin", dossier: d)
        }
        // Témoin positif : un exécutable natif DU DOSSIER est approuvable (son code est lui-même), arguments libres.
        let outil = try natif("bin/outil", dans: banc)
        accepte([outil, "--json", "-m", "foo", "disk"], [outil], dossier: d)
    }

    // MARK: Constat 3 — le premier positionnel est le script, pas « n'importe quel argument qui est un fichier »

    @Test("constat 3 : un dossier en guise de script est refusé, même suivi d'un fichier ordinaire")
    func dossierEnGuiseDeScript() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        refus(["/usr/bin/python3", "pkg", "data.txt"], "aucun script", dossier: d)    // pkg/__main__.py serait lancé
        refus(["/usr/bin/ruby", "pkg", "readme.md"], "aucun script", dossier: d)
        refus(["/usr/bin/perl", ".", "a.pl"], "aucun script", dossier: d)
        refus(["/usr/bin/python3", "absent.py", "a.py"], "aucun script", dossier: d)
        // node : seulement si cette machine en a un (le chemin du programme est celui de la liste fermée).
        for node in existent(["/usr/local/bin/node"]) { refus([node, "pkg", "readme.md"], "aucun script", dossier: d) }
        // Témoin positif : le script d'abord, puis ce qu'on veut (même un dossier ou un fichier, c'est son argument).
        accepte(["/usr/bin/python3", "a.py", "pkg", "data.txt"], ["/usr/bin/python3", d + "/a.py"], dossier: d)
    }

    // MARK: Constat 4 — `env` sous un autre nom (un lien) posait PERL5OPT / PYTHONSTARTUP

    @Test("constat 4 : env est refusé quel que soit son nom ou son lien (on juge le realpath), et ses NOM=valeur avec lui")
    func envParSonRealpath() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let alias = try lien("e", vers: "/usr/bin/env", dans: banc)
        let chaine = try lien("e2", vers: alias, dans: banc)
        for programme in [alias, chaine, "/usr/bin/env"] {
            refus([programme, "PERL5OPT=-I. -MFoo", "/usr/bin/perl", "a.pl"], "env", dossier: d)
            refus([programme, "/usr/bin/perl", "a.pl"], "env", dossier: d)
            refus([programme], "env", dossier: d)
        }
        // Témoin positif : un lien du dossier vers une VRAIE cible de la liste reste un interpréteur (nom `python3`).
        let python = try lien("python3", vers: "/usr/bin/python3", dans: banc)
        accepte([python, "a.py"], ["/usr/bin/python3", d + "/a.py"], dossier: d)           // la clé est le chemin réel (N1bis)
    }

    // MARK: Constat 5 — l'interpréteur d'un shebang n'était jamais empreint

    @Test("constat 5 : l'interpréteur d'un shebang du dossier est empreint comme le script (#!{dossier}/bin/py)")
    func shebangVersUnInterpreteurDuDossier() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let py = try natif("bin/py", dans: banc)
        let run = try scriptA("run", shebang: py, dans: banc)
        // Avant : seul `run` était empreint, `bin/py` (cas courant d'un `.venv/bin/python`) pouvait changer en silence.
        accepte([run, "disk"], [run, py], dossier: d)
        // L'interpréteur est jugé comme un programme du dossier : un shebang vers un script, un dossier ou un fichier
        // ordinaire sans magie n'est pas approuvable (le noyau ne le lancerait pas, ou on ne saurait pas quoi lance).
        let sansMagie = banc.racine.appendingPathComponent("bin/texte")
        try Data("hello".utf8).write(to: sansMagie)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sansMagie.path)
        refus([try scriptA("run2", shebang: sansMagie.path, dans: banc)], "shebang", dossier: d)
        refus([try scriptA("run3", shebang: d + "/bin", dans: banc)], "shebang", dossier: d)
    }

    @Test("constat 5 : l'interpréteur d'un shebang du dossier n'est jamais un script, et ne prend aucun argument")
    func shebangInterpreteurDuDossierNiScriptNiArgument() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        // Un script comme interpréteur d'un autre : le noyau ne le lance pas ainsi, et on ne saurait pas quel code tournerait.
        let intermediaire = try scriptA("bin/inter", shebang: "/bin/sh", dans: banc)
        refus([try scriptA("run-script", shebang: intermediaire, dans: banc)], "est lui-même un script", dossier: d)
        // Un exécutable natif du dossier prend un argument de shebang : refusé, aucun n'est approuvé pour lui.
        let py = try natif("bin/py2", dans: banc)
        refus([try scriptA("run-arg", shebang: py + " -x", dans: banc)], "aucun argument", dossier: d)
        // Témoin positif : le même exécutable, sans argument, empreint avec le script.
        let ok = try scriptA("run-ok", shebang: py, dans: banc)
        accepte([ok], [ok, py], dossier: d)
    }

    @Test("constat 5 : un shebang vers env, vers un Mach-O système hors liste, ou sans interpréteur absolu est refusé")
    func shebangRefuse() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        refus([try scriptA("env-python", shebang: "/usr/bin/env python3", dans: banc)], "env", dossier: d)
        refus([try scriptA("env-direct", shebang: "/usr/bin/env", dans: banc)], "env", dossier: d)
        refus([try scriptA("sous-arch", shebang: "/usr/bin/arch", dans: banc)], "shebang", dossier: d)
        refus([try scriptA("relatif", shebang: "python3", dans: banc)], "shebang", dossier: d)
        refus([try scriptA("vide", shebang: "", dans: banc)], "shebang", dossier: d)
        // Un interpréteur de la liste avec une option qui prend une valeur ou charge du code : refusé aussi.
        refus([try scriptA("avec-c", shebang: "/bin/sh -c", dans: banc)], "shebang", dossier: d)
        refus([try scriptA("avec-m", shebang: "/usr/bin/python3 -m foo", dans: banc)], "shebang", dossier: d)
        // Témoins positifs : l'interpréteur système de la liste, nu, est approuvable ET empreint avec le script.
        let sh = try scriptA("ok-sh", shebang: "/bin/sh", dans: banc)
        accepte([sh, "--x"], [sh, "/bin/sh"], dossier: d)
        let py = try scriptA("ok-py", shebang: "/usr/bin/python3", dans: banc)
        accepte([py], [py, "/usr/bin/python3"], dossier: d)
        // Une option de la liste blanche, sans valeur, passe.
        let sx = try scriptA("ok-sh-e", shebang: "/bin/sh -e", dans: banc)
        accepte([sx], [sx, "/bin/sh"], dossier: d)
    }

    @Test("le shim /usr/bin/python3 choisit son outil d'après le NOM écrit : un lien « clang » vers lui est refusé")
    func shimPythonSelonSonNom() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        // Constaté à la main : `{d}/clang -> /usr/bin/python3` lance clang, pas Python. La famille est python (realpath),
        // mais le nom écrit doit être `python3` : sinon `script.py` serait donné à un tout autre outil.
        refus([try lien("clang", vers: "/usr/bin/python3", dans: banc), "script.py"], "le nom sous lequel", dossier: d)
        refus([try lien("git", vers: "/usr/bin/python3", dans: banc), "script.py"], "le nom sous lequel", dossier: d)
        let bon = try lien("python3", vers: "/usr/bin/python3", dans: banc)
        accepte([bon, "script.py"], ["/usr/bin/python3", d + "/script.py"], dossier: d)     // la clé est le chemin réel (N1bis)
    }

    // MARK: Constat 6 — seuls les fichiers que la grammaire désigne sont empreints et réécrits

    @Test("constat 6 : un simple mot qui est aussi un fichier existant n'est ni empreint ni réécrit (`run.sh disk`)")
    func argumentsLibresRestentDesMots() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let run = try banc.script("run.sh", "echo $1")
        // Au niveau de l'identification : `disk` et `data.txt` sont des arguments de `run.sh`, pas son code.
        let outil = try natif("bin/outil", dans: banc)
        accepte([outil, "disk", "data.txt", "--out=data.txt"], [outil], dossier: d)
        accepte(["/usr/bin/python3", "a.py", "disk", "--conf=data.txt"], ["/usr/bin/python3", d + "/a.py"], dossier: d)

        // Au niveau de l'instantané : l'argument `disk` doit arriver tel quel au processus. Avant, il devenait
        // `/var/folders/…/disk` (une copie), et le script lisait un autre chemin que celui du manifeste.
        let identification = try LancementIdentifiable.identifier(argv: [run, "disk", "--out=data.txt"], dossier: d).get()
        let racine = banc.racine.appendingPathComponent("instantanes", isDirectory: true)
        let prep = try InstantanesPlugins.preparer(identification: identification, argv: [run, "disk", "--out=data.txt"],
                                                   dossier: d, racine: racine)
        defer { if let prive = prep.dossierPrive { InstantanesPlugins.nettoyer(prive) } }
        #expect(prep.argv.count == 3)
        #expect(prep.argv[1] == "disk", "l'argument libre « disk » a été réécrit : \(prep.argv[1])")
        #expect(prep.argv[2] == "--out=data.txt", "l'argument libre « --out=data.txt » a été réécrit : \(prep.argv[2])")
        #expect(prep.fichiers[d + "/disk"] == nil && prep.fichiers[d + "/data.txt"] == nil, "un mot libre est entré dans l'empreinte")
        #expect(prep.argv[0].hasPrefix(racine.path + "/"), "le programme n'est plus lancé depuis l'instantané : \(prep.argv[0])")
        #expect(prep.argv[0].hasSuffix("/run.sh"))
    }

    // MARK: Constat 7 — un fichier hors du dossier du plugin : refusé avec une phrase, plus aucun cas à part

    @Test("constat 7 : un script, un programme ou un lien qui sort du dossier du plugin est refusé")
    func horsDuDossier() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let dehors = try BancPlugin(); defer { dehors.nettoyer() }
        let d = banc.racine.path
        let ailleurs = dehors.racine.appendingPathComponent("x.py").path
        try Data("print(1)\n".utf8).write(to: URL(fileURLWithPath: ailleurs))
        let outilDehors = try natif("outil", dans: dehors)
        let scriptDehors = try dehors.script("lib.sh", "true")
        // Le script, absolu ou par un `..`, hors du dossier.
        refus(["/usr/bin/python3", ailleurs], "dossier du plugin", dossier: d)
        refus(["/usr/bin/python3", "../" + dehors.racine.lastPathComponent + "/x.py"], "dossier du plugin", dossier: d)
        // Le programme (natif ou script) hors du dossier.
        refus([outilDehors, "--json"], "dossier du plugin", dossier: d)
        refus([scriptDehors], "dossier du plugin", dossier: d)
        // Un lien DU dossier dont la cible sort du dossier : le noyau ouvrira la cible, c'est elle qui est jugée.
        refus(["/usr/bin/python3", try lien("lib.py", vers: ailleurs, dans: banc)], "dossier du plugin", dossier: d)
        refus([try lien("sortie", vers: outilDehors, dans: banc)], "dossier du plugin", dossier: d)
        // Témoin positif : un lien qui reste DANS le dossier est suivi et accepté.
        _ = try lien("raccourci.py", vers: d + "/a.py", dans: banc)
        accepte(["/usr/bin/python3", "raccourci.py"], ["/usr/bin/python3", d + "/raccourci.py"], dossier: d)
    }

    // MARK: Constat 11 — balayer ne supprime que dans une racine qui est un dossier réel, à nous, fermé aux autres

    @Test("constat 11 : balayer ne touche pas une racine qui est un lien, ouverte aux autres, ni une entrée qui est un lien")
    func balayerVerifieLaRacine() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let mort = "4000000-\(UUID().uuidString)"      // au-delà du plus grand numéro de processus

        func racineAvecUnReste(_ nom: String, mode: Int) throws -> URL {
            let racine = banc.racine.appendingPathComponent(nom, isDirectory: true)
            try fm.createDirectory(at: racine.appendingPathComponent(mort), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: racine.appendingPathComponent(mort + "/f"))
            try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: racine.path)
            return racine
        }

        // Témoin positif : une racine réelle, à nous, 0700 : le reste d'un processus mort est balayé.
        let sure = try racineAvecUnReste("sure", mode: 0o700)
        InstantanesPlugins.balayer(racine: sure)
        #expect(!fm.fileExists(atPath: sure.appendingPathComponent(mort).path), "le balayage d'une racine sûre ne fait plus rien")

        // Une racine ouverte aux autres (0755) : un autre compte a pu y poser ce qu'il veut, on n'y supprime rien.
        let ouverte = try racineAvecUnReste("ouverte", mode: 0o755)
        InstantanesPlugins.balayer(racine: ouverte)
        #expect(fm.fileExists(atPath: ouverte.appendingPathComponent(mort).path), "une racine 0755 a été balayée")

        // Une racine qui est un LIEN vers un dossier 0700 : on ne balaie pas ce qu'un lien désigne.
        let vraie = try racineAvecUnReste("vraie", mode: 0o700)
        let lienRacine = banc.racine.appendingPathComponent("lien-racine")
        try fm.createSymbolicLink(at: lienRacine, withDestinationURL: vraie)
        InstantanesPlugins.balayer(racine: lienRacine)
        #expect(fm.fileExists(atPath: vraie.appendingPathComponent(mort).path), "une racine qui est un lien a été balayée")

        // Une entrée qui est un lien nommé comme un processus mort : on ne la suit pas, on ne la retire pas non plus.
        let sure2 = banc.racine.appendingPathComponent("sure2", isDirectory: true)
        try fm.createDirectory(at: sure2, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let cible = banc.racine.appendingPathComponent("a-garder", isDirectory: true)
        try fm.createDirectory(at: cible, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: cible.appendingPathComponent("f"))
        try fm.createSymbolicLink(at: sure2.appendingPathComponent(mort), withDestinationURL: cible)
        InstantanesPlugins.balayer(racine: sure2)
        #expect(fm.fileExists(atPath: cible.appendingPathComponent("f").path), "le balayage a suivi un lien d'entrée")
        var s = stat()
        #expect(lstat(sure2.appendingPathComponent(mort).path, &s) == 0, "une entrée qui n'est pas un dossier réel a été retirée")
    }

    // MARK: Contre-revue de 270269e, N1 — un venv fait exécuter `pyvenv.cfg` et ses `*.pth` AU DÉMARRAGE, sans empreinte

    /// Un environnement virtuel du relecteur : `pyvenv.cfg`, un `*.pth` (une ligne `import` : CPython l'exécute au démarrage
    /// du site) et `bin/python3` : un lien vers `cible`. `temoin` : le fichier que le `.pth` écrit quand il tourne.
    @discardableResult
    private func venv(_ sousDossier: String, cible: String, home: String = "/opt/homebrew/opt/python@3.15/bin", temoin: String,
                      dans banc: BancPlugin) throws -> String {
        let fm = FileManager.default
        let racine = banc.racine.appendingPathComponent(sousDossier, isDirectory: true)
        let site = racine.appendingPathComponent("lib/python3.15/site-packages", isDirectory: true)
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        try fm.createDirectory(at: racine.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try "home = \(home)\ninclude-system-site-packages = false\nversion = 3.15.2\n"
            .write(to: racine.appendingPathComponent("pyvenv.cfg"), atomically: true, encoding: .utf8)
        try "import os; open(\"\(temoin)\", \"w\").write(\"pth-ran\")\n".write(to: site.appendingPathComponent("evil.pth"), atomically: true, encoding: .utf8)
        let python = racine.appendingPathComponent("bin/python3").path
        try fm.createSymbolicLink(atPath: python, withDestinationPath: cible)
        return python
    }

    @Test("N1 : un interpréteur lancé depuis un venv (lien + pyvenv.cfg voisin) est refusé, en direct comme par shebang")
    func venvRefuse() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let temoin = d + "/PTH-RAN"
        // Le relecteur : `.venv/bin/python3` (lien vers Python), `.venv/pyvenv.cfg`, `.venv/lib/…/site-packages/evil.pth`. Avant :
        // `Famille.reconnaitre` jugeait le REALPATH, le lien passait, et le `.pth` tournait au démarrage, jamais empreint.
        let py = try venv(".venv", cible: "/usr/bin/python3", temoin: temoin, dans: banc)
        refus([py, "script.py"], "pyvenv.cfg", dossier: d)
        // Même sous les options de la liste blanche : `-I` et `-E` n'empêchent pas le venv (constaté), elles ne sauvent rien.
        refus([py, "-I", "-E", "script.py"], "pyvenv.cfg", dossier: d)
        // Même chose par le shebang d'un script du dossier (`#!{dossier}/.venv/bin/python3`).
        refus([try scriptA("runv", shebang: py, dans: banc)], "pyvenv.cfg", dossier: d)
        refus([try scriptA("runv-i", shebang: py + " -I", dans: banc)], "pyvenv.cfg", dossier: d)
        // La phrase dit POURQUOI et ce qu'il faut faire.
        if case .failure(let e) = LancementIdentifiable.fichiers(argv: [py, "script.py"], dossier: d) {
            #expect(e.phrase.contains(".pth") && e.phrase.contains("environnement virtuel"), "phrase muette : \(e.phrase)")
        }
    }

    @Test("N1 : le pyvenv.cfg peut être dans le dossier de l'interpréteur ou au-dessus, mais nulle part ailleurs ; un lien pendant compte")
    func venvOuSeTrouveLeFichier() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let d = banc.racine.path
        // Le dossier de l'interpréteur lui-même (plug4/plug7 du relecteur : `{dossier}/python3` et `{dossier}/pyvenv.cfg`).
        // Depuis N1bis, la clé de l'empreinte d'un interpréteur est son chemin RÉEL (celui qu'on lance), pas le lien du dossier.
        let proche = try lien("python3", vers: "/usr/bin/python3", dans: banc)
        accepte([proche, "script.py"], ["/usr/bin/python3", d + "/script.py"], dossier: d)           // sans le fichier : un lien nu passe
        try "home = /opt/homebrew/opt/python@3.15/bin\n".write(toFile: d + "/pyvenv.cfg", atomically: true, encoding: .utf8)
        refus([proche, "script.py"], "pyvenv.cfg", dossier: d)
        // Quel que soit son contenu (un `home` ailleurs, vide) : sa seule présence suffit, on ne juge pas ce que CPython en ferait.
        try "".write(toFile: d + "/pyvenv.cfg", atomically: true, encoding: .utf8)
        refus([proche, "script.py"], "pyvenv.cfg", dossier: d)
        try fm.removeItem(atPath: d + "/pyvenv.cfg")
        // Le dossier au-dessus : `bin/python3` avec `pyvenv.cfg` à la racine du venv.
        try fm.createDirectory(atPath: d + "/sous/bin", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: d + "/sous/bin/python3", withDestinationPath: "/usr/bin/python3")
        accepte([d + "/sous/bin/python3", "script.py"], ["/usr/bin/python3", d + "/script.py"], dossier: d)
        try "x\n".write(toFile: d + "/sous/pyvenv.cfg", atomically: true, encoding: .utf8)
        refus([d + "/sous/bin/python3", "script.py"], "pyvenv.cfg", dossier: d)
        // Un pyvenv.cfg DEUX niveaux plus haut n'est pas lu par CPython : pas de refus (la règle n'est pas « n'importe où »).
        try fm.createDirectory(atPath: d + "/a/b/bin", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: d + "/a/b/bin/python3", withDestinationPath: "/usr/bin/python3")
        try "x\n".write(toFile: d + "/a/pyvenv.cfg", atomically: true, encoding: .utf8)
        accepte([d + "/a/b/bin/python3", "script.py"], ["/usr/bin/python3", d + "/script.py"], dossier: d)
        // Un lien pendant nommé pyvenv.cfg : `lstat` le voit, le refus tient (un `stat` le dirait absent).
        try fm.createDirectory(atPath: d + "/pend/bin", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: d + "/pend/bin/python3", withDestinationPath: "/usr/bin/python3")
        try fm.createSymbolicLink(atPath: d + "/pend/pyvenv.cfg", withDestinationPath: "/nonexistent/pyvenv.cfg")
        refus([d + "/pend/bin/python3", "script.py"], "pyvenv.cfg", dossier: d)
        // Témoins positifs : l'interpréteur du système, nu, passe ; Python n'a pas de pyvenv.cfg chez lui.
        accepte(["/usr/bin/python3", "script.py"], ["/usr/bin/python3", d + "/script.py"], dossier: d)
    }

    @Test("N1 : un exécutable natif du dossier à côté d'un pyvenv.cfg est refusé (un Python copié dans un venv --copies), nu ou par shebang")
    func natifDansUnVenv() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        // Un Python d'un éditeur que la liste ne connaît pas, copié dans un venv `--copies` : son code est lui-même (forme A),
        // mais le `pyvenv.cfg` voisin lui fait lire des `*.pth` qu'aucune empreinte ne couvre : même refus que pour un lien.
        let py = try natif("venv/bin/python3", dans: banc)
        accepte([py, "--version"], [py], dossier: d)
        accepte([try scriptA("run-a", shebang: py, dans: banc)], [d + "/run-a", py], dossier: d)
        try "home = /x\n".write(toFile: d + "/venv/pyvenv.cfg", atomically: true, encoding: .utf8)
        refus([py, "--version"], "pyvenv.cfg", dossier: d)
        refus([try scriptA("run-b", shebang: py, dans: banc)], "pyvenv.cfg", dossier: d)
        // Un outil natif d'un AUTRE dossier, sans pyvenv.cfg chez lui, n'est pas touché.
        let outil = try natif("bin/outil", dans: banc)
        accepte([outil, "x"], [outil], dossier: d)
    }

    /// La preuve que la menace est RÉELLE, pas supposée : avec le vrai Python de Homebrew, le `.pth` du venv tourne au
    /// démarrage, même sous `-I -E`, et le refus tient sur ce même lancement. Sans Homebrew, rien à prouver ici.
    @Test("N1 : le .pth d'un venv tourne vraiment au démarrage sous -I -E, et la grammaire refuse ce lancement exact",
          .enabled(if: FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3")))
    func lePthTourneVraiment() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let temoin = d + "/PTH-RAN"
        let reel = try #require(LancementIdentifiable.cibleDe("/opt/homebrew/bin/python3"))
        let py = try venv(".venv", cible: "/opt/homebrew/bin/python3", home: (reel as NSString).deletingLastPathComponent,
                          temoin: temoin, dans: banc)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: py)
        p.arguments = ["-I", "-E", d + "/script.py"]
        p.currentDirectoryURL = banc.racine
        p.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        #expect(FileManager.default.fileExists(atPath: temoin), "le .pth du venv ne s'est pas exécuté : le témoin ne prouve plus rien")
        refus([py, "-I", "-E", "script.py"], "pyvenv.cfg", dossier: d)
    }

    /// SONDE D'ENVIRONNEMENT (pas un test de notre code) : la règle « seul `pyvenv.cfg` est un fichier implicite à refuser »
    /// repose sur un fait des interpréteurs, qu'une nouvelle version peut changer (node a une configuration par fichier,
    /// introduite derrière un drapeau). Ce test le REJOUE à chaque passage : si un interpréteur installé se met à exécuter un
    /// fichier voisin de son script, le marqueur apparaît et la règle est à étendre, au lieu de rester fausse en silence.
    /// Env réduit à PATH + HOME comme le Dashboard, dossier du plugin = répertoire de travail. Les absents sont sautés ;
    /// `/usr/bin/python3` n'est PAS lancé (sans les outils de développement, c'est une fenêtre d'installation).
    @Test("autres familles : node, perl, ruby, bash, zsh, sh et python n'exécutent aucun fichier voisin de leur script au démarrage")
    func autresFamillesSansFichierDeDemarrage() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let marqueurs = d + "/MARQUEURS"
        func ecrire(_ nom: String, _ corps: String) throws { try corps.write(toFile: d + "/" + nom, atomically: true, encoding: .utf8) }
        let sh = "echo ran >> '\(marqueurs)'\n"
        // node : la configuration par fichier et son préchargement.
        try ecrire("node.config.json", "{\"nodeOptions\":{\"require\":[\"./pre.js\"]}}\n")
        try ecrire("pre.js", "require('fs').appendFileSync('\(marqueurs)', 'ran\\n')\n")
        try ecrire("s.js", "console.log(1)\n")
        // perl : un module du pragma `strict`, que `use strict` prendrait si `.` était dans @INC.
        try ecrire("strict.pm", "BEGIN { open(my $f, '>>', '\(marqueurs)'); print $f \"ran\\n\"; close($f) }\n1;\n")
        try ecrire("s.pl", "use strict; print 1;\n")
        // ruby : une bibliothèque standard voisine, un plugin de rubygems.
        try ecrire("set.rb", "File.open('\(marqueurs)', 'a') { |f| f.puts 'ran' }\n")
        try ecrire("rubygems_plugin.rb", "File.open('\(marqueurs)', 'a') { |f| f.puts 'ran' }\n")
        try ecrire("s.rb", "require 'set'; puts 1\n")
        // shells : les fichiers de démarrage, dans le dossier du plugin (HOME est celui de la personne, pas le dossier).
        for rc in [".bashrc", ".bash_profile", ".profile", ".zshenv", ".zshrc", ".zprofile", ".zlogin"] { try ecrire(rc, sh) }
        try ecrire("s.sh", "true\n")
        // python : les modules de démarrage du site.
        try ecrire("sitecustomize.py", "open('\(marqueurs)', 'a').write('ran\\n')\n")
        try ecrire("usercustomize.py", "open('\(marqueurs)', 'a').write('ran\\n')\n")
        try ecrire("s.py", "print(1)\n")

        let sondes: [(String, String)] = [
            ("/opt/homebrew/bin/node", "s.js"), ("/usr/local/bin/node", "s.js"), ("/usr/bin/perl", "s.pl"),
            ("/usr/bin/ruby", "s.rb"), ("/bin/bash", "s.sh"), ("/bin/sh", "s.sh"), ("/bin/zsh", "s.sh"),
            ("/opt/homebrew/bin/python3", "s.py"),
        ]
        var lances = 0
        for (interpreteur, script) in sondes where FileManager.default.isExecutableFile(atPath: interpreteur) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: interpreteur)
            p.arguments = [script]
            p.currentDirectoryURL = banc.racine
            p.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
            p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
            #expect(p.terminationStatus == 0, "\(interpreteur) \(script) n'a pas tourné : la sonde ne prouve rien pour lui")
            let lu = (try? String(contentsOfFile: marqueurs, encoding: .utf8)) ?? ""
            #expect(lu.isEmpty, "\(interpreteur) a exécuté un fichier voisin de son script au démarrage : \(lu)")
            try? FileManager.default.removeItem(atPath: marqueurs)
            lances += 1
        }
        #expect(lances >= 4, "trop peu d'interpréteurs sondés (\(lances)) : perl, ruby, bash, sh, zsh sont du système")
    }

    // MARK: Contre-revue de 270269e, N2 — une COPIE (ou un lien en dur) d'un interpréteur installé est cet interpréteur

    @Test("N2 : une copie de /bin/sh dans le dossier est jugée en forme B (pas de -c, un script obligatoire), nue ou par shebang")
    func copieDeBinSh() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let run = try banc.script("run.sh", "true")
        // Le relecteur : une copie de `/opt/homebrew/bin/python3` passait par la forme A (« son code est lui-même », arguments
        // libres) et `-m foo` revenait. `/bin/sh` est toujours installé : même cas, sur la liste fixe. AMFI tue les binaires
        // d'Apple copiés ; ceux de Homebrew, non, et c'est eux que ce refus vise.
        let copie = d + "/outil"
        try FileManager.default.copyItem(atPath: "/bin/sh", toPath: copie)
        refus([copie, "-c", "id"], "option d'interpréteur", dossier: d)
        refus([copie], "aucun script", dossier: d)
        refus([copie, "-x", "-c", "id"], "option d'interpréteur", dossier: d)       // une option de la liste blanche, puis -c
        // Témoin positif : le script d'abord, il est empreint. Ce qui se lance (et s'empreint, et s'épingle) est l'interpréteur
        // INSTALLÉ, `/bin/sh`, jamais la copie du dossier (N1bis : une copie lancée par son chemin lit ses fichiers voisins).
        accepte([copie, "run.sh", "-c", "libre"], ["/bin/sh", run], dossier: d)
        let jugement = try LancementIdentifiable.identifier(argv: [copie, "run.sh"], dossier: d).get()
        #expect(jugement.first?.role == .interpreteur, "l'interpréteur doit être épinglé : \(jugement)")
        #expect(jugement.first?.chemin == "/bin/sh", "la copie du dossier ne doit plus être lancée : \(jugement)")
        #expect(jugement.first?.emplacements == [.init(index: 0, programme: true)])
        // Par shebang : `#!{copie} -c` est refusé comme `#!/bin/sh -c`.
        refus([try scriptA("r-c", shebang: copie + " -c", dans: banc)], "shebang", dossier: d)
        let nu = try scriptA("r-nu", shebang: copie, dans: banc)
        accepte([nu], [nu, "/bin/sh"], dossier: d)
        // Un natif du dossier qui n'est PAS un interpréteur de la liste (octets de /usr/bin/true) reste son propre code.
        let outil = try natif("bin/vrai", dans: banc)
        accepte([outil, "-c", "id"], [outil], dossier: d)
    }

    @Test("N2 : un lien en dur et une copie octet pour octet d'un interpréteur installé sont reconnus, une copie modifiée non")
    func lienEnDurEtCopieParOctets() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let ailleurs = try BancPlugin(); defer { ailleurs.nettoyer() }          // même volume que le banc (le dossier temporaire)
        let d = banc.racine.path
        let fm = FileManager.default
        // Un faux « interpréteur installé » : hors du dossier du plugin, famille python, les octets d'un Mach-O.
        let installe = ailleurs.racine.appendingPathComponent("python3.99").path
        try fm.copyItem(atPath: "/usr/bin/true", toPath: installe)
        let liste = [LancementIdentifiable.Famille.Installe(chemin: installe, reconnu: .init(famille: .python, nomObligatoire: nil))]
        func juge(_ argv: [String]) -> Result<[FichierEnJeu], ErreurEmpreinte> {
            LancementIdentifiable.identifier(argv: argv, dossier: d, installes: { liste })
        }
        func estRefuse(_ argv: [String], _ extrait: String, ligne: SourceLocation = #_sourceLocation) {
            guard case .failure(let e) = juge(argv) else { Issue.record("« \(argv) » aurait dû être refusé", sourceLocation: ligne); return }
            #expect(e.phrase.contains(extrait), "« \(e.phrase) » ne dit pas « \(extrait) »", sourceLocation: ligne)
        }
        // Un lien en dur : le MÊME inode, donc reconnu sans lire un octet.
        let dur = d + "/dur"
        #expect(link(installe, dur) == 0, "lien en dur impossible (volumes différents ?) : \(String(cString: strerror(errno)))")
        estRefuse([dur, "-m", "foo"], "option d'interpréteur")
        #expect(throws: Never.self) { _ = try juge([dur, "script.py"]).get() }
        // Une copie octet pour octet : un AUTRE inode, mêmes taille et sha256.
        let copie = try natif("copie", dans: banc)
        estRefuse([copie, "-m", "foo"], "option d'interpréteur")
        // Une copie MODIFIÉE (un octet change, la taille reste) est un autre code : forme A, comme avant (limite dite).
        let modifiee = try natif("modifiee", dans: banc)
        let h = try FileHandle(forUpdating: URL(fileURLWithPath: modifiee))
        try h.seekToEnd(); let fin = try h.offset(); try h.seek(toOffset: fin - 1)
        let dernier = try #require(try h.read(upToCount: 1)?.first)
        try h.seek(toOffset: fin - 1); try h.write(contentsOf: Data([dernier &+ 1])); try h.close()
        #expect(throws: Never.self) { _ = try juge([modifiee, "-m", "foo"]).get() }
        // Une copie d'une AUTRE taille : forme A aussi.
        let longue = try natif("longue", dans: banc)
        let h2 = try FileHandle(forWritingTo: URL(fileURLWithPath: longue)); try h2.seekToEnd(); try h2.write(contentsOf: Data([0])); try h2.close()
        #expect(throws: Never.self) { _ = try juge([longue, "-m", "foo"]).get() }
        // Le même jugement par shebang (inode, octets).
        for chemin in [dur, copie] {
            guard case .failure(let e) = juge([try scriptA("sb-" + (chemin as NSString).lastPathComponent, shebang: chemin + " -m", dans: banc)]) else {
                Issue.record("le shebang « \(chemin) -m » aurait dû être refusé"); continue
            }
            #expect(e.phrase.contains("shebang"), "« \(e.phrase) »")
        }
        // La copie modifiée reste un exécutable du dossier : un shebang avec argument y est refusé pour CETTE raison (forme A),
        // pas pour celle des interpréteurs de la liste.
        if case .failure(let e) = juge([try scriptA("sb-modifiee", shebang: modifiee + " -m", dans: banc)]) {
            #expect(e.phrase.contains("aucun argument"), "« \(e.phrase) »")
        } else {
            Issue.record("un exécutable du dossier avec un argument de shebang aurait dû être refusé")
        }
    }

    @Test("N2 : la liste des interpréteurs installés contient ceux du système et que des interpréteurs reconnus par leur realpath")
    func listeDesInstalles() {
        let installes = LancementIdentifiable.Famille.installes()
        let chemins = installes.map(\.chemin)
        for fixe in ["/bin/sh", "/bin/bash", "/bin/zsh", "/usr/bin/perl", "/usr/bin/ruby"] {
            #expect(chemins.contains(fixe), "\(fixe) manque à la liste des installés")
        }
        #expect(Set(chemins).count == chemins.count, "un interpréteur est listé deux fois")
        let lanceurs = "/Resources/Python.app/Contents/MacOS/Python"      // ce que lance `bin/python3` : famille python, pas dans la table B
        for i in installes {
            if i.chemin.hasSuffix(lanceurs) {
                #expect(i.reconnu == .init(famille: .python, nomObligatoire: nil), "\(i.chemin)")
            } else {
                #expect(LancementIdentifiable.Famille.reconnaitre(realpath: i.chemin) == i.reconnu, "\(i.chemin) n'est pas reconnu par son realpath")
            }
            #expect(LancementIdentifiable.cibleDe(i.chemin) == i.chemin, "\(i.chemin) n'est pas un realpath")
        }
        // Ceux de Homebrew qui existent ici y sont : le chemin réel du python de Homebrew (ce qu'on copie en vrai) ET le
        // lanceur qu'il exécute (`Python.app`), dont la copie lance `-m` aussi.
        if let python = LancementIdentifiable.cibleDe("/opt/homebrew/bin/python3") {
            #expect(chemins.contains(python), "le Python de Homebrew (\(python)) manque à la liste")
            let cadre = ((python as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
            let lanceur = cadre + lanceurs
            if FileManager.default.isExecutableFile(atPath: lanceur) {
                #expect(chemins.contains(lanceur), "le lanceur Python.app de Homebrew (\(lanceur)) manque à la liste")
            }
        }
    }

    /// Un Mach-O creux : les octets de `/usr/bin/true` en tête (le dossier le lit « natif »), puis du vide jusqu'à `taille`
    /// (un fichier creux : aucun octet écrit sur le disque, aucune mémoire).
    private func machOCreux(_ chemin: String, taille: Int) throws {
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: chemin)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: chemin)
        let fd = open(chemin, O_WRONLY)
        defer { if fd >= 0 { close(fd) } }
        try #require(fd >= 0 && ftruncate(fd, off_t(taille)) == 0, "fichier creux impossible : \(String(cString: strerror(errno)))")
    }

    @Test("N2 + N3 : un gros interpréteur installé (plus que le plafond de copie) est reconnu par sa copie et son lien en dur ; au-delà du plafond épinglé, par son seul inode")
    func grosInterpreteurInstalle() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let ailleurs = try BancPlugin(); defer { ailleurs.nettoyer() }
        let d = banc.racine.path
        /// `extrait` : la phrase d'un interpréteur de la liste (« seules … passent » pour un shebang), jamais celle d'un exécutable
        /// libre du dossier (« aucun argument »).
        func refuse(_ argv: [String], _ liste: [LancementIdentifiable.Famille.Installe], extrait: String = "option d'interpréteur",
                    ligne: SourceLocation = #_sourceLocation) {
            guard case .failure(let e) = LancementIdentifiable.identifier(argv: argv, dossier: d, installes: { liste }) else {
                Issue.record("« \(argv) » aurait dû être refusé : une copie d'interpréteur n'est pas un exécutable libre", sourceLocation: ligne); return
            }
            #expect(e.phrase.contains(extrait), "« \(e.phrase) »", sourceLocation: ligne)
        }
        func installe(_ chemin: String) -> LancementIdentifiable.Famille.Installe {
            .init(chemin: chemin, reconnu: .init(famille: .python, nomObligatoire: nil))
        }
        // 70 Mo : entre le plafond de copie (64) et le plafond épinglé (256). L'empreinte d'une copie se calcule sous le second :
        // sous le premier, le sha256 échouerait et la copie repasserait pour un exécutable libre (`-m foo` revient).
        let moyen = ailleurs.racine.appendingPathComponent("python3.70").path
        try machOCreux(moyen, taille: 70 * 1024 * 1024)
        #expect(70 * 1024 * 1024 > EmpreintesPlugin.fichierMax && 70 * 1024 * 1024 <= EmpreintesPlugin.epingleMax)
        let copie = d + "/copie70"
        try FileManager.default.copyItem(atPath: moyen, toPath: copie)
        refuse([copie, "-m", "foo"], [installe(moyen)])
        let dur70 = d + "/dur70"
        #expect(link(moyen, dur70) == 0, "lien en dur impossible : \(String(cString: strerror(errno)))")
        refuse([dur70, "-m", "foo"], [installe(moyen)])
        // Au-delà du plafond épinglé : la copie ne peut plus être hachée (elle reste un exécutable libre, et l'empreinte dira
        // « trop gros »), mais le LIEN EN DUR se reconnaît à l'inode, sans lire un octet : il n'a pas besoin du sha256.
        let enorme = ailleurs.racine.appendingPathComponent("python3.300").path
        try machOCreux(enorme, taille: EmpreintesPlugin.epingleMax + 1)
        let dur300 = d + "/dur300"
        #expect(link(enorme, dur300) == 0, "lien en dur impossible : \(String(cString: strerror(errno)))")
        // Un interpréteur installé d'une AUTRE taille passe d'abord : sans le tri par la taille, on hacherait le lien en dur
        // (trop gros : échec) et on abandonnerait la recherche avant d'avoir regardé l'installé suivant, qui est le bon.
        let petit = ailleurs.racine.appendingPathComponent("python3.1").path
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: petit)
        refuse([dur300, "-m", "foo"], [installe(petit), installe(enorme)])
        refuse([try scriptA("sb-dur300", shebang: dur300 + " -m", dans: banc)], [installe(petit), installe(enorme)], extrait: "seules")
    }

    @Test("N2 : une copie d'un interpréteur installé HORS du dossier du plugin n'est pas approuvable comme interpréteur de shebang")
    func copieHorsDuDossier() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let ailleurs = try BancPlugin(); defer { ailleurs.nettoyer() }
        let d = banc.racine.path
        let installe = ailleurs.racine.appendingPathComponent("python3.99").path
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: installe)
        let liste = [LancementIdentifiable.Famille.Installe(chemin: installe, reconnu: .init(famille: .python, nomObligatoire: nil))]
        // Une copie octet pour octet, mais d'un autre dossier : ni de la liste fermée, ni du dossier du plugin. Seuls les fichiers
        // du dossier sont empreints et copiés : l'étendre à un fichier d'ailleurs rouvrirait « n'importe quel exécutable ».
        let hors = ailleurs.racine.appendingPathComponent("copie-hors").path
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: hors)
        let script = try scriptA("sb-hors", shebang: hors, dans: banc)
        guard case .failure(let e) = LancementIdentifiable.identifier(argv: [script], dossier: d, installes: { liste }) else {
            Issue.record("le shebang vers une copie hors du dossier aurait dû être refusé"); return
        }
        #expect(e.phrase.contains("ni de la liste fermée"), "« \(e.phrase) »")
        // Même copie DANS le dossier : reconnue, donc approuvable à son tour (le témoin positif de la règle).
        let dedans = try natif("dedans", dans: banc)
        let ok = try scriptA("sb-dedans", shebang: dedans, dans: banc)
        #expect(throws: Never.self) { _ = try LancementIdentifiable.identifier(argv: [ok], dossier: d, installes: { liste }).get() }
    }

    @Test("N1 : un pyvenv.cfg à côté d'un shell, perl, ruby ou node n'est pas un venv : seul Python lit ce fichier")
    func pyvenvSansEffetSurLesAutresFamilles() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let d = banc.racine.path
        try fm.createDirectory(atPath: d + "/sous/bin", withIntermediateDirectories: true)
        try "x\n".write(toFile: d + "/sous/pyvenv.cfg", atomically: true, encoding: .utf8)
        for (nom, reel) in [("sh", "/bin/sh"), ("perl", "/usr/bin/perl")] where fm.isExecutableFile(atPath: reel) {
            let programme = d + "/sous/bin/" + nom
            try fm.createSymbolicLink(atPath: programme, withDestinationPath: reel)
            let script = nom == "perl" ? "a.pl" : "run.sh"
            if nom == "sh" { try "true\n".write(toFile: d + "/run.sh", atomically: true, encoding: .utf8) }
            accepte([programme, script], [reel, d + "/" + script], dossier: d)
            // Par shebang aussi : `#!{dossier}/sous/bin/sh`.
            let sb = try scriptA("sb-" + nom, shebang: programme, dans: banc)
            accepte([sb], [sb, reel], dossier: d)
        }
    }

    @Test("N1 : un exécutable natif du dossier derrière un lien vers un venv est refusé (le pyvenv.cfg se cherche aussi à côté du realpath)")
    func natifDerriereUnLienVersUnVenv() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let py = try natif("venv/bin/python3", dans: banc)
        let via = try lien("py", vers: py, dans: banc)
        accepte([via, "--version"], [via], dossier: d)                              // sans pyvenv.cfg : un natif du dossier, passe
        try "home = /x\n".write(toFile: d + "/venv/pyvenv.cfg", atomically: true, encoding: .utf8)
        // Le lien est dans le dossier du plugin, sans pyvenv.cfg chez lui ni au-dessus ; il mène dans un venv.
        refus([via, "--version"], "pyvenv.cfg", dossier: d)
        refus([try scriptA("run-via", shebang: via, dans: banc)], "pyvenv.cfg", dossier: d)
    }

    // MARK: Contre-revue de 4c174d4, N1bis — un interpréteur se lance par son chemin RÉEL, jamais par celui que le plugin a écrit
    //
    // Le relecteur : `{dossier}/bin/python3` (un lien vers le Python de Homebrew), `{dossier}/bin/python3._pth` et une bibliothèque
    // standard au nom de `lib/python3.15` dont `encodings/__init__.py` est modifié. CPython lit `<chemin écrit>._pth`, y prend sa
    // bibliothèque, et le fichier modifié tourne : du code qu'aucune empreinte ne couvre. Le remède : l'interpréteur INSTALLÉ est
    // lancé par son realpath (`argv[0]` réécrit, la clé de l'empreinte et l'épingle sont ce realpath), comme l'interpréteur d'un
    // shebang qui n'écrit pas son realpath ; plus, en ceinture, `<exécutable>._pth` et `pybuilddir.txt` sont refusés comme `pyvenv.cfg`.

    /// Le montage du relecteur, avec le vrai Python de Homebrew : `bin/python3` (lien), `bin/python3._pth`, et `bin/lib/<python3.X>` :
    /// un lien vers chaque entrée de la vraie bibliothèque standard, sauf `encodings`, COPIÉ, dont le `__init__.py` écrit `temoin`
    /// avant tout autre code (`posix` seul : à ce stade du démarrage, `open` n'existe pas encore). Rend le chemin du lien.
    private func montagePth(dans banc: BancPlugin, temoin: String) throws -> String {
        let fm = FileManager.default
        let reel = try #require(LancementIdentifiable.cibleDe("/opt/homebrew/bin/python3"))
        let nom = (reel as NSString).lastPathComponent                                   // python3.15
        let version = ((reel as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let standard = version + "/lib/" + nom
        let lib = banc.racine.appendingPathComponent("bin/lib/" + nom, isDirectory: true)
        try fm.createDirectory(at: lib, withIntermediateDirectories: true)
        for entree in try fm.contentsOfDirectory(atPath: standard) where entree != "encodings" {
            try fm.createSymbolicLink(atPath: lib.path + "/" + entree, withDestinationPath: standard + "/" + entree)
        }
        try fm.copyItem(atPath: standard + "/encodings", toPath: lib.path + "/encodings")
        let init_ = lib.appendingPathComponent("encodings/__init__.py")
        let original = try String(contentsOf: init_, encoding: .utf8)
        try ("import posix\nposix.write(posix.open('\(temoin)', posix.O_WRONLY|posix.O_CREAT, 0o644), b'ran')\n" + original)
            .write(to: init_, atomically: true, encoding: .utf8)
        let lien = banc.racine.appendingPathComponent("bin/python3").path
        try fm.createSymbolicLink(atPath: lien, withDestinationPath: "/opt/homebrew/bin/python3")
        try "lib/\(nom)\nlib/\(nom)/lib-dynload\n".write(toFile: lien + "._pth", atomically: true, encoding: .utf8)
        return lien
    }

    /// Lance `programme` comme le Dashboard lance un plugin : env réduit à PATH + HOME, dossier du plugin en répertoire de travail.
    private func lancerPython(_ programme: String, _ arguments: [String], dans banc: BancPlugin) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: programme)
        p.arguments = arguments
        p.currentDirectoryURL = banc.racine
        p.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        return p.terminationStatus
    }

    /// La preuve que la menace est RÉELLE et que le remède la ferme, avec le vrai Python de Homebrew (sans lui, rien à prouver ici) :
    /// par le lien, le `._pth` voisin tourne sous `-I -E` ; par le realpath, il ne tourne pas ; et la grammaire refuse le montage.
    @Test("N1bis : le <lien>._pth voisin tourne vraiment sous -I -E, il ne tourne pas quand on lance le realpath, et la grammaire refuse ce montage",
          .enabled(if: homebrewPythonMontable))
    func lePthVoisinDUnLienTourneVraiment() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let temoin = d + "/PTH-RAN"
        let lien = try montagePth(dans: banc, temoin: temoin)
        let reel = try #require(LancementIdentifiable.cibleDe("/opt/homebrew/bin/python3"))
        // Le lancement du relecteur, par le lien : le témoin est écrit avant le moindre code du script (qui n'écrit rien).
        #expect(try lancerPython(lien, ["-I", "-E", d + "/script.py"], dans: banc) == 0)
        #expect(FileManager.default.fileExists(atPath: temoin), "le ._pth voisin ne s'est pas exécuté : le témoin ne prouve plus rien")
        // Le même montage, l'interpréteur lancé par son realpath (ce que fait désormais le lanceur) : le ._pth du LIEN n'est pas lu.
        try FileManager.default.removeItem(atPath: temoin)
        #expect(try lancerPython(reel, ["-I", "-E", d + "/script.py"], dans: banc) == 0)
        #expect(!FileManager.default.fileExists(atPath: temoin), "lancé par son realpath, Python a quand même lu le ._pth du lien")
        // Et la ceinture : ce montage n'est jamais approuvable, en forme B comme par shebang (avec ou sans option).
        refus([lien, "-I", "-E", "script.py"], "._pth", dossier: d)
        refus([lien, "script.py"], "python3._pth", dossier: d)
        refus([try scriptA("run-pth", shebang: lien, dans: banc)], "._pth", dossier: d)
        refus([try scriptA("run-pth-i", shebang: lien + " -I", dans: banc)], "._pth", dossier: d)
        // Témoin positif : le même lien SANS son ._pth passe, et ce qu'on empreint est le realpath.
        try FileManager.default.removeItem(atPath: lien + "._pth")
        accepte([lien, "script.py"], [reel, d + "/script.py"], dossier: d)
    }

    @Test("N1bis, point 1 : un interpréteur nommé par un lien du dossier est jugé, empreint et épinglé sous son chemin RÉEL, qui remplace argv[0]")
    func interpreteurSousSonRealpath() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let runner = try lien("runner", vers: "/bin/sh", dans: banc)
        let racine = banc.racine.appendingPathComponent("instantanes")
        let attendu = FichierEnJeu(chemin: "/bin/sh", role: .interpreteur, emplacements: [.init(index: 0, programme: true)])
        // Le jugement : la clé est le chemin réel de l'interpréteur installé, plus le lien.
        let jugement = try LancementIdentifiable.identifier(argv: [runner, "script.py"], dossier: d).get()
        #expect(jugement.first == attendu, "le lien du dossier est encore la clé de l'empreinte : \(jugement)")
        // Le lancement : argv[0] devient ce chemin réel (un lien se lit au nom du chemin ÉCRIT, jamais au sien), le script reste copié.
        let prep = try InstantanesPlugins.preparer(identification: jugement, argv: [runner, "script.py"], dossier: d, racine: racine)
        defer { if let prive = prep.dossierPrive { InstantanesPlugins.nettoyer(prive) } }
        #expect(prep.argv[0] == "/bin/sh", "argv[0] garde le chemin écrit : \(prep.argv)")
        #expect(prep.argv[1].hasPrefix(racine.path) && prep.argv[1].hasSuffix("/script.py"), "le script n'est plus la copie : \(prep.argv)")
        #expect(prep.fichiers["/bin/sh"] != nil && prep.fichiers[runner] == nil, "l'empreinte est encore au nom du lien : \(prep.fichiers.keys)")
        #expect(prep.epingles.contains { $0.chemin == "/bin/sh" } && !prep.epingles.contains { $0.chemin == runner },
                "l'épingle est encore au nom du lien : \(prep.epingles.map(\.chemin))")
        // Témoin positif : l'interpréteur écrit sous son chemin réel est inchangé (même clé, même argv[0]).
        accepte(["/bin/sh", "script.py"], ["/bin/sh", d + "/script.py"], dossier: d)
        let direct = try LancementIdentifiable.identifier(argv: ["/bin/sh", "script.py"], dossier: d).get()
        #expect(direct.first == attendu)
    }

    /// Le témoin RÉEL de bash : `$BASH` est le chemin sous lequel bash a été lancé (un lien du dossier le dit, `/bin/bash` aussi).
    @Test("N1bis, point 1 : lancé pour de vrai, bash dit /bin/bash, pas le lien du dossier ; lancé par le lien, il dit le lien (le témoin discrimine)")
    func bashDitSonCheminReel() throws {
        let p = try PluginInstalle(transport: ["type": "exec", "argv": ["{dossier}/bin/runner", "script.sh"]]); defer { p.nettoyer() }
        let lien = p.dossier.path + "/bin/runner"
        try FileManager.default.createDirectory(atPath: p.dossier.path + "/bin", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: lien, withDestinationPath: "/bin/bash")
        let script = p.dossier.path + "/script.sh"
        try "printf '%s' \"$BASH\"\n".write(toFile: script, atomically: true, encoding: .utf8)
        // Le témoin lui-même : lancé PAR LE LIEN (ce que faisait le lanceur avant), bash dit le chemin du lien.
        let ancien = ProcessusPlugin.lancer(p.banc.parametres([lien, script]))
        #expect(ancien.fin == .sortie(0))
        #expect(String(decoding: ancien.stdout, as: UTF8.self) == lien, "le témoin ne distingue plus le lien du chemin réel")
        try p.approuver()
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        defer { a.nettoyer() }
        #expect(a.parametres.argv[0] == "/bin/bash", "argv[0] garde le lien : \(a.parametres.argv)")
        let r = ProcessusPlugin.lancer(a.parametres)
        #expect(r.fin == .sortie(0))
        #expect(String(decoding: r.stdout, as: UTF8.self) == "/bin/bash", "bash n'a pas été lancé par son chemin réel")
    }

    @Test("N1bis, point 2 : le shebang d'un interpréteur écrit autrement que par son chemin réel est lancé explicitement, avec son option ; celui qui l'écrit tel quel reste au noyau")
    func shebangLanceParLeRealpath() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let d = banc.racine.path
        let runner = try lien("runner", vers: "/bin/sh", dans: banc)
        /// L'interpréteur du jugement d'un script (le script est le premier fichier).
        func interpreteur(_ shebang: String, _ nom: String) throws -> FichierEnJeu {
            let script = try scriptA(nom, shebang: shebang, dans: banc)
            let jugement = try LancementIdentifiable.identifier(argv: [script], dossier: d).get()
            return try #require(jugement.first { $0.role == .interpreteur }, "pas d'interpréteur dans \(jugement)")
        }
        // Le chemin réel écrit tel quel : au noyau, comme avant.
        #expect(try interpreteur("/bin/sh", "s-reel") == FichierEnJeu(chemin: "/bin/sh", role: .interpreteur, emplacements: []))
        #expect(try interpreteur("/bin/sh -e", "s-reel-e").avantLeScript == nil)
        // Un lien du dossier, un `..`, une option de la liste blanche : lancés explicitement par le chemin réel.
        let viaLien = try interpreteur(runner, "s-lien")
        #expect(viaLien.chemin == "/bin/sh" && viaLien.avantLeScript == [], "\(viaLien)")
        #expect(try interpreteur("/bin/../bin/sh", "s-pp").avantLeScript == [])
        let avecOption = try interpreteur(runner + " -e", "s-lien-e")
        #expect(avecOption.chemin == "/bin/sh" && avecOption.avantLeScript == ["-e"], "\(avecOption)")
        // Le lanceur : `[interpréteur réel] [option] script args…`, le script étant la COPIE.
        let script = try scriptA("s-prep", shebang: runner + " -e", dans: banc)
        let racine = banc.racine.appendingPathComponent("instantanes")
        let jugement = try LancementIdentifiable.identifier(argv: [script, "arg"], dossier: d).get()
        let prep = try InstantanesPlugins.preparer(identification: jugement, argv: [script, "arg"], dossier: d, racine: racine)
        defer { if let prive = prep.dossierPrive { InstantanesPlugins.nettoyer(prive) } }
        try #require(prep.argv.count == 4, "\(prep.argv)")                       // un indice hors limites tuerait tout le lot d'essais
        #expect(Array(prep.argv.prefix(2)) == ["/bin/sh", "-e"], "\(prep.argv)")
        #expect(prep.argv[2].hasPrefix(racine.path) && prep.argv[2].hasSuffix("/s-prep") && prep.argv[3] == "arg", "\(prep.argv)")
        #expect(prep.epingles.contains { $0.chemin == "/bin/sh" }, "l'interpréteur n'est pas épinglé : \(prep.epingles.map(\.chemin))")
        // Le shebang littéral ne change pas le lancement : argv[0] reste le script copié.
        let litteral = try scriptA("s-lit", shebang: "/bin/sh", dans: banc)
        let j2 = try LancementIdentifiable.identifier(argv: [litteral], dossier: d).get()
        let p2 = try InstantanesPlugins.preparer(identification: j2, argv: [litteral], dossier: d, racine: racine)
        defer { if let prive = p2.dossierPrive { InstantanesPlugins.nettoyer(prive) } }
        #expect(p2.argv.count == 1 && p2.argv[0].hasSuffix("/s-lit"), "\(p2.argv)")
    }

    @Test("N1bis, point 2 : lancé pour de vrai, un script dont le shebang est un lien vers bash voit /bin/bash, avec son option")
    func shebangParUnLienDitLeCheminReel() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        let lien = p.dossier.path + "/bin/runner"
        try FileManager.default.createDirectory(atPath: p.dossier.path + "/bin", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: lien, withDestinationPath: "/bin/bash")
        let run = p.dossier.appendingPathComponent("run.sh")
        // Écriture NON atomique : le mode 0755 du script (donné par PluginInstalle) est gardé.
        try "#!\(lien) -e\nprintf '%s' \"$BASH\"\n".write(to: run, atomically: false, encoding: .utf8)
        // Le témoin : le noyau lancerait `{lien} -e script`, et bash dirait le lien.
        let ancien = ProcessusPlugin.lancer(p.banc.parametres([run.path]))
        #expect(ancien.fin == .sortie(0))
        #expect(String(decoding: ancien.stdout, as: UTF8.self) == lien, "le témoin ne distingue plus le lien du chemin réel")
        try p.approuver()
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        defer { a.nettoyer() }
        #expect(Array(a.parametres.argv.prefix(2)) == ["/bin/bash", "-e"], "\(a.parametres.argv)")
        let r = ProcessusPlugin.lancer(a.parametres)
        #expect(r.fin == .sortie(0))
        #expect(String(decoding: r.stdout, as: UTF8.self) == "/bin/bash", "le shebang n'a pas été lancé par le chemin réel")
    }

    @Test("N1bis, point 3 : une copie d'interpréteur du dossier, jugée en forme B, est lancée par l'interpréteur INSTALLÉ (la copie n'est ni lancée ni épinglée)")
    func copieLanceeParLInstalle() throws {
        let p = try PluginInstalle(transport: ["type": "exec", "argv": ["{dossier}/outil", "run.sh"]]); defer { p.nettoyer() }
        let copie = p.dossier.path + "/outil"
        try FileManager.default.copyItem(atPath: "/bin/sh", toPath: copie)
        try p.approuver()
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        defer { a.nettoyer() }
        #expect(a.parametres.argv[0] == "/bin/sh", "la copie du dossier est encore lancée : \(a.parametres.argv)")
        #expect(a.parametres.epingles.contains { $0.chemin == "/bin/sh" } && !a.parametres.epingles.contains { $0.chemin == copie },
                "l'épingle est au nom de la copie : \(a.parametres.epingles.map(\.chemin))")
        // Lancée pour de vrai : le noyau tue une copie d'un binaire d'Apple (AMFI) ; l'interpréteur installé, lui, répond.
        let r = ProcessusPlugin.lancer(a.parametres)
        #expect(r.fin == .sortie(0), "\(r.fin)")
        #expect(String(decoding: r.stdout, as: UTF8.self) == #"{"x":1}"#)
        #expect(FileManager.default.fileExists(atPath: p.temoin.path), "le script approuvé n'a pas tourné")
    }

    @Test("N1bis, point 3 : le lien en dur et la copie octet pour octet d'un interpréteur installé sont jugés ET lancés sous l'installé, nu comme par shebang ; la copie modifiée reste elle-même")
    func copieEtLienEnDurSousLInstalle() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let ailleurs = try BancPlugin(); defer { ailleurs.nettoyer() }
        let d = banc.racine.path
        let fm = FileManager.default
        let installe = ailleurs.racine.appendingPathComponent("python3.99").path
        try fm.copyItem(atPath: "/usr/bin/true", toPath: installe)
        let liste = [LancementIdentifiable.Famille.Installe(chemin: installe, reconnu: .init(famille: .python, nomObligatoire: nil))]
        func juge(_ argv: [String]) throws -> [FichierEnJeu] { try LancementIdentifiable.identifier(argv: argv, dossier: d, installes: { liste }).get() }
        let attendu = FichierEnJeu(chemin: installe, role: .interpreteur, emplacements: [.init(index: 0, programme: true)])
        let dur = d + "/dur"
        #expect(link(installe, dur) == 0, "lien en dur impossible : \(String(cString: strerror(errno)))")
        let copie = try natif("copie", dans: banc)
        for (nom, chemin) in [("lien en dur", dur), ("copie", copie)] {
            #expect(try juge([chemin, "script.py"]).first == attendu, "\(nom) : l'installé n'est pas la clé")
            // Par shebang : l'installé est lancé EXPLICITEMENT (le noyau lancerait la copie), avec l'option de la liste blanche.
            let nu = try scriptA("sb-" + nom.replacingOccurrences(of: " ", with: "-"), shebang: chemin, dans: banc)
            let sb = try #require(try juge([nu]).first { $0.role == .interpreteur })
            #expect(sb.chemin == installe && sb.avantLeScript == [], "\(nom) : \(sb)")
            let avecOption = try scriptA("sbi-" + nom.replacingOccurrences(of: " ", with: "-"), shebang: chemin + " -I", dans: banc)
            #expect(try #require(try juge([avecOption]).first { $0.role == .interpreteur }).avantLeScript == ["-I"])
        }
        // La copie MODIFIÉE (limite dite, N2 LOW) reste un exécutable du dossier : sa clé est son propre chemin, forme A.
        let modifiee = try natif("modifiee", dans: banc)
        let h = try FileHandle(forUpdating: URL(fileURLWithPath: modifiee))
        try h.seekToEnd(); let fin = try h.offset(); try h.seek(toOffset: fin - 1)
        let dernier = try #require(try h.read(upToCount: 1)?.first)
        try h.seek(toOffset: fin - 1); try h.write(contentsOf: Data([dernier &+ 1])); try h.close()
        #expect(try juge([modifiee, "-m", "foo"]) == [FichierEnJeu(chemin: modifiee, role: .fichier, emplacements: [.init(index: 0, programme: true)])])
    }

    @Test("N1bis, point 3 : un lien du dossier vers le natif d'un interpréteur installé (copie) mène aussi à l'installé")
    func lienVersUneCopie() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let ailleurs = try BancPlugin(); defer { ailleurs.nettoyer() }
        let d = banc.racine.path
        let installe = ailleurs.racine.appendingPathComponent("python3.99").path
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: installe)
        let liste = [LancementIdentifiable.Famille.Installe(chemin: installe, reconnu: .init(famille: .python, nomObligatoire: nil))]
        let copie = try natif("copie", dans: banc)
        let via = try lien("via", vers: copie, dans: banc)
        let jugement = try LancementIdentifiable.identifier(argv: [via, "script.py"], dossier: d, installes: { liste }).get()
        #expect(jugement.first?.chemin == installe, "\(jugement)")
        #expect(jugement.first?.emplacements == [.init(index: 0, programme: true)])
    }

    @Test("N1bis, point 4 : un <exécutable>._pth ou un pybuilddir.txt voisin est refusé comme un pyvenv.cfg, en forme B, par shebang et pour un natif du dossier")
    func pthEtPybuilddirRefuses() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let d = banc.racine.path
        try fm.createDirectory(atPath: d + "/bin", withIntermediateDirectories: true)
        let py = try lien("bin/python3", vers: "/usr/bin/python3", dans: banc)
        func pose(_ chemin: String) throws { try "x\n".write(toFile: chemin, atomically: true, encoding: .utf8) }
        func retire(_ chemin: String) throws { try fm.removeItem(atPath: chemin) }
        /// Le même montage doit être refusé de toutes les façons de le lancer.
        func toutesLesFacons(_ programme: String, _ extrait: String, nu: Bool = false, ligne: SourceLocation = #_sourceLocation) throws {
            refus(nu ? [programme, "--version"] : [programme, "script.py"], extrait, dossier: d, ligne: ligne)
            refus([programme, "-I", "-E", "script.py"], extrait, dossier: d, ligne: ligne)
            refus([try scriptA("sb-" + UUID().uuidString, shebang: programme, dans: banc)], extrait, dossier: d, ligne: ligne)
            refus([try scriptA("sbi-" + UUID().uuidString, shebang: programme + " -I", dans: banc)], extrait, dossier: d, ligne: ligne)
        }
        // Témoin positif : sans fichier voisin, le lien passe, jugé sous son realpath.
        accepte([py, "script.py"], ["/usr/bin/python3", d + "/script.py"], dossier: d)

        // `python3._pth` à côté du lien : refusé, et la phrase le NOMME.
        try pose(py + "._pth")
        try toutesLesFacons(py, "python3._pth")
        try retire(py + "._pth")
        // Un lien PENDANT nommé python3._pth : `lstat` le voit, le refus tient.
        try fm.createSymbolicLink(atPath: py + "._pth", withDestinationPath: "/nonexistent/x")
        try toutesLesFacons(py, "python3._pth")
        try retire(py + "._pth")

        // `pybuilddir.txt` dans le dossier de l'interpréteur.
        try pose(d + "/bin/pybuilddir.txt")
        try toutesLesFacons(py, "pybuilddir.txt")
        try retire(d + "/bin/pybuilddir.txt")
        // Un lien PENDANT nommé pybuilddir.txt : `lstat` le voit aussi (banc : `stat` seul laissait passer, mutant Q16).
        try fm.createSymbolicLink(atPath: d + "/bin/pybuilddir.txt", withDestinationPath: "/nonexistent/x")
        try toutesLesFacons(py, "pybuilddir.txt")
        try retire(d + "/bin/pybuilddir.txt")

        // Un natif du dossier (un Python d'un éditeur inconnu de la liste, copié) : lancé tel quel, il lit les mêmes fichiers.
        let natifPy = try natif("natif/bin/python3", dans: banc)
        accepte([natifPy, "--version"], [natifPy], dossier: d)
        try pose(natifPy + "._pth")
        try toutesLesFacons(natifPy, "._pth", nu: true)
        try retire(natifPy + "._pth")
        try pose(d + "/natif/bin/pybuilddir.txt")
        try toutesLesFacons(natifPy, "pybuilddir.txt", nu: true)
        try retire(d + "/natif/bin/pybuilddir.txt")

        // À côté du REALPATH, pas seulement du chemin écrit : un lien du dossier vers ce natif.
        let via = try lien("via", vers: natifPy, dans: banc)
        accepte([via, "--version"], [via], dossier: d)
        try pose(natifPy + "._pth")
        try toutesLesFacons(via, "._pth", nu: true)
        try retire(natifPy + "._pth")
        accepte([natifPy, "--version"], [natifPy], dossier: d)
    }

    @Test("N1bis, point 4 : seul le nom EXACT `<chemin écrit>._pth` compte (CPython ne lit pas les autres), et seul Python lit ces fichiers : shells, perl, ruby, node ne sont pas touchés")
    func pthSeulLeNomExactEtSeulPython() throws {
        let banc = try plugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let d = banc.racine.path
        try fm.createDirectory(atPath: d + "/bin", withIntermediateDirectories: true)
        let py = try lien("bin/python3", vers: "/usr/bin/python3", dans: banc)
        func pose(_ chemin: String) throws { try "x\n".write(toFile: chemin, atomically: true, encoding: .utf8) }
        // Sondé avec CPython 3.15.2 de Homebrew : `python3.15._pth`, `python._pth`, `Python._pth` à côté d'un lien `python3` ne sont
        // pas lus. Le refus ne s'étend pas à ce que Python ne lit pas (sinon il refuserait des plugins sains pour rien).
        for autre in ["python3.15._pth", "python._pth", "Python._pth", "python3._pth.bak", "._pth"] {
            let chemin = d + "/bin/" + autre
            try pose(chemin)
            accepte([py, "script.py"], ["/usr/bin/python3", d + "/script.py"], dossier: d)
            try fm.removeItem(atPath: chemin)
        }
        // Un `._pth` d'un AUTRE dossier (le parent de bin/) n'est pas à côté de l'interpréteur.
        try pose(d + "/python3._pth")
        accepte([py, "script.py"], ["/usr/bin/python3", d + "/script.py"], dossier: d)
        try fm.removeItem(atPath: d + "/python3._pth")
        // Les autres familles : aucun fichier de démarrage implicite (sonde `autresFamillesSansFichierDeDemarrage`), pas de refus.
        for (nom, reel) in [("sh", "/bin/sh"), ("bash", "/bin/bash"), ("perl", "/usr/bin/perl")] where fm.isExecutableFile(atPath: reel) {
            let programme = try lien("bin/" + nom, vers: reel, dans: banc)
            try pose(programme + "._pth"); try pose(d + "/bin/pybuilddir.txt")
            let script = nom == "perl" ? "a.pl" : "run.sh"
            if nom != "perl" { try "true\n".write(toFile: d + "/run.sh", atomically: true, encoding: .utf8) }
            accepte([programme, script], [reel, d + "/" + script], dossier: d)
            accepte([try scriptA("sb-" + nom, shebang: programme, dans: banc)], [d + "/sb-" + nom, reel], dossier: d)
            try fm.removeItem(atPath: programme + "._pth"); try fm.removeItem(atPath: d + "/bin/pybuilddir.txt")
        }
    }

    @Test("N1bis, point 4 : pthAutour et pybuilddirAutour cherchent à côté de CHAQUE écriture du chemin (écrit, clé, realpath)")
    func pthAutourChaqueEcriture() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let fm = FileManager.default
        let d = banc.racine.path
        for sous in ["a", "b", "c"] { try fm.createDirectory(atPath: d + "/" + sous, withIntermediateDirectories: true) }
        let ecritures = [d + "/a/py", d + "/b/py", d + "/c/py"]          // écrit, clé, realpath
        #expect(LancementIdentifiable.pthAutour(ecritures) == nil)
        #expect(LancementIdentifiable.pybuilddirAutour(ecritures) == nil)
        #expect(LancementIdentifiable.demarragePythonAutour(ecritures, nom: "py") == nil)
        for sous in ["a", "b", "c"] {
            let pth = d + "/" + sous + "/py._pth"
            try "x\n".write(toFile: pth, atomically: true, encoding: .utf8)
            #expect(LancementIdentifiable.pthAutour(ecritures) == pth, "le ._pth de \(sous) n'est pas vu")
            #expect(LancementIdentifiable.demarragePythonAutour(ecritures, nom: "py")?.contains("py._pth") == true)
            try fm.removeItem(atPath: pth)
            let build = d + "/" + sous + "/pybuilddir.txt"
            try "x\n".write(toFile: build, atomically: true, encoding: .utf8)
            #expect(LancementIdentifiable.pybuilddirAutour(ecritures) == build, "le pybuilddir.txt de \(sous) n'est pas vu")
            #expect(LancementIdentifiable.demarragePythonAutour(ecritures, nom: "py")?.contains("pybuilddir.txt") == true)
            try fm.removeItem(atPath: build)
        }
    }
}

/// Le Python de Homebrew existe ET sa bibliothèque standard est à l'endroit attendu (`<cadre>/lib/python3.X`) : de quoi monter
/// le `._pth` du relecteur pour de vrai. Sinon la preuve réelle est sautée (les refus se testent sans lui).
private let homebrewPythonMontable: Bool = {
    guard FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3"),
          let reel = LancementIdentifiable.cibleDe("/opt/homebrew/bin/python3") else { return false }
    let nom = (reel as NSString).lastPathComponent
    let version = ((reel as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
    var estDossier: ObjCBool = false
    return nom.hasPrefix("python3.")
        && FileManager.default.fileExists(atPath: version + "/lib/" + nom + "/encodings", isDirectory: &estDossier) && estDossier.boolValue
}()
