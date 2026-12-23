import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

// Spotify autorisé par l'application elle-même (PLAN V2 §2.4b) : la ligne de Réglages › Connexions, le modèle de
// « Se connecter », l'ordre des deux chemins du jeton. Rien ne touche le trousseau ni Spotify : des connexions aux jetons
// en mémoire, un navigateur qui ne s'ouvre pas (le verdict tombe avant toute requête). La ligne elle-même est celle de la
// bibliothèque des connecteurs (`BibliothequeConnecteursTests`).

// MARK: - La fiche

@MainActor
@Suite struct FicheConnexionAppTests {
    @Test func chaqueAutorisationDeclareeASaConnexion() {
        // Un connecteur qui promet « Se connecter » sans connexion derrière montrerait un bouton qui ne fait rien.
        for c in RegistreConnecteurs.livres {
            guard let app = c.autorisationApp else { continue }
            #expect(ConnexionsApp.toutes[app] != nil, "\(c.id.rawValue)")
        }
        #expect(ConnexionsApp.toutes["spotify"] === SpotifyApp.connexion)
        #expect(RegistreConnecteurs.connecteur(.spotify)?.identifiants.contains(SpotifyApp.cleClientId) == true)
    }

    @Test func sansEchoLaFicheDitOuTrouverLIdentifiantEtLAdresseDeRetour() throws {
        let publics = RegistreVersionsNatives.unites.filter { $0.portee == .publique }
        let f = try #require(PlanBibliotheque.calculer(natifs: publics, plugins: [], ajoutees: nil, poses: { _ in false },
                                                       retires: []).fiche(.spotify))
        #expect(f.adresseRetour == OAuth.adresseRetourAInscrire)
        #expect(f.note?.contains("developer.spotify.com") == true)
        #expect(PlanBibliotheque.phraseAttente.contains(OAuth.adresseRetourAInscrire))
        #expect(!f.usagers.contains { $0.nom == "Echo" })
    }
}

// MARK: - « Se connecter »

/// Ce que le faux navigateur a reçu, et combien de temps il met à « s'ouvrir ».
final class NavigateurEssai: @unchecked Sendable {
    private let verrou = NSLock()
    private var _ouvertures = 0
    let delai: Duration
    init(delai: Duration = .zero) { self.delai = delai }
    var ouvertures: Int { verrou.withLock { _ouvertures } }
    /// Ne s'ouvre jamais : le verdict est `.navigateur`, sans requête.
    func ouvrir(_: URL) async -> Bool {
        verrou.withLock { _ouvertures += 1 }
        if delai > .zero { try? await Task.sleep(for: delai) }
        return false
    }
}

@MainActor
@Suite(.serialized) struct ModeleConnexionsAppTests {
    static func connexion(_ rangement: any RangementOAuth = RangementOAuthMemoire(), clientId: String? = "client-essai") -> ConnexionOAuthApp {
        ConnexionOAuthApp(id: "essai", rangement: rangement, lireClientId: { clientId }, configurer: {
            ConfigOAuth(autorisation: "https://compte.exemple.fr/autoriser", jeton: "https://compte.exemple.fr/jeton",
                        clientId: $0, portees: ["lecture"])
        })
    }

    static func modele(_ c: ConnexionOAuthApp, navigateur: NavigateurEssai = NavigateurEssai()) -> ModeleConnexionsApp {
        ModeleConnexionsApp(connexions: ["essai": c], ouvrir: { await navigateur.ouvrir($0) }, echeance: .seconds(5))
    }

    @Test func unNavigateurQuiNeSOuvrePasLeDit() async throws {
        let navigateur = NavigateurEssai()
        let m = Self.modele(Self.connexion(), navigateur: navigateur)
        let tache = try #require(m.connecter("essai"))
        #expect(m.etats["essai"] == .attente)
        await tache.value
        #expect(m.etats["essai"] == .echec(.navigateur))
        #expect(navigateur.ouvertures == 1)
        #expect(m.connectees.isEmpty)
    }

    @Test func sansIdentifiantLeNavigateurNeSOuvrePas() async throws {
        let navigateur = NavigateurEssai()
        let m = Self.modele(Self.connexion(clientId: nil), navigateur: navigateur)
        await m.connecter("essai")?.value
        #expect(m.etats["essai"] == .echec(.sansIdentifiantClient))
        #expect(navigateur.ouvertures == 0)
    }

