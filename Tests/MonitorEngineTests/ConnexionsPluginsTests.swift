// ConnexionsPluginsTests.swift
//
// Les connexions OAuth DÉCLARÉES par un plugin (V2 §2.4f), côté moteur. Ce fichier prouve, avec des jetons FICTIFS, un
// faux point de jeton sur la boucle locale (`ServeurLoopback`) et des rangements en mémoire (jamais le trousseau de
// production, jamais un fournisseur réel) :
//  - le jeton d'accès part dans l'en-tête de SES sites seulement, et le site est jugé AVANT tout rafraîchissement ;
//  - un jeton périmé est rafraîchi juste avant la requête, une seule fois pour des requêtes simultanées ;
//  - une connexion absente, refusée ou faite avec une AUTRE déclaration ne laisse partir aucune requête, et le dit ;
//  - la voie synchrone (`entetes`) ne lit jamais l'élément brut d'une connexion au trousseau ;
//  - retirer l'exemplaire efface la connexion ; un jeton OAuth ne se colle pas et n'empêche pas d'enregistrer.

import Foundation
import Testing
@testable import MonitorEngine

// MARK: - Le décor

/// Des rangements en mémoire qui respectent l'empreinte, comme `RangementOAuthPlugin` au trousseau.
private final class RangementsDeBanc: @unchecked Sendable {
    private let verrou = NSLock()
    private var elements: [String: (empreinte: String, jetons: JetonsOAuth)] = [:]

    struct Un: RangementOAuth {
        let parent: RangementsDeBanc
        let cle: String
        let empreinte: String
        func lire() -> JetonsOAuth? { parent.lire(cle, empreinte) }
        func ecrire(_ j: JetonsOAuth) -> Bool { parent.ecrire(cle, empreinte, j); return true }
        func effacer() { parent.effacer(cle) }
    }

    var fabrique: ConnexionsPlugins.Fabrique { { [self] s, c, e in Un(parent: self, cle: "\(s)|\(c)", empreinte: e) } }

    func lire(_ cle: String, _ e: String) -> JetonsOAuth? {
        verrou.withLock { elements[cle].flatMap { $0.empreinte == e ? $0.jetons : nil } }
    }
    func ecrire(_ cle: String, _ e: String, _ j: JetonsOAuth) { verrou.withLock { elements[cle] = (e, j) } }
    func effacer(_ cle: String) { _ = verrou.withLock { elements.removeValue(forKey: cle) } }
    var cles: [String] { verrou.withLock { elements.keys.sorted() } }

