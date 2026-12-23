// ConnexionOAuthApp.swift
//
// Une connexion OAuth que l'APPLICATION porte pour une de ses unités (PLAN V2 §2.4b ; la première : Spotify pour
// Musique). Ce qui la distingue d'un `ClientOAuth` nu : son identifiant d'application (client id) se lit au moment de
// servir, parce qu'il peut être posé dans le trousseau après le lancement, et le client se refait quand il change.
//
// Un seul client vit par connexion : c'est lui qui garantit UN rafraîchissement à la fois pour tous ceux qui demandent
// un jeton (`ClientOAuth.jetonValable`).

import Foundation

public actor ConnexionOAuthApp {
    /// L'identifiant de la déclaration (« spotify ») : la ligne de Réglages › Connexions qu'elle sert.
    public nonisolated let id: String
    private let rangement: any RangementOAuth
    private let session: URLSession?
    private let lireClientId: @Sendable () async -> String?
    private let configurer: @Sendable (String) -> ConfigOAuth?
    private var client: ClientOAuth?
    private var clientIdServi: String?

    public init(id: String, rangement: any RangementOAuth, session: URLSession? = nil,
                lireClientId: @escaping @Sendable () async -> String?,
                configurer: @escaping @Sendable (String) -> ConfigOAuth?) {
        self.id = id; self.rangement = rangement; self.session = session
        self.lireClientId = lireClientId; self.configurer = configurer
    }

    /// Des jetons de l'application sont au trousseau (valables ou non). Ne lit pas leur valeur.
    public var estConnectee: Bool { rangement.lire() != nil }

    /// L'autorisation entière (navigateur, retour, échange, trousseau). Voir `ClientOAuth.autoriser`.
    public func autoriser(echeance: Duration = ClientOAuth.echeanceAutorisation,
                          ouvrir: @escaping @Sendable (URL) async -> Bool) async -> Result<Void, EchecOAuth> {
        switch await clientCourant() {
        case .failure(let e): return .failure(e)
        case .success(let c): return await c.autoriser(echeance: echeance, ouvrir: ouvrir).map { _ in () }
        }
    }

    /// Le jeton d'accès valable. Sans connexion posée, rien n'est lu d'autre (ni l'identifiant, ni le réseau).
    public func jeton() async -> Result<String, EchecOAuth> {
        guard rangement.lire() != nil else { return .failure(.nonConnecte) }
        switch await clientCourant() {
        case .failure(let e): return .failure(e)
        case .success(let c): return await c.jetonValable()
        }
    }

    /// « Déconnecter » : l'autorisation en cours s'arrête et les jetons de l'application sont effacés.
    public func deconnecter() async {
        await client?.deconnecter()
        rangement.effacer()
    }

    private func clientCourant() async -> Result<ClientOAuth, EchecOAuth> {
        guard let brut = await lireClientId() else { return .failure(.sansIdentifiantClient) }
        let id = brut.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return .failure(.sansIdentifiantClient) }
        // Relu APRÈS l'attente : deux demandes simultanées ne fabriquent pas deux clients (et deux rafraîchissements).
        if let client, clientIdServi == id { return .success(client) }
        guard let config = configurer(id) else { return .failure(.sansIdentifiantClient) }
        let c = ClientOAuth(config: config, rangement: rangement, session: session)
        client = c; clientIdServi = id
        return .success(c)
    }
}
