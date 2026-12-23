import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

// Les connexions OAuth DÉCLARÉES par un plugin (V2 §2.4f), côté app : ce que l'approbation en dit, le formulaire de
// l'exemplaire (« Se connecter », « Annuler », « Déconnecter »), Réglages › Connexions, et le modèle qui mène
// l'autorisation. Le moteur (rangement, rafraîchissement, site jugé avant) est prouvé par `ConnexionsPluginsTests`.
//
// ⚠ Rien ne touche le trousseau ni un fournisseur réel : des rangements EN MÉMOIRE (`RangementsEnMemoire`), un point de
// jeton FICTIF servi par un `URLProtocol` (aucune socket vers l'extérieur), un « navigateur » qui frappe l'adresse de
// retour sur la boucle locale comme le fournisseur le ferait. Jetons, identifiants et sites : FICTIFS.

// MARK: - Le décor

/// La déclaration `oauth2` du plugin d'essai (une fonction : un `[String: Any]` global n'est pas `Sendable`).
private func declaration() -> [String: Any] {
    ["autorisation": "https://compte.exemple.fr/autoriser", "jeton": "https://compte.exemple.fr/jeton",
     "client_id": "client-fictif", "portees": ["lecture"]]
}

/// Un plugin qui lit avec le jeton d'une connexion (« compte ») ; `avecCle` ajoute un jeton à coller (« cle »).
private func objetManifeste(oauth: [String: Any] = declaration(), avecCle: Bool = false, points: [String: Any]? = nil,
                            transport: [String: Any]? = nil) -> [String: Any] {
    var entetes = ["Authorization": "Bearer {secret.compte}"]
    var secrets: [[String: Any]] = [["nom": "compte", "libelle": "Compte fictif", "hotes": ["api.exemple.fr"], "oauth2": oauth]]
    if avecCle {
        entetes["X-Cle"] = "{secret.cle}"
        secrets.append(["nom": "cle", "libelle": "Clé collée", "hotes": ["api.exemple.fr"]])
    }
    var o: [String: Any] = [
        "schema": 2, "id": "compteur", "nom": "Compteur", "version": "1.0.0", "composant": "stat", "formes": ["small", "medium"],
        "transport": transport ?? ["type": "http", "url": "https://api.exemple.fr/v1/etat", "entetes": entetes],
        "secrets": secrets,
    ]
    if let points { o["points"] = points }
    return o
}

private func manifeste(_ o: [String: Any] = objetManifeste()) throws -> ManifestePlugin {
    try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
}

/// Des rangements en mémoire qui respectent l'empreinte, comme `RangementOAuthPlugin` au trousseau.
final class RangementsEnMemoire: @unchecked Sendable {
    private let verrou = NSLock()
    private var elements: [String: (empreinte: String, jetons: JetonsOAuth)] = [:]

    struct Un: RangementOAuth {
        let parent: RangementsEnMemoire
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
    var acces: [String] { verrou.withLock { elements.values.map(\.jetons.acces).sorted() } }
}

/// Le point de jeton FICTIF : il répond à `compte.exemple.fr` sans socket, et compte les échanges.
final class PointDeJetonFictif: URLProtocol {
    private static let verrou = NSLock()
    nonisolated(unsafe) private static var _echanges = 0
    static var echanges: Int { verrou.withLock { _echanges } }

    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [PointDeJetonFictif.self]
        return URLSession(configuration: c)
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "compte.exemple.fr" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.verrou.withLock { Self._echanges += 1 }
        let corps = Data(#"{"access_token":"acces-fictif-neuf","token_type":"Bearer","expires_in":3600,"refresh_token":"rafr-fictif-1"}"#.utf8)
        let r = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: corps)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Le « navigateur » : il lit l'adresse d'autorisation, puis frappe l'adresse de retour (sur la boucle locale) comme le
/// fournisseur le ferait après le consentement (`accepte`) ou le refus. `ouvre == false` : il ne s'ouvre jamais.
final class NavigateurFictif: @unchecked Sendable {
    enum Conduite { case accepte, refuse, neSOuvrePas }
    private let verrou = NSLock()
    private var _ouvertures = 0
    private var _vue: URLComponents?
    let conduite: Conduite
    let delai: Duration
    init(_ conduite: Conduite = .accepte, delai: Duration = .zero) { self.conduite = conduite; self.delai = delai }
    var ouvertures: Int { verrou.withLock { _ouvertures } }
    func parametre(_ n: String) -> String? { verrou.withLock { _vue?.queryItems?.first { $0.name == n }?.value } }

