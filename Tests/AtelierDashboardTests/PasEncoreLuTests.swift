import XCTest
import MonitorEngine
@testable import AtelierDashboard

// « Pas encore lu » n'est pas « indisponible » (régression visible du 09/11 : au lancement, avant le premier relevé, la caisse
// disait « CA indisponible » et l'agenda « Aucun rendez-vous à venir. », alors que rien n'avait été lu).
//
// L'état vient du MODÈLE (`attenteAgenda` posé par `AppModel`), jamais d'une déduction de la vue : `appointments.isEmpty` ne
// dit pas « pas lu », il dit aussi « relevé raté » ou « vraiment vide ». Noms FICTIFS.
//
// P2c : la caisse est sortie en module (`ModuleCaisseTests` garde son attente), les rendez-vous de l'atelier aussi
// (`ModuleAgendaSquareTests` rejoue LEUR source dans la fusion). Ici, la seconde source de l'agenda est FACTICE : la fusion du
// cœur ne connaît qu'une source déclarée (`ModeleDUnite.sourceRendezVous`), jamais une unité par son nom.
@MainActor
final class PasEncoreLuTests: XCTestCase {

    /// Une source de rendez-vous qu'une unité apporterait, sans réseau : ce que le cœur sait d'elle, et rien d'autre.
    private final class SourceFactice: ModeleDUnite {
        var relecture = Relecture(periode: 120, reessai: 30, oubli: 30 * 60)
        var configuree = false

        func sourceRendezVous(maintenant: Date) -> SourceRendezVous? {
            SourceRendezVous(liste: relecture.estPerimee(maintenant: maintenant) ? nil : [], configuree: configuree,
                             lecture: relecture.lectureConnue(maintenant: maintenant), retrait: nil, categorie: .atelier)
        }
    }

    // MARK: Le départ

    func testAuLancementLAgendaEstEnAttente() {
        XCTAssertTrue(DisplayState.empty.attenteAgenda)
        XCTAssertTrue(AppModel().display.attenteAgenda)
    }

    func testUnEtatConstruitALaMainEstDejaReleve() {
        // L'aperçu des Réglages, les bancs et le mock montrent des données : jamais « Chargement… » par défaut.
        XCTAssertFalse(DisplayState.mock.attenteAgenda)
    }

    // MARK: L'agenda

    func testAvantToutReleveAssemblerNeSortPasDeLAttente() {
        let m = AppModel()
        m.agendaConfigure = true
        m.assemblerRdv()
        XCTAssertTrue(m.display.attenteAgenda, "une source configurée jamais tentée : on attend")
        XCTAssertTrue(m.display.appointments.isEmpty)
    }

    func testApresUnReleveReussiMemeVideLAgendaNEstPlusEnAttente() {
        let m = AppModel()
        m.agendaConfigure = true
        m.relectureAgenda.noter(succes: true, maintenant: Date(), cle: 1)
        m.assemblerRdv()
        XCTAssertFalse(m.display.attenteAgenda, "lu et vide : « Aucun rendez-vous à venir. » est une réponse")
        XCTAssertTrue(m.display.appointments.isEmpty)
    }

    func testApresUnReleveRateLAgendaNEstPlusEnAttente() {
        let m = AppModel()
        m.agendaConfigure = true
        m.relectureAgenda.noter(succes: false, maintenant: Date(), cle: 1)
        m.assemblerRdv()
        XCTAssertFalse(m.display.attenteAgenda, "tentée et ratée : la phrase d'aujourd'hui, pas un chargement éternel")
        XCTAssertEqual(m.agenda, .indisponible)
    }

    func testAvecDeuxSourcesOnAttendLaDerniere() {
        // La seconde source est celle qu'une unité apporte (`sourceRendezVous`) : un modèle à part, sans réseau, à la place
        // de ceux du registre.
        let m = AppModel()
        let source = SourceFactice()
        m.modelesDesUnites = [source]
        m.agendaConfigure = true
        source.configuree = true
        m.relectureAgenda.noter(succes: true, maintenant: Date(), cle: 1)
        m.assemblerRdv()
        XCTAssertTrue(m.display.attenteAgenda, "la source de l'unité n'a pas été tentée : un RDV peut encore arriver")
        source.relecture.noter(succes: false, maintenant: Date(), cle: 2)
        m.assemblerRdv()
        XCTAssertFalse(m.display.attenteAgenda)
    }

    func testUneSourceDUniteNonConfigureeNEstPasAttendue() {
        let m = AppModel()
        m.modelesDesUnites = [SourceFactice()]
        m.agendaConfigure = true
        m.relectureAgenda.noter(succes: true, maintenant: Date(), cle: 1)
        m.assemblerRdv()
        XCTAssertFalse(m.display.attenteAgenda, "sans secret, rien à attendre de l'unité")
    }

    func testSansAucuneSourceConfigureeLAgendaNEstPasEnAttente() {
        let m = AppModel()
        m.modelesDesUnites = []
        m.assemblerRdv()
        XCTAssertFalse(m.display.attenteAgenda, "rien à attendre : aucune source configurée")
        XCTAssertEqual(m.agenda, .absent)
    }
}
