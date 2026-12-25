import XCTest
import MonitorEngine
@testable import AtelierDashboard

// V1 §1.2 côté app : les JETONS d'un exemplaire (formulaire → trousseau), ce que le plan d'approbation en dit, et la
// preuve que la valeur n'est ni dans `exemplaires.json`, ni dans ce qu'un lecteur reçoit, ni dans une phrase.
//
// ⚠ Valeurs FICTIVES, trousseau de TEST : chaque modèle reçoit son propre `JetonsPlugin` dont le service est
// `fr.exemple.dashboard.test.…` (jamais le préfixe de production) ; chaque entrée posée est effacée au `tearDown`.

private let JETON = "jeton-fictif-0123456789abcdef"

extension BancPlugins {
    /// Un plugin de SCHÉMA 2, transport http, qui cite le jeton « jeton » dans son en-tête `Authorization`.
    @discardableResult
    func installerAvecJeton(_ id: String, url: String = "https://nas.local:8123/api",
                            reglages: [[String: Any]], hotes: Any = ["nas.local:8123"]) throws -> URL {
        let d = dossier(id)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let manifeste: [String: Any] = [
            "schema": 2, "id": id, "nom": id, "version": "1.0.0", "composant": "stat", "formes": ["small", "medium"],
            "transport": ["type": "http", "url": url, "entetes": ["Authorization": "Bearer {secret.jeton}"]],
            "relecture_s": 60, "actions_autorisees": [] as [Any], "reglages": reglages,
            "secrets": [["nom": "jeton", "libelle": "Jeton maison", "hotes": hotes]],
        ]
        let fichier = d.appendingPathComponent("plugin.json")
        try JSONSerialization.data(withJSONObject: manifeste, options: [.sortedKeys]).write(to: fichier, options: .atomic)
        return fichier
    }
}

@MainActor
final class JetonsModeleTests: XCTestCase {
    private var banc: BancPlugins!
    private var horloge: HorlogeDeTest!
    private var journal: JournalLectures!
    /// Un trousseau d'essai par test : service propre, jamais celui de production.
    private var trousseau: JetonsPlugin!
    private var poses: [(plugin: String, exemplaire: String)] = []