    func ouvrir(_ url: URL) async -> Bool {
        verrou.withLock { _ouvertures += 1; _vue = URLComponents(url: url, resolvingAgainstBaseURL: false) }
        if delai > .zero { try? await Task.sleep(for: delai) }
        guard conduite != .neSOuvrePas, let retour = parametre("redirect_uri"), let etat = parametre("state") else { return false }
        let fin = conduite == .accepte ? "code=code-fictif&state=\(etat)" : "error=access_denied&state=\(etat)"
        if let u = URL(string: "\(retour)?\(fin)") { _ = try? await URLSession(configuration: .ephemeral).data(from: u) }
        return true
    }
}

/// Le modèle d'un plugin « compteur » à connexion, son premier exemplaire « Salon » (il prend la place « principal » :
/// sans sa connexion, le plugin tel quel n'est pas prêt), et ce qui l'entoure.
@MainActor
struct BancConnexion {
    let banc: BancPlugins
    /// Les rangements des jetons OAuth (en mémoire) : les MÊMES que ceux du modèle.
    let stockes: RangementsEnMemoire
    let navigateur: NavigateurFictif
    /// Ce que le faux lecteur a lu : le MÊME journal que celui du modèle.
    let lectures: JournalLectures
    let modele: ModelePlugins
    let salon = ExemplairePlugin(plugin: "compteur", id: ExemplairePlugin.principal)

    static func creer(_ navigateur: NavigateurFictif = NavigateurFictif(), objet: [String: Any] = objetManifeste(),
                      approuver: Bool = true, exemplaire: Bool = true) async throws -> BancConnexion {
        let banc = try BancPlugins.creer()
        let d = banc.dossier("compteur")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: objet, options: [.sortedKeys])
            .write(to: d.appendingPathComponent("plugin.json"), options: .atomic)
        let rangements = RangementsEnMemoire()
        let connexions = ConnexionsPlugins(session: PointDeJetonFictif.session(), fabrique: rangements.fabrique)
        let jetons = JetonsPlugin(racine: "fr.exemple.dashboard.test.connexions-exemplaires-\(UUID().uuidString).",
                                  connexions: connexions)
        let journal = JournalLectures(), horloge = HorlogeDeTest()
        let modele = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                                   horloge: { horloge.maintenant }, jetons: jetons,
                                   lecteur: { _, e, _, _ in
                                       journal.noter(e)
                                       return .success(try! reponse(reponseJSON(epoch: horloge.epoch)))
                                   },
                                   navigateur: { await navigateur.ouvrir($0) }, echeanceConnexion: .seconds(5))
        await modele.decouvrir()
        if approuver {
            let vue = try #require(modele.entrees.first { $0.pluginId == "compteur" }?.empreinte)
            #expect(await modele.approuver("compteur", vue: vue, alerteEchec: false))
        }
        if exemplaire {
            let v = modele.ajouterExemplaire(plugin: "compteur", nom: "Salon", saisies: [:])
            #expect(v.exemplaire?.id == ExemplairePlugin.principal,
                    "une connexion OAuth ne se colle pas : l'exemplaire s'enregistre sans elle (\(v.refus))")
        }
        return BancConnexion(banc: banc, stockes: rangements, navigateur: navigateur, lectures: journal, modele: modele)
    }

    var manifeste: ManifestePlugin? { modele.entrees.first { $0.pluginId == "compteur" }?.manifeste }
    var entree: EntreePlugin? { modele.entree("compteur#\(ExemplairePlugin.principal)") }
    var etat: EtatAutorisationApp { modele.connexionsExemplaires.etat(salon, nom: "compte") }

    /// Le champ « Compte fictif » du formulaire de « Salon », tel que la vue le dessine.
    func champ() throws -> ChampJeton {
        let m = try #require(manifeste)
        let champs = PlanFormulaireExemplaire.champsJetons(
            manifeste: m, brouillon: BrouillonExemplaire(plugin: "compteur", modifie: salon.id),
            poses: entree?.jetonsPoses ?? [], connexions: modele.connexionsExemplaires.etats(de: salon))
        return try #require(champs.first { $0.nom == "compte" })
    }

    func attendre(_ condition: () -> Bool, au plus: Duration = .seconds(3)) async throws {
        let debut = ContinuousClock.now
        while !condition(), ContinuousClock.now - debut < plus { try await Task.sleep(for: .milliseconds(10)) }
    }

    func nettoyer() { banc.nettoyer() }
}

