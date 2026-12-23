// Checks.swift
//
// Implémentation native Swift des checks HTTP / TCP, et l'aiguillage des autres types vers leur module (P2f).
// Mirror sémantique de src/checks.py — mêmes ok_codes par défaut, mêmes
// timeouts, même format de raw_status pour la compat state.json.
//
// HTTP   : URLSession PARTAGÉE (`ProbeSession.http`, créée une fois) avec redirect
//          désactivé (on accepte 3xx via ok_codes uniquement si listé, pas en
//          suivant le redirect).
// TCP    : Network framework NWConnection — async, plus moderne que sockets BSD.
// Les sondes privées (ssh-docker, ssh-json, plex-remote, netdata-alarms) : module du moteur du produit privé.

import Darwin
import Foundation

/// Résultat normalisé d'un check (miroir de CheckResult Python).
public struct CheckResult: Sendable, Hashable {
    public let ok: Bool
    public let statusCode: Int?
    public let latencyMs: Int
    public let error: String?
    public let rawStatus: String
    /// DÉFAUT DE SONDE : ce Mac n'a pas pu mesurer (plus de mémoire / de flux réseau pour le
    /// processus), ce n'est PAS le service qui a répondu mal. Un tel résultat ne touche JAMAIS
    /// l'état du service ni l'historique (le Backend le trie avant la machine à états) : le
    /// 04/11/2026, 30 services ont été comptés « en panne » alors que le processus n'ouvrait
    /// plus de connexion. `ok` y vaut false, mais « pas ok » ne veut pas dire « en panne ».
    public let probeFault: Bool
    /// errno du défaut (12, 55, 24, 23), pour l'avis et le journal. Informatif : `probeFault` fait foi.
    public let probeErrno: Int?

    public init(ok: Bool, statusCode: Int?, latencyMs: Int, error: String?, rawStatus: String,
         probeFault: Bool = false, probeErrno: Int? = nil) {
        self.ok = ok
        self.statusCode = statusCode
        self.latencyMs = latencyMs
        self.error = error
        self.rawStatus = rawStatus
        self.probeFault = probeFault
        self.probeErrno = probeErrno
    }

    /// Résultat d'une sonde que le Mac n'a pas pu faire (`code` = errno).
    public static func defautDeSonde(code: Int, latencyMs: Int) -> CheckResult {
        CheckResult(ok: false, statusCode: nil, latencyMs: latencyMs,
                    error: "le Mac ne peut plus ouvrir de connexion réseau (errno \(code))",
                    rawStatus: "sonde: le Mac ne peut plus sonder (errno \(code))",
                    probeFault: true, probeErrno: code)
    }
}

public enum Checks {

    // MARK: - Défaut de sonde

    /// Codes errno qui disent « CE processus ne peut plus ouvrir de flux », pas « la cible ne
    /// répond pas » : ENOMEM 12 (NECP « Cannot allocate memory », l'incident du 04/11),
    /// ENOBUFS 55, EMFILE 24, ENFILE 23. ECONNREFUSED, ETIMEDOUT, EHOSTUNREACH… restent de vraies
    /// pannes de la cible.
    static let errnoDefautDeSonde: Set<Int> = [Int(ENOMEM), Int(ENOBUFS), Int(EMFILE), Int(ENFILE)]

    /// Profondeur des causes (`NSUnderlyingError`) explorées sous l'erreur elle-même. Une
    /// `URLError` enveloppe une erreur CFNetwork qui enveloppe le POSIX : trois niveaux suffisent.
    static let profondeurCauses = 3