    private let reglages: [[String: Any]] = [["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true]]

    override func setUpWithError() throws {
        banc = try BancPlugins.creer()
        horloge = HorlogeDeTest()
        journal = JournalLectures()
        trousseau = JetonsPlugin(racine: "fr.exemple.dashboard.test.modele-\(UUID().uuidString).")
    }

    /// Les identifiants d'exemplaire que les tests de ce fichier peuvent créer : ceux dont le jeton est effacé au `tearDown`.
    private static let identifiantsPossibles = ["principal", "salon", "cave", "neuf"] + (1...9).map { "l\($0)" }

    override func tearDown() {
        // Tout ce que les tests ont pu poser part, quoi qu'il arrive (le dossier d'un test qui l'a verrouillé est rouvert).
        chmod(banc.racine.path, 0o700)
        for ex in Self.identifiantsPossibles {
            for nom in ["jeton", "autre"] { trousseau.effacer(plugin: "lampe", exemplaire: ex, nom: nom) }
        }
        banc.nettoyer()
    }

    private var fichierExemplaires: URL { banc.racine.appendingPathComponent("exemplaires.json") }

    private func modele() async -> ModelePlugins {
        let h = horloge!, j = journal!
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              horloge: { h.maintenant }, jetons: trousseau,
                              lecteur: { _, exemplaire, _, _ in
                                  j.noter(exemplaire)
                                  return .success(try! reponse(reponseJSON(epoch: h.epoch)))
                              })
        await m.decouvrir()
        return m
    }

    private func approuver(_ m: ModelePlugins, _ id: String) async throws {
        let vue = try XCTUnwrap(m.entrees.first { $0.pluginId == id }?.empreinte)
        await XCTAssertTrueAsync(await m.approuver(id, vue: vue, alerteEchec: false))
    }

    private func installerEtApprouver() async throws -> ModelePlugins {
        try banc.installerAvecJeton("lampe", reglages: reglages)
        let m = await modele()
        try await approuver(m, "lampe")
        return m
    }

    // MARK: - Le formulaire pose le jeton au trousseau, jamais au fichier

    func testUnJetonTapeVaAuTrousseauEtLeFichierNeLeVoitJamais() async throws {
        try TrousseauOuvert.exiger()
        let m = try await installerEtApprouver()
        let v = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon", "secret.jeton": JETON])
        let salon = try XCTUnwrap(v.exemplaire, "refus : \(v.refus)")

        XCTAssertTrue(trousseau.estPose(plugin: "lampe", exemplaire: salon.id, nom: "jeton"))
        XCTAssertEqual(m.jetonsPoses(plugin: "lampe", id: salon.id), ["jeton"])
        XCTAssertEqual(m.entree("lampe#\(salon.id)")?.etatExemplaire, .pret)
        // Le fichier garde le réglage, jamais le jeton, ni son nom de saisie.
        let ecrit = try String(contentsOf: fichierExemplaires, encoding: .utf8)
        XCTAssertTrue(ecrit.contains("light.salon"))
        XCTAssertFalse(ecrit.contains(JETON), "le jeton est dans exemplaires.json")
        XCTAssertFalse(ecrit.contains("secret"), "exemplaires.json cite un secret : \(ecrit)")
        // Ni l'exemplaire en mémoire, ni sa description, ni ce qu'on rend à la vue.
        XCTAssertFalse(String(describing: salon).contains(JETON))
        XCTAssertFalse(String(describing: v).contains(JETON))
    }

    func testUnJetonExigeEtAbsentEstRefuseEnPhraseEtRienNEstEcrit() async throws {
        let m = try await installerEtApprouver()
        let v = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon"])
        XCTAssertNil(v.exemplaire)
        XCTAssertEqual(v.refus.map(\.cle), ["secret.jeton"])
        XCTAssertEqual(v.refus.first?.phrase, "« Jeton maison » est obligatoire.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fichierExemplaires.path), "rien n'est écrit tant qu'un refus reste")
        XCTAssertTrue(m.exemplaires.tous.isEmpty)
    }

    func testUnJetonIllisibleEstRefuseSansEtreCiteNiPose() async throws {
        let m = try await installerEtApprouver()
        let v = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "x", "secret.jeton": "avec un espace"])
        XCTAssertNil(v.exemplaire)
        XCTAssertEqual(v.refus.map(\.cle), ["secret.jeton"])
        XCTAssertFalse(v.refus.map(\.phrase).joined().contains("avec un espace"), "la phrase cite ce qui a été collé")
        XCTAssertTrue(trousseau.nomsPoses(de: ExemplairePlugin(plugin: "lampe", id: "principal"), manifeste: try XCTUnwrap(m.entrees.first?.manifeste)).isEmpty)
        XCTAssertTrue(m.exemplaires.tous.isEmpty)
    }

    // MARK: - Le principal hérite d'un jeton déjà posé, un exemplaire neuf non

    func testLePrincipalHeriteDUnJetonDejaPoseMaisUnExemplaireNeufDoitLeDonner() async throws {
        try TrousseauOuvert.exiger()
        let m = try await installerEtApprouver()
        XCTAssertTrue(trousseau.poser(JETON, plugin: "lampe", exemplaire: "principal", nom: "jeton"))
        await m.decouvrir()

        let salon = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon"])
        XCTAssertEqual(salon.exemplaire?.id, ExemplairePlugin.principal, "refus : \(salon.refus)")
        // Le jeton du principal n'est PAS celui d'une cave : elle doit avoir le sien.
        let cave = m.ajouterExemplaire(plugin: "lampe", nom: "Cave", saisies: ["entite": "light.cave"])
        XCTAssertNil(cave.exemplaire)
        XCTAssertEqual(cave.refus.map(\.cle), ["secret.jeton"])
        XCTAssertFalse(trousseau.estPose(plugin: "lampe", exemplaire: "cave", nom: "jeton"))

        let cave2 = m.ajouterExemplaire(plugin: "lampe", nom: "Cave", saisies: ["entite": "light.cave", "secret.jeton": "autre-jeton-fictif"])
        XCTAssertEqual(cave2.exemplaire?.id, "cave", "refus : \(cave2.refus)")
        XCTAssertEqual(m.jetonsPoses(plugin: "lampe", id: "cave"), ["jeton"])
        XCTAssertEqual(m.jetonsPoses(plugin: "lampe", id: "principal"), ["jeton"])
    }

