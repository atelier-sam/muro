// ProcessusPlugin.swift
//
// Lanceur de plugins `exec`. Le Dashboard lance ici du code TIERS : chaque limite est une garde, pas un confort.
//
// Pourquoi ni `Process` ni `ProcessusBorne` : `Process` ne sait pas mettre le fils dans SON groupe de
// processus (donc tuer le plugin sans tuer ses enfants, ou l'inverse, est impossible) et `ProcessusBorne` lit
// sans plafond. Ici `posix_spawn` direct :
//
//  - argv exact, JAMAIS un shell : le premier élément est le chemin du programme, les autres sont ses arguments
//    littéraux ; rien n'est interprété ;
//  - environnement = ce qu'on passe, point (PATH + HOME, `ProcessusBorne.environnementFixe`) ;
//  - stdin = /dev/null (le plugin lit la fin du fichier, jamais le clavier ni un tube du Dashboard) ; SEULE
//    exception, la configuration d'un exemplaire de schéma 2 (`entree`, V1 §1.1) : un tube déjà REMPLI et déjà
//    FERMÉ en écriture avant le lancement (au plus 8 Ko, sous la capacité du tube : l'écriture ne bloque jamais),
//    donc le plugin lit sa configuration puis la fin du fichier, sans que le Dashboard garde un bout du tube ;
//  - `POSIX_SPAWN_CLOEXEC_DEFAULT` : le fils n'hérite d'AUCUN descripteur du Dashboard (sockets, fichiers de
//    l'état, tubes d'un autre plugin), seulement 0, 1 et 2 ;
//  - signaux remis par défaut, masque vide (une app Swift ignore souvent SIGPIPE : le fils n'a pas à l'hériter) ;
//  - groupe de processus à part (`POSIX_SPAWN_SETPGROUP`) : `killpg` frappe le plugin ET ses enfants, et rien
//    d'autre — jamais le groupe du Dashboard (gardé par une vérification, voir `tuerGroupe`) ;
//  - sortie standard plafonnée (256 Ko) : au premier octet de trop, le groupe est tué ;
//  - sortie d'erreur LUE jusqu'au bout (un tube plein bloquerait le plugin) mais seuls les premiers octets sont
//    gardés ; un plugin qui en déverse plus d'un Mo est tué aussi ;
//  - délai dur (10 s) : SIGTERM au groupe, puis SIGKILL après la grâce ;
//  - dernier contrôle avant le spawn : l'identité de chaque fichier ÉPINGLÉ à la vérification est relue (volume, inode,
//    taille, dates) ; un fichier remplacé ou réécrit depuis empêche le lancement (`InstantanePlugin.swift`) ;
//  - le fils est réclamé (`waitpid`) APRÈS le dernier `killpg` : tant qu'il est un zombie non réclamé, son
//    numéro ne peut pas être réattribué, donc `killpg` ne peut pas frapper un inconnu.
//
// Ce que ce lanceur ne fait PAS : il n'enferme pas le plugin (pas de bac à sable). Un plugin approuvé tourne avec
// les droits de la personne ; un plugin qui quitte volontairement son groupe (`setsid`, démon) n'est pas
// rattrapé. C'est dit à l'écran d'approbation et dans `docs/plugins.md`.

import Darwin
import Foundation
import os

// MARK: - Paramètres et résultat

public struct ParametresProcessusPlugin: Sendable {
    /// `argv[0]` : chemin ABSOLU du programme ; le reste, ses arguments.
    public var argv: [String]
    /// Répertoire de travail du fils (le dossier du plugin).
    public var dossier: String
    /// L'environnement COMPLET du fils.
    public var environnement: [String: String]
    /// Au bout de ce délai : SIGTERM au groupe.
    public var delai: TimeInterval
    /// Après SIGTERM, ce délai avant SIGKILL.
    public var grace: TimeInterval
    /// Octets de sortie standard permis. Un de plus : le groupe est tué.
    public var sortieMax: Int
    /// Octets de sortie d'erreur GARDÉS (le reste est lu et jeté).
    public var erreurGardee: Int
    /// Octets de sortie d'erreur LUS avant de tuer le plugin.
    public var erreurMax: Int
    /// Les fichiers dont l'identité a été relevée à la vérification (`InstantanesPlugins`) : relue juste avant le
    /// spawn, un fichier qui n'est plus le même empêche le lancement. Vide pour un lancement qui n'a pas été vérifié
    /// (les tests de ce lanceur seul).
    public var epingles: [EpinglePlugin]
    /// Ce que le plugin lira sur son entrée standard avant la fin du fichier (sa configuration, JSON borné). `nil` :
    /// /dev/null, comme pour tout plugin de schéma 1. Au plus `ExemplairePlugin.entreeMax` octets.
    public var entree: Data?

