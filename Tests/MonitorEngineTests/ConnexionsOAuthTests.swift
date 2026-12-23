// ConnexionsOAuthTests.swift
//
// Le moteur OAuth de l'application (PLAN V2 §2.4) : PKCE, adresse d'autorisation, retour local, jetons, client.
// Aucun vrai fournisseur : le « navigateur » est une fermeture qui lit l'adresse d'autorisation et frappe l'adresse de
// retour comme le ferait le fournisseur après le consentement ; le point de jeton est un `ServeurLoopback`. Tout reste
// sur 127.0.0.1.

import Foundation
import Testing
@testable import MonitorEngine

// MARK: - Pièces pures

@Suite struct DefiPKCETests {
    /// Oracle indépendant : `printf %s "$V" | openssl dgst -sha256 -binary | base64 | tr '+/' '-_' | tr -d '='`.
    @Test func leDefiEstLEmpreinteSHA256DuVerificateurEnBase64URL() throws {
        let d = try #require(DefiPKCE(verificateur: "dBjftJeZ4CVP-mJ92BxVQ2r9nJPlRsKZ3FH6fLHvYH8"))
        #expect(d.defi == "GjiHygblhWK-gJ1ReO8j22yhQHQQXomgPdv82xeYrgQ")
        #expect(DefiPKCE.methode == "S256")
    }

    @Test func unVerificateurHorsAlphabetOuHorsLongueurEstRefuse() {
        #expect(DefiPKCE(verificateur: String(repeating: "a", count: 42)) == nil)
        #expect(DefiPKCE(verificateur: String(repeating: "a", count: 43)) != nil)
        #expect(DefiPKCE(verificateur: String(repeating: "a", count: 128)) != nil)
        #expect(DefiPKCE(verificateur: String(repeating: "a", count: 129)) == nil)
        #expect(DefiPKCE(verificateur: String(repeating: "a", count: 42) + "+") == nil)
        #expect(DefiPKCE(verificateur: String(repeating: "a", count: 42) + "é") == nil)
    }

    @Test func unVerificateurNeufTientDansLAlphabetEtChangeAChaqueFois() throws {
        let a = try #require(DefiPKCE.nouveau()), b = try #require(DefiPKCE.nouveau())
        #expect(a.verificateur.utf8.count == 64)
        #expect(a.verificateur.utf8.allSatisfy(DefiPKCE.nonReserve))
        #expect(a != b)
        #expect(egauxEnTempsConstant("abc", "abc"))
        #expect(!egauxEnTempsConstant("abc", "abd"))
        #expect(!egauxEnTempsConstant("abc", "abcd"))
        #expect(!egauxEnTempsConstant("", "a"))
    }
}

@Suite struct ConfigOAuthTests {
    static func config(autorisation: String = "https://compte.exemple.fr/autoriser",
                       jeton: String = "https://compte.exemple.fr/jeton", clientId: String = "abc123",
                       portees: [String] = ["lecture"], boucle: Bool = false) -> ConfigOAuth? {
        ConfigOAuth(autorisation: autorisation, jeton: jeton, clientId: clientId, portees: portees, permettreBoucleLocale: boucle)
    }

    @Test func seulHttpsPasseHorsDesBancs() {
        #expect(Self.config() != nil)
        #expect(Self.config(autorisation: "http://compte.exemple.fr/autoriser") == nil)
        #expect(Self.config(jeton: "http://compte.exemple.fr/jeton") == nil)
        #expect(Self.config(jeton: "http://127.0.0.1:9/jeton") == nil, "la boucle locale n'est permise qu'aux bancs")
        #expect(Self.config(jeton: "http://127.0.0.1:9/jeton", boucle: true) != nil)
        #expect(Self.config(jeton: "http://10.0.0.1/jeton", boucle: true) == nil)
        #expect(Self.config(autorisation: "https://moi:mdp@compte.exemple.fr/a") == nil)
        #expect(Self.config(autorisation: "https://compte.exemple.fr/a#x") == nil)
        #expect(Self.config(autorisation: "ftp://compte.exemple.fr/a") == nil)
    }

