import XCTest
@testable import AtelierDashboard

// Les paroles sur choix (24/12) : éteintes tant que la personne n'a pas répondu, dans un produit qui le demande ; rien ne change
// ailleurs. Des préférences jetables, jamais celles de l'app.
@MainActor
final class ParolesSurChoixTests: XCTestCase {
    private func preferences(_ valeur: Bool? = nil) -> UserDefaults {
        let nom = "paroles-\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: nom)!
        if let valeur { ud.set(valeur, forKey: SettingsStore.cleParoles) }
        addTeardownBlock { ud.removePersistentDomain(forName: nom) }
        return ud
    }

    func testSansReponseRienNePartEtLaQuestionAttend() {
        let ud = preferences()
        let s = SettingsStore(defaults: ud, parolesSurChoix: true)
        XCTAssertTrue(s.parolesAChoisir)
        XCTAssertFalse(s.chercherLesParoles)
        XCTAssertFalse(SettingsStore.parolesPermises(ud, surChoix: true))
        XCTAssertNil(ud.object(forKey: SettingsStore.cleParoles), "ouvrir l'app n'est pas répondre")
    }

    func testUneReponseVautPourToujours() {
        for oui in [true, false] {
            let ud = preferences()
            let s = SettingsStore(defaults: ud, parolesSurChoix: true)
            s.repondreAuxParoles(oui)
            XCTAssertFalse(s.parolesAChoisir)
            XCTAssertEqual(s.chercherLesParoles, oui)
            XCTAssertEqual(s.showLyrics, oui, "oui, c'est les voir")
            let relance = SettingsStore(defaults: ud, parolesSurChoix: true)
            XCTAssertFalse(relance.parolesAChoisir)
            XCTAssertEqual(relance.chercherLesParoles, oui)
        }
    }

    func testUnReglageDejaPoseGardeSaValeur() {
        for pose in [true, false] {
            let s = SettingsStore(defaults: preferences(pose), parolesSurChoix: true)
            XCTAssertFalse(s.parolesAChoisir)
            XCTAssertEqual(s.chercherLesParoles, pose)
        }
    }

    func testLInterrupteurDesReglagesRepondAussi() {
        let s = SettingsStore(defaults: preferences(), parolesSurChoix: true)
        s.chercherLesParoles = false
        XCTAssertFalse(s.parolesAChoisir)
    }

    func testLAtelierNeDemandeRienEtLesCherche() {
        XCTAssertFalse(ProduitDashboard.parolesSurChoix)
        let s = SettingsStore(defaults: preferences())
        XCTAssertFalse(s.parolesAChoisir)
        XCTAssertTrue(s.chercherLesParoles)
    }
}