    public static let delaiParDefaut: TimeInterval = 10
    public static let graceParDefaut: TimeInterval = 2
    public static let sortieMaxParDefaut = 256 * 1024
    public static let erreurGardeeParDefaut = 16 * 1024
    public static let erreurMaxParDefaut = 1024 * 1024

    public init(argv: [String], dossier: String, environnement: [String: String],
                delai: TimeInterval = ParametresProcessusPlugin.delaiParDefaut,
                grace: TimeInterval = ParametresProcessusPlugin.graceParDefaut,
                sortieMax: Int = ParametresProcessusPlugin.sortieMaxParDefaut,
                erreurGardee: Int = ParametresProcessusPlugin.erreurGardeeParDefaut,
                erreurMax: Int = ParametresProcessusPlugin.erreurMaxParDefaut,
                epingles: [EpinglePlugin] = [], entree: Data? = nil) {
        self.argv = argv; self.dossier = dossier; self.environnement = environnement
        self.delai = delai; self.grace = grace
        self.sortieMax = sortieMax; self.erreurGardee = erreurGardee; self.erreurMax = erreurMax
        self.epingles = epingles
        self.entree = entree
    }
}

public enum FinProcessusPlugin: Equatable, Sendable {
    /// Le plugin s'est terminé de lui-même, avec ce code.
    case sortie(Int32)
    /// Le plugin est mort d'un signal qu'il n'a pas reçu de nous (plantage).
    case signal(Int32)
    case delaiDepasse
    /// `flux` : « stdout » ou « stderr ».
    case sortieTropGrosse(flux: String)
    case annule
    case lancementImpossible(String)
}

public struct ResultatProcessusPlugin: Sendable {
    public let fin: FinProcessusPlugin
    /// Au plus `sortieMax` octets. Jamais de confiance : à lire seulement si `fin == .sortie(0)`.
    public let stdout: Data
    public let stderr: Data
    public let stderrTronque: Bool
    public let duree: TimeInterval
    /// Le numéro du fils (pour les tests : vérifier qu'il est bien mort). `nil` si le lancement a échoué.
    public let pid: Int32?
}

/// Un drapeau d'annulation posé depuis une autre tâche (le plugin est désactivé pendant sa lecture).
public final class AnnulationPlugin: Sendable {
    private let etat = OSAllocatedUnfairLock(initialState: false)
    public init() {}
    public func annuler() { etat.withLock { $0 = true } }
    public var estAnnule: Bool { etat.withLock { $0 } }
}

// MARK: - Le lanceur

enum ProcessusPlugin {

