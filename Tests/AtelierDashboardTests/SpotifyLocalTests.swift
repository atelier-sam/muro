import XCTest
@testable import AtelierDashboard

// Le lecteur local (osascript) ne se lance que si Spotify l'est (chantier #13) : un `osascript` toutes
// les 3 s, c'est 20 processus par minute, dont tous ceux d'un Spotify fermé répondaient « STOPPED ».
// Depuis le 15/11 (#18), chaque osascript est BORNÉ et un Spotify muet obtient un répit : un AppleEvent
// sans réponse tenait osascript 2 min, réinterrogé toutes les 3 s.
final class SpotifyLocalTests: XCTestCase {

    private final class Appels: @unchecked Sendable {
        private let verrou = NSLock()
        private var n = 0
        private var delais: [TimeInterval] = []
        func noter(_ delai: TimeInterval = 0) { verrou.lock(); n += 1; delais.append(delai); verrou.unlock() }
        var valeur: Int { verrou.lock(); defer { verrou.unlock() }; return n }
        var derniersDelais: [TimeInterval] { verrou.lock(); defer { verrou.unlock() }; return delais }
    }

    private static let etatJoue = "playing§Titre§Artiste§Album§61,5§200§https://exemple/pochette.jpg§70§spotify:track:ABC123§true§false"

    func testSpotifyFermeNeLanceAucunProcessus() async {
        let appels = Appels()
        let etat = await LocalSpotify.nowPlaying(lance: false, repit: RepitSpotify(),
                                                 executer: { _, _ in appels.noter(); return .texte(Self.etatJoue) })
        XCTAssertNil(etat)
        XCTAssertEqual(appels.valeur, 0, "Spotify fermé : aucun osascript")
    }

    func testSpotifyLanceInterrogeUneFoisEtDecodeLEtat() async {
        let appels = Appels()
        let etat = await LocalSpotify.nowPlaying(lance: true, repit: RepitSpotify(), executer: { script, delai in
            appels.noter(delai)
            XCTAssertTrue(script.contains("application \"Spotify\" is running"), "le script garde son filet si Spotify se ferme entre-temps")
            return .texte(Self.etatJoue)
        })
        XCTAssertEqual(appels.valeur, 1)
        XCTAssertEqual(appels.derniersDelais, [LocalSpotify.delaiLecture], "la lecture est bornée")
        XCTAssertEqual(etat?.title, "Titre")
        XCTAssertEqual(etat?.isPlaying, true)
        XCTAssertEqual(etat?.trackID, "ABC123")
        XCTAssertEqual(etat?.positionSeconds ?? 0, 61.5, accuracy: 0.001, "la virgule de la locale FR est lue")
        XCTAssertEqual(etat?.shuffling, true)
    }

    func testSpotifyQuiSeFermePendantLAppelDonneNil() async {
        let etat = await LocalSpotify.nowPlaying(lance: true, repit: RepitSpotify(), executer: { _, _ in .texte("STOPPED") })
        XCTAssertNil(etat)
    }

    @MainActor func testLaListeDesApplicationsSeLitSansProcessus() {
        // Pas d'assertion sur la valeur (Spotify peut tourner sur ce Mac) : l'appel doit simplement répondre.
        _ = LocalSpotify.spotifyLance()
    }

    // MARK: - Borne et répit (#18)

    func testLesDelaisRestentCourtsDevantLes2MinDesAppleEvents() {
        XCTAssertLessThanOrEqual(LocalSpotify.delaiLecture, 5, "le lecteur est relu toutes les 3 s")
        XCTAssertGreaterThanOrEqual(LocalSpotify.delaiLecture, 2, "une lecture normale prend jusqu'à 0,5 s, un réveil plus")
        XCTAssertLessThanOrEqual(LocalSpotify.delaiCommande, 10)
    }