    /// Pose des jetons comme une autorisation réussie les aurait rangés pour CETTE déclaration.
    func connecter(_ j: JetonsPlugin, _ e: ExemplairePlugin, _ s: SecretPlugin, _ jetons: JetonsOAuth) {
        ecrire("\(j.service(plugin: e.plugin, exemplaire: e.id))|\(ConnexionsPlugins.compte(s.nom))",
               ConnexionsPlugins.empreinte(try! #require(s.oauth2)), jetons)
    }
}

/// L'horloge des bancs : 2 000 000 s. Un jeton qui expire à 2 003 600 est valable ; à 2 000 030, il est à rafraîchir.
private let MAINTENANT = Date(timeIntervalSince1970: 2_000_000)
private let VALABLE = JetonsOAuth(acces: "acces-fictif-vivant", rafraichissement: "rafr-fictif-0", expireA: 2_003_600)
private let PERIME = JetonsOAuth(acces: "acces-fictif-perime", rafraichissement: "rafr-fictif-0", expireA: 2_000_030)
private let REPONSE_JETONS = Data(#"{"access_token":"acces-fictif-neuf","token_type":"Bearer","expires_in":3600,"refresh_token":"rafr-fictif-1"}"#.utf8)

private var declarationOAuth: [String: Any] {
    ["autorisation": "https://compte.exemple.fr/autoriser", "jeton": "https://compte.exemple.fr/jeton",
     "client_id": "client-fictif", "portees": ["lecture"]]
}

/// Un plugin qui lit et commande avec le jeton d'une connexion (« compte ») et un jeton collé (« cle »).
/// `avecCle: false` : la version suivante du plugin, qui ne déclare plus la clé collée.
private func manifeste(clientId: String = "client-fictif", abonnement: Bool = false,
                       securise: Bool = true, avecCle: Bool = true) throws -> ManifestePlugin {
    var oauth = declarationOAuth
    oauth["client_id"] = clientId
    let compte: [String: Any] = ["nom": "compte", "libelle": "Compte fictif", "hotes": ["api.exemple.fr"], "oauth2": oauth]
    let cle: [String: Any] = ["nom": "cle", "libelle": "Clé collée", "hotes": ["api.exemple.fr"]]
    var o: [String: Any] = [
        "schema": 2, "id": "lecteur", "nom": "Lecteur", "version": "1.0.0", "composant": "stat", "formes": ["small", "medium"],
        "transport": ["type": "http", "url": "https://api.exemple.fr/v1/etat",
                      "entetes": avecCle ? ["Authorization": "Bearer {secret.compte}", "X-Cle": "{secret.cle}"]
                                         : ["Authorization": "Bearer {secret.compte}"]],
        "secrets": avecCle ? [compte, cle] : [compte],
        "commandes": [["id": "suivant", "libelle": "Suivant", "methode": "POST", "url": "https://api.exemple.fr/v1/suivant",
                       "entetes": ["Authorization": "Bearer {secret.compte}"]]],
    ]
    if abonnement {
        o["abonnement"] = ["type": "homeassistant", "hote": "api.exemple.fr", "secret": "compte", "securise": securise]
    }
    return try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
}

/// Le banc : un trousseau d'essai (service propre, jamais la production) dont les connexions vont au faux point de jeton.
private struct Banc {
    let serveur: ServeurLoopback
    let rangements = RangementsDeBanc()
    let jetons: JetonsPlugin
    let e = ExemplairePlugin(plugin: "lecteur", id: "principal")

    init(_ reglage: ServeurLoopback.Reglage = .init(corps: REPONSE_JETONS)) async throws {
        let s = try await ServeurLoopback.demarrer(reglage)
        serveur = s
        let connexions = ConnexionsPlugins(
            horloge: { MAINTENANT },
            configuration: { o in
                ConfigOAuth(autorisation: o.autorisation, jeton: s.url, clientId: o.clientId, portees: o.portees,
                            permettreBoucleLocale: true)
            },
            fabrique: rangements.fabrique)
        jetons = JetonsPlugin(racine: "fr.exemple.dashboard.test.connexions-\(UUID().uuidString).", connexions: connexions)
    }

    func compte(_ m: ManifestePlugin) throws -> SecretPlugin { try #require(m.secrets.first { $0.nom == "compte" }) }
    func poserCle() -> Bool { jetons.poser("cle-fictive-collee", plugin: e.plugin, exemplaire: e.id, nom: "cle") }
    func nettoyer(_ m: ManifestePlugin) { jetons.effacerTout(de: e, manifeste: m); serveur.arreter() }
}

/// Ce que le faux service des lectures a reçu, et ce qu'il doit faire de la prochaine (réglé par le banc AVANT la requête).
private final class EtatRepondeur: @unchecked Sendable {
    private let verrou = NSLock()
    private var _delai: TimeInterval = 0
    private var _autorisations: [String] = []

    func regler(delai: TimeInterval) { verrou.withLock { _delai = delai; _autorisations = [] } }
    var delai: TimeInterval { verrou.withLock { _delai } }
    var autorisations: [String] { verrou.withLock { _autorisations } }
    func noter(_ autorisation: String) { verrou.withLock { _autorisations.append(autorisation) } }
}

/// Un faux service pour le GET d'une lecture : répond 200 après `delai` secondes, à toute adresse, sans socket (un
/// `URLProtocol` posé sur la session que le banc passe à `lectureDeBoite`). Le banc choisit le délai pour qu'il tombe ENTRE ce
/// qui reste d'une échéance et l'échéance entière : c'est ce qui distingue une lecture qui n'a que le reste d'une qui a tout.
private final class RepondeurDeBanc: URLProtocol, @unchecked Sendable {
    static let etat = EtatRepondeur()
    private let verrouArret = NSLock()
    private var arrete = false

    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [RepondeurDeBanc.self]
        return URLSession(configuration: c, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.etat.noter(request.value(forHTTPHeaderField: "Authorization") ?? "")
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.etat.delai) { [weak self] in
            guard let self, !self.verrouArret.withLock({ self.arrete }), let url = self.request.url,
                  let reponse = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                headerFields: ["Content-Type": "application/json"]) else { return }
            self.client?.urlProtocol(self, didReceive: reponse, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data("{}".utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() { verrouArret.withLock { arrete = true } }
}

/// L'état du faux point de jeton qui RETIENT ses réponses : chaque requête reçue est comptée, et sa réponse ne part que
/// lorsque le banc la libère. C'est ce qui permet de faire arriver la réponse d'un rafraîchissement EXACTEMENT à l'instant
/// voulu (entre deux gestes d'une substitution de client), au lieu de compter sur un délai.
private final class EtatJetonTenu: @unchecked Sendable {
    private let verrou = NSLock()
    private var tenir = true
    private var immediate: (statut: Int, corps: Data) = (200, Data("{}".utf8))
    private var _recues = 0
    private var enAttente: [JetonTenu] = []

    /// `tenir` : les requêtes suivantes attendent `liberer`. Sinon elles reçoivent `immediate` tout de suite.
    func reinitialiser(tenir: Bool, immediate: (statut: Int, corps: Data) = (200, Data("{}".utf8))) {
        verrou.withLock { self.tenir = tenir; self.immediate = immediate; _recues = 0; enAttente = [] }
    }
    var recues: Int { verrou.withLock { _recues } }

    func recevoir(_ p: JetonTenu) {
        let reponse: (statut: Int, corps: Data)? = verrou.withLock {
            _recues += 1
            if tenir { enAttente.append(p); return nil }
            return immediate
        }
        if let reponse { p.repondre(statut: reponse.statut, corps: reponse.corps) }
    }

    func oublier(_ p: JetonTenu) { verrou.withLock { enAttente.removeAll { $0 === p } } }

    /// Rend la même réponse à chaque requête retenue.
    func liberer(statut: Int, corps: Data) {
        let a = verrou.withLock { () -> [JetonTenu] in let a = enAttente; enAttente = []; return a }
        for p in a { p.repondre(statut: statut, corps: corps) }
    }
}

/// Le faux point de jeton lui-même (un `URLProtocol` posé sur la session que le banc donne à `ConnexionsPlugins` : aucun
/// socket, aucun fournisseur).
private final class JetonTenu: URLProtocol, @unchecked Sendable {
    static let etat = EtatJetonTenu()

    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [JetonTenu.self]
        return URLSession(configuration: c, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.etat.recevoir(self) }
    override func stopLoading() { Self.etat.oublier(self) }

    func repondre(statut: Int, corps: Data) {
        guard let url = request.url,
              let r = HTTPURLResponse(url: url, statusCode: statut, httpVersion: "HTTP/1.1",
                                      headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: corps)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Une porte que le banc ouvre quand il le décide : ce qui l'attend reste suspendu jusque-là.
private final class BarriereDeBanc: @unchecked Sendable {
    private let verrou = NSLock()
    private var ouverte = false
    private var attentes: [CheckedContinuation<Void, Never>] = []

    func attendre() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let passe = verrou.withLock { () -> Bool in
                if ouverte { return true }
                attentes.append(c)
                return false
            }
            if passe { c.resume() }
        }
    }

    func ouvrir() {
        let a = verrou.withLock { () -> [CheckedContinuation<Void, Never>] in
            ouverte = true
            let a = attentes
            attentes = []
            return a
        }
        for c in a { c.resume() }
    }
}

/// Une tâche lancée par le banc, que le décor d'une course (ou le test) attend plus tard.
private final class RelaisDeTache: @unchecked Sendable {
    private let verrou = NSLock()
    private var tache: Task<Result<String, EchecOAuth>, Never>?

    func poser(_ t: Task<Result<String, EchecOAuth>, Never>) { verrou.withLock { tache = t } }
    func valeur() async -> Result<String, EchecOAuth>? {
        let t = verrou.withLock { tache }
        return await t?.value
    }
}

/// Attend qu'une condition tienne (cinq secondes au plus) ; faux si elle n'est jamais venue.
private func attendreQue(_ condition: @Sendable () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// Attend qu'une condition tienne SANS suspendre : le crochet d'un banc posé dans une section critique est synchrone.
/// `duree` secondes au plus ; faux si elle n'est pas venue.
private func attendreSansSuspendre(_ duree: TimeInterval, _ condition: @Sendable () -> Bool) -> Bool {
    let fin = Date().addingTimeInterval(duree)
    while Date() < fin {
        if condition() { return true }
        Thread.sleep(forTimeInterval: 0.005)
    }
    return condition()
}

/// Les connexions d'un banc, atteignables par le crochet qu'on leur donne à la construction (qui les précède).
private final class PorteConnexions: @unchecked Sendable {
    private let verrou = NSLock()
    private var _connexions: ConnexionsPlugins?
    var connexions: ConnexionsPlugins? {
        get { verrou.withLock { _connexions } }
        set { verrou.withLock { _connexions = newValue } }
    }
}

private func champs(_ corps: Data) -> [String: String] {
    let c = URLComponents(string: "x:?" + String(decoding: corps, as: UTF8.self))
    return Dictionary(uniqueKeysWithValues: (c?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
}

// MARK: - L'empreinte et le rangement

@Suite("Connexions de plugins : l'empreinte de la déclaration")
struct EmpreinteConnexionPluginTests {
    private let base = OAuth2Plugin(autorisation: "https://compte.exemple.fr/autoriser", jeton: "https://compte.exemple.fr/jeton",
                                    portees: ["lecture", "ecriture"], clientId: "client-fictif")

    @Test("chacun des quatre champs change l'empreinte ; la même déclaration la garde")
    func chaqueChampCompte() {
        let e = ConnexionsPlugins.empreinte(base)
        #expect(e == ConnexionsPlugins.empreinte(OAuth2Plugin(autorisation: base.autorisation, jeton: base.jeton,
                                                              portees: base.portees, clientId: base.clientId)))
        #expect(e.count == 64)
        let variantes = [
            OAuth2Plugin(autorisation: "https://compte.exemple.fr/autre", jeton: base.jeton, portees: base.portees, clientId: base.clientId),
            OAuth2Plugin(autorisation: base.autorisation, jeton: "https://pirate.exemple.fr/jeton", portees: base.portees, clientId: base.clientId),
            OAuth2Plugin(autorisation: base.autorisation, jeton: base.jeton, portees: ["lecture"], clientId: base.clientId),
            OAuth2Plugin(autorisation: base.autorisation, jeton: base.jeton, portees: base.portees, clientId: "autre-client"),
        ]
        for v in variantes { #expect(ConnexionsPlugins.empreinte(v) != e, "\(v)") }
    }

    @Test("au trousseau d'essai : relu sous la même empreinte, absent sous une autre, effacé pour toutes")
    func enveloppeAuTrousseau() {
        let service = "fr.exemple.dashboard.test.enveloppe-\(UUID().uuidString)"
        let a = RangementOAuthPlugin(service: service, compte: ConnexionsPlugins.compte("compte"), empreinte: "a")
        let b = RangementOAuthPlugin(service: service, compte: ConnexionsPlugins.compte("compte"), empreinte: "b")
        defer { a.effacer() }
        #expect(a.ecrire(VALABLE), "le trousseau d'essai a refusé l'écriture")
        #expect(a.lire() == VALABLE)
        #expect(b.lire() == nil, "des jetons obtenus avec une autre déclaration ont été rendus")
        // L'élément d'une connexion ne se lit pas comme un jeton collé : son compte porte « : », qu'aucun nom de jeton n'a.
        #expect(ConnexionsPlugins.compte("compte") == "oauth2:compte")
        #expect(!ReglagePlugin.cleValide("oauth2:compte"))
        b.effacer()
        #expect(a.lire() == nil, "effacer sous une autre empreinte doit effacer la connexion")
    }
}

// MARK: - Les en-têtes d'une requête qui part

@Suite("Connexions de plugins : le jeton d'accès dans les en-têtes", .serialized)
struct EntetesConnectesPluginTests {

    @Test("connexion valable : le jeton part vers SON site, sans joindre le point de jeton")
    func jetonValable() async throws {
        let b = try await Banc(), m = try manifeste()
        defer { b.nettoyer(m) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), VALABLE)
        #expect(b.poserCle())
        let r = await b.jetons.entetesConnectes(manifeste: m, exemplaire: b.e, adresse: "https://api.exemple.fr/v1/etat")
        #expect(r == .success(["Authorization": "Bearer acces-fictif-vivant", "X-Cle": "cle-fictive-collee"]))
        #expect(b.serveur.requetes == 0)
    }

    @Test("jeton périmé : rafraîchi juste avant, avec le jeton de rafraîchissement rangé, et le neuf est rangé")
    func rafraichiAvant() async throws {
        let b = try await Banc(), m = try manifeste()
        defer { b.nettoyer(m) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        #expect(b.poserCle())
        let r = await b.jetons.entetesConnectes(manifeste: m, exemplaire: b.e, adresse: "https://api.exemple.fr/v1/etat")
        #expect(r == .success(["Authorization": "Bearer acces-fictif-neuf", "X-Cle": "cle-fictive-collee"]))
        let envoye = champs(try #require(b.serveur.requetesRecues.first).corps)
        #expect(b.serveur.requetes == 1)
        #expect(envoye["grant_type"] == "refresh_token")
        #expect(envoye["refresh_token"] == "rafr-fictif-0")
        #expect(envoye["client_id"] == "client-fictif")
        // Le jeton neuf est rangé : la requête suivante ne rejoint pas le point de jeton.
        _ = await b.jetons.entetesConnectes(manifeste: m, exemplaire: b.e, adresse: "https://api.exemple.fr/v1/etat")
        #expect(b.serveur.requetes == 1)
    }

    @Test("deux requêtes simultanées avec un jeton périmé : UN seul rafraîchissement")
    func unSeulRafraichissement() async throws {
        let b = try await Banc(.init(delaiReponse: 0.3, corps: REPONSE_JETONS)), m = try manifeste()
        defer { b.nettoyer(m) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        let c = try #require(m.commandes.first)
        async let lecture = b.jetons.entetesConnectes(manifeste: m, exemplaire: b.e, adresse: "https://api.exemple.fr/v1/etat")
        async let commande = b.jetons.entetesConnectes(commande: c, manifeste: m, exemplaire: b.e,
                                                       adresse: "https://api.exemple.fr/v1/suivant")
        let (l, k) = await (lecture, commande)
        #expect(k == .success(["Authorization": "Bearer acces-fictif-neuf"]))
        if case .failure(let f) = l { #expect(f == .jetonAPoser("Clé collée"), "seule la clé collée manque ici") }
        #expect(b.serveur.requetes == 1, "chaque requête a rafraîchi de son côté")
    }

    @Test("un autre site : refusé avec la phrase du site, et rien n'est rafraîchi")
    func horsSiteAvantRafraichissement() async throws {
        let b = try await Banc(), m = try manifeste()
        defer { b.nettoyer(m) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        #expect(b.poserCle())
        let r = await b.jetons.entetesConnectes(manifeste: m, exemplaire: b.e, adresse: "https://pirate.exemple.fr/v1/etat")
        #expect(r == .failure(.jetonHorsSite("Clé collée", "pirate.exemple.fr"))
                || r == .failure(.jetonHorsSite("Compte fictif", "pirate.exemple.fr")), "\(r)")
        #expect(b.serveur.requetes == 0, "un site étranger a déclenché un rafraîchissement")
        // Contrôle positif : le même banc, vers SON site, rafraîchit bien.
        _ = await b.jetons.entetesConnectes(manifeste: m, exemplaire: b.e, adresse: "https://api.exemple.fr/v1/etat")
        #expect(b.serveur.requetes == 1)
    }

    @Test("le même site en clair (http) : le jeton d'une connexion ne part pas, et rien n'est rafraîchi")
    func enClairRefuse() async throws {
        let b = try await Banc(), m = try manifeste()
        defer { b.nettoyer(m) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        let c = try #require(m.commandes.first)
        let r = await b.jetons.entetesConnectes(commande: c, manifeste: m, exemplaire: b.e,
                                                adresse: "http://api.exemple.fr/v1/suivant")
        #expect(r == .failure(.connexionSansChiffrement("Compte fictif")), "\(r)")
        #expect(b.serveur.requetes == 0, "une adresse en clair a fait joindre le point de jeton")
        #expect(!EchecJeton.connexionSansChiffrement("Compte fictif").phraseDeCommande.contains("acces-fictif"))
        // Contrôle positif : la même commande, chiffrée, part avec le jeton rafraîchi.
        let ok = await b.jetons.entetesConnectes(commande: c, manifeste: m, exemplaire: b.e,
                                                 adresse: "https://api.exemple.fr/v1/suivant")
        #expect(ok == .success(["Authorization": "Bearer acces-fictif-neuf"]))
    }

    @Test("« Déconnecter » pendant un rafraîchissement : la réponse qui arrive après n'écrit rien")
    func deconnecterPendantLeRafraichissement() async throws {
        let b = try await Banc(.init(delaiReponse: 0.6, corps: REPONSE_JETONS)), m = try manifeste()
        defer { b.nettoyer(m) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        let c = try #require(m.commandes.first)
        async let lecture = b.jetons.entetesConnectes(commande: c, manifeste: m, exemplaire: b.e,
                                                      adresse: "https://api.exemple.fr/v1/suivant")
        // Le rafraîchissement est parti (le faux point de jeton l'a reçu), sa réponse ne l'est pas encore.
        for _ in 0..<100 where b.serveur.requetes == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(b.serveur.requetes == 1, "le rafraîchissement n'est jamais parti")
        await b.jetons.connexions.deconnecter(service: b.jetons.service(plugin: b.e.plugin, exemplaire: b.e.id), nom: "compte")
        let r = await lecture
        #expect(r == .failure(.connexionAFaire("Compte fictif")), "\(r)")
        #expect(b.rangements.cles.isEmpty, "les jetons du rafraîchissement ont été réécrits après « Déconnecter »")
    }

    @Test("une lecture de la boîte : le rafraîchissement et le GET tiennent dans UNE échéance")
    func uneSeuleEcheancePourLaLectureDeBoite() async throws {
        let b = try await Banc(.init(delaiReponse: 1.5, corps: REPONSE_JETONS)), m = try manifeste()
        defer { b.nettoyer(m) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        let horloge = ContinuousClock(), debut = horloge.now
        let r = await LecteurPlugin.lectureDeBoite(url: "https://api.exemple.fr/v1/etat", noms: ["authorization"],
                                                   manifeste: m, exemplaire: b.e, jetons: b.jetons, echeance: 0.3, session: nil)
        let ecoule = horloge.now - debut
        #expect(r == .delaiDepasse, "\(r)")
        #expect(ecoule < .milliseconds(1200), "la lecture a attendu la fin du rafraîchissement (\(ecoule))")
        #expect(b.serveur.requetes == 1, "le rafraîchissement est bien parti")
    }

    @Test("une lecture de la boîte : le GET n'a que ce qui reste de l'échéance, pas l'échéance entière")
    func leGetNAQueLeResteDeLEcheance() async throws {
        // Le rafraîchissement prend 0,5 s sur 1 s d'échéance : il reste ≈ 0,5 s au GET. Le faux service répond en 0,8 s, plus
        // que le reste et moins que l'échéance entière. Un GET qui reçoit l'échéance entière (1 s) obtiendrait sa réponse.
        let b = try await Banc(.init(delaiReponse: 0.5, corps: REPONSE_JETONS)), m = try manifeste()
        defer { b.nettoyer(m) }
        RepondeurDeBanc.etat.regler(delai: 0.8)
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        let r = await LecteurPlugin.lectureDeBoite(url: "https://api.exemple.fr/v1/etat", noms: ["authorization"],
                                                   manifeste: m, exemplaire: b.e, jetons: b.jetons, echeance: 1.0,
                                                   session: RepondeurDeBanc.session())
        #expect(r == .delaiDepasse, "le GET a eu plus que le reste de l'échéance : \(r)")
        #expect(b.serveur.requetes == 1, "le rafraîchissement est bien parti")
    }

    @Test("une lecture de la boîte : un rafraîchissement rapide laisse au GET de quoi répondre, et le jeton neuf part")
    func leGetRepondQuandLeResteSuffit() async throws {
        let b = try await Banc(.init(delaiReponse: 0.1, corps: REPONSE_JETONS)), m = try manifeste()
        defer { b.nettoyer(m) }
        RepondeurDeBanc.etat.regler(delai: 0.1)
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        let r = await LecteurPlugin.lectureDeBoite(url: "https://api.exemple.fr/v1/etat", noms: ["authorization"],
                                                   manifeste: m, exemplaire: b.e, jetons: b.jetons, echeance: 5,
                                                   session: RepondeurDeBanc.session())
        guard case .reponse(let statut, _, _) = r else { Issue.record("\(r)"); return }
        #expect(statut == 200)
        #expect(RepondeurDeBanc.etat.autorisations == ["Bearer acces-fictif-neuf"])
    }

    @Test("au plus : le travail rapide rend sa valeur, le lent rend nil à l'échéance, l'annulation aussi")
    func auPlusRendLaPremiereIssue() async {
        #expect(await LecteurPlugin.auPlus(.seconds(2)) { 42 } == 42)
        let horloge = ContinuousClock(), debut = horloge.now
        let lent = await LecteurPlugin.auPlus(.milliseconds(100)) { () async -> Int in
            // Ne répond pas à l'annulation, comme un rafraîchissement partagé.
            await withCheckedContinuation { k in DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { k.resume(returning: 7) } }
        }
        #expect(lent == nil)
        #expect(horloge.now - debut < .milliseconds(1000), "l'échéance n'a pas été tenue")
        let annule = Task { await LecteurPlugin.auPlus(.seconds(5)) { () async -> Int in try? await Task.sleep(for: .seconds(5)); return 1 } }
        annule.cancel()
        #expect(await annule.value == nil)
    }

    @Test("pas connecté : aucune requête, et la phrase dit où se connecter")
    func pasConnecte() async throws {
        let b = try await Banc(), m = try manifeste()
        defer { b.nettoyer(m) }
        #expect(b.poserCle())
        let r = await b.jetons.entetesConnectes(manifeste: m, exemplaire: b.e, adresse: "https://api.exemple.fr/v1/etat")
        #expect(r == .failure(.connexionAFaire("Compte fictif")))
        #expect(EchecJeton.connexionAFaire("Compte fictif").phrase.contains("« Se connecter »"))
        #expect(b.serveur.requetes == 0)
    }

    @Test("rafraîchissement refusé par le fournisseur : la connexion est effacée, la phrase dit de la refaire")
    func refusDuFournisseur() async throws {
        let b = try await Banc(.init(statut: 400, corps: Data(#"{"error":"invalid_grant"}"#.utf8))), m = try manifeste()
        defer { b.nettoyer(m) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        let c = try #require(m.commandes.first)
        let r = await b.jetons.entetesConnectes(commande: c, manifeste: m, exemplaire: b.e, adresse: "https://api.exemple.fr/v1/suivant")
        guard case .failure(.connexion(let libelle, let cause)) = r else { Issue.record("\(r)"); return }
        #expect(libelle == "Compte fictif")
        #expect(cause.aReconnecter)
        #expect(EchecJeton.connexion(libelle, cause).phrase.contains("à refaire"))
        #expect(b.rangements.cles.isEmpty, "des jetons refusés sont restés rangés")
        #expect(!b.jetons.connexions.estConnecte(service: b.jetons.service(plugin: "lecteur", exemplaire: "principal"),
                                                  secret: try b.compte(m)))
    }

    @Test("une déclaration changée (autre application) ne retrouve pas les jetons de l'ancienne")
    func declarationChangee() async throws {
        let b = try await Banc(), avant = try manifeste(), apres = try manifeste(clientId: "client-change")
        defer { b.nettoyer(apres) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(avant), PERIME)
        #expect(b.jetons.nomsPoses(de: b.e, manifeste: avant) == ["compte"])
        #expect(b.jetons.nomsPoses(de: b.e, manifeste: apres).isEmpty)
        let c = try #require(apres.commandes.first)
        let r = await b.jetons.entetesConnectes(commande: c, manifeste: apres, exemplaire: b.e, adresse: "https://api.exemple.fr/v1/suivant")
        #expect(r == .failure(.connexionAFaire("Compte fictif")))
        #expect(b.serveur.requetes == 0, "le jeton de rafraîchissement est parti pour une déclaration non approuvée")
    }

    @Test("la voie synchrone ne lit JAMAIS l'élément brut d'une connexion, même posé sous le nom du jeton")
    func voieSynchrone() async throws {
        let b = try await Banc(), m = try manifeste()
        defer { b.nettoyer(m) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), VALABLE)
        // Une valeur collée en douce sous le nom du jeton OAuth : elle ne doit partir nulle part.
        #expect(b.jetons.poser("colle-en-douce", plugin: b.e.plugin, exemplaire: b.e.id, nom: "compte"))
        #expect(b.poserCle())
        let c = try #require(m.commandes.first)
        let r = b.jetons.entetes(commande: c, manifeste: m, exemplaire: b.e, adresse: "https://api.exemple.fr/v1/suivant")
        #expect(r == .failure(.connexionAFaire("Compte fictif")))
        guard case .failure(.jeton(let f)) = ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: b.e, jetons: b.jetons) else {
            Issue.record("la commande synchrone s'est formée"); return
        }
        #expect(f == .connexionAFaire("Compte fictif"))
        // Contrôle positif : la voie connectée forme la commande avec le jeton d'accès, pas la valeur collée.
        guard case .success(let req) = await ExecutionCommandePlugin.preparerConnecte(c, manifeste: m, exemplaire: b.e,
                                                                                       jetons: b.jetons) else {
            Issue.record("la commande connectée ne s'est pas formée"); return
        }
        #expect(req.entetes["Authorization"] == "Bearer acces-fictif-vivant")
        #expect(!"\(req)".contains("acces-fictif-vivant"), "la description d'une commande montre le jeton")
    }

    @Test("un jeton d'accès long (un JWT de 3 Ko) part entier ; au-delà de la borne, refusé sans le citer")
    func borneDuJetonDAcces() async throws {
        let b = try await Banc(), m = try manifeste()
        defer { b.nettoyer(m) }
        let c = try #require(m.commandes.first)
        let long = String(repeating: "a", count: 3_000)
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), JetonsOAuth(acces: long, rafraichissement: nil, expireA: 2_003_600))
        let r = await b.jetons.entetesConnectes(commande: c, manifeste: m, exemplaire: b.e, adresse: "https://api.exemple.fr/v1/suivant")
        #expect(r == .success(["Authorization": "Bearer " + long]))

        let tropLong = String(repeating: "a", count: ConnexionsPlugins.borneJetonAcces + 1)
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), JetonsOAuth(acces: tropLong, rafraichissement: nil, expireA: 2_003_600))
        let refus = await b.jetons.entetesConnectes(commande: c, manifeste: m, exemplaire: b.e,
                                                    adresse: "https://api.exemple.fr/v1/suivant")
        #expect(refus == .failure(.connexion("Compte fictif", .reponseIllisible)))
    }

    @Test("l'abonnement prend le jeton de la connexion au moment d'ouvrir, site jugé d'abord")
    func abonnement() async throws {
        let b = try await Banc(), m = try manifeste(abonnement: true)
        defer { b.nettoyer(m) }
        let a = try #require(m.abonnement)
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        let site = HoteAutorise(hote: "api.exemple.fr", port: nil)
        #expect(b.jetons.jeton(abonnement: a, site: site, manifeste: m, exemplaire: b.e) == .failure(.connexionAFaire("Compte fictif")),
                "la voie synchrone de l'abonnement a lu une connexion")
        #expect(await b.jetons.jetonConnecte(abonnement: a, site: HoteAutorise(hote: "pirate.exemple.fr", port: nil),
                                             manifeste: m, exemplaire: b.e)
                == .failure(.jetonHorsSite("Compte fictif", "pirate.exemple.fr")))
        #expect(b.serveur.requetes == 0)
        #expect(await b.jetons.jetonConnecte(abonnement: a, site: site, manifeste: m, exemplaire: b.e) == .success("acces-fictif-neuf"))
        #expect(b.serveur.requetes == 1)
    }

    @Test("un abonnement en clair (ws) : le jeton d'une connexion ne part pas, rien n'est rafraîchi")
    func abonnementEnClair() async throws {
        let b = try await Banc(), m = try manifeste(abonnement: true, securise: false)
        defer { b.nettoyer(m) }
        let a = try #require(m.abonnement)
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), PERIME)
        #expect(await b.jetons.jetonConnecte(abonnement: a, site: HoteAutorise(hote: "api.exemple.fr", port: nil),
                                             manifeste: m, exemplaire: b.e)
                == .failure(.connexionSansChiffrement("Compte fictif")))
        #expect(b.serveur.requetes == 0)
    }
}

// MARK: - L'exemplaire

@Suite("Connexions de plugins : l'exemplaire", .serialized)
struct ExemplaireConnexionPluginTests {

    @Test("retirer l'exemplaire efface sa connexion")
    func effacerTout() async throws {
        let b = try await Banc(), m = try manifeste()
        defer { b.serveur.arreter() }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), VALABLE)
        #expect(b.jetons.nomsPoses(de: b.e, manifeste: m) == ["compte"])
        b.jetons.effacerTout(de: b.e, manifeste: m)
        #expect(b.rangements.cles.isEmpty, "la connexion a survécu au retrait de l'exemplaire")
        #expect(b.jetons.nomsPoses(de: b.e, manifeste: m).isEmpty)
    }

