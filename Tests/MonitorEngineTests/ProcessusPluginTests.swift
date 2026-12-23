// ProcessusPluginTests.swift
//
// Le lanceur de plugins `exec` face à de FAUX plugins écrits ici (scripts et petits programmes système) :
// chaque limite a son test ET son témoin positif — le cas voisin qui doit passer —, sinon un test qui échoue
// toujours (ou qui ne regarde rien) passerait pour une garde.

import Darwin
import Foundation
import Testing
@testable import MonitorEngine

/// Un dossier de travail jetable et la fabrique de faux plugins.
struct BancPlugin {
    let racine: URL

    init() throws {
        racine = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("plugin-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true)
    }

    func nettoyer() { try? FileManager.default.removeItem(at: racine) }

    /// Écrit un script `#!/bin/sh` exécutable et rend son chemin.
    @discardableResult
    func script(_ nom: String, _ corps: String, mode: Int = 0o755) throws -> String {
        let url = racine.appendingPathComponent(nom)
        try ("#!/bin/sh\n" + corps + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        return url.path
    }

    func parametres(_ argv: [String], delai: TimeInterval = 5, grace: TimeInterval = 1,
                    sortieMax: Int = ParametresProcessusPlugin.sortieMaxParDefaut,
                    entree: Data? = nil) -> ParametresProcessusPlugin {
        ParametresProcessusPlugin(argv: argv, dossier: racine.path,
                                  environnement: ProcessusBorne.environnementFixe(home: NSHomeDirectory()),
                                  delai: delai, grace: grace, sortieMax: sortieMax, entree: entree)
    }

    func lancer(_ argv: [String], delai: TimeInterval = 5, grace: TimeInterval = 1,
                sortieMax: Int = ParametresProcessusPlugin.sortieMaxParDefaut,
                entree: Data? = nil) -> ResultatProcessusPlugin {
        ProcessusPlugin.lancer(parametres(argv, delai: delai, grace: grace, sortieMax: sortieMax, entree: entree))
    }
}

/// Le numéro existe-t-il encore (zombie compris) ?
private func vivant(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno != ESRCH }

/// Attend jusqu'à `secondes` que `pid` disparaisse (un petit-fils tué est réclamé par launchd, pas instantanément).
private func disparait(_ pid: Int32, secondes: Double = 3) -> Bool {
    let fin = Date().addingTimeInterval(secondes)
    while Date() < fin {
        if !vivant(pid) { return true }
        usleep(20_000)
    }
    return !vivant(pid)
}

@Suite("Plugins exec : le lanceur", .serialized)
struct ProcessusPluginTests {

    // MARK: Sortie normale

    @Test("un plugin qui répond : sortie, code 0, rien d'autre")
    func sortieNormale() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let p = try banc.script("ok", #"printf '{"a":1}'"#)
        let r = banc.lancer([p])
        #expect(r.fin == .sortie(0))
        #expect(String(decoding: r.stdout, as: UTF8.self) == #"{"a":1}"#)
        #expect(r.stderr.isEmpty)
        #expect(r.duree < 3)
    }

    @Test("le code de sortie et la sortie d'erreur remontent")
    func codeDeSortie() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let p = try banc.script("ko", "echo boom >&2; exit 3")
        let r = banc.lancer([p])
        #expect(r.fin == .sortie(3))
        #expect(String(decoding: r.stderr, as: UTF8.self) == "boom\n")
    }

    @Test("un plugin qui plante : le signal est dit, ce n'est pas un code de sortie")
    func signalDuPlugin() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let r = banc.lancer([try banc.script("plante", "kill -9 $$")])
        #expect(r.fin == .signal(9))
    }

    // MARK: Argv, jamais un shell

