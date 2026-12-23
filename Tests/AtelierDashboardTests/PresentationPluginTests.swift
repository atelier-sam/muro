import XCTest
import MonitorEngine
@testable import AtelierDashboard

// Ce que le mur montre d'un plugin : quatre règles, toutes dans `PresentationPlugin` (D7 : plus de note
// d'importance, le plugin ne choisit pas sa place).
final class PresentationPluginTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private var epoch0: Int { Int(t0.timeIntervalSince1970) }

    private func lecture(age: Int = 0, statut: String = "ok") throws -> LecturePluginRecue {
        let r = try reponse(reponseJSON(epoch: epoch0 - age, statut: statut))
        return LecturePluginRecue(reponse: r, terminee: true, echec: nil)
    }

    func testSeulUnPluginApprouveEstCandidat() throws {
        let m = try manifestePlugin()
        let l = try lecture()
        let refusees: [EtatApprobation] = [.nonApprouve, .desactive, .refuse, .suspendu([.manifeste])]
        for etat in refusees {
            XCTAssertNil(PresentationPlugin.calculer(manifeste: m, approbation: etat, lecture: l, maintenant: t0), "\(etat)")
        }
        // Témoin positif.
        XCTAssertNotNil(PresentationPlugin.calculer(manifeste: m, approbation: .approuve, lecture: l, maintenant: t0))
    }

    func testAvantLaPremiereLectureLaCaseDitQuElleLit() throws {
        // La personne a rangé ce plugin là : le mur le dessine, il ne disparaît pas (R2). Jamais « muet », jamais vert.
        let m = try manifestePlugin()
        let p = try XCTUnwrap(PresentationPlugin.calculer(manifeste: m, approbation: .approuve, lecture: .aucune, maintenant: t0))
        XCTAssertEqual(p.affichage, .enAttente)
        XCTAssertEqual(p.affichage.statut, .unknown)
    }

    func testUneReponseFraicheSeMontreAvecSonStatut() throws {
        let m = try manifestePlugin()
        for statut in ["ok", "warn", "fail", "unknown"] {
            let p = try XCTUnwrap(PresentationPlugin.calculer(manifeste: m, approbation: .approuve,
                                                              lecture: try lecture(age: 10, statut: statut), maintenant: t0))
            guard case .donnees(let r) = p.affichage else { return XCTFail("\(statut) : attendu des données") }
            XCTAssertEqual(r.statut.rawValue, statut)
            XCTAssertEqual(p.affichage.statut.rawValue, statut)
            XCTAssertTrue(p.fraicheur.estFrais)
        }
    }

    func testSansReponseFraicheJamaisVert() throws {
        let m = try manifestePlugin(relecture: 60)
        // 3 × 60 s = 180 s : à la limite il est encore frais, une seconde de plus il est muet.
        let limite = try XCTUnwrap(PresentationPlugin.calculer(manifeste: m, approbation: .approuve,
                                                               lecture: try lecture(age: 180), maintenant: t0))
        guard case .donnees = limite.affichage else { return XCTFail("à 180 s il est encore frais") }
        for age in [181, 600, 86_400] {
            let p = try XCTUnwrap(PresentationPlugin.calculer(manifeste: m, approbation: .approuve,
                                                              lecture: try lecture(age: age, statut: "ok"), maintenant: t0))
            guard case .muet(let phrase, _) = p.affichage else { return XCTFail("\(age) s : attendu muet") }
            XCTAssertTrue(phrase.hasPrefix("Muet depuis"), phrase)
            XCTAssertEqual(p.affichage.statut, .unknown, "\(age) s : un plugin muet est vert")
        }
        // L'horloge du plugin dans le futur : jamais frais non plus.
        let avance = try XCTUnwrap(PresentationPlugin.calculer(manifeste: m, approbation: .approuve,
                                                               lecture: try lecture(age: -4000), maintenant: t0))
        XCTAssertEqual(avance.affichage.statut, .unknown)
    }

    func testJamaisRepondu_LaRaisonEstDite() throws {
        let m = try manifestePlugin()
        let l = LecturePluginRecue(reponse: nil, terminee: true, echec: EchecLecturePlugin.sortieVide.phrase)
        let p = try XCTUnwrap(PresentationPlugin.calculer(manifeste: m, approbation: .approuve, lecture: l, maintenant: t0))
        XCTAssertEqual(p.affichage, .muet(phrase: "N'a pas encore répondu", raison: EchecLecturePlugin.sortieVide.phrase))
        XCTAssertNil(p.epoch)
    }

    func testUnEchecPerimeNEstPasUnEchecAffiche() throws {
        // Un plugin muet dont la dernière réponse disait « fail » n'est pas « en panne » : il est muet. C'est ce qui
        // empêche une réponse figée de tenir le mur en alerte.
        let m = try manifestePlugin()
        let p = try XCTUnwrap(PresentationPlugin.calculer(manifeste: m, approbation: .approuve,
                                                          lecture: try lecture(age: 9999, statut: "fail"), maintenant: t0))
        XCTAssertEqual(p.affichage.statut, .unknown)
    }

    func testLesFormesSontCellesDuManifesteDansSonOrdre() throws {
        let m = try manifestePlugin(formes: ["wide", "small", "tall"])
        let p = try XCTUnwrap(PresentationPlugin.calculer(manifeste: m, approbation: .approuve, lecture: try lecture(), maintenant: t0))
        XCTAssertEqual(p.formes, [.wide, .small, .tall])
    }
}
