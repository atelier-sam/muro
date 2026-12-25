// PilotageElementTests.swift
//
// Les trois ajouts du contrat v2, jusqu'à ce qui PART : l'élément touché dans le corps d'une commande, la lecture déclarée,
// l'adresse avec son protocole. Les refus de forme sont dans les vecteurs d'or (`ContratPluginTests`) ; ici, un serveur de
// boucle locale dit ce qu'il a reçu, et un faux trousseau EN MÉMOIRE dit s'il a été lu (par ssh, le vrai est verrouillé).

import Foundation
import Testing
@testable import MonitorEngine

private let JETON = "jeton-fictif-element-0123456789"

/// Un trousseau en mémoire, qui note chaque LECTURE de valeur : « le jeton n'est pas parti » ne suffit pas, il ne doit même pas
/// être sorti du trousseau pour une requête condamnée.
final class TrousseauMemoire: @unchecked Sendable {
    private let verrou = NSLock()
    private var valeurs: [String: String] = [:]
    private var _lectures = 0
    var lectures: Int { verrou.withLock { _lectures } }

    var jetons: JetonsPlugin {
        JetonsPlugin(racine: "essai.", connexions: .commun, rangement: RangementJetons(
            lire: { [self] nom, service in verrou.withLock { _lectures += 1; return valeurs["\(service)|\(nom)"] } },
            poser: { [self] valeur, nom, service in verrou.withLock { valeurs["\(service)|\(nom)"] = valeur }; return true },
            effacer: { [self] nom, service in _ = verrou.withLock { valeurs.removeValue(forKey: "\(service)|\(nom)") } },
            existe: { [self] nom, service in verrou.withLock { valeurs["\(service)|\(nom)"] != nil } }),
            viderService: { [self] service in
                verrou.withLock { valeurs = valeurs.filter { !$0.key.hasPrefix(service + "|") } }
                return true
            })
    }

    /// Le jeton donné pour l'adresse de cet exemplaire.
    static func avec(_ jeton: String = JETON, pour e: ExemplairePlugin, _ m: ManifestePlugin) -> (TrousseauMemoire, JetonsPlugin) {
        let t = TrousseauMemoire(), j = t.jetons
        j.poser(jeton, nom: "jeton", de: e, manifeste: m)
        return (t, j)
    }
}

private let entete = ["Authorization": "Bearer {secret.jeton}"]

/// Un module qui lit `etats` et bascule l'élément touché, sur le serveur que la personne choisit.
private func manifeste(origine: String = "{reglage.serveur.origine}", domaines: [String] = ["light", "switch"]) throws -> ManifestePlugin {
    let o: [String: Any] = [
        "schema": 2, "id": "maison", "nom": "Maison", "version": "1.0.0", "composant": "stat", "formes": ["small"],
        "transport": ["type": "wasm", "module": "plugin.wasm", "entetes": entete] as [String: Any],
        "reglages": [reglageAdresse],
        "secrets": [["nom": "jeton", "libelle": "Jeton maison", "hotes": "adresse:serveur"]],
        "lectures": [["id": "etats", "methode": "POST", "url": "\(origine)/api/template",
                      "corps": ["template": "{{ states | list }}\n"], "entetes": entete] as [String: Any]],
        "commandes": [
            ["id": "basculer", "libelle": "Basculer", "methode": "POST", "url": "\(origine)/api/services/light/toggle",
             "domaines": domaines, "corps": ["entity_id": "{element.entite}"], "entetes": entete] as [String: Any],
            ["id": "tout_eteindre", "libelle": "Tout éteindre", "methode": "POST", "url": "\(origine)/api/services/light/turn_off",
             "corps": ["entity_id": "all"], "entetes": entete] as [String: Any],
        ],
    ]
    return try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
}

private func exemplaire(_ serveur: String, id: String = "salon") -> ExemplairePlugin {
    ExemplairePlugin(plugin: "maison", id: id, nom: id, valeurs: ["serveur": .texte(serveur)])
}

private func commande(_ m: ManifestePlugin, _ id: String = "basculer") throws -> CommandePlugin {
    try #require(m.commandes.first { $0.id == id })
}

// MARK: - L'élément touché

@Suite("Commande sur l'élément touché : ce qui part", .serialized)
struct ElementToucheTests {

