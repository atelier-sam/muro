// TransitionMusiqueTests.swift
//
// Le passage d'un morceau à l'autre dans l'Ambient (retour du 24/11 : « entre le titre avec des paroles et le poster de l'image,
// ça saute » ; « quand on passe d'une musique qui a des paroles à une musique qui n'a pas de paroles, ça saute de partout »).
// Trois règles pures et le modèle :
// - la disposition ne repasse pas au lecteur pendant la recherche des paroles du nouveau morceau quand l'ancien en avait ;
// - le modèle tient cette attente, la lève avec les paroles dans la même transaction, et la borne dans le temps ;
// - la pile de paroles se centre sur des hauteurs qui ne changent pas avec la ligne active.
// Aucun réseau, aucun osascript : la source et la recherche de paroles sont des faux.

import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

// MARK: - La disposition

@Suite("DispositionAmbient : paroles ou lecteur")
struct DispositionAmbientTests {

    @Test("les paroles demandées et présentes : disposition des paroles")
    func presentes() {
        #expect(DispositionAmbient.choisir(demandees: true, presentes: true, enAttente: false) == .paroles)
    }

    @Test("recherche en vol après un morceau qui en avait : la disposition des paroles TIENT")
    func tient() {
        #expect(DispositionAmbient.choisir(demandees: true, presentes: false, enAttente: true) == .paroles)
    }

    @Test("aucune paroles et aucune attente : le lecteur")
    func lecteur() {
        #expect(DispositionAmbient.choisir(demandees: true, presentes: false, enAttente: false) == .lecteur)
    }

    @Test("paroles non demandées : le lecteur, même présentes ou attendues")
    func nonDemandees() {
        for presentes in [false, true] { for attente in [false, true] {
            #expect(DispositionAmbient.choisir(demandees: false, presentes: presentes, enAttente: attente) == .lecteur)
        } }
    }
}

// MARK: - Le placement de la pile

@Suite("PlacementParoles : centrer la ligne active sans recalage")
struct PlacementParolesTests {
    private let h: [CGFloat] = [30, 58, 30, 30]   // la deuxième ligne passe sur deux lignes
    private let cadre: CGFloat = 296, inter: CGFloat = 10, resp: CGFloat = 8

    @Test("avant la première ligne, la première est DÉJÀ centrée")
    func avant() {
        let d = PlacementParoles.decalage(active: -1, hauteurs: h, cadre: cadre, interligne: inter, respiration: resp)
        #expect(d + h[0] / 2 == cadre / 2)
    }

    @Test("quand la première devient active, son centre ne bouge pas : seuls son zoom et sa couleur changent")
    func premiere() {
        let avant = PlacementParoles.decalage(active: -1, hauteurs: h, cadre: cadre, interligne: inter, respiration: resp)
        let apres = PlacementParoles.decalage(active: 0, hauteurs: h, cadre: cadre, interligne: inter, respiration: resp)
        // Centre de la ligne 0 : décalage + respiration (au-dessus d'elle) + moitié de sa hauteur.
        #expect(avant + h[0] / 2 == apres + resp + h[0] / 2)
    }

    @Test("la ligne active est au centre du cadre, respiration comprise, quelle qu'elle soit")
    func centre() {
        for i in h.indices {
            let d = PlacementParoles.decalage(active: i, hauteurs: h, cadre: cadre, interligne: inter, respiration: resp)
            let dessus = h[..<i].reduce(0) { $0 + $1 + inter }
            #expect(d + dessus + resp + h[i] / 2 == cadre / 2, "ligne \(i)")
        }
    }

    @Test("passer à la ligne suivante décale de la hauteur de la ligne quittée, de l'interligne, rien d'autre")
    func pas() {
        for i in 0..<(h.count - 1) {
            let a = PlacementParoles.decalage(active: i, hauteurs: h, cadre: cadre, interligne: inter, respiration: resp)
            let b = PlacementParoles.decalage(active: i + 1, hauteurs: h, cadre: cadre, interligne: inter, respiration: resp)
            #expect(a - b == h[i] / 2 + inter + h[i + 1] / 2, "de \(i) à \(i + 1)")
        }
    }