// MARK: - Le formulaire (pur)

@Suite struct FormulaireConnexionTests {
    func champ(modifie: String? = "salon", poses: Set<String> = [], etats: [String: EtatAutorisationApp] = [:],
               saisies: [String: String] = [:]) throws -> (connexion: ChampJeton, cle: ChampJeton) {
        let m = try manifeste(objetManifeste(avecCle: true))
        let b = BrouillonExemplaire(plugin: "compteur", modifie: modifie, saisies: saisies)
        let champs = PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: b, poses: poses, connexions: etats)
        return (try #require(champs.first { $0.nom == "compte" }), try #require(champs.first { $0.nom == "cle" }))
    }

    @Test func unExemplaireNeufSEnregistreDAbord() throws {
        let c = try champ(modifie: nil).connexion
        #expect(c.connexion == ConnexionChamp(chez: "compte.exemple.fr", etat: .aEnregistrer))
        #expect(c.phrase == "Ajoute d'abord l'exemplaire : tu te connecteras ensuite chez « compte.exemple.fr », dans ton navigateur.")
        #expect(!c.ambre)
    }

    @Test func chaqueEtatSaPhraseEtSonBouton() throws {
        let aFaire = try champ().connexion
        #expect(aFaire.connexion?.etat == .aFaire)
        #expect(aFaire.phrase == "Tu te connectes chez « compte.exemple.fr », dans ton navigateur. "
                + "Le jeton ne part que vers « api.exemple.fr » et nulle part ailleurs.")
        #expect(aFaire.requis && !aFaire.pose)

        let attente = try champ(etats: ["compte": .attente]).connexion
        #expect(attente.connexion?.etat == .attente)
        #expect(attente.phrase == "Termine la connexion dans ton navigateur, chez « compte.exemple.fr ».")
        #expect(!attente.ambre, "attendre le navigateur n'est pas un problème")

        let connectee = try champ(poses: ["compte"]).connexion
        #expect(connectee.connexion?.etat == .connectee)
        #expect(connectee.phrase.hasPrefix("Connecté chez « compte.exemple.fr ». Le jeton ne part que vers « api.exemple.fr »"))

        let echec = try champ(etats: ["compte": .echec(.refusParLaPersonne)]).connexion
        #expect(echec.connexion?.etat == .echec(EchecOAuth.refusParLaPersonne.phrase))
        #expect(echec.phrase == EchecOAuth.refusParLaPersonne.phrase && echec.ambre)
    }

    /// Une seconde fenêtre peut connecter pendant que celle-ci attend : l'attente se dit, pas « connecté » sous « Annuler ».
    /// Et un échec ancien ne cache pas une connexion faite depuis.
    @Test func lOrdreDesEtats() {
        #expect(PlanFormulaireExemplaire.etatConnexion(neuf: false, pose: true, autorisation: .attente) == .attente)
        #expect(PlanFormulaireExemplaire.etatConnexion(neuf: false, pose: true, autorisation: .echec(.injoignable)) == .connectee)
        #expect(PlanFormulaireExemplaire.etatConnexion(neuf: true, pose: true, autorisation: .attente) == .aEnregistrer)
        #expect(PlanFormulaireExemplaire.etatConnexion(neuf: false, pose: false, autorisation: .repos) == .aFaire)
        #expect(PlanFormulaireExemplaire.etatConnexion(neuf: false, pose: false, autorisation: nil) == .aFaire)
    }

    @Test func unJetonACollerNeChangePas() throws {
        let (connexion, cle) = try champ(saisies: ["secret.compte": "colle-par-erreur", "secret.cle": "cle-fictive"])
        #expect(cle.connexion == nil)
        #expect(cle.phrase == cle.destination && cle.saisi && !cle.ambre)
        #expect(!connexion.saisi, "rien ne se colle dans une connexion : un texte sous sa clé ne compte pas comme saisi")
    }
}

// MARK: - L'approbation (pur)