    func testUnSpotifyMuetNEstPlusInterrogePendantLeRepit() async {
        let appels = Appels(), repit = RepitSpotify()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let muet: (String, TimeInterval) async -> ReponseAppleScript = { _, _ in appels.noter(); return .delai }

        _ = await LocalSpotify.nowPlaying(lance: true, repit: repit, maintenant: { t0 }, executer: muet)
        XCTAssertEqual(appels.valeur, 1)
        // 3 s plus tard (la boucle suivante), puis 29 s : aucun processus.
        _ = await LocalSpotify.nowPlaying(lance: true, repit: repit, maintenant: { t0 + 3 }, executer: muet)
        _ = await LocalSpotify.nowPlaying(lance: true, repit: repit, maintenant: { t0 + 29 }, executer: muet)
        XCTAssertEqual(appels.valeur, 1, "pendant le répit, aucun osascript")
        // Au bout de 30 s, on réessaie.
        _ = await LocalSpotify.nowPlaying(lance: true, repit: repit, maintenant: { t0 + 30 }, executer: muet)
        XCTAssertEqual(appels.valeur, 2)
    }

    func testLeReculDoubleEtSePlafonneA5Min() async {
        let repit = RepitSpotify()
        var t = Date(timeIntervalSince1970: 1_000_000)
        var reculs: [TimeInterval] = []
        for _ in 0..<7 {
            await repit.noter(.delai, a: t)
            var attente: TimeInterval = 0
            while !(await repit.peutInterroger(a: t + attente)) { attente += 1 }
            reculs.append(attente)
            t += attente
        }
        XCTAssertEqual(reculs, [30, 60, 120, 240, 300, 300, 300])
    }

    func testUneReponseLeveLeRepit() async {
        let repit = RepitSpotify()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        await repit.noter(.delai, a: t0)
        await repit.noter(.delai, a: t0 + 30)
        await repit.noter(.texte("ok"), a: t0 + 90)
        let libre = await repit.peutInterroger(a: t0 + 90)
        XCTAssertTrue(libre)
        // Le recul repart de 30 s, pas de 240.
        await repit.noter(.delai, a: t0 + 100)
        let encoreMuet = await repit.peutInterroger(a: t0 + 129)
        let rouvert = await repit.peutInterroger(a: t0 + 130)
        XCTAssertFalse(encoreMuet)
        XCTAssertTrue(rouvert)
    }

    func testUneErreurAppleScriptNeMetPasSpotifyEnRepit() async {
        // Pas de morceau, droit d'automatisation refusé : erreur franche et rapide, rien à attendre.
        let repit = RepitSpotify()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        await repit.noter(.echec, a: t0)
        let libre = await repit.peutInterroger(a: t0 + 1)
        XCTAssertTrue(libre)
    }

    func testUneCommandeEstEnvoyeeMemePendantLeRepitEtLeLeve() async {
        // Le geste de la personne passe toujours ; si Spotify y répond, la lecture reprend aussitôt.
        let repit = RepitSpotify(), appels = Appels()
        await repit.noter(.delai, a: Date())
        let ok = await LocalSpotify.command(.pause, repit: repit, executer: { script, delai in
            appels.noter(delai)
            XCTAssertEqual(script, "tell application \"Spotify\" to pause")
            return .texte("")
        })
        XCTAssertTrue(ok)
        XCTAssertEqual(appels.derniersDelais, [LocalSpotify.delaiCommande])
        let libre = await repit.peutInterroger(a: Date())
        XCTAssertTrue(libre)
    }

    func testUneCommandeSansReponseEchoue() async {
        let ok = await LocalSpotify.command(.next, repit: RepitSpotify(), executer: { _, _ in .delai })
        XCTAssertFalse(ok)
    }

    func testLeVraiOsascriptEstBorne() async {
        // Vrai processus, sans Spotify : `delay 30` doit être coupé au délai demandé, pas attendu.
        let debut = Date()
        let r = await LocalSpotify.run("delay 30", delai: 1)
        XCTAssertEqual(r, .delai)
        XCTAssertLessThan(Date().timeIntervalSince(debut), 6, "SIGTERM au délai, SIGKILL 2 s après au plus")
        let ok = await LocalSpotify.run("return \"x\"", delai: 5)
        XCTAssertEqual(ok, .texte("x"))
        let ko = await LocalSpotify.run("error \"non\"", delai: 5)
        XCTAssertEqual(ko, .echec)
    }
}