    @Test func uneAdresseQuiPoseDejaUnParametreReserveEstRefusee() {
        #expect(Self.config(autorisation: "https://c.exemple.fr/a?audience=api") != nil)
        for p in ["redirect_uri=x", "client_id=x", "code_challenge_method=plain", "STATE=x", "scope=tout", "response_type=token"] {
            #expect(Self.config(autorisation: "https://c.exemple.fr/a?\(p)") == nil, "\(p)")
        }
    }

    @Test func identifiantEtPorteesHorsAlphabetSontRefuses() {
        #expect(Self.config(clientId: "") == nil)
        #expect(Self.config(clientId: "a b") == nil)
        #expect(Self.config(clientId: String(repeating: "a", count: 201)) == nil)
        #expect(Self.config(portees: []) != nil)
        #expect(Self.config(portees: ["user-read-playback-state", "streaming"]) != nil)
        #expect(Self.config(portees: ["a b"]) == nil)
        #expect(Self.config(portees: ["a\"b"]) == nil)
        #expect(Self.config(portees: ["a\\b"]) == nil)
        #expect(Self.config(portees: ["x", "x"]) == nil, "une portée en double")
        #expect(Self.config(portees: (0..<17).map { "p\($0)" }) == nil)
    }
}

@Suite struct AdresseAutorisationTests {
    @Test func lAdresseGardeLesParametresDuFournisseurEtEncodeStrictementLesNotres() throws {
        let c = try #require(ConfigOAuth(autorisation: "https://c.exemple.fr/autoriser?audience=api", jeton: "https://c.exemple.fr/j",
                                         clientId: "abc+def&x", portees: ["user-read", "streaming"]))
        let d = try #require(DefiPKCE(verificateur: String(repeating: "v", count: 50)))
        let url = try #require(OAuth.urlAutorisation(c, redirection: "http://127.0.0.1:5555/retour-oauth", etat: "e-1", defi: d))
        let comp = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(comp.scheme == "https" && comp.host == "c.exemple.fr" && comp.path == "/autoriser")
        let q = comp.percentEncodedQuery ?? ""
        // `+` et `&` d'un identifiant ne se lisent jamais comme une espace ou un paramètre de plus chez le fournisseur.
        #expect(q.contains("client_id=abc%2Bdef%26x"))
        #expect(q.contains("scope=user-read%20streaming"))
        #expect(q.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A5555%2Fretour-oauth"))
        let items = Dictionary(uniqueKeysWithValues: (comp.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items == [
            "audience": "api", "response_type": "code", "client_id": "abc+def&x",
            "redirect_uri": "http://127.0.0.1:5555/retour-oauth", "state": "e-1",
            "code_challenge_method": "S256", "code_challenge": d.defi, "scope": "user-read streaming",
        ])
    }

    @Test func lesRequetesDeJetonSontDesFormulairesDeClientPublic() throws {
        let c = try #require(ConfigOAuthTests.config())
        let d = try #require(DefiPKCE(verificateur: String(repeating: "v", count: 50)))
        let r = OAuth.requeteEchange(c, code: "c/d+e", redirection: "http://127.0.0.1:1/retour-oauth", defi: d)
        #expect(r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(r.value(forHTTPHeaderField: "Authorization") == nil, "client public : aucun secret")
        #expect(String(decoding: r.httpBody ?? Data(), as: UTF8.self)
            == "grant_type=authorization_code&code=c%2Fd%2Be&redirect_uri=http%3A%2F%2F127.0.0.1%3A1%2Fretour-oauth"
            + "&client_id=abc123&code_verifier=\(d.verificateur)")
        let f = OAuth.requeteRafraichissement(c, rafraichissement: "r=1")
        #expect(String(decoding: f.httpBody ?? Data(), as: UTF8.self) == "grant_type=refresh_token&refresh_token=r%3D1&client_id=abc123")
    }
}