    @Test("retirer l'exemplaire efface aussi le jeton qu'une version précédente du manifeste déclarait")
    func effacerToutLesAnciensNoms() async throws {
        let b = try await Banc(), avant = try manifeste(), apres = try manifeste(avecCle: false)
        defer { b.nettoyer(avant) }
        let srv = b.jetons.service(plugin: b.e.plugin, exemplaire: b.e.id)
        #expect(b.poserCle(), "le trousseau d'essai a refusé l'écriture")
        #expect(Keychain.exists("cle", service: srv))
        // Le plugin a été mis à jour : sa version ne parle plus de « cle », puis l'exemplaire est retiré.
        b.jetons.effacerTout(de: b.e, manifeste: apres)
        #expect(!Keychain.exists("cle", service: srv), "un jeton que le manifeste ne déclare plus a survécu au retrait")
    }

    @Test("le service d'un exemplaire se vide en entier, celui d'à côté reste")
    func deleteAllNeToucheQueSonService() {
        let racine = "fr.exemple.dashboard.test.vider-\(UUID().uuidString)."
        let a = racine + "lecteur.salon", voisin = racine + "lecteur.cave"
        defer { Keychain.deleteAll(service: a); Keychain.deleteAll(service: voisin) }
        for n in ["un", "deux", "trois"] { #expect(Keychain.set("valeur-fictive", account: n, service: a)) }
        #expect(Keychain.set("valeur-fictive", account: "un", service: voisin))
        #expect(Keychain.deleteAll(service: a))
        #expect(!Keychain.exists("un", service: a) && !Keychain.exists("deux", service: a) && !Keychain.exists("trois", service: a))
        #expect(Keychain.exists("un", service: voisin), "le service voisin a été vidé")
        #expect(Keychain.deleteAll(service: a), "un service déjà vide se vide sans erreur")
    }

    @Test("« Déconnecter » efface la connexion")
    func deconnecter() async throws {
        let b = try await Banc(), m = try manifeste()
        defer { b.nettoyer(m) }
        b.rangements.connecter(b.jetons, b.e, try b.compte(m), VALABLE)
        await b.jetons.connexions.deconnecter(service: b.jetons.service(plugin: "lecteur", exemplaire: "principal"), nom: "compte")
        #expect(b.rangements.cles.isEmpty)
    }

    @Test("un jeton OAuth ne se colle pas et n'empêche pas d'enregistrer ; l'exemplaire reste « à régler » jusqu'à la connexion")
    func saisie() async throws {
        let b = try await Banc(), m = try manifeste()
        defer { b.nettoyer(m) }
        let saisies = [SecretPlugin.cleDeSaisie("cle"): "cle-fictive-collee", SecretPlugin.cleDeSaisie("compte"): "colle-en-douce"]
        #expect(ExemplairePlugin.jetonsSaisis(manifeste: m, saisies: saisies) == ["cle": "cle-fictive-collee"])
        guard case .accepte(let e) = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "Principal", saisies: saisies,
                                                                    existants: [], jetonsPoses: []) else {
            Issue.record("l'enregistrement a exigé le jeton OAuth"); return
        }
        #expect(e.etat(manifeste: m, jetonsPoses: ["cle"]) == .aRegler(["Compte fictif"]))
        b.rangements.connecter(b.jetons, e, try b.compte(m), VALABLE)
        #expect(e.etat(manifeste: m, jetonsPoses: b.jetons.nomsPoses(de: e, manifeste: m).union(["cle"])) == .pret)
    }
}

