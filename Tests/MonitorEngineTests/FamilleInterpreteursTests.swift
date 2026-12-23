// FamilleInterpreteursTests.swift
//
// La liste FERMÉE des interpréteurs (forme B de la grammaire des lancements) et la lecture d'un shebang, en tests PURS :
// aucun plugin, aucun lancement. Revue indépendante du 12/11 de 5841944 : la grammaire se juge sur le REALPATH, jamais
// sur un nom ; chaque chemin réel est écrit ici, ceux qui passent et ceux qui doivent être refusés (php, java, nvm,
// pyenv, conda, python3.13t, pypy, un lien non résolu), pour qu'élargir la liste soit un geste voulu, jamais un effet de bord.

import Foundation
import Testing
@testable import MonitorEngine

@Suite("Plugins : la liste fermée des interpréteurs et le shebang", .serialized)
struct FamilleInterpreteursTests {

    private typealias Famille = LancementIdentifiable.Famille

    // MARK: Les chemins réels de la liste

    private static let acceptes: [(realpath: String, famille: Famille)] = [
        ("/bin/sh", .shell), ("/bin/bash", .shell), ("/bin/zsh", .shell),
        ("/usr/bin/python3", .python), ("/usr/bin/perl", .perl), ("/usr/bin/ruby", .ruby), ("/usr/local/bin/node", .node),
        // Homebrew, Apple silicon et Intel : le CELLAR (le lien `bin/python3` n'est pas un realpath).
        ("/opt/homebrew/Cellar/node/22.1.0/bin/node", .node), ("/opt/homebrew/Cellar/node@22/22.1.0/bin/node", .node),
        ("/usr/local/Cellar/node/22.1.0/bin/node", .node),
        ("/opt/homebrew/Cellar/perl/5.40.0/bin/perl", .perl), ("/opt/homebrew/Cellar/ruby/3.3.0/bin/ruby", .ruby),
        ("/opt/homebrew/Cellar/bash/5.2.37/bin/bash", .shell), ("/opt/homebrew/Cellar/zsh/5.9/bin/zsh", .shell),
        ("/opt/homebrew/Cellar/python@3.12/3.12.4/bin/python3.12", .python),
        ("/opt/homebrew/Cellar/python@3.12/3.12.4/bin/python3", .python),
        ("/opt/homebrew/Cellar/python@3.12/3.12.4/Frameworks/Python.framework/Versions/3.12/bin/python3.12", .python),
        ("/usr/local/Cellar/python@3.11/3.11.9/bin/python3.11", .python),
        // python.org, Command Line Tools, Xcode.
        ("/Library/Frameworks/Python.framework/Versions/3.12/bin/python3", .python),
        ("/Library/Frameworks/Python.framework/Versions/3.12/bin/python3.12", .python),
        ("/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework/Versions/3.9/bin/python3.9", .python),
        ("/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/bin/python3", .python),
    ]

    @Test("la liste fermée : chaque chemin réel écrit est reconnu, avec sa famille")
    func reconnus() {
        for (chemin, famille) in Self.acceptes {
            #expect(Famille.reconnaitre(realpath: chemin)?.famille == famille, "« \(chemin) » devrait être de la famille \(famille)")
        }
    }