    @Test func annulerPendantQueLeNavigateurEstOuvertRendLaMain() async throws {
        let navigateur = NavigateurEssai(delai: .seconds(2))
        let m = Self.modele(Self.connexion(), navigateur: navigateur)
        let tache = try #require(m.connecter("essai"))
        let debut = ContinuousClock.now
        while navigateur.ouvertures == 0, ContinuousClock.now - debut < .seconds(3) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(navigateur.ouvertures == 1, "prémisse : le navigateur est « ouvert » quand on annule")
        m.annuler("essai")
        #expect(m.etats["essai"] == .repos)
        await tache.value
        #expect(m.etats["essai"] == .repos)
        #expect(ContinuousClock.now - debut < .seconds(1), "l'annulation coupe l'attente, elle ne la laisse pas finir")
    }

    /// Une nouvelle demande reprend la main, et le verdict de la précédente (annulée : `.annulee`, donc « repos ») ne la lui
    /// reprend pas. Contrôle positif : sans `generations`, l'état repassait à « repos » pendant que la seconde attendait,
    /// et le bouton redevenait « Se connecter » navigateur ouvert.
    @Test func leVerdictTardifDUneDemandeRemplaceeNEcraseRien() async throws {
        let m = Self.modele(Self.connexion(), navigateur: NavigateurEssai(delai: .milliseconds(400)))
        let premiere = try #require(m.connecter("essai"))
        let seconde = try #require(m.connecter("essai"))
        await premiere.value
        #expect(m.etats["essai"] == .attente, "la première a fini, la seconde attend encore")
        await seconde.value
        #expect(m.etats["essai"] == .echec(.navigateur))
    }

    @Test func relireEtDeconnecter() async {
        let rangement = RangementOAuthMemoire(JetonsOAuth(acces: "a", rafraichissement: "r", expireA: 1))
        let m = Self.modele(Self.connexion(rangement))
        #expect(m.connectees.isEmpty, "rien n'est lu avant `relire`")
        await m.relire()
        #expect(m.connectees == ["essai"])
        await m.deconnecter("essai")
        #expect(m.connectees.isEmpty && rangement.lire() == nil)
        #expect(m.etats["essai"] == .repos)
    }

    @Test func uneConnexionInconnueNeFaitRien() {
        let m = Self.modele(Self.connexion())
        #expect(m.connecter("autre") == nil)
        #expect(m.etats.isEmpty)
    }
}

// MARK: - L'ordre des deux chemins

@Suite struct JetonSpotifyTests {
    final class Appels: @unchecked Sendable {
        private let verrou = NSLock()
        private var n = 0
        var echo: Int { verrou.withLock { n } }
        func noter() { verrou.withLock { n += 1 } }
    }

    func choisir(_ app: Result<String, EchecOAuth>) async -> (String?, Int) {
        let appels = Appels()
        let r = await SpotifyApp.choisirJeton(app: { app }, echo: { appels.noter(); return "par-echo" })
        return (r, appels.echo)
    }

    @Test func leJetonDeLApplicationPasseDAbord() async {
        let (r, echo) = await choisir(.success("par-app"))
        #expect(r == "par-app" && echo == 0)
    }

    @Test func echoNePrendLeRelaisQueSiLApplicationNePeutPasServir() async {
        for e in [EchecOAuth.nonConnecte, .autorisationRetiree, .pasDeRafraichissement, .clientRefuse, .sansIdentifiantClient] {
            let (r, echo) = await choisir(.failure(e))
            #expect(r == "par-echo" && echo == 1, "\(e)")
        }
    }

    @Test func unePannePassagereNeBasculePasEnSilenceSurEcho() async {
        // Le même point de jeton chez Spotify : il échouerait pareil, et on lirait peut-être un autre compte.
        for e in [EchecOAuth.injoignable, .delaiDepasse, .fournisseurEnPanne(502), .reponseIllisible, .trousseau, .annulee] {
            let (r, echo) = await choisir(.failure(e))
            #expect(r == nil && echo == 0, "\(e)")
        }
    }

    @Test func laConfigurationEstCelleDeSpotifyAvecLesPorteesDeMusique() throws {
        let c = try #require(SpotifyApp.config(clientId: "abc123"))
        #expect(c.autorisation.absoluteString == "https://accounts.spotify.com/authorize")
        #expect(c.jeton.absoluteString == "https://accounts.spotify.com/api/token")
        #expect(c.portees == ["streaming", "user-read-playback-state", "user-modify-playback-state", "user-read-currently-playing"])
        #expect(SpotifyApp.config(clientId: "a b") == nil)
    }
}