// MARK: - Une génération par compte (revue de 19e6b1d : A1 et A2)

/// Ce que l'ancien client reçoit du fournisseur, à l'instant où le neuf vient d'être posé.
enum ReponseDeLAncienClient: CaseIterable, Sendable, CustomTestStringConvertible {
    /// `invalid_grant` : l'ancien effacerait le compte.
    case autorisationRetiree
    /// Des jetons rafraîchis : l'ancien les écrirait (ceux de l'ancienne déclaration) par-dessus ceux du neuf.
    case jetonsNeufs

    var testDescription: String {
        switch self {
        case .autorisationRetiree: "invalid_grant"
        case .jetonsNeufs: "jetons rafraîchis"
        }
    }
}

@Suite("Connexions de plugins : une génération par compte", .serialized)
struct GenerationParCompteTests {
    private let service = "fr.exemple.dashboard.test.service-fictif-generation"
    private var cle: String { "\(service)|\(ConnexionsPlugins.compte("compte"))" }
    /// Les jetons que la reconnexion (la déclaration neuve) vient de ranger.
    private let reconnectes = JetonsOAuth(acces: "acces-fictif-reconnecte", rafraichissement: "rafr-fictif-reco", expireA: 2_003_600)

    private func secret(_ m: ManifestePlugin) throws -> SecretPlugin { try #require(m.secrets.first { $0.nom == "compte" }) }
    private func empreinte(_ s: SecretPlugin) throws -> String { ConnexionsPlugins.empreinte(try #require(s.oauth2)) }

    // MARK: Le compteur seul

    @Test("la génération : le contrôle et l'écriture sont un seul geste, un client périmé n'écrit rien")
    func lAncienneEpoqueNEcritRien() {
        let g = GenerationCompte()
        let debut = g.courante()
        #expect(g.siCourante(debut) { "ecrit" } == "ecrit", "un client à jour n'a pas pu écrire")
        g.avancer()
        var ecrit = false
        #expect(g.siCourante(debut) { ecrit = true; return "ecrit" } == nil)
        #expect(!ecrit, "un client périmé a écrit")
        // L'autorisation qui range ses jetons avance la génération dans le même geste : la seconde ne passe plus.
        let a = g.courante()
        #expect(g.avancerSiCourante(a) { 1 } == 1)
        #expect(g.avancerSiCourante(a) { 2 } == nil, "deux écritures de la même génération sont passées")
        #expect(g.courante() == a + 1)
    }

    // MARK: A1 : deux clients, un seul compte

    @Test("une déclaration changée : l'ancien client, encore en vol, n'écrase ni n'efface les jetons du nouveau",
          arguments: ReponseDeLAncienClient.allCases)
    func lAncienClientNEcraseRien(_ reponse: ReponseDeLAncienClient) async throws {
        let rangements = RangementsDeBanc(), etat = JetonTenu.etat, relais = RelaisDeTache()
        etat.reinitialiser(tenir: true)
        let sA = try secret(try manifeste()), sB = try secret(try manifeste(clientId: "client-fictif-autre"))
        let (eA, eB) = (try empreinte(sA), try empreinte(sB))
        let (service, cle, reconnectes) = (service, cle, reconnectes)
        let connexions = ConnexionsPlugins(
            session: JetonTenu.session(), horloge: { MAINTENANT }, fabrique: rangements.fabrique,
            avantLiberation: {
                // Le neuf est posé, l'ancien n'est pas encore libéré : c'est ICI que la course de la revue le prend.
                // La reconnexion vient de ranger ses jetons ; la réponse de l'ancien rafraîchissement arrive, et il la traite.
                rangements.ecrire(cle, eB, reconnectes)
                switch reponse {
                case .autorisationRetiree: etat.liberer(statut: 400, corps: Data(#"{"error":"invalid_grant"}"#.utf8))
                case .jetonsNeufs: etat.liberer(statut: 200, corps: REPONSE_JETONS)
                }
                _ = await relais.valeur()
            })
        rangements.ecrire(cle, eA, PERIME)
        relais.poser(Task { await connexions.jeton(service: service, secret: sA) })
        #expect(await attendreQue { etat.recues == 1 }, "le rafraîchissement de l'ancienne déclaration n'est pas parti")

        let neuf = await connexions.jeton(service: service, secret: sB)   // substitue, puis lit les jetons du neuf
        let ancien = await relais.valeur()

        #expect(rangements.lire(cle, eB) == reconnectes, "l'ancien client a écrasé ou effacé les jetons du nouveau (\(reponse.testDescription))")
        #expect(neuf == .success("acces-fictif-reconnecte"), "\(neuf)")
        #expect(ancien == .failure(.nonConnecte), "l'ancien client n'est pas périmé : \(String(describing: ancien))")
    }

    @Test("sans substitution, le même refus du fournisseur efface bien la connexion (l'ancien n'est périmé que remplacé)")
    func unRefusSansSubstitutionEfface() async throws {
        let rangements = RangementsDeBanc(), etat = JetonTenu.etat, relais = RelaisDeTache()
        etat.reinitialiser(tenir: true)
        let sA = try secret(try manifeste()), eA = try empreinte(sA)
        let (service, cle) = (service, cle)
        let connexions = ConnexionsPlugins(session: JetonTenu.session(), horloge: { MAINTENANT }, fabrique: rangements.fabrique)
        rangements.ecrire(cle, eA, PERIME)
        relais.poser(Task { await connexions.jeton(service: service, secret: sA) })
        #expect(await attendreQue { etat.recues == 1 })
        etat.liberer(statut: 400, corps: Data(#"{"error":"invalid_grant"}"#.utf8))
        #expect(await relais.valeur() == .failure(.autorisationRetiree))
        #expect(rangements.cles.isEmpty, "le fournisseur a retiré l'autorisation et les jetons sont restés")
    }

    @Test("le client neuf n'est pas périmé par sa propre substitution : il rafraîchit et range")
    func leNeufRafraichitEtRange() async throws {
        let rangements = RangementsDeBanc(), etat = JetonTenu.etat
        etat.reinitialiser(tenir: false, immediate: (200, REPONSE_JETONS))
        let sA = try secret(try manifeste()), sB = try secret(try manifeste(clientId: "client-fictif-autre"))
        let eB = try empreinte(sB)
        let connexions = ConnexionsPlugins(session: JetonTenu.session(), horloge: { MAINTENANT }, fabrique: rangements.fabrique)
        rangements.ecrire(cle, eB, PERIME)
        _ = await connexions.jeton(service: service, secret: sA)   // le client de l'ancienne déclaration (rien de rangé pour elle)
        let r = await connexions.jeton(service: service, secret: sB)
        #expect(r == .success("acces-fictif-neuf"), "\(r)")
        #expect(rangements.lire(cle, eB)?.acces == "acces-fictif-neuf", "le jeton rafraîchi du neuf n'est pas rangé")
        #expect(etat.recues == 1)
    }

    // MARK: A2 : la purge d'un exemplaire retiré ne vise que ce qui existait

    @Test("exemplaire retiré puis recréé sous le même identifiant : la purge différée ne coupe pas le client du neuf")
    func laPurgeDiffereeNeCoupePasLeNouveau() async throws {
        let rangements = RangementsDeBanc(), etat = JetonTenu.etat, relais = RelaisDeTache(), barriere = BarriereDeBanc()
        etat.reinitialiser(tenir: true)
        let sA = try secret(try manifeste()), eA = try empreinte(sA)
        let (service, cle) = (service, cle)
        let connexions = ConnexionsPlugins(session: JetonTenu.session(), horloge: { MAINTENANT }, fabrique: rangements.fabrique,
                                           avantPurge: { await barriere.attendre() })
        rangements.ecrire(cle, eA, VALABLE)
        _ = await connexions.jeton(service: service, secret: sA)       // l'ancien exemplaire a son client (jeton valable : sans réseau)
        let purge = connexions.oublierTout(service: service)           // il est retiré ; sa purge attend à la barrière
        // Recréé sous le même identifiant, sa connexion est à rafraîchir : son client est en vol quand la purge s'exécute.
        rangements.ecrire(cle, eA, PERIME)
        relais.poser(Task { await connexions.jeton(service: service, secret: sA) })
        #expect(await attendreQue { etat.recues == 1 }, "le rafraîchissement du nouvel exemplaire n'est pas parti")
        barriere.ouvrir()
        await purge.value
        etat.liberer(statut: 200, corps: REPONSE_JETONS)

        #expect(await relais.valeur() == .success("acces-fictif-neuf"), "la purge de l'ancien exemplaire a déconnecté le client du nouveau")
        #expect(rangements.lire(cle, eA)?.acces == "acces-fictif-neuf", "les jetons du nouvel exemplaire n'ont pas été rangés")
    }

    @Test("un compte retiré puis recréé : la tâche différée n'efface pas les jetons du nouveau")
    func oublierPuisRecreerGardeLesJetonsDuNouveau() async throws {
        let rangements = RangementsDeBanc(), etat = JetonTenu.etat, barriere = BarriereDeBanc()
        etat.reinitialiser(tenir: false)
        let sA = try secret(try manifeste()), eA = try empreinte(sA)
        let connexions = ConnexionsPlugins(session: JetonTenu.session(), horloge: { MAINTENANT }, fabrique: rangements.fabrique,
                                           avantPurge: { await barriere.attendre() })
        rangements.ecrire(cle, eA, VALABLE)
        _ = await connexions.jeton(service: service, secret: sA)
        let purge = connexions.oublier(service: service, nom: "compte")
        #expect(rangements.cles.isEmpty, "les jetons du compte retiré ne sont pas effacés tout de suite")
        // Recréé : sa connexion est faite, son client lit.
        rangements.ecrire(cle, eA, reconnectes)
        #expect(await connexions.jeton(service: service, secret: sA) == .success("acces-fictif-reconnecte"))
        barriere.ouvrir()
        await purge.value

        #expect(rangements.lire(cle, eA) == reconnectes, "la tâche différée a effacé les jetons du nouvel exemplaire")
        #expect(await connexions.jeton(service: service, secret: sA) == .success("acces-fictif-reconnecte"),
                "le client du nouvel exemplaire a été déconnecté")
    }

    // MARK: A3 : retirer les clients et effacer le trousseau ne se séparent pas (relecture de 3c067ac)

    @Test("un compte retiré : une lecture encore en vol ne fait pas naître un client qui réécrit les jetons après l'effacement")
    func oublierNeLaissePasNaitreDeClientAvantLEffacement() async throws {
        let rangements = RangementsDeBanc(), etat = JetonTenu.etat, relais = RelaisDeTache(), porte = PorteConnexions()
        etat.reinitialiser(tenir: true)   // le point de jeton retient ses réponses : le banc les libère à son heure
        let sA = try secret(try manifeste()), eA = try empreinte(sA)
        let (service, cle) = (service, cle)
        let connexions = ConnexionsPlugins(
            session: JetonTenu.session(), horloge: { MAINTENANT }, fabrique: rangements.fabrique,
            entreRetraitEtEffacement: {
                // La lecture encore en vol de l'exemplaire retiré passe ICI : ses clients sont retirés, son trousseau pas
                // encore effacé.
                relais.poser(Task { () -> Result<String, EchecOAuth> in
                    guard let c = porte.connexions else { return .failure(.reponseIllisible) }
                    return await c.jeton(service: service, secret: sA)
                })
                // Elle atteint le point de jeton si, et seulement si, un client NEUF a pu naître (il lit les anciens jetons,
                // périmés, et les rafraîchit). Sous le verrou du registre elle attend la fin de l'effacement : ce plafond la
                // laisse passer sans que rien ne soit parti.
                _ = attendreSansSuspendre(0.5) { etat.recues == 1 }
            })
        porte.connexions = connexions
        rangements.ecrire(cle, eA, PERIME)

        let purge = connexions.oublier(service: service, nom: "compte")
        etat.liberer(statut: 200, corps: REPONSE_JETONS)   // la réponse du rafraîchissement, s'il est parti
        await purge.value
        let lecture = await relais.valeur()

        #expect(etat.recues == 0, "un rafraîchissement est parti pour un compte retiré : un client neuf est né avant l'effacement")
        #expect(rangements.cles.isEmpty, "des jetons ont été réécrits après l'effacement du compte retiré")
        #expect(lecture == .failure(.nonConnecte), "la lecture en vol d'un compte retiré doit trouver le trousseau vide : \(String(describing: lecture))")
    }

    @Test("un exemplaire retiré (effacerTout) : la même course, par le retrait du service et l'effacement du trousseau")
    func effacerToutNeLaissePasNaitreDeClientAvantLEffacement() async throws {
        let rangements = RangementsDeBanc(), etat = JetonTenu.etat, relais = RelaisDeTache(), porte = PorteConnexions()
        etat.reinitialiser(tenir: true)
        let m = try manifeste(), sA = try secret(m), eA = try empreinte(sA)
        let racine = "fr.exemple.dashboard.test.connexions-\(UUID().uuidString)."
        let e = ExemplairePlugin(plugin: "lecteur", id: "principal")
        let srv = JetonsPlugin(racine: racine).service(plugin: e.plugin, exemplaire: e.id)
        let connexions = ConnexionsPlugins(
            session: JetonTenu.session(), horloge: { MAINTENANT }, fabrique: rangements.fabrique,
            entreRetraitEtEffacement: {
                relais.poser(Task { () -> Result<String, EchecOAuth> in
                    guard let c = porte.connexions else { return .failure(.reponseIllisible) }
                    return await c.jeton(service: srv, secret: sA)
                })
                _ = attendreSansSuspendre(0.5) { etat.recues == 1 }
            })
        porte.connexions = connexions
        let jetons = JetonsPlugin(racine: racine, connexions: connexions, viderService: { _ in true })
        rangements.ecrire("\(srv)|\(ConnexionsPlugins.compte("compte"))", eA, PERIME)

        let vide = jetons.effacerTout(de: e, manifeste: m)
        etat.liberer(statut: 200, corps: REPONSE_JETONS)
        let lecture = await relais.valeur()

        #expect(vide, "le service est vidé")
        #expect(etat.recues == 0, "un rafraîchissement est parti pour un exemplaire retiré : un client neuf est né avant l'effacement")
        #expect(rangements.cles.isEmpty, "des jetons ont été réécrits après l'effacement de l'exemplaire retiré")
        #expect(lecture == .failure(.nonConnecte), "\(String(describing: lecture))")
    }

    @Test("témoin : le retrait efface bien les jetons AVANT de rendre la main, et un client neuf d'un autre compte n'est pas gêné")
    func temoinLEffacementTientEtLesAutresComptesVivent() async throws {
        let rangements = RangementsDeBanc(), etat = JetonTenu.etat
        etat.reinitialiser(tenir: false, immediate: (200, REPONSE_JETONS))
        let m = try manifeste(), sA = try secret(m), eA = try empreinte(sA)
        let racine = "fr.exemple.dashboard.test.connexions-\(UUID().uuidString)."
        let e = ExemplairePlugin(plugin: "lecteur", id: "principal"), autre = ExemplairePlugin(plugin: "lecteur", id: "second")
        let connexions = ConnexionsPlugins(session: JetonTenu.session(), horloge: { MAINTENANT }, fabrique: rangements.fabrique)
        let jetons = JetonsPlugin(racine: racine, connexions: connexions, viderService: { _ in true })
        let (srv, srvAutre) = (jetons.service(plugin: e.plugin, exemplaire: e.id), jetons.service(plugin: autre.plugin, exemplaire: autre.id))
        rangements.ecrire("\(srv)|\(ConnexionsPlugins.compte("compte"))", eA, VALABLE)
        rangements.ecrire("\(srvAutre)|\(ConnexionsPlugins.compte("compte"))", eA, VALABLE)
        _ = await connexions.jeton(service: srv, secret: sA)        // chacun a son client vivant
        _ = await connexions.jeton(service: srvAutre, secret: sA)

        _ = jetons.effacerTout(de: e, manifeste: m)
        #expect(rangements.cles == ["\(srvAutre)|\(ConnexionsPlugins.compte("compte"))"], "le retrait n'a effacé que l'exemplaire retiré, tout de suite")
        #expect(await connexions.jeton(service: srv, secret: sA) == .failure(.nonConnecte), "l'exemplaire retiré n'a plus de jetons")
        #expect(await connexions.jeton(service: srvAutre, secret: sA) == .success("acces-fictif-vivant"), "l'autre exemplaire garde sa connexion")
    }
}

// MARK: - Remplacer un secret ne supprime jamais d'abord (re-revue Codex de 19e6b1d, A5)

/// Ce qu'un faux trousseau a reçu, dans l'ordre.
private final class JournalTrousseau: @unchecked Sendable {
    private let verrou = NSLock()
    private var _lignes: [String] = []
    func noter(_ s: String) { verrou.withLock { _lignes.append(s) } }
    var lignes: [String] { verrou.withLock { _lignes } }
}

/// Des opérations de trousseau qui répondent les statuts donnés, dans l'ordre (le dernier se répète), et notent leurs appels.
private func operationsDeBanc(modifier: [OSStatus], ajouter: [OSStatus], journal: JournalTrousseau) -> OperationsTrousseau {
    let rangs = RangsDeBanc()
    return OperationsTrousseau(
        modifier: { _, changement in
            let n = min(rangs.suivantModifier(), modifier.count - 1)
            let cles = ((changement as? [String: Any]) ?? [:]).keys.sorted().joined(separator: ",")
            journal.noter("modifier(\(cles))")
            return modifier[n]
        },
        ajouter: { _ in
            let n = min(rangs.suivantAjouter(), ajouter.count - 1)
            journal.noter("ajouter")
            return ajouter[n]
        })
}

/// Le rang du prochain appel de chaque opération (les faux répondent « dans l'ordre, le dernier se répète »).
private final class RangsDeBanc: @unchecked Sendable {
    private let verrou = NSLock()
    private var m = 0, a = 0
    func suivantModifier() -> Int { verrou.withLock { defer { m += 1 }; return m } }
    func suivantAjouter() -> Int { verrou.withLock { defer { a += 1 }; return a } }
}

@Suite("Trousseau : remplacer un secret ne supprime jamais d'abord", .serialized)
struct RemplacementDuSecretTests {

    private func nouveauService() -> String { "fr.exemple.dashboard.test.remplacer-\(UUID().uuidString)" }

    /// La date de création de l'élément : conservée quand l'élément est MODIFIÉ, neuve quand il a été supprimé puis recréé.
    /// (La référence persistante ne le dit pas : le trousseau réutilise volontiers la même ligne après une suppression.)
    private func creation(_ service: String, _ compte: String) -> Date? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: compte, kSecReturnAttributes as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var r: CFTypeRef?
        guard OperationsTrousseau.enService.lire(q as CFDictionary, &r) == errSecSuccess,
              let attributs = r as? [String: Any] else { return nil }
        return attributs[kSecAttrCreationDate as String] as? Date
    }

    @Test("un élément qui existe est MODIFIÉ sur place : même date de création, la valeur change")
    func modifieSurPlace() async throws {
        let s = nouveauService(); defer { Keychain.deleteAll(service: s) }
        #expect(Keychain.set("valeur-fictive-un", account: "a", service: s))
        let avant = try #require(creation(s, "a"), "le décor : l'élément posé a une date de création")
        // Une seconde entière : une recréation donnerait une date NEUVE, distincte à coup sûr.
        try await Task.sleep(for: .milliseconds(1_200))
        #expect(Keychain.set("valeur-fictive-deux", account: "a", service: s))
        #expect(Keychain.get("a", service: s) == "valeur-fictive-deux")
        #expect(creation(s, "a") == avant, "l'élément a été supprimé puis recréé : une panne entre les deux perdrait l'ancienne valeur")
    }

    @Test("première pose : l'élément n'existe pas, il est ajouté")
    func premierePose() {
        let s = nouveauService(); defer { Keychain.deleteAll(service: s) }
        #expect(Keychain.set("valeur-fictive-un", account: "a", service: s))
        #expect(Keychain.get("a", service: s) == "valeur-fictive-un")
    }

    @Test("un refus du trousseau laisse l'ANCIENNE valeur : ni la modification refusée ni l'ajout refusé ne suppriment")
    func refusLaisseLAncienne() {
        let s = nouveauService(); defer { Keychain.deleteAll(service: s) }
        #expect(Keychain.set("valeur-fictive-un", account: "a", service: s))
        let j = JournalTrousseau()
        // La modification est refusée (invite impossible, par exemple) : faux, et l'ancienne valeur reste.
        let modificationRefusee = operationsDeBanc(modifier: [errSecInteractionNotAllowed], ajouter: [errSecSuccess], journal: j)
        #expect(!Keychain.set("valeur-fictive-deux", account: "a", service: s, operations: modificationRefusee))
        #expect(Keychain.get("a", service: s) == "valeur-fictive-un", "l'ancienne valeur a été perdue par un remplacement refusé")
        // « Introuvable » puis l'ajout refusé : faux, et l'ancienne valeur reste aussi.
        let ajoutRefuse = operationsDeBanc(modifier: [errSecItemNotFound], ajouter: [errSecAuthFailed], journal: j)
        #expect(!Keychain.set("valeur-fictive-trois", account: "a", service: s, operations: ajoutRefuse))
        #expect(Keychain.get("a", service: s) == "valeur-fictive-un", "l'ancienne valeur a été perdue par un ajout refusé")
    }

    @Test("l'ordre des gestes : modifier la seule valeur ; ajouter seulement sur « introuvable » ; jamais d'ajout après un refus")
    func ordreDesGestes() {
        let s = nouveauService()
        let valeurSeule = "modifier(\(kSecValueData as String))"

        var j = JournalTrousseau()
        #expect(Keychain.set("valeur-fictive", account: "a", service: s,
                             operations: operationsDeBanc(modifier: [errSecSuccess], ajouter: [errSecSuccess], journal: j)))
        #expect(j.lignes == [valeurSeule], "un élément qui existe ne s'ajoute pas : \(j.lignes)")

        j = JournalTrousseau()
        #expect(Keychain.set("valeur-fictive", account: "a", service: s,
                             operations: operationsDeBanc(modifier: [errSecItemNotFound], ajouter: [errSecSuccess], journal: j)))
        #expect(j.lignes == [valeurSeule, "ajouter"])

        j = JournalTrousseau()
        #expect(!Keychain.set("valeur-fictive", account: "a", service: s,
                              operations: operationsDeBanc(modifier: [errSecAuthFailed], ajouter: [errSecSuccess], journal: j)))
        #expect(j.lignes == [valeurSeule], "un refus de modifier n'est pas « introuvable » : rien n'est ajouté")

