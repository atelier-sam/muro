import AppKit
import Observation
import QuartzCore
import SwiftUI
import XCTest
@testable import AtelierDashboard

// Le module `Mouvement` (chantier « Animations de base », phase A) : la table des jetons, leur forme RÉDUITE, la
// préférence « Réduire les animations » (fixe, injectable, qui se relit sur la notification du système), le journal
// des gestes et le délai de glissement dérivé du jeton `page`.
//
// Aucun test ne lit le réglage du Mac qui le joue : `Mouvement.preference` est remplacée par une préférence FIXE et
// remise en place (un Mac de dev en « Réduire » ne doit pas changer le verdict).

/// `onChange` d'Observation est `@Sendable` : un compteur par référence, lu et écrit sur le fil principal.
private final class Compteur: @unchecked Sendable { var n = 0 }

@MainActor
final class MouvementTests: XCTestCase {

    private var preferenceAvant: PreferenceMouvement!

    override func setUp() async throws {
        preferenceAvant = Mouvement.preference
        Mouvement.preference = PreferenceMouvement(reduit: false)
        Mouvement.viderJournal()
    }

    override func tearDown() async throws {
        Mouvement.preference = preferenceAvant
        Mouvement.viderJournal()
    }

    // MARK: - Jetons

    func testChaqueJetonADeUneForme() {
        XCTAssertEqual(Mouvement.Jeton.allCases.count, 20, "un jeton neuf se décide ici, dans la table ET dans AGENTS.md")
        for jeton in Mouvement.Jeton.allCases {
            XCTAssertGreaterThan(jeton.duree, 0, "\(jeton) : une durée nulle serait un changement sec déguisé")
        }
    }

    func testLaTableDesJetonsEstCelleDuPlan() {
        XCTAssertEqual(Mouvement.Jeton.carte.forme, .ressort(reponse: 0.42, amortissement: 0.82))
        XCTAssertEqual(Mouvement.Jeton.page.forme, .ressort(reponse: 0.5, amortissement: 0.9))
        XCTAssertEqual(Mouvement.Jeton.petit.forme, .ressort(reponse: 0.3, amortissement: 0.85))
        XCTAssertEqual(Mouvement.Jeton.fonduCourt.forme, .entreSortie(duree: 0.2))
        XCTAssertEqual(Mouvement.Jeton.fondu.forme, .entreSortie(duree: 0.45))
        XCTAssertEqual(Mouvement.Jeton.theme.forme, .entreSortie(duree: 0.7))
        XCTAssertEqual(Mouvement.Jeton.fond.forme, .entreSortie(duree: 1.6))
        XCTAssertEqual(Mouvement.Jeton.paroles.forme, .ressort(reponse: 0.55, amortissement: 0.9))
        XCTAssertEqual(Mouvement.Jeton.defilement.forme, .sortie(duree: 0.35))
        // V1.7 : le ressort interactif d'un réglage et la progression de la secousse d'un échec.
        XCTAssertEqual(Mouvement.Jeton.reglage.forme, .ressort(reponse: 0.25, amortissement: 0.86))
        XCTAssertEqual(Mouvement.Jeton.secousse.forme, .sortie(duree: 0.45))
        // Tâche #73 : la musique animée (la maquette validée : assoupissement lent, éveil qui rebondit, anneau 0,9 s).
        XCTAssertEqual(Mouvement.Jeton.assoupir.forme, .entreSortie(duree: 1.2))
        XCTAssertEqual(Mouvement.Jeton.eveil.forme, .ressort(reponse: 0.55, amortissement: 0.62))
        XCTAssertEqual(Mouvement.Jeton.anneau.forme, .sortie(duree: 0.9))
        XCTAssertEqual(Mouvement.Jeton.balayage.forme, .entreSortie(duree: 1.1))
        XCTAssertEqual(Mouvement.Jeton.decor.forme, .entreSortie(duree: 0.9))
        // 23/12 : l'heure qui roule et l'ouverture. Aucun rebond : il montrerait un morceau du chiffre suivant.
        XCTAssertEqual(Mouvement.Jeton.chiffre.forme, .ressort(reponse: 0.5, amortissement: 1))
        XCTAssertEqual(Mouvement.Jeton.compteur.forme, .ressort(reponse: 0.34, amortissement: 1))
        XCTAssertEqual(Mouvement.Jeton.voyage.forme, .ressort(reponse: 0.6, amortissement: 1))
    }

