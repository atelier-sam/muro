import XCTest
import AppKit
@testable import AtelierDashboard
import MonitorEngine

// L'aperçu d'un plugin par l'hôte (`AtelierDashboard --render-plugin`), celui que `dashboard-plugin render` demande :
// il dessine avec les composants du mur, sans jamais lancer le plugin ni toucher au registre des approbations.
@MainActor
final class RenduPluginTests: XCTestCase {

    private var dossier: URL!

    override func setUpWithError() throws {
        dossier = FileManager.default.temporaryDirectory.appendingPathComponent("rendu-plugin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dossier) }

    private func ecrire(_ objet: Any, _ nom: String) throws -> String {
        let url = dossier.appendingPathComponent(nom)
        try JSONSerialization.data(withJSONObject: objet).write(to: url)
        return url.path
    }

    private func arguments(manifeste: String, reponse: String? = nil, forme: Forme? = nil, sombre: Bool = false,
                           maintenant: Int? = nil, sortie: String? = nil) -> ArgumentsRenduPlugin {
        ArgumentsRenduPlugin(manifeste: manifeste, reponse: reponse, forme: forme, sombre: sombre,
                             sortie: sortie ?? dossier.appendingPathComponent("sortie.png").path, maintenant: maintenant)
    }

    private func dimensions(_ png: Data) throws -> (Int, Int) {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
        return (rep.pixelsWide, rep.pixelsHigh)
    }

    // MARK: Les arguments

    func testSansLeDrapeauCeNEstPasCeMode() {
        XCTAssertNil(ArgumentsRenduPlugin.analyser(["AtelierDashboard"]))
        XCTAssertNil(ArgumentsRenduPlugin.analyser(["AtelierDashboard", "--demo-plugins"]))
    }

    func testTousLesArgumentsSontLus() throws {
        let a = try XCTUnwrap(ArgumentsRenduPlugin.analyser([
            "AtelierDashboard", "--render-plugin", "/p/plugin.json", "--reponse", "/p/r.json", "--forme", "tall",
            "--theme", "sombre", "--maintenant", "1790000000", "--sortie", "/p/o.png"])?.get())
        XCTAssertEqual(a, ArgumentsRenduPlugin(manifeste: "/p/plugin.json", reponse: "/p/r.json", forme: .tall, sombre: true,
                                               sortie: "/p/o.png", maintenant: 1_790_000_000))
        // Le minimum : un manifeste et une sortie. Clair par défaut, première forme du manifeste, réponse absente.
        let m = try XCTUnwrap(ArgumentsRenduPlugin.analyser(["x", "--render-plugin", "p.json", "--sortie", "o.png"])?.get())
        XCTAssertEqual(m, ArgumentsRenduPlugin(manifeste: "p.json", reponse: nil, forme: nil, sombre: false, sortie: "o.png"))
    }

    func testUnMauvaisAppelEstDitEtSortEn64() throws {
        let mauvais: [[String]] = [
            ["x", "--render-plugin"],                                                   // pas de manifeste
            ["x", "--render-plugin", "--sortie", "o.png"],                              // le manifeste est un drapeau
            ["x", "--render-plugin", "p.json"],                                         // pas de sortie
            ["x", "--render-plugin", "p.json", "--sortie"],                             // valeur absente
            ["x", "--render-plugin", "p.json", "--sortie", "o.png", "--forme", "enorme"],
            ["x", "--render-plugin", "p.json", "--sortie", "o.png", "--theme", "bleu"],
            ["x", "--render-plugin", "p.json", "--sortie", "o.png", "--maintenant", "hier"],
            ["x", "--render-plugin", "p.json", "--sortie", "o.png", "--inconnu"],
        ]
        for argv in mauvais {
            let r = try XCTUnwrap(ArgumentsRenduPlugin.analyser(argv), "\(argv)")
            guard case .failure(let e) = r else { return XCTFail("accepté : \(argv)") }
            XCTAssertEqual(e.codeSortie, 64, "\(argv)")
            XCTAssertFalse(e.phrase.isEmpty)
        }
    }

    // MARK: Ce que la carte montre

    func testUneReponseDatee_EstFraicheALInstantDeSonEcriture() throws {
        let m = try manifestePlugin()
        let r = try reponse(reponseJSON(epoch: 1_700_000_000))
        let p = try XCTUnwrap(RenduPlugin.presentation(manifeste: m, reponse: r, maintenant: nil))
        guard case .donnees = p.affichage else { return XCTFail("fraîche attendue : \(p.affichage)") }
        // Un instant lointain la fait taire : l'aperçu montre aussi le plugin muet.
        let tard = try XCTUnwrap(RenduPlugin.presentation(manifeste: m, reponse: r, maintenant: 1_700_000_000 + 3600))
        guard case .muet = tard.affichage else { return XCTFail("muet attendu : \(tard.affichage)") }
    }

    func testSansReponseLaCarteDitPremiereLecture() throws {
        let p = try XCTUnwrap(RenduPlugin.presentation(manifeste: try manifestePlugin(), reponse: nil, maintenant: 1_700_000_000))
        XCTAssertEqual(p.affichage, .enAttente)
    }

    func testLesBoutonsSontCeuxQueLeFiltreAccordeAuManifeste() throws {
        let m = try manifestePlugin(actions: [["type": "url", "schemas": ["https"], "hotes": ["exemple.fr"]]])
        let actions = #"[{"type":"url","label":"Voir","url":"https://exemple.fr/a"},{"type":"url","label":"Pirate","url":"https://pirate.example.org/"}]"#
        let r = try reponse(reponseJSON(epoch: 1_700_000_000, actions: actions))
        XCTAssertEqual(RenduPlugin.actions(manifeste: m, reponse: r).map(\.libelle), ["Voir"])
        XCTAssertEqual(RenduPlugin.actions(manifeste: m, reponse: nil), [])
    }

    // MARK: Le PNG

    func testLesCinqComposantsSeDessinentDansLeurPremiereForme() throws {
        for fiche in [DemoPlugins.Fiche.commandes, .disque, .sauvegarde, .livraisons, .motDuJour] {
            var brut = DemoPlugins.manifeste(fiche)
            // Un transport « fichier » : l'aperçu ne le lit pas, mais le manifeste doit rester valide.
            brut["transport"] = ["type": "file", "chemin": "/tmp/jamais-lu.json"]
            let m = try ecrire(brut, "m-\(fiche.rawValue).json")
            let r = try ecrire(try XCTUnwrap(DemoPlugins.reponse(fiche, epoch: 1_790_000_000)), "r-\(fiche.rawValue).json")
            let sortie = dossier.appendingPathComponent("\(fiche.rawValue).png").path
            let png = try RenduPlugin.png(arguments(manifeste: m, reponse: r, sortie: sortie)).get()
            let manifeste = try ManifestePlugin.depuis(json: Data(contentsOf: URL(fileURLWithPath: m)))
            let forme = try XCTUnwrap(FormesPlugin.formes(manifeste).first)
            let t = forme.taille(grille: .mur)
            let (l, h) = try dimensions(png)
            XCTAssertEqual(CGFloat(l), (t.width + 2 * RenduPlugin.marge) * RenduPlugin.echelle, accuracy: 1, fiche.rawValue)
            XCTAssertEqual(CGFloat(h), (t.height + 2 * RenduPlugin.marge) * RenduPlugin.echelle, accuracy: 1, fiche.rawValue)
        }
    }

    func testLeThemeChangeLeDessin() throws {
        let m = try ecrire(DemoPlugins.manifeste(.commandes).merging(["transport": ["type": "file", "chemin": "/tmp/x.json"]]) { _, n in n }, "m.json")
        let r = try ecrire(try XCTUnwrap(DemoPlugins.reponse(.commandes, epoch: 1_790_000_000)), "r.json")
        let clair = try RenduPlugin.png(arguments(manifeste: m, reponse: r, sombre: false)).get()
        let sombre = try RenduPlugin.png(arguments(manifeste: m, reponse: r, sombre: true)).get()
        XCTAssertNotEqual(clair, sombre)
        // Un fond sombre : le coin haut-gauche est plus sombre que le même coin en clair.
        func luminance(_ png: Data) throws -> CGFloat {
            let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
            let c = try XCTUnwrap(rep.colorAt(x: 2, y: 2)?.usingColorSpace(.deviceRGB))
            return (c.redComponent + c.greenComponent + c.blueComponent) / 3
        }
        XCTAssertLessThan(try luminance(sombre), try luminance(clair))
    }

    // MARK: Les refus, avec leur code

    func testUneFormeNonDeclareeEstRefuseeAvecCeQueLePluginDeclare() throws {
        let m = try ecrire(try XCTUnwrap(manifestePluginJSON(formes: ["small", "medium"])), "m.json")
        guard case .failure(let e) = RenduPlugin.png(arguments(manifeste: m, forme: .full)) else { return XCTFail("accepté") }
        XCTAssertEqual(e, .formeNonDeclaree(demandee: "full", declarees: ["small", "medium"]))
        XCTAssertEqual(e.codeSortie, 65)
        XCTAssertTrue(e.phrase.contains("small, medium"))
    }

    func testUnManifesteRefuseEstDitAvecSonCodeDeContrat() throws {
        var brut = try XCTUnwrap(manifestePluginJSON())
        brut["composant"] = "carrousel"
        let m = try ecrire(brut, "m.json")
        guard case .failure(let e) = RenduPlugin.png(arguments(manifeste: m)) else { return XCTFail("accepté") }
        guard case .manifeste(let contrat) = e else { return XCTFail("\(e)") }
        XCTAssertEqual(contrat.code, .composantInconnu)
        XCTAssertEqual(e.codeSortie, 65)
        XCTAssertTrue(e.phrase.contains("composant_inconnu"), e.phrase)
    }

    func testUneReponseRefuseeEstDiteAvecSonCodeDeContrat() throws {
        let m = try ecrire(try XCTUnwrap(manifestePluginJSON()), "m.json")
        let r = try ecrire(["schema": 1, "generated_at_epoch": 1_790_000_000, "status": "super", "donnees": ["valeur": "1"]], "r.json")
        guard case .failure(let e) = RenduPlugin.png(arguments(manifeste: m, reponse: r)) else { return XCTFail("accepté") }
        guard case .reponse(let contrat) = e else { return XCTFail("\(e)") }
        XCTAssertEqual(contrat.code, .statutInconnu)
    }

    func testUnFichierIntrouvableEstDit() {
        guard case .failure(let e) = RenduPlugin.png(arguments(manifeste: dossier.appendingPathComponent("absent.json").path))
        else { return XCTFail("accepté") }
        guard case .lecture = e else { return XCTFail("\(e)") }
        XCTAssertEqual(e.codeSortie, 65)
    }

    func testUneSortieImpossibleSortEn73SansFichierAMoitie() throws {
        let m = try ecrire(try XCTUnwrap(manifestePluginJSON()), "m.json")
        let impossible = dossier.appendingPathComponent("absent/dossier/o.png").path
        let code = RenduPlugin.siDemande(["x", "--render-plugin", m, "--sortie", impossible])
        XCTAssertEqual(code, 73)
        XCTAssertFalse(FileManager.default.fileExists(atPath: impossible))
        // Témoin positif : la même demande, vers un dossier qui existe, écrit un PNG.
        let bon = dossier.appendingPathComponent("ok.png").path
        XCTAssertEqual(RenduPlugin.siDemande(["x", "--render-plugin", m, "--sortie", bon]), 0)
        XCTAssertGreaterThan((try? Data(contentsOf: URL(fileURLWithPath: bon)).count) ?? 0, 1000)
    }

    // MARK: Il ne lance rien

    /// Un manifeste `exec` dont le programme laisserait une trace : l'aperçu ne le lance pas. Témoin positif : le
    /// même programme, lancé par la poignée de l'hôte qui lance, laisse bien la trace (sinon le test ne prouve rien).
    func testLApercuNeLanceJamaisLePlugin() throws {
        let trace = dossier.appendingPathComponent("lance.txt").path
        var brut = try XCTUnwrap(manifestePluginJSON())
        brut["transport"] = ["type": "exec", "argv": ["/usr/bin/touch", trace]]
        let m = try ecrire(brut, "m.json")
        _ = try RenduPlugin.png(arguments(manifeste: m)).get()
        XCTAssertFalse(FileManager.default.fileExists(atPath: trace), "l'aperçu a lancé le plugin")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/touch")
        p.arguments = [trace]
        try p.run(); p.waitUntilExit()
        XCTAssertTrue(FileManager.default.fileExists(atPath: trace), "témoin positif : touch laisse une trace")
    }

    // MARK: Le protocole que le SDK cherche dans le binaire

    /// Un Dashboard qui n'a pas ce mode ouvrirait toute l'application : le SDK le cherche donc DANS le binaire avant de
    /// le lancer. L'identifiant doit rester dans une phrase que le binaire porte, la même qu'une personne lit.
    func testLIdentifiantDuProtocoleEstDansLaPhraseDUsage() throws {
        let r = try XCTUnwrap(ArgumentsRenduPlugin.analyser(["x", "--render-plugin"]))
        guard case .failure(let e) = r else { return XCTFail("un mauvais appel est refusé") }
        XCTAssertTrue(e.phrase.contains(RenduPlugin.protocole), e.phrase)
        XCTAssertEqual(e.codeSortie, 64)
    }

    /// Le SDK en garde la même copie (`render.rs`) : si l'un bouge sans l'autre, le SDK refuserait un hôte qui sait faire.
    func testLeSDKChercheLeMemeIdentifiantQueL_Hote() throws {
        let racine = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: racine.appendingPathComponent("plugin-sdk/crates/dashboard-plugin-cli/src/render.rs"),
                                encoding: .utf8)
        XCTAssertTrue(source.contains("\"\(RenduPlugin.protocole)\""), "render.rs ne porte pas « \(RenduPlugin.protocole) »")
    }

    // MARK: Il ne touche à rien de la personne (garde de source)

    func testLaSourceNeTouchePasAuRegistreAuxPreferencesNiAuxProcessus() throws {
        let racine = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: racine.appendingPathComponent("Sources/AtelierDashboard/Model/Plugins/RenduPlugin.swift"),
                                encoding: .utf8)
        XCTAssertTrue(Self.problemes(source: source).isEmpty, "\(Self.problemes(source: source))")
        // Témoin : une source mauvaise est refusée.
        XCTAssertFalse(Self.problemes(source: "let m = ModelePlugins.partage").isEmpty)
        XCTAssertFalse(Self.problemes(source: "let d = UserDefaults.standard").isEmpty)
        XCTAssertFalse(Self.problemes(source: "try ExecuteurPlugin.executer(x)").isEmpty)
    }

    static let interdits = ["ModelePlugins.partage", "ModelePlugins(", "UserDefaults", "Process(", "posix_spawn", "ProcessusPlugin",
                            "ExecuteurPlugin", "LecteurPlugin", "ApprobationsPlugins", "URLSession", "NSWorkspace", "DecouvertePlugins"]

    static func problemes(source: String) -> [String] {
        source.components(separatedBy: "\n").enumerated().compactMap { i, brut in
            let ligne = brut.trimmingCharacters(in: .whitespaces)
            if ligne.hasPrefix("//") { return nil }
            let code = ligne.components(separatedBy: " // ").first ?? ligne
            return interdits.first { code.contains($0) }.map { "ligne \(i + 1) : \($0)" }
        }
    }

    // MARK: Fabrication

    private func manifestePluginJSON(formes: [String] = ["small", "medium"]) -> [String: Any]? {
        ["schema": 1, "id": "sonde", "nom": "Sonde", "version": "1.0.0", "composant": "stat", "formes": formes,
         "transport": ["type": "file", "chemin": "/tmp/jamais-lu.json"]]
    }
}