    /// Le code errno de défaut de sonde porté par `error` (directement, ou par l'une de ses
    /// causes sous-jacentes jusqu'à `profondeurCauses`), nil si ce n'en est pas un. Pur.
    public static func codeDefautDeSonde(_ error: Error) -> Int? {
        var courante: NSError? = error as NSError
        for _ in 0...profondeurCauses {
            guard let e = courante else { return nil }
            if e.domain == NSPOSIXErrorDomain, errnoDefautDeSonde.contains(e.code) { return e.code }
            courante = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return nil
    }

    static func estDefautDeSonde(_ error: Error) -> Bool { codeDefautDeSonde(error) != nil }

    // MARK: - HTTP

    /// GET sur l'URL. OK si status code dans `okCodes`. Redirect désactivé.
    ///
    /// Passe par `ProbeSession.http`, créée UNE fois : une session par requête a épuisé les flux
    /// réseau du processus après ~41 h (04/11/2026, cf ProbeSession). Le délai est tenu deux fois :
    /// `timeoutInterval` (inactivité) et une échéance TOTALE (`ProbeSession.executer`).
    static func checkHTTP(
        url: String,
        okCodes: [Int],
        timeoutSeconds: TimeInterval,
        session: URLSession = ProbeSession.http
    ) async -> CheckResult {
        let start = Date()
        guard let u = URL(string: url) else {
            return CheckResult(
                ok: false, statusCode: nil, latencyMs: 0,
                error: "invalid URL", rawStatus: "HTTP invalid URL"
            )
        }

        var request = URLRequest(url: u)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutSeconds

        do {
            let (_, response) = try await ProbeSession.executer(request, sur: session, echeance: timeoutSeconds)
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            guard let http = response as? HTTPURLResponse else {
                return CheckResult(
                    ok: false, statusCode: nil, latencyMs: elapsed,
                    error: "non-HTTP response", rawStatus: "HTTP error"
                )
            }
            let ok = okCodes.contains(http.statusCode)
            return CheckResult(
                ok: ok,
                statusCode: http.statusCode,
                latencyMs: elapsed,
                error: ok ? nil : "unexpected status \(http.statusCode)",
                rawStatus: "HTTP \(http.statusCode)"
            )
        } catch {
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            return resultatHTTP(pourErreur: error, latencyMs: elapsed, timeoutSeconds: timeoutSeconds)
        }
    }

    /// Verdict d'une requête HTTP qui a LEVÉ une erreur. Pur : testable sans réseau.
    ///
    /// Une annulation (arrêt du moteur) n'est jamais une panne du service sondé : elle porte son
    /// propre rawStatus, que le Backend ne laisse jamais atteindre la machine à états.
    static func resultatHTTP(pourErreur error: Error, latencyMs: Int,
                             timeoutSeconds: TimeInterval) -> CheckResult {
        // AVANT tout le reste : une URLError peut porter un POSIX 12 en cause sous-jacente.
        if let code = codeDefautDeSonde(error) {
            return .defautDeSonde(code: code, latencyMs: latencyMs)
        }
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            return CheckResult(ok: false, statusCode: nil, latencyMs: latencyMs,
                               error: "cancelled", rawStatus: "HTTP cancelled")
        }
        if let err = error as? URLError {
            let (raw, msg) = classifyURLError(err, timeout: timeoutSeconds)
            return CheckResult(ok: false, statusCode: nil, latencyMs: latencyMs,
                               error: msg, rawStatus: raw)
        }
        return CheckResult(ok: false, statusCode: nil, latencyMs: latencyMs,
                           error: "\(type(of: error)): \(error)", rawStatus: "HTTP error")
    }

    /// Classifie les URLError typiques en raw_status humain — miroir du
    /// catch Python (Timeout / SSLError / ConnectionError).
    private static func classifyURLError(
        _ err: URLError,
        timeout: TimeInterval
    ) -> (raw: String, msg: String) {
        switch err.code {
        case .timedOut:
            return ("HTTP timeout", "timeout after \(timeout)s")
        case .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet:
            return ("HTTP 000 (unreachable)", err.localizedDescription)
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
             .clientCertificateRejected, .clientCertificateRequired:
            return ("HTTP SSL error", "SSL: \(err.localizedDescription)")
        default:
            return ("HTTP error", err.localizedDescription)
        }
    }

    // MARK: - TCP (BSD socket direct via Darwin C API)
    //
    // NWConnection ne progresse pas vers .ready sans une op send/receive
    // explicite — donc systématiquement timeout sur nos checks "ping TCP only".
    // On utilise BSD socket() + connect() + select() avec non-blocking, qui
    // est exactement ce que fait `socket.create_connection` côté Python.

