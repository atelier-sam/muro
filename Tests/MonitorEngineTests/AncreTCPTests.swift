// AncreTCPTests.swift
//
// Revue d'ingénierie du 04/11/2026 (constat Codex) : avec EMFILE ou ENFILE, `socket()` échoue
// LOCALEMENT. La sonde TCP ne gardait pas l'errno, l'ancre passait à « injoignable », chaque cycle
// prenait la branche cécité et le compteur de défaut total revenait à zéro avant d'avoir compté : la
// relance bornée ne partait jamais, dans le cas précis qu'elle sert.
//
// Ces bancs verrouillent la distinction « ancre injoignable » (cécité) / « ancre impossible à sonder »
// (défaut de sonde du Mac), et surtout ce qui NE doit PAS devenir un défaut local : ECONNREFUSED,
// EHOSTUNREACH, ETIMEDOUT… sont des verdicts sur la CIBLE. Les appels système sont injectés
// (`AppelsTCP`) : on ne provoque pas un vrai épuisement de descripteurs dans un processus de test
// partagé, il casserait les tests voisins.

import Testing
import Foundation
import Darwin
@testable import MonitorEngine

/// `socket()` qui échoue avec `code`.
private func socketEnEchec(_ code: Int32) -> Checks.AppelsTCP {
    Checks.AppelsTCP(socket: { _, _, _ in errno = code; return -1 })
}

/// `connect()` qui échoue avec `code` sur une VRAIE socket (fermée par la sonde).
private func connectEnEchec(_ code: Int32) -> Checks.AppelsTCP {
    Checks.AppelsTCP(connect: { _, _, _ in errno = code; return -1 })
}

private func tcp(_ appels: Checks.AppelsTCP) -> Checks.TCPConnectResult {
    Checks.tcpConnectBlocking(host: "127.0.0.1", port: 9, timeoutSec: 1, appels: appels)
}

@Suite("Sonde TCP : l'errno local n'est plus perdu")
struct SondeTCPErrnoTests {

    @Test("socket() qui échoue avec 12, 55, 24 ou 23 = défaut local, errno gardé",
          arguments: [ENOMEM, ENOBUFS, EMFILE, ENFILE])
    func socketEnDefautLocal(code: Int32) {
        #expect(tcp(socketEnEchec(code)) == .defautLocal(Int(code)))
    }

    @Test("connect() qui échoue avec 12, 55, 24 ou 23 = défaut local",
          arguments: [ENOMEM, ENOBUFS, EMFILE, ENFILE])
    func connectEnDefautLocal(code: Int32) {
        #expect(tcp(connectEnEchec(code)) == .defautLocal(Int(code)))
    }

    /// CONTRÔLE NÉGATIF, l'axe fragile : ce sont des verdicts sur la CIBLE, jamais un défaut du Mac.
    @Test("EHOSTUNREACH, ENETUNREACH, ETIMEDOUT, ENETDOWN, EACCES restent de vraies pannes",
          arguments: [EHOSTUNREACH, ENETUNREACH, ETIMEDOUT, ENETDOWN, EACCES, EADDRNOTAVAIL])
    func verdictsSurLaCible(code: Int32) {
        guard case .failure = tcp(connectEnEchec(code)) else {
            Issue.record("errno \(code) pris pour autre chose qu'un échec de cible")
            return
        }
        guard case .failure = tcp(socketEnEchec(code)) else {
            Issue.record("socket() errno \(code) pris pour un défaut local")
            return
        }
    }

    @Test("ECONNREFUSED = l'hôte a répondu (refusé), jamais un défaut local")
    func refuse() {
        #expect(tcp(connectEnEchec(ECONNREFUSED)) == .refused)
    }

    @Test("un défaut local devient un CheckResult en défaut de sonde, errno gardé, sans alerte possible")
    func resultatEnDefautDeSonde() {
        let r = Checks.TCPConnectResult.defautLocal(Int(EMFILE)).toCheckResult(host: "h", port: 1, latencyMs: 3)
        #expect(r.probeFault && r.probeErrno == Int(EMFILE) && !r.ok)
        #expect(r.rawStatus == "sonde: le Mac ne peut plus sonder (errno 24)")
        // Un échec de cible, lui, reste un échec ordinaire.
        let cible = Checks.TCPConnectResult.failure("timeout after 1.0s").toCheckResult(host: "h", port: 1, latencyMs: 3)
        #expect(!cible.probeFault && cible.probeErrno == nil && !cible.ok)
    }

    /// `select()` ne sait pas adresser un descripteur >= FD_SETSIZE : `fdSet` écrirait hors du fd_set.
    @Test("un descripteur >= FD_SETSIZE est un défaut local, pas une écriture hors tampon")
    func descripteurTropGrand() {
        var limite = rlimit()
        getrlimit(RLIMIT_NOFILE, &limite)
        if limite.rlim_cur < 1100 {
            limite.rlim_cur = min(1100, limite.rlim_max)
            setrlimit(RLIMIT_NOFILE, &limite)
        }
        let brut = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        let haut = fcntl(brut, F_DUPFD, Int32(FD_SETSIZE) + 10)
        close(brut)
        guard haut >= Int32(FD_SETSIZE) else {
            // Plafond du processus trop bas pour fabriquer ce descripteur : rien à prouver ici.
            if haut >= 0 { close(haut) }
            return
        }
        // La sonde ferme SON descripteur (celui qu'on lui rend) : on ne ferme pas `haut` nous-mêmes.
        let appels = Checks.AppelsTCP(socket: { _, _, _ in haut })
        #expect(tcp(appels) == .defautLocal(Int(EMFILE)))
    }
}

