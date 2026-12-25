// JetonsPluginTests.swift
//
// Les JETONS d'un plugin (V1 §1.2) : la valeur vit au trousseau, le manifeste ne fait que la nommer, et elle ne part
// QUE vers les sites de son jeton. Ce fichier prouve, avec des valeurs FICTIVES et un trousseau de TEST :
//  - la valeur n'est dans aucune sortie (entrée d'un exec, environnement, phrase d'échec, exemplaires.json, manifeste) ;
//  - elle arrive dans l'en-tête quand le site est le sien, et dans AUCUNE requête sinon ni après une redirection ;
//  - l'ajout d'un jeton à un plugin déjà approuvé le suspend (nouvelle approbation) ;
//  - la saisie refuse ce qui ne peut pas être un jeton, sans jamais citer ce qui a été collé.
//
// ⚠ Le trousseau : un SERVICE de test par essai (`fr.exemple.dashboard.test.…`, jamais le préfixe de production),
// chaque entrée créée est effacée dans un `defer`.

import Foundation
import Testing
@testable import MonitorEngine

/// La valeur fictive qu'aucune sortie ne doit contenir.
private let JETON = "jeton-fictif-0123456789abcdef"

private func reponse() -> String {
    #"{"schema":1,"generated_at_epoch":\#(Int(Date().timeIntervalSince1970)),"status":"ok","donnees":{"valeur":"42"}}"#
}

/// Un trousseau d'essai : service propre à l'essai, et jamais celui de production.
private func trousseauDeTest() -> JetonsPlugin {
    JetonsPlugin(racine: "fr.exemple.dashboard.test.plugin-\(UUID().uuidString).")
}

// Une propriété calculée : un dictionnaire `[String: Any]` global n'est pas `Sendable` (Swift 6).
private var declaration: [String: Any] { ["nom": "jeton", "libelle": "Jeton maison", "hotes": ["nas.local:8123"]] }

private func secretsPour(hotes: Any) -> [[String: Any]] { [["nom": "jeton", "libelle": "Jeton maison", "hotes": hotes]] }

@Suite("Jetons : où ils vivent et ce qu'ils valent")
struct TrousseauJetonsPluginTests {

    @Test("un service par plugin ET par exemplaire, dans l'espace de production")
    func service() {
        // P4 : sous l'identifiant du PRODUIT (ici aucun produit lié ; l'atelier : `IdentiteDuProduitTests`).
        let racine = IdentiteProduit.courante.identifiantPaquet + ".plugin."
        #expect(JetonsPlugin.production.service(plugin: "maison", exemplaire: "salon") == racine + "maison.salon")
        #expect(JetonsPlugin.production.service(plugin: "maison", exemplaire: "principal") == racine + "maison.principal")
        // Deux exemplaires ne partagent jamais un service : l'un n'atteint pas le jeton de l'autre.
        #expect(JetonsPlugin.production.service(plugin: "maison", exemplaire: "salon")
                != JetonsPlugin.production.service(plugin: "maison", exemplaire: "cave"))
    }

    @Test("poser, détecter sans lire la valeur, effacer ; un exemplaire n'atteint pas le jeton d'un autre")
    func poserEffacer() throws {
        let j = trousseauDeTest()
        let m = try manifesteV2(reglages: [], transport: ["type": "http", "url": "https://nas.local:8123/api",
                                                          "entetes": ["Authorization": "Bearer {secret.jeton}"]],
                                secrets: [declaration])
        let salon = ExemplairePlugin(plugin: "maison", id: "salon"), cave = ExemplairePlugin(plugin: "maison", id: "cave")
        defer { j.effacerTout(de: salon, manifeste: m); j.effacerTout(de: cave, manifeste: m) }

        #expect(j.nomsPoses(de: salon, manifeste: m).isEmpty)
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "salon", nom: "jeton"), "le trousseau de test a refusé l'écriture")
        #expect(j.nomsPoses(de: salon, manifeste: m) == ["jeton"])
        #expect(j.nomsPoses(de: cave, manifeste: m).isEmpty, "le jeton du salon est visible depuis la cave")
        #expect(j.lire(plugin: "maison", exemplaire: "salon", nom: "jeton") == JETON)
        #expect(j.lire(plugin: "maison", exemplaire: "cave", nom: "jeton") == nil)

        // Reposer REMPLACE ; effacer retire.
        #expect(j.poser("autre-valeur-fictive", plugin: "maison", exemplaire: "salon", nom: "jeton"))
        #expect(j.lire(plugin: "maison", exemplaire: "salon", nom: "jeton") == "autre-valeur-fictive")
        j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton")
        #expect(j.nomsPoses(de: salon, manifeste: m).isEmpty)
    }

    @Test("une valeur vide ne se pose pas (et n'efface rien en douce)")
    func valeurVide() throws {
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton") }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "salon", nom: "jeton"))
        #expect(!j.poser("", plugin: "maison", exemplaire: "salon", nom: "jeton"))
        #expect(j.lire(plugin: "maison", exemplaire: "salon", nom: "jeton") == JETON)
    }
}

