import SwiftUI
import XCTest
@testable import AtelierDashboard

/// L'ouverture : l'heure est montrée une seule fois à la fois, un geste pose tout, rien ne se rejoue.
@MainActor
final class OuvertureDuMurTests: XCTestCase {

    private func cadre(_ y: CGFloat, _ corps: CGFloat) -> CadreHeure { CadreHeure(origine: CGPoint(x: 0, y: y), corps: corps, encre: .black) }

    private func auReveil() -> OuvertureDuMur {
        let o = OuvertureDuMur()
        o.lever()
        o.noter(cadre(26, 104), .reveil)
        return o
    }

    func testPendantLeVoyageLesDeuxScenesCachentLeurHeure() {
        let o = auReveil()
        XCTAssertFalse(o.cache(.reveil))
        o.partir(vers: .dashboard, reduit: false)
        XCTAssertTrue(o.cache(.reveil))
        XCTAssertTrue(o.cache(.page(.dashboard)))
        XCTAssertFalse(o.cache(.page(.ambient)), "une autre page n'est pas concernée")
        XCTAssertNil(o.arrivee)
        o.noter(cadre(60, 15), .page(.dashboard))
        XCTAssertEqual(o.arrivee?.corps, 15)
        o.poserLHeure()
        XCTAssertFalse(o.cache(.page(.dashboard)))
        XCTAssertTrue(o.faitEntrer(.dashboard), "les cartes finissent de monter")
    }

    /// 24/12 : le mur restait vide 24 s à chaque lancement.
    func testUneOuvertureInterrompueSeRejoue() {
        let o = auReveil()
        o.quitter(auMur: false)
        XCTAssertEqual(o.phase, .attente)
        XCTAssertNil(o.depart)
        o.lever()
        XCTAssertEqual(o.phase, .reveil)
        o.partir(vers: .dashboard, reduit: false)
        o.quitter(auMur: true)
        XCTAssertEqual(o.phase, .finie, "le mur est là : une fenêtre fermée puis rouverte ne rejoue rien")
    }

    /// Le vrai enchaînement : la fenêtre perd sa barre de titre pour couvrir l'écran pendant que l'ouverture commence.
    func testLOuvertureSurvitAuChangementDeFenetre() {
        final class Compte { var departs = 0 }
        struct Scene: View {
            let ouverture: OuvertureDuMur
            let compte: Compte
            var body: some View {
                Color.black
                    .task { ouverture.lever() }
                    .onDisappear { compte.departs += 1; ouverture.quitter(auMur: false) }
            }
        }
        let o = OuvertureDuMur(), compte = Compte()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180), styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: Scene(ouverture: o, compte: compte))
        w.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertEqual(o.phase, .reveil)
        w.styleMask = WindowConfigurator.masqueDuMur
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        print("OUVERTURE départs de la vue : \(compte.departs)")
        XCTAssertEqual(o.phase, .reveil, "départs : \(compte.departs)")
        w.orderOut(nil)
    }

    func testUnGestePoseTout() {
        let o = auReveil()
        o.partir(vers: .dashboard, reduit: false)
        o.finir()
        XCTAssertEqual(o.phase, .finie)
        XCTAssertFalse(o.heureEnVol)
        XCTAssertFalse(o.faitEntrer(.dashboard))
    }

    /// Le mur peut passer devant pendant que la personne écrit ailleurs : ses lettres ne coupent pas l'ouverture.
    func testSeuleEchapPasseLOuverture() {
        let echap = OuvertureDuMur.touche(code: 53, commande: false)
        XCTAssertTrue(echap.passe)
        XCTAssertTrue(echap.avalee)
        for code: UInt16 in [0, 36, 49, 51] {   // a, Entrée, espace, effacer
            let t = OuvertureDuMur.touche(code: code, commande: false)
            XCTAssertFalse(t.passe, "touche \(code)")
            XCTAssertTrue(t.avalee, "touche \(code) : sinon macOS sonne")
        }
        XCTAssertFalse(OuvertureDuMur.touche(code: 12, commande: true).avalee, "⌘Q suit son cours")
    }

    func testRienNeSeRejoue() {
        let o = auReveil()
        o.partir(vers: .dashboard, reduit: false)
        o.finir()
        o.lever()
        o.partir(vers: .ambient, reduit: false)
        XCTAssertEqual(o.phase, .finie)
        XCTAssertEqual(o.page, .dashboard)
    }

    func testReduireOuUnePageSansHeureNeFontPasVoyagerLHeure() {
        let reduit = auReveil()
        reduit.partir(vers: .dashboard, reduit: true)
        XCTAssertFalse(reduit.heureEnVol)
        let ailleurs = auReveil()
        ailleurs.partir(vers: DashPage(rawValue: "agents"), reduit: false)
        XCTAssertFalse(ailleurs.heureEnVol)
        XCTAssertTrue(ailleurs.faitEntrer(DashPage(rawValue: "agents")), "la page demandée a la même entrée")
    }

    func testToutEstEnPlaceEnUneSecondeDeux() {
        for total in 1...30 {
            let dernier = EntreeDuMur.delai(rang: total - 1, total: total)
            XCTAssertLessThanOrEqual(dernier + CourbesMouvement.duree(Mouvement.Jeton.page.forme), OuvertureDuMur.duree, "\(total) cartes")
        }
        XCTAssertLessThanOrEqual(EntreeDuMur.apresLHeure + CourbesMouvement.duree(Mouvement.Jeton.page.forme), OuvertureDuMur.duree)
        XCTAssertEqual(EntreeDuMur.delai(rang: 1, total: 5) - EntreeDuMur.delai(rang: 0, total: 5), 0.045, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(EntreeDuMur.delai(rang: 0, total: 5), 0.75 * CourbesMouvement.duree(Mouvement.Jeton.fonduCourt.forme),
                                    "le texte du réveil et une carte ne se superposent pas")
        XCTAssertLessThanOrEqual(CourbesMouvement.duree(Mouvement.Jeton.voyage.forme), OuvertureDuMur.duree)
    }

    func testLaGrandeCarteMonteLaPremierePuisLOrdreDeLecture() {
        let p = [Placement(ref: .natif(.rdv), forme: .medium, colonne: 3, ligne: 1), Placement(ref: .natif(.weather), forme: .medium, colonne: 3, ligne: 0),
                 Placement(ref: .natif(.spotify), forme: .large, colonne: 0, ligne: 0)]
        XCTAssertEqual(GrilleVue.ordreDEntree(p), [.natif(.spotify), .natif(.weather), .natif(.rdv)])
        XCTAssertEqual(GrilleVue.ordreDEntree([]), [])
    }
}