    /// Lance et ATTEND (bloque le fil appelant au plus `delai + grace + 1 s`). À appeler hors du pool coopératif :
    /// `ExecuteurPlugin.executer` s'en charge.
    static func lancer(_ p: ParametresProcessusPlugin, annulation: AnnulationPlugin = AnnulationPlugin()) -> ResultatProcessusPlugin {
        let debut = DispatchTime.now()
        func ecoule() -> TimeInterval { Double(DispatchTime.now().uptimeNanoseconds &- debut.uptimeNanoseconds) / 1e9 }
        func echec(_ m: String) -> ResultatProcessusPlugin {
            ResultatProcessusPlugin(fin: .lancementImpossible(m), stdout: Data(), stderr: Data(),
                                    stderrTronque: false, duree: ecoule(), pid: nil)
        }

        guard let programme = p.argv.first, programme.hasPrefix("/") else { return echec("chemin du programme non absolu") }

        // Tubes : on garde le bout de lecture, le fils reçoit le bout d'écriture.
        var sortieFds: [Int32] = [-1, -1], erreurFds: [Int32] = [-1, -1]
        guard pipe(&sortieFds) == 0 else { return echec("pipe : \(String(cString: strerror(errno)))") }
        guard pipe(&erreurFds) == 0 else {
            close(sortieFds[0]); close(sortieFds[1])
            return echec("pipe : \(String(cString: strerror(errno)))")
        }
        // Nos bouts de lecture ne doivent pas fuir vers un autre lancement simultané (CLOEXEC_DEFAULT s'en
        // charge pour les fils de ce lanceur, mais pas pour un `Process` lancé ailleurs au même instant).
        for fd in [sortieFds[0], sortieFds[1], erreurFds[0], erreurFds[1]] { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }

        // L'entrée du plugin (sa configuration, V1 §1.1) : un tube REMPLI puis FERMÉ en écriture ICI, avant le
        // lancement. Le fils lit les octets, puis la fin du fichier ; le Dashboard ne garde que le bout de lecture,
        // fermé juste après le spawn. Écriture sans attente (O_NONBLOCK) : une entrée qui ne tient pas d'un coup est
        // un refus de lancer, jamais un blocage.
        var entreeFds: [Int32] = [-1, -1]
        func fermerEntree() {
            for i in 0..<2 where entreeFds[i] >= 0 { close(entreeFds[i]); entreeFds[i] = -1 }
        }
        func fermerSortiesEtErreurs() {
            close(sortieFds[0]); close(sortieFds[1]); close(erreurFds[0]); close(erreurFds[1])
        }
        if let entree = p.entree {
            guard entree.count <= ExemplairePlugin.entreeMax else {
                fermerSortiesEtErreurs()
                return echec("entrée de plus de \(ExemplairePlugin.entreeMax) octets")
            }
            guard pipe(&entreeFds) == 0 else {
                fermerSortiesEtErreurs()
                return echec("pipe : \(String(cString: strerror(errno)))")
            }
            for fd in entreeFds { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
            _ = fcntl(entreeFds[1], F_SETFL, fcntl(entreeFds[1], F_GETFL) | O_NONBLOCK)
            let ecrit = entree.withUnsafeBytes { tampon -> Int in
                guard let base = tampon.baseAddress, !tampon.isEmpty else { return 0 }
                return write(entreeFds[1], base, tampon.count)
            }
            guard ecrit == entree.count else {
                fermerEntree(); fermerSortiesEtErreurs()
                return echec("entrée du plugin : écriture incomplète")
            }
            close(entreeFds[1]); entreeFds[1] = -1
        }

        var attr: posix_spawnattr_t?
        var actions: posix_spawn_file_actions_t?
        posix_spawnattr_init(&attr)
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawnattr_destroy(&attr); posix_spawn_file_actions_destroy(&actions) }

        let drapeaux = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        posix_spawnattr_setflags(&attr, Int16(drapeaux))
        posix_spawnattr_setpgroup(&attr, 0)   // 0 = un groupe neuf, dont le fils est le chef
        var tous = sigset_t(); sigfillset(&tous)
        var aucun = sigset_t(); sigemptyset(&aucun)
        posix_spawnattr_setsigdefault(&attr, &tous)
        posix_spawnattr_setsigmask(&attr, &aucun)

        if entreeFds[0] >= 0 {
            posix_spawn_file_actions_adddup2(&actions, entreeFds[0], 0)
        } else {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, sortieFds[1], 1)
        posix_spawn_file_actions_adddup2(&actions, erreurFds[1], 2)
        posix_spawn_file_actions_addchdir_np(&actions, p.dossier)

        let argvC: [UnsafeMutablePointer<CChar>?] = p.argv.map { strdup($0) } + [nil]
        let envC: [UnsafeMutablePointer<CChar>?] = p.environnement.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argvC.forEach { free($0) }; envC.forEach { free($0) } }