@Suite("Jetons : la saisie")
struct SaisieJetonPluginTests {

    private func secret() throws -> SecretPlugin {
        let m = try manifesteV2(transport: ["type": "http", "url": "https://nas.local:8123/api",
                                            "entetes": ["Authorization": "Bearer {secret.jeton}"]], secrets: [declaration])
        return try #require(m.secrets.first)
    }

    @Test("une saisie vide ne change rien ; une saisie est rognée aux deux bouts")
    func videEtRognee() throws {
        let s = try secret()
        #expect(try s.valider(saisie: "").get() == nil)
        #expect(try s.valider(saisie: "  \n ").get() == nil)
        #expect(try s.valider(saisie: "  \(JETON)\n").get() == JETON)
    }

    @Test("512 caractères passent, 513 non ; l'espace, l'accent et le contrôle sont refusés")
    func bornesEtAlphabet() throws {
        let s = try secret()
        #expect(try s.valider(saisie: String(repeating: "a", count: 512)).get() != nil)
        guard case .failure(let trop) = s.valider(saisie: String(repeating: "a", count: 513)) else { Issue.record("513 aurait dû être refusé"); return }
        #expect(trop.cle == "secret.jeton" && trop.phrase.contains("512"))
        for mauvais in ["Bearer abc", "ab cd", "clé", "ab\tcd", "ab\u{0007}cd", "日本語", "ab\u{202E}cd", "a\u{200B}b"] {
            guard case .failure(let e) = s.valider(saisie: mauvais) else { Issue.record("« \(mauvais.debugDescription) » aurait dû être refusé"); continue }
            #expect(e.cle == "secret.jeton")
            // Le refus ne cite JAMAIS ce qui a été collé.
            #expect(!e.phrase.contains(mauvais.trimmingCharacters(in: .whitespacesAndNewlines)), "\(e.phrase)")
        }
    }

    @Test("le formulaire : un jeton exigé et non posé est refusé en phrase ; posé ou tapé, il passe")
    func exige() throws {
        let m = try manifesteV2(transport: ["type": "http", "url": "https://nas.local:8123/api",
                                            "entetes": ["Authorization": "Bearer {secret.jeton}"]], secrets: [declaration])
        let sans = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "Salon", saisies: [:], existants: [], jetonsPoses: [])
        #expect(sans.refus.map(\.cle) == ["secret.jeton"], "\(sans.refus)")
        #expect(sans.refus.first?.phrase == "« Jeton maison » est obligatoire.")

