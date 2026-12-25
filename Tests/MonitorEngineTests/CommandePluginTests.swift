// CommandePluginTests.swift
//
// Les COMMANDES déclarées d'un plugin (V1 §1.3) : une requête POST ou PUT écrite d'avance dans le manifeste, envoyée par
// le Dashboard au toucher de la personne. Les refus de FORME (identifiant, méthode, adresse, corps, en-têtes) sont lus par
// les vecteurs d'or `manifestes-v2.json` et `filtre-actions.json`, les mêmes que ceux du SDK Rust : ils sont dans
// `ContratPluginTests` et `FiltreActionsPluginTests`. Ce fichier prouve le reste, avec des valeurs FICTIVES, un trousseau
// de TEST et un serveur de boucle locale :
//  - la requête formée est exactement celle du manifeste, remplie par les réglages de l'exemplaire (valeur encodée dans
//    l'adresse, typée dans le corps), jamais par autre chose ;
//  - le jeton part dans son en-tête vers son site, et nulle part ailleurs ; sans jeton ou vers un autre site, RIEN ne part ;
//  - une redirection n'est pas suivie, aucun cookie ne revient, le délai est tenu, le code est le seul verdict ;
//  - aucune phrase, aucune description ne contient la valeur du jeton.
//
// ⚠ Le trousseau : un SERVICE de test par essai (`fr.exemple.dashboard.test.…`), jamais celui de production ; chaque
// entrée créée est effacée dans un `defer`.

import Foundation
import Testing
@testable import MonitorEngine

/// La valeur fictive qu'aucune sortie ne doit contenir.
private let JETON = "jeton-fictif-commande-0123456789"

private func trousseauDeTest() -> JetonsPlugin {
    JetonsPlugin(racine: "fr.exemple.dashboard.test.commande-\(UUID().uuidString).")
}

// Des propriétés calculées : un dictionnaire `[String: Any]` global n'est pas `Sendable` (Swift 6).
private var reglageNiveau: [String: Any] { ["cle": "niveau", "type": "nombre", "libelle": "Niveau"] }
private var reglageActif: [String: Any] { ["cle": "actif", "type": "booleen", "libelle": "Actif"] }
private var reglageLong: [String: Any] { ["cle": "long", "type": "texte", "libelle": "Texte long"] }

/// Un manifeste dont la lecture et la commande visent l'adresse que la personne choisit (`serveur`).
private func manifeste(commande: [String: Any], hotesJeton: Any = "adresse:serveur",
                       reglagesEnPlus: [[String: Any]] = []) throws -> ManifestePlugin {
    try manifesteV2(reglages: [reglageAdresse, reglageEntite] + reglagesEnPlus,
                    transport: ["type": "http", "url": "http://{reglage.serveur}/lecture"],
                    secrets: [["nom": "jeton", "libelle": "Jeton maison", "hotes": hotesJeton]],
                    commandes: [commande])
}

private func commande(id: String = "basculer", methode: String = "POST", url: String = "http://{reglage.serveur}/api/services/light/toggle",
                      corps: Any? = nil, entetes: [String: String]? = ["Authorization": "Bearer {secret.jeton}"]) -> [String: Any] {
    var c: [String: Any] = ["id": id, "libelle": "Basculer", "methode": methode, "url": url]
    if let corps { c["corps"] = corps }
    if let entetes { c["entetes"] = entetes }
    return c
}

private func exemplaire(id: String = "salon", port: UInt16, entite: String = "light.salon",
                        plus: [String: ValeurReglage] = [:]) -> ExemplairePlugin {
    ExemplairePlugin(plugin: "maison", id: id, nom: id,
                     valeurs: ["serveur": .texte("127.0.0.1:\(port)"), "entite": .texte(entite)].merging(plus) { $1 })
}

private func envoyer(_ c: CommandePlugin, _ m: ManifestePlugin, _ e: ExemplairePlugin, _ j: JetonsPlugin,
                      echeance: TimeInterval = ExecutionCommandePlugin.echeance) async -> Result<Void, EchecCommande> {
    switch ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: e, jetons: j) {
    case .failure(let f): return .failure(f)
    case .success(let r): return await ExecutionCommandePlugin.executer(r, echeance: echeance)
    }
}

private func json(_ octets: Data) -> NSDictionary? { (try? JSONSerialization.jsonObject(with: octets)) as? NSDictionary }

// MARK: - Préparer la requête (sans réseau)

