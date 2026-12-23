import XCTest
@testable import AtelierDashboard

final class ICalParserTests: XCTestCase {

    let sample = """
    BEGIN:VCALENDAR
    VERSION:2.0
    BEGIN:VEVENT
    SUMMARY:Dominique — écran
    DTSTART:20260601T093000Z
    LOCATION:3 allée des Saules\\, Annecy
    END:VEVENT
    BEGIN:VEVENT
    SUMMARY:Camille — diagnostic
     MacBook
    DTSTART;TZID=Europe/Paris:20260601T150000
    LOCATION:atelier
    END:VEVENT
    END:VCALENDAR
    """

    func testParsesTwoEvents() {
        let events = ICalParser.parse(sample)
        XCTAssertEqual(events.count, 2)
    }

    func testUnescapesAndUnfolds() {
        let events = ICalParser.parse(sample)
        XCTAssertEqual(events[0].location, "3 allée des Saules, Annecy") // \, déséchappé
        XCTAssertEqual(events[1].summary, "Camille — diagnosticMacBook") // ligne dépliée
    }

    func testAppointmentsFilteredByWindow() {
        // référence avant les events → ils tombent dans la fenêtre 7j
        let ref = ISO8601DateFormatter().date(from: "2026-06-01T06:00:00Z")!
        let appts = ICalParser.appointments(from: sample, now: ref)
        XCTAssertEqual(appts.count, 2)
        XCTAssertEqual(appts.first?.title, "Dominique — écran")
    }

    func testPastEventsExcluded() {
        let ref = ISO8601DateFormatter().date(from: "2026-07-01T00:00:00Z")! // après
        XCTAssertTrue(ICalParser.appointments(from: sample, now: ref).isEmpty)
    }
}