        let pose = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "Salon", saisies: [:], existants: [], jetonsPoses: ["jeton"])
        #expect(pose.exemplaire != nil, "\(pose.refus)")
        let tape = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "Salon", saisies: ["secret.jeton": JETON], existants: [], jetonsPoses: [])
        #expect(tape.exemplaire != nil, "\(tape.refus)")
        // Une saisie illisible est refusée même quand un jeton est déjà posé : on ne remplace pas par une valeur qui ne marcherait pas.
        let mauvais = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "Salon", saisies: ["secret.jeton": "a b"], existants: [], jetonsPoses: ["jeton"])
        #expect(mauvais.refus.map(\.cle) == ["secret.jeton"])
    }

    @Test("un jeton que la lecture ne cite pas n'est jamais exigé")
    func nonCite() throws {
        let m = try manifesteV2(secrets: [declaration])   // transport exec : aucun en-tête, aucun jeton requis
        let v = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "Salon", saisies: [:], existants: [], jetonsPoses: [])
        #expect(v.exemplaire != nil, "\(v.refus)")
        #expect(ExemplairePlugin.virtuel(plugin: "maison").etat(manifeste: m, jetonsPoses: []) == .pret)
    }

    @Test("l'exemplaire ne garde JAMAIS la valeur : ni dans ses valeurs, ni dans son JSON")
    func valeurHorsDeLExemplaire() throws {
        let m = try manifesteV2(reglages: [reglageEntite], transport: ["type": "http", "url": "https://nas.local:8123/api",
                                                                       "entetes": ["Authorization": "Bearer {secret.jeton}"]],
                                secrets: [declaration])
        let v = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "Salon", saisies: ["entite": "light.salon", "secret.jeton": JETON],
                                              existants: [], jetonsPoses: [])
        let e = try #require(v.exemplaire, "\(v.refus)")
        #expect(e.valeurs.keys.sorted() == ["entite"])
        let json = String(decoding: try JSONEncoder().encode(e.valeurs), as: UTF8.self)
        #expect(!json.contains(JETON) && !String(describing: e).contains(JETON))
        // Les valeurs saisies se lisent à part, pour aller au trousseau et nulle part ailleurs.
        #expect(ExemplairePlugin.jetonsSaisis(manifeste: m, saisies: ["secret.jeton": " \(JETON) "]) == ["jeton": JETON])
        #expect(ExemplairePlugin.jetonsSaisis(manifeste: m, saisies: ["secret.jeton": "a b"]).isEmpty)
    }

    @Test("l'état « à régler » nomme le jeton par son libellé, jamais par sa valeur")
    func aRegler() throws {
        let m = try manifesteV2(transport: ["type": "http", "url": "https://nas.local:8123/api",
                                            "entetes": ["Authorization": "Bearer {secret.jeton}"]], secrets: [declaration])
        let v = ExemplairePlugin.virtuel(plugin: "maison")
        #expect(v.etat(manifeste: m, jetonsPoses: []) == .aRegler(["Jeton maison"]))
        #expect(v.etat(manifeste: m, jetonsPoses: ["jeton"]) == .pret)
        // Le nom d'un autre jeton ne vaut pas : seul le nom DÉCLARÉ compte.
        #expect(v.etat(manifeste: m, jetonsPoses: ["autre"]) == .aRegler(["Jeton maison"]))
    }
}

@Suite("Jetons : les noms d'en-têtes et les gabarits", .serialized)
struct EntetesPluginTests {

    @Test("un nom d'en-tête permis est un jeton HTTP ; Host, Cookie, Content-Length, Proxy-*, Sec-* sont refusés")
    func noms() {
        for bon in ["Authorization", "X-Api-Key", "x_token", "Accept", "If-None-Match", "A"] {
            #expect(SecretPlugin.nomEntetePermis(bon), "\(bon)")
        }
        for mauvais in ["", "Host", "host", "HOST", "Cookie", "Set-Cookie", "Content-Length", "Transfer-Encoding", "Connection",
                        "Upgrade", "User-Agent", "Accept-Encoding", "Proxy-Authorization", "proxy-x", "Sec-Fetch-Mode", "SEC-X",
                        "X Y", "X:Y", "X\nY", "Clé", String(repeating: "a", count: 65)] {
            #expect(!SecretPlugin.nomEntetePermis(mauvais), "\(mauvais.debugDescription)")
        }
        #expect(SecretPlugin.nomEntetePermis(String(repeating: "a", count: 64)))
    }