    @Test("l'entité touchée est tout le texte du corps, et rien d'autre de la requête ne change")
    func part() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try manifeste(), e = exemplaire("127.0.0.1:\(serveur.port)"), (_, j) = TrousseauMemoire.avec(pour: e, m)
        let r = try ExecutionCommandePlugin.preparer(commande(m), manifeste: m, exemplaire: e,
                                                     jetons: j, entite: "light.salon").get()
        #expect(await ExecutionCommandePlugin.executer(r).estReussi)
        let recue = try #require(serveur.requetesRecues.first)
        #expect(recue.methode == "POST" && recue.chemin == "/api/services/light/toggle")
        #expect((try JSONSerialization.jsonObject(with: recue.corps)) as? [String: String] == ["entity_id": "light.salon"])
        #expect(recue.entetes["authorization"] == "Bearer \(JETON)")
    }

    @Test("domaine non déclaré, entité mal formée, en majuscules, absente : rien ne se forme et le trousseau n'est pas lu",
          arguments: ["lock.entree", "automation.nuit", "Light.salon", "LIGHT.salon", "light.Salon", "light.salon ", "light.", ".salon",
                      "light", "light.a.b", "light.salon\",\"x\":\"", "l\u{0131}ght.salon", "light.\u{0435}", "", "light.é"])
    func refus(_ entite: String) throws {
        let m = try manifeste(), e = exemplaire("nas.local:8123"), (t, j) = TrousseauMemoire.avec(pour: e, m)
        let r = ExecutionCommandePlugin.preparer(try commande(m), manifeste: m, exemplaire: e, jetons: j, entite: entite)
        #expect(r.echec == .elementRefuse, "« \(entite) » : \(r)")
        #expect(t.lectures == 0, "le trousseau a été lu pour une requête condamnée")
    }

    @Test("sans élément, une commande sur l'élément ne part pas ; une commande ordinaire ignore l'entité qu'on lui donne")
    func sansElement() throws {
        let m = try manifeste(), e = exemplaire("nas.local:8123"), (t, j) = TrousseauMemoire.avec(pour: e, m)
        #expect(ExecutionCommandePlugin.preparer(try commande(m), manifeste: m, exemplaire: e, jetons: j).echec == .elementManquant)
        #expect(t.lectures == 0)
        let r = try ExecutionCommandePlugin.preparer(commande(m, "tout_eteindre"), manifeste: m, exemplaire: e, jetons: j, entite: "lock.entree").get()
        #expect(r.corps == Data(#"{"entity_id":"all"}"#.utf8), "rien de la réponse n'entre dans une commande sans familles")
    }

    @Test("chaque échec de l'élément a sa phrase, sans l'entité ni le jeton")
    func phrases() {
        for e in [EchecCommande.elementManquant, .elementRefuse, .elementChange] {
            #expect(e.phrase.contains("Rien n'est envoyé") && !e.phrase.contains("light."))
        }
    }
}

// MARK: - Le protocole

@Suite("Jeton : le protocole que la personne a donné", .serialized)
struct ProtocoleDuJetonTests {

    /// Le verdict d'une commande dont l'adresse est écrite en dur dans ce protocole, pour ce que la personne a tapé.
    private func verdict(ecrit: String, manifeste m: ManifestePlugin) throws -> (Result<RequeteCommande, EchecCommande>, Int) {
        let e = exemplaire(ecrit), (t, j) = TrousseauMemoire.avec(pour: e, m)
        let r = ExecutionCommandePlugin.preparer(try commande(m), manifeste: m, exemplaire: e, jetons: j, entite: "light.salon")
        return (r, t.lectures)
    }

    @Test("accordé en https, jamais envoyé en http, et le trousseau n'est pas lu")
    func httpsJamaisEnClair() throws {
        let enClair = try manifeste(origine: "http://{reglage.serveur}")
        let (r, lectures) = try verdict(ecrit: "https://ha.exemple.fr", manifeste: enClair)
        #expect(r.echec == .jeton(.jetonAutreProtocole("Jeton maison", demande: "http", accorde: "https")), "\(r)")
        #expect(lectures == 0)
        // L'inverse aussi : l'égalité, pas « au moins aussi sûr ».
        #expect(try verdict(ecrit: "http://ha.exemple.fr", manifeste: manifeste(origine: "https://{reglage.serveur}")).0.echec != nil)
    }