    /// Tente une connexion TCP host:port. OK si 3-way handshake aboutit.
    /// Non-blocking + select(timeout) pour respecter le delai max.
    static func checkTCP(
        host: String,
        port: Int,
        timeoutSeconds: TimeInterval
    ) async -> CheckResult {
        let start = Date()

        return await Task.detached(priority: .userInitiated) {
            let res = tcpConnectBlocking(host: host, port: port, timeoutSec: timeoutSeconds)
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            return res.toCheckResult(host: host, port: port, latencyMs: elapsed)
        }.value
    }

    // MARK: - Ancre réseau (self-santé du moniteur)

    /// Sonde la joignabilité d'une ancre réseau (passerelle, 1.1.1.1…).
    ///
    /// Renvoie `true` dès que l'hôte RÉPOND — connexion établie OU refusée
    /// (un RST prouve que l'hôte est là). Renvoie `false` uniquement sur
    /// timeout / pas de route / échec DNS : dans ce cas c'est le moniteur
    /// lui-même qui est aveugle, pas la cible. Sert au disjoncteur du Backend
    /// pour ne pas confondre « cible tombée » et « moniteur sans réseau ».
    /// Photographie de la flotte Docker de l'hôte : combien de conteneurs
    /// tournent, combien redémarrent en boucle.
    ///
    /// POURQUOI : l'ancre TCP prouve que la pile réseau de l'hôte répond, PAS
    /// qu'il peut servir. Mesuré le 2026-09-15 : le serveur à 71 % d'attente
    /// disque acceptait une connexion sur le port 22 en une milliseconde
    /// pendant que 29 checks HTTP sur 39 expiraient. L'ancre disait « je vois
    /// clair », le moniteur alertait — et les conteneurs allaient tous bien.
    ///
    /// `nil` = on n'a pas pu mesurer. C'est volontairement distinct de
    /// « flotte en panne » : une corroboration absente ne doit JAMAIS faire
    /// taire une alerte, seulement une corroboration POSITIVE le peut.
    public struct FlotteDocker: Equatable, Sendable {
        public let enMarche: Int
        public let enRedemarrage: Int
        public init(enMarche: Int, enRedemarrage: Int) {
            self.enMarche = enMarche
            self.enRedemarrage = enRedemarrage
        }
    }

    // La MESURE de la flotte (SSH sur l'hôte des conteneurs) est fournie par un module depuis P2f
    // (`ExtensionMoteur.flotte`) ; sans elle, aucune corroboration : l'alerte passe toujours.

    /// Ce que dit la sonde de l'ancre. TROIS états, pas deux : « l'ancre ne répond pas » (le Mac a perdu
    /// le réseau : cécité) n'est pas « le Mac ne peut plus ouvrir de socket » (EMFILE, ENFILE, ENOMEM,
    /// ENOBUFS : défaut de sonde). Les confondre faisait prendre la branche cécité à chaque cycle d'un
    /// épuisement de descripteurs : le compteur de défaut total revenait à zéro, la relance ne partait jamais.
    enum EtatAncre: Equatable, Sendable {
        /// L'hôte a répondu (connexion établie OU refusée : un RST prouve qu'il est là).
        case joignable
        /// Délai, pas de route, échec DNS : le moniteur n'a plus de réseau.
        case injoignable
        /// Le Mac n'a pas pu OUVRIR la sonde (errno 12, 55, 24 ou 23) : on ne sait RIEN de l'ancre.
        case impossibleASonder(errno: Int)
    }

    /// Verdict de l'ancre d'après le résultat TCP. Pur : testable sans socket.
    static func etatAncre(pour resultat: TCPConnectResult) -> EtatAncre {
        switch resultat {
        case .success, .refused: return .joignable
        case .failure: return .injoignable
        case .defautLocal(let code): return .impossibleASonder(errno: code)
        }
    }

    static func etatDeLAncre(
        host: String,
        port: Int,
        timeoutSeconds: TimeInterval,
        appels: AppelsTCP = AppelsTCP()
    ) async -> EtatAncre {
        await Task.detached(priority: .userInitiated) {
            etatAncre(pour: tcpConnectBlocking(host: host, port: port, timeoutSec: timeoutSeconds, appels: appels))
        }.value
    }