    @Test("seuls les jetons CITÉS par un en-tête sont ceux que la lecture envoie")
    func cites() throws {
        let m = try manifesteV2(transport: ["type": "http", "url": "https://nas.local:8123/api",
                                            "entetes": ["Authorization": "Bearer {secret.jeton}", "Accept": "application/json"]],
                                secrets: [declaration, ["nom": "autre", "libelle": "Autre", "hotes": ["nas.local:8123"]]])
        #expect(m.secretsDeLecture.map(\.nom) == ["jeton"])
        #expect(m.entetesPortantUnJeton == ["Authorization"])
    }

    @Test("un en-tête sur un transport exec est refusé : l'auteur croirait son jeton envoyé")
    func entetesSurExec() {
        #expect(throws: ErreurContrat.self) {
            _ = try manifesteV2(transport: ["type": "exec", "argv": ["/usr/local/bin/maison"],
                                            "entetes": ["Accept": "application/json"]])
        }
    }
}

@Suite("Jetons : la requête", .serialized)
struct RequeteJetonPluginTests {

    private func installer(_ serveur: ServeurLoopback, hotes: Any? = nil, entetes: [String: String]? = nil,
                           reglages: [[String: Any]] = [], url: String? = nil) throws -> PluginInstalle {
        try PluginInstalle(id: "maison",
                           transport: ["type": "http", "url": url ?? serveur.url,
                                       "entetes": entetes ?? ["Authorization": "Bearer {secret.jeton}"]],
                           schema: 2, reglages: reglages,
                           secrets: secretsPour(hotes: hotes ?? ["127.0.0.1:\(serveur.port)"]))
    }

    private func lire(_ p: PluginInstalle, _ j: JetonsPlugin, exemplaire: ExemplairePlugin? = nil) async -> Result<ReponsePlugin, EchecLecturePlugin> {
        await LecteurPlugin.lireApprouve(p.decouvert, exemplaire: exemplaire, approbations: p.registre,
                                         home: p.banc.racine.path, jetons: j)
    }

