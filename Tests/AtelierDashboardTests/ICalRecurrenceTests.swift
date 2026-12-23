import XCTest
@testable import AtelierDashboard

// Dépliage des récurrences iCal (RRULE, EXDATE, RECURRENCE-ID, STATUS). Calendrier Europe/Paris
// FIXE : les tests ne dépendent pas du fuseau de la machine.
final class ICalRecurrenceTests: XCTestCase {

    private let paris = TimeZone(identifier: "Europe/Paris")!
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = paris; c.firstWeekday = 2; return c }

    /// Date murale à Paris.
    private func d(_ y: Int, _ m: Int, _ j: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: j, hour: h, minute: mi))!
    }

    private func ics(_ events: String) -> String {
        "BEGIN:VCALENDAR\nVERSION:2.0\n\(events)\nEND:VCALENDAR"
    }

    private func rdv(_ texte: String, now: Date, horizon: TimeInterval = 45 * 86_400) -> [Appointment] {
        ICalParser.appointments(from: ics(texte), now: now, horizon: horizon, calendar: cal)
    }

    // MARK: Règle

    func testRegleComprise() {
        let r = ICalRecurrence.Regle.parse("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH;WKST=MO;UNTIL=20261231T225959Z")
        XCTAssertEqual(r?.frequence, .weekly)
        XCTAssertEqual(r?.intervalle, 2)
        XCTAssertEqual(r?.jours, [2, 5])
        XCTAssertNotNil(r?.jusqua)
    }

    func testRegleNonComprise() {
        for t in ["FREQ=MONTHLY;BYDAY=2MO", "FREQ=MONTHLY;BYMONTHDAY=15", "FREQ=YEARLY;BYMONTH=3",
                  "FREQ=MONTHLY;BYDAY=MO", "FREQ=HOURLY", "INTERVAL=2", "FREQ=DAILY;COUNT=3;UNTIL=20260101",
                  "FREQ=WEEKLY;BYSETPOS=1", "FREQ=DAILY;INTERVAL=0", "FREQ"] {
            XCTAssertNil(ICalRecurrence.Regle.parse(t), t)
        }
    }

    // MARK: Dépliage

    func testAnniversaireAnnuelTombeDansLaFenetre() {
        let a = rdv("""
        BEGIN:VEVENT
        UID:anniv
        SUMMARY:Anniversaire Léo
        DTSTART;VALUE=DATE:19950503
        RRULE:FREQ=YEARLY
        END:VEVENT
        """, now: d(2027, 4, 20, 9))
        XCTAssertEqual(a.count, 1)
        XCTAssertEqual(a.first?.start, d(2027, 5, 3))
        XCTAssertEqual(a.first?.time, "", "journée entière : pas d'heure")
    }

    func testHebdoAvecJoursEtFin() {
        // Lundi 2 nov 2026 10:00, lundis et jeudis jusqu'au jeudi 12 nov inclus.
        let a = rdv("""
        BEGIN:VEVENT
        UID:cours
        SUMMARY:Cours
        DTSTART;TZID=Europe/Paris:20261102T100000
        DTEND;TZID=Europe/Paris:20261102T110000
        RRULE:FREQ=WEEKLY;BYDAY=MO,TH;UNTIL=20261112T090000Z
        END:VEVENT
        """, now: d(2026, 11, 1, 8))
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 2, 10), d(2026, 11, 5, 10), d(2026, 11, 9, 10), d(2026, 11, 12, 10)])
        XCTAssertEqual(a.first?.end, d(2026, 11, 2, 11), "même durée que l'original")
    }

    func testCountCompteDepuisLeDebutPasDepuisLaFenetre() {
        // 3 occurrences quotidiennes à partir du 1er nov ; on regarde le 2 nov à midi → seule la 3e.
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Trois jours
        DTSTART;TZID=Europe/Paris:20261101T090000
        RRULE:FREQ=DAILY;COUNT=3
        END:VEVENT
        """, now: d(2026, 11, 2, 22))
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 3, 9)])
    }

    func testIntervalleDeux() {
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Une semaine sur deux
        DTSTART;TZID=Europe/Paris:20261102T180000
        RRULE:FREQ=WEEKLY;INTERVAL=2
        END:VEVENT
        """, now: d(2026, 11, 1), horizon: 30 * 86_400)
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 2, 18), d(2026, 11, 16, 18), d(2026, 11, 30, 18)])
    }

    func testExdatesMultiplesEtAVirgules() {
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Quotidien
        DTSTART;TZID=Europe/Paris:20261102T080000
        RRULE:FREQ=DAILY;COUNT=5
        EXDATE;TZID=Europe/Paris:20261103T080000
        EXDATE;TZID=Europe/Paris:20261104T080000,20261105T080000
        END:VEVENT
        """, now: d(2026, 11, 1))
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 2, 8), d(2026, 11, 6, 8)])
    }

    func testExceptionDeplaceeEtExceptionAnnulee() {
        let a = rdv("""
        BEGIN:VEVENT
        UID:hebdo
        SUMMARY:Réunion
        DTSTART;TZID=Europe/Paris:20261102T140000
        RRULE:FREQ=WEEKLY;COUNT=3
        END:VEVENT
        BEGIN:VEVENT
        UID:hebdo
        RECURRENCE-ID;TZID=Europe/Paris:20261109T140000
        SUMMARY:Réunion (déplacée)
        DTSTART;TZID=Europe/Paris:20261110T160000
        END:VEVENT
        BEGIN:VEVENT
        UID:hebdo
        RECURRENCE-ID;TZID=Europe/Paris:20261116T140000
        STATUS:CANCELLED
        SUMMARY:Réunion
        DTSTART;TZID=Europe/Paris:20261116T140000
        END:VEVENT
        """, now: d(2026, 11, 1))
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 2, 14), d(2026, 11, 10, 16)])
        XCTAssertEqual(a.last?.title, "Réunion (déplacée)")
    }

    func testEvenementSimpleAnnuleAbsent() {
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Annulé
        STATUS:CANCELLED
        DTSTART;TZID=Europe/Paris:20261102T140000
        END:VEVENT
        """, now: d(2026, 11, 1))
        XCTAssertTrue(a.isEmpty)
    }

    func testMensuelLe31SauteLesMoisCourts() {
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Fin de mois
        DTSTART;TZID=Europe/Paris:20261031T090000
        RRULE:FREQ=MONTHLY
        END:VEVENT
        """, now: d(2026, 10, 30), horizon: 100 * 86_400)
        // 31 oct, (pas de 31 nov), 31 déc, 31 janv — jamais ramené au 30.
        XCTAssertEqual(a.map(\.start), [d(2026, 10, 31, 9), d(2026, 12, 31, 9), d(2027, 1, 31, 9)])
    }

    func testAnnuelLe29FevrierSauteLesAnneesNonBissextiles() {
        let r = ICalRecurrence.Regle.parse("FREQ=YEARLY")!
        let occ = ICalRecurrence.occurrences(debut: d(2024, 2, 29, 12), regle: r, exdates: [],
                                             fenetre: d(2024, 1, 1)...d(2032, 12, 31), calendar: cal)
        XCTAssertEqual(occ, [d(2024, 2, 29, 12), d(2028, 2, 29, 12), d(2032, 2, 29, 12)])
    }

    func testChangementDHeureHeureMuraleTenueEnTZID() {
        // Passage à l'heure d'hiver le dimanche 25 oct 2026 : 10:00 reste 10:00.
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Footing
        DTSTART;TZID=Europe/Paris:20261023T100000
        RRULE:FREQ=DAILY;COUNT=4
        END:VEVENT
        """, now: d(2026, 10, 22))
        XCTAssertEqual(a.map(\.time), ["10:00", "10:00", "10:00", "10:00"])
    }

    func testChangementDHeureUTCSuitLUTC() {
        // DTSTART en Z (08:00 UTC = 10:00 l'été) : après le 25 oct, 08:00 UTC = 09:00 à Paris (RFC 5545).
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Appel
        DTSTART:20261023T080000Z
        RRULE:FREQ=DAILY;COUNT=4
        END:VEVENT
        """, now: d(2026, 10, 22))
        XCTAssertEqual(a.map(\.time), ["10:00", "10:00", "09:00", "09:00"])
    }

    func testRegleInconnueGardeLaPremiereDateSeule() {
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Deuxième lundi
        DTSTART;TZID=Europe/Paris:20261109T100000
        RRULE:FREQ=MONTHLY;BYDAY=2MO
        END:VEVENT
        """, now: d(2026, 11, 1), horizon: 100 * 86_400)
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 9, 10)], "jamais d'occurrence inventée")
    }

    func testQuotidienAncienVisibleAujourdhui() {
        // Règle DAILY posée en 2015 sans fin : ~4 000 occurrences avant aujourd'hui, au-delà du plafond
        // sans l'avance rapide.
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Médicament
        DTSTART;TZID=Europe/Paris:20150101T080000
        RRULE:FREQ=DAILY
        END:VEVENT
        """, now: d(2026, 11, 1, 7), horizon: 3 * 86_400)
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 1, 8), d(2026, 11, 2, 8), d(2026, 11, 3, 8)])
    }

    func testPlafondArreteUneBoucleSansFin() {
        // Fenêtre immense, règle sans fin : le plafond borne le travail et la sortie.
        let r = ICalRecurrence.Regle.parse("FREQ=DAILY")!
        let occ = ICalRecurrence.occurrences(debut: d(2026, 1, 1), regle: r, exdates: [],
                                             fenetre: d(2026, 1, 1)...d(2100, 1, 1), calendar: cal)
        XCTAssertEqual(occ.count, ICalRecurrence.plafond)
    }

    func testDeuxRdvIdentiquesLeMemeJourOntDesIdentitesDistinctes() {
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Pause
        DTSTART;TZID=Europe/Paris:20261102T100000
        END:VEVENT
        BEGIN:VEVENT
        SUMMARY:Pause
        DTSTART;TZID=Europe/Paris:20261102T150000
        END:VEVENT
        """, now: d(2026, 11, 1))
        XCTAssertEqual(Set(a.map(\.id)).count, 2)
    }

    // MARK: Revue Codex (28/10)

    func testCountAncienVaJusquAuBoutSansEtreCoupeParLePlafond() {
        // 5 000 occurrences quotidiennes depuis 2015 : la 4 000e environ tombe en 2025, la série court
        // jusqu'en 2028. COUNT interdit l'avance rapide ; le plafond seul la coupait après 3 000 jours.
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Longue série
        DTSTART;TZID=Europe/Paris:20150101T080000
        RRULE:FREQ=DAILY;COUNT=5000
        END:VEVENT
        """, now: d(2026, 11, 1, 7), horizon: 2 * 86_400)
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 1, 8), d(2026, 11, 2, 8)])
    }

    func testHeureInexistanteIgnoreeEtNonComptee() {
        // 02:30 n'existe pas le 28 mars 2027 (passage à l'heure d'été) : sautée, pas comptée (RFC §3.3.10).
        let a = rdv("""
        BEGIN:VEVENT
        SUMMARY:Nuit
        DTSTART;TZID=Europe/Paris:20270327T023000
        RRULE:FREQ=DAILY;COUNT=3
        END:VEVENT
        """, now: d(2027, 3, 26))
        XCTAssertEqual(a.map(\.start), [d(2027, 3, 27, 2, 30), d(2027, 3, 29, 2, 30), d(2027, 3, 30, 2, 30)])
        XCTAssertEqual(a.map(\.time), ["02:30", "02:30", "02:30"])
    }

    func testRegleInconnueRespecteSonExceptionDeplacee() {
        let a = rdv("""
        BEGIN:VEVENT
        UID:deuxieme-lundi
        SUMMARY:Deuxième lundi
        DTSTART;TZID=Europe/Paris:20261109T100000
        RRULE:FREQ=MONTHLY;BYDAY=2MO
        END:VEVENT
        BEGIN:VEVENT
        UID:deuxieme-lundi
        RECURRENCE-ID;TZID=Europe/Paris:20261109T100000
        SUMMARY:Deuxième lundi (déplacé)
        DTSTART;TZID=Europe/Paris:20261110T100000
        END:VEVENT
        """, now: d(2026, 11, 1))
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 10, 10)], "une seule fois, à sa nouvelle date")
    }

    func testRegleInconnueRespecteExdateEtAnnulation() {
        let a = rdv("""
        BEGIN:VEVENT
        UID:a
        SUMMARY:Exclu
        DTSTART;TZID=Europe/Paris:20261109T100000
        RRULE:FREQ=MONTHLY;BYDAY=2MO
        EXDATE;TZID=Europe/Paris:20261109T100000
        END:VEVENT
        BEGIN:VEVENT
        UID:b
        SUMMARY:Annulé
        DTSTART;TZID=Europe/Paris:20261110T100000
        RRULE:FREQ=MONTHLY;BYDAY=2TU
        END:VEVENT
        BEGIN:VEVENT
        UID:b
        RECURRENCE-ID;TZID=Europe/Paris:20261110T100000
        STATUS:CANCELLED
        SUMMARY:Annulé
        DTSTART;TZID=Europe/Paris:20261110T100000
        END:VEVENT
        """, now: d(2026, 11, 1))
        XCTAssertTrue(a.isEmpty)
    }

    func testCetteOccurrenceEtLesSuivantes() {
        // Réunion des 2, 9, 16 nov à 14 h ; à partir du 9 : 16 h et nouveau titre.
        let a = rdv("""
        BEGIN:VEVENT
        UID:hebdo
        SUMMARY:Réunion
        DTSTART;TZID=Europe/Paris:20261102T140000
        DTEND;TZID=Europe/Paris:20261102T150000
        RRULE:FREQ=WEEKLY;COUNT=3
        END:VEVENT
        BEGIN:VEVENT
        UID:hebdo
        RECURRENCE-ID;RANGE=THISANDFUTURE;TZID=Europe/Paris:20261109T140000
        SUMMARY:Réunion (nouvel horaire)
        DTSTART;TZID=Europe/Paris:20261109T160000
        DTEND;TZID=Europe/Paris:20261109T163000
        END:VEVENT
        """, now: d(2026, 11, 1))
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 2, 14), d(2026, 11, 9, 16), d(2026, 11, 16, 16)])
        XCTAssertEqual(a.last?.title, "Réunion (nouvel horaire)")
        XCTAssertEqual(a.last?.end, d(2026, 11, 16, 16, 30), "durée de l'exception")
    }

    func testCetteOccurrenceEtLesSuivantesAnnulees() {
        let a = rdv("""
        BEGIN:VEVENT
        UID:hebdo
        SUMMARY:Réunion
        DTSTART;TZID=Europe/Paris:20261102T140000
        RRULE:FREQ=WEEKLY;COUNT=3
        END:VEVENT
        BEGIN:VEVENT
        UID:hebdo
        RECURRENCE-ID;RANGE=THISANDFUTURE;TZID=Europe/Paris:20261109T140000
        STATUS:CANCELLED
        SUMMARY:Réunion
        DTSTART;TZID=Europe/Paris:20261109T140000
        END:VEVENT
        """, now: d(2026, 11, 1))
        XCTAssertEqual(a.map(\.start), [d(2026, 11, 2, 14)])
    }
}
