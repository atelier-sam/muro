// ProbeSession.swift
//
// UNE session réseau pour toutes les sondes HTTP du moteur, créée une seule fois.
//
// POURQUOI (mesuré le 04/11/2026) : `checkHTTP` créait une URLSession éphémère PAR requête
// (33 sondes toutes les 30 s), et le transport Netdata une par lecture (carte serveur : toutes
// les 3 s). Après ~41 h, le processus ne pouvait plus ouvrir de flux réseau :
// `NECP_CLIENT_ACTION_ADD_FLOW … [12: Cannot allocate memory]`, connexions numérotées C308029.
// Toutes les sondes échouaient en 40 ms (NSPOSIXErrorDomain 12, pas une URLError) et le mur
// peignait 30 services « en panne » qui tournaient. Apple déconseille ce motif : une session se
// crée UNE fois et se réutilise. Sa réutilisation garde aussi les connexions ouvertes d'une sonde
// à l'autre, comme le ferait un vrai client.
//
// Une session PARTAGÉE n'est sûre que sans état partagé entre sondes — d'où chaque réglage ci-dessous.

import Foundation

public enum ProbeSession {

    /// Celui du PRODUIT (P4) : dans le produit privé, le nom historique de la sonde suivi de `/1.0 (swift)`, comme avant.
    public static let userAgent = IdentiteProduit.courante.agentSondes

    /// Plafond de sécurité d'une requête entière. Chaque sonde porte SON délai (par service) :
    /// il est posé sur la requête (`URLRequest.timeoutInterval`) et tenu par `executer`, parce que
    /// le délai de ressource d'une session partagée ne peut pas varier d'un service à l'autre.
    static let plafondRessource: TimeInterval = 120

    /// Défaut : 6 par hôte. ~20 sondes visent 192.0.2.1 dans le même cycle : à 6, les autres
    /// feraient la QUEUE, et l'attente compterait dans leur latence (faux délais).
    static let connexionsParHote = 64

    /// Réglages communs des sessions de sonde, SANS aucun état partagé entre deux requêtes :
    /// une sonde ne doit jamais recevoir les cookies posés par la précédente, ni une réponse en
    /// cache, ni des identifiants mémorisés.
    public static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.urlCredentialStorage = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpMaximumConnectionsPerHost = connexionsParHote
        c.timeoutIntervalForResource = plafondRessource
        // Une sonde qui ATTEND le réseau n'échoue jamais : elle masquerait la panne qu'elle cherche.
        c.waitsForConnectivity = false
        c.httpAdditionalHeaders = ["User-Agent": userAgent]
        return c
    }

    /// Session des sondes `http` : toutes refusent les redirections (cf `NoRedirectDelegate`).
    public static let http: URLSession = URLSession(
        configuration: configuration(),
        delegate: NoRedirectDelegate(),
        delegateQueue: nil
    )

    /// Exécute `request` sur `session` avec une ÉCHÉANCE TOTALE de `echeance` secondes.
    ///
    /// Le délai de la requête (`timeoutInterval`) est un délai d'INACTIVITÉ : une réponse qui
    /// goutte à goutte ne l'atteint jamais. L'échéance, elle, borne la requête entière — attente
    /// dans la file de l'hôte comprise. Course de deux tâches ; la perdante est annulée.
    ///
    /// - Dépassement → `URLError(.timedOut)` (même verdict « HTTP timeout » qu'avant).
    /// - Annulation du moteur → l'annulation remonte telle quelle (`CancellationError` ou
    ///   `URLError(.cancelled)`) : ce n'est PAS une panne du service sondé.
    ///
    /// Horloge « suspendante » : le sommeil du Mac ne compte pas, sinon toutes les sondes en vol
    /// expireraient d'un coup au réveil.
    public static func executer(_ request: URLRequest, sur session: URLSession,
                         echeance: TimeInterval) async throws -> (Data, URLResponse) {
        enum Issue: Sendable { case reponse(Data, URLResponse), echeance }
        let delai = Duration.seconds(max(0.001, echeance))
        let issue = try await withThrowingTaskGroup(of: Issue.self) { group -> Issue in
            group.addTask {
                let (data, response) = try await session.data(for: request)
                return .reponse(data, response)
            }
            group.addTask {
                try await Task.sleep(for: delai, clock: SuspendingClock())
                return .echeance
            }
            defer { group.cancelAll() }
            guard let premiere = try await group.next() else { throw URLError(.unknown) }
            return premiere
        }
        switch issue {
        case .reponse(let data, let response): return (data, response)
        case .echeance: throw URLError(.timedOut)
        }
    }
}

// MARK: - URLSession delegate : pas de suivi de redirect

/// On refuse les redirections (équivalent allow_redirects=False de Python).
/// Important : sinon URLSession suit la redirect, on perdrait le 301/302 raw.
/// Posé au niveau de la SESSION (partagée) : il vaut pour toutes les sondes `http`.
final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // nil = ne suit PAS, le response status code est exposé tel quel.
        completionHandler(nil)
    }
}