    @Test("vers un site du jeton, la valeur part dans l'en-tête, remplie par l'hôte")
    func lePorte() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { serveur.arreter() }
        let p = try installer(serveur); defer { p.nettoyer() }
        try p.approuver()
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "principal", nom: "jeton") }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "principal", nom: "jeton"))

        let r = await lire(p, j)
        guard case .success = r else { Issue.record("attendu une réponse, obtenu \(r)"); return }
        #expect(serveur.requetes == 1)
        #expect(serveur.entetesRecus.first?["authorization"] == "Bearer \(JETON)")
        // Les en-têtes de l'hôte restent les siens.
        #expect(serveur.entetesRecus.first?["user-agent"] == "AtelierDashboard-plugin/1")
        #expect(serveur.entetesRecus.first?["accept"] == "application/json")
    }

    @Test("un jeton non posé : rien ne part, la phrase le dit")
    func nonPose() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { serveur.arreter() }
        let p = try installer(serveur); defer { p.nettoyer() }
        try p.approuver()
        let r = await lire(p, trousseauDeTest())
        guard case .failure(.nonLancable(let phrase)) = r else { Issue.record("attendu nonLancable, obtenu \(r)"); return }
        // L'exemplaire est « à régler » : c'est cette garde-là qui arrête la lecture, avant même de former un en-tête.
        #expect(phrase == "Il reste à régler : Jeton maison. Rien n'est lancé.", "\(phrase)")
        #expect(serveur.connexions == 0 && serveur.requetes == 0)
    }

    @Test("plugin non approuvé : aucune requête, même avec un jeton posé")
    func nonApprouve() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { serveur.arreter() }
        let p = try installer(serveur); defer { p.nettoyer() }
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "principal", nom: "jeton") }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "principal", nom: "jeton"))
        let r = await lire(p, j)
        guard case .failure(.nonLancable) = r else { Issue.record("attendu nonLancable, obtenu \(r)"); return }
        #expect(serveur.connexions == 0 && serveur.requetes == 0)
    }

    @Test("vers un site qui n'est PAS celui du jeton : la requête ne part pas et la valeur n'est lue nulle part")
    func ailleurs() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { serveur.arreter() }
        // Le jeton est réservé à `nas.local:8123` ; le plugin lit `127.0.0.1:<port>`.
        let p = try installer(serveur, hotes: ["nas.local:8123"]); defer { p.nettoyer() }
        try p.approuver()
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "principal", nom: "jeton") }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "principal", nom: "jeton"))

        let r = await lire(p, j)
        guard case .failure(.nonLancable(let phrase)) = r else { Issue.record("attendu nonLancable, obtenu \(r)"); return }
        #expect(phrase.contains("Jeton maison") && phrase.contains("127.0.0.1:\(serveur.port)"), "\(phrase)")
        #expect(!phrase.contains(JETON))
        #expect(serveur.connexions == 0 && serveur.requetes == 0, "une requête est partie malgré le site refusé")
    }

    @Test("le même port sur un autre site, ou le même site sans port, ne reçoit pas le jeton")
    func exactitudeDuSite() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { serveur.arreter() }
        for hotes in [["127.0.0.1"], ["localhost:\(serveur.port)"], ["127.0.0.1:\(serveur.port &+ 1)"]] {
            let p = try installer(serveur, hotes: hotes); defer { p.nettoyer() }
            try p.approuver()
            let j = trousseauDeTest()
            defer { j.effacer(plugin: "maison", exemplaire: "principal", nom: "jeton") }
            #expect(j.poser(JETON, plugin: "maison", exemplaire: "principal", nom: "jeton"))
            let r = await lire(p, j)
            guard case .failure(.nonLancable) = r else { Issue.record("\(hotes) : attendu nonLancable, obtenu \(r)"); continue }
        }
        #expect(serveur.requetes == 0)
    }

    @Test("un jeton illisible au trousseau (retour à la ligne) ne part pas et n'est pas cité")
    func illisible() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { serveur.arreter() }
        let p = try installer(serveur); defer { p.nettoyer() }
        try p.approuver()
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "principal", nom: "jeton") }
        let vicie = "\(JETON)\r\nX-Injecte: oui"
        #expect(j.poser(vicie, plugin: "maison", exemplaire: "principal", nom: "jeton"))
        let r = await lire(p, j)
        guard case .failure(.nonLancable(let phrase)) = r else { Issue.record("attendu nonLancable, obtenu \(r)"); return }
        #expect(!phrase.contains(JETON) && !phrase.contains("X-Injecte"), "\(phrase)")
        // C'est bien la garde du JETON qui parle (pas la garde finale de l'en-tête, qui dirait autre chose).
        #expect(phrase.contains("n'est plus lisible"), "\(phrase)")
        #expect(serveur.requetes == 0)
    }

    @Test("une valeur de RÉGLAGE qui porte un retour à la ligne ne devient jamais un en-tête (garde finale)")
    func reglageVicie() throws {
        let m = try manifesteV2(reglages: [["cle": "maison", "type": "texte", "libelle": "Maison", "requis": true]],
                                transport: ["type": "http", "url": "https://nas.local:8123/api",
                                            "entetes": ["X-Maison": "{reglage.maison}"]])
        // Construit à la main : la saisie assainit, mais un fichier retouché dehors ne passe pas par elle.
        let vicie = ExemplairePlugin(plugin: "maison", id: "salon", valeurs: ["maison": .texte("rez\r\nX-Injecte: oui")])
        guard case .failure(let e) = trousseauDeTest().entetes(manifeste: m, exemplaire: vicie, adresse: "https://nas.local:8123/api") else {
            Issue.record("un retour à la ligne est parti dans un en-tête"); return
        }
        #expect(e == .enteteIllisible("X-Maison"))
        // Le témoin : la même valeur propre passe.
        let propre = ExemplairePlugin(plugin: "maison", id: "salon", valeurs: ["maison": .texte("rez")])
        guard case .success(let ok) = trousseauDeTest().entetes(manifeste: m, exemplaire: propre, adresse: "https://nas.local:8123/api") else {
            Issue.record("la valeur propre aurait dû passer"); return
        }
        #expect(ok == ["X-Maison": "rez"])
    }

    @Test("un en-tête rempli ne dépasse pas 1 024 caractères")
    func valeurRempliePlafonnee() throws {
        let m = try manifesteV2(reglages: [["cle": "maison", "type": "texte", "libelle": "Maison", "requis": true]],
                                transport: ["type": "http", "url": "https://nas.local:8123/api",
                                            "entetes": ["X-Maison": "{reglage.maison}"]])
        func essai(_ n: Int) -> Result<[String: String], EchecJeton> {
            let e = ExemplairePlugin(plugin: "maison", id: "salon", valeurs: ["maison": .texte(String(repeating: "a", count: n))])
            return trousseauDeTest().entetes(manifeste: m, exemplaire: e, adresse: "https://nas.local:8123/api")
        }
        guard case .success = essai(SecretPlugin.borneValeurRemplie) else { Issue.record("1 024 caractères auraient dû passer"); return }
        guard case .failure(let e) = essai(SecretPlugin.borneValeurRemplie + 1) else { Issue.record("1 025 caractères auraient dû être refusés"); return }
        #expect(e == .enteteIllisible("X-Maison"))
    }

    @Test("l'hôte ne pose jamais un en-tête interdit, même quand on le lui passe")
    func enteteInterditNeSePose() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { serveur.arreter() }
        let r = await LecteurPlugin.lire(http: serveur.url, entetes: ["Cookie": "a=b", "User-Agent": "autre/9", "X-Ok": "1"])
        guard case .success = r else { Issue.record("attendu une réponse, obtenu \(r)"); return }
        let tetes = try #require(serveur.entetesRecus.first)
        #expect(tetes["cookie"] == nil, "un cookie a été posé par le plugin")
        #expect(tetes["user-agent"] == "AtelierDashboard-plugin/1")
        #expect(tetes["x-ok"] == "1", "le témoin : un en-tête permis est bien posé")
    }

    @Test("un jeton lié à l'adresse de l'exemplaire part vers CE site-là, et vers aucun autre")
    func jetonLieAUneAdresse() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { serveur.arreter() }
        let reglages: [[String: Any]] = [["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": true]]
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton"); j.effacer(plugin: "maison", exemplaire: "cave", nom: "jeton") }

        // 1. L'adresse choisie est celle qui est lue : le jeton part.
        let p = try installer(serveur, hotes: "adresse:serveur", reglages: reglages, url: "http://{reglage.serveur}/ok"); defer { p.nettoyer() }
        try p.approuver()
        let salon = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon", valeurs: ["serveur": .texte("127.0.0.1:\(serveur.port)")])
        #expect(j.poser(JETON, nom: "jeton", de: salon, manifeste: try #require(p.decouvert.manifeste)))
        guard case .success = await lire(p, j, exemplaire: salon) else { Issue.record("le salon aurait dû être lu"); return }
        #expect(serveur.entetesRecus.last?["authorization"] == "Bearer \(JETON)")

        // 2. Une URL fixe (le site du manifeste) alors que la personne a choisi un autre site pour ce jeton : refusé.
        let fixe = try installer(serveur, hotes: "adresse:serveur", reglages: reglages); defer { fixe.nettoyer() }
        try fixe.approuver()
        let cave = ExemplairePlugin(plugin: "maison", id: "cave", nom: "Cave", valeurs: ["serveur": .texte("nas.local:8123")])
        #expect(j.poser(JETON, nom: "jeton", de: cave, manifeste: try #require(fixe.decouvert.manifeste)))
        let avant = serveur.requetes
        let r = await lire(fixe, j, exemplaire: cave)
        guard case .failure(.nonLancable(let phrase)) = r else { Issue.record("attendu nonLancable, obtenu \(r)"); return }
        #expect(phrase.contains("Jeton maison") && !phrase.contains(JETON), "\(phrase)")
        #expect(serveur.requetes == avant, "une requête est partie vers un site que la personne n'a pas choisi pour ce jeton")
    }

    @Test("un jeton ne suit PAS une redirection vers un autre site")
    func redirection() async throws {
        let ailleurs = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { ailleurs.arreter() }
        let serveur = try await ServeurLoopback.demarrer(.init(statut: 302, location: ailleurs.url)); defer { serveur.arreter() }
        let p = try installer(serveur); defer { p.nettoyer() }
        try p.approuver()
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "principal", nom: "jeton") }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "principal", nom: "jeton"))
        let r = await lire(p, j)
        guard case .failure = r else { Issue.record("une redirection ne doit pas donner une réponse, obtenu \(r)"); return }
        #expect(serveur.requetes == 1)
        #expect(ailleurs.requetes == 0, "la redirection a été suivie, jeton compris")
    }

    @Test("les réglages se citent dans un en-tête, et un réglage manquant arrête la requête")
    func reglageDansUnEntete() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(reponse().utf8))); defer { serveur.arreter() }
        let reglages: [[String: Any]] = [["cle": "maison", "type": "texte", "libelle": "Maison", "requis": true]]
        let p = try installer(serveur, entetes: ["Authorization": "Bearer {secret.jeton}", "X-Maison": "{reglage.maison}"],
                              reglages: reglages)
        defer { p.nettoyer() }
        try p.approuver()
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "principal", nom: "jeton") }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "principal", nom: "jeton"))
        let e = ExemplairePlugin(plugin: "maison", id: "principal", valeurs: ["maison": .texte("rez")])
        guard case .success = await lire(p, j, exemplaire: e) else { Issue.record("attendu une réponse"); return }
        #expect(serveur.entetesRecus.first?["x-maison"] == "rez")
        // Sans valeur pour ce réglage, la requête ne part pas (il est obligatoire, l'exemplaire est « à régler »).
        let avant = serveur.requetes
        guard case .failure(.nonLancable) = await lire(p, j) else { Issue.record("un réglage manquant aurait dû arrêter la requête"); return }
        #expect(serveur.requetes == avant)
    }
}

