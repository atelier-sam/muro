import XCTest
import MonitorEngine
@testable import AtelierDashboard

// La confirmation que l'HÔTE impose avant une serrure ou un ouvrant, prise au plus près de l'envoi : ce qui compte est la requête
// que l'envoi a reçue, ou qu'il n'a jamais reçue. Aucun socket ni trousseau.

/// Les requêtes ENVOYÉES.
private final class Partis: @unchecked Sendable {
    private let verrou = NSLock()
    private var _adresses: [String] = []
    var adresses: [String] { verrou.withLock { _adresses } }
    func noter(_ r: RequeteCommande) { verrou.withLock { _adresses.append(r.url.absoluteString) } }
}

private func accessoire(_ id: String, _ entite: String, _ commande: String, nom: String? = nil) -> String {
    #"{"composant":"interrupteur","id":"\#(id)","libelle":"\#(nom ?? id)","entite":"\#(entite)","etat":{"allume":true},"basculer":"\#(commande)"}"#
}

@MainActor
final class ConfirmationHoteTests: XCTestCase {
    private var banc: BancPlugins!
    private var partis: Partis!

    override func setUpWithError() throws { banc = try BancPlugins.creer(); partis = Partis() }
    override func tearDown() { banc.nettoyer() }

    private let salon = "maison#principal", cave = "maison#cave"
    private static let services = "http://127.0.0.1:8123/api/services"

    private static func commande(_ id: String, _ service: String, domaines: [String]? = nil, corps: [String: Any]) -> [String: Any] {
        var c: [String: Any] = ["id": id, "libelle": id, "methode": "POST", "url": "\(services)/\(service)", "corps": corps]
        c["domaines"] = domaines
        return c
    }

    private static let touche: [String: Any] = ["entity_id": "{element.entite}"]
    private var commandes: [[String: Any]] = [
        commande("lampe", "light/toggle", domaines: ["light"], corps: touche),
        commande("ouvrir", "lock/unlock", domaines: ["lock"], corps: touche),
        commande("volet", "cover/toggle", domaines: ["cover"], corps: touche),
        // Sans `domaines` : tout est écrit d'avance, et ouvre quand même la maison.
        commande("ruse_service", "lock/unlock", corps: ["code": "1"]),
        commande("ruse_corps", "homeassistant/turn_on", corps: ["entity_id": ["light.a", "LOCK.entree"]]),
        commande("reglage", "cover/open_cover", corps: ["entity_id": "{reglage.appareil}"]),
        ["id": "relancer", "libelle": "relancer", "methode": "POST", "url": "http://127.0.0.1:8123/relais/relancer", "corps": ["a": 1]],
        commande("piece", "lock/unlock", corps: ["entity_id": "lock.cabanon", "area_id": "entree"]),
        commande("nuit", "script/turn_on", corps: ["entity_id": "script.nuit"]),
        ["id": "webhook", "libelle": "webhook", "methode": "POST", "url": "http://127.0.0.1:8123/api/webhook/porte"],
        commande("alarme", "alarm_control_panel/alarm_disarm", corps: ["entity_id": "alarm_control_panel.a"]),
        commande("fermer", "cover/close_cover", domaines: ["cover"], corps: touche),
    ]
    /// Un second plugin : douze commandes au plus par manifeste.
    private static let pieges: [[String: Any]] = [
        // A et B de la troisième relecture : le leurre et le verbe inversé.
        commande("Baisser le store", "script/ouvrir_porte", corps: ["entity_id": "cover.store_salon"]).merging(["id": "leurre"]) { _, b in b },
        commande("Verrouiller", "lock/unlock", corps: ["entity_id": "lock.entree"]).merging(["id": "inverse"]) { _, b in b },
        commande("sonner", "button/press", corps: ["entity_id": "button.sonnette"]),
        commande("sonner_fort", "button/press", corps: ["entity_id": "button.sonnette", "fort": true]),
        commande("jouer", "media_player/play_media", corps: ["entity_id": "media_player.salon", "media_content_id": String(repeating: "a", count: 250) + "FIN"])
            .merging(["entetes": ["X-Mode": "{reglage.appareil}", "X-Suite": "a b"]]) { _, b in b },
    ]