        // Revue Codex du 09/11 (MED) : une annulation reçue après l'autorisation et avant ici (le lancement attend son
        // tour sur une file GCD, hors du pool coopératif) ne laissait qu'un DRAPEAU, que la boucle ne lit qu'après le
        // spawn : le plugin désactivé dans cet intervalle naissait, pouvait déjà agir, puis était tué. Dernier
        // contrôle donc, juste avant `posix_spawn` : annulé, rien ne naît. (Une annulation qui tombe entre ce test
        // et le spawn n'a plus que la boucle ci-dessous : l'intervalle n'est plus celui d'une file d'attente.)
        if annulation.estAnnule {
            fermerSortiesEtErreurs(); fermerEntree()
            return ResultatProcessusPlugin(fin: .annule, stdout: Data(), stderr: Data(), stderrTronque: false,
                                           duree: ecoule(), pid: nil)
        }

        // Revue Codex, re-revue (HIGH TOCTOU) : le DERNIER geste avant le spawn est de relire l'identité de chaque
        // fichier vérifié. Les octets de l'instantané et ceux d'un interpréteur ou d'un binaire système sont ceux
        // qu'on a empreints tant que le fichier est le même ; sinon, rien ne part.
        for e in p.epingles {
            if let ecart = e.ecart() {
                fermerSortiesEtErreurs(); fermerEntree()
                return echec(ecart)
            }
        }

        var pid: pid_t = 0
        let code = posix_spawn(&pid, programme, &actions, &attr, argvC, envC)
        close(sortieFds[1]); close(erreurFds[1])   // le fils a ses copies (ou le lancement a échoué)
        fermerEntree()                              // idem pour le bout de lecture de l'entrée
        guard code == 0 else {
            close(sortieFds[0]); close(erreurFds[0])
            return echec("\(String(cString: strerror(code))) (\(programme))")
        }

        var sortie = Data(), erreur = Data()
        var erreurTronquee = false
        var lectureSortie = sortieFds[0], lectureErreur = erreurFds[0]
        _ = fcntl(lectureSortie, F_SETFL, fcntl(lectureSortie, F_GETFL) | O_NONBLOCK)
        _ = fcntl(lectureErreur, F_SETFL, fcntl(lectureErreur, F_GETFL) | O_NONBLOCK)

        var fin: FinProcessusPlugin?        // posé quand c'est NOUS qui avons décidé de tuer
        var termEnvoye: DispatchTime?
        var killEnvoye = false
        var killA: DispatchTime?
        var termine = false                 // le fils a quitté (zombie non réclamé)
        var termineA: DispatchTime?
        var erreurLue = 0
        let limite = DispatchTime.now() + p.delai
        var tampon = [UInt8](repeating: 0, count: 64 * 1024)

        func lire(_ fd: inout Int32, dans cible: inout Data, plafondGarde: Int, plafondTotal: Int?, total: inout Int) -> Bool {
            // Rend vrai si le plafond total est franchi.
            guard fd >= 0 else { return false }
            while true {
                let n = read(fd, &tampon, tampon.count)
                if n > 0 {
                    total += n
                    let place = plafondGarde - cible.count
                    if place > 0 { cible.append(tampon, count: min(n, place)) }
                    if let t = plafondTotal, total > t { return true }
                } else if n == 0 {
                    close(fd); fd = -1; return false
                } else {
                    if errno == EINTR { continue }
                    return false   // EAGAIN : plus rien pour l'instant
                }
            }
        }
        var totalSortie = 0