@Suite("Jetons : jamais sur l'entrée ni dans l'environnement d'un exec", .serialized)
struct ExecSansJetonPluginTests {

    @Test("un plugin exec qui déclare un jeton posé ne le reçoit ni sur stdin ni en environnement ; ses réglages, si")
    func execNeRecoitRien() async throws {
        let p = try PluginInstalle(id: "maison", script: """
            cat > recu_stdin
            env > recu_env
            printf '\(reponse())'
            """, schema: 2,
                                   reglages: [["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true]],
                                   secrets: secretsPour(hotes: ["nas.local:8123"]))
        defer { p.nettoyer() }
        try p.approuver()
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "principal", nom: "jeton") }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "principal", nom: "jeton"))

        let e = ExemplairePlugin(plugin: "maison", id: "principal", valeurs: ["entite": .texte("light.salon")])
        let r = await LecteurPlugin.lireApprouve(p.decouvert, exemplaire: e, approbations: p.registre, home: p.banc.racine.path, jetons: j)
        guard case .success = r else { Issue.record("attendu une réponse, obtenu \(r)"); return }

        let stdin = try String(contentsOf: p.dossier.appendingPathComponent("recu_stdin"), encoding: .utf8)
        let env = try String(contentsOf: p.dossier.appendingPathComponent("recu_env"), encoding: .utf8)
        // Le témoin : la configuration de l'exemplaire est bien arrivée (sans quoi « pas de jeton » ne prouve rien).
        #expect(stdin.contains("light.salon"), "stdin : \(stdin)")
        #expect(!stdin.contains(JETON), "le jeton est sur l'entrée du plugin")
        #expect(!env.contains(JETON), "le jeton est dans l'environnement du plugin")
        #expect(!stdin.localizedCaseInsensitiveContains("secret"), "stdin cite un jeton : \(stdin)")
    }
}

