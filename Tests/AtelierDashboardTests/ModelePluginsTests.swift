import XCTest
import MonitorEngine
@testable import AtelierDashboard

// Le modèle des plugins : découverte, approbation, lecture, fraîcheur, actions. Lecteur FAUX pour compter ce qui est
// lancé ; vrai registre et vrais dossiers dans un répertoire jetable.

/// Compte les lectures et rend la réponse du moment. `@unchecked Sendable` : le verrou protège l'état.
private final class LecteurFaux: @unchecked Sendable {
    private let verrou = NSLock()
    private var _appels: [String] = []
    var reponse: @Sendable (String) -> Result<ReponsePlugin, EchecLecturePlugin> = { _ in .failure(.sortieVide) }
    var appels: [String] { verrou.withLock { _appels } }
    func lire(_ p: PluginDecouvert) -> Result<ReponsePlugin, EchecLecturePlugin> {
        verrou.withLock { _appels.append(p.id) }
        return reponse(p.id)
    }
}

@MainActor
final class ModelePluginsTests: XCTestCase {

    private var banc: BancPlugins!
    private var horloge: HorlogeDeTest!
    private var faux: LecteurFaux!

    override func setUpWithError() throws {
        banc = try BancPlugins.creer()
        horloge = HorlogeDeTest()
        faux = LecteurFaux()
    }

    override func tearDown() { banc.nettoyer() }

