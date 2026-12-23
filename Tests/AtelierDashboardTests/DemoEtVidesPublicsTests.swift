import XCTest
@testable import AtelierDashboard

// P4b (01/12) : la démonstration et les tuiles vides d'une installation NEUVE. La capture du mur public de P4 montrait deux
// rendez-vous de l'atelier (un client, une réparation, « à l'atelier ») : ils sont au produit privé, le produit public
// n'a que deux rendez-vous inventés, sans personne ni lieu (23/12), et une tuile sans source dit comment en brancher une.
final class DemoEtVidesPublicsTests: XCTestCase {

    // MARK: La démonstration

    private static let inventes = ["Dentiste", "Déjeuner d'équipe"]

    func testLaDemoNeutreNAQueDesRendezVousInventes() {
        XCTAssertEqual(NomsDeDemo.neutres.rendezVous.map(\.titre), Self.inventes)
        XCTAssertTrue(NomsDeDemo.neutres.rendezVous.allSatisfy { $0.lieu.isEmpty })
        XCTAssertNil(NomsDeDemo.neutres.rendezVousImminent)
        XCTAssertEqual(DisplayState.demo(.neutres).appointments.count, 2)
    }

    func testLesScenariosNeutresNePromettentAucunRendezVousImminent() {
        let scenarios = ScenariosDemo.tous(noms: .neutres)
        XCTAssertNil(scenarios.first { $0.nom == "rdv-imminent" }, "pas de « Rendez-vous dans 18 minutes » dans la démonstration publique")
        XCTAssertEqual(scenarios.first { $0.nom == "musique" }?.titre, "Musique en cours")
        for s in scenarios { XCTAssertTrue(s.etat.appointments.count <= 2, s.nom) }
    }

    // MARK: Le vide des rendez-vous

    func testLePhraseDuVideSuitLEtatDeLAgenda() {
        XCTAssertEqual(RdvTuilePlan.vide(attente: false, sansAgenda: false), .aucunAVenir)
        XCTAssertEqual(RdvTuilePlan.vide(attente: true, sansAgenda: false), .chargement)
        XCTAssertEqual(RdvTuilePlan.vide(attente: false, sansAgenda: true), .sansAgenda)
        XCTAssertEqual(RdvTuilePlan.vide(attente: true, sansAgenda: true), .sansAgenda, "jamais un chargement sans source")
    }

    func testSansAgendaLaTuileCompteSesDeuxLignes() {
        let normale = RdvTuilePlan.liste(total: 0, disponible: 200)
        let sans = RdvTuilePlan.liste(total: 0, disponible: 200, sansAgenda: true)
        XCTAssertEqual(sans.hauteur - normale.hauteur, InvitationPlan.hauteurTuile - RdvTuilePlan.hauteurVide,
                       "l'invitation (titre, promesse, bouton) à la place de la phrase d'une ligne")
        XCTAssertEqual(RdvTuilePlan.hauteurNaturelleTuile(total: 0, marge: 18), normale.hauteur + 36,
                       "un agenda branché garde la hauteur d'avant (le mur de l'atelier ne bouge pas)")
    }

    func testUnConnecteurRetireGardeSaPhrase() {
        var d = DisplayState.empty
        d.sansAgenda = true
        XCTAssertTrue(d.agendaABrancher)
        d.retraitAgenda = "agenda"
        XCTAssertFalse(d.agendaABrancher, "« Connexion retirée · Reconnecter » dit déjà le chemin du retour")
        XCTAssertFalse(DisplayState.mock.agendaABrancher, "un état construit à la main a son agenda")
        XCTAssertFalse(DisplayState.mock.servicesAConfigurer)
    }
}