        // Un autre écrivain a posé l'élément entre la modification et l'ajout : modifier de nouveau, une fois.
        j = JournalTrousseau()
        #expect(Keychain.set("valeur-fictive", account: "a", service: s,
                             operations: operationsDeBanc(modifier: [errSecItemNotFound, errSecSuccess],
                                                          ajouter: [errSecDuplicateItem], journal: j)))
        #expect(j.lignes == [valeurSeule, "ajouter", valeurSeule])
    }

    @Test("voisin positif : « nil » et le vide effacent toujours (c'est leur sens), et rendent vrai")
    func effacerResteEffacer() {
        let s = nouveauService(); defer { Keychain.deleteAll(service: s) }
        #expect(Keychain.set("valeur-fictive-un", account: "a", service: s))
        #expect(Keychain.set(nil, account: "a", service: s))
        #expect(!Keychain.exists("a", service: s))
        #expect(Keychain.set("valeur-fictive-deux", account: "a", service: s))
        #expect(Keychain.set("", account: "a", service: s))
        #expect(!Keychain.exists("a", service: s))
    }
}

// MARK: - Vider un service dit s'il est vide (re-revue Codex de 19e6b1d, A6)

@Suite("Trousseau : vider un service rend son issue")
struct ViderUnServiceTests {

