import AppKit
import Observation
import XCTest
@testable import AtelierDashboard

// `PresenceApp` : la seule porte des boucles de DONNÉES du mur (PLAN §1.8, app cachée ≤ 0,5 %, chantier du 23/11). Ce que
// ces tests figent, sans écran ni Spotify :
//   - visible, la boucle tourne à sa période ;
//   - occultée, elle s'ARRÊTE : plus un tour (égalité stricte des comptes), sa tâche dort sur une continuation (`attendants`)
//     et ne tient AUCUNE minuterie (`echeancesEnCours == 0`) ;
//   - `auCache` (la capture audio) est appelé UNE fois par occultation ;
//   - au retour à l'écran, un tour part AUSSITÔT, même avec une période d'une heure (l'état est relu une fois, tout de suite) ;
//   - `.veille` : occultée, un tour lent seulement (une minuterie, la veille), et le retour coupe l'attente ;
//   - l'annulation libère une boucle suspendue (jamais une tâche qui fuit) ;
//   - la notification d'occlusion de l'app est la source, et `poser` est idempotent.
// Les attentes sont des CONDITIONS (sous charge, un `sleep` fixe ne prouve rien) ; les « rien ne bouge » sont des égalités
// prises APRÈS que la boucle s'est endormie.

@MainActor
final class PresenceAppTests: XCTestCase {

    /// Un compteur de tours lisible depuis la boucle et depuis le test (même acteur : le principal).
    private final class Tours: @unchecked Sendable { var n = 0; var cache = 0 }
    private final class Fini: @unchecked Sendable { var oui = false }
    private final class Reveils: @unchecked Sendable { var n = 0 }

    private func attendre(_ condition: @MainActor () -> Bool, secondes: Double = 5) async -> Bool {
        let fin = Date().addingTimeInterval(secondes)
        while !condition(), Date() < fin { try? await Task.sleep(for: .milliseconds(5)) }
        return condition()
    }

    /// Lance une boucle et rend sa tâche, plus un drapeau « la boucle a rendu la main ».
    private func lancer(_ p: PresenceApp, _ t: Tours, periode: Duration, cache: PresenceApp.Cache = .suspendu)
        -> (tache: Task<Void, Never>, fini: Fini) {
        let fini = Fini()
        let tache = Task { @MainActor in
            await p.boucler(periode: periode, cache: cache, auCache: { t.cache += 1 }) { t.n += 1 }
            fini.oui = true
        }
        return (tache, fini)
    }

    // MARK: Visible

    func testVisibleLaBoucleTourneASaPeriode() async {
        let p = PresenceApp(visible: true), t = Tours()
        let (tache, fini) = lancer(p, t, periode: .milliseconds(10))
        let tourne = await attendre { t.n >= 4 }
        XCTAssertTrue(tourne, "visible : un tour à chaque période")
        XCTAssertEqual(t.cache, 0, "visible : `auCache` n'est jamais appelé")
        tache.cancel()
        let rendu = await attendre { fini.oui }
        XCTAssertTrue(rendu, "annulée, la boucle rend la main")
        XCTAssertEqual(p.attendants, 0)
        XCTAssertEqual(p.echeancesEnCours, 0, "annulée, aucune minuterie ne reste")
    }

    // MARK: Occultée

    func testOccultee_PlusAucunTourEtAucuneMinuterie() async throws {
        let p = PresenceApp(visible: true), t = Tours()
        let (tache, fini) = lancer(p, t, periode: .milliseconds(10))
        let d = await attendre { t.n >= 2 }
        XCTAssertTrue(d)

        p.poser(visible: false)
        let dort = await attendre { p.attendants == 1 }
        XCTAssertTrue(dort, "occultée, la tâche dort sur une continuation")
        XCTAssertEqual(p.echeancesEnCours, 0, "occultée : aucune minuterie du mur en attente")
        XCTAssertEqual(t.cache, 1, "`auCache` appelé UNE fois à l'occultation")

        let figee = t.n
        try await Task.sleep(for: .milliseconds(200))   // vingt périodes : un seul tour de plus prouverait la fuite
        XCTAssertEqual(t.n, figee, "occultée, la boucle ne fait plus un seul tour")
        XCTAssertEqual(t.cache, 1)
        XCTAssertEqual(p.echeancesEnCours, 0)

        tache.cancel()
        let rendu = await attendre { fini.oui }
        XCTAssertTrue(rendu, "une boucle suspendue s'annule : la tâche ne fuit pas")
        XCTAssertEqual(p.attendants, 0, "l'annulation libère la continuation")
    }

