import Foundation
import AppKit
import MonitorEngine

enum SpotifyAction: Sendable {
    case play, pause, next, previous, volumeUp, volumeDown
    case setVolume(Int)      // 0–100, absolu (slider)
    case seek(Double)        // position absolue en secondes (barre de progression)
    case toggleShuffle       // aléatoire on/off (AppleScript `shuffling`)
    case toggleRepeat        // répétition on/off (AppleScript `repeating`)
}

struct PlayerState: Sendable {
    var title, artist, album: String
    var progress: Double; var elapsed, duration: String
    var isPlaying: Bool; var artURL: String?
    var volume: Int = 100
    var durationSeconds: Double = 0
    var trackID: String = ""        // id Spotify (sans "spotify:track:") → paroles
    var positionSeconds: Double = 0 // position absolue (s) → ancre de synchro paroles
    var shuffling = false
    var repeating = false
}

/// Réponse d'un `osascript` vers Spotify. Le délai est distingué de l'échec : un Spotify qui ne répond
/// plus (AppleEvent sans réponse) bloquait osascript jusqu'au délai par défaut des AppleEvents, 2 min
/// (mesuré le 09/11 13:40 et le 15/11 19:0x), et le lecteur était réinterrogé toutes les 3 s pendant ce temps.
enum ReponseAppleScript: Sendable, Equatable {
    case texte(String)
    case echec
    case delai
}

/// Répit après un Spotify muet : on cesse de l'interroger un moment au lieu de garder un osascript
/// pendu en permanence. Reculs 30 s, 60 s, 120 s… plafonnés à 5 min ; une réponse remet à zéro.
/// Les COMMANDES (geste de la personne) ne sont jamais retenues, seule la lecture périodique l'est.
actor RepitSpotify {
    static let shared = RepitSpotify()

    static let reculInitial: TimeInterval = 30
    static let reculMax: TimeInterval = 300

    private var muetJusqua = Date.distantPast
    private var recul: TimeInterval = 0

    func peutInterroger(a maintenant: Date) -> Bool { maintenant >= muetJusqua }

    func noter(_ reponse: ReponseAppleScript, a maintenant: Date) {
        switch reponse {
        case .texte:
            recul = 0; muetJusqua = .distantPast
        case .delai:
            recul = recul == 0 ? Self.reculInitial : min(Self.reculMax, recul * 2)
            muetJusqua = maintenant.addingTimeInterval(recul)
        case .echec:
            break   // erreur AppleScript franche (pas de morceau, droits) : rien à attendre de plus
        }
    }
}

// Contrôle + lecture du Spotify LOCAL du Mac via AppleScript.
// NON bloquant : chaque osascript est un processus BORNÉ (`ProcessusBorne`, délai dur) attendu sans
// occuper de fil → une commande "play" ne fait JAMAIS la queue derrière une lecture d'état.
// Pas de System Events (permission unique = automation Spotify).
// `package` (le type seul) depuis P2b : Echo (unité privée) y greffe l'URL d'autorisation par son serveur.
public enum LocalSpotify {

    /// Une lecture répond en 0,1 à 0,5 s ; au-delà de 4 s, Spotify ne répondra plus avant 2 min.
    static let delaiLecture: TimeInterval = 4
    /// Une commande peut réveiller Spotify (première lecture) : un peu plus de marge.
    static let delaiCommande: TimeInterval = 6

    static func command(_ action: SpotifyAction,
                        repit: RepitSpotify = .shared,
                        executer: (String, TimeInterval) async -> ReponseAppleScript = { await LocalSpotify.run($0, delai: $1) }) async -> Bool {
        let stmt: String = switch action {
        case .play: "play"
        case .pause: "pause"
        case .next: "next track"
        case .previous: "previous track"
        case .volumeUp: "set sound volume to (sound volume + 10)"
        case .volumeDown: "set sound volume to (sound volume - 10)"
        // Valeurs absolues : on borne côté Swift puis on émet un littéral à POINT
        // décimal (osascript attend un point, jamais la virgule de la locale FR).
        case .setVolume(let v): "set sound volume to \(min(100, max(0, v)))"
        case .seek(let s): "set player position to \(String(format: "%.3f", max(0, s)))"
        case .toggleShuffle: "set shuffling to not shuffling"
        case .toggleRepeat: "set repeating to not repeating"
        }
        let reponse = await executer("tell application \"Spotify\" to \(stmt)", delaiCommande)
        // Spotify a répondu à un geste : il est vivant, la lecture reprend sans attendre la fin du répit.
        guard case .texte = reponse else { return false }
        await repit.noter(reponse, a: Date())
        return true
    }