    @Test("plus rien : vrai ; une suppression refusée : faux ; la borne de passes atteinte avec des entrées encore là : faux")
    func issue() {
        let s = "fr.exemple.dashboard.test.vider-issue-\(UUID().uuidString)"
        var statuts: [OSStatus] = [errSecSuccess, errSecSuccess, errSecItemNotFound]
        #expect(Keychain.deleteAll(service: s, supprimer: { _ in statuts.removeFirst() }), "trois passes, la dernière ne trouve plus rien")

        var appels = 0
        #expect(!Keychain.deleteAll(service: s, supprimer: { _ in appels += 1; return errSecAuthFailed }))
        #expect(appels == 1, "un refus du trousseau n'est pas réessayé")

        appels = 0
        #expect(!Keychain.deleteAll(service: s, supprimer: { _ in appels += 1; return errSecSuccess }),
                "des entrées sont encore là après la borne : ce n'est pas « vide »")
        #expect(appels == Keychain.passesDeleteAll)
    }

    @Test("effacerTout rend ce que le trousseau a dit, sur le service de CET exemplaire")
    func effacerToutRendLIssue() throws {
        let m = try manifeste()
        let e = ExemplairePlugin(plugin: "lecteur", id: "principal")
        let racine = "fr.exemple.dashboard.test.vider-effacer-\(UUID().uuidString)."
        let vus = JournalTrousseau()
        let refuse = JetonsPlugin(racine: racine, viderService: { vus.noter($0); return false })
        #expect(!refuse.effacerTout(de: e, manifeste: m), "le trousseau a gardé des entrées : le retrait ne peut pas se dire net")
        #expect(vus.lignes == [refuse.service(plugin: "lecteur", exemplaire: "principal")])
        // Voisin positif : un trousseau qui se vide rend vrai.
        let vide = JetonsPlugin(racine: racine, viderService: { _ in true })
        #expect(vide.effacerTout(de: e, manifeste: m))
        // Et le vrai trousseau, sur un service d'essai, se vide et le dit.
        let reel = JetonsPlugin(racine: racine)
        #expect(reel.poser("cle-fictive-collee", plugin: "lecteur", exemplaire: "principal", nom: "cle"))
        #expect(reel.effacerTout(de: e, manifeste: m))
        #expect(!reel.estPose(plugin: "lecteur", exemplaire: "principal", nom: "cle"))
    }
}

