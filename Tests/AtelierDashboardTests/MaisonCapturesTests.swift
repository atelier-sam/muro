import XCTest
import SwiftUI
@testable import MonitorEngine
@testable import AtelierDashboard

// L'exemple `home-assistant` tel que la personne le voit : la fiche où elle l'approuve (requêtes, corps et en-têtes entiers), puis
// sa carte sur le mur. Le manifeste est le VRAI ; la réponse est celle que le module rend pour `essai/home.json`, écrite dans le
// fichier que nomme `MAISON_REPONSE`. Trousseau en mémoire, aucune requête.
//
//   MAISON_REPONSE=/chemin/reponse.json swift test --filter MaisonCapturesTests   → build/snapshots/maison
@MainActor
final class MaisonCapturesTests: XCTestCase {
    private let plugin = "home-assistant"
    private var banc: BancPlugins!
    private var dossier: URL { DossierSnapshots.url("maison") }

    override func setUpWithError() throws { banc = try BancPlugins.creer() }
    override func tearDown() { banc.nettoyer() }

    /// Un jeton « posé » pour toute question, sans jamais toucher le trousseau de la machine.
    private let jetons = JetonsPlugin(racine: "essai.", connexions: .commun, rangement: RangementJetons(
        lire: { _, _ in "jeton-fictif-capture-0123456789" }, poser: { _, _, _ in true }, effacer: { _, _ in }, existe: { _, _ in true }),
        viderService: { _ in true })

    func testCapturesDeLAccordEtDuMur() async throws {
        guard let chemin = ProcessInfo.processInfo.environment["MAISON_REPONSE"] else { throw XCTSkip("MAISON_REPONSE absent") }
        var brute = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: chemin))) as? [String: Any])
        let instant = Date(timeIntervalSince1970: 1_790_000_000)
        brute["generated_at_epoch"] = 1_790_000_000
        let json = try JSONSerialization.data(withJSONObject: brute)
        Fonts.register()

        let d = banc.dossier(plugin)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: DossierSnapshots.depot.appendingPathComponent("plugin-sdk/exemples/home-assistant/plugin.json"),
                                         to: d.appendingPathComponent("plugin.json"))
        // La fiche n'exécute rien : seule l'empreinte du module compte ici.
        try Data("\0asm".utf8).write(to: d.appendingPathComponent("home-assistant.wasm"))
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path, horloge: { instant }, jetons: jetons,
                              lecteur: { p, _, _, _ in .success(try! ReponsePlugin.depuis(json: json, manifeste: p.manifeste!)) })
        await m.decouvrir()
        let entree = try XCTUnwrap(m.entrees.first)
        let plan = PlanApprobationPlugin.calculer(entree)
        XCTAssertEqual(plan.commandes.count, 13, "une ouverture, puis douze commandes")

        // 1. La fiche : toute la page, donc plus haute que la fenêtre.
        for sombre in [false, true] {
            let f = try FixturesReglages.creer(); defer { f.nettoyer() }
            var sources = f.sources
            sources.plugins = m
            let vue = ReglagesHoteVue(navigation: NavigationReglages(cible: CibleReglages(.plugins, fiche: "plugin:\(plugin)")),
                                      settings: f.settings, sources: sources, maintenant: instant, feuxDessines: true)
            _ = try CaptureFenetre.pngPageEntiere(vue, taille: CGSize(width: FenetreReglages.Dimensions.largeur, height: 4_600),
                                                  nom: "accord-\(sombre ? "sombre" : "clair").png", dans: dossier, sombre: sombre, attente: 1.0)
        }

        // 2. Approuvé et réglé, sur le mur.
        let accorde = await m.approuver(plugin, vue: try XCTUnwrap(entree.empreinte), alerteEchec: false)
        XCTAssertTrue(accorde)
        let pose = m.modifierExemplaire(plugin: plugin, id: "principal", nom: "Home", saisies: ["server": "maison.exemple.fr"])
        XCTAssertNotNil(pose.exemplaire, "\(pose.refus)")
        await m.lire([plugin])
        let posables = m.declarations.filter { ref, _ in if case .plugin(let id, _) = ref { id == plugin } else { false } }
        let ref = try XCTUnwrap(posables.keys.first)
        let declarations = FormesNatives.declarations.merging(posables) { natif, _ in natif }
        var disposition = DispositionMur(poses: DispositionMur.tableParDefaut(declarations)).reparee(declarations).disposition
        disposition = try EditionMur.changerPage(disposition, ref, page: .seconde, declarations: declarations).get()
        if case .success(let grande) = EditionMur.changerForme(disposition, ref, forme: .large, declarations: declarations) { disposition = grande }
        let modules = RegistreWidgets.modules(plugins: m.entrees, modele: m, maintenant: instant)
        let calme = try XCTUnwrap(ScenariosMur.tous().first { $0.nom == "agents-en-rail" })
        for sombre in [false, true] {
            _ = try CaptureMural.png(
                CaptureMural.Carrousel(p: sombre ? .night : .day, d: calme.etat, page: .murSuite, projets: ScenariosMur.projetsMuet(),
                                       modules: modules, disposition: disposition),
                nom: "mur-\(sombre ? "sombre" : "clair").png", dans: dossier, sombre: sombre, attente: 1.0)
        }

        // 3. Ce que le formulaire dit d'un jeton qui partira en clair.
        let formulaires = FormulairesExemplaire()
        formulaires.ouvrir(plugin: plugin)
        formulaires.nommer(plugin, "Home")
        formulaires.saisir(plugin, cle: "server", "homeassistant.local:8123")
        let f = try FixturesReglages.creer(); defer { f.nettoyer() }
        var sources = f.sources
        sources.plugins = m
        let page = PagesDesUnitesVue(page: .exemplaires(pluginId: plugin), retour: {}, settings: f.settings, modele: m, sources: sources,
                                     formulaires: formulaires, maintenant: instant)
            .frame(width: FenetreReglages.Dimensions.largeur, height: FenetreReglages.Dimensions.hauteur)
            .background(FondReglages()).jetonsReglages(versionTheme: f.settings.versionTheme)
        _ = try CaptureFenetre.pngSansBarre(page, taille: CGSize(width: FenetreReglages.Dimensions.largeur, height: FenetreReglages.Dimensions.hauteur),
                                            nom: "formulaire-clair.png", dans: dossier, sombre: false, attente: 1.0)
    }
}
