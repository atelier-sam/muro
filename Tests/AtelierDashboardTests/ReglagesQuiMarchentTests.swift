import XCTest
import SwiftUI
import AppKit
import MonitorEngine
@testable import AtelierDashboard

// « Chaque option des Réglages fait ce qu'elle dit » (audit du 30/11 ; « la plupart des options dans les réglages ne
// fonctionnent pas »). Un test par COMPORTEMENT : le geste de la page, puis ce que le mur, macOS ou le modèle partagé en
// retiennent. Les gestes vers macOS passent par des faux (`FauxServiceOuverture`, `FauxCentreNotifications`) : un test ne
// s'inscrit jamais à la connexion de la personne et ne lui demande jamais rien.
//
// Deux façons de prouver ont été écartées : un test d'interface (XCUITest) est lourd et lent sur ce banc et ne dit pas mieux
// l'effet ; un grep des lecteurs prouve la plomberie, pas l'effet. Ici, le geste passe par le MÊME code que la page.

/// macOS, côté ouverture à la connexion : ce qu'il retient, et ce qu'il refuse.
@MainActor
final class FauxServiceOuverture: ServiceOuverture {
    var statut: StatutOuverture
    /// L'erreur que macOS lève à l'inscription (copie non signée, refus).
    var refusInscription: Error?
    /// Ce que macOS retient après une inscription acceptée (`aAutoriser` : l'accord reste à donner dans Réglages Système).
    var apresInscription: StatutOuverture = .active
    private(set) var reglagesOuverts = 0

    init(statut: StatutOuverture) { self.statut = statut }

    func inscrire() throws {
        if let refusInscription { throw refusInscription }
        statut = apresInscription
    }
    func desinscrire() throws { statut = .inactive }
    func ouvrirReglagesSysteme() { reglagesOuverts += 1 }
}

/// macOS, côté notifications : ce qu'il permet, et ce qu'il répond à la demande d'accord.
actor FauxCentreNotifications: CentreNotificationsMac {
    private var etat: StatutNotificationsMac
    /// Ce que la personne répond à la fenêtre de macOS.
    private let reponse: StatutNotificationsMac
    private(set) var demandes = 0

    init(_ etat: StatutNotificationsMac, reponse: StatutNotificationsMac = .autorisees) {
        self.etat = etat
        self.reponse = reponse
    }

    func statut() async -> StatutNotificationsMac { etat }
    func demander() async {
        demandes += 1
        // macOS ne montre sa fenêtre qu'une fois : après un refus, une demande ne change rien.
        if etat == .aDemander { etat = reponse }
    }
}

@MainActor
final class ReglagesQuiMarchentTests: XCTestCase {

    private struct RefusMacOS: LocalizedError {
        var errorDescription: String? { "Operation not permitted" }
    }

    // MARK: Général › Lancer au démarrage de la session

    /// AVANT : l'interrupteur restait allumé quand macOS refusait (l'erreur était avalée). Il dit maintenant ce que macOS retient.
    func testDemarrageRefuseParMacOSResteEteintEtDitPourquoi() {
        let macos = FauxServiceOuverture(statut: .inactive)
        macos.refusInscription = RefusMacOS()
        let modele = ModeleDemarrage(service: macos)

        modele.basculer(true)

        XCTAssertFalse(modele.plan.allume, "macOS n'a rien inscrit : l'interrupteur ne peut pas se dire allumé")
        XCTAssertEqual(modele.plan.phrase, "macOS a refusé : Operation not permitted")
        XCTAssertTrue(modele.plan.ambre)
    }

    func testDemarrageAccepteSAllume() {
        let macos = FauxServiceOuverture(statut: .inactive)
        let modele = ModeleDemarrage(service: macos)

        modele.basculer(true)
        XCTAssertTrue(modele.plan.allume)
        XCTAssertNil(modele.plan.phrase)
        XCTAssertEqual(macos.statut, .active)

        modele.basculer(false)
        XCTAssertFalse(modele.plan.allume)
        XCTAssertEqual(macos.statut, .inactive)
    }

