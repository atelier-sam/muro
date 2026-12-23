import XCTest
import MonitorEngine
@testable import AtelierDashboard

// Réglages › Connexions, les jetons PROPRES aux plugins du dossier (pas des connecteurs : reprise de l'ancienne page, cas
// repris de `PlanConnexionsTests` quand la bibliothèque l'a remplacée le 30/11), et « Ajouter » une unité facultative.

@MainActor
final class JetonsDesPluginsTests: XCTestCase {

    private var banc: BancPlugins!

    override func setUpWithError() throws { banc = try BancPlugins.creer() }
    override func tearDown() { banc.nettoyer() }

    private func jetons(_ plugins: [[EntreePlugin]]) -> [PlanBibliotheque.Jeton] {
        PlanBibliotheque.calculer(natifs: RegistreVersionsNatives.unites, plugins: plugins, ajoutees: nil,
                                  poses: { _ in true }, retires: []).jetons
    }

    private func modele() async -> ModelePlugins {
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              jetons: JetonsPlugin(racine: "fr.exemple.dashboard.test.jetons-plugins-\(UUID().uuidString)."),
                              lecteur: { _, _, _, _ in .failure(.sortieVide) })
        await m.decouvrir()
        return m
    }

    private func lampe(approuvee: Bool, jetonPose: Bool) async throws -> [[EntreePlugin]] {
        try banc.installerAvecJeton("lampe", reglages: [["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true]])
        let m = await modele()
        if approuvee { await XCTAssertTrueAsync(await m.approuver("lampe", vue: try XCTUnwrap(m.entrees[0].empreinte))) }
        var groupes = m.groupes
        if jetonPose { groupes = groupes.map { $0.map { var e = $0; e.jetonsPoses = ["jeton"]; return e } } }
        return groupes
    }

    func testUnPluginApprouveQuiDeclareUnJetonLeDemande() async throws {
        let groupes = try await lampe(approuvee: true, jetonPose: false)
        let l = try XCTUnwrap(jetons(groupes).first)
        XCTAssertEqual(l.nom, "Jeton maison")
        XCTAssertEqual(l.sous, "nas.local:8123 · utilisée par lampe")
        XCTAssertEqual(l.probleme, "Pas de jeton posé : utilisée par lampe")
        XCTAssertEqual(l.pluginId, "lampe")
    }

    func testUnJetonPoseNEstPasUnProbleme() async throws {
        let groupes = try await lampe(approuvee: true, jetonPose: true)
        let l = try XCTUnwrap(jetons(groupes).first)
        XCTAssertTrue(l.pose)
        XCTAssertNil(l.probleme)
    }

    func testUnPluginNonApprouveNeRecoitRienDoncNeDemandeRien() async throws {
        let groupes = try await lampe(approuvee: false, jetonPose: false)
        XCTAssertEqual(jetons(groupes), [])
    }

    /// Modifié depuis l'accord : suspendu, il ne recevra rien tant que la personne n'a pas relu ; il ne demande donc pas de
    /// jeton (la demande pousserait à poser un secret pour un code qu'elle n'a pas accepté).
    func testUnPluginSuspenduNeDemandePasSesJetons() async throws {
        try banc.installerAvecJeton("lampe", reglages: [["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true]])
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("lampe", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        XCTAssertFalse(jetons(m.groupes).isEmpty, "témoin : approuvé, il demande son jeton")
        try banc.modifierManifeste("lampe") { $0["version"] = "1.1.0" }
        await m.decouvrir()
        guard case .suspendu? = m.entree("lampe")?.approbation else {
            return XCTFail("attendu suspendu, obtenu \(String(describing: m.entree("lampe")?.approbation))")
        }
        XCTAssertEqual(jetons(m.groupes), [])
    }

    /// Coupé, il garde son accord : ses jetons restent dans le trousseau, la ligne reste pour pouvoir les retirer.
    func testUnPluginDesactiveMontreEncoreSesJetons() async throws {
        try banc.installerAvecJeton("lampe", reglages: [["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true]])
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("lampe", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        await m.regler("lampe", actif: false)
        XCTAssertEqual(m.entree("lampe")?.approbation, .desactive)
        let l = try XCTUnwrap(jetons(m.groupes).first)
        XCTAssertEqual(l.nom, "Jeton maison")
        XCTAssertEqual(l.pluginId, "lampe")
    }

    /// Le principal sans nom n'est pas nommé (« utilisée par lampe ») ; nommé par la personne, il l'est comme les autres.
    func testUnExemplairePrincipalNommeEstDitDansUtiliseePar() async throws {
        let groupes = try await lampe(approuvee: true, jetonPose: false)
        XCTAssertEqual(groupes.first?.first?.exemplaire.id, ExemplairePlugin.principal, "le témoin vise le principal")
        let nomme = groupes.map { $0.map { var e = $0; e.exemplaire.nom = "Salon"; return e } }
        XCTAssertEqual(try XCTUnwrap(jetons(nomme).first).sous, "nas.local:8123 · utilisée par lampe (« Salon »)")
        XCTAssertEqual(try XCTUnwrap(jetons(groupes).first).sous, "nas.local:8123 · utilisée par lampe")
    }
}

// MARK: - « Ajouter »

final class UnitesAjouteesTests: XCTestCase {

    func testAjouterSurRienDeChoisiNeChangeRien() {
        XCTAssertNil(UnitesAjoutees.ajouter("maison", a: nil))
    }

    func testAjouterSurUnEnsembleLAjoute() {
        XCTAssertEqual(UnitesAjoutees.ajouter("maison", a: ["caisse"]), ["caisse", "maison"])
        XCTAssertEqual(UnitesAjoutees.ajouter("maison", a: ["maison"]), ["maison"])
    }

    func testRetirerSurRienDeChoisiRendLEnsembleExplicite() {
        XCTAssertEqual(UnitesAjoutees.retirer("maison", de: nil, facultatives: ["maison", "caisse"]), ["caisse"])
    }

    func testRetirerSurUnEnsembleLEnleve() {
        XCTAssertEqual(UnitesAjoutees.retirer("maison", de: ["maison", "caisse"], facultatives: ["maison", "caisse"]), ["caisse"])
        XCTAssertEqual(UnitesAjoutees.retirer("absente", de: ["caisse"], facultatives: ["caisse"]), ["caisse"])
    }

    func testLeFichierDePreferencesAbimeNeRetireRien() {
        XCTAssertNil(UnitesAjoutees.lire(nil))
        XCTAssertNil(UnitesAjoutees.lire("maison"))
        XCTAssertNil(UnitesAjoutees.lire([1, 2]))
        XCTAssertEqual(UnitesAjoutees.lire(["maison", "caisse"]), ["maison", "caisse"])
        XCTAssertEqual(UnitesAjoutees.lire([String]()), [], "un ensemble vide est un choix : rien n'est ajouté")
    }

    @MainActor
    func testLeReglageSurvitAUnRedemarrage() throws {
        let suite = "fr.exemple.dashboard.test.unites-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let a = SettingsStore(dossierThemes: dossier, dossierGabarits: dossier, defaults: defaults)
        XCTAssertNil(a.unitesAjoutees, "jamais choisi : tout est ajouté")
        a.retirerUnite("maison", facultatives: ["maison", "caisse"])
        XCTAssertEqual(a.unitesAjoutees, ["caisse"])
        let b = SettingsStore(dossierThemes: dossier, dossierGabarits: dossier, defaults: defaults)
        XCTAssertEqual(b.unitesAjoutees, ["caisse"])
        b.ajouterUnite("maison")
        XCTAssertEqual(b.unitesAjoutees, ["caisse", "maison"])
    }
}