    func testLeJetonBriefingSuitLeRessortDuBriefing() {
        XCTAssertEqual(Mouvement.Jeton.briefing.forme, .ressort(reponse: BriefingPlan.ressort, amortissement: 0.85),
                       "le briefing garde UN ressort : celui de BriefingPlan, que ses tests mesurent")
    }

    func testLaFormeSeConvertitEnAnimationSwiftUI() {
        XCTAssertEqual(Mouvement.Jeton.carte.animation(reduit: false), .spring(response: 0.42, dampingFraction: 0.82))
        XCTAssertEqual(Mouvement.Jeton.fondu.animation(reduit: false), .easeInOut(duration: 0.45))
        XCTAssertEqual(Mouvement.Jeton.defilement.animation(reduit: false), .easeOut(duration: 0.35))
    }

    // MARK: - « Réduire les animations »

    func testSousReduireTousLesJetonsDeviennentUnFonduCourt() {
        for jeton in Mouvement.Jeton.allCases {
            XCTAssertEqual(jeton.forme(reduit: true), .entreSortie(duree: 0.15), "\(jeton)")
            XCTAssertEqual(jeton.animation(reduit: true), .easeInOut(duration: 0.15), "\(jeton)")
            XCTAssertEqual(jeton.forme(reduit: false), jeton.forme, "\(jeton) : la forme normale reste intacte")
        }
        XCTAssertEqual(Mouvement.dureeReduite, 0.15)
    }

    func testAucuneFormeReduiteNeRebondit() {
        for jeton in Mouvement.Jeton.allCases {
            if case .ressort = jeton.formeReduite { XCTFail("\(jeton) : un ressort rebondit, « Réduire » n'en veut aucun") }
        }
    }

    func testLaCourbeDUnChiffreSeReduitAussi() {
        XCTAssertEqual(Mouvement.courbe(duree: 0.45, reduit: false), .easeInOut(duration: 0.45))
        XCTAssertEqual(Mouvement.courbe(duree: 0.45, reduit: true), .easeInOut(duration: 0.15))
        XCTAssertEqual(Mouvement.courbe(duree: 3, reduit: true), .easeInOut(duration: 0.15),
                       "la durée d'un banc de fuite ne s'étire pas sous « Réduire »")
    }

    func testLAnimationDesGestesSuitLaPreferenceEnVigueur() {
        Mouvement.preference = PreferenceMouvement(reduit: false)
        XCTAssertEqual(Mouvement.animation(.carte), .spring(response: 0.42, dampingFraction: 0.82))
        Mouvement.preference = PreferenceMouvement(reduit: true)
        XCTAssertEqual(Mouvement.animation(.carte), .easeInOut(duration: 0.15))
    }

    // MARK: - Préférence

    func testUnePreferenceFixeNeChangeQueParForcer() {
        let p = PreferenceMouvement(reduit: false)
        XCTAssertFalse(p.reduit)
        p.relire()
        XCTAssertFalse(p.reduit, "une préférence fixe ne relit rien")
        p.forcer(true)
        XCTAssertTrue(p.reduit)
    }

    func testLaPreferenceSystemeSeRelitSurLaNotificationDesOptionsDAffichage() {
        let centre = NotificationCenter()
        var reglage = false
        let p = PreferenceMouvement(lecture: { reglage }, centre: centre)
        XCTAssertFalse(p.reduit)
        reglage = true
        XCTAssertFalse(p.reduit, "rien ne bouge tant que le système n'a rien annoncé")
        centre.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertTrue(p.reduit, "Réduire basculé en cours de route : la préférence suit")
        reglage = false
        centre.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        XCTAssertFalse(p.reduit)
    }

