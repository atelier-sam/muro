// ServeurLoopback.swift
//
// Mini serveur HTTP/1.1 (keep-alive) sur 127.0.0.1, port éphémère, pour les bancs de sondes.
// JAMAIS le LAN : le processus xctest est bloqué par la confidentialité « Réseau local » de macOS
// vers un serveur du réseau local, le loopback ne l'est pas.
//
// Il compte ce que le client lui fait faire (connexions acceptées, requêtes, en-tête Cookie reçu) :
// c'est la mesure d'une session réutilisée (peu de connexions) contre une session par requête
// (une connexion par requête).

import Foundation
import Network
import Darwin

final class ServeurLoopback: @unchecked Sendable {

    struct Reglage: Sendable {
        var statut = 200
        /// Silence avant la réponse (le serveur « travaille »).
        var delaiReponse: TimeInterval = 0
        var cookie: String? = nil
        var location: String? = nil
        /// Réponse qui goutte : 100 octets annoncés, un toutes les 200 ms (20 s en tout). Le délai
        /// d'INACTIVITÉ d'un client ne la voit jamais expirer ; seule une échéance TOTALE le peut.
        var goutteAGoutte = false
        /// Corps servi à la place de « ok » (les bancs de plugins y mettent une réponse JSON).
        var corps: Data? = nil
        /// Un service qui RÉPÈTE ce qu'il a reçu : l'en-tête de requête de ce nom (« authorization ») revient dans le corps
        /// (« echo : <valeur> ») ET dans l'en-tête de réponse `X-Echo`. C'est ce que fait un service de débogage, ou une
        /// erreur qui cite l'en-tête refusé : le jeton d'un client revient chez lui, donc chez son module (C2).
        var echoDeLEntete: String? = nil
    }

    private let file = DispatchQueue(label: "serveur-loopback")
    private let verrou = NSLock()
    private var ecouteur: NWListener?
    private var reglage: Reglage
    private var _connexions = 0
    private var _requetes = 0
    private var _cookies: [String?] = []
    private var _tetes: [[String: String]] = []
    private var _detail: [RequeteRecue] = []
    private var _port: UInt16 = 0

    private init(_ reglage: Reglage) { self.reglage = reglage }

    static func demarrer(_ reglage: Reglage = Reglage()) async throws -> ServeurLoopback {
        let s = ServeurLoopback(reglage)
        try await s.ecouter()
        return s
    }

    var port: UInt16 { verrou.withLock { _port } }
    var url: String { "http://127.0.0.1:\(port)/ok" }
    var connexions: Int { verrou.withLock { _connexions } }
    var requetes: Int { verrou.withLock { _requetes } }
    /// En-tête `Cookie` reçu à chaque requête (nil = absent), dans l'ordre d'arrivée.
    var cookiesRecus: [String?] { verrou.withLock { _cookies } }
    /// Les en-têtes de chaque requête reçue (noms en minuscules → valeur), dans l'ordre d'arrivée : ce que les bancs de
    /// jetons lisent pour savoir ce qui est PARTI (un jeton qui ne doit pas partir ne figure dans aucune requête).
    var entetesRecus: [[String: String]] { verrou.withLock { _tetes } }

    /// Une requête reçue en entier : sa méthode, son chemin (avec la requête), son corps et ses en-têtes. Les bancs de
    /// COMMANDES y lisent ce qui est PARTI (méthode, adresse, corps JSON, jeton) et ce qui n'est pas parti.
    struct RequeteRecue: Sendable {
        let methode: String
        let chemin: String
        let corps: Data
        let entetes: [String: String]
    }
    var requetesRecues: [RequeteRecue] { verrou.withLock { _detail } }

    func regler(_ modif: (inout Reglage) -> Void) { verrou.withLock { modif(&reglage) } }
    func arreter() { ecouteur?.cancel(); ecouteur = nil }

    // MARK: - Écoute

    private final class UneFois: @unchecked Sendable {
        private let v = NSLock(); private var fait = false
        func premiere() -> Bool { v.withLock { defer { fait = true }; return !fait } }
    }