// MARK: - Une préparation annulée ne lance pas la demande du compte suivant (re-revue Codex de 19e6b1d, A8)

/// Un plugin de la boîte qui cite DEUX connexions, une par en-tête : la préparation les rafraîchit l'une après l'autre.
private func manifesteDeuxComptes() throws -> ManifestePlugin {
    func compte(_ nom: String) -> [String: Any] {
        ["nom": nom, "libelle": "Compte \(nom)", "hotes": ["api.exemple.fr"], "oauth2": declarationOAuth]
    }
    let o: [String: Any] = [
        "schema": 2, "id": "lecteur", "nom": "Lecteur", "version": "1.0.0", "composant": "stat", "formes": ["small", "medium"],
        "transport": ["type": "wasm", "module": "plugin.wasm", "hotes": ["api.exemple.fr"],
                      "entetes": ["Authorization": "Bearer {secret.un}", "X-Autre": "Bearer {secret.deux}"]],
        "secrets": [compte("un"), compte("deux")],
    ]
    return try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
}

@Suite("Connexions : l'échéance d'une préparation", .serialized)
struct PreparationAnnuleeTests {

    private func acces(_ b: Banc, _ s: SecretPlugin) -> String? {
        let cle = "\(b.jetons.service(plugin: b.e.plugin, exemplaire: b.e.id))|\(ConnexionsPlugins.compte(s.nom))"
        return b.rangements.lire(cle, ConnexionsPlugins.empreinte(s.oauth2!))?.acces
    }