        while true {
            let maintenant = DispatchTime.now()

            // 1. Décisions de mort.
            if fin == nil, annulation.estAnnule { fin = .annule; tuerGroupe(pid, SIGKILL); killEnvoye = true; killA = maintenant }
            if fin == nil, !termine, maintenant >= limite {
                fin = .delaiDepasse; tuerGroupe(pid, SIGTERM); termEnvoye = maintenant
            }
            if let t = termEnvoye, !killEnvoye, !termine, maintenant >= t + p.grace {
                tuerGroupe(pid, SIGKILL); killEnvoye = true; killA = maintenant
            }

            // 2. Lecture des tubes (non bloquante).
            var attente = [pollfd]()
            if lectureSortie >= 0 { attente.append(pollfd(fd: lectureSortie, events: Int16(POLLIN), revents: 0)) }
            if lectureErreur >= 0 { attente.append(pollfd(fd: lectureErreur, events: Int16(POLLIN), revents: 0)) }
            _ = poll(&attente, nfds_t(attente.count), 20)

            if lire(&lectureSortie, dans: &sortie, plafondGarde: p.sortieMax, plafondTotal: p.sortieMax, total: &totalSortie),
               fin == nil {
                fin = .sortieTropGrosse(flux: "stdout"); tuerGroupe(pid, SIGKILL); killEnvoye = true; killA = .now()
            }
            var gardeErreur = erreur
            if lire(&lectureErreur, dans: &gardeErreur, plafondGarde: p.erreurGardee, plafondTotal: p.erreurMax, total: &erreurLue),
               fin == nil {
                fin = .sortieTropGrosse(flux: "stderr"); tuerGroupe(pid, SIGKILL); killEnvoye = true; killA = .now()
            }
            erreur = gardeErreur
            if erreurLue > p.erreurGardee { erreurTronquee = true }

            // 3. Le fils a-t-il quitté ? (WNOWAIT : il reste un zombie, son numéro est réservé.)
            if !termine {
                var info = siginfo_t()
                if waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0, info.si_pid != 0 {
                    termine = true; termineA = DispatchTime.now()
                }
            }
            if termine {
                let tubesFermes = lectureSortie < 0 && lectureErreur < 0
                let graceEcoulee = DispatchTime.now() >= (termineA ?? .now()) + 0.3
                if tubesFermes || graceEcoulee { break }
            }
            // Filet : un fils qui ne meurt pas malgré SIGKILL ne doit pas retenir ce fil indéfiniment.
            if let k = killA, DispatchTime.now() >= k + 3 { break }
        }

        // 4. Dernier ménage : tout ce qui reste dans le groupe tombe (enfants oubliés), PUIS on réclame le fils.
        tuerGroupe(pid, SIGKILL)
        if lectureSortie >= 0 { close(lectureSortie) }
        if lectureErreur >= 0 { close(lectureErreur) }
        var statut: Int32 = 0
        var reclame = false
        for _ in 0..<100 {   // jusqu'à ~2 s : SIGKILL ne se refuse pas, sauf état ininterruptible
            let r = waitpid(pid, &statut, WNOHANG)
            if r == pid { reclame = true; break }
            if r < 0 && errno != EINTR { break }
            usleep(20_000)
        }

        let finale: FinProcessusPlugin
        if let fin {
            finale = fin
        } else if !reclame {
            finale = .signal(SIGKILL)
        } else if statut & 0x7f == 0 {
            finale = .sortie((statut >> 8) & 0xff)
        } else {
            finale = .signal(statut & 0x7f)
        }
        return ResultatProcessusPlugin(fin: finale, stdout: sortie, stderr: erreur, stderrTronque: erreurTronquee,
                                       duree: ecoule(), pid: pid)
    }

    /// Frappe le GROUPE du plugin et lui seul. Les gardes : un numéro de groupe ne peut être le nôtre, ni 0 ou 1
    /// (`killpg(0)` frapperait notre propre groupe, `killpg(1)` n'a pas de sens).
    ///
    /// `envoyer` est le geste réel (`killpg`) ; il est injectable pour que le test OBSERVE les appels au lieu de risquer
    /// de se tuer lui-même. L'ancien test envoyait un vrai SIGKILL à son propre groupe quand la garde manquait : le
    /// verdict dépendait alors de la façon dont l'exécuteur de tests encaissait la mort de son processus (rouge, ou
    /// parfois vert : deux mutations de la garde ont survécu tour à tour dans des passes identiques).
    static func tuerGroupe(_ pgid: pid_t, _ signal: Int32, envoyer: (pid_t, Int32) -> Void = { _ = killpg($0, $1) }) {
        guard pgid > 1, pgid != getpgrp() else { return }
        envoyer(pgid, signal)
    }
}