@Suite("Jetons : un jeton de plus demande une nouvelle approbation", .serialized)
struct ApprobationJetonPluginTests {

    @Test("ajouter un secret au manifeste d'un plugin approuvé le suspend ; un manifeste identique reste approuvé")
    func suspendu() throws {
        let p = try PluginInstalle(id: "maison", transport: ["type": "http", "url": "https://nas.local:8123/api"], schema: 2)
        defer { p.nettoyer() }
        try p.approuver()
        #expect(p.registre.etat(de: p.redecouvert()).etat == .approuve, "le témoin : un manifeste inchangé reste approuvé")

        // Le même plugin, avec un jeton en plus (et l'en-tête qui le cite).
        let manifeste: [String: Any] = [
            "schema": 2, "id": "maison", "nom": "Horloge", "version": "1.0.0", "composant": "stat", "formes": ["small"],
            "transport": ["type": "http", "url": "https://nas.local:8123/api", "entetes": ["Authorization": "Bearer {secret.jeton}"]],
            "secrets": secretsPour(hotes: ["nas.local:8123"]),
        ]
        try JSONSerialization.data(withJSONObject: manifeste, options: [.sortedKeys])
            .write(to: p.dossier.appendingPathComponent("plugin.json"))
        let apres = p.registre.etat(de: p.redecouvert()).etat
        guard case .suspendu(let changements) = apres else { Issue.record("attendu suspendu, obtenu \(apres)"); return }
        #expect(!changements.isEmpty)
        #expect(!apres.lancable, "un plugin qui a gagné un jeton ne doit plus être lu sans nouvel accord")
    }
}