    @Test("les arguments sont littéraux : aucun shell ne les interprète")
    func argumentsLitteraux() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let piege = banc.racine.appendingPathComponent("piege-cree").path
        let argument = "$(touch \(piege)); `touch \(piege)`; a  b *"
        let r = banc.lancer(["/bin/echo", argument])
        #expect(r.fin == .sortie(0))
        #expect(String(decoding: r.stdout, as: UTF8.self) == argument + "\n")
        #expect(!FileManager.default.fileExists(atPath: piege))
    }

    @Test("un programme sans chemin absolu n'est jamais lancé : ni cherché dans le PATH, ni trouvé dans le dossier du plugin")
    func pasDeRechercheDansLePath() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let r = banc.lancer(["sleep", "0"])
        guard case .lancementImpossible = r.fin else { Issue.record("attendu : lancement impossible, obtenu \(r.fin)"); return }
        #expect(r.pid == nil)
        // Le piège est ailleurs que le PATH : le fils change de dossier AVANT l'exec, donc un chemin relatif serait
        // résolu DANS le dossier du plugin, et « ./local » partirait sans que personne n'ait écrit un chemin absolu à
        // l'approbation. Le script laisse un témoin sur le disque : sans lui, un lancement raté par ailleurs
        // (ENOENT) ressemblerait à un refus.
        let temoin = banc.racine.appendingPathComponent("local-a-tourne").path
        let local = try banc.script("local", "touch \(temoin)\nprintf lance")
        for relatif in ["local", "./local"] {
            let rel = banc.lancer([relatif])
            guard case .lancementImpossible = rel.fin else { Issue.record("\(relatif) : attendu lancement impossible, obtenu \(rel.fin)"); continue }
            #expect(rel.pid == nil, "\(relatif) : un processus a été créé")
            #expect(!FileManager.default.fileExists(atPath: temoin), "\(relatif) : le script du dossier a tourné")
        }
        // Témoin positif : le même script par son chemin absolu part, et laisse son témoin.
        let abs = banc.lancer([local])
        #expect(abs.fin == .sortie(0))
        #expect(FileManager.default.fileExists(atPath: temoin), "témoin : le script absolu devait tourner")
        // Témoin positif : le même programme système par son chemin absolu part.
        #expect(banc.lancer(["/bin/sleep", "0"]).fin == .sortie(0))
    }

    @Test("un programme absent ou non exécutable : lancement impossible, avec sa raison")
    func lancementImpossible() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        guard case .lancementImpossible(let absent) = banc.lancer(["/nonexistent/prog"]).fin else {
            Issue.record("attendu : lancement impossible"); return
        }
        #expect(absent.contains("/nonexistent/prog"))
        let sansDroit = try banc.script("sans-droit", "exit 0", mode: 0o644)
        guard case .lancementImpossible = banc.lancer([sansDroit]).fin else { Issue.record("644 : attendu impossible"); return }
        // Témoin : le même fichier, rendu exécutable, part.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sansDroit)
        #expect(banc.lancer([sansDroit]).fin == .sortie(0))
    }

    // MARK: Environnement, stdin, dossier, descripteurs

    @Test("l'environnement est PATH + HOME, rien d'autre")
    func environnementExact() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let nom = "PLUGIN_TEST_SECRET_\(getpid())"
        setenv(nom, "ne-doit-pas-passer", 1); defer { unsetenv(nom) }
        // Témoin : la variable est bien dans NOTRE environnement.
        #expect(ProcessInfo.processInfo.environment[nom] != nil)
        let r = banc.lancer(["/usr/bin/env"])
        #expect(r.fin == .sortie(0))
        let lignes = String(decoding: r.stdout, as: UTF8.self).split(separator: "\n").map(String.init).sorted()
        let attendu = ProcessusBorne.environnementFixe(home: NSHomeDirectory()).map { "\($0.key)=\($0.value)" }.sorted()
        #expect(lignes == attendu)
        #expect(!String(decoding: r.stdout, as: UTF8.self).contains("ne-doit-pas-passer"))
    }

    @Test("sans configuration (schéma 1), stdin est /dev/null : ouvert et vide, jamais fermé ni hérité")
    func stdinFerme() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        // `POSIX_SPAWN_CLOEXEC_DEFAULT` ferme tout ce qui n'a pas d'action explicite, le descripteur 0 compris : sans
        // l'ouverture de /dev/null, le plugin n'hérite PAS notre entrée, il n'a simplement plus de descripteur 0, et
        // `read` rend la fin du fichier comme sur /dev/null. Le test « la lecture rend la fin » ne voit pas la
        // différence ; or un descripteur 0 fermé est un piège : le premier fichier que le plugin ouvre PREND le numéro 0
        // et devient « son entrée » pour tout programme qu'il lance ensuite. On vérifie donc les deux : le descripteur 0
        // est ouvert, et il est vide. (`[ -e /dev/fd/0 ]` : `(: <&0)` réussit même sur un descripteur fermé avec le
        // bash 3.2 de macOS, qui ouvre le script sur le numéro libre ; `/dev/fd/0` interroge le descripteur lui-même.)
        let p = try banc.script("lit", """
        if [ -e /dev/fd/0 ]; then echo ouvert; else echo ferme; fi
        read x
        echo "fin:$?"
        """)
        let r = banc.lancer([p], delai: 3)
        #expect(r.fin == .sortie(0), "bloqué sur stdin : \(r.fin)")
        #expect(String(decoding: r.stdout, as: UTF8.self) == "ouvert\nfin:1\n", "stdin : \(String(decoding: r.stdout, as: UTF8.self))")
        // Témoin : le détecteur voit bien un descripteur fermé (sinon « ouvert » ne prouverait rien).
        let ferme = try banc.script("ferme", "if [ -e /dev/fd/0 ]; then echo ouvert; else echo ferme; fi")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", "exec \(ferme) <&-"]
        let tube = Pipe()
        proc.standardOutput = tube
        try proc.run(); proc.waitUntilExit()
        #expect(String(decoding: tube.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == "ferme\n",
                "témoin : le détecteur doit voir un stdin fermé")
    }

    // V1 §1.1 : la configuration d'un exemplaire de schéma 2 arrive sur stdin. Le tube est REMPLI puis FERMÉ avant le
    // lancement : le plugin lit sa configuration puis la fin du fichier, et ne peut jamais bloquer notre processus.

    @Test("la configuration arrive sur stdin, suivie de la fin du fichier, sans rien d'autre")
    func stdinPorteLaConfiguration() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let p = try banc.script("lit", """
        if [ -e /dev/fd/0 ]; then echo ouvert; else echo ferme; fi
        read ligne
        echo "ligne:$ligne"
        read suite
        echo "fin:$?"
        """)
        let config = #"{"exemplaire":"salon","reglages":{"adresse":"nas.local:8123"},"schema":2}"#
        let r = banc.lancer([p], delai: 3, entree: Data((config + "\n").utf8))
        #expect(r.fin == .sortie(0), "bloqué sur stdin : \(r.fin)")
        #expect(String(decoding: r.stdout, as: UTF8.self) == "ouvert\nligne:\(config)\nfin:1\n",
                "stdin : \(String(decoding: r.stdout, as: UTF8.self))")
        // Témoin : sans configuration, le MÊME script lit /dev/null (la ligne est vide), la garde « stdin fermé » reste.
        let sans = banc.lancer([p], delai: 3)
        #expect(String(decoding: sans.stdout, as: UTF8.self) == "ouvert\nligne:\nfin:1\n")
    }

    @Test("une configuration trop grosse est refusée avant le lancement : le plugin n'est pas lancé")
    func stdinTropGrosRefuse() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let marque = banc.racine.appendingPathComponent("lance")
        let p = try banc.script("trace", "echo x > '\(marque.path)'")
        let limite = Data(repeating: 0x61, count: ExemplairePlugin.entreeMax)
        // Témoin : exactement la borne passe (et le plugin se lance).
        let ok = banc.lancer([p], delai: 3, entree: limite)
        #expect(ok.fin == .sortie(0), "la borne exacte doit passer : \(ok.fin)")
        #expect(FileManager.default.fileExists(atPath: marque.path))
        try FileManager.default.removeItem(at: marque)
        // Un octet de plus : refusé, rien n'est lancé.
        let trop = banc.lancer([p], delai: 3, entree: Data(repeating: 0x61, count: ExemplairePlugin.entreeMax + 1))
        guard case .lancementImpossible(let raison) = trop.fin else { Issue.record("attendu : lancement impossible, vu \(trop.fin)"); return }
        #expect(raison.contains("octets"))
        #expect(!FileManager.default.fileExists(atPath: marque.path), "un plugin refusé ne doit pas avoir tourné")
    }

    @Test("un plugin qui ne lit pas sa configuration ne bloque pas le Dashboard")
    func stdinNonLuNeBloquePas() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let p = try banc.script("ignore", #"printf '{"ok":1}'"#)
        let r = banc.lancer([p], delai: 3, entree: Data(repeating: 0x20, count: ExemplairePlugin.entreeMax))
        #expect(r.fin == .sortie(0))
        #expect(String(decoding: r.stdout, as: UTF8.self) == #"{"ok":1}"#)
    }

    @Test("le répertoire de travail est le dossier du plugin")
    func repertoireDeTravail() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let r = banc.lancer(["/bin/pwd"])
        let lu = String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(URL(fileURLWithPath: lu).resolvingSymlinksInPath().path == banc.racine.resolvingSymlinksInPath().path)
    }

    @Test("le fils n'hérite d'aucun descripteur du Dashboard")
    func descripteursNonHerites() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        // Deux descripteurs ouverts SANS close-on-exec, loin au-dessus de ceux d'`ls` : hérités, `ls /dev/fd`
        // les listerait.
        let source = open("/dev/null", O_RDONLY)
        defer { close(source) }
        // `F_DUPFD` prend le premier numéro LIBRE à partir de 100 : `dup2(source, 41)` écrasait un descripteur
        // qu'un test voisin (ces suites tournent en parallèle) tenait ouvert, et le processus d'essai mourait.
        let temoins: [Int32] = [fcntl(source, F_DUPFD, 100), fcntl(source, F_DUPFD, 100)]
        for t in temoins { #expect(t >= 100, "témoin : un descripteur libre doit exister") }
        defer { for t in temoins where t >= 0 { close(t) } }
        // Témoin positif : ces descripteurs existent bien chez NOUS, et un fils qui les hériterait les verrait.
        let chezNous = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").compactMap { Int($0) }
        for t in temoins { #expect(chezNous.contains(Int(t)), "témoin : le descripteur \(t) doit exister ici") }

        let r = banc.lancer(["/bin/ls", "/dev/fd"])
        #expect(r.fin == .sortie(0))
        let numeros = String(decoding: r.stdout, as: UTF8.self).split(separator: "\n").compactMap { Int($0) }
        #expect([0, 1, 2].allSatisfy(numeros.contains), "stdin, stdout, stderr doivent exister : \(numeros)")
        for t in temoins { #expect(!numeros.contains(Int(t)), "descripteur \(t) hérité : \(numeros)") }
        #expect((numeros.max() ?? 99) < 10, "descripteurs vus par le fils : \(numeros)")
    }

    // MARK: Sortie standard plafonnée

    @Test("exactement le plafond de sortie passe ; un octet de plus tue le plugin")
    func plafondDeSortie() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let plafond = ParametresProcessusPlugin.sortieMaxParDefaut
        #expect(plafond == 262_144)
        let pile = banc.lancer(["/usr/bin/head", "-c", "\(plafond)", "/dev/zero"])
        #expect(pile.fin == .sortie(0), "témoin : pile au plafond doit passer, obtenu \(pile.fin)")
        #expect(pile.stdout.count == plafond)
        let trop = banc.lancer(["/usr/bin/head", "-c", "\(plafond + 1)", "/dev/zero"])
        #expect(trop.fin == .sortieTropGrosse(flux: "stdout"))
        #expect(trop.stdout.count == plafond, "le plafond borne aussi ce qu'on garde")
    }

    @Test("une sortie sans fin est coupée et le plugin tué")
    func sortieInfinie() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let r = banc.lancer(["/usr/bin/yes"], delai: 10)
        #expect(r.fin == .sortieTropGrosse(flux: "stdout"))
        #expect(r.duree < 5, "doit être coupé tout de suite, pas au délai : \(r.duree) s")
        let pid = try #require(r.pid)
        #expect(disparait(pid), "le plugin doit être mort")
    }

    // MARK: Sortie d'erreur lue et plafonnée

    @Test("la sortie d'erreur est lue en entier : un plugin bavard n'est pas bloqué par un tube plein")
    func erreurDrainee() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        // 300 Ko sur stderr : un tube plein (64 Ko) bloquerait le plugin pour toujours si personne ne lisait.
        let p = try banc.script("bavard", "/usr/bin/head -c 300000 /dev/zero >&2; printf ok")
        let r = banc.lancer([p], delai: 5)
        #expect(r.fin == .sortie(0), "bloqué sur stderr : \(r.fin)")
        #expect(String(decoding: r.stdout, as: UTF8.self) == "ok")
        #expect(r.stderr.count <= ParametresProcessusPlugin.erreurGardeeParDefaut)
        #expect(r.stderrTronque)
        // Témoin : un plugin discret n'est pas dit tronqué.
        let discret = banc.lancer([try banc.script("discret", "echo peu >&2")])
        #expect(!discret.stderrTronque)
        #expect(String(decoding: discret.stderr, as: UTF8.self) == "peu\n")
    }

    @Test("une sortie d'erreur sans fin tue le plugin aussi")
    func erreurDebordante() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let p = try banc.script("deverse", "/usr/bin/yes >&2")
        let r = banc.lancer([p], delai: 10)
        #expect(r.fin == .sortieTropGrosse(flux: "stderr"))
        #expect(r.duree < 6)
        #expect(disparait(try #require(r.pid)))
    }

    // MARK: Délai, SIGTERM puis SIGKILL

    @Test("au délai : SIGTERM, le plugin est dit en dépassement ; un plugin rapide n'est pas touché")
    func delai() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let lent = banc.lancer(["/bin/sleep", "30"], delai: 0.4, grace: 0.4)
        #expect(lent.fin == .delaiDepasse)
        #expect(lent.duree >= 0.4 && lent.duree < 3, "durée : \(lent.duree)")
        #expect(disparait(try #require(lent.pid)))
        // Témoin positif : un délai, large devant 0,1 s même sous la charge de toute la suite, laisse passer un plugin
        // qui finit avant (0,4 s pouvait être dépassé par le seul lancement d'un processus quand la machine est prise).
        let vite = banc.lancer(["/bin/sleep", "0.1"], delai: 3, grace: 0.4)
        #expect(vite.fin == .sortie(0))
    }

    @Test("un plugin qui ignore SIGTERM reçoit SIGKILL après la grâce, pas avant")
    func sigkillApresLaGrace() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let tetu = try banc.script("tetu", "trap '' TERM\nwhile :; do /bin/sleep 0.1; done")
        let r = banc.lancer([tetu], delai: 0.4, grace: 0.6)
        #expect(r.fin == .delaiDepasse)
        #expect(r.duree >= 0.4 + 0.6 - 0.05, "SIGKILL n'a pas attendu la grâce : \(r.duree) s")
        #expect(r.duree < 4)
        #expect(disparait(try #require(r.pid)))
        // Témoin : un plugin qui meurt au SIGTERM ne fait pas attendre la grâce.
        let docile = banc.lancer(["/bin/sleep", "30"], delai: 0.4, grace: 3)
        #expect(docile.fin == .delaiDepasse)
        #expect(docile.duree < 2.5, "SIGTERM aurait dû suffire : \(docile.duree) s")
    }

    @Test("une annulation tue le groupe du plugin")
    func annulation() async throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        // POURQUOI un témoin et pas « 300 ms » (26/11) : le test annulait 300 ms après avoir créé la tâche, en supposant
        // le plugin lancé. Mesuré dans la suite complète : le corps de la tâche démarre à +0 ms mais le plugin ne pose son
        // témoin qu'à +2,4 s (le lancement attend un fil de la file globale, tenue par d'autres tests). Annulée avant le
        // spawn, la tâche ne crée jamais le processus (garde « déjà annulée », voulue : `r.pid` nil ; rouge à chaque
        // passage de la suite, vert seul). On annule donc quand le plugin a DÉMARRÉ (son script pose un témoin), attendu
        // sur un fil à nous : ce test garde l'annulation d'un plugin EN COURS, pas la vitesse de la machine.
        let temoin = banc.racine.appendingPathComponent("a-demarre").path
        let dort = try banc.script("dort", "touch '\(temoin)'\nexec /bin/sleep 30")
        let parametres = banc.parametres([dort], delai: 30)
        let t0 = DispatchTime.now().uptimeNanoseconds
        let tache = Task { await ExecuteurPlugin.executer(parametres: parametres, limiteur: LimiteurExecutions(maximum: 1)) }
        let demarre = await HorsPool.executer { () -> Bool in
            let limite = Date().addingTimeInterval(20)
            while Date() < limite {
                if FileManager.default.fileExists(atPath: temoin) { return true }
                usleep(10_000)
            }
            return false
        }
        let delaiDeDemarrage = (DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000
        tache.cancel()
        #expect(demarre, "le plugin n'a pas démarré en 20 s : rien à annuler")
        let r = await tache.value
        #expect(r.fin == .annule, "fin \(r.fin) pour une annulation (plugin démarré après \(delaiDeDemarrage) ms)")
        #expect(r.duree < 4, "annulation obéie en \(r.duree) s (le plugin dort 30 s)")
        #expect(disparait(try #require(r.pid)))
    }

    @Test("une tâche déjà annulée n'arrive jamais jusqu'au lancement : aucun processus n'est créé")
    func dejaAnnulee() async throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let temoin = banc.racine.appendingPathComponent("a-tourne").path
        let p = try banc.script("temoin", "touch \(temoin)\nsleep 5")
        let parametres = banc.parametres([p], delai: 10)
        let tache = Task {
            // Annulée AVANT d'atteindre l'exécuteur : `Task.sleep` rend la main aussitôt sur une tâche annulée, et
            // l'annulation reste posée. Sans la garde, le plugin partirait puis serait tué à peine né : un processus
            // pour rien, qui peut déjà avoir agi.
            try? await Task.sleep(for: .seconds(30))
            return await ExecuteurPlugin.executer(parametres: parametres, limiteur: LimiteurExecutions(maximum: 1))
        }
        tache.cancel()
        let r = await tache.value
        #expect(r.fin == .annule)
        #expect(r.pid == nil, "un processus a été créé pour une tâche déjà annulée")
        #expect(r.duree == 0)
        #expect(!FileManager.default.fileExists(atPath: temoin))
    }

    @Test("revue Codex MED : une annulation reçue entre l'autorisation et le spawn l'empêche, aucun processus ne naît")
    func annuleAvantLeSpawn() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let temoin = banc.racine.appendingPathComponent("a-tourne").path
        let p = try banc.script("temoin", "touch \(temoin)\nprintf ok")

        // Le contournement de Codex : l'exécuteur a autorisé le lancement, puis la tâche est annulée (plugin désactivé)
        // PENDANT l'attente de la file GCD. Il ne reste alors que le drapeau, déjà levé quand `lancer` démarre.
        // Avant le correctif, `lancer` ne le lisait qu'APRÈS `posix_spawn` : le plugin naissait et pouvait agir
        // (ici : écrire son témoin) avant d'être tué.
        let annulation = AnnulationPlugin()
        annulation.annuler()
        let r = ProcessusPlugin.lancer(banc.parametres([p]), annulation: annulation)
        #expect(r.fin == .annule)
        #expect(r.pid == nil, "un processus a été créé alors que l'annulation était déjà posée")
        #expect(!FileManager.default.fileExists(atPath: temoin), "le plugin a agi avant d'être annulé")

        // Témoin positif : le même plugin, sans annulation, démarre et agit. Sans lui, un lanceur qui ne lance
        // jamais passerait pour une garde.
        let sain = ProcessusPlugin.lancer(banc.parametres([p]), annulation: AnnulationPlugin())
        #expect(sain.fin == .sortie(0))
        #expect(sain.pid != nil)
        #expect(FileManager.default.fileExists(atPath: temoin))
    }

    // MARK: Groupe de processus : tout le plugin, et rien d'autre

    @Test("le groupe entier tombe, enfants compris ; un processus étranger n'est pas touché")
    func groupeTue() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        // Un témoin étranger, dans NOTRE groupe : il doit survivre à tout.
        let temoin = Process()
        temoin.executableURL = URL(fileURLWithPath: "/bin/sleep"); temoin.arguments = ["60"]
        try temoin.run()
        defer { temoin.terminate(); temoin.waitUntilExit() }

        // Le plugin lance un petit-fils qui dort, dit son numéro, puis attend.
        let p = try banc.script("pere", "/bin/sleep 60 &\necho $!\nwait")
        // L'échéance laisse au script le temps de dire le numéro du petit-fils même quand toute la suite tourne en
        // parallèle (0,6 s ne suffisait pas : un échec isolé en pleine suite, stdout vide) ; `wait` ne rend jamais la
        // main, l'échéance est donc toujours dépassée, quelle qu'elle soit.
        let r = banc.lancer([p], delai: 2.5, grace: 0.4)
        #expect(r.fin == .delaiDepasse)
        let petitFils = try #require(Int32(String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(petitFils > 1)
        #expect(disparait(petitFils), "le petit-fils du plugin devait tomber avec le groupe")
        #expect(disparait(try #require(r.pid)))
        #expect(temoin.isRunning, "un processus étranger au plugin a été touché")
    }

    @Test("à la fin normale du plugin, ce qu'il a laissé derrière lui dans son groupe tombe aussi")
    func enfantsOublies() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        // Témoin positif : le petit-fils existe bien tant que le plugin tourne (le plugin le vérifie lui-même).
        let p = try banc.script("oublie", "/bin/sleep 60 &\nfils=$!\nkill -0 $fils && echo \"vivant:$fils\"\nprintf fin")
        let r = banc.lancer([p], delai: 5)
        #expect(r.fin == .sortie(0))
        let texte = String(decoding: r.stdout, as: UTF8.self)
        let fils = try #require(Int32(texte.split(separator: "\n").first.map { $0.replacingOccurrences(of: "vivant:", with: "") } ?? ""))
        #expect(texte.hasPrefix("vivant:"), "témoin : le petit-fils devait être vivant pendant le plugin")
        #expect(disparait(fils), "le petit-fils oublié devait tomber à la fin du plugin")
    }

    @Test("on ne frappe jamais notre propre groupe ni un numéro absurde")
    func gardesDeKillpg() {
        let nous = getpgrp()
        // On OBSERVE les appels au lieu de les faire : si une garde manquait, un vrai SIGKILL tuerait l'exécuteur de tests
        // lui-même et le verdict dépendrait de la façon dont il encaisse sa propre mort.
        var appels: [pid_t] = []
        for refuse in [nous, 0, 1, -1, -5, Int32.min] {
            ProcessusPlugin.tuerGroupe(refuse, SIGKILL) { pgid, _ in appels.append(pgid) }
        }
        #expect(appels.isEmpty, "aucun de ces numéros ne doit être frappé : \(appels)")
        // Témoin : un numéro ordinaire, lui, est frappé, avec le signal demandé (sinon « aucun appel » ne prouve rien).
        let autre = nous + 7
        var signaux: [Int32] = []
        ProcessusPlugin.tuerGroupe(autre, SIGTERM) { pgid, signal in appels.append(pgid); signaux.append(signal) }
        #expect(appels == [autre])
        #expect(signaux == [SIGTERM])
        // Et le plus petit numéro permis passe, le plus grand refusé ne passe pas : la garde est « > 1 », pas « > 2 ».
        appels.removeAll()
        ProcessusPlugin.tuerGroupe(2, SIGKILL) { pgid, _ in appels.append(pgid) }
        ProcessusPlugin.tuerGroupe(1, SIGKILL) { pgid, _ in appels.append(pgid) }
        #expect(appels == [2])
    }
}

@Suite("Plugins exec : au plus deux lancements à la fois", .serialized)
struct LimiteurExecutionsTests {

    private func lancerCinq(maximum: Int) async throws -> Int {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let limiteur = LimiteurExecutions(maximum: maximum)
        let parametres = banc.parametres(["/bin/sleep", "0.4"])
        await withTaskGroup(of: Void.self) { groupe in
            for _ in 0..<5 {
                groupe.addTask { _ = await ExecuteurPlugin.executer(parametres: parametres, limiteur: limiteur) }
            }
        }
        return await limiteur.recordSimultanes
    }

    @Test("le limiteur commun est à deux")
    func limiteurCommun() {
        #expect(ExecuteurPlugin.simultanesMax == 2)
        #expect(ExecuteurPlugin.limiteurCommun.maximum == 2)
    }

    @Test("cinq lancements demandés d'un coup : deux en même temps, jamais trois")
    func deuxAuPlus() async throws {
        #expect(try await lancerCinq(maximum: 2) == 2)
    }

    @Test("témoin : avec un plafond de trois, on voit bien trois")
    func troisAvecPlafondTrois() async throws {
        #expect(try await lancerCinq(maximum: 3) == 3)
    }
}
