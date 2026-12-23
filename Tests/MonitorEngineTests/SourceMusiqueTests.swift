// SourceMusiqueTests.swift
//
// Les sources de musique (V1 §1.5, M3), sans application, sans macOS et sans adaptateur réel : le décodeur du flux de
// `mediaremote-adapter stream` sur des LIGNES FICTIVES écrites d'après son README (0.9.1) et la sonde du 28/11, la sonde,
// le flux et la panne de `SourceMediaRemote` avec de FAUX lanceurs, les phrases d'échec. Aucun processus n'est lancé ici.

import Foundation
import Testing
@testable import MonitorEngine

// MARK: - Les faux lanceurs

/// Le lanceur ponctuel de test (`test`, `send`) : note chaque appel (arguments, délai) et rend les réponses prévues, dans
/// l'ordre ; la dernière se répète. Verrouillé : la source est un acteur, mais le lanceur est appelé depuis des tâches.
private final class FauxLanceur: @unchecked Sendable {
    private let verrou = NSLock()
    private var reponses: [ReponseAdaptateur]
    private var _appels: [(arguments: [String], delai: TimeInterval)] = []
    /// Une attente avant chaque réponse : pendant qu'elle dure, d'autres appels arrivent, comme sur un vrai Mac occupé.
    private let attente: Duration?

    init(_ reponses: [ReponseAdaptateur], attente: Duration? = nil) { self.reponses = reponses; self.attente = attente }

    var appels: [(arguments: [String], delai: TimeInterval)] { verrou.lock(); defer { verrou.unlock() }; return _appels }
    func nombre(_ commande: String) -> Int { appels.filter { $0.arguments.first == commande }.count }

    /// Synchrone : un verrou ne se prend pas depuis un contexte asynchrone.
    private func repondre(_ arguments: [String], _ delai: TimeInterval) -> ReponseAdaptateur {
        verrou.lock(); defer { verrou.unlock() }
        _appels.append((arguments, delai))
        return reponses.count > 1 ? reponses.removeFirst() : (reponses.first ?? .echecLancement)
    }

    func lanceur() -> LanceurAdaptateur {
        { [self] arguments, delai in
            if let attente { try? await Task.sleep(for: attente) }
            return repondre(arguments, delai)
        }
    }
}

/// Un faux flux : il ne fait que noter qu'on l'a arrêté.
private final class FauxFlux: FluxAdaptateur, @unchecked Sendable {
    private let verrou = NSLock()
    private var _arrete = false
    var arrete: Bool { verrou.lock(); defer { verrou.unlock() }; return _arrete }
    func arreter() { verrou.lock(); _arrete = true; verrou.unlock() }
}

/// Le lanceur de flux de test : garde la porte de réception de CHAQUE flux lancé, pour y pousser des lignes à la main.
private final class FauxLanceurFlux: @unchecked Sendable {
    private let verrou = NSLock()
    private var _lances: [(arguments: [String], flux: FauxFlux, recevoir: @Sendable (EvenementFlux) -> Void)] = []
    private var _echouer = false

    var lancements: Int { verrou.lock(); defer { verrou.unlock() }; return _lances.count }
    var arguments: [[String]] { verrou.lock(); defer { verrou.unlock() }; return _lances.map(\.arguments) }
    func flux(_ i: Int) -> FauxFlux { verrou.lock(); defer { verrou.unlock() }; return _lances[i].flux }
    func echouer(_ v: Bool) { verrou.lock(); _echouer = v; verrou.unlock() }

    func lanceur() -> LanceurFlux {
        { [self] arguments, recevoir in
            verrou.lock(); defer { verrou.unlock() }
            guard !_echouer else { _lances.append((arguments, FauxFlux(), { _ in })); return nil }
            let f = FauxFlux()
            _lances.append((arguments, f, recevoir))
            return f
        }
    }

    /// Une ligne sur le flux `i` (le dernier par défaut).
    func emettre(_ texte: String, flux i: Int? = nil) {
        verrou.lock(); let r = _lances[i ?? (_lances.count - 1)].recevoir; verrou.unlock()
        r(.ligne(Data(texte.utf8)))
    }

    func finir(_ statut: Int32, _ raison: String? = nil, flux i: Int? = nil) {
        verrou.lock(); let r = _lances[i ?? (_lances.count - 1)].recevoir; verrou.unlock()
        r(.fin(statut: statut, raison: raison))
    }
}

/// Une horloge que le test fait avancer. Départ : 2027-01-15T08:00:00Z.
private final class Horloge: @unchecked Sendable {
    private let verrou = NSLock()
    private var t = Date(timeIntervalSince1970: 1_800_000_000)
    var maintenant: Date { verrou.lock(); defer { verrou.unlock() }; return t }
    func avancer(_ s: TimeInterval) { verrou.lock(); t = t.addingTimeInterval(s); verrou.unlock() }
}

private func sortie(_ statut: Int32 = 0, _ texte: String = "") -> ReponseAdaptateur {
    .sortie(statut: statut, stdout: Data(texte.utf8))
}

/// Attend qu'une condition soit vraie (le flux passe par une tâche), au plus 2 s.
private func attendre(_ condition: () async -> Bool) async {
    for _ in 0..<200 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
}