@Suite struct RetourOAuthTests {
    func lire(_ cible: String, methode: String = "GET") -> LectureRetourOAuth {
        OAuth.lireRetour(ligne: "\(methode) \(cible) HTTP/1.1", etatAttendu: "etat-ok")
    }

    @Test func leBonRetourRendLeCodeDecode() {
        #expect(lire("/retour-oauth?code=AQ%2Fx-1&state=etat-ok") == .code("AQ/x-1"))
        #expect(lire("/retour-oauth?state=etat-ok&code=z") == .code("z"))
    }

    @Test func unRetourQuiNeVientPasDeNotreAutorisationEstInvalideSansLInterrompre() {
        #expect(lire("/retour-oauth?code=z&state=autre") == .invalide)
        #expect(lire("/retour-oauth?code=z") == .invalide)
        #expect(lire("/retour-oauth?state=etat-ok") == .invalide)
        #expect(lire("/retour-oauth?code=&state=etat-ok") == .invalide)
        #expect(lire("/retour-oauth?code=a&code=b&state=etat-ok") == .invalide, "un paramètre en double")
        #expect(lire("/retour-oauth?code=a&state=etat-ok&state=etat-ok") == .invalide)
        #expect(lire("/retour-oauth?code=a&state=etat-ok", methode: "POST") == .invalide)
        #expect(lire("/retour-oauth?error=access_denied&state=autre") == .invalide, "un refus forgé n'arrête rien")
    }

    @Test func leRefusDeLaPersonneSeLitAvecSonCodeNettoye() {
        #expect(lire("/retour-oauth?error=access_denied&state=etat-ok") == .refus("access_denied"))
        #expect(lire("/retour-oauth?error=%3Cscript%3Ebad&state=etat-ok") == .refus(""), "un code hors liste n'est pas repris")
        #expect(lire("/retour-oauth?error=appelle_le_0612345678&state=etat-ok") == .refus(""),
                "un texte du fournisseur aux lettres permises n'entre pas non plus dans la phrase")
    }

    @Test func toutAutreRequeteEstEtrangere() {
        #expect(lire("/favicon.ico") == .etrangere)
        #expect(lire("/retour-oauth/x?code=z&state=etat-ok") == .etrangere)
        #expect(OAuth.lireRetour(ligne: "GET /retour-oauth?code=z&state=etat-ok", etatAttendu: "etat-ok") == .etrangere)
        #expect(OAuth.lireRetour(ligne: "n'importe quoi", etatAttendu: "etat-ok") == .etrangere)
        #expect(lire("http://ailleurs/retour-oauth?code=z&state=etat-ok") == .etrangere)
    }
}

@Suite struct JetonsOAuthTests {
    let maintenant = Date(timeIntervalSince1970: 1_000_000)

    func decoder(_ json: String, statut: Int = 200, precedent: String? = "ancien") -> Result<JetonsOAuth, EchecOAuth> {
        OAuth.decoderJetons(statut: statut, corps: Data(json.utf8), maintenant: maintenant, precedent: precedent)
    }

