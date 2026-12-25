import XCTest
@testable import AtelierDashboard

final class AppointmentTests: XCTestCase {

    func testInProgressAndEnded() {
        let now = Date()
        let cur = Appointment(start: now.addingTimeInterval(-30 * 60), end: now.addingTimeInterval(30 * 60),
                              day: "Auj.", time: "14:00", title: "En cours", place: "", source: "Square")
        let done = Appointment(start: now.addingTimeInterval(-2 * 3600), end: now.addingTimeInterval(-3600),
                               day: "Auj.", time: "12:00", title: "Fini", place: "", source: "Square")
        XCTAssertTrue(cur.inProgress(now)); XCTAssertFalse(cur.ended(now))
        XCTAssertFalse(done.inProgress(now)); XCTAssertTrue(done.ended(now))
    }

    func testSansDebutConnuJamaisEnCours() {
        let sansDate = Appointment(day: "Auj.", time: "15:00", title: "Sans date", place: "", source: "iCal")
        XCTAssertFalse(sansDate.inProgress(Date()))
        XCTAssertFalse(sansDate.ended(Date()))
    }

    func testICalCapturesDTEND() {
        let ics = """
        BEGIN:VEVENT
        SUMMARY:Réparation
        DTSTART:20260601T140000Z
        DTEND:20260601T153000Z
        END:VEVENT
        """
        let e = ICalParser.parse(ics).first
        XCTAssertNotNil(e?.end)
        if let s = e?.start, let en = e?.end {
            XCTAssertEqual(en.timeIntervalSince(s), 90 * 60, accuracy: 1, "fin = début + 1h30")
        }
    }

    // Le RDV en cours doit rester en tête ; un RDV terminé est écarté.
    func testKeepsInProgressDropsEnded() {
        let now = Date()
        let ended = Appointment(start: now.addingTimeInterval(-3 * 3600), end: now.addingTimeInterval(-2 * 3600),
                                day: "Auj.", time: "11:00", title: "Fini", place: "", source: "Square")
        let inProg = Appointment(start: now.addingTimeInterval(-20 * 60), end: now.addingTimeInterval(40 * 60),
                                 day: "Auj.", time: "14:00", title: "En cours", place: "", source: "Square")
        let later = Appointment(start: now.addingTimeInterval(2 * 3600), end: now.addingTimeInterval(3 * 3600),
                                day: "Auj.", time: "16:00", title: "Plus tard", place: "", source: "Square")
        let kept = [ended, inProg, later].filter { !$0.ended(now) }.sorted { $0.start < $1.start }
        XCTAssertEqual(kept.map(\.title), ["En cours", "Plus tard"], "le fini est écarté, l'en-cours reste 1er")
    }
}