@Suite("Ancre réseau : trois états")
struct AncreTroisEtatsTests {

    @Test("verdict de l'ancre d'après le résultat TCP")
    func etatAncre() {
        #expect(Checks.etatAncre(pour: .success) == .joignable)
        #expect(Checks.etatAncre(pour: .refused) == .joignable)     // un RST prouve que l'hôte est là
        #expect(Checks.etatAncre(pour: .failure("timeout")) == .injoignable)
        #expect(Checks.etatAncre(pour: .defautLocal(24)) == .impossibleASonder(errno: 24))
    }

    @Test("socket() en EMFILE : l'ancre est IMPOSSIBLE À SONDER, pas injoignable")
    func ancreEnEmfile() async {
        let e = await Checks.etatDeLAncre(host: "127.0.0.1", port: 9, timeoutSeconds: 1,
                                          appels: socketEnEchec(EMFILE))
        #expect(e == .impossibleASonder(errno: 24))
    }

    @Test("EHOSTUNREACH sur l'ancre : injoignable (cécité), pas un défaut du Mac")
    func ancreInjoignable() async {
        let e = await Checks.etatDeLAncre(host: "127.0.0.1", port: 9, timeoutSeconds: 1,
                                          appels: connectEnEchec(EHOSTUNREACH))
        #expect(e == .injoignable)
    }

    @Test("ancre qui répond (connexion établie) : joignable")
    func ancreJoignable() async throws {
        let s = try await ServeurLoopback.demarrer()
        defer { s.arreter() }
        let e = await Checks.etatDeLAncre(host: "127.0.0.1", port: Int(s.port), timeoutSeconds: 2)
        #expect(e == .joignable)
    }
}

@Suite("Moteur : une ancre impossible à sonder n'est pas une cécité")
struct CecitePasDefautTests {
    typealias Etat = Checks.EtatAncre

    @Test("seule une ancre qui ne répond pas rend le cycle aveugle")
    func cycleAveugle() {
        #expect(Backend.cycleAveugle(.injoignable))
        #expect(!Backend.cycleAveugle(.joignable))
        #expect(!Backend.cycleAveugle(.impossibleASonder(errno: 24)))
    }

    @Test("l'ancre en défaut compte parmi les sondes en défaut du cycle")
    func compteLAncre() {
        #expect(Backend.nombreDeSondesEnDefaut(services: 30, ancre: .impossibleASonder(errno: 24)) == 31)
        #expect(Backend.nombreDeSondesEnDefaut(services: 30, ancre: .joignable) == 30)
        #expect(Backend.nombreDeSondesEnDefaut(services: 0, ancre: .impossibleASonder(errno: 23)) == 1)
        #expect(Backend.defautDeLAncre(.impossibleASonder(errno: 23)) == 23)
        #expect(Backend.defautDeLAncre(.injoignable) == nil)
    }

    /// LE témoin. Trois cycles d'épuisement de descripteurs : toutes les sondes à session réseau en
    /// défaut ET l'ancre impossible à sonder. Le compteur doit arriver à 3 et armer la relance. Avec
    /// l'ancre prise pour « injoignable » (181a077), chaque cycle était aveugle : compteur à 0, jamais de relance.
    @Test("EMFILE sur trois cycles de suite : le compteur arrive à 3 et la relance s'arme")
    func relanceArmeeSousEmfile() {
        var cycles = 0
        for _ in 0..<Backend.cyclesTotauxPourRelancer {
            cycles = Backend.cyclesTotauxPourCycle(precedent: cycles, ancre: .impossibleASonder(errno: 24),
                                                  defautTotal: true)
        }
        #expect(cycles == Backend.cyclesTotauxPourRelancer)
        #expect(Backend.doitSeRelancer(cyclesTotaux: cycles, derniereSortie: nil, maintenant: Date()))
    }

    @Test("contrôle : une vraie cécité (ancre muette) remet le compteur à zéro et ne relance pas")
    func cecitePasDeRelance() {
        var cycles = 2
        cycles = Backend.cyclesTotauxPourCycle(precedent: cycles, ancre: .injoignable, defautTotal: true)
        #expect(cycles == 0)
        #expect(!Backend.doitSeRelancer(cyclesTotaux: cycles, derniereSortie: nil, maintenant: Date()))
    }

    @Test("un cycle qui n'est pas total remet le compteur à zéro, ancre en défaut ou non")
    func pasTotalRemetAZero() {
        for ancre in [Etat.joignable, .impossibleASonder(errno: 24)] {
            #expect(Backend.cyclesTotauxPourCycle(precedent: 2, ancre: ancre, defautTotal: false) == 0)
        }
    }
}