@Suite struct ApprobationConnexionTests {
    @Test func laConnexionDitChezQuiPourQuiEtQuelsAcces() throws {
        let lignes = PlanApprobationPlugin.jetons(try manifeste(objetManifeste(avecCle: true)))
        let connexion = try #require(lignes.first { $0.hasPrefix("Une connexion « Compte fictif »") })
        #expect(connexion == "Une connexion « Compte fictif » (nom : compte) : tu te connectes toi-même, depuis le formulaire "
                + "de l'exemplaire, dans ton navigateur, chez « compte.exemple.fr », pour l'application « client-fictif », avec "
                + "les accès « lecture ». L'app garde ses jetons dans le trousseau de ton Mac, les rafraîchit chez le même "
                + "fournisseur, et le jeton part uniquement vers « api.exemple.fr ». Le plugin ne le voit jamais.")
        #expect(lignes.contains { $0.hasPrefix("Un jeton « Clé collée »") && $0.contains("tu le colles") },
                "le jeton à coller garde sa phrase")
        #expect(!connexion.contains("colle"))
    }

    /// La ligne « Utilise » de la fiche résume, elle ne recopie pas : avant, elle joignait les paragraphes entiers par
    /// « ; » (« …jamais. ; Ajouté par… »), et la fiche disait deux fois la même chose.
    @Test func laLigneUtiliseResumeChaqueJetonEnQuelquesMots() throws {
        let m = try manifeste(objetManifeste(avecCle: true))
        #expect(PlanApprobationPlugin.utilise(m) == ["une connexion « Compte fictif » chez « compte.exemple.fr »",
                                                     "un jeton « Clé collée » à coller"])
        #expect(PlanApprobationPlugin.utilise(m).allSatisfy { !$0.contains(";") && !$0.contains("trousseau") })
    }

    @Test func unRafraichissementAilleursEtSansAccesNommeSeDisent() throws {
        var o = declaration()
        o["jeton"] = "https://jetons.exemple.net:8443/echange"
        o["portees"] = [] as [String]
        let l = try #require(PlanApprobationPlugin.jetons(try manifeste(objetManifeste(oauth: o))).first)
        #expect(l.contains("sans accès nommé (le fournisseur dit lesquels)"))
        #expect(l.contains("les rafraîchit auprès de « jetons.exemple.net:8443 »"))
    }

    @Test func lesPointsDeLaMusiqueUnePhraseParRole() throws {
        let musique = PointsPlugin.musiqueSource
        let aucun = try manifeste()
        #expect(PlanApprobationPlugin.points(aucun).isEmpty)

        let source = try manifeste(objetManifeste(points: ["remplit": [musique]]))
        let p1 = PlanApprobationPlugin.points(source)
        #expect(p1.count == 1 && p1[0].hasPrefix("Peut devenir ta source de musique"))

        let exec: [String: Any] = ["type": "exec", "argv": ["{dossier}/lire.sh"]]
        let lecteur = try manifeste(objetManifeste(points: ["lit": [musique], "commande": [musique]], transport: exec))
        let p2 = PlanApprobationPlugin.points(lecteur)
        #expect(p2.count == 2)
        #expect(p2.first?.hasPrefix("Reçoit le morceau qui joue sur le mur") == true)
        #expect(p2.first?.contains("Jamais la pochette, jamais un jeton du fournisseur") == true)
        #expect(p2.last?.hasPrefix("Peut te proposer des boutons de geste sur la musique") == true)
    }
}

// MARK: - Le modèle : « Se connecter », « Annuler », « Déconnecter »

@MainActor
@Suite(.serialized) struct ModeleConnexionsExemplairesTests {