@Suite("Commandes : la requête formée")
struct PreparerCommandePluginTests {

    @Test("l'adresse est remplie et ENCODÉE, le corps prend le TYPE du réglage, rien d'autre n'y entre")
    func adresseEtCorps() throws {
        let corps: [String: Any] = ["entity_id": "{reglage.entite}", "brightness": "{reglage.niveau}", "on": "{reglage.actif}",
                                    "note": "salon : {reglage.entite}", "fixe": 3, "liste": ["a", "{reglage.entite}"]]
        let m = try manifeste(commande: commande(url: "http://{reglage.serveur}/api/{reglage.entite}?q={reglage.entite}", corps: corps),
                              reglagesEnPlus: [reglageNiveau, reglageActif])
        let e = exemplaire(port: 8123, entite: "light.salon & co", plus: ["niveau": .nombre(128), "actif": .booleen(true)])
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton") }
        #expect(j.poser(JETON, nom: "jeton", de: e, manifeste: m))

        let c = try #require(m.commandes.first)
        guard case .success(let r) = ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: e, jetons: j) else {
            Issue.record("la requête n'a pas pu se former"); return
        }
        #expect(r.methode == .post)
        // Le chemin ET la requête portent la valeur encodée : l'espace et l'esperluette n'y sont jamais nus.
        #expect(r.url.absoluteString == "http://127.0.0.1:8123/api/light.salon%20%26%20co?q=light.salon%20%26%20co", "\(r.url)")
        let corpsRempli = try #require(r.corps)
        let attendu: NSDictionary = ["entity_id": "light.salon & co", "brightness": 128, "on": true,
                                     "note": "salon : light.salon & co", "fixe": 3, "liste": ["a", "light.salon & co"]]
        #expect(json(corpsRempli) == attendu, "\(String(decoding: corpsRempli, as: UTF8.self))")
        #expect(r.entetes["Content-Type"] == "application/json")
        #expect(r.entetes["Authorization"] == "Bearer \(JETON)")
        // La description ne cite que la forme de la requête : ni le jeton ni le corps.
        #expect(!r.description.contains(JETON) && !r.debugDescription.contains(JETON) && !r.description.contains("brightness"),
                "\(r.description)")
    }

    @Test("sans corps : pas de corps, pas de Content-Type")
    func sansCorps() throws {
        let m = try manifeste(commande: commande(entetes: nil))
        let e = exemplaire(port: 8123)
        let c = try #require(m.commandes.first)
        guard case .success(let r) = ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: e, jetons: trousseauDeTest()) else {
            Issue.record("la requête n'a pas pu se former"); return
        }
        #expect(r.corps == nil)
        #expect(r.entetes["Content-Type"] == nil)
        #expect(r.entetes.isEmpty, "aucun en-tête déclaré : aucun jeton ne devait être lu")
    }

    @Test("PUT est une méthode comme POST")
    func put() throws {
        let m = try manifeste(commande: commande(methode: "PUT", entetes: nil))
        let c = try #require(m.commandes.first)
        #expect(c.methode == .put)
        guard case .success(let r) = ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: exemplaire(port: 1), jetons: trousseauDeTest()) else {
            Issue.record("la requête n'a pas pu se former"); return
        }
        #expect(r.methode == .put)
    }

    @Test("un réglage que l'adresse cite et qui manque : rien ne part, la phrase nomme le réglage")
    func reglageManquant() throws {
        let m = try manifeste(commande: commande(entetes: nil))
        let sansServeur = ExemplairePlugin(plugin: "maison", id: "salon", valeurs: ["entite": .texte("x")])
        let c = try #require(m.commandes.first)
        guard case .failure(let f) = ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: sansServeur, jetons: trousseauDeTest()) else {
            Issue.record("la requête s'est formée sans adresse"); return
        }
        #expect(f.phrase.contains("Serveur"), "\(f.phrase)")
    }

    @Test("un réglage cité par le corps et sans valeur : rien ne part, la phrase nomme le réglage")
    func reglageDuCorpsManquant() throws {
        let m = try manifeste(commande: commande(corps: ["niveau": "{reglage.niveau}"], entetes: nil), reglagesEnPlus: [reglageNiveau])
        let c = try #require(m.commandes.first)
        guard case .failure(let f) = ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: exemplaire(port: 1), jetons: trousseauDeTest()) else {
            Issue.record("la requête s'est formée sans le niveau"); return
        }
        #expect(f == .reglageManquant("Niveau"), "\(f)")
    }

    @Test("une adresse gardée devenue illisible (fichier édité à la main) ne forme rien")
    func adresseCorrompue() throws {
        let m = try manifeste(commande: commande(entetes: nil))
        let c = try #require(m.commandes.first)
        for mauvaise in ["pirate.fr@127.0.0.1", "127.0.0.1:99999", "", "ftp://127.0.0.1", "http://127.0.0.1/x", "http://http://127.0.0.1", "a b"] {
            let e = ExemplairePlugin(plugin: "maison", id: "salon", valeurs: ["serveur": .texte(mauvaise)])
            if case .success(let r) = ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: e, jetons: trousseauDeTest()) {
                Issue.record("« \(mauvaise) » a formé \(r)")
            }
        }
    }

    @Test("un corps rempli de plus de 16 Ko n'est pas envoyé")
    func corpsTropGros() throws {
        // Vingt gabarits de 200 caractères par chaîne, cinq chaînes : 20 Ko une fois remplies, alors que le manifeste, lui,
        // tient en peu d'octets (la borne du manifeste ne protège pas de ce que le remplissage multiplie).
        let gabarit = String(repeating: "{reglage.long}", count: 18)
        let corps: [String: Any] = ["a": gabarit, "b": gabarit, "c": gabarit, "d": gabarit, "e": gabarit, "f": gabarit]
        let m = try manifeste(commande: commande(corps: corps, entetes: nil), reglagesEnPlus: [reglageLong])
        let e = exemplaire(port: 8123, plus: ["long": .texte(String(repeating: "x", count: 190))])
        let c = try #require(m.commandes.first)
        guard case .failure(let f) = ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: e, jetons: trousseauDeTest()) else {
            Issue.record("un corps de plus de 16 Ko est parti"); return
        }
        #expect(f == .corpsTropGros, "\(f)")
    }

    @Test("la commande ne joint que SON site ou l'adresse choisie : pas le site de la lecture")
    func sitesPermis() throws {
        // La lecture vise un site écrit en clair ; la commande en nomme un autre, en clair aussi. Le site de la lecture
        // n'est pas permis à la commande, le sien l'est.
        let m = try manifesteV2(reglages: [], transport: ["type": "http", "url": "https://lecture.exemple.fr/etat"],
                                commandes: [commande(url: "https://commande.exemple.fr/api/go", entetes: nil)])
        let c = try #require(m.commandes.first)
        let e = ExemplairePlugin(plugin: "maison")
        let permis = e.hotesAutorises(manifeste: m, commande: c)
        #expect(permis.map(\.hote) == ["commande.exemple.fr"], "\(permis)")
        #expect(e.hotesAutorises(manifeste: m).map(\.hote) == ["lecture.exemple.fr"])
        if case .failure(let f) = e.adresseDeCommande(manifeste: m, commande: c) { Issue.record("sa propre adresse est refusée : \(f)") }
    }
}

