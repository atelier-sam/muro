// ArbitreMusiqueTests.swift
//
// « Ce qui joue gagne » (M3, decision-musique.md §2) : l'arbitre PUR, règle par règle. Des lectures FICTIVES, aucune source
// lue, aucun processus.

import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

private func lecture(_ titre: String, joue: Bool, app: String?, nom: String? = nil) -> LectureEnCours {
    LectureEnCours(titre: titre, artiste: "", album: "", enLecture: joue, positionSecondes: 0, dureeSecondes: 100,
                   cle: titre, application: app, nomApplication: nom)
}

private let spotifyJoue = lecture("Morceau Spotify", joue: true, app: "com.spotify.client")
private let spotifyPause = lecture("Morceau Spotify", joue: false, app: "com.spotify.client")
private let videoJoue = lecture("Une vidéo", joue: true, app: "com.apple.Safari", nom: "Safari")
private let videoPause = lecture("Une vidéo", joue: false, app: "com.apple.Safari", nom: "Safari")
private let macAnnonceSpotify = lecture("Morceau Spotify", joue: true, app: "com.spotify.client", nom: "Spotify")
private let inconnueJoue = lecture("Sans nom", joue: true, app: nil)

private typealias E = ArbitreMusique.Etat

private func decider(_ reglage: ChoixSourceMusique = .automatique, spotify: E = E(), mac: E = E(),
                     precedente: IdentifiantSource = .spotify) -> ArbitreMusique.Decision {
    ArbitreMusique.decider(reglage: reglage, spotify: spotify, mac: mac, precedente: precedente)
}

@Suite("Arbitre de la musique : ce qui joue gagne")
struct ArbitreMusiqueTests {

    @Test("1. Spotify qui joue gagne, même si le Mac joue autre chose (si les deux jouent, Spotify)")
    func spotifyJoueGagne() {
        #expect(decider(spotify: E(lecture: spotifyJoue)) == .spotify)
        #expect(decider(spotify: E(lecture: spotifyJoue), mac: E(lecture: videoJoue)) == .spotify)
        #expect(decider(spotify: E(lecture: spotifyJoue), mac: E(lecture: videoJoue), precedente: .macSysteme) == .spotify)
    }

    @Test("Spotify sur un AUTRE appareil n'est vu que par Spotify : il reste Spotify, le Mac ne voit rien")
    func autreAppareil() {
        #expect(decider(spotify: E(lecture: spotifyJoue), mac: E(lecture: nil)) == .spotify)
    }

    @Test("2. le Mac annonce Spotify lui-même : la source Spotify (commandes complètes), jamais « le Mac »")
    func leMacAnnonceSpotify() {
        #expect(decider(spotify: E(lecture: spotifyPause), mac: E(lecture: macAnnonceSpotify)) == .spotify)
        #expect(decider(spotify: E(lecture: nil), mac: E(lecture: macAnnonceSpotify)) == .spotify,
                "même quand Spotify ne dit encore rien : il est sain, c'est lui qui le montrera")
    }

    @Test("2bis. Spotify en panne : la lecture vue par le Mac, libellé « Spotify ne répond pas »")
    func spotifyEnPanne() {
        let d = decider(spotify: E(lecture: nil, sante: .indisponible(.delai)), mac: E(lecture: macAnnonceSpotify))
        #expect(d == ArbitreMusique.Decision(source: .macSysteme, libelle: "Spotify ne répond pas", spotifyEnPanne: true))
        #expect(d == .spotifyParLeMac)
    }

    @Test("3. le Mac joue autre chose : le repli, nommé par l'application, « Le Mac » sans nom")
    func repli() {
        #expect(decider(spotify: E(lecture: spotifyPause), mac: E(lecture: videoJoue))
                == ArbitreMusique.Decision(source: .macSysteme, libelle: "Safari", spotifyEnPanne: false))
        #expect(decider(mac: E(lecture: inconnueJoue)).libelle == "Le Mac", "jamais un libellé vide")
        var espaces = videoJoue; espaces.nomApplication = "   "
        #expect(decider(mac: E(lecture: espaces)).libelle == "Le Mac")
        #expect(decider(spotify: E(lecture: nil, sante: .indisponible(.delai)), mac: E(lecture: videoJoue)).source == .macSysteme)
    }

    @Test("une application INCONNUE n'est jamais prise pour Spotify")
    func inconnue() {
        let d = decider(spotify: E(lecture: nil, sante: .indisponible(.delai)), mac: E(lecture: inconnueJoue))
        #expect(d.source == .macSysteme && !d.spotifyEnPanne && d.libelle == "Le Mac")
    }

    @Test("4. rien ne joue : Spotify, comme avant M3")
    func rienNeJoue() {
        #expect(decider() == .spotify)
        #expect(decider(spotify: E(lecture: spotifyPause)) == .spotify)
        #expect(decider(spotify: E(lecture: spotifyPause), mac: E(lecture: videoPause)) == .spotify,
                "une vidéo en pause que le mur ne montrait pas ne prend pas la place de Spotify")
        #expect(decider(spotify: E(lecture: nil, sante: .indisponible(.delai))) == .spotify,
                "Spotify muet et rien sur le Mac : la phrase de Spotify, comme avant")
    }

    @Test("4bis. le mur montrait le Mac et sa lecture est en pause : elle reste (« lecture » la reprend)")
    func pauseDuMacReste() {
        #expect(decider(spotify: E(lecture: spotifyPause), mac: E(lecture: videoPause), precedente: .macSysteme).source == .macSysteme)
        #expect(decider(mac: E(lecture: nil), precedente: .macSysteme) == .spotify, "plus rien sur le Mac : Spotify")
        #expect(decider(spotify: E(lecture: nil, sante: .indisponible(.delai)), mac: E(lecture: lecture("x", joue: false, app: "com.spotify.client")),
                        precedente: .macSysteme) == .spotifyParLeMac, "Spotify toujours muet : la pause vue par le Mac reste")
        #expect(decider(mac: E(lecture: lecture("x", joue: false, app: "com.spotify.client")), precedente: .macSysteme) == .spotify,
                "Spotify revenu : il reprend la main")
    }

    @Test("le Mac en panne ou absent : Spotify seulement, exactement comme avant M3")
    func macEnPanne() {
        #expect(decider(spotify: E(lecture: spotifyPause), mac: E(lecture: nil, sante: .indisponible(.adaptateurAbsent))) == .spotify)
        #expect(decider(mac: E(lecture: nil, sante: .indisponible(.sonde(code: 1))), precedente: .macSysteme) == .spotify)
    }

    @Test("forcé : la source du réglage, quoi qu'il joue ailleurs ; le Mac forcé est nommé par son application")
    func forcee() {
        #expect(decider(.spotify, spotify: E(lecture: spotifyPause), mac: E(lecture: videoJoue)) == .spotify)
        #expect(decider(.macSysteme, spotify: E(lecture: spotifyJoue), mac: E(lecture: videoJoue))
                == ArbitreMusique.Decision(source: .macSysteme, libelle: "Safari", spotifyEnPanne: false))
        #expect(decider(.macSysteme, mac: E(lecture: nil)).libelle == "Le Mac")
        let plugin = ArbitreMusique.decider(reglage: .forcee(.plugin("radio#salon")), spotify: E(lecture: spotifyJoue), mac: E(),
                                            precedente: .spotify, nomPlugin: "Radio · Salon")
        #expect(plugin == ArbitreMusique.Decision(source: .plugin("radio#salon"), libelle: "Radio · Salon", spotifyEnPanne: false))
    }
}