    /// Le chemin entier : l'exemplaire est « à régler » sans sa connexion ; « Se connecter » ouvre le navigateur, le
    /// retour échange le code UNE fois, les jetons sont rangés, l'exemplaire est prêt et se relit tout de suite.
    @Test func seConnecterPuisSeDeconnecter() async throws {
        let b = try await BancConnexion.creer()
        defer { b.nettoyer() }
        #expect(b.entree?.etatExemplaire == .aRegler(["Compte fictif"]))
        #expect(try b.champ().connexion?.etat == .aFaire)
        let avant = PointDeJetonFictif.echanges

        let tache = try #require(b.modele.connecter(plugin: "compteur", id: b.salon.id, nom: "compte"))
        #expect(b.etat == .attente)
        #expect(try b.champ().connexion?.etat == .attente)
        await tache.value

        #expect(b.navigateur.ouvertures == 1)
        #expect(b.navigateur.parametre("client_id") == "client-fictif")
        #expect(PointDeJetonFictif.echanges == avant + 1, "le code s'échange une fois")
        #expect(b.stockes.acces == ["acces-fictif-neuf"])
        #expect(b.etat == .repos)
        #expect(b.entree?.jetonsPoses == ["compte"])
        #expect(b.entree?.etatExemplaire == .pret)
        #expect(try b.champ().connexion?.etat == .connectee)
        try await b.attendre { !b.lectures.de(b.salon.cle).isEmpty }
        #expect(!b.lectures.de(b.salon.cle).isEmpty, "connecté, l'exemplaire se relit sans attendre la boucle")

        await b.modele.deconnecter(plugin: "compteur", id: b.salon.id, nom: "compte")
        #expect(b.stockes.cles.isEmpty, "les jetons quittent le rangement")
        #expect(b.entree?.jetonsPoses == [])
        #expect(b.entree?.etatExemplaire == .aRegler(["Compte fictif"]))
        #expect(try b.champ().connexion?.etat == .aFaire)
    }

    @Test func unRefusDeLaPersonneSeDitEnAmbre() async throws {
        let b = try await BancConnexion.creer(NavigateurFictif(.refuse))
        defer { b.nettoyer() }
        await b.modele.connecter(plugin: "compteur", id: b.salon.id, nom: "compte")?.value
        #expect(b.etat == .echec(.refusParLaPersonne))
        let c = try b.champ()
        #expect(c.phrase == EchecOAuth.refusParLaPersonne.phrase && c.ambre)
        #expect(b.stockes.cles.isEmpty)
        #expect(b.entree?.etatExemplaire == .aRegler(["Compte fictif"]))
    }

    @Test func unNavigateurQuiNeSOuvrePasLeDit() async throws {
        let b = try await BancConnexion.creer(NavigateurFictif(.neSOuvrePas))
        defer { b.nettoyer() }
        await b.modele.connecter(plugin: "compteur", id: b.salon.id, nom: "compte")?.value
        #expect(b.etat == .echec(.navigateur))
        #expect(try b.champ().phrase == EchecOAuth.navigateur.phrase)
    }

    /// La garde est dans le MODÈLE : plugin non approuvé, secret inconnu ou collé, exemplaire absent → rien ne s'ouvre.
    @Test func rienNeSOuvreHorsDeLaGarde() async throws {
        let b = try await BancConnexion.creer(objet: objetManifeste(avecCle: true), approuver: false, exemplaire: false)
        defer { b.nettoyer() }
        #expect(b.modele.connecter(plugin: "compteur", id: "principal", nom: "compte") == nil, "non approuvé")
        let vue = try #require(b.modele.entrees.first { $0.pluginId == "compteur" }?.empreinte)
        #expect(await b.modele.approuver("compteur", vue: vue, alerteEchec: false))
        #expect(b.modele.connecter(plugin: "compteur", id: "principal", nom: "cle") == nil, "un jeton collé ne se connecte pas")
        #expect(b.modele.connecter(plugin: "compteur", id: "principal", nom: "autre") == nil, "un secret inconnu")
        #expect(b.modele.connecter(plugin: "compteur", id: "cave", nom: "compte") == nil, "un exemplaire qui n'existe pas")
        #expect(b.modele.connecter(plugin: "absent", id: "principal", nom: "compte") == nil)
        #expect(b.navigateur.ouvertures == 0)
        // Contrôle positif : approuvé, le même exemplaire se connecte.
        let t = try #require(b.modele.connecter(plugin: "compteur", id: "principal", nom: "compte"))
        await t.value
        #expect(b.navigateur.ouvertures == 1)
        // Au niveau de l'état des autorisations aussi, un secret sans `oauth2` ne lance rien.
        let m = try #require(b.manifeste)
        let cle = try #require(m.secrets.first { $0.nom == "cle" })
        #expect(b.modele.connexionsExemplaires.connecter(ExemplairePlugin(plugin: "compteur", id: "principal"), secret: cle) == nil)
    }