@Suite("Jetons : la valeur n'est dans aucune sortie", .serialized)
struct AucuneSortiePluginTests {

    @Test("manifeste, phrases d'échec, exemplaire et sa description : aucune ne contient la valeur")
    func aucuneSortie() async throws {
        let m = try manifesteV2(reglages: [reglageEntite], transport: ["type": "http", "url": "https://nas.local:8123/api",
                                                                       "entetes": ["Authorization": "Bearer {secret.jeton}"]],
                                secrets: [declaration])
        let e = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon", valeurs: ["entite": .texte("light.salon")])
        let j = trousseauDeTest()
        defer { j.effacer(plugin: "maison", exemplaire: "salon", nom: "jeton") }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "salon", nom: "jeton"))

        var sorties: [String] = []
        sorties.append(String(describing: m.normalise))
        sorties.append(String(describing: m))
        sorties.append(String(describing: e))
        sorties.append(String(decoding: try JSONEncoder().encode(e.valeurs), as: UTF8.self))
        if case .donnees(let d) = e.entreeExec(manifeste: m) { sorties.append(String(decoding: d, as: UTF8.self)) }
        // Toutes les phrases d'échec : la valeur est au trousseau, aucune ne la porte.
        let echecs: [EchecJeton] = [.jetonAPoser("Jeton maison"), .jetonIllisible("Jeton maison"),
                                    .jetonHorsSite("Jeton maison", "evil.example:443"), .jetonAutreAdresse("Jeton maison"), .enteteIllisible("Authorization"), .adresseIllisible]
        sorties += echecs.map(\.phrase)
        // Les en-têtes remplis ne sont rendus qu'à la requête ; une adresse refusée ne les produit pas.
        if case .failure(let echec) = j.entetes(manifeste: m, exemplaire: e, adresse: "https://evil.example/api") { sorties.append(echec.phrase) }
        else { Issue.record("l'adresse étrangère aurait dû être refusée") }
        // Le témoin : la requête vers le bon site, elle, porte la valeur (sinon le test ne prouverait rien).
        guard case .success(let entetes) = j.entetes(manifeste: m, exemplaire: e, adresse: "https://nas.local:8123/api") else {
            Issue.record("le bon site aurait dû recevoir le jeton"); return
        }
        #expect(entetes["Authorization"] == "Bearer \(JETON)")

        for s in sorties { #expect(!s.contains(JETON), "la valeur est dans : \(s)") }
    }
}