    @Test func uneReponseNominaleSeLitEtSonEcheanceSeCalcule() {
        #expect(decoder(#"{"access_token":"a1","token_type":"Bearer","expires_in":3600,"refresh_token":"r2"}"#)
            == .success(JetonsOAuth(acces: "a1", rafraichissement: "r2", expireA: 1_003_600)))
        #expect(decoder(#"{"access_token":"a1","token_type":"bearer"}"#)
            == .success(JetonsOAuth(acces: "a1", rafraichissement: "ancien", expireA: 1_003_600)),
                "sans durée : une heure ; sans rafraîchissement neuf : l'ancien reste")
        #expect(decoder(#"{"access_token":"a1","token_type":"Bearer","expires_in":99999999999}"#)
            == .success(JetonsOAuth(acces: "a1", rafraichissement: "ancien", expireA: 1_000_000 + OAuth.dureeMax)))
    }

    @Test func uneReponseMalFormeeEstIllisible() {
        for json in [#"{"token_type":"Bearer"}"#, #"{"access_token":"a b","token_type":"Bearer"}"#,
                     #"{"access_token":"a","token_type":"mac"}"#, #"{"access_token":"a"}"#,
                     #"{"access_token":"a","token_type":"Bearer","expires_in":0}"#,
                     #"{"access_token":"a","token_type":"Bearer","expires_in":"3600"}"#,
                     #"{"access_token":"a","token_type":"Bearer","expires_in":true}"#,
                     #"{"access_token":"a","token_type":"Bearer","expires_in":-5}"#,
                     #"{"access_token":"a","token_type":"Bearer","refresh_token":5}"#, "pas du json"] {
            #expect(decoder(json) == .failure(.reponseIllisible), "\(json)")
        }
        let geant = #"{"access_token":"a","token_type":"Bearer","x":""# + String(repeating: "x", count: 70_000) + #""}"#
        #expect(decoder(geant) == .failure(.reponseIllisible))
    }

    @Test func lesRefusSeDisentParLeurCause() {
        #expect(decoder(#"{"error":"invalid_grant","error_description":"Refresh token revoked"}"#, statut: 400) == .failure(.autorisationRetiree))
        #expect(decoder(#"{"error":"invalid_client"}"#, statut: 401) == .failure(.clientRefuse))
        #expect(decoder(#"{"error":"invalid_request"}"#, statut: 400) == .failure(.refusFournisseur("invalid_request")))
        #expect(decoder(#"{"error":"ton_compte_est_bloque_appelle_le_0612345678"}"#, statut: 400) == .failure(.refusFournisseur("")))
        #expect(EchecOAuth.refusFournisseur("").phrase == "Le service a refusé la connexion.")
        #expect(decoder("", statut: 503) == .failure(.fournisseurEnPanne(503)))
        #expect(decoder("", statut: 302) == .failure(.refusFournisseur("HTTP 302")))
        #expect(EchecOAuth.autorisationRetiree.aReconnecter && !EchecOAuth.injoignable.aReconnecter)
    }
}

// MARK: - Récepteur et client, sur la boucle locale

/// Le « navigateur » des bancs : il lit l'adresse d'autorisation (ce que la page du fournisseur reçoit) et frappe
/// l'adresse de retour comme le fournisseur le ferait après le consentement.
final class FauxNavigateurOAuth: @unchecked Sendable {
    private let verrou = NSLock()
    private var _vue: URLComponents?
    var vue: URLComponents? { verrou.withLock { _vue } }
    let session = URLSession(configuration: .ephemeral)

    func parametre(_ n: String) -> String? { vue?.queryItems?.first { $0.name == n }?.value }

    /// Rend la fermeture `ouvrir` : `retour` construit la requête de retour à partir de l'adresse d'autorisation.
    func ouvrir(retour: @escaping @Sendable (_ redirection: String, _ etat: String) -> String?) -> @Sendable (URL) async -> Bool {
        { [self] url in
            let comp = URLComponents(url: url, resolvingAgainstBaseURL: false)
            verrou.withLock { _vue = comp }
            guard let redirection = parametre("redirect_uri"), let etat = parametre("state") else { return false }
            if let cible = retour(redirection, etat), let u = URL(string: cible) {
                _ = try? await session.data(from: u)
            }
            return true
        }
    }

    static func get(_ adresse: String) async -> Int? {
        guard let u = URL(string: adresse),
              let (_, r) = try? await URLSession(configuration: .ephemeral).data(from: u) else { return nil }
        return (r as? HTTPURLResponse)?.statusCode
    }
}

