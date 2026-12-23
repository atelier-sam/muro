import XCTest
import MonitorEngine
@testable import AtelierDashboard

/// La carte météo du mur (23/12) : ce qu'elle dit, et le mur de départ qui la porte.
final class ResumeMeteoTests: XCTestCase {
    private func meteo(_ pluies: [Int], icone: String = "cloud.rain.fill", ressenti: String = "") -> WeatherInfo {
        WeatherInfo(icon: "sun.max.fill", temp: "14°", place: "Lyon", feels: ressenti,
                    hourly: pluies.enumerated().map { HourPoint(hour: "\(14 + $0.offset)h", temp: 14, icon: icone, precip: $0.element) })
    }

    func testLaPhraseDitQuandIlPleutPuisQuandCelaSArrete() {
        XCTAssertEqual(ResumeMeteo.phrase(meteo([0, 10, 49, 50])), "pluie vers 17\u{00A0}h")
        XCTAssertEqual(ResumeMeteo.phrase(meteo([80, 60, 20])), "pluie jusque vers 16\u{00A0}h")
        XCTAssertEqual(ResumeMeteo.phrase(meteo([80, 60, 90])), "pluie pour longtemps")
        XCTAssertEqual(ResumeMeteo.phrase(meteo([0, 70], icone: "cloud.snow.fill")), "neige vers 15\u{00A0}h")
    }

    func testSansPluieLeRessentiEtSansRienLeSilence() {
        XCTAssertEqual(ResumeMeteo.phrase(meteo([0, 0], ressenti: "12°")), "ressenti 12°")
        XCTAssertEqual(ResumeMeteo.phrase(meteo([])), "")
        XCTAssertEqual(ResumeMeteo.phrase(.sansLieu), "")
    }

    func testLesHeuresUneSurDeuxEtLeurEcriture() {
        XCTAssertEqual(ResumeMeteo.heures(meteo([0, 0, 0, 0, 0, 0]), nombre: 2).map(\.hour), ["15h", "17h"])
        XCTAssertEqual(ResumeMeteo.heures(meteo([0]), nombre: 5), [])
        let h = HourPoint(hour: "15h", temp: 1, icon: "", precip: 0)
        XCTAssertEqual(ResumeMeteo.heure(h, langue: .anglais, locale: Locale(identifier: "en_GB")), "15:00")
        XCTAssertTrue(ResumeMeteo.heure(h, langue: .anglais, locale: Locale(identifier: "en_US")).hasPrefix("3"))
    }

    /// Un mur rangé avant que la carte existe ne bouge pas, ni son fichier ; posée, elle se montre dès qu'un lieu est choisi.
    func testElleAttendSurUnMurDejaRange() {
        let ref = WidgetRef.natif(.weather)
        let declarations: FormesDeclarees = [ref: FormesNatives.formes(.weather)]
        let ajoutee = RangementMur.reparer([], declarations: declarations, defauts: .registre)
        XCTAssertEqual(ajoutee.map(\.presence), [.jamais])
        let neuf = RangementMur.migrer([PoseWidget(ref: ref, page: .premiere, colonne: 0, ligne: 0, forme: .medium)],
                                       declarations: declarations, defauts: .registre)
        XCTAssertEqual(neuf.map(\.presence), [.siADire])
        let ancien = DispositionMur(poses: MigrationDispositionMur.defautR2).reparee(FormesNatives.declarations)
        XCTAssertEqual(ancien.disposition.pose(ref)?.page, .masque)
        XCTAssertEqual(ancien.reparations, [], "rien à dire, donc rien à réécrire")
        var d = DisplayState.empty
        d.weather = .sansLieu
        XCTAssertFalse(ModuleMeteo().aQuelqueChoseADire(d, now: Date()))
        d.weather = meteo([])
        XCTAssertTrue(ModuleMeteo().aQuelqueChoseADire(d, now: Date()))
    }

    /// Sans la caisse (le produit public) : la musique, la météo, les rendez-vous ; les services restent hors du mur.
    func testLeMurPublicDeDepart() {
        let kinds: [WidgetKind] = [.spotify, .weather, .rdv, .services]
        let declarees = kinds.compactMap { k in RegistreModules.module(k)?.poseParDefaut.map { (kind: k, pose: $0) } }
        let declarations = Dictionary(uniqueKeysWithValues: kinds.map { (WidgetRef.natif($0), FormesNatives.formes($0)) })
        let table = DispositionMur.table(declarees: declarees, declarations: declarations)
        XCTAssertEqual(Set(table.filter { $0.page == .premiere }.map(\.ref)), [.natif(.spotify), .natif(.weather), .natif(.rdv)])
    }
}