    func testLaPreferenceEstObservable() {
        let p = PreferenceMouvement(reduit: false)
        let change = Compteur()
        withObservationTracking { _ = p.reduit } onChange: { change.n += 1 }
        p.forcer(true)
        XCTAssertEqual(change.n, 1, "la vue qui lit `reduit` doit se redessiner quand le réglage change")
    }

    func testLObservateurSeRetireALaDestruction() {
        let centre = NotificationCenter()
        weak var faible: PreferenceMouvement?
        do {
            let p = PreferenceMouvement(lecture: { false }, centre: centre)
            faible = p
        }
        XCTAssertNil(faible, "le centre de notifications ne doit pas garder la préférence en vie")
    }

    // MARK: - Journal

    func testUnGesteNoteSonJeton() {
        var vu = false
        Mouvement.changer(.carte) { vu = true }
        XCTAssertTrue(vu)
        XCTAssertEqual(Mouvement.journal, [.jeton(.carte)])
    }

    func testChangerRendLaValeurDuCorps() {
        let n: Int = Mouvement.changer(.petit) { 42 }
        XCTAssertEqual(n, 42)
    }

    func testUnChangementSecDitSaRaison() {
        Mouvement.sec(raison: "reprise après redémarrage : rien à animer") { }
        XCTAssertEqual(Mouvement.journal, [.sec(raison: "reprise après redémarrage : rien à animer")])
    }

    func testLeJournalGardeLeMoinsRecentEnPremier() {
        Mouvement.changer(.carte) { }
        Mouvement.changer(.fondu) { }
        Mouvement.sec(raison: "test") { }
        XCTAssertEqual(Mouvement.journal, [.jeton(.carte), .jeton(.fondu), .sec(raison: "test")])
    }

    func testLeJournalEstBorne() {
        for _ in 0..<(Mouvement.plafondJournal + 40) { Mouvement.changer(.petit) { } }
        Mouvement.sec(raison: "dernier") { }
        XCTAssertEqual(Mouvement.journal.count, Mouvement.plafondJournal,
                       "l'app tourne des semaines : le journal ne grossit pas")
        XCTAssertEqual(Mouvement.journal.last, .sec(raison: "dernier"))
    }

    func testLeJournalSeVide() {
        Mouvement.changer(.carte) { }
        Mouvement.viderJournal()
        XCTAssertTrue(Mouvement.journal.isEmpty)
    }

    // MARK: - Délai de glissement dérivé du jeton `page`

    func testLeDelaiDeGlissementDeriveDuJetonPage() {
        let attendu = Int(((Mouvement.Jeton.page.duree + PagesVivantes.margeGlissement) * 1000).rounded())
        XCTAssertEqual(PagesVivantes.delaiGlissement, .milliseconds(attendu))
        XCTAssertGreaterThanOrEqual(PagesVivantes.delaiGlissement, .milliseconds(Int(Mouvement.Jeton.page.duree * 1000)),
                                    "la page voisine ne s'éteint pas avant la fin du glissement")
    }

    // MARK: - Core Animation (le halo)

    func testLAnimationCoreAnimationPorteSonChemin() {
        let a = Mouvement.animationCA(chemin: "opacity", de: 0.2, vers: 0.8)
        XCTAssertEqual(a.keyPath, "opacity")
        XCTAssertEqual(a.fromValue as? Double, 0.2)
        XCTAssertEqual(a.toValue as? Double, 0.8)
    }

    // MARK: - Apparitions : sous « Réduire », jamais de déplacement ni d'échelle

    /// `EffetApparition` est privé : on le joue par la vue qui l'utilise, rendue à vide (la phase d'entrée = vue
    /// invisible), sous les deux préférences. Le rendu ne doit pas planter, ni dépendre du Mac qui le joue.
    func testUneApparitionSeRendSousLesDeuxPreferences() {
        for reduit in [false, true] {
            let vue = Color.red.frame(width: 20, height: 20)
                .apparition(.remontee())
                .environment(\.mouvementReduit, reduit)
            let rendu = ImageRenderer(content: vue)
            XCTAssertNotNil(rendu.cgImage, "reduit = \(reduit)")
        }
    }
}