    @Test("une ligne active au-delà des paroles reste sur la dernière ; des paroles vides se centrent sans planter")
    func bornes() {
        let fin = PlacementParoles.decalage(active: 99, hauteurs: h, cadre: cadre, interligne: inter, respiration: resp)
        let derniere = PlacementParoles.decalage(active: h.count - 1, hauteurs: h, cadre: cadre, interligne: inter,
                                                 respiration: resp)
        #expect(fin == derniere)
        #expect(PlacementParoles.decalage(active: 0, hauteurs: [], cadre: cadre, interligne: inter, respiration: resp) == cadre / 2)
    }
}

// MARK: - Le modèle

/// Une source qui rend le morceau qu'on lui pose.
private final class SourcePosee: SourceMusique, @unchecked Sendable {
    let identifiant: IdentifiantSource = .spotify
    private let verrou = NSLock()
    private var _lecture: LectureEnCours?
    func poser(_ l: LectureEnCours) { verrou.lock(); _lecture = l; verrou.unlock() }
    private func courante() -> LectureEnCours? { verrou.lock(); defer { verrou.unlock() }; return _lecture }
    func lecture() async -> LectureEnCours? { courante() }
    func commander(_ commande: CommandeMusique) async -> Bool { true }
    func sante() async -> SanteSource { .saine }
}

/// Des paroles par titre, rendues après un délai par titre. Un titre absent de `paroles` n'en a pas.
private struct ParolesPosees: Sendable {
    var paroles: [String: Lyrics] = [:]
    var delai: [String: Duration] = [:]
    var chercher: @Sendable (String, String, String, String, Double) async -> Lyrics? {
        { [self] _, _, titre, _, _ in
            if let d = delai[titre] { try? await Task.sleep(for: d) }
            return paroles[titre]
        }
    }
}

private func morceau(_ titre: String) -> LectureEnCours {
    LectureEnCours(titre: titre, artiste: "Artiste fictif", album: "Album fictif", enLecture: true,
                   positionSecondes: 10, dureeSecondes: 200, cle: "fictif|\(titre)", identifiantSpotify: "id-\(titre)")
}

private func paroles(_ titre: String) -> Lyrics {
    Lyrics(lines: [LyricLine(id: 0, start: 1, end: 3, words: [LyricWord(text: "Une ligne fictive", start: 1, end: 3)])],
           wordLevel: false, trackID: "id-\(titre)")
}

