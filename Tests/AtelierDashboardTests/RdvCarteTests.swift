import XCTest
@testable import AtelierDashboard

// Regroupement par jour et pagination de la carte « Rendez-vous » (purs). Calendrier Europe/Paris fixe.
final class RdvCarteTests: XCTestCase {

    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Paris")!; return c }
    private func d(_ m: Int, _ j: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: m, day: j, hour: h, minute: mi))!
    }
    private func a(_ debut: Date, _ titre: String, heures: Double = 1, source: String = "iCal",
                   categorie: CategorieRdv = .perso) -> Appointment {
        Appointment(start: debut, end: debut.addingTimeInterval(heures * 3600), day: "", time: "10:00",
                    title: titre, place: "", source: source, categorie: categorie)
    }
    /// Mardi 28 octobre 2026, 9 h.
    private var maintenant: Date { d(10, 28, 9) }

    // MARK: Jours

    func testTitresDesJours() {
        let js = RdvCartePlan.jours([a(d(10, 30, 14), "C"), a(d(10, 28, 11), "A"), a(d(10, 29, 8), "B")],
                                    maintenant: maintenant, calendar: cal)
        XCTAssertEqual(js.map(\.titre), ["Aujourd'hui", "Demain", "Vendredi 30 octobre"])
        XCTAssertEqual(js.flatMap(\.rdv).map(\.title), ["A", "B", "C"], "triés par début")
    }

    func testUnRdvCommenceHierEtPasFiniSeRangeAujourdhui() {
        let js = RdvCartePlan.jours([a(d(10, 27, 22), "Nuit", heures: 14), a(d(10, 28, 15), "Après-midi")],
                                    maintenant: maintenant, calendar: cal)
        XCTAssertEqual(js.count, 1)
        XCTAssertEqual(js[0].titre, "Aujourd'hui")
        XCTAssertEqual(js[0].rdv.map(\.title), ["Nuit", "Après-midi"])
    }

    func testMotDeSource() {
        // P3 : le mot vient de la CATÉGORIE que la source apporte ; le nom de la source n'y entre plus.
        XCTAssertEqual(RdvCartePlan.motSource(a(maintenant, "x", source: "Square", categorie: .atelier)), "atelier")
        XCTAssertEqual(RdvCartePlan.motSource(a(maintenant, "x", source: "iCal")), "perso")
        XCTAssertEqual(RdvCartePlan.motSource(a(maintenant, "x", source: "Square")), "perso",
                       "un nom de source « Square » ne range plus rien dans l'atelier")
        let club = CategorieRdv(id: "club", mot: "club", accent: false)
        XCTAssertEqual(RdvCartePlan.motSource(a(maintenant, "x", source: "une-unite", categorie: club)), "club",
                       "type ouvert : une unité déclare sa catégorie")
    }

    // MARK: Pages

    /// 15 RDV sur 3 jours (5 par jour : un jour déborde d'une page), dans la hauteur réelle de la carte.
    private var fixture: [JourRdv] {
        var rdv: [Appointment] = []
        for j in 0..<3 { for h in 0..<5 { rdv.append(a(d(10, 28 + j, 10 + h), "R\(j)-\(h)")) } }
        return RdvCartePlan.jours(rdv, maintenant: maintenant, calendar: cal)
    }
    /// Hauteur de la carte MESURÉE dans le vrai `DetailOverlay` (canevas 960×540, GeometryReader : 416,5).
    private let disponible = RdvCartePlan.hauteurListe(carte: 416.5)

    /// La tuile murale montre 4 RDV : la première page de la carte doit en montrer autant pour un jour
    /// chargé (mesuré le 28/10 sur les vrais RDV : à 76 pt la ligne, le 4e partait seul en page 2).
    func testQuatreRdvDUnMemeJourTiennentSurUnePage() {
        let jour = RdvCartePlan.jours((0..<4).map { a(d(10, 28, 10 + $0), "R\($0)") }, maintenant: maintenant, calendar: cal)
        XCTAssertEqual(RdvCartePlan.pages(jour, disponible: disponible).count, 1)
    }

    /// Forme la plus courante du flux réel (28/10 : 8 jours sur 9 n'ont qu'un RDV) : trois jours d'un
    /// RDV tiennent sur une page.
    func testTroisJoursDUnRdvTiennentSurUnePage() {
        let jours = RdvCartePlan.jours((0..<3).map { a(d(10, 29 + $0, 10), "R\($0)") }, maintenant: maintenant, calendar: cal)
        XCTAssertEqual(RdvCartePlan.pages(jours, disponible: disponible).count, 1)
    }

    func testPagesRecolleesDonnentTousLesRdvUneFoisDansLOrdre() {
        let ps = RdvCartePlan.pages(fixture, disponible: disponible)
        XCTAssertGreaterThan(ps.count, 1)
        XCTAssertEqual(RdvCartePlan.rdv(ps).map(\.title), fixture.flatMap(\.rdv).map(\.title))
    }

    func testChaquePageTientEtCommenceParUnEnTete() {
        for p in RdvCartePlan.pages(fixture, disponible: disponible) {
            XCTAssertLessThanOrEqual(RdvCartePlan.hauteur(p), disponible)
            guard case .jour = p.first else { return XCTFail("page sans en-tête de jour : \(p)") }
        }
    }

    func testUnEnTeteNEstJamaisSeulEnBasDePage() {
        for p in RdvCartePlan.pages(fixture, disponible: disponible) {
            guard case .jour = p.last else { continue }
            XCTFail("en-tête orphelin en bas de page : \(p)")
        }
    }

    func testUnePageQuiReprendUnJourLeDitSuite() {
        let ps = RdvCartePlan.pages(fixture, disponible: disponible)
        // Au moins une page reprend un jour commencé avant : son en-tête porte `suite`.
        let suites = ps.dropFirst().compactMap { p -> Bool? in if case .jour(_, let s) = p.first { s } else { nil } }
        XCTAssertTrue(suites.contains(true))
        // Et la première page d'un jour n'est jamais « suite ».
        if case .jour(_, let s) = ps[0].first { XCTAssertFalse(s) }
    }

    func testHauteurMinusculeDonneQuandMemeUnRdvParPage() {
        let ps = RdvCartePlan.pages(fixture, disponible: 10)
        XCTAssertEqual(ps.count, fixture.flatMap(\.rdv).count)
        XCTAssertTrue(ps.allSatisfy { RdvCartePlan.rdv([$0]).count == 1 })
    }

    func testAucunRdvAucunePage() {
        XCTAssertTrue(RdvCartePlan.pages([], disponible: disponible).isEmpty)
    }

    func testPolicesLisiblesA90cm() {
        for t in [RdvCartePlan.policeHeure, RdvCartePlan.policeTitre, RdvCartePlan.policeLieu,
                  RdvCartePlan.policeJour, RdvCartePlan.policeBarre] {
            XCTAssertGreaterThanOrEqual(t, 22)
        }
    }
}