// MARK: - L'envoi (serveur de boucle locale)

@Suite("Commandes : l'envoi", .serialized)
struct EnvoiCommandePluginTests {

    private func poser(_ j: JetonsPlugin, _ m: ManifestePlugin, port: UInt16, exemplaire id: String = "salon", valeur: String = JETON) {
        #expect(j.poser(valeur, nom: "jeton", de: exemplaire(id: id, port: port), manifeste: m), "le trousseau de test a refusé l'écriture")
    }

    @Test("UNE requête part : méthode, chemin, corps JSON et jeton exactement ceux du manifeste rempli")
    func laRequeteEstCelleDuManifeste() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try manifeste(commande: commande(corps: ["entity_id": "{reglage.entite}"]))
        let e = exemplaire(port: serveur.port)
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton") }
        poser(j, m, port: serveur.port)

        let r = await envoyer(try #require(m.commandes.first), m, e, j)
        guard case .success = r else { Issue.record("attendu un succès, obtenu \(r)"); return }
        #expect(serveur.requetes == 1, "une commande part UNE fois, jamais deux")
        let recue = try #require(serveur.requetesRecues.first)
        #expect(recue.methode == "POST")
        #expect(recue.chemin == "/api/services/light/toggle")
        #expect(json(recue.corps) == ["entity_id": "light.salon"] as NSDictionary)
        #expect(recue.entetes["authorization"] == "Bearer \(JETON)")
        #expect(recue.entetes["content-type"] == "application/json")
        #expect(recue.entetes["user-agent"] == "AtelierDashboard-plugin/1")
    }

