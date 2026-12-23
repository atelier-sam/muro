import Foundation
import Testing
@testable import MonitorEngine

// Une connexion OAuth que l'application porte (PLAN V2 §2.4b) : l'identifiant d'application se lit au moment de servir,
// un seul client vit par identifiant (donc un seul rafraîchissement à la fois), et rien n'est lu sans connexion posée.
// Faux point de jeton sur la boucle locale (`ServeurLoopback`), jetons en mémoire : jamais le trousseau, jamais Spotify.

/// L'identifiant d'application, changeable en cours de banc, et le nombre de fois qu'il a été lu.
final class IdentifiantClientEssai: @unchecked Sendable {
    private let verrou = NSLock()
    private var _valeur: String?
    private var _lectures = 0
    init(_ v: String?) { _valeur = v }
    var lectures: Int { verrou.withLock { _lectures } }
    func poser(_ v: String?) { verrou.withLock { _valeur = v } }
    func lire() -> String? { verrou.withLock { _lectures += 1; return _valeur } }
}

@Suite(.serialized) struct ConnexionOAuthAppTests {
    /// Une réponse qui expire tout de suite (moins que la marge d'une minute) : chaque demande rafraîchit.
    static let reponseCourte = Data(#"{"access_token":"acces-1","token_type":"Bearer","expires_in":1,"refresh_token":"rafr-1"}"#.utf8)
    static let expires = JetonsOAuth(acces: "vieux", rafraichissement: "rafr-0", expireA: 1)

    static func connexion(_ serveur: ServeurLoopback?, rangement: any RangementOAuth,
                          identifiant: IdentifiantClientEssai) -> ConnexionOAuthApp {
        let jeton = serveur?.url ?? "https://compte.exemple.fr/jeton"
        return ConnexionOAuthApp(id: "essai", rangement: rangement, lireClientId: { identifiant.lire() }, configurer: {
            ConfigOAuth(autorisation: "https://compte.exemple.fr/autoriser", jeton: jeton, clientId: $0,
                        portees: ["lecture"], permettreBoucleLocale: true)
        })
    }

    @Test func sansConnexionPoseeRienNEstLuNiDemande() async {
        let identifiant = IdentifiantClientEssai("client-essai")
        let c = Self.connexion(nil, rangement: RangementOAuthMemoire(), identifiant: identifiant)
        #expect(await c.jeton() == .failure(.nonConnecte))
        #expect(await !c.estConnectee)
        #expect(identifiant.lectures == 0, "sans jetons, l'identifiant (le trousseau, le gestionnaire de secrets) n'est même pas lu")
    }

    @Test func sansIdentifiantValableRienNeCommence() async {
        for brut in [nil, "", "   ", "a b", "é"] as [String?] {
            let c = Self.connexion(nil, rangement: RangementOAuthMemoire(Self.expires), identifiant: IdentifiantClientEssai(brut))
            let ouvert = IdentifiantClientEssai(nil)
            let r = await c.autoriser(ouvrir: { _ in ouvert.poser("ouvert"); return true })
            guard case .failure(let e) = r else { Issue.record("« \(brut ?? "nil") » : autorisée"); continue }
            #expect(e == .sansIdentifiantClient, "« \(brut ?? "nil") »")
            #expect(ouvert.lire() == nil, "le navigateur ne s'ouvre pas sans identifiant")
            #expect(await c.jeton() == .failure(.sansIdentifiantClient))
        }
    }

    @Test func dixDemandesSimultaneesNeFontQuUnClientEtUnRafraichissement() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(delaiReponse: 0.2, corps: ClientOAuthTests.reponseJetons))
        defer { serveur.arreter() }
        let c = Self.connexion(serveur, rangement: RangementOAuthMemoire(Self.expires), identifiant: IdentifiantClientEssai("client-essai"))
        let resultats = await withTaskGroup(of: Result<String, EchecOAuth>.self) { g in
            for _ in 0..<10 { g.addTask { await c.jeton() } }
            var tous: [Result<String, EchecOAuth>] = []
            for await r in g { tous.append(r) }
            return tous
        }
        #expect(resultats.allSatisfy { $0 == .success("acces-1") })
        #expect(serveur.requetes == 1, "deux clients auraient rafraîchi deux fois (et le second jeton aurait remplacé le premier)")
    }

    @Test func unIdentifiantQuiChangeRefaitLeClient() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Self.reponseCourte))
        defer { serveur.arreter() }
        let identifiant = IdentifiantClientEssai(" client-a\n")
        let c = Self.connexion(serveur, rangement: RangementOAuthMemoire(Self.expires), identifiant: identifiant)
        #expect(await c.jeton() == .success("acces-1"))
        #expect(await c.jeton() == .success("acces-1"))
        identifiant.poser("client-b")
        #expect(await c.jeton() == .success("acces-1"))
        let envoyes = serveur.requetesRecues.map { ClientOAuthTests.champs($0.corps)["client_id"] }
        #expect(envoyes == ["client-a", "client-a", "client-b"], "l'identifiant nettoyé, puis le neuf dès qu'il est posé")
    }

    @Test func deconnecterEffaceLesJetons() async {
        let rangement = RangementOAuthMemoire(Self.expires)
        let c = Self.connexion(nil, rangement: rangement, identifiant: IdentifiantClientEssai("client-essai"))
        #expect(await c.estConnectee)
        await c.deconnecter()
        #expect(await !c.estConnectee)
        #expect(rangement.lire() == nil)
    }
}