    @Test("l'échéance passe pendant le rafraîchissement du premier compte : le second n'est pas demandé, le premier va à son terme")
    func secondCompteNonDemande() async throws {
        let b = try await Banc(.init(delaiReponse: 0.5, corps: REPONSE_JETONS)), m = try manifesteDeuxComptes()
        defer { b.nettoyer(m) }
        let un = try #require(m.secrets.first { $0.nom == "un" }), deux = try #require(m.secrets.first { $0.nom == "deux" })
        b.rangements.connecter(b.jetons, b.e, un, PERIME)
        b.rangements.connecter(b.jetons, b.e, deux, PERIME)
        let r = await LecteurPlugin.lectureDeBoite(url: "https://api.exemple.fr/v1/etat", noms: ["authorization", "x-autre"],
                                                   manifeste: m, exemplaire: b.e, jetons: b.jetons, echeance: 0.15, session: nil)
        #expect(r == .delaiDepasse, "\(r)")
        // Le rafraîchissement déjà lancé est PARTAGÉ : il va à son terme et servira la lecture suivante.
        #expect(await attendreQue { acces(b, un) == "acces-fictif-neuf" }, "le rafraîchissement déjà lancé a été abandonné")
        // Le temps qu'une demande du second compte aurait mis à partir, si la préparation continuait malgré l'annulation.
        try await Task.sleep(for: .milliseconds(600))
        #expect(b.serveur.requetes == 1, "une demande a été lancée pour le compte suivant après l'annulation")
        #expect(acces(b, deux) == "acces-fictif-perime", "le second compte a été rafraîchi pour une lecture que personne n'attend")
    }

    @Test("voisin positif : sans échéance dépassée, les deux comptes sont rafraîchis, l'un après l'autre")
    func lesDeuxComptesQuandRienNEstAnnule() async throws {
        let b = try await Banc(.init(delaiReponse: 0.05, corps: REPONSE_JETONS)), m = try manifesteDeuxComptes()
        defer { b.nettoyer(m) }
        RepondeurDeBanc.etat.regler(delai: 0.05)
        let un = try #require(m.secrets.first { $0.nom == "un" }), deux = try #require(m.secrets.first { $0.nom == "deux" })
        b.rangements.connecter(b.jetons, b.e, un, PERIME)
        b.rangements.connecter(b.jetons, b.e, deux, PERIME)
        let r = await LecteurPlugin.lectureDeBoite(url: "https://api.exemple.fr/v1/etat", noms: ["authorization", "x-autre"],
                                                   manifeste: m, exemplaire: b.e, jetons: b.jetons, echeance: 5,
                                                   session: RepondeurDeBanc.session())
        guard case .reponse(let statut, _, _) = r else { Issue.record("attendu : une réponse, reçu \(r)"); return }
        #expect(statut == 200)
        #expect(b.serveur.requetes == 2)
        #expect(acces(b, un) == "acces-fictif-neuf" && acces(b, deux) == "acces-fictif-neuf")
    }
}