@Suite(.serialized) struct RecepteurRetourOAuthTests {
    @Test func leRecepteurEcouteSurLaBoucleLocaleEtNeRendQueLeBonRetour() async throws {
        let r = try await RecepteurRetourOAuth.ouvrir(etat: "e1").get()
        #expect(r.adresseRetour.hasPrefix("http://127.0.0.1:"))
        #expect(r.adresseRetour.hasSuffix("/retour-oauth"))
        #expect(await FauxNavigateurOAuth.get("http://127.0.0.1:\(r.port)/favicon.ico") == 404)
        #expect(await FauxNavigateurOAuth.get(r.adresseRetour + "?code=forge&state=autre") == 400)
        #expect(await FauxNavigateurOAuth.get(r.adresseRetour + "?code=bon&state=e1") == 200)
        // Un second retour (double clic, retour rejoué) reçoit sa page mais ne remplace pas le premier code.
        #expect(await FauxNavigateurOAuth.get(r.adresseRetour + "?code=second&state=e1") == 200)
        #expect(await r.attendre(echeance: .seconds(5)) == .code("bon"), "la première issue gagne, le retour forgé n'a rien pris")
        #expect(await FauxNavigateurOAuth.get(r.adresseRetour + "?code=x&state=e1") == nil, "fermé après l'issue")
    }

    @Test func lEcheanceRendNilEtFermeLAdresse() async throws {
        let r = try await RecepteurRetourOAuth.ouvrir(etat: "e2").get()
        let horloge = ContinuousClock(), t0 = horloge.now
        #expect(await r.attendre(echeance: .milliseconds(300)) == nil)
        #expect(horloge.now - t0 >= .milliseconds(300))
        #expect(await FauxNavigateurOAuth.get(r.adresseRetour + "?code=x&state=e2") == nil)
    }

    @Test func annulerLAttenteFermeLeRecepteur() async throws {
        let r = try await RecepteurRetourOAuth.ouvrir(etat: "e3").get()
        let t = Task { await r.attendre(echeance: .seconds(30)) }
        try await Task.sleep(for: .milliseconds(100))
        t.cancel()
        #expect(await t.value == nil)
        #expect(await FauxNavigateurOAuth.get(r.adresseRetour + "?code=x&state=e3") == nil)
    }
}