    @Test("l'origine suit ce qui est écrit, sinon https, sauf pour la maison")
    func origine() throws {
        for (ecrit, attendu) in [("https://nas.local:8123", "https://nas.local:8123"), ("nas.local:8123", "http://nas.local:8123"),
                                 ("10.1.2.3", "http://10.1.2.3"), ("ha.exemple.fr", "https://ha.exemple.fr"),
                                 ("http://ha.exemple.fr", "http://ha.exemple.fr"), ("10.1.2.3.exemple.fr", "https://10.1.2.3.exemple.fr")] {
            let (r, _) = try verdict(ecrit: ecrit, manifeste: manifeste())
            #expect((try? r.get())?.url.absoluteString == "\(attendu)/api/services/light/toggle", "\(ecrit) : \(r)")
        }
    }

    /// Un manifeste qui lit l'origine ET écrit `http://` ailleurs : sans protocole tapé, le défaut (https) vaut pour le jeton.
    @Test("sans protocole écrit, une seconde adresse du même manifeste ne revient pas en clair")
    func defautVautAussiPourLeJeton() async throws {
        let m = try manifeste(), (t, j) = TrousseauMemoire.avec(pour: exemplaire("ha.exemple.fr"), m)
        let r = await LecteurPlugin.lectureDeBoite(url: "http://ha.exemple.fr/api", noms: ["authorization"], manifeste: m,
                                                   exemplaire: exemplaire("ha.exemple.fr"), jetons: j, echeance: 5, session: nil)
        guard case .refusee(let phrase) = r else { Issue.record("attendu : refusée, reçu \(r)"); return }
        #expect(phrase.contains("https://") && t.lectures == 0, "\(phrase)")
    }

    @Test("un manifeste d'avant, sans protocole écrit, garde son sens")
    func manifesteDAvant() throws {
        for schema in ["http", "https"] {
            let (r, _) = try verdict(ecrit: "ha.exemple.fr", manifeste: manifeste(origine: "\(schema)://{reglage.serveur}"))
            #expect((try? r.get())?.url.scheme == schema, "\(schema) : \(r)")
        }
    }

    @Test("l'écoute ne redescend pas en clair : wss dès que l'adresse est en https")
    func abonnement() throws {
        func ecoute(_ serveur: String, securise: Bool) throws -> String? {
            let o: [String: Any] = [
                "schema": 2, "id": "maison", "nom": "M", "version": "1.0.0", "composant": "stat", "formes": ["small"],
                "transport": ["type": "http", "url": "{reglage.serveur.origine}/api"], "reglages": [reglageAdresse],
                "secrets": [["nom": "jeton", "libelle": "Jeton maison", "hotes": "adresse:serveur"]],
                "abonnement": ["type": "homeassistant", "hote": "adresse:serveur", "secret": "jeton", "securise": securise, "attributs": ["brightness"]] as [String: Any],
            ]
            let m = try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o)), a = try #require(m.abonnement)
            let e = exemplaire(serveur), (_, j) = TrousseauMemoire.avec(pour: e, m)
            let c = try JetonsPlugin.connexion(a, manifeste: m, exemplaire: e).get()
            guard case .success = j.jeton(abonnement: a, site: c.site, manifeste: m, exemplaire: e) else { return "refusé" }
            return c.url.scheme
        }
        #expect(try ecoute("https://ha.exemple.fr", securise: false) == "wss")
        #expect(try ecoute("ha.exemple.fr", securise: false) == "wss", "le défaut d'un site public est https")
        #expect(try ecoute("nas.local:8123", securise: false) == "ws")
        #expect(try ecoute("nas.local:8123", securise: true) == "refusé", "accordé en http, demandé en wss")
    }
}

// MARK: - La lecture déclarée

@Suite("Lecture déclarée : ce qui part, et ce que le module ne choisit pas", .serialized)
struct LectureDeclareeTests {

    private func lire(_ url: String, noms: [String] = [], port: UInt16, manifeste m: ManifestePlugin, jetons: JetonsPlugin,
                      collecte: CollecteSecrets? = nil) async -> ResultatHttpBoite {
        await LecteurPlugin.lectureDeBoite(url: url, noms: noms, manifeste: m, exemplaire: exemplaire("127.0.0.1:\(port)"),
                                           jetons: jetons, echeance: 5, session: nil, collecte: collecte)
    }

