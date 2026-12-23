import Foundation

// LECTURE DU FLUX DE `mediaremote-adapter` (M3, version 0.9.1 de l'adaptateur).
//
// `stream` imprime une ligne JSON par changement : `{"type":"data","diff":<bool>,"payload":{…}}`. `payload` a les clés de
// `get` (README 0.9.1) ; `diff: false` = l'état COMPLET, `diff: true` = seulement les clés qui ont changé, une clé à `null`
// = disparue. Un `payload` vide (`{}`) = aucune application n'annonce de lecture.
//
// Un décodeur PUR et STRICT : la sortie vient d'un programme tiers qui parle à un framework privé d'Apple, donc elle n'est
// jamais crue sur parole. Une clé connue d'un autre type que celui du README rend la ligne ILLISIBLE (le mur le dit), jamais
// une valeur par défaut qui ressemblerait à une vraie lecture.
//
// Sonde du 28/11 (0.7.7, Darwin 27.2) : `bundleIdentifier` était ABSENT pour Spotify, seul `processIdentifier` était rendu.
// La 0.9.1 corrige ce cas (« Fix bundle identifier not being read sometimes ») et le rend (relu le 30/11), mais une
// application qui joue par un processus auxiliaire peut encore n'avoir qu'un pid : l'application est donc reconnue par
// `bundleIdentifier`, puis `parentApplicationBundleIdentifier`, puis le pid résolu (`ResolveurApplications`). Sans aucun des
// trois elle est INCONNUE, et une application inconnue n'est jamais prise pour Spotify.

/// L'état « en lecture » tel que l'adaptateur le décrit, champ par champ. Toutes les clés sont facultatives : `get` et
/// `stream` ne les rendent pas toutes, et un `diff` n'en porte que quelques-unes.
public struct InfosMediaRemote: Sendable, Equatable {
    public var bundleIdentifier: String?
    public var parentApplicationBundleIdentifier: String?
    public var processIdentifier: Int32?
    public var playing: Bool?
    public var title: String?
    public var artist: String?
    public var album: String?
    public var duration: Double?
    /// La position à l'instant `timestamp`.
    public var elapsedTime: Double?
    public var timestamp: Date?
    public var playbackRate: Double?
    /// La pochette, décodée du base64. nil quand absente, ou plus grosse que `LectureMediaRemote.pochetteMax`.
    public var artworkData: Data?
    public var artworkMimeType: String?
    /// Les commandes que l'application annonce, par identifiant MediaRemote : activée ou non. nil = la clé n'est pas dite
    /// (l'adaptateur n'a pas pu les énumérer, et `send` ne vérifie alors rien non plus).
    public var supportedCommands: [Int: Bool]?

    public init() {}

    public static let vide = InfosMediaRemote()
}

/// Ce que macOS sait de l'application qui joue.
public struct ApplicationLue: Sendable, Equatable {
    /// L'identifiant de paquet, nil quand inconnu.
    public var paquet: String?
    /// Le nom affiché (« Safari »), nil quand inconnu.
    public var nom: String?

    public init(paquet: String?, nom: String?) { self.paquet = paquet; self.nom = nom }
}

/// Retrouver une application à partir de ce que l'adaptateur en dit. Injecté : les tests ne demandent rien à macOS.
public struct ResolveurApplications: Sendable {
    public var parPid: @Sendable (Int32) -> ApplicationLue?
    public var nomDuPaquet: @Sendable (String) -> String?

    public init(parPid: @escaping @Sendable (Int32) -> ApplicationLue?, nomDuPaquet: @escaping @Sendable (String) -> String?) {
        self.parPid = parPid; self.nomDuPaquet = nomDuPaquet
    }

    /// Ne connaît rien : une application sans paquet reste inconnue.
    public static let aucun = ResolveurApplications(parPid: { _ in nil }, nomDuPaquet: { _ in nil })
}

public enum LectureMediaRemote {

    /// Une pochette de plus de 8 Mo (base64) n'est pas une pochette : elle est ignorée, la lecture reste lisible.
    public static let pochetteMax = 8 * 1_048_576
    /// Un titre de 300 caractères est déjà un titre de podcast : plus long, on coupe (jamais au milieu d'un scalaire).
    public static let longueurTexteMax = 300

    /// Identifiants MediaRemote des quatre gestes communs (table de `send`, README 0.7.7 ; inchangée en 0.9.1, qui la
    /// renvoie à `supportedCommands`) : kMRPlay 0, kMRPause 1, kMRTogglePlayPause 2, kMRNextTrack 4, kMRPreviousTrack 5.
    public static let idLecture = 0, idPause = 1, idBascule = 2, idSuivant = 4, idPrecedent = 5

    // MARK: - Le flux