    /// Un modèle qui a DÉJÀ découvert le dossier : `init` ne découvre plus rien (la découverte hache des fichiers,
    /// elle ne tourne pas sur le fil principal), c'est `decouvrir()` qui publie.
    private func modele() async -> ModelePlugins {
        let lecteur = faux!
        let h = horloge!
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              horloge: { h.maintenant },
                              lecteur: { plugin, _, _, _ in lecteur.lire(plugin) })
        await m.decouvrir()
        return m
    }

    private func repond(_ id: String, statut: String = "ok") {
        let h = horloge!
        faux.reponse = { _ in
            .success(try! reponse(reponseJSON(epoch: h.epoch, statut: statut)))
        }
    }

    /// Les modules que le mur recevrait de ce modèle.
    private func modulesDuMur(_ m: ModelePlugins) -> [any WidgetModule] {
        RegistreWidgets.modules(plugins: m.entrees, modele: m, maintenant: horloge.maintenant)
    }

    // MARK: Jamais approuvé, jamais lu

    func testUnPluginJamaisApprouveNEstNiLuNiMontre() async throws {
        try banc.installer("sonde")
        let m = await modele()
        XCTAssertEqual(m.entrees.map(\.id), ["sonde#principal"])
        XCTAssertEqual(m.entrees[0].approbation, .nonApprouve)
        await m.lireCeuxQuiSontDus()
        await m.lire(["sonde"])
        XCTAssertEqual(faux.appels, [], "un plugin jamais approuvé est lu, même pour essayer")
        XCTAssertNil(m.entrees[0].presentation(maintenant: horloge.maintenant))
        XCTAssertTrue(modulesDuMur(m).allSatisfy { $0.ref != .pluginPrincipal("sonde") })
    }

    func testApprouverPuisLireEstLeTemoinPositif() async throws {
        try banc.installer("sonde")
        repond("sonde")
        let m = await modele()
        let vue = try XCTUnwrap(m.entrees[0].empreinte)
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: vue))
        XCTAssertEqual(m.entrees[0].approbation, .approuve)
        await m.lire(["sonde"])
        XCTAssertFalse(faux.appels.isEmpty, "approuvé, il doit être lu")
        XCTAssertTrue(faux.appels.allSatisfy { $0 == "sonde" })
        let p = try XCTUnwrap(m.entrees[0].presentation(maintenant: horloge.maintenant))
        guard case .donnees(let r) = p.affichage else { return XCTFail("attendu des données fraîches, obtenu \(p.affichage)") }
        XCTAssertEqual(r.statut, .ok)
        XCTAssertTrue(modulesDuMur(m).contains { $0.ref == .pluginPrincipal("sonde") })
    }

    func testApprouverCeQueLaPersonneAVuEtRienDAutre() async throws {
        try banc.installer("sonde", version: "1.0.1")
        let m = await modele()
        let vue = try XCTUnwrap(m.entrees[0].empreinte)
        // Le plugin change pendant que la personne lit l'écran d'approbation.
        try banc.modifierManifeste("sonde") { $0["version"] = "2.0.1" }
        await XCTAssertFalseAsync(await m.approuver("sonde", vue: vue), "approuvé sur une empreinte que la personne n'a pas vue")
        XCTAssertEqual(m.entree("sonde")?.approbation, .nonApprouve)
        XCTAssertNotNil(m.avertissement, "la fenêtre doit dire que le plugin a changé")
        // Témoin positif : avec l'empreinte courante, l'accord passe.
        let courante = try XCTUnwrap(m.entree("sonde")?.empreinte)
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: courante))
    }

    // MARK: Suspendu

    func testUnManifesteModifieSuspendLePluginEtRienNEstLu() async throws {
        try banc.installer("sonde")
        repond("sonde")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        await m.lire(["sonde"])
        let avant = faux.appels.count
        XCTAssertNotNil(m.entree("sonde")?.presentation(maintenant: horloge.maintenant))

        try banc.modifierManifeste("sonde") { $0["version"] = "1.1.0" }
        await m.decouvrir()
        guard case .suspendu(let changements)? = m.entree("sonde")?.approbation else {
            return XCTFail("attendu suspendu, obtenu \(String(describing: m.entree("sonde")?.approbation))")
        }
        // V1.9 : l'approbation a noté la version, le changement la nomme avant le manifeste.
        XCTAssertEqual(changements, [.versionChangee(de: "1.0.0", a: "1.1.0"), .manifeste])
        horloge.avancer(3600)
        await m.lireCeuxQuiSontDus()
        await m.lire(["sonde"])
        XCTAssertEqual(faux.appels.count, avant, "un plugin suspendu a été lu")
        XCTAssertNil(m.entree("sonde")?.presentation(maintenant: horloge.maintenant), "un plugin suspendu reste sur le mur")
        XCTAssertTrue(modulesDuMur(m).allSatisfy { $0.ref != .pluginPrincipal("sonde") })
    }

    // MARK: V1.9 : l'approbation lie (id, version, SHA-256)

    func testUneApprobationNoteLaVersionEtLesCapacitesDuManifeste() async throws {
        try banc.installer("sonde")
        repond("sonde")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        let e = try XCTUnwrap(ApprobationsPlugins(url: banc.registre).enregistrement("sonde"))
        XCTAssertEqual(e.version, "1.0.0", "le modèle doit donner la version du manifeste approuvé au registre")
        XCTAssertFalse(try XCTUnwrap(e.capacites).isEmpty, "le modèle doit donner les capacités du manifeste approuvé")
    }

    func testUneVersionPlusAncienneNeSApprouvePasSansLeGesteExplicite() async throws {
        try banc.installer("sonde")
        repond("sonde")
        try banc.modifierManifeste("sonde") { $0["version"] = "2.0.0" }
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))

        try banc.modifierManifeste("sonde") { $0["version"] = "1.0.0" }
        await m.decouvrir()
        let vue = try XCTUnwrap(m.entree("sonde")?.empreinte)
        // Sans le geste : refusé, rien n'est écrit, la phrase dit les deux numéros.
        await XCTAssertFalseAsync(await m.approuver("sonde", vue: vue))
        XCTAssertTrue(m.avertissement?.contains("2.0.0") == true && m.avertissement?.contains("1.0.0") == true, m.avertissement ?? "(rien)")
        XCTAssertEqual(ApprobationsPlugins(url: banc.registre).enregistrement("sonde")?.version, "2.0.0")
        guard case .suspendu? = m.entree("sonde")?.approbation else { return XCTFail("la descente refusée a levé la suspension") }
        // Avec le geste : approuvé, et noté tel qu'il est.
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: vue, accepterDescente: true))
        XCTAssertEqual(ApprobationsPlugins(url: banc.registre).enregistrement("sonde")?.version, "1.0.0")
        XCTAssertEqual(m.entree("sonde")?.approbation, .approuve)
        XCTAssertNil(m.avertissement)
    }

    func testUneLectureCommenceeAvantUnChangementNeCompteJamais() async throws {
        try banc.installer("sonde")
        let barriere = Barriere()
        let h = horloge!
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              horloge: { h.maintenant },
                              lecteur: { _, _, _, _ in
                                  await barriere.attendre()
                                  return .success(try! reponse(reponseJSON(epoch: h.epoch)))
                              })
        await m.decouvrir()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        let tache = Task { @MainActor in await m.lire(["sonde"]) }
        while await barriere.enAttente == 0 { try await Task.sleep(for: .milliseconds(5)) }
        // Pendant que le plugin « répond », son manifeste change : le résultat ne vaut plus pour ce qui est approuvé.
        try banc.modifierManifeste("sonde") { $0["version"] = "9.9.0" }
        await m.decouvrir()
        await barriere.ouvrir()
        await tache.value
        XCTAssertFalse(m.entree("sonde")?.lecture.terminee ?? true, "une lecture d'avant le changement a été gardée")
        XCTAssertNil(m.entree("sonde")?.presentation(maintenant: horloge.maintenant))
    }

    // MARK: Fraîcheur : jamais vert sans réponse fraîche

    func testUnPluginQuiSeTaitDevientMuetEtGris() async throws {
        try banc.installer("sonde", relecture: 60)
        repond("sonde", statut: "ok")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        await m.lire(["sonde"])
        m.actualiserFraicheur()
        XCTAssertEqual(m.fraiches, ["sonde#principal"])
        var p = try XCTUnwrap(m.entree("sonde")?.presentation(maintenant: horloge.maintenant))
        XCTAssertEqual(p.affichage.statut, .ok)   // témoin : frais, il est vert

        // 3 × relecture_s = 180 s tolérés ; au-delà, muet.
        horloge.avancer(181)
        m.actualiserFraicheur()
        XCTAssertTrue(m.fraiches.isEmpty, "le temps qui passe doit se voir (sinon le mur reste vert)")
        p = try XCTUnwrap(m.entree("sonde")?.presentation(maintenant: horloge.maintenant))
        guard case .muet(let phrase, _) = p.affichage else { return XCTFail("attendu muet, obtenu \(p.affichage)") }
        XCTAssertTrue(phrase.hasPrefix("Muet depuis"), phrase)
        XCTAssertEqual(p.affichage.statut, .unknown, "un plugin muet n'est jamais vert")
    }

    func testUneLectureRateeGardeLaDerniereReponseMaisLaFraicheurLaPerime() async throws {
        try banc.installer("sonde", relecture: 60)
        repond("sonde")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        await m.lire(["sonde"])
        faux.reponse = { _ in .failure(.httpDelaiDepasse) }
        horloge.avancer(61)
        await m.lire(["sonde"])
        var p = try XCTUnwrap(m.entree("sonde")?.presentation(maintenant: horloge.maintenant))
        guard case .donnees = p.affichage else { return XCTFail("deux lectures ratées sont tolérées, obtenu \(p.affichage)") }
        horloge.avancer(200)
        p = try XCTUnwrap(m.entree("sonde")?.presentation(maintenant: horloge.maintenant))
        guard case .muet(_, let raison) = p.affichage else { return XCTFail("attendu muet, obtenu \(p.affichage)") }
        XCTAssertEqual(raison, EchecLecturePlugin.httpDelaiDepasse.phrase, "la raison du silence doit être dite")
    }

    // MARK: Interrupteur, refus, oubli

    func testCouperUnPluginLeFaitDisparaitreEtNeLeLitPlus() async throws {
        try banc.installer("sonde")
        repond("sonde")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        await m.lire(["sonde"])
        await m.regler("sonde", actif: false)
        XCTAssertEqual(m.entree("sonde")?.approbation, .desactive)
        let avant = faux.appels.count
        horloge.avancer(3600)
        await m.lireCeuxQuiSontDus()
        XCTAssertEqual(faux.appels.count, avant)
        XCTAssertNil(m.entree("sonde")?.presentation(maintenant: horloge.maintenant))
        await m.regler("sonde", actif: true)
        XCTAssertEqual(m.entree("sonde")?.approbation, .approuve)   // témoin : l'accord n'a pas été perdu
    }

    func testRefuserEtOublier() async throws {
        try banc.installer("sonde")
        let m = await modele()
        await m.refuser("sonde")
        XCTAssertEqual(m.entree("sonde")?.approbation, .refuse)
        await m.oublier("sonde")
        XCTAssertEqual(m.entree("sonde")?.approbation, .nonApprouve)
    }

    // MARK: Actions : le filtre est refait au toucher

    func testUneActionEstRefusee_HorsManifeste_FileEtSuspension() async throws {
        try banc.installer("liens", composant: "stat", actions: [["type": "url", "schemas": ["https"], "hotes": ["exemple.fr"]]])
        repond("liens")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("liens", vue: try XCTUnwrap(m.entrees[0].empreinte)))

        func resultat(_ a: ActionDemandee) async -> Result<OuvertureAutorisee, RefusAction> { await m.autoriserAction(a, pour: "liens") }
        // Témoin positif.
        let temoin = await resultat(.url(label: "ok", url: "https://exemple.fr/x"))
        XCTAssertEqual(try? temoin.get(), .url("https://exemple.fr/x"))
        // Refus, chacun avec son code.
        let refus: [(String, CodeRefusAction)] = [
            ("https://pirate.example.org/", .hoteHorsManifeste),
            ("http://exemple.fr/", .schemaHorsManifeste),
            ("file:///etc/passwd", .schemaInterdit),
            ("https://exemple.fr@pirate.example.org/", .urlInvalide),
        ]
        for (adresse, code) in refus {
            guard case .failure(let r) = await resultat(.url(label: "x", url: adresse)) else { XCTFail("\(adresse) a été accordée"); continue }
            XCTAssertEqual(r.code, code, adresse)
            XCTAssertFalse(r.phrase.isEmpty)
        }
        guard case .failure(let a) = await resultat(.app(label: "x", id: "com.apple.Notes")) else { return XCTFail("app non déclarée accordée") }
        XCTAssertEqual(a.code, .actionNonDeclaree)

        // Le plugin est suspendu entre l'arrivée de la réponse et le toucher : la même action est refusée.
        try banc.modifierManifeste("liens") { $0["version"] = "2.0.0" }
        guard case .failure(let s) = await resultat(.url(label: "ok", url: "https://exemple.fr/x")) else { return XCTFail("suspendu mais accordée") }
        XCTAssertEqual(s.code, .pluginNonApprouve)
        // Et un plugin inconnu n'obtient rien.
        guard case .failure(let i) = await m.autoriserAction(.url(label: "x", url: "https://exemple.fr/"), pour: "inconnu") else { return XCTFail() }
        XCTAssertEqual(i.code, .pluginNonApprouve)
    }

    // MARK: Ce que le mur en sait (D7)

    func testSeulUnPluginApprouveAllumeEtInchangeEstDeclareAuMur() async throws {
        try banc.installer("sonde", formes: ["medium", "small"])
        let m = await modele()
        XCTAssertTrue(m.declarations.isEmpty, "jamais approuvé : rien à poser")
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        XCTAssertEqual(m.declarations, [.pluginPrincipal("sonde"): [.medium, .small]], "les formes du manifeste, la préférée d'abord")
        await m.regler("sonde", actif: false)
        XCTAssertTrue(m.declarations.isEmpty, "coupé : il quitte le mur")
        await m.regler("sonde", actif: true)
        XCTAssertFalse(m.declarations.isEmpty)
        try banc.modifierManifeste("sonde") { $0["version"] = "2.0.0" }
        await m.decouvrir()
        XCTAssertTrue(m.declarations.isEmpty, "modifié depuis l'accord : suspendu, il quitte le mur")
    }

    func testLEchecNEstUneAlerteQueSiLaPersonneLAPermis() async throws {
        try banc.installer("sonde")
        repond("sonde", statut: "fail")
        let m = await modele()
        // Approuvé SANS la permission (le défaut de l'écran d'approbation).
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        await m.lire(["sonde"])
        XCTAssertEqual(m.entree("sonde")?.alerteEchec, false, "la permission est éteinte par défaut")
        XCTAssertEqual(m.echecsEnAlerte(), [], "un échec sans permission ne passe pas devant le mur")
        // La personne la donne : l'échec frais devient une alerte.
        await m.regler("sonde", alerteEchec: true)
        XCTAssertEqual(m.echecsEnAlerte(), [.pluginPrincipal("sonde")])
        // Une réponse « ok » n'est pas un échec, même permis.
        repond("sonde", statut: "ok")
        horloge.avancer(61)
        await m.lire(["sonde"])
        XCTAssertEqual(m.echecsEnAlerte(), [])
        // Une réponse « fail » PÉRIMÉE n'est pas une alerte : le plugin est muet, pas en panne.
        repond("sonde", statut: "fail")
        await m.lire(["sonde"])
        XCTAssertEqual(m.echecsEnAlerte(), [.pluginPrincipal("sonde")])
        horloge.avancer(10_000)
        XCTAssertEqual(m.echecsEnAlerte(), [], "une réponse figée ne tient pas le mur en alerte")
    }

    func testLaPermissionNAppartientQuALApprobation() async throws {
        try banc.installer("sonde")
        repond("sonde", statut: "fail")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte), alerteEchec: true))
        await m.lire(["sonde"])
        XCTAssertEqual(m.echecsEnAlerte(), [.pluginPrincipal("sonde")])
        // Coupé, suspendu, oublié : plus de permission qui traîne.
        await m.regler("sonde", actif: false)
        XCTAssertEqual(m.echecsEnAlerte(), [])
        await m.regler("sonde", actif: true)
        try banc.modifierManifeste("sonde") { $0["version"] = "2.0.0" }
        await m.decouvrir()
        XCTAssertEqual(m.echecsEnAlerte(), [], "suspendu : la permission ne vaut plus")
        // Réapprouvé SANS la case cochée : la permission d'avant ne revient pas toute seule.
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entree("sonde")?.empreinte)))
        XCTAssertEqual(m.entree("sonde")?.alerteEchec, false)
        // Un plugin refusé n'a pas de permission à régler.
        try banc.installer("autre")
        await m.decouvrir()
        await m.refuser("autre")
        await m.regler("autre", alerteEchec: true)
        XCTAssertEqual(m.entree("autre")?.alerteEchec, false)
    }

    func testLesNomsDesPluginsSontConnusDesPhrasesDuMur() async throws {
        try banc.installer("sonde", nom: "Sonde de l'atelier")
        _ = await modele()
        XCTAssertEqual(TitresWidgets.titre(.pluginPrincipal("sonde")), "Sonde de l'atelier")
        XCTAssertEqual(TitresWidgets.titre(.pluginPrincipal("inconnu")), "inconnu", "un plugin inconnu est nommé par son dossier")
    }

    // MARK: Découverte

    func testUnManifesteIllisibleEstDitEtNaAucuneApprobation() async throws {
        let d = banc.dossier("casse")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("{pas du json".utf8).write(to: d.appendingPathComponent("plugin.json"))
        let m = await modele()
        XCTAssertEqual(m.entrees.map(\.id), ["casse#principal"])
        XCTAssertNil(m.entrees[0].manifeste)
        XCTAssertFalse(m.entrees[0].approbation.lancable)
        XCTAssertEqual(PlanApprobationPlugin.calculer(m.entrees[0]).etat, .invalide)
        XCTAssertFalse(PlanApprobationPlugin.calculer(m.entrees[0]).peutApprouver)
    }

    func testLeModeleNEcritJamaisDansLeDossierDUnPlugin() async throws {
        try banc.installer("sonde")
        repond("sonde")
        let avant = try instantane(banc.plugins)
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        await m.lire(["sonde"])
        await m.regler("sonde", actif: false); await m.regler("sonde", actif: true)
        await m.refuser("sonde"); await m.oublier("sonde")
        await m.decouvrir()
        XCTAssertEqual(try instantane(banc.plugins), avant, "le modèle a écrit dans le dossier des plugins")
        XCTAssertFalse(banc.registre.path.hasPrefix(banc.plugins.path + "/"), "le registre est hors du dossier des plugins")
    }

    // MARK: Une lecture en route s'annule (revue Codex du 09/11, HIGH 2)

    /// Un modèle dont le lecteur « lit » jusqu'à ce qu'on l'annule, et compte ce qu'il a vu.
    private func modeleQuiLitTantQuOnNeLAnnulePas(_ suivi: LectureSuivie) async -> ModelePlugins {
        let h = horloge!
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                             horloge: { h.maintenant },
                             lecteur: { _, _, _, _ in
                                 await suivi.demarre()
                                 for _ in 0..<1000 {   // 10 s au plus : jamais un test qui pend
                                     if Task.isCancelled { await suivi.annulee(); return .failure(.annule) }
                                     try? await Task.sleep(for: .milliseconds(10))
                                 }
                                 return .success(try! reponse(reponseJSON(epoch: h.epoch)))
                             })
        await m.decouvrir()
        return m
    }

    private func attendre(_ condition: @escaping () async -> Bool) async -> Bool {
        for _ in 0..<500 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    func testDesactiverRefuserOublierOuSuspendreUnPluginAnnuleSaLectureEnRoute() async throws {
        let gestes: [(String, (ModelePlugins, BancPlugins) async throws -> Void)] = [
            ("désactiver", { m, _ in await m.regler("sonde", actif: false) }),
            ("refuser", { m, _ in await m.refuser("sonde") }),
            ("oublier", { m, _ in await m.oublier("sonde") }),
            ("suspendre (le manifeste change)", { m, banc in
                try banc.modifierManifeste("sonde") { $0["version"] = "9.9.0" }
                await m.decouvrir()
            }),
        ]
        for (nom, geste) in gestes {
            try banc.installer("sonde")
            let suivi = LectureSuivie()
            let m = await modeleQuiLitTantQuOnNeLAnnulePas(suivi)
            await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)), nom)
            let parti = await attendre { await suivi.demarrees == 1 }
            XCTAssertTrue(parti, "« \(nom) » : la lecture n'a pas commencé")
            // Témoin : sans geste, la lecture n'est PAS annulée (c'est le geste qui l'arrête, pas le temps).
            try await Task.sleep(for: .milliseconds(150))
            let sansGeste = await suivi.annulees
            XCTAssertEqual(sansGeste, 0, "« \(nom) » : la lecture a été annulée sans geste")

            try await geste(m, banc)
            let annulee = await attendre { await suivi.annulees == 1 }
            XCTAssertTrue(annulee, "« \(nom) » : la lecture en route n'a pas été annulée")
            XCTAssertFalse(m.entree("sonde")?.lecture.terminee ?? false, "« \(nom) » : le résultat d'une lecture annulée a été gardé")
            banc.nettoyer(); banc = try BancPlugins.creer()
        }
    }

    func testUnePasseAnnuleeAnnuleSesLecturesEnRoute() async throws {
        try banc.installer("sonde")
        let registre = ApprobationsPlugins(url: banc.registre)
        let decouvert = try XCTUnwrap(DecouvertePlugins.decouvrir(dans: banc.plugins).first)
        try registre.approuver(id: "sonde", empreinte: try XCTUnwrap(registre.etat(de: decouvert).empreinte), leEpoch: 1)
        let suivi = LectureSuivie()
        let m = await modeleQuiLitTantQuOnNeLAnnulePas(suivi)
        XCTAssertEqual(m.entrees.first?.approbation, .approuve, "approuvé avant la création du modèle")
        let passe = Task { @MainActor in await m.lire(["sonde"]) }
        let parti = await attendre { await suivi.demarrees == 1 }
        XCTAssertTrue(parti)
        // La boucle s'arrête (ou la fenêtre se ferme) : la lecture qu'elle attendait ne lui survit pas.
        passe.cancel()
        let annulee = await attendre { await suivi.annulees == 1 }
        XCTAssertTrue(annulee, "la lecture a survécu à la passe qui l'attendait")
        await passe.value
    }

    // MARK: L'examen des plugins ne tourne pas sur le fil principal (revue Codex du 09/11, MED 5)

    /// `init` ne découvre rien, et l'examen — qui hache les programmes, jusqu'à 64 Mo chacun — tourne HORS du fil
    /// principal. Avant : `init` et `decouvrir()` hachaient sur le fil principal, et la fenêtre gelait.
    func testLExamenHacheHorsDuFilPrincipalEtInitNeDecouvreRien() async throws {
        try banc.installer("sonde")
        let suivi = ExamenSuivi()
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              examinateur: { dossier, registre in
                                  suivi.note(surFilPrincipal: Thread.isMainThread)
                                  return ModelePlugins.examinerParDefaut(dossier, registre)
                              })
        XCTAssertEqual(suivi.appels, 0, "init a examiné le dossier (sur le fil principal)")
        XCTAssertTrue(m.entrees.isEmpty, "rien n'est publié avant la première découverte")
        await m.decouvrir()
        XCTAssertEqual(suivi.appels, 1)
        XCTAssertEqual(suivi.surFilPrincipal, [false], "l'examen a tourné sur le fil principal")
        XCTAssertEqual(m.entrees.map(\.id), ["sonde#principal"])   // témoin : il publie bien ce qu'il a examiné

        // Une décision et une demande d'action examinent elles aussi hors du fil principal.
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        _ = await m.autoriserAction(.url(label: "x", url: "https://exemple.fr/"), pour: "sonde")
        await m.regler("sonde", actif: false)
        XCTAssertGreaterThan(suivi.appels, 1)
        XCTAssertTrue(suivi.surFilPrincipal.allSatisfy { !$0 }, "un examen a tourné sur le fil principal : \(suivi.surFilPrincipal)")
    }

    /// Un examen lent, dépassé par un plus récent, ne revient pas écraser l'état frais. Avant : la dernière à finir
    /// gagnait — l'ancien état, arrivé en retard, remplaçait celui qu'une approbation venait d'écrire.
    func testUnExamenPerimeNEcraseJamaisUnEtatPlusFrais() async throws {
        try banc.installer("ancien")
        let autre = try BancPlugins.creer()
        defer { autre.nettoyer() }
        try autre.installer("frais")
        let porte = ExamenLent()
        let dossierAncien = banc.plugins, dossierFrais = autre.plugins
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              examinateur: { _, registre in
                                  switch porte.entrer() {
                                  case .lent:   // le PREMIER examen : il attend qu'on le libère, puis rend l'état d'AVANT
                                      porte.attendreLaLiberation()
                                      return ModelePlugins.examinerParDefaut(dossierAncien, registre)
                                  case .rapide:   // le suivant : l'état d'après
                                      return ModelePlugins.examinerParDefaut(dossierFrais, registre)
                                  }
                              })
        let premiere = Task { @MainActor in await m.decouvrir() }
        let parti = await attendre { porte.entres == 1 }
        XCTAssertTrue(parti, "le premier examen n'a pas commencé")
        await m.decouvrir()   // le second : rapide, il publie
        XCTAssertEqual(m.entrees.map(\.id), ["frais#principal"])
        porte.liberer()   // le premier finit, en retard
        await premiere.value
        XCTAssertEqual(m.entrees.map(\.id), ["frais#principal"], "un examen périmé a écrasé l'état plus frais")
    }

    /// Témoin positif du test ci-dessus : sans examen plus récent, l'examen lent publie bien son résultat.
    func testUnExamenLentSeulPublieSonResultat() async throws {
        try banc.installer("ancien")
        let porte = ExamenLent()
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              examinateur: { dossier, registre in
                                  _ = porte.entrer()
                                  porte.attendreLaLiberation()
                                  return ModelePlugins.examinerParDefaut(dossier, registre)
                              })
        let seule = Task { @MainActor in await m.decouvrir() }
        let parti = await attendre { porte.entres == 1 }
        XCTAssertTrue(parti)
        XCTAssertTrue(m.entrees.isEmpty, "publié avant la fin de l'examen")
        porte.liberer()
        await seule.value
        XCTAssertEqual(m.entrees.map(\.id), ["ancien#principal"])
    }

    private func instantane(_ dossier: URL) throws -> [String: Data] {
        var r: [String: Data] = [:]
        for u in FileManager.default.enumerator(at: dossier, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [] {
            if (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { r[u.path] = try Data(contentsOf: u) }
        }
        return r
    }
}

/// Une porte que le test ouvre à la main : le lecteur y attend, le test change le monde, puis la rouvre.
private actor Barriere {
    private var attente: [CheckedContinuation<Void, Never>] = []
    private var ouverte = false
    var enAttente: Int { attente.count }
    func attendre() async {
        if ouverte { return }
        await withCheckedContinuation { attente.append($0) }
    }
    func ouvrir() { ouverte = true; attente.forEach { $0.resume() }; attente.removeAll() }
}

/// Ce qu'un lecteur a vu : combien de lectures commencées, combien annulées.
private actor LectureSuivie {
    private(set) var demarrees = 0
    private(set) var annulees = 0
    func demarre() { demarrees += 1 }
    func annulee() { annulees += 1 }
}

/// Ce qu'un examinateur a vu : combien d'appels, et sur quel fil.
private final class ExamenSuivi: @unchecked Sendable {
    private let verrou = NSLock()
    private var _fils: [Bool] = []
    var appels: Int { verrou.withLock { _fils.count } }
    var surFilPrincipal: [Bool] { verrou.withLock { _fils } }
    func note(surFilPrincipal: Bool) { verrou.withLock { _fils.append(surFilPrincipal) } }
}

/// Un examinateur dont le PREMIER appel attend qu'on le libère (les suivants passent) : fait finir un examen
/// ancien APRÈS un plus récent. Un sémaphore, car l'examinateur est synchrone et tourne hors du fil principal.
private final class ExamenLent: @unchecked Sendable {
    enum Rang { case lent, rapide }
    private let verrou = NSLock()
    private let porte = DispatchSemaphore(value: 0)
    private var _entres = 0
    var entres: Int { verrou.withLock { _entres } }
    func entrer() -> Rang { verrou.withLock { _entres += 1; return _entres == 1 ? .lent : .rapide } }
    func attendreLaLiberation() { _ = porte.wait(timeout: .now() + 15) }   // jamais un test qui pend
    func liberer() { porte.signal() }
}
