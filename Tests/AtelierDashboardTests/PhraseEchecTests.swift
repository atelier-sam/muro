import XCTest
@testable import AtelierDashboard

// `PhraseEchec` : la phrase d'échec d'un raccourci ou d'une action de plugin (audit I2, I3, I4). Ce qu'on prouve ici : elle
// arrive ET repart par le même geste animé (`Mouvement.changer(.fonduCourt)`, lu dans le journal), jamais à sec, y compris quand
// on retouche avant l'échéance ; et seule l'échéance de la DERNIÈRE phrase l'efface. Aucune fenêtre : le modèle ne dessine rien.

@MainActor
final class PhraseEchecTests: XCTestCase {

    private func geste() -> [Mouvement.Entree] { Mouvement.journal.filter { $0 == .jeton(.fonduCourt) } }

    func testLaPhraseArriveParUnGesteAnime() {
        let echec = PhraseEchec()
        Mouvement.viderJournal()
        echec.dire("Relais n'est plus installé.")
        XCTAssertEqual(echec.phrase, "Relais n'est plus installé.")
        XCTAssertEqual(geste().count, 1, "l'arrivée de la phrase est un geste animé : \(Mouvement.journal)")
    }

    /// Le défaut de l'audit : une retouche avant l'échéance effaçait la phrase d'un `erreur = nil` nu, sans mouvement.
    func testUneRetoucheAvantLEcheanceEffaceEnFonduPasASec() {
        let echec = PhraseEchec()
        echec.dire("Échec.")
        Mouvement.viderJournal()
        echec.effacer()
        XCTAssertNil(echec.phrase)
        XCTAssertEqual(geste().count, 1, "l'effacement est un geste animé : \(Mouvement.journal)")
        XCTAssertFalse(Mouvement.journal.contains { if case .sec = $0 { true } else { false } })
    }

    func testEffacerSansPhraseNeFaitRien() {
        let echec = PhraseEchec()
        Mouvement.viderJournal()
        echec.effacer()
        XCTAssertNil(echec.phrase)
        XCTAssertTrue(Mouvement.journal.isEmpty, "rien à effacer, rien dans le journal : \(Mouvement.journal)")
    }

    func testLEcheanceEffaceEnFondu() async throws {
        let echec = PhraseEchec(duree: .milliseconds(120))
        echec.dire("Échec.")
        Mouvement.viderJournal()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(echec.phrase)
        XCTAssertEqual(geste().count, 1, "l'échéance efface par un geste animé : \(Mouvement.journal)")
    }

    /// Deux échecs de suite : l'échéance du premier tombe pendant la vie du second et ne l'efface pas.
    ///
    /// POURQUOI les regards sont vérifiés sur l'horloge : la version d'avant enchaînait deux sommeils de 200 ms autour d'une
    /// durée de 300 ms. Sous charge (suite complète du 25/11), un sommeil revient bien plus tard, la seconde échéance était
    /// déjà passée au moment de regarder, et le test rougissait sans aucun défaut. Ici chaque regard vérifie d'abord qu'il
    /// tombe dans SA fenêtre (un sommeil ne revient jamais en avance, seulement en retard) ; sinon l'essai est rejoué, trois
    /// fois au plus.
    func testSeuleLEcheanceDeLaDernierePhraseEfface() async throws {
        let duree: Duration = .milliseconds(600)
        let horloge = ContinuousClock()
        for _ in 1...3 {
            let echec = PhraseEchec(duree: duree)
            let t0 = horloge.now
            echec.dire("Même phrase.")
            try await Task.sleep(for: .milliseconds(300))
            let t1 = horloge.now
            guard t1 - t0 < duree else { continue }   // la première échéance est peut-être passée : le second échec n'est plus « pendant »
            echec.dire("Même phrase.")
            try await Task.sleep(for: .milliseconds(450))   // ≈ 750 ms après le premier : son échéance (600) est passée
            let t2 = horloge.now
            guard t2 - t1 < duree else { continue }   // la seconde aussi : ce regard ne prouverait rien
            XCTAssertEqual(echec.phrase, "Même phrase.", "l'échéance du premier échec ne coupe pas le second")
            // La seconde échéance efface : attendue jusqu'à 3 s (son réveil peut être en retard, jamais en avance).
            for _ in 0..<300 where echec.phrase != nil { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertNil(echec.phrase)
            return
        }
        XCTFail("trois essais sans placer les regards dans leurs fenêtres de 600 ms : machine trop chargée pour mesurer")
    }

    /// Les captures posent la phrase sans mouvement ni échéance.
    func testPoserNeJournalePasEtNeSEfface() async throws {
        let echec = PhraseEchec(duree: .milliseconds(50))
        Mouvement.viderJournal()
        echec.poser("Capture.")
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(echec.phrase, "Capture.")
        XCTAssertTrue(Mouvement.journal.isEmpty)
    }
}