    /// Applique UNE ligne de `stream` à l'état courant. nil = ligne ILLISIBLE (pas du JSON, pas la forme du README, une clé
    /// connue d'un autre type) : l'appelant le dit, il ne garde pas un état à moitié appliqué.
    public static func appliquer(ligne: Data, a courant: InfosMediaRemote) -> InfosMediaRemote? {
        guard let objet = (try? JSONSerialization.jsonObject(with: ligne)) as? [String: Any],
              objet["type"] as? String == "data",
              let diff = booleen(objet["diff"]),
              let charge = objet["payload"] as? [String: Any] else { return nil }
        return appliquer(charge: charge, a: diff ? courant : .vide)
    }

    /// Applique un dictionnaire de l'adaptateur (le `payload` d'une ligne, ou la sortie de `get`). Une clé à `null` efface
    /// le champ ; une clé inconnue est ignorée ; une clé connue d'un mauvais type rend nil.
    public static func appliquer(charge: [String: Any], a courant: InfosMediaRemote) -> InfosMediaRemote? {
        var i = courant
        for (cle, valeur) in charge {
            let nulle = valeur is NSNull
            switch cle {
            case "bundleIdentifier":
                guard nulle || valeur is String else { return nil }
                i.bundleIdentifier = nulle ? nil : texteNonVide(valeur)
            case "parentApplicationBundleIdentifier":
                guard nulle || valeur is String else { return nil }
                i.parentApplicationBundleIdentifier = nulle ? nil : texteNonVide(valeur)
            case "processIdentifier":
                if nulle { i.processIdentifier = nil; continue }
                guard let n = entier(valeur), n > 0, n <= Int(Int32.max) else { return nil }
                i.processIdentifier = Int32(n)
            case "playing":
                if nulle { i.playing = nil; continue }
                guard let b = booleen(valeur) else { return nil }
                i.playing = b
            case "title", "artist", "album":
                guard nulle || valeur is String else { return nil }
                let t = nulle ? nil : (valeur as? String).map(couper)
                if cle == "title" { i.title = t } else if cle == "artist" { i.artist = t } else { i.album = t }
            case "duration", "elapsedTime", "playbackRate":
                if nulle { poser(cle, nil, dans: &i); continue }
                // Un nombre qui n'est pas sain (NaN, infini, négatif) n'est pas une raison de tout jeter : le champ est
                // ABSENT (une durée inconnue est un flux). Un TEXTE à la place d'un nombre, lui, n'est pas le README.
                guard let n = valeur as? NSNumber, !estBooleen(n) else { return nil }
                let d = n.doubleValue
                poser(cle, d.isFinite && d >= 0 ? d : nil, dans: &i)
            case "timestamp":
                if nulle { i.timestamp = nil; continue }
                guard let t = valeur as? String else { return nil }
                i.timestamp = date(t)
            case "artworkData":
                if nulle { i.artworkData = nil; continue }
                guard let b64 = valeur as? String else { return nil }
                // Trop grosse ou mal encodée : la pochette manque, la lecture reste.
                i.artworkData = b64.utf8.count <= pochetteMax ? Data(base64Encoded: b64) : nil
            case "artworkMimeType":
                guard nulle || valeur is String else { return nil }
                i.artworkMimeType = nulle ? nil : texteNonVide(valeur)
            case "supportedCommands":
                if nulle { i.supportedCommands = nil; continue }
                guard let liste = valeur as? [Any] else { return nil }
                var commandes: [Int: Bool] = [:]
                for element in liste {
                    // README 0.9.1 : chaque clé sauf `id` peut manquer. Un élément sans `id` entier est ignoré, un `enabled`
                    // absent compte comme activé (c'est ce que fait `send`, qui ne refuse que ce qui est DIT désactivé).
                    guard let d = element as? [String: Any], let id = d["id"].flatMap(entier) else { continue }
                    commandes[id] = booleen(d["enabled"]) ?? true
                }
                i.supportedCommands = commandes
            default:
                continue
            }
        }
        return i
    }

    // MARK: - De l'état à la lecture

    /// L'application qui joue. Ordre : `parentApplicationBundleIdentifier` (Safari derrière `com.apple.WebKit.GPU`), puis
    /// `bundleIdentifier`, puis le pid résolu. Si UN de ces identifiants est celui de Spotify, c'est Spotify.
    public static func application(_ i: InfosMediaRemote, resolveur: ResolveurApplications) -> ApplicationLue? {
        let declares = [i.parentApplicationBundleIdentifier, i.bundleIdentifier].compactMap { $0 }
        let parPid = declares.isEmpty ? i.processIdentifier.flatMap(resolveur.parPid) : nil
        let tous = declares + [parPid?.paquet].compactMap { $0 }
        let paquet = tous.contains(IdentifiantSource.paquetSpotify) ? IdentifiantSource.paquetSpotify : tous.first
        let nom = paquet.flatMap(resolveur.nomDuPaquet) ?? parPid?.nom
        guard paquet != nil || nom != nil else { return nil }
        return ApplicationLue(paquet: paquet, nom: nom)
    }

