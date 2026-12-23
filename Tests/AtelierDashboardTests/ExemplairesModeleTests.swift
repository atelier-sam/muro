import XCTest
import MonitorEngine
@testable import AtelierDashboard

// V1 §1.1 : le fichier des exemplaires (`exemplaires.json`) et le modèle qui les porte. Tout se joue dans un dossier
// jetable avec un VRAI registre d'approbations et un lecteur FICTIF qui note ce qu'on lui demande de lire : jamais
// un plugin de la personne, jamais son `exemplaires.json`.

// MARK: - Le fichier

final class MagasinExemplairesTests: XCTestCase {
    private var dossier: URL!
    private var magasin: MagasinExemplaires { MagasinExemplaires(fichier: dossier.appendingPathComponent("exemplaires.json")) }

    override func setUpWithError() throws {
        dossier = FileManager.default.temporaryDirectory.appendingPathComponent("exemplaires-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dossier) }

    private func ex(_ plugin: String = "lampe", _ id: String, valeurs: [String: ValeurReglage] = [:]) -> ExemplairePlugin {
        ExemplairePlugin(plugin: plugin, id: id, nom: id.capitalized, valeurs: valeurs)
    }

    func testAbsentPuisUnAllerRetourQuiGardeLesValeursTypees() throws {
        XCTAssertEqual(magasin.lire(), .absent)
        let liste = [ex(id: "salon", valeurs: ["serveur": .texte("nas.local:8123"), "seuil": .nombre(2.5), "actif": .booleen(true)]),
                     ex(id: "cave")]
        try magasin.ecrire(liste)
        XCTAssertEqual(magasin.lire(), .lu(liste, avertissements: []))
    }

    private func ex(id: String, valeurs: [String: ValeurReglage] = [:]) -> ExemplairePlugin { ex("lampe", id, valeurs: valeurs) }

    func testLeFichierPorteSaVersionEtResteLisible() throws {
        try magasin.ecrire([ex(id: "salon", valeurs: ["entite": .texte("light.salon")])])
        let texte = try String(contentsOf: magasin.fichier, encoding: .utf8)
        XCTAssertTrue(texte.contains("\"version\" : 1"), texte)
        XCTAssertTrue(texte.contains("\"plugin\" : \"lampe\""), texte)
        XCTAssertTrue(texte.contains("light.salon"))
    }

    func testUneVersionPlusRecenteOuIllisibleNEstPasDevinee() throws {
        for (brut, extrait) in [(#"{"version":2,"exemplaires":[]}"#, "version 2"), ("{ cassé", "objet JSON"),
                                (#"{"exemplaires":[]}"#, "version"), (#"{"version":1}"#, "exemplaires"), ("[]", "objet JSON")] {
            try Data(brut.utf8).write(to: magasin.fichier)
            guard case .illisible(let raison) = magasin.lire() else { XCTFail("« \(brut) » aurait dû être illisible"); continue }
            XCTAssertTrue(raison.contains(extrait), "« \(brut) » : \(raison)")
        }
    }

    func testUnExemplaireMalEcritNeDefaitPasLesAutres() throws {
        try Data(#"""
        {"version":1,"exemplaires":[
          {"plugin":"lampe","id":"salon","nom":"Salon","valeurs":{}},
          {"plugin":"lampe","id":"Bad Id","nom":"x","valeurs":{}},
          {"plugin":"lampe","id":"salon","nom":"Doublon","valeurs":{}},
          {"plugin":"../x","id":"a","nom":"x","valeurs":{}},
          {"plugin":"lampe","nom":"sans id"},
          "pas un objet",
          {"plugin":"lampe","id":"cave","nom":"Cave","valeurs":{"seuil":3}}]}
        """#.utf8).write(to: magasin.fichier)
        guard case .lu(let lus, let phrases) = magasin.lire() else { return XCTFail("illisible") }
        XCTAssertEqual(lus.map(\.cle), ["lampe#salon", "lampe#cave"])
        XCTAssertEqual(lus.last?.valeurs, ["seuil": .nombre(3)])
        XCTAssertEqual(phrases.count, 5, "chaque exemplaire laissé de côté est dit : \(phrases)")
        XCTAssertTrue(phrases.contains { $0.contains("deux fois") })
    }

    func testPasPlusDeHuitExemplairesParPlugin() throws {
        let objets = (1...10).map { #"{"plugin":"lampe","id":"e\#($0)","nom":"E","valeurs":{}}"# }.joined(separator: ",")
        try Data(#"{"version":1,"exemplaires":[\#(objets)]}"#.utf8).write(to: magasin.fichier)
        guard case .lu(let lus, let phrases) = magasin.lire() else { return XCTFail("illisible") }
        XCTAssertEqual(lus.count, ExemplairePlugin.maxParPlugin)
        XCTAssertEqual(phrases.count, 2)
    }

    func testLEcritureEstAtomiqueEtGardeLAncienFichierQuandOnLeDemande() throws {
        try magasin.ecrire([ex(id: "a")])
        let avant = try Data(contentsOf: magasin.fichier)
        try magasin.ecrire([ex(id: "b")], copierAvant: magasin.fichierAvantReparation)
        XCTAssertEqual(try Data(contentsOf: magasin.fichierAvantReparation), avant)
        XCTAssertEqual(magasin.lire(), .lu([ex(id: "b")], avertissements: []))
        let restes = try FileManager.default.contentsOfDirectory(atPath: dossier.path).filter { $0.contains(".tmp") || $0.hasPrefix(".") }
        XCTAssertTrue(restes.isEmpty, "aucun fichier temporaire ne reste : \(restes)")
    }
}

final class ListeExemplairesTests: XCTestCase {
    private func ex(_ plugin: String, _ id: String) -> ExemplairePlugin { ExemplairePlugin(plugin: plugin, id: id, nom: id) }
    private func ex(_ id: String) -> ExemplairePlugin { ex("lampe", id) }

    func testAjouterRemplacerRetirer() throws {
        var l = ListeExemplaires()
        try l.ajouter(ex("salon"))
        try l.ajouter(ex("cave"))
        try l.ajouter(ex("autre", "salon"))
        XCTAssertEqual(l.de(plugin: "lampe").map(\.id), ["salon", "cave"])
        XCTAssertEqual(l.identifiants(plugin: "lampe"), ["salon", "cave"])
        XCTAssertThrowsError(try l.ajouter(ex("salon"))) { XCTAssertEqual($0 as? ListeExemplaires.Refus, .dejaPris) }
        var retouche = ex("salon"); retouche.nom = "Salon bis"
        try l.remplacer(retouche)
        XCTAssertEqual(l.de(plugin: "lampe").first?.nom, "Salon bis")
        XCTAssertEqual(l.de(plugin: "lampe").count, 2, "remplacer ne duplique pas")
        try l.remplacer(ex("grenier"))
        XCTAssertEqual(l.de(plugin: "lampe").map(\.id), ["salon", "cave", "grenier"], "remplacer ajoute un exemplaire inconnu (le principal réglé la première fois)")
        XCTAssertTrue(l.retirer(plugin: "lampe", id: "cave"))
        XCTAssertFalse(l.retirer(plugin: "lampe", id: "cave"))
        XCTAssertEqual(l.de(plugin: "autre").count, 1, "retirer ne touche pas un autre plugin au même identifiant")
    }

    func testHuitExemplairesAuPlus() throws {
        var l = ListeExemplaires()
        for i in 1...ExemplairePlugin.maxParPlugin { try l.ajouter(ex("e\(i)")) }
        XCTAssertThrowsError(try l.ajouter(ex("e9"))) { XCTAssertEqual($0 as? ListeExemplaires.Refus, .tropNombreux) }
        // Témoin : un autre plugin a SES huit.
        XCTAssertNoThrow(try l.ajouter(ex("autre", "e1")))
    }
}

// MARK: - Le modèle

/// Ce que le faux lecteur a été prié de lire.
final class JournalLectures: @unchecked Sendable {
    private let verrou = NSLock()
    private var appels: [ExemplairePlugin] = []
    func noter(_ e: ExemplairePlugin) { verrou.withLock { appels.append(e) } }
    var tous: [ExemplairePlugin] { verrou.withLock { appels } }
    func de(_ cle: String) -> [ExemplairePlugin] { tous.filter { $0.cle == cle } }
}

extension BancPlugins {
    /// Un plugin de SCHÉMA 2 : transport « fichier », réglages donnés.
    @discardableResult
    func installerV2(_ id: String, reglages: [[String: Any]], formes: [String] = ["small", "medium"]) throws -> URL {
        let d = dossier(id)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let manifeste: [String: Any] = [
            "schema": 2, "id": id, "nom": id, "version": "1.0.0", "composant": "stat", "formes": formes,
            "transport": ["type": "file", "chemin": "{dossier}/etat.json"], "relecture_s": 60,
            "actions_autorisees": [] as [Any], "reglages": reglages,
        ]
        let url = d.appendingPathComponent("plugin.json")
        try JSONSerialization.data(withJSONObject: manifeste, options: [.sortedKeys]).write(to: url, options: .atomic)
        return url
    }
}

@MainActor
final class ExemplairesModeleTests: XCTestCase {
    private var banc: BancPlugins!
    private var horloge: HorlogeDeTest!
    private var journal: JournalLectures!

    private let reglages: [[String: Any]] = [
        ["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true],
        ["cle": "seuil", "type": "nombre", "libelle": "Seuil", "requis": false],
    ]

    override func setUpWithError() throws {
        banc = try BancPlugins.creer()
        horloge = HorlogeDeTest()
        journal = JournalLectures()
    }
    override func tearDown() { banc.nettoyer() }

    private var fichierExemplaires: URL { banc.racine.appendingPathComponent("exemplaires.json") }

    /// Un modèle sur le banc, dont le lecteur note chaque exemplaire lu et rend une réponse fraîche.
    private func modele() async -> ModelePlugins {
        let h = horloge!, j = journal!
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              horloge: { h.maintenant },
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

    func testUnPluginQuiExigeUnReglageEstAReglerEtNEstNiLuNiPosable() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        let m = await modele()
        try await approuver(m, "lampe")
        let e = try XCTUnwrap(m.entrees.first)
        XCTAssertEqual(e.exemplaire.id, ExemplairePlugin.principal)
        XCTAssertEqual(e.etatExemplaire, .aRegler(["Entité"]))
        XCTAssertFalse(e.estPosable, "un exemplaire à régler ne demande pas de place au mur")
        await m.lire(["lampe"])
        XCTAssertTrue(journal.tous.isEmpty, "rien n'est lancé tant qu'un réglage exigé manque")
    }

    func testLePremierExemplaireVaAuPrincipalEtLesSuivantsAuNomDuFormulaire() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        let m = await modele()
        try await approuver(m, "lampe")

        let v1 = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon"])
        let salon = try XCTUnwrap(v1.exemplaire, "refus : \(v1.refus)")
        XCTAssertEqual(salon.id, ExemplairePlugin.principal, "un plugin à régler : le premier exemplaire prend la place « principal » de la version 1")
        XCTAssertEqual(m.entrees.map(\.id), ["lampe#principal"])

        let v2 = m.ajouterExemplaire(plugin: "lampe", nom: "Cave", saisies: ["entite": "light.cave", "seuil": "3"])
        XCTAssertEqual(v2.exemplaire?.id, "cave", "refus : \(v2.refus)")
        XCTAssertEqual(Set(m.entrees.map(\.id)), ["lampe#principal", "lampe#cave"])
        XCTAssertEqual(Set(m.entrees.map(\.ref)), [.pluginPrincipal("lampe"), .plugin("lampe", exemplaire: "cave")])
        XCTAssertTrue(m.entrees.allSatisfy { $0.estPosable })
        // Le nom de l'exemplaire est dans le titre des cartes du mur, le premier compris : deux lampes ne se confondent pas.
        XCTAssertEqual(m.entree("lampe#cave")?.nomComplet, "lampe · Cave")
        XCTAssertEqual(m.entree("lampe#principal")?.nomComplet, "lampe · Salon")
    }

    func testUnPluginSansExemplaireNommeGardeSonTitreDAvant() async throws {
        try banc.installer("vieux")
        try banc.installerV2("lampe", reglages: reglages)
        let m = await modele()
        try await approuver(m, "vieux")
        try await approuver(m, "lampe")
        // Schéma 1 : l'exemplaire est virtuel, sans nom : le titre est celui du plugin, comme en version 1.
        XCTAssertEqual(m.entree("vieux#principal")?.nomComplet, "vieux")
        // Schéma 2 jamais réglé : même chose, rien n'est inventé.
        XCTAssertEqual(m.entree("lampe#principal")?.nomComplet, "lampe")
    }

    func testChaqueExemplaireEstLuAvecSesValeursEtLeFichierNePorteQueDesReglages() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        let m = await modele()
        try await approuver(m, "lampe")
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon"])
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Cave", saisies: ["entite": "light.cave", "seuil": "3"])
        await m.lire(["lampe"])
        let lus = journal.tous
        XCTAssertEqual(Set(lus.map(\.cle)), ["lampe#principal", "lampe#cave"])
        XCTAssertEqual(journal.de("lampe#cave").last?.valeurs, ["entite": .texte("light.cave"), "seuil": .nombre(3)])
        XCTAssertEqual(journal.de("lampe#principal").last?.valeurs, ["entite": .texte("light.salon")])
        // Un exemplaire lu ne porte que ses réglages : le fichier est lisible et ne contient rien d'autre.
        let ecrit = try String(contentsOf: fichierExemplaires, encoding: .utf8)
        for attendu in ["light.salon", "light.cave", "\"version\" : 1"] { XCTAssertTrue(ecrit.contains(attendu), attendu) }
    }

    func testUneSaisieRefuseeNEcritRienEtDitTousSesRefus() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        let m = await modele()
        try await approuver(m, "lampe")
        let v = m.ajouterExemplaire(plugin: "lampe", nom: "", saisies: ["seuil": "beaucoup"])
        XCTAssertNil(v.exemplaire)
        XCTAssertEqual(Set(v.refus.map(\.cle)), [nil, "seuil", "entite"], "le nom, le nombre illisible et l'entité obligatoire manquante")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fichierExemplaires.path), "rien n'est écrit tant qu'un refus reste")
        XCTAssertEqual(m.exemplaires.tous.count, 0)
    }

    func testRetoucherUnExemplaireLeRelitEtLeRetirerLeFaitDisparaitre() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        let m = await modele()
        try await approuver(m, "lampe")
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon"])
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Cave", saisies: ["entite": "light.cave"])
        let v = m.modifierExemplaire(plugin: "lampe", id: "cave", nom: "Cave voûtée", saisies: ["entite": "light.cave2"])
        XCTAssertEqual(v.exemplaire?.id, "cave", "l'identifiant ne change pas : sa place sur le mur le suit")
        XCTAssertEqual(m.entree("lampe#cave")?.exemplaire.nom, "Cave voûtée")
        XCTAssertEqual(m.entree("lampe#cave")?.exemplaire.valeurs["entite"], .texte("light.cave2"))

        XCTAssertTrue(m.retirerExemplaire(plugin: "lampe", id: "cave"))
        XCTAssertNil(m.entree("lampe#cave"))
        XCTAssertFalse(m.retirerExemplaire(plugin: "lampe", id: "cave"))
        XCTAssertEqual(m.entrees.map(\.id), ["lampe#principal"])
    }

    func testPasPlusDeHuitExemplairesEtLeNeuviemeEstRefuseEnPhrase() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        let m = await modele()
        try await approuver(m, "lampe")
        for i in 1...ExemplairePlugin.maxParPlugin {
            let v = m.ajouterExemplaire(plugin: "lampe", nom: "L\(i)", saisies: ["entite": "e\(i)"])
            XCTAssertNotNil(v.exemplaire, "exemplaire \(i) : \(v.refus)")
        }
        let neuf = m.ajouterExemplaire(plugin: "lampe", nom: "Un de trop", saisies: ["entite": "x"])
        XCTAssertNil(neuf.exemplaire)
        XCTAssertTrue(neuf.refus.first?.phrase.contains("Huit exemplaires") == true, "\(neuf.refus)")
    }

    func testLesExemplairesSurvivent() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        let m = await modele()
        try await approuver(m, "lampe")
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "light.salon"])
        let m2 = await modele()
        XCTAssertEqual(m2.exemplaires.tous.map(\.cle), ["lampe#principal"])
        XCTAssertEqual(m2.entrees.map(\.id), ["lampe#principal"])
        XCTAssertEqual(m2.entrees.first?.etatExemplaire, .pret)
    }

    func testUnFichierIllisibleEstDitEtGardeAvantLaPremiereEcriture() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        try Data("{ cassé".utf8).write(to: fichierExemplaires)
        let m = await modele()
        XCTAssertTrue(m.avertissementExemplaires?.contains("illisible") == true, m.avertissementExemplaires ?? "nil")
        XCTAssertTrue(m.exemplaires.tous.isEmpty)
        try await approuver(m, "lampe")
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "x"])
        XCTAssertEqual(try String(contentsOf: fichierExemplaires.appendingPathExtension("illisible"), encoding: .utf8), "{ cassé",
                       "le fichier illisible est gardé tel quel avant d'être écrasé")
    }

    func testUnPluginDeSchema1NeSeRegleJamais() async throws {
        try banc.installer("vieux")
        let m = await modele()
        let v = m.ajouterExemplaire(plugin: "vieux", nom: "Salon", saisies: [:])
        XCTAssertNil(v.exemplaire)
        XCTAssertTrue(v.refus.first?.phrase.contains("pas de réglages") == true)
        XCTAssertEqual(m.entrees.map(\.id), ["vieux#principal"], "il garde son unique entrée, comme en version 1")
    }

    func testUneRetouchePendantUneLectureNeLaisseJamaisUneLectureAvecLesAnciennesValeurs() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        let m = await modele()
        try await approuver(m, "lampe")
        _ = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "avant"])
        await m.lire(["lampe#principal"])
        _ = m.modifierExemplaire(plugin: "lampe", id: ExemplairePlugin.principal, nom: "Salon", saisies: ["entite": "apres"])
        XCTAssertEqual(m.entree("lampe#principal")?.lecture.echec, nil)
        // La retouche relit tout de suite (tâche lancée) : la dernière lecture notée porte les nouvelles valeurs.
        for _ in 0..<200 where journal.de("lampe#principal").last?.valeurs["entite"] != .texte("apres") {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(journal.de("lampe#principal").last?.valeurs["entite"], .texte("apres"))
    }
}
