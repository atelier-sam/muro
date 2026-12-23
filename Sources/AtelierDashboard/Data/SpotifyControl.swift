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

// API Web Spotify — exploitée pour ce qu'AppleScript ne donne PAS : la PLAYLIST
// en cours + les morceaux À SUIVRE (file d'attente). Token via le gestionnaire de secrets.
actor SpotifyWeb {
    static let shared = SpotifyWeb()
    private var token: String?
    private var expiry = Date.distantPast

    /// La playlist, la file et l'APPAREIL qui joue. L'appareil vient du même `GET /me/player` que la playlist : aucune
    /// lecture de plus (le libellé « en lecture · … » n'avait pas de nom à afficher, 27/11).
    func enrich() async -> PlanAVenir.Lecture? {
        guard let t = await accessToken() else { return nil }
        async let lecteur = etatLecteur(token: t)
        async let nx = upNext(token: t)
        let l = await lecteur
        let r = PlanAVenir.Lecture(playlist: l.playlist, aVenir: await nx, appareil: l.appareil)
        return (r.playlist == nil && r.aVenir.isEmpty && r.appareil == nil) ? nil : r
    }

    private func upNext(token: String) async -> [String] {
        guard let data = await get("https://api.spotify.com/v1/me/player/queue", token) else { return [] }
        struct R: Decodable {
            struct A: Decodable { let name: String? }
            struct T: Decodable { let name: String?; let artists: [A]? }
            let queue: [T]?
        }
        // File complète (jusqu'à 15) « Titre — Artiste » pour le détail ; le widget
        // glanceable n'en affiche que les premiers.
        return (try? JSONDecoder().decode(R.self, from: data))?.queue?.prefix(15).compactMap { t in
            guard let n = t.name else { return nil }
            if let a = t.artists?.first?.name, !a.isEmpty { return "\(n) — \(a)" }
            return n
        } ?? []
    }

    /// `GET /me/player` : le contexte joué (playlist, album, artiste → son nom) ET le nom de l'appareil. Le nom de
    /// l'appareil est lu AVANT le contexte : une lecture sans contexte (morceau lancé seul) a quand même un appareil.
    private func etatLecteur(token: String) async -> (playlist: String?, appareil: String?) {
        guard let data = await get("https://api.spotify.com/v1/me/player", token) else { return (nil, nil) }
        struct R: Decodable {
            struct C: Decodable { let type: String?; let uri: String? }
            struct D: Decodable { let name: String? }
            let context: C?
            let device: D?
        }
        guard let r = try? JSONDecoder().decode(R.self, from: data) else { return (nil, nil) }
        let nomAppareil = r.device?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let appareil = (nomAppareil?.isEmpty ?? true) ? nil : nomAppareil
        guard let c = r.context, let uri = c.uri, let id = uri.split(separator: ":").last.map(String.init) else {
            return (nil, appareil)
        }
        let playlist: String?
        switch c.type {
        case "playlist": playlist = await name("https://api.spotify.com/v1/playlists/\(id)?fields=name", token)
        case "album":    playlist = await name("https://api.spotify.com/v1/albums/\(id)", token)
        case "artist":   playlist = await name("https://api.spotify.com/v1/artists/\(id)", token)
        default:         playlist = nil
        }
        return (playlist, appareil)
    }

    private func name(_ url: String, _ token: String) async -> String? {
        guard let data = await get(url, token) else { return nil }
        struct R: Decodable { let name: String? }
        return (try? JSONDecoder().decode(R.self, from: data))?.name
    }

    private func get(_ url: String, _ token: String) async -> Data? {
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u); req.timeoutInterval = 8
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// La connexion de l'application d'abord (PKCE, PLAN §2.4b), puis, seulement si elle n'existe pas ou n'est plus
    /// utilisable, le flux par Echo (secret client + jeton de rafraîchissement du trousseau).
    private func accessToken() async -> String? {
        // Connecteur Spotify retiré : plus aucun jeton, pas même celui gardé en mémoire (il valait encore jusqu'à une heure).
        guard !ConnecteursRetires.partage.estRetire(.spotify) else { token = nil; return nil }
        return await SpotifyApp.choisirJeton(app: { await SpotifyApp.connexion.jeton() }, echo: { await self.jetonParEcho() })
    }

    private func jetonParEcho() async -> String? {
        if let token, Date() < expiry { return token }
        guard let id = await SecretStore.valeur(.spotifyClientId),
              let secret = await SecretStore.valeur(.spotifyClientSecret),
              let refresh = await SecretStore.valeur(.spotifyRefresh) else { return nil }
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"; req.timeoutInterval = 8
        req.setValue("Basic \(Data("\(id):\(secret)".utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = "grant_type=refresh_token&refresh_token=\(refresh)".data(using: .utf8)
        struct T: Decodable { let access_token: String; let expires_in: Int }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let t = try? JSONDecoder().decode(T.self, from: data) else { return nil }
        token = t.access_token; expiry = Date().addingTimeInterval(Double(t.expires_in - 30))
        return t.access_token
    }
}