    private static let refuses: [String] = [
        // Les autres interpréteurs et lanceurs : hors de la liste, un plugin les appelle depuis un script du dossier.
        "/usr/bin/php", "/usr/bin/osascript", "/usr/bin/env", "/usr/bin/arch", "/usr/bin/xcrun", "/usr/bin/nohup", "/usr/bin/true",
        "/usr/bin/java", "/usr/bin/lua", "/bin/dash", "/bin/ksh", "/bin/csh", "/bin/tcsh", "/usr/bin/ssh", "/usr/bin/open",
        // Des NOMS, pas des chemins réels : le lien de Homebrew n'est pas sa cible.
        "/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/opt/homebrew/bin/node", "/usr/bin/python", "/usr/bin/python3.9",
        // Thread libre, pypy, autre exécutable d'une formule de la liste, autre dossier d'une formule.
        "/opt/homebrew/Cellar/python@3.13/3.13.1/bin/python3.13t", "/Library/Frameworks/Python.framework/Versions/3.13/bin/python3.13t",
        "/opt/homebrew/Cellar/pypy3/7.3.17/bin/pypy3", "/opt/homebrew/Cellar/python@3.12/3.12.4/bin/pip3",
        "/opt/homebrew/Cellar/node/22.1.0/bin/npm", "/opt/homebrew/Cellar/node/22.1.0/lib/node", "/opt/homebrew/Cellar/openssl@3/3.3/bin/openssl",
        "/opt/homebrew/Cellar/perl/5.40.0/bin/cpan", "/opt/homebrew/Cellar/ruby/3.3.0/bin/gem",
        // Gestionnaires de versions et distributions : le dossier de la personne n'est pas une liste fermée.
        "/Users/exemple/x/.nvm/versions/node/v22.1.0/bin/node", "/Users/exemple/x/.pyenv/versions/3.12.4/bin/python3", "/Users/exemple/x/miniconda3/bin/python3",
        "/Users/exemple/x/.local/share/mise/installs/python/3.12/bin/python3", "/Applications/Python 3.12/bin/python3",
        // Des chemins mal formés : jamais approuvés par un suffixe qui ressemble.
        "", "bin/sh", "/usr/bin/python3/", "/usr/bin/python3/x", "/bin/sh/x", "/usr/bin/../bin/python3", "/usr/bin/./perl",
        "/Library/Frameworks/Python.framework/Versions//bin/python3", "/Library/Frameworks/Python.framework/Versions/../bin/python3",
        "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3/extra", "/Library/Frameworks/Python.framework/Versions/.3/bin/python3",
        "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3.12t", "/Library/Frameworks/Python.framework/Versions/3.12/bin/python3.",
        "/opt/homebrew/Cellar/node/22.1.0/bin/node/x", "/opt/homebrew/Cellar/node@/22.1.0/bin/node", "/opt/homebrew/Cellar/node//bin/node",
        "/opt/homebrew/Cellar/python@3./3.12/bin/python3", "/opt/homebrew/Cellar/python@3.x/3.12/bin/python3",
        "/tmp/Cellar/node/22.1.0/bin/node", "/home/opt/homebrew/Cellar/node/22.1.0/bin/node",
    ]

    @Test("la liste fermée : tout le reste est refusé (autres interpréteurs, noms de liens, gestionnaires de versions, chemins mal formés)")
    func refusees() {
        for chemin in Self.refuses {
            #expect(Famille.reconnaitre(realpath: chemin) == nil, "« \(chemin) » ne devrait pas être de la liste")
        }
    }

    @Test("seul le shim d'Xcode (/usr/bin/python3) exige le nom sous lequel on l'appelle")
    func nomObligatoire() {
        #expect(Famille.reconnaitre(realpath: "/usr/bin/python3")?.nomObligatoire == "python3")
        for (chemin, _) in Self.acceptes where chemin != "/usr/bin/python3" {
            #expect(Famille.reconnaitre(realpath: chemin)?.nomObligatoire == nil, "« \(chemin) »")
        }
    }

    @Test("la liste blanche d'options : des drapeaux EXACTS sans valeur, jamais de code en ligne ni de chargement ni de chemin")
    func optionsInoffensives() {
        #expect(Famille.shell.optionsInoffensives == ["-e", "-u", "-x", "-f"])
        #expect(Famille.python.optionsInoffensives == ["-u", "-B", "-I", "-E", "-s", "-S"])
        #expect(Famille.perl.optionsInoffensives == ["-w", "-T"])
        #expect(Famille.ruby.optionsInoffensives == ["-w"])
        #expect(Famille.node.optionsInoffensives == ["--no-warnings", "--no-deprecation"])
        // Les lettres qui exécutent, chargent ou changent où l'on cherche, par famille : aucune n'est dans sa liste.
        let dangereuses: [Famille: Set<String>] = [
            .shell: ["-c", "-s", "-i", "-l", "-o", "-O", "--rcfile", "--init-file"],
            .python: ["-c", "-m", "-W", "-X", "-i", "-V", "-x", "-q", "-O", "-OO", "-P", "-d", "-v", "-b", "-R"],
            .perl: ["-e", "-E", "-M", "-m", "-I", "-x", "-i", "-n", "-p", "-a", "-F", "-l", "-s", "-C", "-d", "-D", "-V", "-S", "-u"],
            .ruby: ["-e", "-r", "-I", "-x", "-C", "-i", "-n", "-p", "-a", "-F", "-l", "-s", "-S", "-K", "-E", "-W", "-W:no-deprecated"],
            .node: ["-e", "-p", "-r", "--eval", "--print", "--require", "--import", "--loader", "--experimental-loader", "--run",
                    "--env-file", "--inspect", "--input-type", "--title"],
        ]
        for (famille, interdites) in dangereuses {
            #expect(famille.optionsInoffensives.isDisjoint(with: interdites), "\(famille) : \(famille.optionsInoffensives.intersection(interdites))")
        }
    }

