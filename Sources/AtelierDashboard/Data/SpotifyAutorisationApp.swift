import Foundation
import MonitorEngine

// MARK: - L'API Web de Spotify, autorisée par l'application elle-même (PLAN V2 §2.4b)
//
// Sans Echo : l'application mène l'autorisation (PKCE, client public, aucun secret), reçoit le code sur 127.0.0.1 et
// garde les jetons au trousseau (`spotify.oauth_app`, un élément JSON). L'identifiant d'application (client id) est
// celui que Spotify donne à l'application inscrite sur son tableau de bord : `spotify.client_id` au trousseau, jamais
// écrit dans le code. Sur ce tableau de bord, l'adresse de retour à inscrire est `OAuth.adresseRetourAInscrire`
// (`http://127.0.0.1/retour-oauth`, sans port : Spotify accepte alors le port que le système choisit).
//
// Le flux par Echo (`EchoAutorisationSpotify.swift`) reste en service à côté, et il reste celui de l'utilisateur tant que le nouveau flux
// n'est pas prouvé sur son compte. `SpotifyWeb.accessToken` prend le jeton de l'application d'abord, et ne retombe sur
// Echo que si la connexion de l'application n'existe pas ou n'est plus utilisable (`repliSurEcho`).

public enum SpotifyApp {
    static let adresseAutorisation = "https://accounts.spotify.com/authorize"
    static let adresseJeton = "https://accounts.spotify.com/api/token"
    /// Les portées de Musique : lecture de l'état et de la file, gestes. Les mêmes que le flux par Echo (`package` : Echo,
    /// dans son module, les demande aussi).
    public static let portees = ["streaming", "user-read-playback-state", "user-modify-playback-state", "user-read-currently-playing"]

    /// L'identifiant d'application : le même que le flux par Echo (une seule application inscrite chez Spotify).
    static let cleClientId = SecretKey.spotifyClientId

    static func config(clientId: String) -> ConfigOAuth? {
        ConfigOAuth(autorisation: adresseAutorisation, jeton: adresseJeton, clientId: clientId, portees: portees)
    }

    /// LA connexion de l'application à Spotify (une seule : elle garantit un seul rafraîchissement à la fois).
    static let connexion = ConnexionOAuthApp(
        id: "spotify", rangement: RangementOAuthTrousseau.duDashboard(compte: "spotify.oauth_app"),
        lireClientId: { await SecretStore.valeur(cleClientId) }, configurer: { config(clientId: $0) })

    /// La connexion de l'application ne peut pas servir et ne servira pas sans geste : le flux par Echo prend le relais
    /// (s'il est posé). Une panne passagère (réseau, délai, fournisseur en panne) n'y retombe PAS : c'est le même point
    /// de jeton chez Spotify, il échouerait pareil, et on lirait un autre compte en silence.
    static func repliSurEcho(_ e: EchecOAuth) -> Bool {
        e.aReconnecter || e == .sansIdentifiantClient
    }

    /// L'ordre des deux chemins (`SpotifyWeb.accessToken`), à part pour être épinglé : `echo` n'est appelé que si la
    /// connexion de l'application ne peut pas servir.
    static func choisirJeton(app: @Sendable () async -> Result<String, EchecOAuth>,
                             echo: @Sendable () async -> String?) async -> String? {
        switch await app() {
        case .success(let t): return t
        case .failure(let e) where repliSurEcho(e): return await echo()
        case .failure: return nil
        }
    }
}

/// Les connexions que l'application porte elle-même, par identifiant de déclaration (`DeclarationConnexion.id`).
enum ConnexionsApp {
    static let toutes: [String: ConnexionOAuthApp] = [SpotifyApp.connexion.id: SpotifyApp.connexion]
}