    // MARK: - Un ajout qui échoue ne laisse aucun jeton derrière lui

    func testUnAjoutRefuseApresLaPoseNeLaisseAucunJetonAuTrousseau() async throws {
        try TrousseauOuvert.exiger()
        let m = try await installerEtApprouver()
        for i in 1...ExemplairePlugin.maxParPlugin {
            let v = m.ajouterExemplaire(plugin: "lampe", nom: "L\(i)", saisies: ["entite": "e\(i)", "secret.jeton": "jeton-fictif-\(i)"])
            XCTAssertNotNil(v.exemplaire, "exemplaire \(i) : \(v.refus)")
        }
        // Le neuvième est refusé APRÈS que son jeton a été posé : il doit repartir.
        let attendu = try XCTUnwrap(ExemplairePlugin.depuisSaisie(
            manifeste: try XCTUnwrap(m.entrees.first?.manifeste), nom: "Neuf", saisies: ["entite": "x", "secret.jeton": "jeton-fictif-9"],
            id: nil, existants: Set(m.exemplaires.identifiants(plugin: "lampe")), jetonsPoses: []).exemplaire).id
        XCTAssertEqual(attendu, "neuf", "le témoin : le test cible bien l'identifiant qu'il nettoie")
        let neuf = m.ajouterExemplaire(plugin: "lampe", nom: "Neuf", saisies: ["entite": "x", "secret.jeton": "jeton-fictif-9"])
        XCTAssertNil(neuf.exemplaire)
        XCTAssertTrue(neuf.refus.first?.phrase.contains("Huit exemplaires") == true, "\(neuf.refus)")
        XCTAssertFalse(trousseau.estPose(plugin: "lampe", exemplaire: attendu, nom: "jeton"), "le jeton d'un ajout refusé est resté au trousseau")
    }

