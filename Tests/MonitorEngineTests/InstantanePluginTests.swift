// InstantanePluginTests.swift
//
// Re-revue Codex du 12/11 (HIGH, TOCTOU) : « le fichier empreint est refermé, puis le lancement est différé sur une
// queue GCD ; `posix_spawn` utilise ensuite les chemins originaux. Remplacer le script, l'exécutable ou une cible de
// symlink entre ces étapes fait exécuter des octets non approuvés. L'interpréteur ouvre lui-même son script encore
// plus tard. »
//
// Chaque test REJOUE ce contournement : le plugin est approuvé, `autoriser` rend le droit de lancer (c'est le
// moment de la vérification), un geste remplace le fichier (le « pirate »), PUIS `ProcessusPlugin.lancer` part avec
// les paramètres autorisés (c'est le moment du spawn). Le pirate écrit un témoin `pirate` dans le dossier du
// plugin et répond « pirate » : s'il tourne, les deux sont là. Ce qui doit tourner, ce sont les octets approuvés,
// qui écrivent `lance` et répondent `{"x":1}`.
//
// Sans l'instantané privé, chacun de ces tests est ROUGE (le pirate tourne) ; avec lui, ils sont verts.

import Foundation
import Testing
@testable import MonitorEngine

/// Le pirate : un script qui prouve qu'il a tourné.
private let pirate = "#!/bin/sh\ntouch pirate; printf pirate\n"

/// Autorise (le moment de la vérification), laisse agir `entre` (le contournement), puis lance les paramètres
/// autorisés (le moment du spawn). `autoriser` et `lancer` ne sont séparés que par `entre` : c'est la fenêtre que le
/// jeton, la file GCD et l'ouverture du script par l'interpréteur ouvrent dans le lancement réel.
private func autoriserPuisLancer(_ p: PluginInstalle, entre: (LancementAutorise) throws -> Void) throws -> ResultatProcessusPlugin {
    let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
    defer { a.nettoyer() }
    try entre(a)
    return ProcessusPlugin.lancer(a.parametres)
}