@MainActor private func attendre(_ condition: () -> Bool, au plus: Duration = .seconds(2)) async {
    let fin = ContinuousClock.now + plus
    while !condition() && ContinuousClock.now < fin { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor private func modele(_ source: SourcePosee, _ p: ParolesPosees) -> AppModel {
    let m = AppModel()
    m.sources = [.spotify: source]
    m.etatMusique = EtatMusique()
    m.chercherParoles = p.chercher
    m.parolesPermises = { true }   // jamais le réglage de la personne
    m.lireAVenir = { nil }   // un changement de morceau relit « À suivre » : jamais l'API Web de Spotify ni le gestionnaire de secrets en essai
    return m
}

@Suite("AppModel : l'attente des paroles au changement de morceau")
@MainActor struct AttenteParolesTests {

    @Test("recherche coupée : aucune demande ne part ; couper efface les paroles affichées, rallumer les cherche")
    func couper() async {
        final class Demandes: @unchecked Sendable { var titres: [String] = [] }   // lue et écrite sur le fil principal
        let s = SourcePosee(), demandes = Demandes()
        let m = modele(s, ParolesPosees())
        m.chercherParoles = { _, _, titre, _, _ in await MainActor.run { demandes.titres.append(titre); return paroles(titre) } }
        var permises = false
        m.parolesPermises = { permises }
        s.poser(morceau("A")); await m.refreshNowPlaying()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(demandes.titres.isEmpty && m.lyrics == nil && !m.parolesEnAttente)
        permises = true; await m.refreshNowPlaying()
        await attendre { m.lyrics != nil }
        #expect(demandes.titres == ["A"] && m.lyrics != nil)
        permises = false; await m.refreshNowPlaying(); await m.refreshNowPlaying()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(demandes.titres == ["A"] && m.lyrics == nil)
    }

    @Test("d'un morceau AVEC paroles à un morceau SANS : l'attente tient pendant la recherche puis tombe d'un coup")
    func versSans() async {
        let s = SourcePosee()
        var p = ParolesPosees(); p.paroles["A"] = paroles("A"); p.delai["B"] = .milliseconds(300)
        let m = modele(s, p)
        s.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { m.lyrics != nil }
        #expect(m.lyrics?.trackID == "id-A" && !m.parolesEnAttente)

        s.poser(morceau("B")); await m.refreshNowPlaying()
        #expect(m.lyrics == nil, "les paroles de l'ancien ne restent jamais sous le titre du nouveau")
        #expect(m.parolesEnAttente, "la disposition des paroles tient le temps de la recherche")
        await attendre { !m.parolesEnAttente }
        #expect(m.lyrics == nil && !m.parolesEnAttente, "B n'a pas de paroles : UNE bascule vers le lecteur")
    }

    @Test("d'un morceau avec paroles à un autre avec paroles : les nouvelles arrivent et l'attente tombe ENSEMBLE")
    func versAvec() async {
        let s = SourcePosee()
        var p = ParolesPosees(); p.paroles["A"] = paroles("A"); p.paroles["B"] = paroles("B"); p.delai["B"] = .milliseconds(200)
        let m = modele(s, p)
        s.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { m.lyrics != nil }
        s.poser(morceau("B")); await m.refreshNowPlaying()
        #expect(m.parolesEnAttente)
        // Jamais « attente levée, paroles absentes » entre les deux : ce serait lecteur puis paroles.
        var vuTrou = false
        let fin = ContinuousClock.now + .seconds(2)
        while m.lyrics == nil && ContinuousClock.now < fin {
            if !m.parolesEnAttente { vuTrou = true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(!vuTrou)
        #expect(m.lyrics?.trackID == "id-B" && !m.parolesEnAttente)
    }

    @Test("d'un morceau SANS paroles : aucune attente, le lecteur reste le lecteur")
    func depuisSans() async {
        let s = SourcePosee()
        var p = ParolesPosees(); p.paroles["B"] = paroles("B"); p.delai["B"] = .milliseconds(200)
        let m = modele(s, p)
        s.poser(morceau("A")); await m.refreshNowPlaying()
        try? await Task.sleep(for: .milliseconds(50))
        s.poser(morceau("B")); await m.refreshNowPlaying()
        #expect(!m.parolesEnAttente)
    }

    @Test("une recherche qui traîne rend la main au lecteur après `attenteParolesMax`, sans paroles inventées")
    func bornee() async {
        let s = SourcePosee()
        var p = ParolesPosees(); p.paroles["A"] = paroles("A"); p.delai["B"] = .seconds(30)
        let m = modele(s, p)
        s.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { m.lyrics != nil }
        s.poser(morceau("B")); await m.refreshNowPlaying()
        #expect(m.parolesEnAttente)
        await attendre({ !m.parolesEnAttente }, au: .seconds(5))
        #expect(!m.parolesEnAttente && m.lyrics == nil)
    }

    @Test("changer de source lève l'attente")
    func changerDeSource() async {
        let s = SourcePosee()
        var p = ParolesPosees(); p.paroles["A"] = paroles("A"); p.delai["B"] = .seconds(30)
        let m = modele(s, p)
        m.sources[.macSysteme] = SourcePosee()
        s.poser(morceau("A")); await m.refreshNowPlaying()
        await attendre { m.lyrics != nil }
        s.poser(morceau("B")); await m.refreshNowPlaying()
        #expect(m.parolesEnAttente)
        m.choisirSource(.macSysteme)
        #expect(!m.parolesEnAttente)
    }
}