    @Test("le POST du manifeste part, corps à l'octet près, et l'écho du jeton revient masqué")
    func part() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(echoDeLEntete: "authorization")); defer { serveur.arreter() }
        let m = try manifeste(), (_, j) = TrousseauMemoire.avec(pour: exemplaire("127.0.0.1:\(serveur.port)"), m)
        let r = await lire("lecture:etats", port: serveur.port, manifeste: m, jetons: j, collecte: CollecteSecrets())
        guard case .reponse(200, _, let corps) = r else { Issue.record("attendu : 200, reçu \(r)"); return }
        let recue = try #require(serveur.requetesRecues.first)
        #expect(recue.methode == "POST" && recue.chemin == "/api/template")
        #expect(recue.corps == Data(#"{"template":"{{ states | list }}\u000a"}"#.utf8), "\(String(decoding: recue.corps, as: UTF8.self))")
        #expect(recue.corps == m.lectures.first?.corpsEnvoye.map { Data($0.utf8) }, "ce qui part est ce que l'écran a montré")
        #expect(recue.entetes["content-type"] == "application/json" && recue.entetes["authorization"] == "Bearer \(JETON)")
        #expect(!String(decoding: corps, as: UTF8.self).contains(JETON), "le module a reçu le jeton")
    }

    @Test("identifiant inconnu, en-tête nommé, autre écriture : refusés sans réseau ni trousseau")
    func refus() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try manifeste(), (t, j) = TrousseauMemoire.avec(pour: exemplaire("127.0.0.1:\(serveur.port)"), m)
        for (url, noms) in [("lecture:autre", []), ("lecture:", []), ("lecture:etats/x", []), ("LECTURE:etats", []),
                            ("lecture:etats\u{0301}", []), ("lecture:etats", ["authorization"])] as [(String, [String])] {
            let r = await lire(url, noms: noms, port: serveur.port, manifeste: m, jetons: j)
            guard case .refusee = r else { Issue.record("« \(url) » \(noms) : \(r)"); continue }
        }
        #expect(serveur.connexions == 0 && t.lectures == 0)
    }

    @Test("une redirection n'est pas suivie : ni le corps ni le jeton ne vont ailleurs")
    func redirection() async throws {
        let ailleurs = try await ServeurLoopback.demarrer(); defer { ailleurs.arreter() }
        let serveur = try await ServeurLoopback.demarrer(.init(statut: 307, location: ailleurs.url)); defer { serveur.arreter() }
        let m = try manifeste(), (_, j) = TrousseauMemoire.avec(pour: exemplaire("127.0.0.1:\(serveur.port)"), m)
        let r = await lire("lecture:etats", port: serveur.port, manifeste: m, jetons: j)
        guard case .redirection(307) = r else { Issue.record("attendu : redirection, reçu \(r)"); return }
        #expect(ailleurs.connexions == 0)
    }
}

// MARK: - L'accord

@Suite("Lectures et familles : l'accord de la personne")
struct AccordDesLecturesTests {

    @Test("une app qui ignorait les lectures a pu approuver sans les montrer : l'accord est à refaire, les autres tiennent")
    func accordDAvant() {
        let e = EmpreintePlugin(manifeste: "m", fichiers: [:])
        func accord(_ format: Int) -> EnregistrementPlugin { EnregistrementPlugin(decision: .approuve, empreinte: e, leEpoch: 0, formatCapacites: format) }
        #expect(EvaluationApprobation.evaluer(accord(2), courante: e, lecturesDeclarees: true) == .suspendu([.lecturesJamaisMontrees]))
        #expect(EvaluationApprobation.evaluer(accord(CapacitesPlugin.formatCourant), courante: e, lecturesDeclarees: true) == .approuve)
        for format in 1...2 {
            #expect(EvaluationApprobation.evaluer(accord(format), courante: e) == .approuve, "un plugin approuvé aujourd'hui n'est pas suspendu")
        }
    }

    @Test("un domaine, un corps ou une adresse de plus est une capacité en hausse")
    func capacites() throws {
        let avant = CapacitesPlugin(manifeste: try manifeste())
        #expect(CapacitesPlugin(manifeste: try manifeste(domaines: ["light", "switch", "lock"])).evolution(depuis: avant)
                == .enHausse(ajouts: ["pilote:basculer:lock"]))
        for e in avant.elements { #expect(CapacitesPlugin.phrase(e) != e, "« \(e) » n'a pas de phrase") }
    }
}

private extension Result where Failure == EchecCommande {
    var echec: EchecCommande? { if case .failure(let e) = self { e } else { nil } }
    var estReussi: Bool { echec == nil }
}
