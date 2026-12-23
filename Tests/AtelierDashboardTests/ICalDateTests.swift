import Foundation
import Testing
@testable import AtelierDashboard

// Lecture des dates iCal par des formatteurs RÉUTILISÉS (chantier CPU du 06/11) : même résultat qu'un
// formatteur neuf, deux fuseaux ne se mélangent jamais, et la lecture concurrente reste juste.
@Suite("ICalDate")
struct ICalDateTests {
    private let paris = TimeZone(identifier: "Europe/Paris")!
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    private func reference(_ v: String, _ format: String, _ fuseau: TimeZone) -> Date? {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX"); df.isLenient = false
        df.dateFormat = format; df.timeZone = fuseau
        return df.date(from: v)
    }

    @Test func lesTroisFormesDonnentLeMemeResultatQuUnFormatteurNeuf() {
        #expect(ICalDate.parse("20261106T130000Z", timeZone: paris)
                == reference("20261106T130000Z", "yyyyMMdd'T'HHmmss'Z'", TimeZone(identifier: "UTC")!))
        #expect(ICalDate.parse("20261106T140000", timeZone: paris)
                == reference("20261106T140000", "yyyyMMdd'T'HHmmss", paris))
        #expect(ICalDate.parse("20261106", timeZone: paris) == reference("20261106", "yyyyMMdd", paris))
    }

    @Test func uneHeureLocaleSansZNestJamaisLueEnUTC() {
        // 14 h à Paris le 06/11 (UTC+1) = 13 h UTC.
        let locale = ICalDate.parse("20261106T140000", timeZone: paris)
        let utc = ICalDate.parse("20261106T130000Z", timeZone: paris)
        #expect(locale != nil && locale == utc)
    }

    @Test func deuxFuseauxNeSeMelangentPas() {
        let aParis = ICalDate.parse("20261106T090000", timeZone: paris)!
        let aTokyo = ICalDate.parse("20261106T090000", timeZone: tokyo)!
        // Tokyo a 8 h d'avance sur Paris en novembre : la même heure murale tombe 8 h plus tôt.
        #expect(aParis.timeIntervalSince(aTokyo) == 8 * 3600)
        // Et l'ordre inverse ne change rien (le cache ne garde pas le dernier fuseau servi).
        #expect(ICalDate.parse("20261106T090000", timeZone: paris) == aParis)
    }

    // Une instance à ce test : le cache partagé reçoit aussi les fuseaux des tests qui tournent en
    // parallèle, son compte n'y prouverait rien.
    @Test func lesFormatteursSontReutilises() {
        let f = ICalDate.Formatteurs()
        let premier = f.pour("yyyyMMdd'T'HHmmss", paris)
        for _ in 1...28 { #expect(f.pour("yyyyMMdd'T'HHmmss", paris) === premier) }
        #expect(f.nombre == 1)
        #expect(f.pour("yyyyMMdd'T'HHmmss", tokyo) !== premier)   // un par fuseau, jamais partagé
        #expect(f.nombre == 2)
    }

    @Test func parseSertLeFormatteurPartage() {
        _ = ICalDate.parse("20261106T090000", timeZone: paris)
        let a = ICalDate.Formatteurs.partage.pour("yyyyMMdd'T'HHmmss", paris)
        _ = ICalDate.parse("20261107T090000", timeZone: paris)
        #expect(ICalDate.Formatteurs.partage.pour("yyyyMMdd'T'HHmmss", paris) === a)
    }

    @Test func formesInvalidesRefusees() {
        #expect(ICalDate.parse("2026110", timeZone: paris) == nil)
        #expect(ICalDate.parse("20261306", timeZone: paris) == nil)       // mois 13, non lenient
        #expect(ICalDate.parse("20261106T140000X", timeZone: paris) == nil)
    }

    @Test func lectureConcurrenteJuste() async {
        let attendu = ICalDate.parse("20260329T013000", timeZone: paris)
        let resultats = await withTaskGroup(of: [Date?].self) { groupe in
            for _ in 0..<8 {
                groupe.addTask {
                    (0..<200).map { _ in ICalDate.parse("20260329T013000", timeZone: TimeZone(identifier: "Europe/Paris")!) }
                }
            }
            var tous: [Date?] = []
            for await lot in groupe { tous += lot }
            return tous
        }
        #expect(resultats.count == 1600)
        #expect(resultats.allSatisfy { $0 == attendu })
    }
}

// Un 200 qui n'est pas un agenda entier ne vaut pas « aucun RDV » (revue du 06/11).
@Suite("Flux iCal complet")
struct FluxICalCompletTests {
    @Test func unAgendaVideEstUnFluxComplet() {
        #expect(CalendarClient.estUnFluxComplet("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nEND:VCALENDAR\r\n"))
    }

    @Test func unePageHtmlOuUnCorpsTronqueNeLeSontPas() {
        #expect(!CalendarClient.estUnFluxComplet("<html><body>Connexion au Wi-Fi</body></html>"))
        #expect(!CalendarClient.estUnFluxComplet("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nDTSTART:2026"))
        #expect(!CalendarClient.estUnFluxComplet(""))
    }
}