    /// Spotify est-il lancé ? Lecture en mémoire (la liste des applications du système), SANS processus.
    /// À appeler depuis le fil principal : le système n'y tient la liste à jour qu'à la boucle principale.
    @MainActor static func spotifyLance() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty
    }

    /// État du lecteur, ou nil si Spotify n'est pas lancé / ne répond pas.
    ///
    /// `lance` est lu AVANT tout : un `osascript` coûte un processus (fork, chargement d'AppleScript,
    /// ~50 ms de CPU) toutes les 3 s, soit 20 par minute, et le script répondait « STOPPED » dans le vide
    /// quand Spotify était fermé (chantier #13 ; le 06/11 : « 15 osascript/min » mesurés sur l'app installée).
    /// `executer` est la porte de test : le vrai appel lance `osascript`, borné à `delaiLecture`.
    /// Pendant le répit d'un Spotify muet (`RepitSpotify`), aucun processus n'est lancé.
    static func nowPlaying(lance: Bool,
                           repit: RepitSpotify = .shared,
                           maintenant: @Sendable () -> Date = { Date() },
                           executer: (String, TimeInterval) async -> ReponseAppleScript = { await LocalSpotify.run($0, delai: $1) }) async -> PlayerState? {
        guard lance, await repit.peutInterroger(a: maintenant()) else { return nil }
        let script = """
        if application "Spotify" is running then
            tell application "Spotify"
                set sep to "§"
                return (player state as string) & sep & (name of current track) & sep & (artist of current track) & sep & (album of current track) & sep & (player position as string) & sep & ((duration of current track) / 1000 as string) & sep & (artwork url of current track) & sep & (sound volume as string) & sep & (id of current track) & sep & (shuffling as string) & sep & (repeating as string)
            end tell
        else
            return "STOPPED"
        end if
        """
        let reponse = await executer(script, delaiLecture)
        await repit.noter(reponse, a: maintenant())
        guard case .texte(let s) = reponse, s != "STOPPED" else { return nil }
        let f = s.components(separatedBy: "§")
        guard f.count >= 9 else { return nil }
        let pos = num(f[4]), dur = num(f[5])
        let id = f[8].components(separatedBy: ":").last ?? ""   // "spotify:track:ID" → "ID"
        return PlayerState(title: f[1], artist: f[2], album: f[3],
                           progress: dur > 0 ? min(1, pos / dur) : 0,
                           elapsed: mmss(pos), duration: mmss(dur),
                           isPlaying: f[0] == "playing", artURL: f[6].isEmpty ? nil : f[6],
                           volume: Int(num(f[7])), durationSeconds: dur,
                           trackID: id, positionSeconds: pos,
                           shuffling: f.count > 9 && f[9] == "true",
                           repeating: f.count > 10 && f[10] == "true")
    }

    /// Parse un réel renvoyé par AppleScript en tenant compte de la locale :
    /// `player position as string` donne "201,35…" (virgule) en FR → Double() échoue.
    private static func num(_ s: String) -> Double {
        Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    /// osascript BORNÉ : délai dur (SIGTERM puis SIGKILL), environnement explicite (PATH + HOME), tubes
    /// drainés au fil de l'eau. Avant le 15/11, un `waitUntilExit` sans délai tenait un fil GCD et le
    /// processus jusqu'à 2 min quand Spotify ne répondait plus.
    static func run(_ script: String, delai: TimeInterval) async -> ReponseAppleScript {
        do {
            let sortie = try await ProcessusBorne.executer(
                executable: URL(fileURLWithPath: "/usr/bin/osascript"), arguments: ["-e", script],
                environnement: ProcessusBorne.environnementFixe(home: NSHomeDirectory()), delai: delai)
            guard sortie.statut == 0 else { return .echec }
            return .texte(sortie.texteStdout.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch ErreurProcessus.delai {
            return .delai
        } catch {
            return .echec
        }
    }

    private static func mmss(_ seconds: Double) -> String {
        let s = Int(seconds); return String(format: "%d:%02d", s / 60, s % 60)
    }

    // L'URL d'autorisation (re-auth scope playback) vit dans `EchoAutorisationSpotify.swift` : son adresse de retour est
    // celle d'Echo, qui n'est pas de Musique (voir l'unité `echo` du registre).
}