    @Test("PUT part comme PUT")
    func put() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try manifeste(commande: commande(methode: "PUT", corps: ["etat": "marche"]))
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton") }
        poser(j, m, port: serveur.port)
        guard case .success = await envoyer(try #require(m.commandes.first), m, exemplaire(port: serveur.port), j) else {
            Issue.record("attendu un succès"); return
        }
        #expect(serveur.requetesRecues.first?.methode == "PUT")
    }

    @Test("2xx : succès ; le serveur répond 201 ou 204, c'est pareil")
    func succes() async throws {
        for statut in [200, 201, 204] {
            let serveur = try await ServeurLoopback.demarrer(.init(statut: statut)); defer { serveur.arreter() }
            let m = try manifeste(commande: commande(entetes: nil))
            let r = await envoyer(try #require(m.commandes.first), m, exemplaire(port: serveur.port), trousseauDeTest())
            guard case .success = r else { Issue.record("HTTP \(statut) : attendu un succès, obtenu \(r)"); continue }
        }
    }

    @Test("le code est le seul verdict : 401, 403, 404, 500 sont des échecs dits en phrase, sans le corps de la réponse")
    func echecs() async throws {
        for statut in [401, 403, 404, 500] {
            let serveur = try await ServeurLoopback.demarrer(.init(statut: statut, corps: Data("TEXTE-DU-SERVEUR-A-NE-PAS-REPETER".utf8)))
            defer { serveur.arreter() }
            let m = try manifeste(commande: commande(entetes: nil))
            let r = await envoyer(try #require(m.commandes.first), m, exemplaire(port: serveur.port), trousseauDeTest())
            guard case .failure(let f) = r else { Issue.record("HTTP \(statut) : attendu un échec"); continue }
            #expect(f == .statut(statut), "\(f)")
            #expect(f.phrase.contains("\(statut)"), "\(f.phrase)")
            #expect(!f.phrase.contains("TEXTE-DU-SERVEUR"), "le corps de la réponse a fuité dans la phrase")
            #expect(serveur.requetes == 1, "HTTP \(statut) : la commande ne se rejoue pas")
        }
    }

    @Test("une redirection n'est PAS suivie : le corps et le jeton ne vont pas ailleurs")
    func redirection() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(statut: 307, location: "/ailleurs")); defer { serveur.arreter() }
        let m = try manifeste(commande: commande(corps: ["a": "b"]))
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton") }
        poser(j, m, port: serveur.port)
        let r = await envoyer(try #require(m.commandes.first), m, exemplaire(port: serveur.port), j)
        guard case .failure(let f) = r else { Issue.record("attendu un échec, obtenu \(r)"); return }
        #expect(f == .statut(307), "\(f)")
        #expect(f.phrase.contains("redirection"), "\(f.phrase)")
        #expect(serveur.requetes == 1, "la redirection a été suivie : \(serveur.requetesRecues.map(\.chemin))")
        #expect(!serveur.requetesRecues.contains { $0.chemin == "/ailleurs" })
    }

    @Test("aucun cookie ne revient d'une commande à l'autre")
    func pasDeCookie() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(cookie: "session=abc123")); defer { serveur.arreter() }
        let m = try manifeste(commande: commande(entetes: nil))
        let e = exemplaire(port: serveur.port)
        for _ in 0..<3 { _ = await envoyer(try #require(m.commandes.first), m, e, trousseauDeTest()) }
        #expect(serveur.requetes == 3)
        #expect(serveur.cookiesRecus.allSatisfy { $0 == nil }, "un cookie est revenu : \(serveur.cookiesRecus)")
    }

    @Test("le délai total est tenu : un serveur qui se tait donne une phrase, pas une attente")
    func delai() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(delaiReponse: 5)); defer { serveur.arreter() }
        let m = try manifeste(commande: commande(entetes: nil))
        let debut = Date()
        let r = await envoyer(try #require(m.commandes.first), m, exemplaire(port: serveur.port), trousseauDeTest(), echeance: 0.4)
        guard case .failure(let f) = r else { Issue.record("attendu un échec, obtenu \(r)"); return }
        #expect(f == .delaiDepasse, "\(f)")
        #expect(Date().timeIntervalSince(debut) < 3, "l'échéance de 0,4 s n'a pas été tenue")
        #expect(f.phrase.contains("on ne sait pas si la commande a été prise en compte"), "\(f.phrase)")
    }

    @Test("un corps de réponse énorme ne change pas le verdict : le code seul compte")
    func corpsEnorme() async throws {
        let enorme = try await ServeurLoopback.demarrer(.init(corps: Data(repeating: 0x78, count: 600 * 1024))); defer { enorme.arreter() }
        let m = try manifeste(commande: commande(entetes: nil))
        guard case .success = await envoyer(try #require(m.commandes.first), m, exemplaire(port: enorme.port), trousseauDeTest()) else {
            Issue.record("attendu un succès avec un corps de 600 Ko"); return
        }
    }

    @Test("un corps qui goutte pendant 20 s est borné par l'échéance : on ne sait pas, et la phrase le dit")
    func corpsQuiGoutte() async throws {
        // Mesuré le 16/11 : `URLSession.bytes(for:)` n'est pas rendu à l'en-tête, il attend la fin d'un corps lent. Ce test
        // ne prouve donc pas « le 200 passe » : il prouve que l'échéance TOTALE tient, quoi que le serveur fasse du corps.
        let lent = try await ServeurLoopback.demarrer(.init(goutteAGoutte: true)); defer { lent.arreter() }
        let m = try manifeste(commande: commande(entetes: nil))
        let debut = Date()
        let r = await envoyer(try #require(m.commandes.first), m, exemplaire(port: lent.port), trousseauDeTest(), echeance: 1)
        #expect(Date().timeIntervalSince(debut) < 4, "l'échéance totale n'a pas été tenue")
        if case .failure(let f) = r { #expect(f == .delaiDepasse, "\(f)") }
    }

    @Test("un en-tête que le contrat refuse (Cookie) ne part pas, même glissé dans la requête formée")
    func enteteInterditEcarte() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let r = RequeteCommande(methode: .post, url: URL(string: "http://127.0.0.1:\(serveur.port)/x")!, corps: nil,
                                entetes: ["Cookie": "session=volee", "X-Maison": "ok", "Host": "pirate.example.org"])
        guard case .success = await ExecutionCommandePlugin.executer(r) else { Issue.record("attendu un succès"); return }
        let recue = try #require(serveur.requetesRecues.first)
        #expect(recue.entetes["cookie"] == nil, "le Cookie du plugin est parti")
        #expect(recue.entetes["x-maison"] == "ok")
        #expect(recue.entetes["host"] != "pirate.example.org")
    }

    @Test("un serveur qui ne répond pas du tout : phrase « n'a pas pu être joint »")
    func serveurAbsent() async throws {
        let serveur = try await ServeurLoopback.demarrer()
        let port = serveur.port
        serveur.arreter()
        try await Task.sleep(for: .milliseconds(200))
        let m = try manifeste(commande: commande(entetes: nil))
        let r = await envoyer(try #require(m.commandes.first), m, exemplaire(port: port), trousseauDeTest(), echeance: 3)
        guard case .failure(let f) = r else { Issue.record("attendu un échec, obtenu \(r)"); return }
        #expect(f.phrase.contains("n'a pas pu être joint") || f == .delaiDepasse, "\(f.phrase)")
    }

    // MARK: Le jeton

    @Test("sans jeton posé : rien ne part, la phrase le dit")
    func jetonNonPose() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try manifeste(commande: commande())
        let r = await envoyer(try #require(m.commandes.first), m, exemplaire(port: serveur.port), trousseauDeTest())
        guard case .failure(let f) = r else { Issue.record("attendu un échec, obtenu \(r)"); return }
        #expect(f == .jeton(.jetonAPoser("Jeton maison")), "\(f)")
        #expect(f.phrase == "Le jeton « Jeton maison » n'est pas posé : rien n'est envoyé.", "\(f.phrase)")
        #expect(serveur.connexions == 0 && serveur.requetes == 0)
    }

    @Test("vers un site qui n'est PAS celui du jeton : rien ne part, la valeur n'est citée nulle part")
    func jetonHorsSite() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        // Le jeton est réservé à `nas.local:8123` ; la commande vise l'adresse choisie, `127.0.0.1:<port>`.
        let m = try manifeste(commande: commande(), hotesJeton: ["nas.local:8123"])
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton") }
        poser(j, m, port: serveur.port)
        let r = await envoyer(try #require(m.commandes.first), m, exemplaire(port: serveur.port), j)
        guard case .failure(let f) = r else { Issue.record("attendu un échec, obtenu \(r)"); return }
        guard case .jeton(.jetonHorsSite(let libelle, let site)) = f else { Issue.record("attendu jetonHorsSite, obtenu \(f)"); return }
        #expect(libelle == "Jeton maison" && site == "127.0.0.1:\(serveur.port)")
        #expect(!f.phrase.contains(JETON))
        #expect(serveur.connexions == 0 && serveur.requetes == 0, "une requête est partie malgré le site refusé")
    }

    @Test("le même site sans port, ou le même port ailleurs, ne reçoit pas le jeton")
    func exactitudeDuSite() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        for hotes in [["127.0.0.1"], ["localhost:\(serveur.port)"], ["127.0.0.1:\(serveur.port &+ 1)"]] {
            let m = try manifeste(commande: commande(), hotesJeton: hotes)
            let j = trousseauDeTest()
            defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton") }
            poser(j, m, port: serveur.port)
            guard case .failure = await envoyer(try #require(m.commandes.first), m, exemplaire(port: serveur.port), j) else {
                Issue.record("\(hotes) : le jeton est parti"); continue
            }
        }
        #expect(serveur.requetes == 0)
    }

    @Test("un jeton illisible au trousseau (retour à la ligne) ne part pas et n'est pas cité")
    func jetonIllisible() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try manifeste(commande: commande())
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton") }
        poser(j, m, port: serveur.port, valeur: "\(JETON)\r\nX-Injecte: oui")
        let r = await envoyer(try #require(m.commandes.first), m, exemplaire(port: serveur.port), j)
        guard case .failure(let f) = r else { Issue.record("attendu un échec, obtenu \(r)"); return }
        #expect(!f.phrase.contains(JETON) && !f.phrase.contains("X-Injecte"), "\(f.phrase)")
        #expect(serveur.requetes == 0)
    }

    @Test("deux exemplaires : chacun envoie SON jeton, jamais celui de l'autre")
    func deuxExemplaires() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try manifeste(commande: commande())
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton"); j.effacer(plugin: "maison", exemplaire: "cave", nom: "jeton") }
        poser(j, m, port: serveur.port, exemplaire: "salon", valeur: "jeton-du-salon-fictif")
        poser(j, m, port: serveur.port, exemplaire: "cave", valeur: "jeton-de-la-cave-fictif")
        let c = try #require(m.commandes.first)
        _ = await envoyer(c, m, exemplaire(id: "salon", port: serveur.port), j)
        _ = await envoyer(c, m, exemplaire(id: "cave", port: serveur.port), j)
        #expect(serveur.requetesRecues.map { $0.entetes["authorization"] }
                == ["Bearer jeton-du-salon-fictif", "Bearer jeton-de-la-cave-fictif"])
    }

    @Test("un jeton posé pour un autre exemplaire n'est pas lu : la cave sans jeton n'envoie rien")
    func exemplaireSansJeton() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try manifeste(commande: commande())
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton") }
        poser(j, m, port: serveur.port, exemplaire: "salon")
        let r = await envoyer(try #require(m.commandes.first), m, exemplaire(id: "cave", port: serveur.port), j)
        guard case .failure(.jeton(.jetonAPoser)) = r else { Issue.record("attendu jetonAPoser, obtenu \(r)"); return }
        #expect(serveur.requetes == 0)
    }

    @Test("aucune phrase d'échec ne contient la valeur du jeton, quel que soit l'échec")
    func aucuneFuite() async throws {
        let echecs: [EchecCommande] = [
            .inconnue("x"), .adresse(.adresseRefusee), .adresse(.hoteNonAutorise("127.0.0.1:1")), .reglageManquant("Niveau"),
            .corpsIllisible, .corpsTropGros, .jeton(.jetonAPoser("Jeton maison")), .jeton(.jetonIllisible("Jeton maison")),
            .jeton(.jetonHorsSite("Jeton maison", "127.0.0.1:1")), .jeton(.enteteIllisible("Authorization")), .jeton(.adresseIllisible),
            .statut(200), .statut(302), .statut(401), .statut(500), .reseau("connexion refusée"), .delaiDepasse,
            .defautDeSonde(12), .annule, .dejaEnCours,
        ]
        for f in echecs {
            #expect(!f.phrase.isEmpty && !f.phrase.contains(JETON) && !f.phrase.contains("\n"), "\(f)")
        }
    }
}