/// Une ligne COMPLÈTE de `stream` pour un morceau FICTIF qui joue, horodaté à l'instant de départ de l'horloge.
private let ligneQuiJoue = #"""
{"type":"data","diff":false,"payload":{"bundleIdentifier":"com.apple.Music","playing":true,"title":"Midnight City",\#
"artist":"M83","album":"Hurry Up, We're Dreaming","duration":243.5,"elapsedTime":12.0,"playbackRate":1,\#
"timestamp":"2027-01-15T08:00:00Z","processIdentifier":4242,\#
"supportedCommands":[{"id":0,"name":"Play","enabled":true},{"id":1,"name":"Pause","enabled":true},\#
{"id":2,"name":"TogglePlayPause","enabled":true},{"id":4,"name":"NextTrack","enabled":true},\#
{"id":5,"name":"PreviousTrack","enabled":false},{"id":24,"enabled":true,"options":{"x":false}}]}}
"""#
private let ligneVide = #"{"type":"data","diff":false,"payload":{}}"#

private func infos(_ ligne: String, sur courant: InfosMediaRemote = .vide) -> InfosMediaRemote? {
    LectureMediaRemote.appliquer(ligne: Data(ligne.utf8), a: courant)
}

// MARK: - Les identifiants

@Suite("Sources de musique : identifiants")
struct IdentifiantSourceTests {
    @Test("les noms stockés ne changent pas : ce sont ceux des réglages de la personne")
    func nomsStables() {
        #expect(IdentifiantSource.spotify.rawValue == "spotify")
        #expect(IdentifiantSource.macSysteme.rawValue == "mac")
        #expect(IdentifiantSource.integrees.map(\.rawValue) == ["spotify", "mac"])
        #expect(IdentifiantSource.plugin("radio#salon").rawValue == "plugin:radio#salon")
        #expect(IdentifiantSource.paquetSpotify == "com.spotify.client")
    }

    @Test("une source plugin se relit de son réglage ; une clé abîmée retombe sur Spotify (V2 §2.4d)")
    func sourcePluginStockee() {
        #expect(IdentifiantSource.depuisReglage("plugin:radio#salon") == .plugin("radio#salon"))
        #expect(IdentifiantSource.depuisReglage("plugin:radio#principal").clePlugin == "radio#principal")
        for abimee in ["plugin:", "plugin:radio", "plugin:#salon", "plugin:radio#", "plugin:a#b#c", "plugin:ra dio#salon",
                       "plugin:radio#salé", "Plugin:radio#salon", "plugin:" + String(repeating: "a", count: 200) + "#b"] {
            #expect(IdentifiantSource.depuisReglage(abimee) == .spotify, "« \(abimee) »")
        }
        // Aller-retour : ce qui s'écrit se relit à l'identique.
        let s = IdentifiantSource.plugin("lecteur-local#bureau")
        #expect(IdentifiantSource(rawValue: s.rawValue) == s)
        #expect(IdentifiantSource.spotify.clePlugin == nil)
    }

    @Test("un réglage inconnu ou absent se relit comme Spotify, le comportement d'avant")
    func repliSurSpotify() {
        #expect(IdentifiantSource.depuisReglage(nil) == .spotify)
        #expect(IdentifiantSource.depuisReglage("") == .spotify)
        #expect(IdentifiantSource.depuisReglage("apple-music") == .spotify)
        #expect(IdentifiantSource.depuisReglage("Mac") == .spotify, "la casse compte : un autre nom n'est pas celui-ci")
        #expect(IdentifiantSource.depuisReglage("mac") == .macSysteme)
        #expect(IdentifiantSource.depuisReglage("spotify") == .spotify)
    }

    @Test("l'autre source est l'autre, dans les deux sens")
    func lAutre() {
        #expect(IdentifiantSource.spotify.autre == .macSysteme)
        #expect(IdentifiantSource.macSysteme.autre == .spotify)
        #expect(IdentifiantSource.spotify.libelle == "Spotify")
        #expect(IdentifiantSource.macSysteme.libelle == "ce qui joue sur le Mac")
        #expect(IdentifiantSource.plugin("radio#salon").autre == .spotify, "un plugin propose le comportement d'avant")
    }

    @Test("seul Spotify accepte tous les gestes : la règle que lisent la commande ET l'écran")
    func gestesAcceptes() {
        #expect(IdentifiantSource.spotify.accepteTousLesGestes)
        #expect(!IdentifiantSource.macSysteme.accepteTousLesGestes)
        // Une source neuve sans décision ne doit pas hériter des gestes de Spotify : la liste est celle de ce test.
        #expect((IdentifiantSource.integrees + [.plugin("radio#salon")]).filter(\.accepteTousLesGestes) == [.spotify])
    }

    @Test("une lecture n'est celle de Spotify que si son paquet est CONNU et est celui de Spotify")
    func estSpotify() {
        func l(_ app: String?) -> LectureEnCours {
            LectureEnCours(titre: "t", artiste: "", album: "", enLecture: true, positionSecondes: 0, dureeSecondes: 0,
                           cle: "c", application: app)
        }
        #expect(l("com.spotify.client").estSpotify)
        #expect(!l(nil).estSpotify, "une application inconnue n'est jamais prise pour Spotify")
        #expect(!l("com.apple.Safari").estSpotify)
        #expect(!l("com.spotify.client.helper").estSpotify)
    }
}

// MARK: - Le décodeur

@Suite("mediaremote-adapter stream : décodeur strict")
struct LectureMediaRemoteTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("une ligne complète : tous les champs du README, les commandes annoncées")
    func ligneComplete() throws {
        let i = try #require(infos(ligneQuiJoue))
        #expect(i.bundleIdentifier == "com.apple.Music" && i.processIdentifier == 4242 && i.playing == true)
        #expect(i.title == "Midnight City" && i.artist == "M83" && i.album == "Hurry Up, We're Dreaming")
        #expect(i.duration == 243.5 && i.elapsedTime == 12 && i.playbackRate == 1 && i.timestamp == t0)
        #expect(i.supportedCommands == [0: true, 1: true, 2: true, 4: true, 5: false, 24: true])
    }

    @Test("la position avance depuis `timestamp` tant que ça joue, au rythme `playbackRate`, bornée par la durée")
    func position() throws {
        let i = try #require(infos(ligneQuiJoue))
        let app = ApplicationLue(paquet: "com.apple.Music", nom: "Musique")
        let l = try #require(LectureMediaRemote.lecture(i, maintenant: t0.addingTimeInterval(30), application: app, urlPochette: nil))
        #expect(l.positionSecondes == 42 && l.dureeSecondes == 243.5 && l.enLecture)
        #expect(l.application == "com.apple.Music" && l.nomApplication == "Musique")
        #expect(l.cle == "com.apple.Music|M83|Midnight City|Hurry Up, We're Dreaming")
        #expect(l.identifiantSpotify == "" && l.volume == nil && !l.aleatoire && !l.repetition,
                "ni id Spotify, ni volume, ni aléatoire, ni répétition : MediaRemote ne les dit pas")
        var double = i; double.playbackRate = 2
        #expect(LectureMediaRemote.lecture(double, maintenant: t0.addingTimeInterval(30), application: nil, urlPochette: nil)?.positionSecondes == 72)
        #expect(LectureMediaRemote.lecture(i, maintenant: t0.addingTimeInterval(3600), application: nil, urlPochette: nil)?.positionSecondes == 243.5)
        var pause = i; pause.playing = false
        #expect(LectureMediaRemote.lecture(pause, maintenant: t0.addingTimeInterval(30), application: nil, urlPochette: nil)?.positionSecondes == 12,
                "en pause, la position ne court pas")
        var sansHeure = i; sansHeure.timestamp = nil
        #expect(LectureMediaRemote.lecture(sansHeure, maintenant: t0.addingTimeInterval(30), application: nil, urlPochette: nil)?.positionSecondes == 12)
        #expect(LectureMediaRemote.lecture(i, maintenant: t0.addingTimeInterval(-50), application: nil, urlPochette: nil)?.positionSecondes == 12,
                "une horloge en arrière ne fait pas reculer la position")
    }

    @Test("`payload` vide, ou un titre absent ou vide : rien ne joue")
    func rien() throws {
        let vide = try #require(infos(ligneVide))
        #expect(vide == .vide)
        #expect(LectureMediaRemote.lecture(vide, maintenant: t0, application: nil, urlPochette: nil) == nil)
        var sansTitre = try #require(infos(ligneQuiJoue)); sansTitre.title = ""
        #expect(LectureMediaRemote.lecture(sansTitre, maintenant: t0, application: nil, urlPochette: nil) == nil)
    }

    @Test("un diff s'applique sur l'état courant ; une clé à null s'efface ; une ligne complète repart de zéro")
    func diff() throws {
        let base = try #require(infos(ligneQuiJoue))
        let d = try #require(infos(#"{"type":"data","diff":true,"payload":{"playing":false,"album":null,"elapsedTime":80.5}}"#, sur: base))
        #expect(d.playing == false && d.album == nil && d.elapsedTime == 80.5)
        #expect(d.title == "Midnight City" && d.bundleIdentifier == "com.apple.Music", "le reste ne bouge pas")
        let complet = try #require(infos(#"{"type":"data","diff":false,"payload":{"title":"Autre"}}"#, sur: base))
        #expect(complet.title == "Autre" && complet.artist == nil && complet.bundleIdentifier == nil,
                "diff:false = l'état COMPLET, rien ne reste du précédent")
        #expect(infos(#"{"type":"data","diff":false,"payload":{"inconnue":[1,2],"title":"x"}}"#)?.title == "x",
                "une clé inconnue est ignorée")
    }

    @Test("une ligne qui n'est pas celle du README est ILLISIBLE, jamais une lecture inventée")
    func illisible() {
        let lignes = [
            "", "n'importe quoi", "null", "[]", #"{"type":"data","diff":false}"#,
            #"{"type":"autre","diff":false,"payload":{}}"#, #"{"type":"data","diff":0,"payload":{}}"#,
            #"{"type":"data","diff":false,"payload":[]}"#,
            #"{"type":"data","diff":false,"payload":{"title":42}}"#,
            #"{"type":"data","diff":false,"payload":{"playing":1}}"#,
            #"{"type":"data","diff":false,"payload":{"duration":"243"}}"#,
            #"{"type":"data","diff":false,"payload":{"elapsedTime":true}}"#,
            #"{"type":"data","diff":false,"payload":{"processIdentifier":"12"}}"#,
            #"{"type":"data","diff":false,"payload":{"processIdentifier":-3}}"#,
            #"{"type":"data","diff":false,"payload":{"bundleIdentifier":7}}"#,
            #"{"type":"data","diff":false,"payload":{"artworkData":12}}"#,
            #"{"type":"data","diff":false,"payload":{"supportedCommands":{"id":0}}}"#,
            #"{"type":"data","diff":false,"payload":{"timestamp":5}}"#,
        ]
        for l in lignes { #expect(infos(l) == nil, "« \(l) »") }
    }

    @Test("des nombres absurdes (négatifs) sont ABSENTS ; une date illisible aussi, sans jeter la ligne")
    func absurdes() throws {
        let i = try #require(infos(#"{"type":"data","diff":false,"payload":{"title":"t","duration":-4,"elapsedTime":-1,"timestamp":"hier"}}"#))
        #expect(i.duration == nil && i.elapsedTime == nil && i.timestamp == nil)
        let l = try #require(LectureMediaRemote.lecture(i, maintenant: t0, application: nil, urlPochette: nil))
        #expect(l.positionSecondes == 0 && l.dureeSecondes == 0)
        #expect(infos(#"{"type":"data","diff":false,"payload":{"timestamp":"2027-01-15T08:00:00.250Z"}}"#)?.timestamp
                == t0.addingTimeInterval(0.25), "fractions de seconde comprises")
    }

    @Test("un texte trop long est coupé à 300 scalaires, jamais au milieu d'un caractère")
    func coupe() throws {
        let long = String(repeating: "é", count: 400)
        let i = try #require(infos(#"{"type":"data","diff":false,"payload":{"title":"\#(long)"}}"#))
        #expect(i.title?.unicodeScalars.count == 300)
    }

    @Test("la pochette est décodée du base64 ; trop grosse ou mal encodée, elle manque et la ligne reste lisible")
    func pochette() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let i = try #require(infos(#"{"type":"data","diff":false,"payload":{"title":"t","artworkData":"\#(png.base64EncodedString())","artworkMimeType":"image/png"}}"#))
        #expect(i.artworkData == png && i.artworkMimeType == "image/png")
        #expect(try #require(infos(#"{"type":"data","diff":false,"payload":{"title":"t","artworkData":"%%%"}}"#)).artworkData == nil)
        let enorme = String(repeating: "A", count: LectureMediaRemote.pochetteMax + 4)
        #expect(try #require(infos(#"{"type":"data","diff":false,"payload":{"title":"t","artworkData":"\#(enorme)"}}"#)).artworkData == nil)
    }

    @Test("les gestes viennent des commandes annoncées ; sans liste, les quatre ; la bascule sert lecture et pause")
    func gestes() throws {
        let i = try #require(infos(ligneQuiJoue))
        #expect(LectureMediaRemote.gestes(i) == [.lecture, .pause, .suivant], "précédent est annoncé DÉSACTIVÉ")
        #expect(LectureMediaRemote.gestes(.vide) == Set(CommandeMusique.allCases))
        var bascule = InfosMediaRemote(); bascule.supportedCommands = [2: true]
        #expect(LectureMediaRemote.gestes(bascule) == [.lecture, .pause])
        #expect(LectureMediaRemote.identifiant(.lecture, infos: bascule) == 2 && LectureMediaRemote.identifiant(.suivant, infos: bascule) == nil)
        var rien = InfosMediaRemote(); rien.supportedCommands = [:]
        #expect(LectureMediaRemote.gestes(rien).isEmpty, "une liste vide : aucun bouton")
        #expect(LectureMediaRemote.identifiant(.precedent, infos: i) == nil)
        #expect([CommandeMusique.lecture, .pause, .suivant, .precedent].map { LectureMediaRemote.identifiant($0, infos: .vide) }
                == [0, 1, 4, 5], "MRCommand : kMRPlay 0, kMRPause 1, kMRNextTrack 4, kMRPreviousTrack 5")
        let sansEnabled = try #require(infos(#"{"type":"data","diff":false,"payload":{"supportedCommands":[{"id":4},{"name":"sans id"}]}}"#))
        #expect(sansEnabled.supportedCommands == [4: true], "`enabled` absent = activé ; un élément sans id est ignoré")
    }

    @Test("l'application : le parent, puis le paquet, puis le pid résolu ; Spotify reconnu partout ; inconnue = jamais Spotify")
    func application() throws {
        let resolveur = ResolveurApplications(
            parPid: { $0 == 37831 ? ApplicationLue(paquet: "com.spotify.client", nom: "Spotify") : nil },
            nomDuPaquet: { ["com.apple.Safari": "Safari", "com.spotify.client": "Spotify"][$0] })
        var i = InfosMediaRemote()
        i.processIdentifier = 37831
        #expect(LectureMediaRemote.application(i, resolveur: resolveur) == ApplicationLue(paquet: "com.spotify.client", nom: "Spotify"),
                "la sonde du 28/11 : Spotify sans bundleIdentifier, reconnu par son pid")
        i.processIdentifier = 99
        #expect(LectureMediaRemote.application(i, resolveur: resolveur) == nil, "ni paquet ni pid connu : inconnue")
        i.bundleIdentifier = "com.apple.WebKit.GPU"; i.parentApplicationBundleIdentifier = "com.apple.Safari"
        #expect(LectureMediaRemote.application(i, resolveur: resolveur) == ApplicationLue(paquet: "com.apple.Safari", nom: "Safari"))
        i.parentApplicationBundleIdentifier = "com.spotify.client"
        #expect(LectureMediaRemote.application(i, resolveur: resolveur)?.paquet == "com.spotify.client")
        var seul = InfosMediaRemote(); seul.bundleIdentifier = "org.videolan.vlc"
        #expect(LectureMediaRemote.application(seul, resolveur: .aucun) == ApplicationLue(paquet: "org.videolan.vlc", nom: nil))
        var paquetConnu = InfosMediaRemote(); paquetConnu.bundleIdentifier = "com.apple.Music"; paquetConnu.processIdentifier = 37831
        #expect(LectureMediaRemote.application(paquetConnu, resolveur: resolveur)?.paquet == "com.apple.Music",
                "un paquet DIT n'est pas contredit par le pid")
    }
}

// MARK: - Les durées

@Suite("LectureEnCours : durées et progression")
struct LectureEnCoursAffichageTests {
    @Test("minutes sans zéro, secondes sur deux chiffres, tronquées")
    func format() {
        #expect(LectureEnCours.minutesSecondes(0) == "0:00")
        #expect(LectureEnCours.minutesSecondes(59.9) == "0:59")
        #expect(LectureEnCours.minutesSecondes(61.5) == "1:01")
        #expect(LectureEnCours.minutesSecondes(200) == "3:20")
        #expect(LectureEnCours.minutesSecondes(3600) == "60:00")
    }

    @Test("un nombre qui n'en est pas un dit 0:00 au lieu de faire tomber l'application")
    func absurde() {
        for v in [Double.nan, .infinity, -.infinity, -1, 2_000_000_000] {
            #expect(LectureEnCours.minutesSecondes(v) == "0:00", "\(v)")
        }
    }

    @Test("la progression va de 0 à 1 et vaut 0 sans durée")
    func progression() {
        func l(_ p: Double, _ d: Double) -> LectureEnCours {
            LectureEnCours(titre: "t", artiste: "", album: "", enLecture: true, positionSecondes: p, dureeSecondes: d, cle: "c")
        }
        #expect(l(50, 200).progression == 0.25)
        #expect(l(500, 200).progression == 1)
        #expect(l(10, 0).progression == 0)
        #expect(l(0, 200).progression == 0)
    }
}

// MARK: - Les phrases

@Suite("Phrases d'une source qui ne répond pas")
struct PhraseSourceMusiqueTests {
    @Test("la version se dit sans zéro inutile")
    func version() {
        #expect(PhraseSourceMusique.version(major: 15, minor: 4, patch: 0) == "15.4")
        #expect(PhraseSourceMusique.version(major: 15, minor: 4, patch: 1) == "15.4.1")
        #expect(PhraseSourceMusique.version(major: 26, minor: 0, patch: 0) == "26")
        #expect(PhraseSourceMusique.version(major: 26, minor: 0, patch: 2) == "26.0.2")
    }

    @Test("une source saine ou jamais sondée n'a rien à dire")
    func rienADire() {
        for s in IdentifiantSource.integrees + [.plugin("radio#salon")] {
            #expect(PhraseSourceMusique.phrase(source: s, sante: .saine, macOS: "15.4") == nil)
            #expect(PhraseSourceMusique.phrase(source: s, sante: .inconnue, macOS: "15.4") == nil)
        }
    }

    @Test("« ce qui joue sur le Mac » en panne : dit macOS et propose Spotify")
    func macEnPanne() throws {
        for cause in [CauseSource.sonde(code: 1), .delai, .illisible, .lancement] {
            let p = try #require(PhraseSourceMusique.phrase(source: .macSysteme, sante: .indisponible(cause), macOS: "15.4"))
            #expect(p == "La source « ce qui joue sur le Mac » ne répond plus sous macOS 15.4. "
                    + "Choisis « Spotify » dans Réglages › Plugins › Musique.", "\(cause)")
        }
    }

    @Test("adaptateur absent : on dit qu'il n'est pas livré, jamais qu'il est tombé en panne")
    func absent() throws {
        let p = try #require(PhraseSourceMusique.phrase(source: .macSysteme, sante: .indisponible(.adaptateurAbsent), macOS: "15.4"))
        #expect(p == "La source « ce qui joue sur le Mac » n'est pas livrée dans cette version de l'app. "
                + "Choisis « Spotify » dans Réglages › Plugins › Musique.")
        #expect(!p.contains("macOS"), "la version de macOS n'y est pour rien")
    }

    @Test("Spotify qui ne répond plus propose l'autre source")
    func spotifyMuet() throws {
        let p = try #require(PhraseSourceMusique.phrase(source: .spotify, sante: .indisponible(.delai), macOS: "15.4"))
        #expect(p == "Spotify ne répond plus. Choisis « ce qui joue sur le Mac » dans Réglages › Plugins › Musique.")
    }

    @Test("la ligne d'état de Réglages : fonctionne, pas vérifiée, ou la phrase d'échec")
    func etat() {
        #expect(PhraseSourceMusique.etat(source: .spotify, sante: .saine, macOS: "15.4") == "Fonctionne.")
        #expect(PhraseSourceMusique.etat(source: .spotify, sante: .inconnue, macOS: "15.4") == "Pas encore vérifiée.")
        #expect(PhraseSourceMusique.etat(source: .macSysteme, sante: .indisponible(.delai), macOS: "26")
                == PhraseSourceMusique.phrase(source: .macSysteme, sante: .indisponible(.delai), macOS: "26"))
    }
}

// MARK: - Où est l'adaptateur

@Suite("Adaptateur : où le chercher")
struct AdaptateurMediaRemoteTests {
    private let ressources = URL(fileURLWithPath: "/Fictif/Dashboard.app/Contents/Resources", isDirectory: true)

    @Test("les trois fichiers présents : l'adaptateur est trouvé, aux chemins du contrat")
    func trouve() throws {
        let a = try #require(AdaptateurMediaRemote.chercher(ressources: ressources, existe: { _ in true }))
        #expect(a.script.path == "/Fictif/Dashboard.app/Contents/Resources/mediaremote-adapter/mediaremote-adapter.pl")
        #expect(a.framework.path == "/Fictif/Dashboard.app/Contents/Resources/mediaremote-adapter/MediaRemoteAdapter.framework")
        #expect(a.clientTest.path == "/Fictif/Dashboard.app/Contents/Resources/mediaremote-adapter/MediaRemoteAdapterTestClient")
        #expect(LanceurMediaRemote.arguments(a, ["stream"]) == [a.script.path, a.framework.path, a.clientTest.path, "stream"])
        #expect(LanceurMediaRemote.environnement(home: "/Users/exemple/x") == ["PATH": "/usr/bin:/bin", "HOME": "/Users/exemple/x"],
                "rien d'autre que PATH et HOME")
    }

    @Test("un seul fichier manquant, ou pas de dossier de ressources : pas d'adaptateur")
    func manque() throws {
        #expect(AdaptateurMediaRemote.chercher(ressources: nil, existe: { _ in true }) == nil)
        for manquant in ["mediaremote-adapter.pl", "MediaRemoteAdapter.framework", "MediaRemoteAdapterTestClient"] {
            let a = AdaptateurMediaRemote.chercher(ressources: ressources, existe: { $0.lastPathComponent != manquant })
            #expect(a == nil, "sans \(manquant)")
        }
        #expect(AdaptateurMediaRemote.chercher(ressources: ressources, existe: { _ in false }) == nil)
    }

    @Test("le banc de tests n'a pas d'adaptateur : la source livrée s'y dit absente et ne lance rien")
    func livreeSansAdaptateur() async {
        let s = SourceMediaRemote.livree(ressources: URL(fileURLWithPath: "/Fictif/Vide.app/Contents/Resources"))
        #expect(await s.sante() == .indisponible(.adaptateurAbsent))
        #expect(await s.lecture() == nil)
        #expect(await s.fluxActif == false)
    }
}

// MARK: - La source

@Suite("SourceMediaRemote : sonde, flux, panne")
struct SourceMediaRemoteTests {

    private func source(_ reponses: [ReponseAdaptateur] = [sortie(0)], horloge: Horloge = Horloge(), attente: Duration? = nil,
                        resolveur: ResolveurApplications = .aucun, magasin: MagasinPochettes? = nil)
        -> (SourceMediaRemote, FauxLanceur, FauxLanceurFlux, Horloge) {
        let faux = FauxLanceur(reponses, attente: attente)
        let flux = FauxLanceurFlux()
        let s = SourceMediaRemote(lanceur: faux.lanceur(), lanceurFlux: flux.lanceur(), resolveur: resolveur, magasin: magasin,
                                  maintenant: { horloge.maintenant }, journaliser: { _ in })
        return (s, faux, flux, horloge)
    }

    @Test("sans adaptateur : indisponible, honnêtement, et aucun processus")
    func sansAdaptateur() async {
        let s = SourceMediaRemote(lanceur: nil)
        #expect(await s.sante() == .indisponible(.adaptateurAbsent))
        #expect(await s.lecture() == nil)
        #expect(await s.commander(.lecture) == false)
        #expect(s.identifiant == .macSysteme)
    }

    @Test("la sonde `test` (15 s) précède le flux ; UN flux `stream --debounce=200`, avec la pochette ; la lecture vient de lui")
    func sondePuisFlux() async throws {
        let (s, faux, flux, horloge) = source()
        #expect(await s.lecture() == nil, "rien reçu encore")
        #expect(faux.appels.map(\.arguments) == [["test"]] && faux.appels.map(\.delai) == [SourceMediaRemote.delaiSonde])
        #expect(flux.arguments == [["stream", "--debounce=200"]], "pas de --no-artwork : la pochette passe une fois par morceau")
        flux.emettre(ligneQuiJoue)
        await attendre { await s.lecture() != nil }
        horloge.avancer(30)
        let l = try #require(await s.lecture())
        #expect(l.titre == "Midnight City" && l.positionSecondes == 42)
        _ = await s.lecture(); _ = await s.lecture()
        #expect(flux.lancements == 1, "un seul processus, jamais un `get` par lecture")
        #expect(faux.nombre("get") == 0)
        #expect(SourceMediaRemote.delaiSonde == 15)
    }

    @Test("la sonde se rejoue toutes les 10 minutes tant que rien ne joue, JAMAIS pendant qu'une lecture est montrée")
    func sondeToutesLesDixMinutes() async {
        let (s, faux, flux, horloge) = source()
        _ = await s.lecture(); _ = await s.sante()
        #expect(faux.nombre("test") == 1)
        horloge.avancer(599); _ = await s.sante()
        #expect(faux.nombre("test") == 1, "599 s : pas encore")
        horloge.avancer(1); _ = await s.sante()
        #expect(faux.nombre("test") == 2, "600 s : la sonde repart (le flux ne montre rien)")
        flux.emettre(ligneQuiJoue)
        await attendre { await s.lecture() != nil }
        horloge.avancer(3600); _ = await s.sante(); _ = await s.lecture()
        #expect(faux.nombre("test") == 2, "une lecture montrée prouve que l'adaptateur marche : pas d'entrée factice")
        #expect(SourceMediaRemote.intervalleSonde == 600)
    }

    @Test("des appels simultanés ne lancent QU'UNE sonde")
    func uneSeuleSonde() async {
        let (s, faux, _, _) = source([sortie(0)], attente: .milliseconds(150))
        await withTaskGroup(of: SanteSource.self) { groupe in
            for _ in 0..<8 { groupe.addTask { await s.sante() } }
            for await v in groupe { #expect(v == .saine) }
        }
        #expect(faux.nombre("test") == 1)
    }

    @Test("une sonde qui échoue ferme la source SANS lancer de flux")
    func sondeEnEchec() async {
        let cas: [(ReponseAdaptateur, CauseSource)] = [
            (sortie(1), .sonde(code: 1)), (sortie(2, "x"), .sonde(code: 2)), (.delai, .delai), (.echecLancement, .lancement)]
        for (reponse, cause) in cas {
            let (s, _, flux, _) = source([reponse])
            #expect(await s.sante() == .indisponible(cause))
            #expect(await s.lecture() == nil)
            #expect(flux.lancements == 0, "pas de flux sur un adaptateur dont la sonde est tombée : \(cause)")
        }
    }

    @Test("la source qui était tombée se relève à la sonde suivante")
    func serelève() async throws {
        let (s, faux, flux, horloge) = source([sortie(1), sortie(0)])
        #expect(await s.sante() == .indisponible(.sonde(code: 1)))
        horloge.avancer(300)
        #expect(await s.lecture() == nil, "5 min : toujours tombée, on ne relance pas")
        #expect(flux.lancements == 0)
        horloge.avancer(300)
        _ = await s.lecture()
        #expect(faux.nombre("test") == 2 && flux.lancements == 1)
        flux.emettre(ligneQuiJoue)
        await attendre { await s.lecture() != nil }
        #expect(await s.lecture()?.titre == "Midnight City")
    }

    @Test("`payload` vide : rien ne joue, la source reste saine ; un diff suit l'état")
    func rienPuisDiff() async {
        let (s, _, flux, _) = source()
        _ = await s.lecture()
        flux.emettre(ligneVide)
        flux.emettre(ligneQuiJoue)
        flux.emettre(#"{"type":"data","diff":true,"payload":{"playing":false}}"#)
        await attendre { await s.lecture()?.enLecture == false }
        let apresDiff = await s.lecture()
        #expect(apresDiff?.enLecture == false && apresDiff?.titre == "Midnight City", "les lignes s'appliquent DANS L'ORDRE")
        flux.emettre(ligneVide)
        await attendre { await s.lecture() == nil }
        #expect(await s.lecture() == nil)
        #expect(await s.sante() == .saine, "un silence n'est pas une panne")
    }

    @Test("une ligne illisible : la source le dit, le flux est arrêté et n'est relancé qu'après la sonde suivante")
    func ligneIllisible() async {
        let (s, faux, flux, horloge) = source()
        _ = await s.lecture()
        flux.emettre("n'importe quoi")
        await attendre { await s.sante() == .indisponible(.illisible) }
        #expect(await s.sante() == .indisponible(.illisible))
        #expect(flux.flux(0).arrete)
        #expect(await s.lecture() == nil)
        #expect(flux.lancements == 1, "pas de relance avant la sonde")
        horloge.avancer(SourceMediaRemote.intervalleSonde)
        _ = await s.lecture()
        #expect(faux.nombre("test") == 2 && flux.lancements == 2)
    }

    @Test("un flux qui meurt est relancé à la lecture suivante ; trois morts de suite sans ligne = panne jusqu'à la sonde")
    func mortsDuFlux() async {
        let (s, _, flux, horloge) = source()
        _ = await s.lecture()
        flux.emettre(ligneQuiJoue)
        await attendre { await s.lecture() != nil }
        flux.finir(1, "MediaRemote a refusé")
        await attendre { await s.fluxActif == false }
        #expect(await s.mortsConstatees == 1)
        #expect(await s.lecture() == nil, "un flux mort ne laisse pas un morceau d'avant à l'écran")
        #expect(flux.lancements == 2, "relancé à la lecture suivante")
        flux.emettre(ligneQuiJoue)
        await attendre { await s.mortsConstatees == 0 }
        #expect(await s.mortsConstatees == 0, "une ligne lue remet le compte à zéro")
        for n in 1...SourceMediaRemote.mortsAvantPanne {
            flux.finir(9)
            await attendre { await s.fluxActif == false }
            if n < SourceMediaRemote.mortsAvantPanne { _ = await s.lecture() }
        }
        #expect(await s.sante() == .indisponible(.sonde(code: 9)))
        let lances = flux.lancements
        _ = await s.lecture()
        #expect(flux.lancements == lances, "README : pas de relance en boucle après une erreur fatale")
        horloge.avancer(SourceMediaRemote.intervalleSonde)
        _ = await s.lecture()
        #expect(flux.lancements == lances + 1, "la sonde suivante relève la source")
        #expect(SourceMediaRemote.mortsAvantPanne == 3)
    }

    @Test("un flux qui ne se lance pas ferme la source (lancement)")
    func fluxNePartPas() async {
        let (s, _, flux, _) = source()
        flux.echouer(true)
        _ = await s.lecture()
        #expect(await s.sante() == .indisponible(.lancement))
    }

    @Test("au repos, le flux est arrêté et ce qu'il disait oublié ; un événement de l'ANCIEN flux n'écrit plus rien")
    func repos() async {
        let (s, _, flux, _) = source()
        _ = await s.lecture()
        flux.emettre(ligneQuiJoue)
        await attendre { await s.lecture() != nil }
        await s.mettreAuRepos()
        let actif = await s.fluxActif
        #expect(flux.flux(0).arrete && !actif)
        flux.emettre(ligneQuiJoue, flux: 0)
        flux.finir(1, flux: 0)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await s.mortsConstatees == 0, "la fin d'un flux qu'on a coupé n'est pas une mort")
        #expect(await s.lecture() == nil, "rien de l'ancien flux")
        #expect(flux.lancements == 2, "la lecture suivante relance")
    }

    @Test("à la fermeture de l'app, le flux s'arrête sans attendre l'acteur")
    func fermeture() async {
        let (s, _, flux, _) = source()
        _ = await s.lecture()
        s.arreterSansAttendre()
        #expect(flux.flux(0).arrete)
    }

    @Test("les commandes : les identifiants annoncés ; un geste désactivé ne part pas ; un échec ne se dit jamais réussi")
    func commandes() async {
        let (s, faux, flux, _) = source()
        for c in CommandeMusique.allCases { #expect(await s.commander(c)) }
        #expect(faux.appels.map(\.arguments) == [["send", "0"], ["send", "1"], ["send", "4"], ["send", "5"]],
                "rien d'annoncé : les quatre MRCommand")
        #expect(faux.appels.allSatisfy { $0.delai == SourceMediaRemote.delaiCommande })
        #expect(faux.nombre("test") == 0, "un geste de la personne n'attend pas une sonde")
        _ = await s.lecture()
        flux.emettre(ligneQuiJoue)
        await attendre { await s.lecture() != nil }
        #expect(await s.gestes() == [.lecture, .pause, .suivant])
        #expect(await s.commander(.precedent) == false, "annoncé désactivé : rien ne part")
        #expect(faux.nombre("send") == 4)
        let echecs: [ReponseAdaptateur] = [sortie(1), .delai, .echecLancement]
        for echec in echecs {
            let (t, _, _, _) = source([echec])
            #expect(await t.commander(.pause) == false)
        }
    }

    @Test("une commande n'est jamais retenue par une panne de lecture : le geste de la personne passe")
    func commandeEnPanne() async {
        let (s, faux, _, _) = source([sortie(1), sortie(0)])
        #expect(await s.sante() == .indisponible(.sonde(code: 1)))
        #expect(await s.commander(.suivant))
        #expect(faux.nombre("send") == 1)
    }

    @Test("l'application est résolue au changement, la pochette posée au changement")
    func applicationEtPochette() async throws {
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent("pochettes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dossier) }
        let resolveur = ResolveurApplications(parPid: { _ in nil }, nomDuPaquet: { $0 == "com.apple.Music" ? "Musique" : nil })
        let (s, _, flux, _) = source(resolveur: resolveur, magasin: MagasinPochettes(dossier: dossier))
        _ = await s.lecture()
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 9, 9])
        flux.emettre(ligneQuiJoue)
        flux.emettre(#"{"type":"data","diff":true,"payload":{"artworkData":"\#(jpeg.base64EncodedString())","artworkMimeType":"image/jpeg"}}"#)
        await attendre { await s.lecture()?.urlPochette != nil }
        let l = try #require(await s.lecture())
        #expect(l.nomApplication == "Musique" && l.application == "com.apple.Music")
        let url = try #require(l.urlPochette.flatMap(URL.init(string:)))
        #expect(url.isFileURL && (try? Data(contentsOf: url)) == jpeg)
        flux.emettre(#"{"type":"data","diff":true,"payload":{"artworkData":null}}"#)
        await attendre { await s.lecture()?.urlPochette == nil }
        #expect(await s.lecture()?.urlPochette == nil, "pochette retirée : plus d'adresse")
    }
}

// MARK: - Les pochettes

@Suite("Pochettes du Mac : des fichiers nommés par leur contenu, huit au plus")
struct MagasinPochettesTests {
    private func dossier() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("pochettes-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("la même pochette donne la même adresse ; une autre, une autre ; l'extension suit le type")
    func adresses() throws {
        let d = dossier(); defer { try? FileManager.default.removeItem(at: d) }
        let m = MagasinPochettes(dossier: d)
        let a = try #require(m.poser(Data([1, 2, 3]), type: "image/jpeg"))
        #expect(m.poser(Data([1, 2, 3]), type: "image/jpeg") == a)
        let b = try #require(m.poser(Data([4, 5]), type: "image/png"))
        #expect(a != b && a.hasPrefix("file://") && a.hasSuffix(".jpg") && b.hasSuffix(".png"))
        #expect(m.poser(Data(), type: nil) == nil, "rien à poser")
        #expect(MagasinPochettes.extension_(nil) == "jpg" && MagasinPochettes.extension_("IMAGE/WEBP") == "webp")
    }

    @Test("au-delà de huit, les plus anciennes partent ; la dernière posée reste toujours")
    func elagage() throws {
        let d = dossier(); defer { try? FileManager.default.removeItem(at: d) }
        let m = MagasinPochettes(dossier: d)
        var derniere = ""
        for i in 0..<12 {
            derniere = try #require(m.poser(Data([UInt8(i), 7, 7]), type: "image/jpeg"))
            // Des dates distinctes : l'élagage range par date de modification.
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 + Double(i))],
                                                  ofItemAtPath: try #require(URL(string: derniere)).path)
        }
        let restants = try FileManager.default.contentsOfDirectory(atPath: d.path)
        #expect(restants.count == MagasinPochettes.garder)
        #expect(restants.contains(try #require(URL(string: derniere)).lastPathComponent))
        #expect(MagasinPochettes.garder == 8)
    }

    @Test("le dossier par défaut est dans les caches, jamais Application Support")
    func parDefaut() throws {
        let m = try #require(MagasinPochettes.parDefaut(caches: URL(fileURLWithPath: "/Users/exemple/x/Library/Caches")))
        #expect(m.dossier.path == "/Users/exemple/x/Library/Caches/\(IdentiteProduit.courante.identifiantPaquet)/pochettes-mac")
    }
}