    // MARK: Un shebang, lu comme le noyau le lit

    private func lire(_ octets: [UInt8]) throws -> LancementIdentifiable.LigneShebang {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let url = banc.racine.appendingPathComponent("s")
        try Data(octets).write(to: url)
        return LancementIdentifiable.lireShebang(url.path)
    }

    private func lire(_ texte: String) throws -> LancementIdentifiable.LigneShebang { try lire(Array(texte.utf8)) }

    @Test("un shebang bien formé : l'interpréteur, au plus un argument, espaces ou tabulations")
    func shebangBienForme() throws {
        #expect(try lire("#!/bin/sh\necho x\n") == .interpreteur(chemin: "/bin/sh", reste: []))
        #expect(try lire("#!/bin/sh -e\n") == .interpreteur(chemin: "/bin/sh", reste: ["-e"]))
        #expect(try lire("#!  /bin/sh\t-e  \n") == .interpreteur(chemin: "/bin/sh", reste: ["-e"]), "espaces et tabulations de part et d'autre")
        #expect(try lire("#!/usr/bin/env python3\n") == .interpreteur(chemin: "/usr/bin/env", reste: ["python3"]),
                "la lecture rend ce qui est écrit ; c'est le jugement qui refuse env")
        #expect(try lire("#!/bin/sh") == .malForme(raison: "aucune fin de ligne dans les 512 premiers octets, le noyau ne le lancerait pas"),
                "sans fin de ligne le noyau refuse de lancer (constaté)")
    }

    @Test("un shebang ambigu est refusé avec sa raison : #, octet nul, deux arguments, vide, absent, trop long, pas un shebang")
    func shebangAmbigu() throws {
        func raison(_ l: LancementIdentifiable.LigneShebang) -> String {
            if case .malForme(let r) = l { return r }
            return "ACCEPTÉ : \(l)"
        }
        #expect(raison(try lire("#!/bin/sh -e -u\n")).contains("plusieurs arguments"))
        #expect(raison(try lire("#!/bin/sh -e -u -x\n")).contains("plusieurs arguments"))
        #expect(raison(try lire("#!/bin/sh # commentaire\n")).contains("#"))
        #expect(raison(try lire("#!/bin/sh#x\n")).contains("#"))
        #expect(raison(try lire([0x23, 0x21, 0x2F, 0x62, 0x69, 0x6E, 0x2F, 0x73, 0x68, 0x00, 0x20, 0x78, 0x0A])).contains("octet nul"))
        #expect(raison(try lire("#!\n")).contains("aucun interpréteur"))
        #expect(raison(try lire("#!   \t \n")).contains("aucun interpréteur"))
        #expect(raison(try lire("echo bonjour\n")).contains("ne commence pas par #!"))
        #expect(raison(try lire("")).contains("ne commence pas par #!"))
        #expect(raison(try lire("#")).contains("ne commence pas par #!"))
        // 600 octets avant le premier retour à la ligne : le noyau ne lit que les 512 premiers, il refuse de lancer.
        #expect(raison(try lire("#!/bin/sh" + String(repeating: " ", count: 600) + "\n")).contains("aucune fin de ligne"))
        // Témoin positif à la limite : la ligne de 510 caractères qui finit avant le 512e octet est lue.
        let limite = "#!/bin/sh" + String(repeating: " ", count: 510 - 9) + "\n"
        #expect(try lire(limite) == .interpreteur(chemin: "/bin/sh", reste: []))
        #expect(LancementIdentifiable.lireShebang("/nulle/part/absent") == .malForme(raison: "le fichier ne se lit pas"))
    }

    @Test("un shebang en CRLF désigne « /bin/sh\\r » : l'interpréteur est introuvable, le plugin n'est pas approuvable")
    func shebangEnCRLF() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let script = banc.racine.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\r\necho x\r\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        #expect(throws: ErreurEmpreinte.introuvable("/bin/sh\r")) {
            _ = try EmpreintesPlugin.calculer(octetsManifeste: Data("m".utf8), transportResolu: .exec(argv: [script.path]),
                                              dossier: banc.racine.path)
        }
    }
}