    func testUnFichierQuiNeSEcritPasNeLaisseAucunJetonAuTrousseau() async throws {
        let m = try await installerEtApprouver()
        // Le dossier est fermé en écriture : `exemplaires.json` ne peut pas être écrit, le jeton a pourtant déjà été posé.
        XCTAssertEqual(chmod(banc.racine.path, 0o500), 0)
        let v = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon", "secret.jeton": JETON])
        XCTAssertNil(v.exemplaire, "l'écriture aurait dû échouer")
        XCTAssertFalse(trousseau.estPose(plugin: "lampe", exemplaire: "principal", nom: "jeton"), "le jeton d'un exemplaire non enregistré est resté au trousseau")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fichierExemplaires.path))
    }

    // MARK: - Retoucher, effacer, retirer

    func testRetoucherSansSaisirGardeLeJetonEtEnSaisirUnLeRemplace() async throws {
        try TrousseauOuvert.exiger()
        let m = try await installerEtApprouver()
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon", "secret.jeton": JETON])
        // Une retouche sans jeton saisi : le jeton posé reste, l'exemplaire reste prêt.
        let sans = m.modifierExemplaire(plugin: "lampe", id: ExemplairePlugin.principal, nom: "Salon", saisies: ["entite": "light.salon2"])
        XCTAssertNotNil(sans.exemplaire, "refus : \(sans.refus)")
        XCTAssertEqual(m.jetonsPoses(plugin: "lampe", id: ExemplairePlugin.principal), ["jeton"])
        XCTAssertEqual(m.entree("lampe#principal")?.etatExemplaire, .pret)
        // Une retouche qui en saisit un illisible est refusée : l'ancien jeton n'est pas remplacé par une valeur qui ne marcherait pas.
        let mauvais = m.modifierExemplaire(plugin: "lampe", id: ExemplairePlugin.principal, nom: "Salon",
                                           saisies: ["entite": "light.salon2", "secret.jeton": "a b"])
        XCTAssertNil(mauvais.exemplaire)
        XCTAssertEqual(m.jetonsPoses(plugin: "lampe", id: ExemplairePlugin.principal), ["jeton"])
        // Un jeton saisi remplace le posé (toujours un seul, toujours « posé »).
        let nouveau = m.modifierExemplaire(plugin: "lampe", id: ExemplairePlugin.principal, nom: "Salon",
                                           saisies: ["entite": "light.salon2", "secret.jeton": "remplacant-fictif"])
        XCTAssertNotNil(nouveau.exemplaire, "refus : \(nouveau.refus)")
        XCTAssertEqual(m.jetonsPoses(plugin: "lampe", id: ExemplairePlugin.principal), ["jeton"])
        let ecrit = try String(contentsOf: fichierExemplaires, encoding: .utf8)
        XCTAssertFalse(ecrit.contains(JETON) || ecrit.contains("remplacant-fictif"))
    }

    func testEffacerUnJetonRendLExemplaireARegler() async throws {
        try TrousseauOuvert.exiger()
        let m = try await installerEtApprouver()
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon", "secret.jeton": JETON])
        XCTAssertEqual(m.entree("lampe#principal")?.etatExemplaire, .pret)
        m.effacerJeton(plugin: "lampe", id: ExemplairePlugin.principal, nom: "jeton")
        XCTAssertFalse(trousseau.estPose(plugin: "lampe", exemplaire: "principal", nom: "jeton"))
        XCTAssertEqual(m.entree("lampe#principal")?.etatExemplaire, .aRegler(["Jeton maison"]))
        XCTAssertEqual(m.entree("lampe#principal")?.estPosable, false, "un exemplaire sans son jeton ne prend pas de place au mur")
        // Un nom que le manifeste ne déclare pas n'efface rien : le trousseau de cet exemplaire n'est pas un espace où le
        // formulaire peut vider un compte qui n'est pas le sien.
        XCTAssertTrue(trousseau.poser("valeur-fictive-d-un-autre-compte", plugin: "lampe", exemplaire: "principal", nom: "autre"))
        m.effacerJeton(plugin: "lampe", id: ExemplairePlugin.principal, nom: "autre")
        XCTAssertTrue(trousseau.estPose(plugin: "lampe", exemplaire: "principal", nom: "autre"), "un compte non déclaré a été effacé")
    }

    func testUnRetraitQuiNeSEcritPasGardeLeJetonDeLExemplaire() async throws {
        try TrousseauOuvert.exiger()
        let m = try await installerEtApprouver()
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon", "secret.jeton": JETON])
        XCTAssertTrue(trousseau.estPose(plugin: "lampe", exemplaire: "principal", nom: "jeton"))
        // Le fichier ne peut plus s'écrire : l'exemplaire reste, et son jeton avec lui.
        XCTAssertEqual(chmod(banc.racine.path, 0o500), 0)
        XCTAssertFalse(m.retirerExemplaire(plugin: "lampe", id: ExemplairePlugin.principal))
        XCTAssertTrue(trousseau.estPose(plugin: "lampe", exemplaire: "principal", nom: "jeton"), "le jeton est parti alors que l'exemplaire reste")
        XCTAssertNotNil(m.exemplaires.tous.first { $0.cle == "lampe#principal" })
    }

    func testRetirerUnExemplaireEffaceSesJetonsEtGardeCeuxDesAutres() async throws {
        try TrousseauOuvert.exiger()
        let m = try await installerEtApprouver()
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon", "secret.jeton": JETON])
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Cave", saisies: ["entite": "light.cave", "secret.jeton": "jeton-cave-fictif"])
        XCTAssertTrue(trousseau.estPose(plugin: "lampe", exemplaire: "cave", nom: "jeton"))

        XCTAssertTrue(m.retirerExemplaire(plugin: "lampe", id: "cave"))
        XCTAssertFalse(trousseau.estPose(plugin: "lampe", exemplaire: "cave", nom: "jeton"), "le jeton d'un exemplaire retiré reste au trousseau")
        XCTAssertTrue(trousseau.estPose(plugin: "lampe", exemplaire: "principal", nom: "jeton"), "le retrait de la cave a emporté le jeton du salon")
        XCTAssertNil(m.avertissement, "un retrait dont le trousseau s'est vidé n'avertit de rien")
    }

    /// Re-revue Codex de 19e6b1d (A6) : un trousseau qui refuse de se vider ne doit pas laisser annoncer un retrait net.
    func testUnRetraitDontLeTrousseauNeSeVidePasLeDitSansBloquerLeRetrait() async throws {
        try TrousseauOuvert.exiger()
        let racine = "fr.exemple.dashboard.test.modele-refus-\(UUID().uuidString)."
        trousseau = JetonsPlugin(racine: racine, viderService: { _ in false })
        // Le faux trousseau ne vide rien : ce que le test pose au vrai trousseau d'essai s'efface à la main, après.
        let nettoyeur = JetonsPlugin(racine: racine)
        defer { for id in ["principal", "cave"] { nettoyeur.effacer(plugin: "lampe", exemplaire: id, nom: "jeton") } }
        let m = try await installerEtApprouver()
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon", "secret.jeton": JETON])
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Cave", saisies: ["entite": "light.cave", "secret.jeton": "jeton-cave-fictif"])
        XCTAssertTrue(nettoyeur.estPose(plugin: "lampe", exemplaire: "cave", nom: "jeton"), "le décor : le jeton de la cave est au trousseau")
        XCTAssertNil(m.avertissement)

        XCTAssertTrue(m.retirerExemplaire(plugin: "lampe", id: "cave"), "le retrait n'est pas bloqué par le trousseau")
        XCTAssertNil(m.exemplaires.tous.first { $0.cle == "lampe#cave" }, "l'exemplaire est bien retiré")
        let phrase = try XCTUnwrap(m.avertissement, "le trousseau a gardé des jetons et personne ne le dit")
        XCTAssertTrue(phrase.contains("n'ont pas pu être effacés du trousseau"), phrase)
        XCTAssertFalse(phrase.contains("jeton-cave-fictif"), "la phrase ne porte jamais une valeur")
    }

    // MARK: - Ce que reçoit le lecteur

    func testLeLecteurNeRecoitQueLesReglagesJamaisLeJeton() async throws {
        try TrousseauOuvert.exiger()
        let m = try await installerEtApprouver()
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon", "secret.jeton": JETON])
        await m.lire(["lampe#principal"])
        let lus = journal.de("lampe#principal")
        XCTAssertFalse(lus.isEmpty, "le témoin : l'exemplaire est bien lu")
        for e in lus {
            XCTAssertEqual(e.valeurs, ["entite": .texte("light.salon")])
            XCTAssertFalse(String(describing: e).contains(JETON))
        }
    }

    // MARK: - Ce que dit le formulaire

    private func manifeste(hotes: Any) async throws -> ManifestePlugin {
        try banc.installerAvecJeton("lampe", reglages: [
            ["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true],
            ["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": false],
        ], hotes: hotes)
        let m = await modele()
        return try XCTUnwrap(m.entrees.first?.manifeste)
    }

    func testLeChampDuJetonDitSiIlEstPoseOuTapeEtOuIlPartira() async throws {
        let m = try await manifeste(hotes: ["nas.local:8123"])
        var brouillon = BrouillonExemplaire(plugin: "lampe")
        let vide = try XCTUnwrap(PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: brouillon, poses: []).first)
        XCTAssertEqual(vide.nom, "jeton"); XCTAssertEqual(vide.cle, "secret.jeton"); XCTAssertEqual(vide.libelle, "Jeton maison")
        XCTAssertFalse(vide.pose); XCTAssertFalse(vide.saisi); XCTAssertTrue(vide.requis)
        XCTAssertEqual(vide.destination, "Ne part que vers « nas.local:8123 » et nulle part ailleurs.")

        brouillon.saisies["secret.jeton"] = JETON
        let tape = try XCTUnwrap(PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: brouillon, poses: ["jeton"]).first)
        XCTAssertTrue(tape.pose && tape.saisi)
        // Le champ ne rend JAMAIS la valeur : ni dans ses chaînes, ni dans sa description.
        XCTAssertFalse(String(describing: tape).contains(JETON))
    }

    func testLeJetonLieAUneAdresseMontreLeSiteQueLaPersonneVientDEcrire() async throws {
        let m = try await manifeste(hotes: "adresse:serveur")
        var brouillon = BrouillonExemplaire(plugin: "lampe")
        let avant = try XCTUnwrap(PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: brouillon, poses: []).first)
        XCTAssertTrue(avant.destination.contains("Serveur") && avant.destination.hasPrefix("Ne partira que vers"), avant.destination)
        brouillon.saisies["serveur"] = "ha.local:8123"
        let apres = try XCTUnwrap(PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: brouillon, poses: []).first)
        XCTAssertTrue(apres.destination.contains("ha.local:8123"), apres.destination)
        XCTAssertTrue(apres.destination.hasSuffix("et nulle part ailleurs."), apres.destination)
    }

    func testLeRefusDuJetonSeLitSousSonChampEtNeCitePasLaValeur() async throws {
        let m = try await manifeste(hotes: ["nas.local:8123"])
        var brouillon = BrouillonExemplaire(plugin: "lampe", saisies: ["secret.jeton": "a b"])
        brouillon.refus = [RefusSaisie(cle: "secret.jeton", phrase: "« Jeton maison » ne peut pas contenir d'espace.")]
        let champ = try XCTUnwrap(PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: brouillon, poses: []).first)
        XCTAssertEqual(champ.refus, "« Jeton maison » ne peut pas contenir d'espace.")
    }
}