    /// La lecture de cet état à l'instant `maintenant`, ou nil quand rien ne joue (aucun titre : `payload` vide, ou une
    /// application qui n'annonce pas de titre ; README : « media with a null or absent title is ignored »).
    ///
    /// La position : `elapsedTime` est celle de l'instant `timestamp` ; tant que ça joue elle avance au rythme
    /// `playbackRate` (1 par défaut). Jamais négative, jamais plus que la durée.
    public static func lecture(_ i: InfosMediaRemote, maintenant: Date, application: ApplicationLue?,
                               urlPochette: String?) -> LectureEnCours? {
        guard let titre = i.title, !titre.isEmpty else { return nil }
        let enLecture = i.playing ?? false
        let duree = i.duration ?? 0
        var position = i.elapsedTime ?? 0
        if enLecture, let t = i.timestamp {
            let vitesse = i.playbackRate ?? 1
            position += max(0, maintenant.timeIntervalSince(t)) * vitesse
        }
        position = max(0, position)
        if duree > 0 { position = min(position, duree) }
        let artiste = i.artist ?? "", album = i.album ?? ""
        let paquet = application?.paquet
        return LectureEnCours(
            titre: titre, artiste: artiste, album: album, enLecture: enLecture,
            positionSecondes: position, dureeSecondes: duree, urlPochette: urlPochette,
            cle: couper("\(paquet ?? "?")|\(artiste)|\(titre)|\(album)"),
            identifiantSpotify: "", volume: nil,
            // MediaRemote ne dit ni l'aléatoire ni la répétition de façon fiable (absents à la sonde du 28/11) : le repli ne
            // les montre pas, il ne les invente pas non plus.
            aleatoire: false, repetition: false,
            application: paquet, nomApplication: application?.nom)
    }

    /// Les gestes que l'application annonce. Sans liste (non énumérée), les quatre : l'adaptateur envoie alors sans vérifier.
    /// Lecture et pause passent aussi par la bascule (2) quand l'application n'annonce qu'elle.
    public static func gestes(_ i: InfosMediaRemote) -> Set<CommandeMusique> {
        guard let c = i.supportedCommands else { return Set(CommandeMusique.allCases) }
        let actif: (Int) -> Bool = { c[$0] == true }
        var g: Set<CommandeMusique> = []
        if actif(idLecture) || actif(idBascule) { g.insert(.lecture) }
        if actif(idPause) || actif(idBascule) { g.insert(.pause) }
        if actif(idSuivant) { g.insert(.suivant) }
        if actif(idPrecedent) { g.insert(.precedent) }
        return g
    }

    /// L'identifiant MediaRemote à envoyer pour ce geste, ou nil quand l'application ne le prend pas.
    public static func identifiant(_ geste: CommandeMusique, infos i: InfosMediaRemote) -> Int? {
        let c = i.supportedCommands
        let actif: (Int) -> Bool = { c == nil || c?[$0] == true }
        switch geste {
        case .lecture: return actif(idLecture) ? idLecture : (actif(idBascule) ? idBascule : nil)
        case .pause: return actif(idPause) ? idPause : (actif(idBascule) ? idBascule : nil)
        case .suivant: return actif(idSuivant) ? idSuivant : nil
        case .precedent: return actif(idPrecedent) ? idPrecedent : nil
        }
    }

    // MARK: - Types stricts

    private static func poser(_ cle: String, _ v: Double?, dans i: inout InfosMediaRemote) {
        switch cle {
        case "duration": i.duration = v
        case "elapsedTime": i.elapsedTime = v
        default: i.playbackRate = v
        }
    }

    private static func texteNonVide(_ v: Any) -> String? {
        guard let s = v as? String, !s.isEmpty else { return nil }
        return couper(s)
    }

    private static func estBooleen(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    /// Un VRAI booléen JSON : `1` et `0` sont des nombres, pas `true` et `false`.
    private static func booleen(_ v: Any?) -> Bool? {
        guard let n = v as? NSNumber, estBooleen(n) else { return nil }
        return n.boolValue
    }

    private static func entier(_ v: Any) -> Int? {
        guard let n = v as? NSNumber, !estBooleen(n) else { return nil }
        let d = n.doubleValue
        return d.isFinite && d == d.rounded() && abs(d) < 1_000_000_000_000 ? Int(d) : nil
    }

    /// « 2026-11-28T00:46:49Z » ; avec ou sans fractions de seconde. Une date illisible est ABSENTE (la position ne
    /// s'extrapole pas), pas une raison de jeter la ligne.
    private static func date(_ t: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: t) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: t)
    }

    static func couper(_ s: String) -> String {
        let scalaires = s.unicodeScalars
        guard scalaires.count > longueurTexteMax else { return s }
        var vue = String.UnicodeScalarView()
        vue.append(contentsOf: scalaires.prefix(longueurTexteMax))
        return String(vue)
    }
}
