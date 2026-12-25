import XCTest
import MonitorEngine
@testable import AtelierDashboard

/// Ce que la carte Services nomme, compte en « + N » et détaille, dans la place qu'elle a (pur).
@MainActor
final class PlanServicesTests: XCTestCase {
    private typealias P = PlanServices

    /// La haute (2 × 2) de la dalle, puis le deux-par-un et la colonne.
    private func haute(_ pannes: Int, _ autres: Int, _ sains: Int, journal: Bool = true) -> P.Dessin {
        P.dessin(largeur: 318, hauteur: 328, pannes: pannes, autres: autres, sains: sains, journal: journal)
    }
    private func moyenne(_ pannes: Int, _ autres: Int, _ sains: Int) -> P.Dessin {
        P.dessin(largeur: 318, hauteur: 138, pannes: pannes, autres: autres, sains: sains, journal: true)
    }

    /// Rien ne disparaît sans être compté : nommés + détaillé + cachés = tous les services.
    func testRienNeSePerd() {
        for largeur in [146.0, 318, 509] {
            for hauteur in [138.0, 328, 560] {
                for (pannes, autres, sains) in [(0, 0, 1), (0, 0, 50), (1, 0, 0), (1, 2, 9), (3, 1, 12), (6, 0, 33), (39, 0, 0)] {
                    let d = P.dessin(largeur: largeur, hauteur: hauteur, pannes: pannes, autres: autres, sains: sains, journal: true)
                    let detaille = d.detail == .aucun ? 0 : 1
                    XCTAssertEqual(d.nommes + detaille + d.pannesCachees + d.autresCaches + d.sainsCaches, pannes + autres + sains,
                                   "\(largeur)x\(hauteur) \(pannes)/\(autres)/\(sains) \(d)")
                }
            }
        }
    }

    /// Le bloc, les lignes et le « + N » tiennent dans la place : jamais une carte plus haute que sa case.
    func testToutTientDansLaPlace() {
        for largeur in [146.0, 318, 509] {
            for hauteur in [138.0, 200, 328, 560] {
                for (pannes, autres, sains) in [(0, 0, 3), (0, 0, 50), (1, 0, 3), (3, 1, 12), (39, 0, 0)] {
                    let d = P.dessin(largeur: largeur, hauteur: hauteur, pannes: pannes, autres: autres, sains: sains, journal: true)
                    let enTete: CGFloat = d.aCote ? 0 : (d.bandeau ? P.enTeteBandeau : (largeur < P.largeurEtroite ? 82 : 92))
                    var rangees = (d.nommes + d.colonnes - 1) / d.colonnes + (d.aPied ? 1 : 0)
                    var h = CGFloat(rangees) * d.hauteurLigne + CGFloat(max(0, rangees - 1)) * P.ecart
                    if d.detail != .aucun { h += d.detail.hauteur + (rangees > 0 ? 8 : 0); rangees += 1 }
                    XCTAssertLessThanOrEqual(h + enTete, hauteur + 0.5, "\(largeur)x\(hauteur) \(pannes)/\(autres)/\(sains) \(d)")
                }
            }
        }
    }

    /// La règle principale : une panne passe en tête, détaillée, avec son bouton de copie.
    func testLaPanneEstDetailleeAvecSonBouton() {
        XCTAssertEqual(haute(1, 0, 3).detail, .complet)
        XCTAssertEqual(haute(1, 0, 3, journal: false).detail, .sansJournal)
        XCTAssertTrue(moyenne(1, 0, 3).detail.bouton)
        XCTAssertTrue(moyenne(3, 0, 12).detail.bouton)
        XCTAssertEqual(haute(0, 1, 3).detail, .aucun)
        // En 2 × 1, à droite : ce qui ne va pas, les sains se comptent.
        XCTAssertEqual(moyenne(0, 1, 3).nommes, 1)
        XCTAssertEqual(P.reste(moyenne(0, 1, 3)), "3 en service")
    }

    func testPlusieursPannesResumentLesSains() {
        let d = haute(3, 0, 12)
        XCTAssertEqual(d.nommes, 2)
        XCTAssertEqual(d.sainsCaches, 12)
        XCTAssertEqual(P.reste(d), "12 en service")
        XCTAssertEqual(haute(39, 0, 0).pannesCachees + haute(39, 0, 0).nommes, 38)
        XCTAssertTrue(P.reste(haute(39, 0, 0))!.hasSuffix("en panne"))
    }

    func testDeuxColonnesAuDelaDeHuitLignesEtPeuDeLignesGrandissentSansSEcarter() {
        XCTAssertEqual(haute(0, 0, 8).colonnes, 1)
        XCTAssertEqual(haute(0, 0, 12).colonnes, 2)
        XCTAssertNil(P.reste(haute(0, 0, 12)))
        let trois = haute(0, 0, 3)
        XCTAssertTrue(trois.grand)
        XCTAssertEqual(trois.hauteurLigne, P.ligneGrande)
        // Un seul service : la même ligne, jamais étirée à la hauteur de la carte.
        XCTAssertEqual(haute(0, 0, 1).hauteurLigne, P.ligneGrande)
        XCTAssertEqual(moyenne(0, 0, 6).colonnes, 2)
    }

    func testLeCompteNeDitJamaisVertSansMesure() {
        var vieux = ServiceItem(name: "a", status: .warn, meta: "", log: nil)
        vieux.nonVerifie = true
        let t = TriServices([vieux, ServiceItem(name: "b", status: .ok, meta: "OK", log: nil)])
        XCTAssertEqual(t.compte, 1)
        XCTAssertEqual(t.total, 2)
        XCTAssertEqual(t.mot, "1 à vérifier")
    }

    func testLesDurees() {
        let t = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNil(P.depuis(nil, t))
        XCTAssertNil(P.depuis(t.addingTimeInterval(60), t))
        XCTAssertEqual(P.depuis(t.addingTimeInterval(-840), t), "depuis 14 min")
        XCTAssertEqual(P.depuis(t.addingTimeInterval(-7200), t), "depuis 2 h")
        XCTAssertEqual(P.nonVerifie(vu: nil, t), "pas encore vérifié")
        XCTAssertEqual(P.nonVerifie(vu: t.addingTimeInterval(-720), t), "vu il y a 12 min")
    }

    func testUnTexteSeCoupeEnFinDeMot() {
        XCTAssertEqual(P.coupes("Anticonstitutionnellement"), ["Anticonstitutionnellement"])
        XCTAssertEqual(P.coupes("la grande salle"), ["la grande salle", "la grande…", "la…"])
    }

    /// Le moteur dit depuis quand : la carte le reprend ; une mesure trop vieille n'est pas « en service ».
    func testLeFichierDuMoteurDonneLaDateEtLaPeremption() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let etat = """
        {"a":{"status":"down","status_since_ts":1999000,"last_check_ts":1999990,"history":[[1999990,"down","HTTP 502",0]]},
         "b":{"status":"ok","last_check_ts":1999000,"history":[[1999000,"ok","",12]]}}
        """
        let items = ServicesParser.parse(state: Data(etat.utf8), config: nil, now: now)
        XCTAssertEqual(items.first { $0.name == "a" }?.depuis, Date(timeIntervalSince1970: 1_999_000))
        XCTAssertEqual(items.first { $0.name == "b" }?.nonVerifie, true)
        XCTAssertEqual(items.first { $0.name == "b" }?.vu, Date(timeIntervalSince1970: 1_999_000))
    }
}
