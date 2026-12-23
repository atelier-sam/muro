// RecepteurRetourOAuth.swift
//
// L'adresse de retour d'une autorisation (PLAN V2 §2.4) : un écouteur HTTP sur 127.0.0.1 SEULEMENT, port choisi par le
// système, ouvert pour UNE autorisation et refermé après elle.
//
// Ce qu'il accepte, et rien d'autre :
//  - `GET /retour-oauth?...` avec le `state` de cette autorisation → la page « connexion faite », et l'autorisation
//    reçoit son code (ou le refus de la personne) ;
//  - le même chemin avec un autre `state`, sans code, avec un paramètre en double → 400, et l'attente continue (une page
//    quelconque qui frapperait cette adresse ne peut ni injecter un code ni interrompre l'autorisation) ;
//  - toute autre requête (l'icône que le navigateur demande d'office) → 404.
// Une tête de requête de plus de 8 Ko, ou qui n'arrive pas en 10 secondes, ferme sa connexion ; 16 connexions à la fois
// au plus. Aucune page ne recopie ce qu'elle a reçu (ni code, ni état) : elle ne dit qu'une phrase écrite ici.
//
// Pourquoi Network.framework et un port libre : `NWListener` sur `127.0.0.1:0` ne se lie qu'à la boucle locale (aucune
// demande du pare-feu de macOS, aucune confidentialité « Réseau local »), et le port change à chaque autorisation.

import Foundation
import Network

public final class RecepteurRetourOAuth: @unchecked Sendable {

    public enum Issue: Equatable, Sendable {
        case code(String)
        case refus(String)
    }

    static let borneTete = 8192
    static let maxConnexions = 16
    static let delaiConnexion: TimeInterval = 10

    private let file = DispatchQueue(label: "recepteur-retour-oauth")
    private let verrou = NSLock()
    private let etat: String
    private var ecouteur: NWListener?
    private var connexions: [ObjectIdentifier: NWConnection] = [:]
    private var issue: Issue?
    private var attente: CheckedContinuation<Issue?, Never>?
    private var ferme = false
    private var _port: UInt16 = 0

    private init(etat: String) { self.etat = etat }

    /// Ouvre l'écouteur ; rend la main quand le port est connu.
    public static func ouvrir(etat: String) async -> Result<RecepteurRetourOAuth, EchecOAuth> {
        let r = RecepteurRetourOAuth(etat: etat)
        return await r.ecouter() ? .success(r) : .failure(.recepteur)
    }

    public var port: UInt16 { verrou.withLock { _port } }
    public var adresseRetour: String { OAuth.adresseRetour(port: port) }

    /// Attend l'issue (code ou refus) au plus `echeance`. nil : délai dépassé, ou récepteur fermé. Une issue arrivée
    /// avant l'appel est rendue tout de suite. Annuler la tâche qui attend ferme le récepteur.
    public func attendre(echeance: Duration) async -> Issue? {
        let delai = echeance
        let resultat = await withTaskGroup(of: Issue?.self) { groupe -> Issue? in
            groupe.addTask { [self] in await self.attendreIssue() }
            groupe.addTask {
                try? await Task.sleep(for: delai, clock: SuspendingClock())
                return nil
            }
            defer { groupe.cancelAll() }
            return await groupe.next() ?? nil
        }
        fermer()
        return resultat
    }