// MARK: - L'écran d'approbation

final class PlanApprobationJetonsTests: XCTestCase {

    private func manifeste(url: String, hotes: Any, entetes: [String: String] = ["Authorization": "Bearer {secret.jeton}"]) throws -> ManifestePlugin {
        let o: [String: Any] = [
            "schema": 2, "id": "lampe", "nom": "Lampe", "version": "1.0.0", "composant": "stat", "formes": ["small"],
            "transport": ["type": "http", "url": url, "entetes": entetes],
            "reglages": [["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": false]],
            "secrets": [["nom": "jeton", "libelle": "Jeton maison", "hotes": hotes]],
        ]
        return try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
    }

    func testLEcranNommeLeJetonSesSitesSonEnteteEtNeDitRienDeSaValeur() throws {
        let m = try manifeste(url: "https://nas.local:8123/api", hotes: ["nas.local:8123", "ha.local:8123"])
        let lignes = PlanApprobationPlugin.jetons(m)
        XCTAssertEqual(lignes.count, 2, "\(lignes)")
        XCTAssertTrue(lignes[0].contains("Jeton maison") && lignes[0].contains("nom : jeton"), lignes[0])
        XCTAssertTrue(lignes[0].contains("« nas.local:8123 »") && lignes[0].contains("« ha.local:8123 »"), lignes[0])
        XCTAssertTrue(lignes[0].contains("trousseau") && lignes[0].contains("Le plugin ne le voit jamais"), lignes[0])
        XCTAssertTrue(lignes[1].contains("Authorization"), lignes[1])
        XCTAssertFalse(lignes.contains { $0.contains("http, sans chiffrement") }, "https : pas de mise en garde")
    }