    @Test func annulerRendLaMainTout() async throws {
        let b = try await BancConnexion.creer(NavigateurFictif(.neSOuvrePas, delai: .seconds(2)))
        defer { b.nettoyer() }
        let tache = try #require(b.modele.connecter(plugin: "compteur", id: b.salon.id, nom: "compte"))
        try await b.attendre { b.navigateur.ouvertures == 1 }
        let debut = ContinuousClock.now
        b.modele.annulerConnexion(plugin: "compteur", id: b.salon.id, nom: "compte")
        #expect(b.etat == .repos)
        await tache.value
        #expect(b.etat == .repos, "le verdict de la demande annulée n'écrit rien")
        #expect(ContinuousClock.now - debut < .seconds(1), "l'annulation coupe l'attente")
    }

    /// Une seconde demande reprend la main ; le verdict de la première (annulée par le moteur) ne la lui reprend pas.
    @Test func leVerdictTardifDUneDemandeRemplaceeNEcraseRien() async throws {
        let b = try await BancConnexion.creer(NavigateurFictif(.neSOuvrePas, delai: .milliseconds(400)))
        defer { b.nettoyer() }
        let premiere = try #require(b.modele.connecter(plugin: "compteur", id: b.salon.id, nom: "compte"))
        let seconde = try #require(b.modele.connecter(plugin: "compteur", id: b.salon.id, nom: "compte"))
        await premiere.value
        #expect(b.etat == .attente, "la première a fini, la seconde attend encore")
        await seconde.value
        #expect(b.etat == .echec(.navigateur))
    }

    /// Retirer l'exemplaire pendant que le navigateur est ouvert : son état disparaît, et le verdict tardif n'en refait pas.
    @Test func retirerLExemplaireOublieSonAutorisation() async throws {
        let b = try await BancConnexion.creer(NavigateurFictif(.neSOuvrePas, delai: .milliseconds(400)))
        defer { b.nettoyer() }
        let tache = try #require(b.modele.connecter(plugin: "compteur", id: b.salon.id, nom: "compte"))
        #expect(b.modele.retirerExemplaire(plugin: "compteur", id: b.salon.id))
        #expect(b.modele.connexionsExemplaires.etats(de: b.salon).isEmpty)
        await tache.value
        #expect(b.modele.connexionsExemplaires.etats(de: b.salon).isEmpty, "un exemplaire retiré ne garde aucun état")
    }

    /// Réglages › Connexions : la connexion d'un plugin dit chez qui, et parle comme celles de l'application.
    /// Le plugin tel quel (exemplaire « principal », sans nom) : un jeton à coller exigé refuserait l'enregistrement d'un
    /// exemplaire nommé, et le poser écrirait au VRAI trousseau.
    @Test func reglagesConnexionsNommeLaConnexion() async throws {
        let b = try await BancConnexion.creer(objet: objetManifeste(avecCle: true), exemplaire: false)
        defer { b.nettoyer() }
        let groupe = b.modele.entrees.filter { $0.pluginId == "compteur" }
        func plan(_ g: [EntreePlugin]) -> PlanBibliotheque {
            PlanBibliotheque.calculer(natifs: [], plugins: [g], ajoutees: nil, poses: { _ in false }, retires: [])
        }
        let p = plan(groupe)
        let compte = try #require(p.jetons.first { $0.id == "jeton:\(b.salon.cle):compte" })
        #expect(compte.sous == "api.exemple.fr · utilisée par Compteur · connexion chez compte.exemple.fr")
        #expect(compte.probleme == "Pas connecté : utilisée par Compteur")
        #expect(compte.pluginId == "compteur")
        let cle = try #require(p.jetons.first { $0.id == "jeton:\(b.salon.cle):cle" })
        #expect(cle.probleme == "Pas de jeton posé : utilisée par Compteur")
        #expect(!cle.sous.contains("connexion chez"))
        // Connecté, la ligne n'est plus un problème (même règle que les jetons collés : ce que le trousseau détient) et dit
        // chez qui.
        await b.modele.connecter(plugin: "compteur", id: b.salon.id, nom: "compte")?.value
        let apres = try #require(plan(b.modele.entrees.filter { $0.pluginId == "compteur" }).jetons
            .first { $0.id == "jeton:\(b.salon.cle):compte" })
        #expect(apres.pose && apres.probleme == nil)
    }
}