    /// Appels système de la sonde TCP, INJECTABLES : un épuisement de descripteurs (EMFILE) ne se provoque
    /// pas dans un processus de test partagé sans casser les tests voisins. Les valeurs par défaut sont
    /// les vrais appels.
    struct AppelsTCP: Sendable {
        var socket: @Sendable (Int32, Int32, Int32) -> Int32 = { Darwin.socket($0, $1, $2) }
        var connect: @Sendable (Int32, UnsafePointer<sockaddr>?, socklen_t) -> Int32 = {
            Darwin.connect($0, $1, $2)
        }
    }

    /// Tente connect TCP non-blocking avec select(timeout). Détaché du main actor
    /// pour bloquer sans gêner (les calls sont rapides en LAN — 1-50ms — mais
    /// peuvent atteindre `timeoutSec` en cas d'unreachable).
    ///
    /// L'errno est CAPTÉ au point d'échec (jamais relu plus tard : un `close` ou un log le change) et
    /// classé par `errnoDefautDeSonde` — seuls 12, 55, 24 et 23 disent « ce processus ne peut plus ouvrir
    /// de socket ». ECONNREFUSED, EHOSTUNREACH, ETIMEDOUT… restent des verdicts sur la CIBLE.
    static func tcpConnectBlocking(
        host: String,
        port: Int,
        timeoutSec: TimeInterval,
        appels: AppelsTCP = AppelsTCP()
    ) -> TCPConnectResult {
        // Résolution DNS via getaddrinfo (supporte IPv4 + IPv6, AAAA-fallback).
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var infoPtr: UnsafeMutablePointer<addrinfo>?
        let rc = getaddrinfo(host, "\(port)", &hints, &infoPtr)
        guard rc == 0, let info = infoPtr else {
            // getaddrinfo ne pose errno que pour EAI_SYSTEM ; EAI_MEMORY, c'est ENOMEM sans errno.
            let e = errno
            if rc == EAI_MEMORY { return .defautLocal(Int(ENOMEM)) }
            if rc == EAI_SYSTEM, let code = codeLocal(e) { return .defautLocal(code) }
            return .failure("DNS resolution failed for \(host)")
        }
        defer { freeaddrinfo(info) }

        let fd = appels.socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
        guard fd >= 0 else {
            let e = errno
            if let code = codeLocal(e) { return .defautLocal(code) }
            return .failure("socket() failed: \(message(e))")
        }
        defer { close(fd) }
        // select() ne sait pas adresser un descripteur >= FD_SETSIZE : `fdSet` écrirait hors du fd_set.
        // Un Mac qui en est là a de toute façon un problème de descripteurs, pas une cible muette.
        guard fd < FD_SETSIZE else { return .defautLocal(Int(EMFILE)) }

        // Mode non-blocking pour pouvoir respecter le timeout via select().
        let oldFlags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, oldFlags | O_NONBLOCK)