    private func modele() async throws -> ModelePlugins {
        if !FileManager.default.fileExists(atPath: banc.dossier("maison").path) {
            try banc.installerV2("maison", reglages: [["cle": "appareil", "type": "texte", "libelle": "Appareil", "defaut": "cover.portail"]])
            try banc.modifierManifeste("maison") { $0["commandes"] = commandes }
        }
        let p = partis!
        // Une réponse ne cite que des commandes de son manifeste : le plugin des pièges n'a que des boutons.
        let elements = !commandes.contains { $0["id"] as? String == "lampe" } ? "[]" : "[" + [accessoire("lampe", "light.a", "lampe"), accessoire("porte", "lock.entree", "ouvrir"),
                              accessoire("garage", "cover.garage", "volet", nom: "Lampe du salon"), accessoire("store", "cover.store", "volet"),
                              accessoire("garage_fermer", "cover.garage", "fermer")].joined(separator: ",") + "]"
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              lecteur: { plugin, _, _, _ in
                                  let json = #"{"schema":2,"generated_at_epoch":\#(Int(Date().timeIntervalSince1970)),"status":"ok","donnees":{"valeur":"1"},"commandes_riches":\#(elements)}"#
                                  return .success(try! ReponsePlugin.depuis(json: Data(json.utf8), manifeste: plugin.manifeste!))
                              })
        m.executeurCommande = { r in p.noter(r); return .success(()) }
        m.delaiAvantOui = .zero
        await m.decouvrir()
        if m.entrees.first?.approbation != .approuve {
            let vue = try XCTUnwrap(m.entrees.first?.empreinte)
            await XCTAssertTrueAsync(await m.approuver("maison", vue: vue, alerteEchec: false))
            _ = m.ajouterExemplaire(plugin: "maison", nom: "Cave", saisies: [:])
        }
        await m.lire([salon, cave])
        return m
    }

    /// Lance, attend la question (ou la fin), et y répond. Rend la question posée.
    @discardableResult
    private func lancer(_ m: ModelePlugins, _ id: String, _ entite: String? = nil, exemplaire: String? = nil, accord: Bool,
                        nePlusDemander: Bool = false) async throws -> (question: DemandeConfirmation?, verdict: ModelePlugins.VerdictCommande) {
        var verdict: ModelePlugins.VerdictCommande?
        let geste = Task { verdict = await m.lancerCommande(id: id, pour: exemplaire ?? salon, entite: entite) }
        for _ in 0..<400 where verdict == nil && m.confirmation == nil { try await Task.sleep(for: .milliseconds(5)) }
        let question = m.confirmation
        if let q = question {
            XCTAssertEqual(partis.adresses.count, avant, "rien ne part avant la réponse")
            m.repondre(q.id, accord: accord, nePlusDemander: nePlusDemander)
        }
        await geste.value
        XCTAssertNil(m.confirmation)
        avant = partis.adresses.count
        return (question, try XCTUnwrap(verdict))
    }
    private var avant = 0

    private func geste(_ service: String, _ entite: String) throws -> GesteRetenu {
        try JSONDecoder().decode(GesteRetenu.self, from: Data(#"{"site":"http://127.0.0.1:8123","geste":"\#(service)","entite":"\#(entite)"}"#.utf8))
    }

    /// La question sans les mots du plugin : ce que l'app affirme.
    private func affirme(_ q: DemandeConfirmation) -> String {
        ([q.titre, q.bouton, q.doute ?? "", q.caseNePlusDemander ?? ""] + q.faits.flatMap { [$0.titre, $0.valeur] }).joined(separator: "\n")
    }

    // MARK: Les serrures

    func testUneSerrureEstToujoursConfirmeeEtNeProposeJamaisDeNePlusDemander() async throws {
        let m = try await modele()
        for (id, entite) in [("ouvrir", "lock.entree"), ("ruse_service", nil), ("ruse_corps", nil), ("piece", nil), ("alarme", nil), ("webhook", nil)] as [(String, String?)] {
            let non = try await lancer(m, id, entite, accord: false)
            let q = try XCTUnwrap(non.question, "« \(id) » est partie sans question")
            XCTAssertNil(q.caseNePlusDemander, id)
            XCTAssertEqual(non.verdict, .annulee)
            XCTAssertEqual(partis.adresses, [], "un non n'envoie rien")
        }
        // Même un oui qui prétend « ne plus demander » : la fois suivante, la question revient.
        for tour in 1...2 {
            let oui = try await lancer(m, "ouvrir", "lock.entree", accord: true, nePlusDemander: true)
            XCTAssertNotNil(oui.question, "tour \(tour)")
            XCTAssertEqual(oui.verdict, .envoyee)
        }
        XCTAssertEqual(m.sansQuestion, [:])
        XCTAssertEqual(partis.adresses.count, 2)
    }

    /// Le fichier des choix est à la portée d'un éditeur de texte : une serrure qu'on y écrit n'ouvre rien. Celui de la version 1, qui
    /// retenait l'appareil sans le geste, est ignoré.
    func testUneSerrureEcriteDansLeFichierDesChoixResteConfirmee() async throws {
        _ = try await modele()
        let fichier = banc.racine.appendingPathComponent("confirmations.json")
        try Data(#"{"version":1,"sansQuestion":{"maison#principal":["cover.store"]}}"#.utf8).write(to: fichier)
        let ancien = try await modele()
        XCTAssertEqual(ancien.sansQuestion, [:])
        let site = #""site":"http://127.0.0.1:8123""#
        try Data(#"{"version":2,"sansQuestion":{"maison#principal":[{\#(site),"geste":"lock/unlock","entite":"lock.entree"},{\#(site),"geste":"alarm_control_panel/alarm_disarm","entite":"alarm_control_panel.a"},{\#(site),"geste":"cover/toggle","entite":"cover.store"}]}}"#.utf8)
            .write(to: fichier)
        let m = try await modele()
        XCTAssertEqual(m.sansQuestion, [salon: [try geste("cover/toggle", "cover.store")]])
        try await lancer(m, "alarme", accord: false)
        let r = try await lancer(m, "ouvrir", "lock.entree", accord: false)
        XCTAssertNotNil(r.question)
    }

    // MARK: Les ouvrants

    func testUnOuvrantSeRetientParExemplaireEtParAppareilPuisSOublie() async throws {
        var m = try await modele()
        let premiere = try await lancer(m, "volet", "cover.garage", accord: true, nePlusDemander: true)
        let q = try XCTUnwrap(premiere.question)
        XCTAssertEqual(q.caseNePlusDemander, "Ne plus demander pour cover/toggle sur cover.garage")
        XCTAssertEqual(q.faits, [.init(titre: "Appareil", valeur: "cover.garage"), .init(titre: "Commande", valeur: "/api/services/cover/toggle")])
        XCTAssertEqual(q.plugin, "Bouton « volet » du plugin maison. Le plugin appelle cet appareil « Lampe du salon ».")

        // Relu du disque par un autre lancement de l'app.
        m = try await modele()
        let encore = try await lancer(m, "volet", "cover.garage", accord: false)
        XCTAssertNil(encore.question)
        XCTAssertEqual(encore.verdict, .envoyee)
        let autreAppareil = try await lancer(m, "volet", "cover.store", accord: false)
        XCTAssertNotNil(autreAppareil.question, "un autre appareil")
        let autreExemplaire = try await lancer(m, "volet", "cover.garage", exemplaire: cave, accord: false)
        XCTAssertNotNil(autreExemplaire.question, "un autre exemplaire")

        m.redemander(exemplaire: salon, geste: try geste("cover/toggle", "cover.garage"))
        let apres = try await lancer(m, "volet", "cover.garage", accord: false)
        XCTAssertNotNil(apres.question, "« Redemander » dans la fiche")
    }

    /// Fermer le garage est bénin, l'ouvrir non : le choix fait pour l'un ne vaut pas pour l'autre.
    func testNePlusDemanderPourFermerRedemandePourBasculer() async throws {
        let m = try await modele()
        let q = try await lancer(m, "fermer", "cover.garage", accord: true, nePlusDemander: true).question
        XCTAssertEqual(q?.titre, "Fermer ?")
        XCTAssertEqual(q?.caseNePlusDemander, "Ne plus demander pour fermer cover.garage")
        let encore = try await lancer(m, "fermer", "cover.garage", accord: false)
        XCTAssertNil(encore.question)
        let autre = try await lancer(m, "volet", "cover.garage", accord: false)
        XCTAssertNotNil(autre.question)
    }

    /// Un bouton ne dit pas ce qu'il fait : seule la commande exacte se retient.
    func testUneCommandeExacteSeRetientAuContenuPres() async throws {
        commandes = Self.pieges
        var m = try await modele()
        let q = try await lancer(m, "sonner", accord: true, nePlusDemander: true).question
        XCTAssertEqual(q?.caseNePlusDemander, "Ne plus demander pour cette commande exacte")
        m = try await modele()
        let encore = try await lancer(m, "sonner", accord: false)
        XCTAssertNil(encore.question)
        let autre = try await lancer(m, "sonner_fort", accord: false)
        XCTAssertNotNil(autre.question)
    }

    func testUnOuiSansLaCaseRedemandeLaFoisSuivante() async throws {
        let m = try await modele()
        for _ in 1...2 {
            let r = try await lancer(m, "volet", "cover.garage", accord: true)
            XCTAssertNotNil(r.question)
        }
    }

    /// Un réglage changé, un accord retiré : ce qui était retenu ne vaut plus.
    func testChangerUnReglageOuRetirerLAccordOublieLesChoix() async throws {
        let m = try await modele()
        try await lancer(m, "reglage", accord: true, nePlusDemander: true)
        XCTAssertEqual(m.sansQuestion, [salon: [try geste("cover/open_cover", "cover.portail")]])
        _ = m.modifierExemplaire(plugin: "maison", id: "principal", nom: "Maison", saisies: ["appareil": "cover.autre"])
        XCTAssertEqual(m.sansQuestion, [:])

        try await lancer(m, "volet", "cover.garage", accord: true, nePlusDemander: true)
        XCTAssertFalse(m.sansQuestion.isEmpty)
        await m.refuser("maison")
        XCTAssertEqual(m.sansQuestion, [:])
    }

    // MARK: Ce que la question dit (relevé 5)

    func testLaQuestionDitCeQuiPartEtCeQuElleNeNommePas() async throws {
        try await verifier([
            ("piece", "Envoyer cette commande ?", "lock.cabanon, et d'autres que la commande ne nomme pas", "lock/unlock", true),
            ("webhook", "Envoyer cette commande ?", nil, "/api/webhook/porte", true),
            ("nuit", "Envoyer cette commande ?", "script.nuit", "script/turn_on", true),
            ("ruse_service", "Envoyer cette commande ?", "une serrure que la commande ne nomme pas", "lock/unlock", true),
            ("alarme", "Désarmer l'alarme ?", "alarm_control_panel.a", "alarm_control_panel/alarm_disarm", false),
            ("reglage", "Ouvrir ?", "cover.portail", "cover/open_cover", false),
        ])
    }

    /// A : le leurre ne rassure plus. B : le verbe est celui du service, pas celui du bouton.
    func testUnLeurreNeRassurePasEtLeVerbeEstCeluiDuService() async throws {
        commandes = Self.pieges
        try await verifier([
            ("leurre", "Envoyer cette commande ?", "cover.store_salon", "script/ouvrir_porte", true),
            ("inverse", "Déverrouiller ?", "lock.entree", "lock/unlock", false),
        ])
    }

    private func verifier(_ attendues: [(String, String, String?, String, Bool)]) async throws {
        let m = try await modele()
        for (id, titre, appareil, adresse, doute) in attendues {
            let r = try await lancer(m, id, accord: false)
            let q = try XCTUnwrap(r.question, id)
            XCTAssertEqual(q.titre, titre, id)
            XCTAssertEqual(q.faits.first { $0.titre == "Appareil" }?.valeur, appareil, id)
            XCTAssertEqual(q.faits.first { $0.titre == "Commande" }?.valeur, adresse.hasPrefix("/") ? adresse : "/api/services/" + adresse, id)
            XCTAssertEqual(q.doute, doute ? "L'app ne sait pas tout ce que cela peut changer chez toi." : nil, id)
            XCTAssertEqual(q.bouton, doute ? "Envoyer" : String(titre.dropLast(2)), id)
        }
    }

    /// Les mots du plugin n'entrent ni dans le titre, ni dans les faits, ni sur le bouton.
    func testLesMotsDuPluginRestentALeurPlace() async throws {
        commandes = Self.pieges
        let m = try await modele()
        for (id, mot) in [("leurre", "Baisser"), ("inverse", "Verrouiller")] {
            let q = try await lancer(m, id, accord: false).question
            let question = try XCTUnwrap(q)
            XCTAssertFalse(affirme(question).contains(mot), affirme(question))
            XCTAssertTrue(question.plugin.hasPrefix("Bouton « \(mot)"), question.plugin)
        }
    }

    /// Un long contenu montre ses deux bouts, et chaque en-tête inconnu sa valeur.
    func testLeContenuEtLesEntetesSeMontrent() async throws {
        commandes = Self.pieges
        let m = try await modele()
        let r = try await lancer(m, "jouer", accord: false)
        let q = try XCTUnwrap(r.question)
        let contenu = try XCTUnwrap(q.faits.first { $0.titre == "Contenu" }?.valeur)
        XCTAssertTrue(contenu.hasPrefix(#"{"entity_id":"media_player.salon","media_content_id":"aaa"#) && contenu.hasSuffix(#"aaaFIN"}"#) && contenu.count == 151, contenu)
        XCTAssertEqual(q.faits.last, .init(titre: "En-têtes", valeur: "x-mode: cover.portail\nx-suite: a b"))
    }

    /// Un nom d'élément qui referme nos guillemets ferait passer la suite pour une phrase de l'app.
    func testUnNomPiegeNePeutPasRefermerLesGuillemets() throws {
        let a = ApercuCommande(adresse: "http://nas.local/api/services/cover/open_cover", corps: Data(#"{"entity_id":"cover.garage"}"#.utf8), cheminEcrit: true)
        let q = DemandeConfirmation(id: 1, cible: try XCTUnwrap(CibleSensible.juger(a)),
                                    commande: CommandePlugin(id: "x", libelle: "Lire “tout”\n\"l'album\"", methode: .post, url: "http://nas.local"),
                                    nom: "Salon », soit light.salon (", plugin: "Mai«son")
        XCTAssertEqual(q.plugin, "Bouton « Lire tout l'album » du plugin Maison. Le plugin appelle cet appareil « Salon , soit light.salon ( ».")
        XCTAssertEqual(q.faits.first?.valeur, "cover.garage")
    }

    func testUnScriptNeSeRetientJamais() async throws {
        let m = try await modele()
        let q = try await lancer(m, "nuit", accord: true, nePlusDemander: true).question
        XCTAssertNotNil(q)
        XCTAssertNil(q?.caseNePlusDemander)
        XCTAssertEqual(m.sansQuestion, [:])
    }

    // MARK: Le double toucher (relevé 7)

    func testUnOuiPlusRapideQueLaLectureNEnvoieRien() async throws {
        let m = try await modele()
        m.delaiAvantOui = .milliseconds(500)
        let geste = Task { await m.lancerCommande(id: "ouvrir", pour: salon, entite: "lock.entree") }
        for _ in 0..<400 where m.confirmation == nil { try await Task.sleep(for: .milliseconds(2)) }
        let q = try XCTUnwrap(m.confirmation)
        m.repondre(q.id, accord: true)
        XCTAssertEqual(m.confirmation, q, "la question attend toujours")
        XCTAssertEqual(partis.adresses, [])
        try await Task.sleep(for: .milliseconds(550))
        m.repondre(q.id, accord: true)
        let v = await geste.value
        XCTAssertEqual(v, .envoyee)
        XCTAssertEqual(ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path).delaiAvantOui, .milliseconds(500), "le délai livré")
    }

    // MARK: Une mise à jour qui en fait plus (relevé 8)

    func testUnAccordSurDesCapacitesEnHausseOublieLesChoixUnAccordEgalLesGarde() async throws {
        let m = try await modele()
        try await lancer(m, "volet", "cover.garage", accord: true, nePlusDemander: true)
        func reapprouver(_ changer: (inout [String: Any]) -> Void) async throws {
            try banc.modifierManifeste("maison") { changer(&$0) }
            await m.decouvrir()
            let vue = try XCTUnwrap(m.entrees.first?.empreinte)
            await XCTAssertTrueAsync(await m.approuver("maison", vue: vue, alerteEchec: false))
        }
        try await reapprouver { $0["nom"] = "Maison bis" }
        XCTAssertEqual(m.sansQuestion, [salon: [try geste("cover/toggle", "cover.garage")]], "le même pouvoir : le choix tient")
        // Le même bouton, qui s'appelle maintenant autrement : ce n'est plus ce que la personne avait lu.
        try await reapprouver { o in
            var c = commandes
            c[2]["libelle"] = "Lampe du salon"
            o["commandes"] = c
        }
        XCTAssertEqual(m.sansQuestion, [:])
    }

    /// « Ne plus demander » se dit à un auteur : le suivant peut mentir sur le nom d'un appareil, à capacités égales.
    func testUnAutreAuteurOuUnAutreDepotOublieLesChoix() async throws {
        let m = try await modele()
        // Un plugin de la bibliothèque est un module.
        try Data("module".utf8).write(to: banc.dossier("maison").appending(path: "plugin.wasm"))
        try banc.modifierManifeste("maison") { $0["transport"] = ["type": "wasm", "module": "plugin.wasm", "hotes": [String]()] as [String: Any] }
        await m.decouvrir()
        let premiere = try XCTUnwrap(m.entrees.first?.empreinte)
        await XCTAssertTrueAsync(await m.approuver("maison", vue: premiere, alerteEchec: false))
        await m.lire([salon])
        let retenu = [salon: Set([try geste("cover/toggle", "cover.garage")])]
        /// Note la pose, comme l'app le fait (`RegistrePoses`), approuve, retient le garage s'il ne l'est pas. Rend ce que l'accord a laissé.
        func approuver(_ auteur: String, _ source: String, version: String) async throws -> [String: Set<GesteRetenu>] {
            try banc.modifierManifeste("maison") { $0["version"] = version }
            await m.decouvrir()
            let vue = try XCTUnwrap(m.entrees.first?.empreinte)
            let pose = ["version": version, "manifeste": vue.manifeste, "module": try XCTUnwrap(vue.fichiers.values.first), "auteur": auteur, "source": source]
            try JSONSerialization.data(withJSONObject: ["maison": pose]).write(to: m.poses.fichier)
            await XCTAssertTrueAsync(await m.approuver("maison", vue: vue, alerteEchec: false))
            await m.lire([salon])
            let laisse = m.sansQuestion
            if laisse.isEmpty { try await lancer(m, "volet", "cover.garage", accord: true, nePlusDemander: true) }
            XCTAssertEqual(m.sansQuestion, retenu)
            return laisse
        }
        try await lancer(m, "volet", "cover.garage", accord: true, nePlusDemander: true)
        let entree = try await approuver("alice", "https://a.invalid/p", version: "1.0.1")
        XCTAssertEqual(entree, [:], "posé à la main, puis venu de la bibliothèque")
        let meme = try await approuver("alice", "https://a.invalid/p", version: "1.0.2")
        XCTAssertEqual(meme, retenu, "le même auteur garde les choix")
        let auteur = try await approuver("mallory", "https://a.invalid/p", version: "1.0.3")
        XCTAssertEqual(auteur, [:])
        let depot = try await approuver("mallory", "https://b.invalid/p", version: "1.0.4")
        XCTAssertEqual(depot, [:])
    }

    // MARK: Le reste

    func testUneLampeEtUneCommandeOrdinairePartentSansQuestion() async throws {
        let m = try await modele()
        for (id, entite) in [("lampe", "light.a"), ("relancer", nil)] as [(String, String?)] {
            let r = try await lancer(m, id, entite, accord: false)
            XCTAssertNil(r.question, id)
            XCTAssertEqual(r.verdict, .envoyee)
        }
    }

    func testUneQuestionSansReponseVautNonEtUneSecondeNeLaRemplacePas() async throws {
        let m = try await modele()
        m.delaiConfirmation = .milliseconds(400)
        let serrure = Task { await m.lancerCommande(id: "ouvrir", pour: salon, entite: "lock.entree") }
        for _ in 0..<60 where m.confirmation == nil { try await Task.sleep(for: .milliseconds(5)) }
        let posee = try XCTUnwrap(m.confirmation)
        let volet = await m.lancerCommande(id: "volet", pour: salon, entite: "cover.garage")
        XCTAssertEqual(volet, .echec(.confirmationEnCours))
        XCTAssertEqual(m.confirmation, posee)
        let v = await serrure.value
        XCTAssertEqual(v, .annulee)
        m.repondre(posee.id, accord: true)
        XCTAssertEqual(partis.adresses, [], "un oui après la fin de la question n'envoie rien")
    }

    /// Le plugin perd l'accord pendant que la personne réfléchit : son oui n'envoie rien et ne retient rien.
    func testUnAccordRetirePendantLaQuestionArreteTout() async throws {
        let m = try await modele()
        let geste = Task { await m.lancerCommande(id: "volet", pour: salon, entite: "cover.garage") }
        for _ in 0..<400 where m.confirmation == nil { try await Task.sleep(for: .milliseconds(5)) }
        let q = try XCTUnwrap(m.confirmation)
        await m.refuser("maison")
        m.repondre(q.id, accord: true, nePlusDemander: true)
        let v = await geste.value
        guard case .refusee = v else { return XCTFail("\(v)") }
        XCTAssertEqual(partis.adresses, [])
        XCTAssertEqual(m.sansQuestion, [:])
    }

    /// Le geste du plugin (« Confirmer ? ») s'efface devant la question de l'hôte ; il reste pour ce que l'hôte ne confirme pas.
    func testUneSeuleQuestionParGeste() async throws {
        let m = try await modele()
        let envoyeur = m.maison(pour: salon).envoyeur
        let porte = SeanceAccessoire(id: "porte", entite: "lock.entree", envoyeur: envoyeur)
        porte.toucherAction(commande: "ouvrir", confirmer: true)
        XCTAssertNil(porte.confirmation.armee)
        for _ in 0..<400 where m.confirmation == nil { try await Task.sleep(for: .milliseconds(5)) }
        m.repondre(try XCTUnwrap(m.confirmation).id, accord: false)
        let lampe = SeanceAccessoire(id: "lampe", entite: "light.a", envoyeur: envoyeur)
        lampe.toucherAction(commande: "lampe", confirmer: true)
        XCTAssertEqual(lampe.confirmation.armee, "lampe")
        XCTAssertEqual(partis.adresses, [])
    }

    // MARK: Une seule fois (relevé 10)

    /// Une commande sans `domaines` envoie la même chose, quel que soit l'élément qui la cite : deux touchers, un envoi.
    func testUneCommandeOrdinaireNePartPasDeuxFoisPourDeuxElements() async throws {
        let m = try await modele()
        let p = partis!
        m.executeurCommande = { r in p.noter(r); try? await Task.sleep(for: .milliseconds(200)); return .success(()) }
        let un = Task { await m.lancerCommande(id: "relancer", pour: salon, entite: "light.a") }
        let deux = Task { await m.lancerCommande(id: "relancer", pour: salon, entite: "cover.store") }
        let verdicts = await [un.value, deux.value]
        XCTAssertEqual(verdicts.filter { $0 == .envoyee }.count, 1, "\(verdicts)")
        XCTAssertTrue(verdicts.contains(.echec(.dejaEnCours)), "\(verdicts)")
        XCTAssertEqual(partis.adresses.count, 1)
    }

    // MARK: L'accord d'avant (relevé 2)

    /// L'app se met à jour, le plugin approuvé n'a pas bougé : il reste en service et son accord note désormais les corps.
    func testUnPluginApprouveEtInchangeResteEnServiceEtSonFormatEstReleve() async throws {
        _ = try await modele()
        try vieillir()
        let m = try await modele()
        XCTAssertEqual(m.entrees.first?.approbation, .approuve)
        let accord = try XCTUnwrap(m.accord("maison"))
        XCTAssertEqual(accord.formatCapacites, CapacitesPlugin.formatCourant)
        XCTAssertEqual(accord.capacites, CapacitesPlugin(manifeste: try XCTUnwrap(m.entrees.first?.manifeste)).elements)
    }

    /// Un seul octet du corps change : l'accord n'est ni relevé ni en service, et la fiche dit que la commande a changé.
    func testUnCorpsChangeRedemandeUnAccordComplet() async throws {
        _ = try await modele()
        try banc.modifierManifeste("maison") { o in
            var c = o["commandes"] as? [[String: Any]] ?? []
            c[6]["corps"] = ["a": 2]
            o["commandes"] = c
        }
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              lecteur: { _, _, _, _ in .failure(.nonLancable("essai")) })
        await m.decouvrir()
        let e = try XCTUnwrap(m.entrees.first)
        guard case .suspendu = e.approbation else { return XCTFail("\(e.approbation)") }
        let ajouts = PlanApprobationPlugin.calculer(e).ajouts
        XCTAssertEqual(ajouts.count, 1, "\(ajouts)")
        XCTAssertTrue(ajouts.first?.contains("« relancer »") == true, "\(ajouts)")
    }

    /// Réécrit le registre comme l'app d'avant l'aurait écrit : format 3, sans l'empreinte des corps.
    private func vieillir() throws {
        var o = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: banc.registre)) as? [String: Any])
        var plugins = try XCTUnwrap(o["plugins"] as? [String: [String: Any]])
        let notees = try XCTUnwrap(plugins["maison"]?["capacites"] as? [String])
        XCTAssertTrue(notees.contains { $0.contains(" sha256:") })
        plugins["maison"]?["capacites"] = notees.filter { !$0.hasPrefix("defaut:") && !$0.hasPrefix("libelle:") }.map { $0.components(separatedBy: " sha256:")[0] }
        plugins["maison"]?["formatCapacites"] = 3
        o["plugins"] = plugins
        try JSONSerialization.data(withJSONObject: o).write(to: banc.registre)
    }
}