    private func attendreIssue() async -> Issue? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (k: CheckedContinuation<Issue?, Never>) in
                let pret: Issue?? = verrou.withLock {
                    if let issue { return .some(issue) }
                    if ferme { return .some(nil) }
                    attente = k
                    return .none
                }
                if let pret { k.resume(returning: pret) }
            }
        } onCancel: { [self] in
            fermer()
        }
    }

    /// Ferme l'écouteur et ses connexions. Sans effet la seconde fois.
    public func fermer() {
        typealias Fermeture = (NWListener?, [NWConnection], CheckedContinuation<Issue?, Never>?, Issue?)
        let (l, cs, k, deja): Fermeture = verrou.withLock {
            guard !ferme else { return (nil, [], nil, nil) }
            ferme = true
            defer { ecouteur = nil; connexions = [:]; attente = nil }
            return (ecouteur, Array(connexions.values), attente, issue)
        }
        l?.cancel()
        cs.forEach { $0.cancel() }
        k?.resume(returning: deja)
    }

    // MARK: - Écoute

    private final class UneFois: @unchecked Sendable {
        private let v = NSLock(); private var fait = false
        func premiere() -> Bool { v.withLock { defer { fait = true }; return !fait } }
    }

    private func ecouter() async -> Bool {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        params.acceptLocalOnly = true
        guard let l = try? NWListener(using: params) else { return false }
        l.newConnectionHandler = { [weak self] c in self?.accepter(c) }
        verrou.withLock { ecouteur = l }
        let une = UneFois()
        let pret = await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
            l.stateUpdateHandler = { etat in
                switch etat {
                case .ready: if une.premiere() { k.resume(returning: true) }
                case .failed, .cancelled: if une.premiere() { k.resume(returning: false) }
                default: break
                }
            }
            l.start(queue: file)
        }
        guard pret, let port = l.port?.rawValue, port != 0 else { fermer(); return false }
        verrou.withLock { _port = port }
        return true
    }

    private func accepter(_ c: NWConnection) {
        let admise: Bool = verrou.withLock {
            guard !ferme, connexions.count < Self.maxConnexions else { return false }
            connexions[ObjectIdentifier(c)] = c
            return true
        }
        guard admise else { c.cancel(); return }
        c.start(queue: file)
        // Une connexion ouverte d'avance par le navigateur, qui n'envoie jamais rien, ne garde pas sa place.
        file.asyncAfter(deadline: .now() + Self.delaiConnexion) { [weak self] in self?.oublier(c) }
        lire(c, tampon: Data())
    }

    private func oublier(_ c: NWConnection) {
        verrou.withLock { _ = connexions.removeValue(forKey: ObjectIdentifier(c)) }
        c.cancel()
    }

    private func lire(_ c: NWConnection, tampon: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: Self.borneTete) { [weak self] data, _, fini, erreur in
            guard let self else { c.cancel(); return }
            var t = tampon
            if let data { t.append(data) }
            if let fin = t.range(of: Data("\r\n\r\n".utf8)) {
                let tete = String(decoding: t[..<fin.lowerBound], as: UTF8.self)
                self.traiter(c, ligne: tete.components(separatedBy: "\r\n").first ?? "")
                return
            }
            if t.count >= Self.borneTete {
                self.repondre(c, statut: 431, page: nil)
                return
            }
            if fini || erreur != nil { self.oublier(c); return }
            self.lire(c, tampon: t)
        }
    }

    private func traiter(_ c: NWConnection, ligne: String) {
        switch OAuth.lireRetour(ligne: ligne, etatAttendu: etat) {
        case .etrangere:
            repondre(c, statut: 404, page: nil)
        case .invalide:
            repondre(c, statut: 400, page: PageRetourOAuth.invalide)
        case .code(let code):
            repondre(c, statut: 200, page: PageRetourOAuth.faite) { [weak self] in self?.terminer(.code(code)) }
        case .refus(let code):
            repondre(c, statut: 200, page: PageRetourOAuth.refusee) { [weak self] in self?.terminer(.refus(code)) }
        }
    }

    /// La première issue gagne ; les suivantes (un double clic, un retour rejoué) ne changent rien.
    private func terminer(_ i: Issue) {
        let k: CheckedContinuation<Issue?, Never>? = verrou.withLock {
            guard issue == nil, !ferme else { return nil }
            issue = i
            defer { attente = nil }
            return attente
        }
        k?.resume(returning: i)
    }

    private func repondre(_ c: NWConnection, statut: Int, page: String?, puis: (@Sendable () -> Void)? = nil) {
        let corps = Data((page ?? "").utf8)
        let texte: String = switch statut {
        case 200: "OK"
        case 400: "Bad Request"
        case 404: "Not Found"
        default: "Request Header Fields Too Large"
        }
        let tete = "HTTP/1.1 \(statut) \(texte)\r\n"
            + "Content-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(corps.count)\r\n"
            + "Cache-Control: no-store\r\n"
            + "Referrer-Policy: no-referrer\r\n"
            + "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r\n"
            + "Connection: close\r\n\r\n"
        c.send(content: Data(tete.utf8) + corps, completion: .contentProcessed { [weak self] _ in
            puis?()
            self?.oublier(c)
        })
    }
}

/// Les trois pages que le navigateur montre après le retour. Écrites ici, autonomes (aucune ressource extérieure), et
/// elles ne recopient rien de la requête.
enum PageRetourOAuth {
    // Le code vient d'arriver, l'échange contre les jetons n'a pas encore eu lieu et peut échouer : la page ne dit pas
    // « faite », elle renvoie au Dashboard, qui dit l'issue (revue Codex du 25/11/2026).
    static let faite = page(titre: "Autorisation reçue",
                            phrase: "Reviens dans l'app : elle termine la connexion et t'en dit l'issue. Tu peux fermer cet onglet.")
    static let refusee = page(titre: "Connexion refusée", phrase: "Rien n'a été enregistré. Tu peux fermer cet onglet.")
    static let invalide = page(titre: "Retour inattendu",
                               phrase: "Cette adresse ne correspond à aucune connexion en cours. Recommence depuis l'app.")

    static func page(titre: String, phrase: String) -> String {
        """
        <!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">\
        <title>\(titre)</title><style>body{font:17px -apple-system,system-ui,sans-serif;margin:0;display:grid;\
        place-items:center;min-height:100vh;background:#faf7f2;color:#2a2622}main{max-width:32rem;padding:2rem}\
        h1{font-size:1.6rem;margin:0 0 .5rem}@media(prefers-color-scheme:dark){body{background:#1d1b19;color:#eee7dd}}\
        </style></head><body><main><h1>\(titre)</h1><p>\(phrase)</p></main></body></html>
        """
    }
}