/// Remplace `url` par un AUTRE fichier (nouvel inode), comme le ferait un `mv` ou une écriture atomique.
private func remplacer(_ url: URL, par contenu: String, mode: Int = 0o755) throws {
    let neuf = url.deletingLastPathComponent().appendingPathComponent(".neuf-\(UUID().uuidString)")
    try contenu.write(to: neuf, atomically: false, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: neuf.path)
    guard rename(neuf.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
}

/// Réécrit `url` SUR PLACE (même inode), comme un `>` du shell.
private func reecrire(_ url: URL, par contenu: String) throws {
    let f = try FileHandle(forWritingTo: url)
    defer { try? f.close() }
    try f.truncate(atOffset: 0)
    try f.write(contentsOf: Data(contenu.utf8))
}

private func existe(_ url: URL, _ nom: String) -> Bool {
    FileManager.default.fileExists(atPath: url.appendingPathComponent(nom).path)
}

@Suite("Plugins : les octets vérifiés sont les octets lancés (TOCTOU)", .serialized)
struct InstantanePluginTests {

    private func attenduApprouve(_ r: ResultatProcessusPlugin, _ p: PluginInstalle, _ contexte: String) {
        #expect(r.fin == .sortie(0), "« \(contexte) » : le lancement n'a pas abouti : \(r.fin)")
        #expect(String(decoding: r.stdout, as: UTF8.self) == #"{"x":1}"#, "« \(contexte) » : ce ne sont pas les octets approuvés qui ont répondu")
        #expect(!existe(p.dossier, "pirate"), "« \(contexte) » : le pirate a tourné")
        #expect(existe(p.dossier, "lance"), "« \(contexte) » : le programme approuvé n'a pas tourné")
    }

    // MARK: Le programme

    @Test("témoin positif : sans contournement, le plugin autorisé tourne par sa copie et répond")
    func sansContournement() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        attenduApprouve(try autoriserPuisLancer(p) { _ in }, p, "rien ne change")
    }

    @Test("revue Codex HIGH TOCTOU : l'exécutable est REMPLACÉ (nouvel inode) entre la vérification et le spawn")
    func programmeRemplace() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let r = try autoriserPuisLancer(p) { _ in try remplacer(p.dossier.appendingPathComponent("run.sh"), par: pirate) }
        attenduApprouve(r, p, "programme remplacé")
    }

    @Test("revue Codex HIGH TOCTOU : l'exécutable est RÉÉCRIT SUR PLACE (même inode) entre la vérification et le spawn")
    func programmeReecritSurPlace() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let r = try autoriserPuisLancer(p) { _ in try reecrire(p.dossier.appendingPathComponent("run.sh"), par: pirate) }
        attenduApprouve(r, p, "programme réécrit sur place")
    }

    @Test("revue Codex HIGH TOCTOU : la CIBLE d'un lien symbolique est changée entre la vérification et le spawn")
    func cibleDeLienChangee() throws {
        let p = try PluginInstalle(transport: ["type": "exec", "argv": ["{dossier}/lien.sh"]]); defer { p.nettoyer() }
        let ok = p.dossier.appendingPathComponent("ok.sh"), lien = p.dossier.appendingPathComponent("lien.sh")
        try remplacer(ok, par: "#!/bin/sh\ntouch lance; printf '{\"x\":1}'\n")
        try remplacer(p.dossier.appendingPathComponent("mauvais.sh"), par: pirate)
        try FileManager.default.createSymbolicLink(atPath: lien.path, withDestinationPath: "ok.sh")
        try p.approuver()
        let r = try autoriserPuisLancer(p) { _ in
            try FileManager.default.removeItem(at: lien)
            try FileManager.default.createSymbolicLink(atPath: lien.path, withDestinationPath: "mauvais.sh")
        }
        attenduApprouve(r, p, "cible du lien changée")
    }

    // MARK: Le script de l'interpréteur

    @Test("revue Codex HIGH TOCTOU : le SCRIPT d'un interpréteur est remplacé avant que l'interpréteur l'ouvre")
    func scriptDInterpreteurRemplace() throws {
        let p = try installerPython(["script.py"]); defer { p.nettoyer() }
        try p.approuver()
        let r = try autoriserPuisLancer(p) { _ in
            try remplacer(p.dossier.appendingPathComponent("script.py"), par: "touch pirate; printf pirate\n", mode: 0o644)
        }
        attenduApprouve(r, p, "script remplacé")
    }

    @Test("revue Codex HIGH TOCTOU : le SCRIPT d'un interpréteur est réécrit sur place avant que l'interpréteur l'ouvre")
    func scriptDInterpreteurReecrit() throws {
        let p = try installerPython(["script.py"]); defer { p.nettoyer() }
        try p.approuver()
        let r = try autoriserPuisLancer(p) { _ in
            try reecrire(p.dossier.appendingPathComponent("script.py"), par: "touch pirate; printf pirate\n")
        }
        attenduApprouve(r, p, "script réécrit")
    }

    // MARK: Entre le premier verdict et la copie

    @Test("revue Codex HIGH TOCTOU : le programme est remplacé ENTRE le premier verdict (par chemin) et la copie : le verdict des octets copiés refuse")
    func remplaceEntreLePremierVerdictEtLaCopie() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        // Témoin positif : la couture est branchée mais ne change rien, le plugin est autorisé.
        var appels = 0
        p.registre.apresLePremierVerdict = { appels += 1 }
        let temoin = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path)
        #expect((try? temoin.get()) != nil, "sans contournement, le plugin n'est pas autorisé : \(temoin)")
        try? temoin.get().nettoyer()
        #expect(appels == 1, "la couture d'essai n'est pas jouée : le test ne prouve rien")

        // Le contournement : le premier verdict (par chemin) a passé, le pirate prend la place AVANT la copie.
        p.registre.apresLePremierVerdict = {
            try? remplacer(p.dossier.appendingPathComponent("run.sh"), par: pirate)
        }
        let r = p.registre.autoriser(p.decouvert, home: p.banc.racine.path)
        guard case .failure(let refus) = r else {
            Issue.record("le pirate copié a été autorisé : le verdict des octets copiés ne juge pas")
            try? r.get().nettoyer()
            return
        }
        guard case .etat(let etat) = refus else { Issue.record("refus d'une autre nature : \(refus)"); return }
        #expect(!etat.lancable)
        #expect(!existe(p.dossier, "pirate"))
        #expect(p.instantanesPresents.isEmpty, "le refus a laissé un instantané : \(p.instantanesPresents)")
    }

    @Test("une option de la liste blanche avant le script ne le déplace pas : le script reste copié, l'option reste un mot")
    func scriptApresUneOptionDeLaListeBlanche() throws {
        let p = try installerPython(["-e", "script.py"]); defer { p.nettoyer() }
        try p.approuver()
        let r = try autoriserPuisLancer(p) { a in
            #expect(a.parametres.argv[1] == "-e", "l'option a été réécrite")
            #expect(a.parametres.argv[2] != p.dossier.path + "/script.py", "le script n'a pas été copié")
            try remplacer(p.dossier.appendingPathComponent("script.py"), par: "touch pirate; printf pirate\n", mode: 0o644)
        }
        attenduApprouve(r, p, "script derrière une option de la liste blanche, remplacé")
    }

    @Test("un argument libre, même du nom d'un fichier, n'est NI copié NI réécrit : le programme reçoit le mot du manifeste (constat 6)")
    func argumentLibreIntact() throws {
        let p = try PluginInstalle(argvApresProgramme: ["disk", "--config=conf.json"], script: #"touch lance; printf '{"x":1}'"#)
        defer { p.nettoyer() }
        try Data("{}".utf8).write(to: p.dossier.appendingPathComponent("disk"))
        try Data("{}".utf8).write(to: p.dossier.appendingPathComponent("conf.json"))
        try p.approuver()
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        defer { a.nettoyer() }
        #expect(Array(a.parametres.argv.dropFirst()) == ["disk", "--config=conf.json"], "un argument libre a été réécrit : \(a.parametres.argv)")
        #expect(!a.parametres.epingles.contains { $0.chemin.hasSuffix("/disk") || $0.chemin.hasSuffix("/conf.json") },
                "un argument libre est épinglé comme un fichier")
        #expect(a.parametres.argv[0] != p.dossier.path + "/run.sh", "le programme n'a pas été copié")
    }

    // MARK: Ce qui ne se copie pas est épinglé

    @Test("le lien du dossier vers l'interpréteur n'est plus lancé : remplacé après la vérification, c'est l'interpréteur installé, par son chemin réel, qui part (N1bis)")
    func lienDInterpreteurRemplace() throws {
        let p = try installerPython(["script.py"]); defer { p.nettoyer() }          // `py3/python3` est un lien vers /bin/sh
        try p.approuver()
        let r = try autoriserPuisLancer(p) { a in
            #expect(a.parametres.argv[0] == "/bin/sh", "argv[0] garde le lien du dossier : \(a.parametres.argv)")
            try remplacer(p.dossier.appendingPathComponent("py3/python3"), par: pirate)
        }
        // Avant N1bis le lien était épinglé et lancé : le remplacer arrêtait le lancement. Il n'est plus ni l'un ni l'autre, et
        // le pirate qui prend sa place ne tourne pas : ce sont les octets approuvés (`/bin/sh` + le script) qui répondent.
        attenduApprouve(r, p, "lien d'interpréteur remplacé")
    }

    @Test("l'interpréteur INSTALLÉ n'est pas copié mais épinglé : remplacé après la vérification, rien ne part")
    func interpreteurInstalleRemplace() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let ailleurs = try BancPlugin(); defer { ailleurs.nettoyer() }
        // Un faux « interpréteur installé » : hors du dossier du plugin, il passe la main à /bin/sh (on ne peut pas remplacer le vrai).
        let faux = try ailleurs.script("faux-interpreteur", #"exec /bin/sh "$@""#)
        let script = try banc.script("s.sh", #"touch lance; printf '{"x":1}'"#)
        let identification = [
            FichierEnJeu(chemin: faux, role: .interpreteur, emplacements: [.init(index: 0, programme: true)]),
            FichierEnJeu(chemin: script, role: .fichier, emplacements: [.init(index: 1, programme: false)]),
        ]
        // `argv[0]` écrit par le plugin (un lien du dossier qui n'existe même pas) : il est réécrit vers l'interpréteur installé.
        let prep = try InstantanesPlugins.preparer(identification: identification, argv: [banc.racine.path + "/py3", "s.sh"],
                                                   dossier: banc.racine.path, racine: banc.racine.appendingPathComponent("instantanes"))
        defer { if let prive = prep.dossierPrive { InstantanesPlugins.nettoyer(prive) } }
        #expect(prep.argv[0] == faux, "argv[0] n'est pas l'interpréteur installé : \(prep.argv)")
        let parametres = ParametresProcessusPlugin(argv: prep.argv, dossier: banc.racine.path,
                                                   environnement: ProcessusBorne.environnementFixe(home: NSHomeDirectory()),
                                                   delai: 5, epingles: prep.epingles)
        // Témoin positif : sans contournement, les octets approuvés tournent.
        let sain = ProcessusPlugin.lancer(parametres)
        #expect(sain.fin == .sortie(0), "\(sain.fin)")
        #expect(String(decoding: sain.stdout, as: UTF8.self) == #"{"x":1}"#)
        #expect(existe(banc.racine, "lance"))
        // Le contournement : l'interpréteur installé est remplacé avant le spawn.
        try remplacer(URL(fileURLWithPath: faux), par: pirate)
        let r = ProcessusPlugin.lancer(parametres)
        guard case .lancementImpossible(let phrase) = r.fin else { Issue.record("l'interpréteur remplacé a pu partir : \(r.fin)"); return }
        #expect(phrase.contains("faux-interpreteur"), "la phrase ne nomme pas le fichier : \(phrase)")
        #expect(r.pid == nil)
        #expect(!existe(banc.racine, "pirate"), "l'interpréteur remplacé a tourné")
    }

    @Test("la copie elle-même est épinglée : remplacée avant le spawn, rien ne part")
    func copieRemplacee() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let r = try autoriserPuisLancer(p) { a in
            try remplacer(URL(fileURLWithPath: a.parametres.argv[0]), par: pirate)
        }
        guard case .lancementImpossible = r.fin else { Issue.record("la copie remplacée a pu partir : \(r.fin)"); return }
        #expect(!existe(p.dossier, "pirate"), "la copie remplacée a tourné")
    }

    @Test("un interpréteur du système (que le noyau tuerait s'il était copié) est lancé en place, épinglé ; son script est copié")
    func interpreteurSystemeEnPlace() throws {
        let p = try PluginInstalle(transport: ["type": "exec", "argv": ["/usr/bin/perl", "script.pl"]]); defer { p.nettoyer() }
        try Data(#"open(my $f, ">", "lance"); close($f); print '{"x":1}';"#.utf8).write(to: p.dossier.appendingPathComponent("script.pl"))
        try p.approuver()
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        defer { a.nettoyer() }
        #expect(a.parametres.argv[0] == "/usr/bin/perl", "un interpréteur système a été réécrit : il serait tué (AMFI) s'il était copié")
        #expect(a.parametres.argv[1] != p.dossier.path + "/script.pl", "le script n'a pas été copié")
        #expect(a.parametres.epingles.contains { $0.chemin == "/usr/bin/perl" }, "l'interpréteur n'est pas épinglé")
        let r = ProcessusPlugin.lancer(a.parametres)
        attenduApprouve(r, p, "interpréteur système en place")
    }

    @Test("l'interpréteur d'un shebang (/bin/sh) est épinglé, jamais copié : le programme du dossier tourne par sa copie")
    func interpreteurDeShebangEpingle() throws {
        let p = try PluginInstalle(); defer { p.nettoyer() }
        try p.approuver()
        let a = try p.registre.autoriser(p.decouvert, home: p.banc.racine.path).get()
        defer { a.nettoyer() }
        #expect(a.parametres.epingles.contains { $0.chemin == "/bin/sh" }, "l'interpréteur du shebang n'est pas épinglé")
        #expect(a.parametres.argv[0].hasPrefix(p.racineInstantanes.path), "le programme du dossier n'est pas lancé par sa copie")
    }

    // Un script du dossier que la personne ne peut pas modifier (un plugin installé dans un arbre qui n'est pas à elle) ne
    // se copie pas, il s'épingle ; son chemin dans `argv` est alors réécrit vers son chemin RÉEL, pour qu'un lien du dossier
    // ne puisse plus le détourner. La grammaire ne sort jamais de ce cas dans le banc (un arbre non modifiable ne se
    // fabrique pas sans être root) : on joue `preparer` avec l'identification que la grammaire rendrait.
    @Test("un script ÉPINGLÉ (jamais copié) est réécrit vers son chemin réel : un lien du dossier ne peut plus le détourner")
    func scriptEpingleReecritVersSonCheminReel() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let lien = banc.racine.appendingPathComponent("script.pl").path
        try FileManager.default.createSymbolicLink(atPath: lien, withDestinationPath: "/usr/bin/true")
        let reel = URL(fileURLWithPath: "/usr/bin/true").resolvingSymlinksInPath().path
        #expect(!InstantanesPlugins.modifiableParLUtilisateur(lien), "la prémisse : le fichier que le lien désigne n'est pas modifiable")
        let identification = [
            FichierEnJeu(chemin: "/usr/bin/perl", role: .interpreteur, emplacements: [.init(index: 0, programme: true)]),
            FichierEnJeu(chemin: lien, role: .fichier, emplacements: [.init(index: 1, programme: false)]),
        ]
        let p = try InstantanesPlugins.preparer(identification: identification, argv: ["/usr/bin/perl", lien, "libre"],
                                                dossier: banc.racine.path,
                                                racine: banc.racine.appendingPathComponent("instantanes", isDirectory: true))
        defer { if let d = p.dossierPrive { InstantanesPlugins.nettoyer(d) } }
        #expect(p.argv == ["/usr/bin/perl", reel, "libre"], "le script épinglé garde le chemin écrit (le lien) : \(p.argv)")
        #expect(p.dossierPrive == nil, "un fichier épinglé a été copié")
        #expect(p.epingles.contains { $0.chemin == lien }, "le script n'est pas épinglé")
    }

    // MARK: Ce que la copie garde

    @Test("les voisins du programme restent visibles depuis la copie : `$(dirname \"$0\")/donnees.txt` lit l'original")
    func voisinsVisibles() throws {
        let p = try PluginInstalle(script: #"touch lance; cat "$(dirname "$0")/donnees.txt""#); defer { p.nettoyer() }
        try Data("voisin".utf8).write(to: p.dossier.appendingPathComponent("donnees.txt"))
        try p.approuver()
        let r = try autoriserPuisLancer(p) { _ in }
        #expect(r.fin == .sortie(0))
        #expect(String(decoding: r.stdout, as: UTF8.self) == "voisin", "le voisin n'est pas visible depuis la copie")
    }
}