    /// Inscrite mais pas encore permise : la page le dit et mène aux Réglages Système (le seul endroit où l'accord se donne).
    func testDemarrageEnAttenteDAccordLeDitEtOuvreLesReglagesSysteme() {
        let macos = FauxServiceOuverture(statut: .inactive)
        macos.apresInscription = .aAutoriser
        let modele = ModeleDemarrage(service: macos)

        modele.basculer(true)

        XCTAssertTrue(modele.plan.allume)
        XCTAssertEqual(modele.plan.phrase, PlanDemarrage.phraseAAutoriser)
        XCTAssertTrue(modele.plan.ouvrirReglages)
        modele.ouvrirReglagesSysteme()
        XCTAssertEqual(macos.reglagesOuverts, 1)

        // L'accord donné dans Réglages Système, on revient : la page relit macOS.
        macos.statut = .active
        modele.relire()
        XCTAssertNil(modele.plan.phrase)
        XCTAssertFalse(modele.plan.ouvrirReglages)
    }

    func testDemarrageHorsApplicationEstGriseAvecSaRaison() {
        let plan = ModeleDemarrage(service: FauxServiceOuverture(statut: .horsApplication)).plan
        XCTAssertFalse(plan.actif)
        XCTAssertFalse(plan.allume)
        XCTAssertEqual(plan.phrase, PlanDemarrage.phraseHorsApplication, "un contrôle grisé dit pourquoi")
    }

    // MARK: Notifications › Sur ce Mac

    /// AVANT : « Notifier quand un service tombe » était allumé sans que l'accord de macOS soit jamais demandé (seul le bouton
    /// le faisait) : macOS jetait chaque bannière. Allumer l'interrupteur demande maintenant l'accord.
    func testAllumerLesNotificationsDemandeLAccordDeMacOS() async {
        let centre = FauxCentreNotifications(.aDemander)
        let modele = ModeleNotificationsMac(centre: centre, ouvrirURL: { _ in XCTFail("rien à ouvrir") })

        await modele.notifierAllume()

        let demandes = await centre.demandes
        XCTAssertEqual(demandes, 1, "l'accord est demandé dès l'interrupteur allumé")
        XCTAssertEqual(modele.statut, .autorisees)
        XCTAssertEqual(modele.plan(notifier: true).phrase, "Autorisées : macOS les affiche.")
    }

    func testAllumerQuandDejaAutoriseesNeRedemandeRien() async {
        let centre = FauxCentreNotifications(.autorisees)
        let modele = ModeleNotificationsMac(centre: centre, ouvrirURL: { _ in })
        await modele.notifierAllume()
        let demandes = await centre.demandes
        XCTAssertEqual(demandes, 0)
    }

    /// Refusées : macOS ne redemande plus. AVANT, « Autoriser… » ne faisait alors rien ; il mène aux Réglages Système.
    func testRefuseesLeBoutonOuvreLesReglagesSysteme() async {
        let centre = FauxCentreNotifications(.refusees)
        var ouvertes: [URL] = []
        let modele = ModeleNotificationsMac(centre: centre, ouvrirURL: { ouvertes.append($0) })
        await modele.lire()

        let plan = modele.plan(notifier: true)
        XCTAssertEqual(plan.bouton, .ouvrirReglagesSysteme)
        XCTAssertTrue(plan.ambre, "l'interrupteur allumé promet des notifications que macOS n'affichera pas")

        await modele.autoriser()
        XCTAssertEqual(ouvertes, [ModeleNotificationsMac.reglagesSysteme])
        let demandes = await centre.demandes
        XCTAssertEqual(demandes, 0)
    }

    func testPasEncoreDemandeesLaPageLeDitEnAmbreQuandOnVeutNotifier() {
        let allume = PlanNotificationsMac.calculer(statut: .aDemander, notifier: true)
        XCTAssertTrue(allume.ambre)
        XCTAssertEqual(allume.bouton, .autoriser)
        let eteint = PlanNotificationsMac.calculer(statut: .aDemander, notifier: false)
        XCTAssertFalse(eteint.ambre, "rien n'est promis : pas d'alarme")
    }

    // MARK: Notifications › Identifiant du chat

    /// AVANT : un champ vidé disait « Sauvegardé » alors que l'identifiant du gestionnaire de secrets continuait de servir.
    func testUnIdentifiantDeChatVideDitQueLeGestionnaireSert() {
        XCTAssertEqual(ReglagesNotificationsVue.phraseEnregistrement(saisie: "", heure: "19:40"),
                       "Effacé ici · 19:40. Celui du gestionnaire de secrets sert à la place, s'il y en a un.")
        XCTAssertEqual(ReglagesNotificationsVue.phraseEnregistrement(saisie: "123", heure: "19:40"), "Sauvegardé · 19:40")
    }

}
