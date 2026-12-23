import Foundation
import MonitorEngine

/// La source Spotify (V1 §1.5), EXTRAITE de ce que `AppModel` appelait en dur : `LocalSpotify` (AppleScript vers
/// l'application Spotify du Mac, borné par `ProcessusBorne`, avec son répit après un Spotify muet). AUCUN changement
/// de comportement : mêmes appels, mêmes délais, mêmes scripts ; seule la forme change, `PlayerState` devient une
/// `LectureEnCours` et les actions communes passent par `commander`.
///
/// Ce n'est PAS le client « echo » : le plan parlait du serveur distant mais le mur lit Spotify en local
/// depuis le chantier #13. L'ancien client d'echo (`SpotifyReadClient`) n'était plus appelé nulle part : il est supprimé.
struct SourceSpotifyLocale: SourceMusique {
    let identifiant = IdentifiantSource.spotify

    /// Les portes de test. Les valeurs par défaut sont les vrais appels.
    var lance: @Sendable () async -> Bool = { await LocalSpotify.spotifyLance() }
    var repit: RepitSpotify = .shared
    var executer: @Sendable (String, TimeInterval) async -> ReponseAppleScript = { await LocalSpotify.run($0, delai: $1) }

    func lecture() async -> LectureEnCours? {
        let ouvert = await lance()
        guard let ps = await LocalSpotify.nowPlaying(lance: ouvert, repit: repit, executer: executer) else { return nil }
        return Self.lecture(de: ps)
    }

    func commander(_ commande: CommandeMusique) async -> Bool {
        let action: SpotifyAction = switch commande {
        case .lecture: .play
        case .pause: .pause
        case .suivant: .next
        case .precedent: .previous
        }
        return await LocalSpotify.command(action, repit: repit, executer: executer)
    }

    /// Un Spotify FERMÉ est sain (rien ne joue, c'est tout) ; un Spotify MUET (une lecture a dépassé son délai, la
    /// source est au répit) ne l'est pas.
    func sante() async -> SanteSource {
        await repit.peutInterroger(a: Date()) ? .saine : .indisponible(.delai)
    }

    static func lecture(de ps: PlayerState) -> LectureEnCours {
        LectureEnCours(titre: ps.title, artiste: ps.artist, album: ps.album, enLecture: ps.isPlaying,
                       positionSecondes: ps.positionSeconds, dureeSecondes: ps.durationSeconds,
                       urlPochette: ps.artURL, cle: ps.trackID, identifiantSpotify: ps.trackID,
                       volume: ps.volume, aleatoire: ps.shuffling, repetition: ps.repeating,
                       application: "com.spotify.client")
    }
}

extension SpotifyAction {
    /// Le geste que TOUTE source sait faire, ou nil : le volume absolu, la position, l'aléatoire et la répétition
    /// restent le privilège de Spotify.
    var commandeCommune: CommandeMusique? {
        switch self {
        case .play: .lecture
        case .pause: .pause
        case .next: .suivant
        case .previous: .precedent
        default: nil
        }
    }

    /// Le bouton du mur qui fait ce geste commun (l'inverse de `commandeCommune`).
    init(_ commune: CommandeMusique) {
        switch commune {
        case .lecture: self = .play
        case .pause: self = .pause
        case .suivant: self = .next
        case .precedent: self = .previous
        }
    }
}