@Suite(.serialized) struct ClientOAuthTests {
    static let reponseJetons = Data(#"{"access_token":"acces-1","token_type":"Bearer","expires_in":3600,"refresh_token":"rafr-1"}"#.utf8)

    static func client(_ serveur: ServeurLoopback, rangement: any RangementOAuth,
                       horloge: @escaping @Sendable () -> Date = { Date() },
                       echeanceRequete: TimeInterval = ClientOAuth.echeanceRequete) throws -> ClientOAuth {
        let c = try #require(ConfigOAuth(autorisation: "https://compte.exemple.fr/autoriser", jeton: serveur.url,
                                         clientId: "client-essai", portees: ["lecture"], permettreBoucleLocale: true))
        return ClientOAuth(config: c, rangement: rangement, horloge: horloge, echeanceRequete: echeanceRequete)
    }

    static func champs(_ corps: Data) -> [String: String] {
        let c = URLComponents(string: "x:?" + String(decoding: corps, as: UTF8.self))
        return Dictionary(uniqueKeysWithValues: (c?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    @Test func lAutorisationEchangeLeCodeAvecLeVerificateurDuDefiEnvoye() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Self.reponseJetons))
        defer { serveur.arreter() }
        let rangement = RangementOAuthMemoire()
        let client = try Self.client(serveur, rangement: rangement)
        let navigateur = FauxNavigateurOAuth()
        let r = await client.autoriser(ouvrir: navigateur.ouvrir { redirection, etat in "\(redirection)?code=code-1&state=\(etat)" })
        #expect(r == .success(JetonsOAuth(acces: "acces-1", rafraichissement: "rafr-1", expireA: try r.get().expireA)))
        #expect(rangement.lire()?.acces == "acces-1")

        let requetes = serveur.requetesRecues
        #expect(requetes.count == 1)
        let envoye = Self.champs(try #require(requetes.first).corps)
        #expect(envoye["grant_type"] == "authorization_code")
        #expect(envoye["code"] == "code-1")
        #expect(envoye["client_id"] == "client-essai")
        #expect(envoye["redirect_uri"] == navigateur.parametre("redirect_uri"), "la même adresse de retour qu'à l'autorisation")
        // Le fournisseur vérifie que l'empreinte du vérificateur reçu ici est le défi reçu à l'autorisation.
        let verificateur = try #require(envoye["code_verifier"])
        #expect(DefiPKCE(verificateur: verificateur)?.defi == navigateur.parametre("code_challenge"))
        #expect(navigateur.parametre("code_challenge_method") == "S256")
        #expect(requetes.first?.entetes["authorization"] == nil)
    }

    /// Contrôle positif du `state` : un retour qui porte un autre état ne déclenche AUCUN échange.
    @Test func unRetourForgeNeDeclencheAucunEchange() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Self.reponseJetons))
        defer { serveur.arreter() }
        let rangement = RangementOAuthMemoire()
        let client = try Self.client(serveur, rangement: rangement)
        let r = await client.autoriser(echeance: .milliseconds(400),
                                       ouvrir: FauxNavigateurOAuth().ouvrir { red, _ in "\(red)?code=vole&state=forge" })
        #expect(r == .failure(.delaiAutorisation))
        #expect(serveur.requetes == 0)
        #expect(rangement.lire() == nil)
    }

    @Test func leRefusDeLaPersonneNEcritRien() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Self.reponseJetons))
        defer { serveur.arreter() }
        let rangement = RangementOAuthMemoire()
        let client = try Self.client(serveur, rangement: rangement)
        let r = await client.autoriser(ouvrir: FauxNavigateurOAuth().ouvrir { red, e in "\(red)?error=access_denied&state=\(e)" })
        #expect(r == .failure(.refusParLaPersonne))
        #expect(serveur.requetes == 0 && rangement.lire() == nil)
    }

    @Test func unNavigateurQuiNeSOuvrePasLeDit() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Self.reponseJetons))
        defer { serveur.arreter() }
        let client = try Self.client(serveur, rangement: RangementOAuthMemoire())
        #expect(await client.autoriser { _ in false } == .failure(.navigateur))
    }

    @Test func unTrousseauQuiRefuseLeDit() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Self.reponseJetons))
        defer { serveur.arreter() }
        let client = try Self.client(serveur, rangement: RangementOAuthMemoire(refuserEcriture: true))
        let r = await client.autoriser(ouvrir: FauxNavigateurOAuth().ouvrir { red, e in "\(red)?code=c&state=\(e)" })
        #expect(r == .failure(.trousseau))
    }

    // MARK: Jeton valable

    @Test func unJetonQuiVitEncoreNeDemandeRien() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Self.reponseJetons))
        defer { serveur.arreter() }
        let maintenant = Date(timeIntervalSince1970: 2_000_000)
        let rangement = RangementOAuthMemoire(JetonsOAuth(acces: "vivant", rafraichissement: "r", expireA: 2_000_061))
        let client = try Self.client(serveur, rangement: rangement, horloge: { maintenant })
        #expect(await client.jetonValable() == .success("vivant"))
        #expect(serveur.requetes == 0)
    }

    @Test func unJetonQuiExpireSeRafraichitEtLaRotationSEcrit() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Self.reponseJetons))
        defer { serveur.arreter() }
        let maintenant = Date(timeIntervalSince1970: 2_000_000)
        // 59 s : dans la marge d'une minute, il se rafraîchit d'abord.
        let rangement = RangementOAuthMemoire(JetonsOAuth(acces: "vieux", rafraichissement: "rafr-0", expireA: 2_000_059))
        let client = try Self.client(serveur, rangement: rangement, horloge: { maintenant })
        #expect(await client.jetonValable() == .success("acces-1"))
        #expect(rangement.lire() == JetonsOAuth(acces: "acces-1", rafraichissement: "rafr-1", expireA: 2_003_600))
        let envoye = Self.champs(try #require(serveur.requetesRecues.first).corps)
        #expect(envoye == ["grant_type": "refresh_token", "refresh_token": "rafr-0", "client_id": "client-essai"])
    }

    @Test func sansRafraichissementNeufLAncienResteEnService() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(#"{"access_token":"a2","token_type":"Bearer"}"#.utf8)))
        defer { serveur.arreter() }
        let maintenant = Date(timeIntervalSince1970: 2_000_000)
        let rangement = RangementOAuthMemoire(JetonsOAuth(acces: "vieux", rafraichissement: "rafr-0", expireA: 1))
        let client = try Self.client(serveur, rangement: rangement, horloge: { maintenant })
        #expect(await client.jetonValable() == .success("a2"))
        #expect(rangement.lire()?.rafraichissement == "rafr-0")
    }

    /// Dix requêtes qui trouvent le jeton expiré en même temps : UN rafraîchissement chez le fournisseur.
    @Test func dixDemandesSimultaneesNeFontQuUnRafraichissement() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(delaiReponse: 0.2, corps: Self.reponseJetons))
        defer { serveur.arreter() }
        let rangement = RangementOAuthMemoire(JetonsOAuth(acces: "vieux", rafraichissement: "rafr-0", expireA: 1))
        let client = try Self.client(serveur, rangement: rangement)
        let resultats = await withTaskGroup(of: Result<String, EchecOAuth>.self) { g in
            for _ in 0..<10 { g.addTask { await client.jetonValable() } }
            var tous: [Result<String, EchecOAuth>] = []
            for await r in g { tous.append(r) }
            return tous
        }
        #expect(resultats.allSatisfy { $0 == .success("acces-1") })
        #expect(serveur.requetes == 1)
    }

    @Test func uneAutorisationRetireeEffaceLaConnexion() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(statut: 400, corps: Data(#"{"error":"invalid_grant"}"#.utf8)))
        defer { serveur.arreter() }
        let rangement = RangementOAuthMemoire(JetonsOAuth(acces: "vieux", rafraichissement: "rafr-0", expireA: 1))
        let client = try Self.client(serveur, rangement: rangement)
        #expect(await client.jetonValable() == .failure(.autorisationRetiree))
        #expect(rangement.lire() == nil)
        #expect(await client.jetonValable() == .failure(.nonConnecte))
        #expect(serveur.requetes == 1, "on ne réessaie pas une autorisation que le fournisseur ne reconnaît plus")
    }

    /// `invalid_client` au rafraîchissement : l'application n'est plus reconnue, ces jetons ne serviront plus.
    @Test func unClientRefuseEffaceLaConnexion() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(statut: 401, corps: Data(#"{"error":"invalid_client"}"#.utf8)))
        defer { serveur.arreter() }
        let rangement = RangementOAuthMemoire(JetonsOAuth(acces: "vieux", rafraichissement: "rafr-0", expireA: 1))
        let client = try Self.client(serveur, rangement: rangement)
        #expect(await client.jetonValable() == .failure(.clientRefuse))
        #expect(rangement.lire() == nil)
        #expect(await client.jetonValable() == .failure(.nonConnecte))
        #expect(serveur.requetes == 1)
    }

    @Test func uneConnexionExpireeSansRafraichissementEstAReconnecter() async throws {
        let serveur = try await ServeurLoopback.demarrer()
        defer { serveur.arreter() }
        let client = try Self.client(serveur, rangement: RangementOAuthMemoire(JetonsOAuth(acces: "v", rafraichissement: nil, expireA: 1)))
        #expect(await client.jetonValable() == .failure(.pasDeRafraichissement))
        #expect(serveur.requetes == 0)
    }

    @Test func unePanneDuFournisseurSeDitSansEffacerLaConnexion() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(statut: 502))
        defer { serveur.arreter() }
        let rangement = RangementOAuthMemoire(JetonsOAuth(acces: "v", rafraichissement: "r", expireA: 1))
        let client = try Self.client(serveur, rangement: rangement)
        #expect(await client.jetonValable() == .failure(.fournisseurEnPanne(502)))
        #expect(rangement.lire() != nil, "une panne du fournisseur n'efface pas la connexion")
    }

    /// Un point de jeton qui goutte (un octet toutes les 200 ms, 20 s en tout) : le délai d'inactivité de la session ne
    /// le voit jamais ; l'échéance TOTALE l'arrête. Mesurée : au moins l'échéance, et loin des 20 s du serveur.
    @Test func unPointDeJetonQuiGoutteEstArreteParLEcheanceTotale() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(goutteAGoutte: true))
        defer { serveur.arreter() }
        let rangement = RangementOAuthMemoire(JetonsOAuth(acces: "v", rafraichissement: "r", expireA: 1))
        let client = try Self.client(serveur, rangement: rangement, echeanceRequete: 0.6)
        let horloge = ContinuousClock(), t0 = horloge.now
        #expect(await client.jetonValable() == .failure(.delaiDepasse))
        let ecoule = horloge.now - t0
        #expect(ecoule >= .milliseconds(600))
        #expect(ecoule < .seconds(10), "\(ecoule)")
        #expect(rangement.lire() != nil)
    }

    /// Le point de jeton vient d'un manifeste : une réponse énorme est coupée à 64 Ko, jamais gardée en mémoire.
    @Test func uneReponseDePlusDe64KoEstIllisible() async throws {
        let geant = Data(#"{"access_token":"a","token_type":"Bearer","x":""#.utf8) + Data(repeating: 0x78, count: 70_000)
            + Data(#""}"#.utf8)
        let serveur = try await ServeurLoopback.demarrer(.init(corps: geant))
        defer { serveur.arreter() }
        let client = try Self.client(serveur, rangement: RangementOAuthMemoire(JetonsOAuth(acces: "v", rafraichissement: "r", expireA: 1)))
        #expect(await client.jetonValable() == .failure(.reponseIllisible))
        // Contrôle positif : la même forme sous la borne se lit.
        let petit = Data(#"{"access_token":"a","token_type":"Bearer","x":""#.utf8) + Data(repeating: 0x78, count: 60_000)
            + Data(#""}"#.utf8)
        serveur.regler { $0.corps = petit }
        #expect(await client.jetonValable() == .success("a"))
    }

    /// Le format rangé au trousseau : un aller-retour JSON rend les mêmes jetons, et ses clés ne changent pas en douce
    /// (une connexion écrite par une version se relit par la suivante).
    @Test func lesJetonsRangesSeRelisentEtGardentLeursCles() throws {
        let j = JetonsOAuth(acces: "a", rafraichissement: "r", expireA: 42)
        let d = try JSONEncoder().encode(j)
        #expect(try JSONDecoder().decode(JetonsOAuth.self, from: d) == j)
        let cles = try #require(try JSONSerialization.jsonObject(with: d) as? [String: Any]).keys.sorted()
        #expect(cles == ["acces", "expireA", "rafraichissement"])
        #expect(try JSONDecoder().decode(JetonsOAuth.self, from: Data(#"{"acces":"a","expireA":1}"#.utf8))
            == JetonsOAuth(acces: "a", rafraichissement: nil, expireA: 1))
    }
}