        let connectRc = appels.connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen)
        if connectRc == 0 {
            return .success  // connect immédiat (loopback typiquement)
        }
        let connectErrno = errno
        guard connectErrno == EINPROGRESS else {
            if connectErrno == ECONNREFUSED { return .refused }
            if let code = codeLocal(connectErrno) { return .defautLocal(code) }
            return .failure(message(connectErrno))
        }

        // Attend que le socket soit writable (handshake terminé) avec timeout.
        var writeSet = fd_set()
        fdZero(&writeSet)
        fdSet(fd, &writeSet)

        let sec = time_t(timeoutSec)
        let usec: __darwin_suseconds_t = __darwin_suseconds_t((timeoutSec - Double(sec)) * 1_000_000)
        var tv = timeval(tv_sec: sec, tv_usec: usec)

        let nReady = select(fd + 1, nil, &writeSet, nil, &tv)
        if nReady == 0 {
            return .failure("timeout after \(timeoutSec)s")
        }
        if nReady < 0 {
            let e = errno
            if let code = codeLocal(e) { return .defautLocal(code) }
            return .failure("select() failed: \(message(e))")
        }

        // Vérifier l'erreur réelle sur la socket (peut être EHOSTUNREACH même
        // si select a indiqué writable).
        var sockErr: Int32 = 0
        var sockErrLen: socklen_t = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &sockErr, &sockErrLen)
        if sockErr != 0 {
            if sockErr == ECONNREFUSED { return .refused }
            if let code = codeLocal(sockErr) { return .defautLocal(code) }
            return .failure(String(cString: strerror(sockErr)))
        }
        return .success
    }

    /// errno → code de défaut de sonde, nil si c'est un verdict sur la cible.
    private static func codeLocal(_ e: Int32) -> Int? {
        errnoDefautDeSonde.contains(Int(e)) ? Int(e) : nil
    }

    enum TCPConnectResult: Equatable {
        case success
        case refused          // l'hôte a répondu par un RST → il EST joignable
        case failure(String)
        /// Le Mac n'a pas pu OUVRIR la connexion (errno 12, 55, 24, 23) : rien n'est dit de la cible.
        case defautLocal(Int)

        func toCheckResult(host: String, port: Int, latencyMs: Int) -> CheckResult {
            switch self {
            case .success:
                return CheckResult(
                    ok: true, statusCode: nil, latencyMs: latencyMs,
                    error: nil, rawStatus: "TCP \(host):\(port)"
                )
            case .refused:
                return CheckResult(
                    ok: false, statusCode: nil, latencyMs: latencyMs,
                    error: "connection refused", rawStatus: "TCP refused"
                )
            case .failure(let msg):
                let raw = msg.contains("timeout") ? "TCP timeout" : "TCP \(msg)"
                return CheckResult(
                    ok: false, statusCode: nil, latencyMs: latencyMs,
                    error: msg, rawStatus: raw
                )
            case .defautLocal(let code):
                return .defautDeSonde(code: code, latencyMs: latencyMs)
            }
        }
    }

    private static func message(_ e: Int32) -> String {
        String(cString: strerror(e))
    }

    // Helpers FD_ZERO / FD_SET pour fd_set Swift. Apple ne les expose pas en
    // tant que macros utilisables direct — réimplémentation portable.
    private static func fdZero(_ set: inout fd_set) {
        withUnsafeMutablePointer(to: &set.fds_bits) { ptr in
            ptr.withMemoryRebound(to: Int32.self, capacity: 32) { ints in
                for i in 0..<32 { ints[i] = 0 }
            }
        }
    }

    private static func fdSet(_ fd: Int32, _ set: inout fd_set) {
        let wordIndex = Int(fd) >> 5
        let bitIndex = Int(fd) & 31
        withUnsafeMutablePointer(to: &set.fds_bits) { ptr in
            ptr.withMemoryRebound(to: Int32.self, capacity: 32) { ints in
                ints[wordIndex] |= (Int32(1) << bitIndex)
            }
        }
    }

    // MARK: - Dispatch

    /// Dispatch sur le bon checker selon ServiceConfig.type : les sondes du cœur ici, les autres par le registre
    /// (`RegistreMoteur`, un type inscrit par un module), et un type que personne n'a inscrit rend l'ambre qui le dit
    /// (`CheckResult.typeInconnu`), sans E/S. Depuis P2f, les sondes de l'atelier (ssh-docker, ssh-json, plex-remote,
    /// netdata-alarms) vivent dans leur module.
    static func runCheck(_ svc: ServiceConfig, registre: RegistreMoteur = .produit) async -> CheckResult {
        switch svc.type {
        case .http:
            guard let url = svc.url else {
                return CheckResult(
                    ok: false, statusCode: nil, latencyMs: 0,
                    error: "missing url", rawStatus: "config error"
                )
            }
            return await checkHTTP(url: url, okCodes: svc.okCodes, timeoutSeconds: svc.timeoutSeconds)
        case .tcp:
            guard let host = svc.host, let port = svc.port else {
                return CheckResult(
                    ok: false, statusCode: nil, latencyMs: 0,
                    error: "missing host/port", rawStatus: "config error"
                )
            }
            return await checkTCP(host: host, port: port, timeoutSeconds: svc.timeoutSeconds)
        case .json:
            guard svc.url != nil || svc.path != nil else {
                return CheckResult(
                    ok: false, statusCode: nil, latencyMs: 0,
                    error: "missing url or path", rawStatus: "config error"
                )
            }
            return await checkJSON(url: svc.url, path: svc.path, maxAge: svc.maxAgeSeconds,
                                   timeoutSeconds: svc.timeoutSeconds)
        default:
            guard let sonde = registre.sonde(svc.type) else { return .typeInconnu(svc.type) }
            return await sonde.verifier(svc)
        }
    }
}