    /// App occultée dès le départ : pas un seul tour, avant même la première période.
    func testOccultee_DesLeDepartAucunTour() async throws {
        let p = PresenceApp(visible: false), t = Tours()
        let (tache, fini) = lancer(p, t, periode: .milliseconds(10))
        let dort = await attendre { p.attendants == 1 }
        XCTAssertTrue(dort)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(t.n, 0, "app occultée au lancement : aucun relevé")
        XCTAssertEqual(t.cache, 1)
        tache.cancel()
        let rendu = await attendre { fini.oui }
        XCTAssertTrue(rendu)
    }

    func testAuCacheUneFoisParOccultation() async {
        let p = PresenceApp(visible: true), t = Tours()
        let (tache, fini) = lancer(p, t, periode: .milliseconds(10))
        let d = await attendre { t.n >= 1 }
        XCTAssertTrue(d)
        p.poser(visible: false)
        _ = await attendre { p.attendants == 1 }
        XCTAssertEqual(t.cache, 1)
        p.poser(visible: true)
        let reprise = await attendre { t.n >= 3 && p.attendants == 0 }
        XCTAssertTrue(reprise)
        XCTAssertEqual(t.cache, 1, "le retour à l'écran n'appelle pas `auCache`")
        p.poser(visible: false)
        _ = await attendre { p.attendants == 1 }
        XCTAssertEqual(t.cache, 2, "une seconde occultation : un second appel, un seul")
        tache.cancel()
        _ = await attendre { fini.oui }
    }

    // MARK: Retour à l'écran

    func testRetourALEcranUnTourAussitotMemeAvecUneHeureDePeriode() async throws {
        let p = PresenceApp(visible: true), t = Tours()
        let (tache, fini) = lancer(p, t, periode: .seconds(3600))
        let premier = await attendre { t.n == 1 }
        XCTAssertTrue(premier, "le premier tour part tout de suite")
        let enVeille = await attendre { p.echeancesEnCours == 1 }
        XCTAssertTrue(enVeille, "visible : une seule minuterie, la période")

        p.poser(visible: false)
        let dort = await attendre { p.attendants == 1 && p.echeancesEnCours == 0 }
        XCTAssertTrue(dort, "l'occultation coupe l'attente de la période : plus de minuterie")
        XCTAssertEqual(t.n, 1)

        p.poser(visible: true)
        let relu = await attendre { t.n == 2 }
        XCTAssertTrue(relu, "au retour à l'écran l'état est relu aussitôt, sans attendre l'heure")
        tache.cancel()
        _ = await attendre { fini.oui }
        XCTAssertEqual(p.echeancesEnCours, 0)
    }

    func testPlusieursBouclesRepartentEnsembleAuRetour() async {
        let p = PresenceApp(visible: false)
        let a = Tours(), b = Tours()
        let (ta, fa) = lancer(p, a, periode: .seconds(3600))
        let (tb, fb) = lancer(p, b, periode: .seconds(3600))
        let dorment = await attendre { p.attendants == 2 }
        XCTAssertTrue(dorment)
        XCTAssertEqual(a.n + b.n, 0)
        p.poser(visible: true)
        let reparties = await attendre { a.n == 1 && b.n == 1 }
        XCTAssertTrue(reparties, "une seule source réveille toutes les boucles")
        ta.cancel(); tb.cancel()
        _ = await attendre { fa.oui && fb.oui }
    }

    // MARK: Veille

