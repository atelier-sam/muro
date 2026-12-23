// AVenirModeleTests.swift
//
// Le modèle du mur face à « Depuis · À suivre » et à l'appareil (musique M1, 27/11) : la file se RELIT au changement de
// morceau (et non plus seulement toutes les 10 s), ne nomme jamais le morceau qui joue, s'efface quand la relecture ne rend
// rien pour le morceau en cours, et l'appareil vient de la même lecture. Aucune lecture réelle : la source, les paroles et
// l'API Web de Spotify sont des FAUX (jamais de Spotify réveillé, jamais le gestionnaire de secrets).

import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

private final class SourceFictive: SourceMusique, @unchecked Sendable {
    let identifiant: IdentifiantSource
    private let verrou = NSLock()
    private var _lecture: LectureEnCours?
    init(_ identifiant: IdentifiantSource = .spotify) { self.identifiant = identifiant }
    func poser(_ l: LectureEnCours?) { verrou.lock(); _lecture = l; verrou.unlock() }
    /// Synchrone : un verrou ne se prend pas depuis un contexte asynchrone.
    private func courante() -> LectureEnCours? { verrou.lock(); defer { verrou.unlock() }; return _lecture }
    func lecture() async -> LectureEnCours? { courante() }
    func commander(_ commande: CommandeMusique) async -> Bool { true }
    func sante() async -> SanteSource { .saine }
}

/// Ce que l'API Web « répond », et combien de fois on la lui a demandé.
private final class LecturesPosees: @unchecked Sendable {
    private let verrou = NSLock()
    private var _reponse: PlanAVenir.Lecture?
    private var _delai: Duration = .zero
    private var _appels = 0
    func poser(_ r: PlanAVenir.Lecture?, delai: Duration = .zero) {
        verrou.lock(); _reponse = r; _delai = delai; verrou.unlock()
    }
    var appels: Int { verrou.lock(); defer { verrou.unlock() }; return _appels }
    /// La réponse EST prise à l'appel (une réponse lente garde celle d'alors, comme un réseau qui répond de l'ancien état).
    private func prendre() -> (PlanAVenir.Lecture?, Duration) {
        verrou.lock(); defer { verrou.unlock() }; _appels += 1; return (_reponse, _delai)
    }
    func lire() async -> PlanAVenir.Lecture? {
        let (r, d) = prendre()
        if d > .zero { try? await Task.sleep(for: d) }
        return r
    }
}

private func morceau(_ titre: String) -> LectureEnCours {
    LectureEnCours(titre: titre, artiste: "Art", album: "Album", enLecture: true, positionSecondes: 10, dureeSecondes: 200,
                   cle: "cle-\(titre)", identifiantSpotify: "id-\(titre)")
}