    func testUneRequeteEnHttpClairPrevientQueLeJetonCirculeraitEnClair() throws {
        let m = try manifeste(url: "http://nas.local:8123/api", hotes: ["nas.local:8123"])
        let lignes = PlanApprobationPlugin.jetons(m)
        XCTAssertTrue(lignes.contains { $0.contains("http, sans chiffrement") && $0.contains("en clair") }, "\(lignes)")
    }

    func testUnJetonLieAUneAdresseDitQueLeSiteSeraChoisiParExemplaire() throws {
        let m = try manifeste(url: "https://nas.local:8123/api", hotes: "adresse:serveur")
        let lignes = PlanApprobationPlugin.jetons(m)
        XCTAssertTrue(lignes[0].contains("le site que tu écriras pour chaque exemplaire") && lignes[0].contains("Serveur"), lignes[0])
    }

    func testUnPluginSansJetonNAjouteRienALEcran() throws {
        let o: [String: Any] = ["schema": 2, "id": "lampe", "nom": "Lampe", "version": "1.0.0", "composant": "stat", "formes": ["small"],
                                "transport": ["type": "http", "url": "https://nas.local:8123/api"]]
        let m = try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
        XCTAssertTrue(PlanApprobationPlugin.jetons(m).isEmpty)
    }
}
