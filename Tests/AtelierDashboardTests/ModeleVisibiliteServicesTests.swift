import XCTest
import MonitorEngine
@testable import AtelierDashboard

// L'état de Réglages > Services : lit la liste du serveur, bascule un service, dit l'échec en phrase, ne
// modifie rien quand la liste vient de la copie locale. Le transport est un faux (aucun scp).
@MainActor
final class ModeleVisibiliteServicesTests: XCTestCase {

    final class FauxServeur: TransportServicesYAML, @unchecked Sendable {
        private let verrou = NSLock()
        private var texte: String
        var injoignable = false
        var ecritures = 0
        init(_ texte: String) { self.texte = texte }
        var contenu: String { verrou.withLock { texte } }
        func lire() async throws -> String {
            if injoignable { throw VisibiliteServices.Erreur.transport("Le serveur est injoignable.") }
            return verrou.withLock { texte }
        }
        func ecrire(_ contenu: String) async throws {
            if injoignable { throw VisibiliteServices.Erreur.transport("Le serveur est injoignable.") }
            verrou.withLock { texte = contenu; ecritures += 1 }
        }
    }

    private let fichier = """
    services:
      - id: docker-zeta
        name: Zeta
        type: docker
        container: zeta
        monitored_by:
          - mac
      - id: a-manuel
        name: Alpha
        type: http
        manual: true
        monitored_by:
          - mac
          - serveur
      - id: b-manuel
        name: bravo
        type: tcp
        manual: true
        monitored_by:
          - serveur
    """ + "\n"

    private var dossier: URL!

    override func setUpWithError() throws {
        dossier = FileManager.default.temporaryDirectory.appendingPathComponent("modele-visibilite-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dossier) }

    private func modele(_ serveur: FauxServeur) -> ModeleVisibiliteServices {
        ModeleVisibiliteServices(depot: DepotVisibiliteServices(transport: serveur, cache: dossier.appendingPathComponent("services.yaml")))
    }

    // MARK: Lire

    func testLaListeSeLitTrieeParCategoriePuisParNom() async {
        let m = modele(FauxServeur(fichier))
        await m.charger()
        XCTAssertTrue(m.charge)
        XCTAssertNil(m.phrase)
        XCTAssertFalse(m.depuisLaCopieLocale)
        // Manuels (par nom, sans tenir compte de la casse) avant les conteneurs.
        XCTAssertEqual(m.lignes.map(\.id), ["a-manuel", "b-manuel", "docker-zeta"])
        XCTAssertEqual(m.nombreSurveilles, 2)
    }

    func testUnServeurInjoignableSansCopieLocaleDitPourquoi() async {
        let serveur = FauxServeur(fichier); serveur.injoignable = true
        let m = modele(serveur)
        await m.charger()
        XCTAssertTrue(m.charge)
        XCTAssertEqual(m.lignes, [])
        XCTAssertEqual(m.phrase, "Le serveur est injoignable.")
    }

    func testUnServeurInjoignableAvecCopieLocaleMontreLaListeSansPermettreDeLaChanger() async throws {
        let serveur = FauxServeur(fichier)
        let m = modele(serveur)
        await m.charger()                 // remplit la copie locale
        serveur.injoignable = true
        let m2 = modele(serveur)
        await m2.charger()
        XCTAssertTrue(m2.depuisLaCopieLocale)
        XCTAssertEqual(m2.lignes.count, 3)
        XCTAssertTrue(m2.phrase?.contains("copie locale") == true, m2.phrase ?? "")
        await m2.basculer("a-manuel", visible: false)
        XCTAssertEqual(serveur.ecritures, 0, "une liste lue en copie locale ne se modifie pas")
    }

    // MARK: Basculer

    func testBasculerRetireMacEtLaListeSeMetAJour() async {
        let serveur = FauxServeur(fichier)
        let m = modele(serveur)
        await m.charger()
        await m.basculer("a-manuel", visible: false)
        XCTAssertNil(m.echec)
        XCTAssertEqual(m.lignes.first { $0.id == "a-manuel" }?.visibleMac, false)
        XCTAssertEqual(m.nombreSurveilles, 1)
        XCTAssertEqual(serveur.ecritures, 1)
        XCTAssertTrue(m.enCours.isEmpty)
        // Le fichier distant ne perd que « mac » de ce service : l'autre sonde (serveur) reste.
        XCTAssertTrue(serveur.contenu.contains("      - serveur"))
    }

    func testBasculerUnServiceDejaDansCetEtatNEcritRien() async {
        let serveur = FauxServeur(fichier)
        let m = modele(serveur)
        await m.charger()
        await m.basculer("a-manuel", visible: true)
        XCTAssertEqual(serveur.ecritures, 0)
    }

    func testUnEchecDeBasculeEstDitEtLaListeResteCommeAvant() async {
        let serveur = FauxServeur(fichier)
        let m = modele(serveur)
        await m.charger()
        serveur.injoignable = true
        await m.basculer("a-manuel", visible: false)
        XCTAssertEqual(m.echec, "Le serveur est injoignable.")
        XCTAssertEqual(m.lignes.first { $0.id == "a-manuel" }?.visibleMac, true)
    }

    // MARK: Pur

    func testFiltrerParRechercheCategorieEtSurveillance() async {
        let m = modele(FauxServeur(fichier))
        await m.charger()
        let toutes = m.lignes
        func ids(_ r: String = "", f: ModeleVisibiliteServices.Filtre = .tous, s: Bool = false) -> [String] {
            ModeleVisibiliteServices.filtrer(toutes, recherche: r, filtre: f, seulementSurveilles: s).map(\.id)
        }
        XCTAssertEqual(ids(), ["a-manuel", "b-manuel", "docker-zeta"])
        XCTAssertEqual(ids("ALPHA"), ["a-manuel"], "sans tenir compte de la casse")
        XCTAssertEqual(ids("zeta"), ["docker-zeta"])
        XCTAssertEqual(ids(f: .docker), ["docker-zeta"])
        XCTAssertEqual(ids(s: true), ["a-manuel", "docker-zeta"])
        XCTAssertEqual(ids("  "), ["a-manuel", "b-manuel", "docker-zeta"], "des espaces seuls ne filtrent pas")
        XCTAssertEqual(ids("introuvable"), [])
    }
}