    /// `.veille` : occultée, la boucle ne se fige pas, elle passe à sa période lente. Une minuterie (la veille) et un
    /// tour d'entrée dans la veille ; plus rien d'autre avant l'échéance ; le retour coupe l'attente.
    func testVeilleOccultee_UneMinuterieLenteEtLeRetourLaCoupe() async throws {
        let p = PresenceApp(visible: true), t = Tours()
        let (tache, fini) = lancer(p, t, periode: .milliseconds(10), cache: .veille(.seconds(3600)))
        let d = await attendre { t.n >= 2 }
        XCTAssertTrue(d)

        p.poser(visible: false)
        // Un tour d'entrée en veille, puis la minuterie lente : une seule échéance, la veille.
        let veille = await attendre { p.attendants == 1 && p.echeancesEnCours == 1 }
        XCTAssertTrue(veille, "veille : l'attente porte UNE minuterie, la veille")
        let fige = t.n
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(t.n, fige, "veille d'une heure : aucun tour avant l'échéance (la période de 10 ms est abandonnée)")
        XCTAssertEqual(t.cache, 1)

        p.poser(visible: true)
        let relu = await attendre { t.n > fige }
        XCTAssertTrue(relu, "le retour à l'écran coupe la veille : relevé aussitôt")
        tache.cancel()
        let rendu = await attendre { fini.oui }
        XCTAssertTrue(rendu)
        XCTAssertEqual(p.echeancesEnCours, 0)
    }

    func testVeilleCourteTourneVraimentCaches() async {
        let p = PresenceApp(visible: false), t = Tours()
        let (tache, fini) = lancer(p, t, periode: .seconds(3600), cache: .veille(.milliseconds(15)))
        let tourne = await attendre { t.n >= 3 }
        XCTAssertTrue(tourne, "occultée en veille, un tour toutes les `veille`")
        XCTAssertEqual(t.cache, 1)
        tache.cancel()
        let rendu = await attendre { fini.oui }
        XCTAssertTrue(rendu)
    }

    // MARK: Attendre

    func testAttendreRendLaMainAussitotSiDejaDansLEtat() async {
        let p = PresenceApp(visible: true)
        await p.attendre(visible: true)
        XCTAssertEqual(p.attendants, 0)
        XCTAssertEqual(p.echeancesEnCours, 0)
    }

    func testAttendreAvecEcheanceSeReveilleAuPlusTard() async {
        let p = PresenceApp(visible: false)
        let fini = Fini()
        let tache = Task { @MainActor in
            await p.attendre(visible: true, auPlus: .milliseconds(30))
            fini.oui = true
        }
        let rendu = await attendre { fini.oui }
        XCTAssertTrue(rendu, "l'échéance réveille l'attente sans retour à l'écran")
        XCTAssertFalse(p.visible)
        XCTAssertEqual(p.attendants, 0)
        XCTAssertEqual(p.echeancesEnCours, 0, "l'échéance consommée est retirée")
        _ = await tache.value
    }

    // MARK: La source

    func testPoserEstIdempotentEtNeNotifieQueUnChangement() {
        let p = PresenceApp(visible: true)
        let r = Reveils()
        func suivre() { withObservationTracking { _ = p.visible } onChange: { r.n += 1 } }
        suivre()
        p.poser(visible: true)
        XCTAssertEqual(r.n, 0, "une valeur identique ne réveille rien")
        p.poser(visible: false)
        XCTAssertEqual(r.n, 1)
        XCTAssertFalse(p.visible)
        p.poser(visible: false)
        XCTAssertEqual(r.n, 1)
    }

    func testSurveillerLitLOcclusionSurLaNotificationDeLApp() async {
        let centre = NotificationCenter()
        let p = PresenceApp(visible: true)
        let fenetre = Fini()   // `oui` = la fenêtre est visible
        fenetre.oui = true
        p.surveiller(centre: centre, lire: { fenetre.oui })
        fenetre.oui = false
        centre.post(name: NSApplication.didChangeOcclusionStateNotification, object: nil)
        let occultee = await attendre { !p.visible }
        XCTAssertTrue(occultee, "la notification d'occlusion de l'app pose l'état")
        fenetre.oui = true
        centre.post(name: NSApplication.didChangeOcclusionStateNotification, object: nil)
        let revenue = await attendre { p.visible }
        XCTAssertTrue(revenue)
    }

    func testSurveillerEstIdempotent() async {
        let centre = NotificationCenter()
        let p = PresenceApp(visible: true)
        p.surveiller(centre: centre, lire: { false })
        // Un second appel avec une AUTRE porte de lecture n'ajoute pas d'abonné : la première porte reste la seule.
        p.surveiller(centre: centre, lire: { true })
        centre.post(name: NSApplication.didChangeOcclusionStateNotification, object: nil)
        let occultee = await attendre { !p.visible }
        XCTAssertTrue(occultee, "le premier abonnement tient, le second n'a rien ajouté")
    }
}