    private func ecouter() async throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [self] c in accepter(c) }
        ecouteur = l
        let une = UneFois()
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            l.stateUpdateHandler = { etat in
                switch etat {
                case .ready: if une.premiere() { k.resume() }
                case .failed(let e): if une.premiere() { k.resume(throwing: e) }
                default: break
                }
            }
            l.start(queue: file)
        }
        verrou.withLock { _port = l.port?.rawValue ?? 0 }
    }

    private func accepter(_ c: NWConnection) {
        verrou.withLock { _connexions += 1 }
        c.start(queue: file)
        lire(c, tampon: Data())
    }

    private func lire(_ c: NWConnection, tampon: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, fini, erreur in
            var t = tampon
            if let data { t.append(data) }
            let fin = Data("\r\n\r\n".utf8)
            while let r = t.range(of: fin) {
                let tete = String(decoding: t[..<r.lowerBound], as: UTF8.self)
                // Un `POST` ou un `PUT` porte un corps de `Content-Length` octets après l'en-tête : on l'attend en entier
                // (sans lui, ses octets se liraient comme le début de la requête suivante d'une connexion gardée).
                let longueur = Self.longueurAnnoncee(tete)
                let debut = t.distance(from: t.startIndex, to: r.upperBound)
                guard t.count - debut >= longueur else { break }
                let corps = Data(t[t.index(t.startIndex, offsetBy: debut)..<t.index(t.startIndex, offsetBy: debut + longueur)])
                t.removeSubrange(..<t.index(t.startIndex, offsetBy: debut + longueur))
                repondre(c, tete: tete, corps: corps)
            }
            if fini || erreur != nil { c.cancel(); return }
            lire(c, tampon: t)
        }
    }

    /// Le `Content-Length` annoncé par un en-tête (0 s'il n'y en a pas : une lecture sans corps).
    private static func longueurAnnoncee(_ tete: String) -> Int {
        for ligne in tete.components(separatedBy: "\r\n").dropFirst() {
            guard let i = ligne.firstIndex(of: ":"), ligne[..<i].lowercased() == "content-length" else { continue }
            return Int(ligne[ligne.index(after: i)...].trimmingCharacters(in: .whitespaces)) ?? 0
        }
        return 0
    }

    private func repondre(_ c: NWConnection, tete: String, corps corpsRecu: Data) {
        let ligneDeRequete = tete.components(separatedBy: "\r\n").first ?? ""
        let morceaux = ligneDeRequete.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        let cookie = tete.components(separatedBy: "\r\n")
            .first { $0.lowercased().hasPrefix("cookie:") }
            .map { String($0.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespaces) }
        var lues: [String: String] = [:]
        for ligne in tete.components(separatedBy: "\r\n").dropFirst() {
            guard let i = ligne.firstIndex(of: ":") else { continue }
            lues[ligne[..<i].lowercased()] = ligne[ligne.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let r = verrou.withLock { () -> Reglage in
            _requetes += 1; _cookies.append(cookie); _tetes.append(lues)
            _detail.append(RequeteRecue(methode: morceaux.first ?? "", chemin: morceaux.dropFirst().first ?? "",
                                        corps: corpsRecu, entetes: lues))
            return reglage
        }
        let recus = lues   // une copie : `lues` est une variable, et la fermeture est `@Sendable`
        let envoyer: @Sendable () -> Void = { [self] in
            let repete = r.echoDeLEntete.map { recus[$0.lowercased()] ?? "" }
            let corps = repete.map { Data("echo : \($0)".utf8) } ?? r.corps ?? Data("ok".utf8)
            let longueur = r.goutteAGoutte ? 100 : corps.count
            var en = "HTTP/1.1 \(r.statut) \(Self.texte(r.statut))\r\nContent-Type: text/plain\r\n"
                + "Content-Length: \(longueur)\r\n"
            if let repete { en += "X-Echo: \(repete)\r\n" }
            if let k = r.cookie { en += "Set-Cookie: \(k); Path=/\r\n" }
            if let l = r.location { en += "Location: \(l)\r\n" }
            en += "\r\n"
            if r.goutteAGoutte {
                c.send(content: Data(en.utf8), completion: .contentProcessed { _ in })
                goutte(c, restant: 100)
            } else {
                c.send(content: Data(en.utf8) + corps, completion: .contentProcessed { _ in })
            }
        }
        if r.delaiReponse > 0 { file.asyncAfter(deadline: .now() + r.delaiReponse, execute: envoyer) }
        else { envoyer() }
    }

    private func goutte(_ c: NWConnection, restant: Int) {
        guard restant > 0 else { return }
        file.asyncAfter(deadline: .now() + 0.2) { [self] in
            c.send(content: Data("x".utf8), completion: .contentProcessed { _ in })
            goutte(c, restant: restant - 1)
        }
    }

    private static func texte(_ statut: Int) -> String {
        switch statut {
        case 200: "OK"
        case 201: "Created"
        case 204: "No Content"
        case 302: "Found"
        case 307: "Temporary Redirect"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 500: "Internal Server Error"
        default: "Status"
        }
    }
}

// MARK: - Descripteurs ouverts du processus

/// Nombre de descripteurs de fichier ouverts par CE processus (sockets du client ET du serveur
/// loopback compris). Sert à vérifier qu'une série de sondes ne laisse rien derrière elle.
func descripteursOuvertsDuProcessus() -> Int {
    let octets = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0)
    guard octets > 0 else { return -1 }
    return Int(octets) / MemoryLayout<proc_fdinfo>.stride
}