@MainActor private func attendre(_ condition: () -> Bool, au plus: Duration = .seconds(2)) async {
    let fin = ContinuousClock.now + plus
    while !condition() && ContinuousClock.now < fin { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor private func modele(_ source: SourceFictive, _ lues: LecturesPosees) -> AppModel {
    let m = AppModel()
    m.sources = [.spotify: source, .macSysteme: SourceFictive(.macSysteme)]
    m.etatMusique = EtatMusique()
    m.chercherParoles = { _, _, _, _, _ in nil }
    m.lireAVenir = { await lues.lire() }
    return m
}

@Suite("AppModel : « À suivre » relu au changement de morceau, appareil de la même lecture")
@MainActor
struct AVenirModeleTests {

    private let file = ["B — Art", "C — Art", "D — Art"]

    // MARK: À suivre

    @Test("la file se relit AU CHANGEMENT de morceau, sans attendre la relecture périodique")
    func relitAuChangement() async {
        let source = SourceFictive(), lues = LecturesPosees()
        lues.poser(.init(playlist: "Mix", aVenir: file, appareil: "Salon"))
        let m = modele(source, lues)
        source.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { lues.appels == 1 && m.display.now.upNext == file }
        #expect(lues.appels == 1)
        source.poser(morceau("B")); await m.refreshNowPlaying()
        await attendre { lues.appels == 2 }
        #expect(lues.appels == 2, "un changement de morceau relit, hors de la boucle de 10 s")
    }

    @Test("un tick sur le MÊME morceau ne relit pas : la relecture de 10 s s'en charge")
    func memeMorceauPasDeRelecture() async {
        let source = SourceFictive(), lues = LecturesPosees()
        lues.poser(.init(playlist: "Mix", aVenir: file))
        let m = modele(source, lues)
        source.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { lues.appels == 1 }
        for _ in 0..<3 { await m.refreshNowPlaying() }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(lues.appels == 1)
    }

    @Test("au changement, l'ancienne file disparaît AUSSITÔT, et la nouvelle ne nomme pas le morceau qui joue")
    func neNommePasLeMorceauQuiJoue() async {
        let source = SourceFictive(), lues = LecturesPosees()
        lues.poser(.init(playlist: "Mix", aVenir: file, appareil: "Salon"))
        let m = modele(source, lues)
        source.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { m.display.now.upNext == file }
        // B commence ; l'API Web, en retard, répond encore la file de A (B en tête), lentement.
        lues.poser(.init(playlist: "Mix", aVenir: file, appareil: "Salon"), delai: .milliseconds(200))
        source.poser(morceau("B")); await m.refreshNowPlaying()
        #expect(m.display.now.upNext.isEmpty, "la file de l'ancien morceau est retirée sans attendre la relecture")
        await attendre { !m.display.now.upNext.isEmpty }
        #expect(m.display.now.upNext == ["C — Art", "D — Art"], "B joue : « À suivre » ne le nomme pas")
    }

    @Test("une relecture qui ne rend rien pour le nouveau morceau efface la ligne (celle d'avant serait fausse)")
    func relectureVideEfface() async {
        let source = SourceFictive(), lues = LecturesPosees()
        lues.poser(.init(playlist: "Mix", aVenir: file))
        let m = modele(source, lues)
        source.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { m.display.now.upNext == file }
        lues.poser(nil)
        source.poser(morceau("B")); await m.refreshNowPlaying()
        await attendre { lues.appels == 2 }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(m.display.now.upNext.isEmpty && m.display.now.playlist == nil)
    }

    @Test("la relecture périodique d'un morceau déjà lu qui ne rend rien garde la ligne juste")
    func relectureRateeMemeMorceau() async {
        let source = SourceFictive(), lues = LecturesPosees()
        lues.poser(.init(playlist: "Mix", aVenir: file))
        let m = modele(source, lues)
        source.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { m.display.now.upNext == file }
        lues.poser(nil)
        await m.relireAVenir()   // le tour de 10 s, réseau en panne
        #expect(m.display.now.upNext == file && m.display.now.playlist == "Mix")
    }

    @Test("une relecture revenue APRÈS un nouveau changement de morceau est jetée : c'est la file d'avant")
    func relectureEnRetardJetee() async {
        let source = SourceFictive(), lues = LecturesPosees()
        lues.poser(.init(playlist: "Vieille", aVenir: ["Z — Art", "Y — Art"]), delai: .milliseconds(300))
        let m = modele(source, lues)
        source.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { lues.appels == 1 }   // la réponse lente de A est déjà partie
        lues.poser(.init(playlist: "Neuve", aVenir: ["C — Art", "D — Art"]))
        source.poser(morceau("B")); await m.refreshNowPlaying()
        await attendre { m.display.now.upNext == ["C — Art", "D — Art"] }
        try? await Task.sleep(for: .milliseconds(450))   // la réponse de A arrive pendant ce temps
        #expect(m.display.now.upNext == ["C — Art", "D — Art"] && m.display.now.playlist == "Neuve")
    }

    @Test("pas Spotify : aucune relecture de l'API Web, ni playlist ni file")
    func autreSourceNeRelitPas() async {
        let source = SourceFictive(), lues = LecturesPosees()
        lues.poser(.init(playlist: "Mix", aVenir: file, appareil: "Salon"))
        let m = modele(source, lues)
        m.choisirSource(.macSysteme)
        (m.sources[.macSysteme] as? SourceFictive)?.poser(morceau("A"))
        await m.refreshNowPlaying()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(lues.appels == 0)
        #expect(m.display.now.upNext.isEmpty && m.display.now.playlist == nil)
    }

    // MARK: L'appareil et le libellé

    @Test("l'appareil vient de la même lecture : « Salon » apparaît dans le libellé")
    func appareilDeLaLecture() async {
        let source = SourceFictive(), lues = LecturesPosees()
        lues.poser(.init(playlist: "Mix", aVenir: file, appareil: "Salon"))
        let m = modele(source, lues)
        source.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { m.display.now.device == "Salon" }
        #expect(LibelleLecture.etiquette(.enLecture, now: m.display.now) == "EN LECTURE · SALON")
    }

    @Test("avant que l'appareil soit connu (ou si l'API ne répond pas), le libellé nomme Spotify : jamais un point suivi de rien")
    func appareilInconnuNommeLaSource() async {
        let source = SourceFictive(), lues = LecturesPosees()
        lues.poser(nil)
        let m = modele(source, lues)
        source.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { lues.appels == 1 }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(m.display.now.device.isEmpty)
        #expect(LibelleLecture.etiquette(.enLecture, now: m.display.now) == "EN LECTURE · SPOTIFY")
        #expect(LibelleLecture.etiquette(.aLEcoute, now: m.display.now) == "À L'ÉCOUTE · SPOTIFY")
    }

    @Test("changer de source : l'appareil de l'autre source ne suit pas, le libellé nomme la nouvelle")
    func changerDeSource() async {
        let source = SourceFictive(), lues = LecturesPosees()
        lues.poser(.init(playlist: "Mix", aVenir: file, appareil: "Salon"))
        let m = modele(source, lues)
        source.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { m.display.now.device == "Salon" }
        m.choisirSource(.macSysteme)
        #expect(m.display.now.device.isEmpty && m.display.now.sourceNom == "Le Mac")
        let mac = m.sources[.macSysteme] as? SourceFictive
        mac?.poser(morceau("M")); await m.refreshNowPlaying()
        #expect(LibelleLecture.etiquette(.enLecture, now: m.display.now) == "EN LECTURE · LE MAC")
    }
}
