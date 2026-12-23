import Foundation
import Testing
@testable import AtelierDashboard

@Suite("Relecture")
struct RelectureTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func a(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    @Test func jamaisLueSeLitToutDeSuite() {
        let r = Relecture(periode: 300, reessai: 30, oubli: 1800)
        #expect(r.doitRelire(maintenant: t0, cle: 1))
        #expect(r.estPerimee(maintenant: t0))
    }

    /// Le résumé du réveil lit cet état : une relecture SAUTÉE par la cadence (succès récent) reste
    /// « liste valable », jamais un échec ; un échec après un succès garde la liste jusqu'à l'oubli.
    @Test func lectureConnuePourLeResumeDuReveil() {
        var r = Relecture(periode: 300, reessai: 30, oubli: 1800)
        #expect(r.lectureConnue(maintenant: t0) == nil)
        r.noter(succes: false, maintenant: t0, cle: 1)
        #expect(r.lectureConnue(maintenant: a(1)) == false)
        r.noter(succes: true, maintenant: a(30), cle: 1)
        #expect(r.lectureConnue(maintenant: a(200)) == true)    // relecture sautée : toujours lue
        r.noter(succes: false, maintenant: a(330), cle: 1)
        #expect(r.lectureConnue(maintenant: a(340)) == true)    // un échec garde la liste
        #expect(r.lectureConnue(maintenant: a(30 + 1801)) == false)
        r.noter(succes: false, maintenant: a(2000), cle: 2)     // autre URL, jamais lue
        #expect(r.lectureConnue(maintenant: a(2001)) == false)
    }

    @Test func apresUnSuccesAttendLaPeriode() {
        var r = Relecture(periode: 300, reessai: 30, oubli: 1800)
        r.noter(succes: true, maintenant: t0, cle: 1)
        #expect(!r.doitRelire(maintenant: a(10), cle: 1))
        #expect(!r.doitRelire(maintenant: a(299), cle: 1))
        #expect(r.doitRelire(maintenant: a(300), cle: 1))
        #expect(!r.estPerimee(maintenant: a(299)))
    }

    @Test func apresUnEchecReessaiePlusTot() {
        var r = Relecture(periode: 300, reessai: 30, oubli: 1800)
        r.noter(succes: true, maintenant: t0, cle: 1)
        r.noter(succes: false, maintenant: a(300), cle: 1)
        #expect(!r.doitRelire(maintenant: a(320), cle: 1))
        #expect(r.doitRelire(maintenant: a(330), cle: 1))
        // L'échec ne fait pas oublier la valeur gardée tant que l'oubli n'est pas atteint.
        #expect(!r.estPerimee(maintenant: a(330)))
    }

    @Test func uneCleChangeeRelitAussitotEtOublieLAncienneValeur() {
        var r = Relecture(periode: 300, reessai: 30, oubli: 1800)
        r.noter(succes: true, maintenant: t0, cle: 1)
        #expect(r.doitRelire(maintenant: a(5), cle: 2))
        r.noter(succes: false, maintenant: a(5), cle: 2)
        // L'agenda d'une AUTRE URL n'a jamais été lu : la valeur de l'ancienne ne se montre plus.
        #expect(r.estPerimee(maintenant: a(6)))
    }

    @Test func secretDisparuRelitAussitot() {
        var r = Relecture(periode: 300, reessai: 30, oubli: 1800)
        r.noter(succes: true, maintenant: t0, cle: 1)
        #expect(r.doitRelire(maintenant: a(5), cle: nil))
    }

    @Test func troisEchecsDeSuiteFinissentParPerimer() {
        var r = Relecture(periode: 300, reessai: 30, oubli: 1800)
        r.noter(succes: true, maintenant: t0, cle: 1)
        var t: TimeInterval = 300
        while t <= 1800 { r.noter(succes: false, maintenant: a(t), cle: 1); t += 30 }
        #expect(!r.estPerimee(maintenant: a(1800)))
        #expect(r.estPerimee(maintenant: a(1801)))
    }

    @Test func empreinte() {
        #expect(Relecture.empreinte("a", "b") == Relecture.empreinte("a", "b"))
        #expect(Relecture.empreinte("a", "b") != Relecture.empreinte("a", "c"))
        #expect(Relecture.empreinte("a", nil) == nil)
    }

    @Test func cadencesRetenues() {
        #expect(Relecture.agenda.periode == 300)
        // Les cadences de Square sont déclarées par leurs unités, dans leurs modules (P2c) : `ModuleCaisseTests`,
        // `ModuleAgendaSquareTests`.
    }
}

@Suite("Relecture — changement de jour")
struct RelectureJourTests {
    private var paris: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Paris")!; return c }

    @Test func minuitRelitAussitot() {
        let cal = paris
        let avant = cal.date(from: DateComponents(year: 2026, month: 11, day: 6, hour: 23, minute: 58))!
        let apres = cal.date(from: DateComponents(year: 2026, month: 11, day: 7, hour: 0, minute: 0, second: 30))!
        var r = Relecture.agenda
        r.noter(succes: true, maintenant: avant, cle: 1)
        // 2 min 30 s seulement depuis la lecture, mais « Auj. » d'hier serait faux.
        #expect(r.doitRelire(maintenant: apres, cle: 1, calendrier: cal))
        #expect(!r.doitRelire(maintenant: avant.addingTimeInterval(60), cle: 1, calendrier: cal))
    }
}

@Suite("AssemblageRdv")
struct AssemblageRdvTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func rdv(_ titre: String, debut: TimeInterval, duree: TimeInterval = 3600, source: String = "iCal") -> Appointment {
        Appointment(start: now.addingTimeInterval(debut), end: now.addingTimeInterval(debut + duree),
                    day: "Auj.", time: "", title: titre, place: "", source: source)
    }

    @Test func aucuneSourceConnueGardeLAffichage() {
        let actuel = [rdv("A", debut: 600)]
        #expect(AssemblageRdv.assembler(sources: [nil, nil], actuel: actuel, maintenant: now) == actuel)
    }

    @Test func aucuneSourceConnueRetireQuandMemeLesTermines() {
        let actuel = [rdv("fini", debut: -7200), rdv("A", debut: 600)]
        #expect(AssemblageRdv.assembler(sources: [nil, nil], actuel: actuel, maintenant: now).map(\.title) == ["A"])
    }

    @Test func uneSourceConnueVideDitAucunRdv() {
        let actuel = [rdv("vieux", debut: 600)]
        #expect(AssemblageRdv.assembler(sources: [[], nil], actuel: actuel, maintenant: now).isEmpty)
    }

    @Test func fusionTrieeDesSourcesConnues() {
        let agenda = [rdv("B", debut: 7200)]
        let square = [rdv("A", debut: 600, source: "Square")]
        let r = AssemblageRdv.assembler(sources: [agenda, square], actuel: [], maintenant: now)
        #expect(r.map(\.title) == ["A", "B"])
    }

    @Test func leProchainDansMoinsDeQuinzeMinutesPasseDevant() {
        let enCours = rdv("en cours", debut: -600)
        let bientot = rdv("bientôt", debut: 10 * 60)
        let r = AssemblageRdv.ordonner([enCours, bientot], maintenant: now)
        #expect(r.map(\.title) == ["bientôt", "en cours"])
        let plusTard = rdv("plus tard", debut: 20 * 60)
        #expect(AssemblageRdv.ordonner([enCours, plusTard], maintenant: now).map(\.title) == ["en cours", "plus tard"])
    }
}
