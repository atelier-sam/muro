// SourceMusiqueAppTests.swift
//
// Le côté application des sources de musique (V1 §1.5) : la source Spotify extraite SANS changement de comportement,
// le modèle du mur qui lit la source choisie, la phrase d'une source qui ne répond pas, le routage des commandes,
// le réglage. Rien ne lance osascript, perl ni ne joint le réseau : les sources, les paroles et les gestes Spotify sont
// des FAUX (jamais de lecture lancée, jamais de Spotify réveillé par un essai).

import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

// MARK: - Les faux

/// Une source de musique de test : rend ce qu'on lui pose, note les commandes reçues. Verrouillée (sync) : un
/// verrou ne se prend pas depuis un contexte asynchrone.
private final class FausseSource: SourceMusique, @unchecked Sendable {
    let identifiant: IdentifiantSource
    private let verrou = NSLock()
    private var _lecture: LectureEnCours?
    private var _sante: SanteSource
    private var _commandes: [CommandeMusique] = []
    private var _lectures = 0
    /// Exécuté PENDANT `lecture()`, avant sa réponse : sert à changer le réglage « pendant l'attente ».
    var avant: (@MainActor @Sendable () -> Void)?
    /// Ce que la source déclare (V2 §2.4d) : une source plugin n'a que les gestes de son manifeste.
    let gestesDeclares: Set<CommandeMusique>
    let nomDeclare: String?

    init(_ identifiant: IdentifiantSource, lecture: LectureEnCours? = nil, sante: SanteSource = .saine,
         gestes: Set<CommandeMusique> = Set(CommandeMusique.allCases), nom: String? = nil) {
        self.identifiant = identifiant; _lecture = lecture; _sante = sante; gestesDeclares = gestes; nomDeclare = nom
    }

    func poser(lecture: LectureEnCours?, sante: SanteSource) {
        verrou.lock(); _lecture = lecture; _sante = sante; verrou.unlock()
    }
    private func lectureCourante() -> LectureEnCours? {
        verrou.lock(); defer { verrou.unlock() }; _lectures += 1; return _lecture
    }
    private func noter(_ c: CommandeMusique) { verrou.lock(); _commandes.append(c); verrou.unlock() }
    private func santeCourante() -> SanteSource { verrou.lock(); defer { verrou.unlock() }; return _sante }
    var commandes: [CommandeMusique] { verrou.lock(); defer { verrou.unlock() }; return _commandes }
    var lectures: Int { verrou.lock(); defer { verrou.unlock() }; return _lectures }
    private var _repos = 0
    var repos: Int { verrou.lock(); defer { verrou.unlock() }; return _repos }
    private func noterRepos() { verrou.lock(); _repos += 1; verrou.unlock() }
    func mettreAuRepos() async { noterRepos() }

    func lecture() async -> LectureEnCours? {
        await avant?()
        return lectureCourante()
    }
    func commander(_ commande: CommandeMusique) async -> Bool { noter(commande); return true }
    func sante() async -> SanteSource { santeCourante() }
    func gestes() async -> Set<CommandeMusique> { gestesDeclares }
    func nom() async -> String? { nomDeclare }
}

/// Ce que le modèle a demandé à la recherche de paroles et aux gestes Spotify.
private final class Appels: @unchecked Sendable {
    private let verrou = NSLock()
    private var _paroles: [String] = []
    private var _actions: [String] = []
    private func ajouterParoles(_ id: String) { verrou.lock(); _paroles.append(id); verrou.unlock() }
    private func ajouterAction(_ a: String) { verrou.lock(); _actions.append(a); verrou.unlock() }
    var paroles: [String] { verrou.lock(); defer { verrou.unlock() }; return _paroles }
    var actions: [String] { verrou.lock(); defer { verrou.unlock() }; return _actions }

    var chercherParoles: @Sendable (String, String, String, String, Double) async -> Lyrics? {
        { [self] id, _, _, _, _ in ajouterParoles(id); return nil }
    }
    var commandeSpotify: @Sendable (SpotifyAction) async -> Bool {
        { [self] a in ajouterAction("\(a)"); return true }
    }
}

private let morceauFictif = LectureEnCours(
    titre: "Midnight City", artiste: "M83", album: "Hurry Up, We're Dreaming", enLecture: true,
    positionSecondes: 61.5, dureeSecondes: 200, cle: "com.apple.Music|M83|Midnight City|Hurry Up, We're Dreaming",
    application: "com.apple.Music")

/// Attend (au plus 2 s) qu'une condition devienne vraie : les gestes de `control` partent dans une tâche.
@MainActor private func attendre(_ condition: () -> Bool) async {
    for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
}

@MainActor
private func modele(spotify: FausseSource = FausseSource(.spotify), mac: FausseSource = FausseSource(.macSysteme),
                    appels: Appels = Appels()) -> AppModel {
    let m = AppModel()
    m.sources = [.spotify: spotify, .macSysteme: mac]
    m.etatMusique = EtatMusique()
    m.chercherParoles = appels.chercherParoles
    m.commandeSpotify = appels.commandeSpotify
    m.lireAVenir = { nil }   // un changement de morceau relit « À suivre » : jamais l'API Web de Spotify ni le gestionnaire de secrets en essai
    return m
}

// MARK: - La source Spotify extraite

@Suite("SourceSpotifyLocale : l'ancien lecteur, sans changement de comportement")
struct SourceSpotifyLocaleTests {

    private static let joue = "playing§Titre§Artiste§Album§61,5§200§https://exemple/pochette.jpg§70§spotify:track:ABC123§true§false"

    private final class Scripts: @unchecked Sendable {
        private let verrou = NSLock()
        private var _liste: [(String, TimeInterval)] = []
        func noter(_ s: String, _ d: TimeInterval) { verrou.lock(); _liste.append((s, d)); verrou.unlock() }
        var liste: [(String, TimeInterval)] { verrou.lock(); defer { verrou.unlock() }; return _liste }
    }

    private func source(ouvert: Bool, scripts: Scripts, reponse: ReponseAppleScript = .texte(joue), repit: RepitSpotify = RepitSpotify())
        -> SourceSpotifyLocale {
        SourceSpotifyLocale(lance: { ouvert }, repit: repit, executer: { script, delai in
            scripts.noter(script, delai); return reponse
        })
    }

    @Test("Spotify fermé : aucune lecture, aucun processus")
    func ferme() async {
        let scripts = Scripts()
        #expect(await source(ouvert: false, scripts: scripts).lecture() == nil)
        #expect(scripts.liste.isEmpty)
    }

    @Test("Spotify ouvert : l'état se lit comme avant, champ pour champ")
    func lit() async throws {
        let scripts = Scripts()
        let l = try #require(await source(ouvert: true, scripts: scripts).lecture())
        #expect(l.titre == "Titre" && l.artiste == "Artiste" && l.album == "Album")
        #expect(l.enLecture && l.aleatoire && !l.repetition)
        #expect(l.positionSecondes == 61.5 && l.dureeSecondes == 200)
        #expect(l.urlPochette == "https://exemple/pochette.jpg")
        #expect(l.volume == 70)
        #expect(l.identifiantSpotify == "ABC123" && l.cle == "ABC123", "l'id nu, comme `PlayerState.trackID`")
        #expect(l.application == "com.spotify.client")
        #expect(scripts.liste.count == 1 && scripts.liste[0].1 == LocalSpotify.delaiLecture, "une lecture bornée, comme avant")
        // Les chaînes d'affichage de l'ancien chemin (`mmss`) : 61,5 s → 1:01 ; 200 s → 3:20 ; 30,75 % de progression.
        #expect(l.positionTexte == "1:01" && l.dureeTexte == "3:20" && l.progression == 61.5 / 200)
    }

    @Test("les quatre commandes communes jouent les mêmes scripts qu'avant, avec le délai des commandes")
    func commandes() async {
        let scripts = Scripts()
        let s = source(ouvert: true, scripts: scripts, reponse: .texte(""))
        for c in CommandeMusique.allCases { #expect(await s.commander(c)) }
        #expect(scripts.liste.map(\.0) == [
            "tell application \"Spotify\" to play", "tell application \"Spotify\" to pause",
            "tell application \"Spotify\" to next track", "tell application \"Spotify\" to previous track"])
        #expect(scripts.liste.allSatisfy { $0.1 == LocalSpotify.delaiCommande })
    }

    @Test("une commande qui n'a pas de réponse ne se dit pas réussie")
    func commandeSansReponse() async {
        let s = source(ouvert: true, scripts: Scripts(), reponse: .delai)
        #expect(await s.commander(.lecture) == false)
    }

    @Test("Spotify muet (une lecture a dépassé son délai) : source indisponible ; fermé ou répondant : saine")
    func sante() async {
        let repit = RepitSpotify()
        let s = source(ouvert: true, scripts: Scripts(), repit: repit)
        #expect(await s.sante() == .saine)
        await repit.noter(.delai, a: Date())
        #expect(await s.sante() == .indisponible(.delai), "pendant le répit")
        let ferme = source(ouvert: false, scripts: Scripts())
        #expect(await ferme.sante() == .saine, "un Spotify fermé n'est pas une panne")
    }

    @Test("les actions communes de Spotify : exactement quatre ; le reste n'appartient qu'à Spotify")
    func commandeCommune() {
        #expect(SpotifyAction.play.commandeCommune == .lecture)
        #expect(SpotifyAction.pause.commandeCommune == .pause)
        #expect(SpotifyAction.next.commandeCommune == .suivant)
        #expect(SpotifyAction.previous.commandeCommune == .precedent)
        let propres: [SpotifyAction] = [.volumeUp, .volumeDown, .setVolume(30), .seek(10), .toggleShuffle, .toggleRepeat]
        for a in propres { #expect(a.commandeCommune == nil, "\(a)") }
    }
}

// MARK: - Le modèle du mur

@Suite("AppModel : la source choisie, la phrase d'une source muette, les commandes")
@MainActor
struct ModeleSourceMusiqueTests {

    @Test("R5 (re-revue Codex #72) : lecteur fermé (mur pas composé, ou musique au bac), la source n'est jamais lue ; ce qui jouait est dit arrêté")
    func lecteurFermeRienNEstLu() async {
        let spotify = FausseSource(.spotify, lecture: morceauFictif)
        let m = modele(spotify: spotify, appels: Appels())
        m.lecteurPermis = { false }
        await m.refreshNowPlaying()
        #expect(spotify.lectures == 0, "aucun Apple Event vers Spotify avant un choix")
        #expect(!m.display.now.isPlaying)
        // Ouvert : lu ; puis refermé (la carte remise au bac) : plus lu, et l'Ambient perd sa musique.
        m.lecteurPermis = { true }
        await m.refreshNowPlaying()
        #expect(spotify.lectures == 1 && m.display.now.isPlaying)
        m.lecteurPermis = { false }
        await m.refreshNowPlaying()
        #expect(spotify.lectures == 1)
        #expect(!m.display.now.isPlaying, "plus de musique qui joue : aucune bascule vers l'Ambient")
    }

    @Test("Spotify par défaut ; une lecture remplit le mur comme avant")
    func parDefautSpotify() async {
        let spotify = FausseSource(.spotify, lecture: LectureEnCours(
            titre: "Titre", artiste: "Artiste", album: "Album", enLecture: true, positionSecondes: 61.5, dureeSecondes: 200,
            urlPochette: nil, cle: "ABC123", identifiantSpotify: "ABC123", volume: 70, aleatoire: true, repetition: false))
        let appels = Appels()
        let m = modele(spotify: spotify, appels: appels)
        #expect(m.sourceMusique == .spotify)
        await m.refreshNowPlaying()
        let n = m.display.now
        #expect(n.title == "Titre" && n.artist == "Artiste" && n.album == "Album" && n.isPlaying)
        #expect(n.progress == 61.5 / 200 && n.elapsed == "1:01" && n.duration == "3:20")
        #expect(n.volume == 70 && n.durationSeconds == 200 && n.shuffling && !n.repeating && n.artURL == nil)
        #expect(!n.sourceEnPanne)
        #expect(m.etatMusique.sante(de: .spotify) == .saine)
        await attendre { !appels.paroles.isEmpty }
        #expect(appels.paroles == ["ABC123"], "les paroles se cherchent par l'id Spotify, comme avant")
    }

    @Test("une source plugin : les paroles se cherchent SANS id Spotify (l'URL AMLL n'en reçoit jamais un étranger)")
    func parolesSansIdSpotify() async {
        let radio = FausseSource(.plugin("radio#salon"), lecture: morceauFictif)
        let appels = Appels()
        let m = modele(appels: appels)
        m.sources[.plugin("radio#salon")] = radio
        m.choisirSource(.plugin("radio#salon"))
        await m.refreshNowPlaying()
        await attendre { !appels.paroles.isEmpty }
        #expect(appels.paroles == [""], "id vide : `LyricsClient` saute AMLL et cherche par artiste et titre")
        // Le même morceau relu : pas une seconde recherche.
        await m.refreshNowPlaying()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(appels.paroles.count == 1)
        // Un autre morceau : la clé change, la recherche repart.
        var suivant = morceauFictif; suivant.titre = "Wait"; suivant.cle = "com.apple.Music|M83|Wait|Hurry Up"
        radio.poser(lecture: suivant, sante: .saine)
        await m.refreshNowPlaying()
        await attendre { appels.paroles.count == 2 }
        #expect(appels.paroles.count == 2)
    }

    @Test("le repli du Mac cherche les paroles d'Apple Music, par artiste et titre (aucun id Spotify)")
    func macAppleMusiqueAvecParoles() async {
        let mac = FausseSource(.macSysteme, lecture: morceauFictif)   // application : com.apple.Music
        let appels = Appels()
        let m = modele(mac: mac, appels: appels)
        m.choisirSource(.macSysteme)
        await m.refreshNowPlaying()
        await attendre { appels.paroles.count == 1 }
        #expect(appels.paroles == [""], "LRCLIB seulement : l'URL d'AMLL se bâtit sur un id Spotify")
    }

    @Test("le repli du Mac ne cherche JAMAIS de paroles pour un navigateur ou une application inconnue (M3)")
    func macSansParoles() async {
        var video = morceauFictif; video.application = "com.apple.Safari"; video.cle = "com.apple.Safari|M83|Midnight City|"
        let mac = FausseSource(.macSysteme, lecture: video)
        let appels = Appels()
        let m = modele(mac: mac, appels: appels)
        m.choisirSource(.macSysteme)
        m.lyrics = Lyrics(lines: [], wordLevel: false, trackID: "x")   // un morceau d'avant avait des paroles : rien n'attend celles du Mac
        await m.refreshNowPlaying()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(appels.paroles.isEmpty && m.lyrics == nil && !m.parolesEnAttente)
    }

    // MARK: Automatique (M3, « ce qui joue gagne »)

    @Test("Automatique : Spotify en pause, une vidéo joue sur le Mac → le mur la montre, nommée, avec les gestes du Mac")
    func automatiqueLeMacJoue() async {
        var pause = morceauFictif; pause.enLecture = false; pause.application = "com.spotify.client"; pause.titre = "En pause"
        var video = morceauFictif; video.titre = "Une vidéo"; video.application = "com.apple.Safari"; video.nomApplication = "Safari"
        let spotify = FausseSource(.spotify, lecture: pause)
        let mac = FausseSource(.macSysteme, lecture: video, gestes: [.lecture, .pause])
        let appels = Appels()
        let m = modele(spotify: spotify, mac: mac, appels: appels)
        #expect(m.reglageMusique == .automatique)
        await m.refreshNowPlaying()
        let n = m.display.now
        #expect(m.sourceMusique == .macSysteme && n.title == "Une vidéo" && n.isPlaying)
        #expect(LibelleLecture.etiquette(.enLecture, now: n) == "EN LECTURE · SAFARI", "jamais un point suivi de rien")
        #expect(!n.gestesComplets && n.gestesPermis == [.lecture, .pause], "ni aléatoire, ni répétition, ni volume")
        #expect(n.peut(.pause) && !n.peut(.suivant))
        #expect(spotify.lectures == 1 && mac.lectures == 1, "les deux sources lues")
        // La commande part au Mac : c'est lui qui joue.
        m.control(.pause)
        await attendre { mac.commandes == [.pause] }
        #expect(mac.commandes == [.pause] && appels.actions.isEmpty, "rien vers Spotify")
        // Spotify reprend : il gagne, avec tous ses gestes.
        var joue = pause; joue.enLecture = true; joue.titre = "Spotify joue"
        spotify.poser(lecture: joue, sante: .saine)
        await m.refreshNowPlaying()
        #expect(m.sourceMusique == .spotify && m.display.now.title == "Spotify joue" && m.display.now.gestesComplets)
        #expect(LibelleLecture.etiquette(.enLecture, now: m.display.now) == "EN LECTURE · SPOTIFY")
        try? await Task.sleep(for: .milliseconds(400))
    }

    @Test("Automatique : le Mac annonce SPOTIFY → la source Spotify ; Spotify muet → la lecture du Mac, « Spotify ne répond pas »")
    func automatiqueLeMacAnnonceSpotify() async {
        var vuParLeMac = morceauFictif; vuParLeMac.application = "com.spotify.client"; vuParLeMac.titre = "Vu par le Mac"
        var parSpotify = morceauFictif; parSpotify.enLecture = false; parSpotify.titre = "Vu par Spotify"
        let spotify = FausseSource(.spotify, lecture: parSpotify)
        let mac = FausseSource(.macSysteme, lecture: vuParLeMac)
        let m = modele(spotify: spotify, mac: mac)
        await m.refreshNowPlaying()
        #expect(m.sourceMusique == .spotify && m.display.now.title == "Vu par Spotify",
                "jamais une lecture « du Mac » aux commandes réduites pour Spotify")
        spotify.poser(lecture: nil, sante: .indisponible(.delai))
        await m.refreshNowPlaying()
        let n = m.display.now
        #expect(m.sourceMusique == .macSysteme && n.title == "Vu par le Mac" && n.isPlaying && !n.sourceEnPanne)
        #expect(LibelleLecture.etiquette(.enLecture, now: n) == "EN LECTURE · SPOTIFY NE RÉPOND PAS")
        #expect(m.etatMusique.sante(de: .spotify) == .indisponible(.delai), "Réglages › Musique le dit aussi")
    }

    @Test("Automatique : rien ne joue → Spotify comme avant ; une vidéo du Mac mise en pause reste, pour que « lecture » la reprenne")
    func automatiqueRienNeJoue() async {
        var video = morceauFictif; video.application = "com.apple.Safari"; video.nomApplication = "Safari"
        let mac = FausseSource(.macSysteme, lecture: nil)
        let m = modele(mac: mac)
        await m.refreshNowPlaying()
        #expect(m.sourceMusique == .spotify && m.display.now.title == "Rien en lecture", "le comportement d'avant M3")
        mac.poser(lecture: video, sante: .saine)
        await m.refreshNowPlaying()
        #expect(m.sourceMusique == .macSysteme)
        video.enLecture = false
        mac.poser(lecture: video, sante: .saine)
        await m.refreshNowPlaying()
        #expect(m.sourceMusique == .macSysteme && !m.display.now.isPlaying && m.display.now.title == "Midnight City")
        mac.poser(lecture: nil, sante: .saine)
        await m.refreshNowPlaying()
        #expect(m.sourceMusique == .spotify, "la vidéo fermée : retour à Spotify")
    }

    @Test("Spotify seulement : le Mac n'est plus lu, son flux est mis au repos ; Automatique le relit")
    func forcerSpotifyMetLeMacAuRepos() async {
        let mac = FausseSource(.macSysteme, lecture: morceauFictif)
        let m = modele(mac: mac)
        await m.refreshNowPlaying()
        #expect(mac.lectures == 1)
        m.choisirReglage(.spotify)
        await attendre { mac.repos == 1 }
        #expect(mac.repos == 1)
        await m.refreshNowPlaying()
        #expect(mac.lectures == 1 && m.sourceMusique == .spotify, "forcé : une seule source lue")
        m.choisirReglage(.spotify)
        #expect(mac.repos == 1, "le même réglage ne refait rien")
        m.choisirReglage(.automatique)
        await m.refreshNowPlaying()
        #expect(mac.lectures == 2 && m.sourceMusique == .macSysteme)
        m.choisirReglage(.macSysteme)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(mac.repos == 1, "« Le Mac seulement » lit toujours le Mac")
    }

    @Test("la playlist et la file de Spotify s'effacent quand la source n'est pas Spotify")
    func playlistPropreASpotify() async {
        let mac = FausseSource(.macSysteme, lecture: morceauFictif)
        let m = modele(mac: mac)
        m.display.now.playlist = "Nuit"; m.display.now.upNext = ["Wait"]
        m.choisirSource(.macSysteme)
        await m.refreshNowPlaying()
        #expect(m.display.now.isPlaying)
        // `refresh()` complet joint le réseau : on vérifie le contrat de `choisirSource`, qui repart de rien.
        #expect(m.display.now.playlist == nil && m.display.now.upNext.isEmpty)
    }

    @Test("« ce qui joue sur le Mac » : le mur montre le morceau, sans volume (la source ne le dit pas)")
    func macJoue() async {
        let mac = FausseSource(.macSysteme, lecture: morceauFictif)
        let m = modele(mac: mac)
        m.choisirSource(.macSysteme)
        m.display.now.volume = 42
        await m.refreshNowPlaying()
        let n = m.display.now
        #expect(n.title == "Midnight City" && n.artist == "M83" && n.isPlaying)
        #expect(n.elapsed == "1:01" && n.duration == "3:20")
        #expect(n.volume == 42, "une source qui ne dit pas le volume laisse le curseur où il est")
        #expect(m.etatMusique.sante(de: .macSysteme) == .saine)
    }

    @Test("une source qui ne répond pas DIT pourquoi et propose l'autre : jamais un bloc muet")
    func sourceMuette() async {
        let mac = FausseSource(.macSysteme, lecture: nil, sante: .indisponible(.sonde(code: 1)))
        let m = modele(mac: mac)
        m.choisirSource(.macSysteme)
        await m.refreshNowPlaying()
        let n = m.display.now
        #expect(n.sourceEnPanne && !n.isPlaying)
        #expect(n.title == "Source indisponible")
        #expect(n.artist == "La source « ce qui joue sur le Mac » ne répond plus sous macOS \(PhraseSourceMusique.versionDeCeMac()). "
                + "Choisis « Spotify » dans Réglages › Plugins › Musique.")
        #expect(n.album.isEmpty)
        #expect(m.etatMusique.sante(de: .macSysteme) == .indisponible(.sonde(code: 1)))
    }

    @Test("la source qui se relève efface la phrase ; sans musique, le mur dit « Rien en lecture », jamais la phrase périmée")
    func sourceQuiSeRelève() async {
        let mac = FausseSource(.macSysteme, lecture: nil, sante: .indisponible(.delai))
        let m = modele(mac: mac)
        m.choisirSource(.macSysteme)
        await m.refreshNowPlaying()
        #expect(m.display.now.sourceEnPanne)
        // Revenue, mais rien ne joue.
        mac.poser(lecture: nil, sante: .saine)
        await m.refreshNowPlaying()
        #expect(!m.display.now.sourceEnPanne)
        #expect(m.display.now.title == "Rien en lecture" && m.display.now.artist.isEmpty)
        // Revenue, et ça joue.
        mac.poser(lecture: morceauFictif, sante: .saine)
        await m.refreshNowPlaying()
        #expect(m.display.now.title == "Midnight City" && !m.display.now.sourceEnPanne)
    }

    @Test("rien ne joue sur une source saine : « Rien en lecture », sans phrase d'échec (le comportement d'avant)")
    func silence() async {
        let m = modele()
        await m.refreshNowPlaying()
        #expect(m.display.now.title == "Rien en lecture" && !m.display.now.sourceEnPanne && !m.display.now.isPlaying)
    }

    @Test("changer de source repart d'un mur sans musique, oublie la santé de l'ancienne ; la même source ne change rien")
    func changerDeSource() async {
        let mac = FausseSource(.macSysteme, lecture: morceauFictif)
        let m = modele(mac: mac)
        m.display.now.title = "Titre de Spotify"; m.display.now.artURL = "https://exemple/p.jpg"
        m.display.now.playlist = "Nuit"; m.display.now.upNext = ["Wait"]; m.display.now.isPlaying = true
        m.etatMusique.noter(.saine, de: .spotify)
        m.choisirSource(.spotify)
        #expect(m.display.now.title == "Titre de Spotify", "la même source : rien ne bouge")
        m.choisirSource(.macSysteme)
        let n = m.display.now
        #expect(n.title.isEmpty && n.artURL == nil && n.playlist == nil && n.upNext.isEmpty && !n.isPlaying)
        #expect(m.etatMusique.sante(de: .spotify) == .inconnue, "l'ancienne source n'a plus de santé connue")
        #expect(m.sourceMusique == .macSysteme)
    }

    @Test("l'écran sait quels gestes dessiner : tous sur Spotify, les quatre communs ailleurs, dès le changement, en panne comme en lecture")
    func gestesDessines() async {
        let mac = FausseSource(.macSysteme, lecture: morceauFictif)
        let m = modele(mac: mac)
        #expect(m.display.now.gestesComplets, "Spotify par défaut : l'écran d'avant les sources")
        m.choisirSource(.macSysteme)
        #expect(!m.display.now.gestesComplets, "dès le changement, avant la première lecture")
        await m.refreshNowPlaying()
        #expect(!m.display.now.gestesComplets && m.display.now.isPlaying, "en lecture")
        mac.poser(lecture: nil, sante: .indisponible(.sonde(code: 1)))
        await m.refreshNowPlaying()
        #expect(m.display.now.sourceEnPanne && !m.display.now.gestesComplets, "source muette : toujours pas de curseur à offrir")
        m.choisirSource(.spotify)
        #expect(m.display.now.gestesComplets, "retour sur Spotify : tous les gestes")
        await m.refreshNowPlaying()
        #expect(m.display.now.gestesComplets, "et la lecture de Spotify ne les retire pas")
        // Un état remplacé de l'extérieur (remis à neuf, rechargé) ne garde pas des gestes que la source ne sait pas
        // faire : la lecture suivante remet l'écran d'accord avec la source choisie. `choisirSource` le pose déjà à
        // chaque changement ; sans cette assertion, la pose à chaque LECTURE serait une ligne que rien ne garde.
        m.choisirSource(.macSysteme)
        m.display.now.gestesComplets = true
        await m.refreshNowPlaying()
        #expect(!m.display.now.gestesComplets, "une lecture remet l'écran d'accord avec la source, même sur un état remplacé")
    }

    @Test("une lecture de l'ancienne source ne s'écrit pas sur la nouvelle (le réglage a changé pendant l'attente)")
    func lectureDeLAncienneSource() async {
        let spotify = FausseSource(.spotify, lecture: LectureEnCours(
            titre: "Vieux", artiste: "", album: "", enLecture: true, positionSecondes: 1, dureeSecondes: 10, cle: "VIEUX"))
        let m = modele(spotify: spotify)
        spotify.avant = { m.choisirSource(.macSysteme) }
        await m.refreshNowPlaying()
        #expect(m.sourceMusique == .macSysteme)
        #expect(m.display.now.title.isEmpty, "le titre de Spotify ne tombe pas sur un mur passé à l'autre source")
        #expect(m.etatMusique.sante(de: .spotify) == .inconnue)
    }

    @Test("Spotify : tous les gestes, optimistes puis envoyés ; une autre source : les quatre communs seulement")
    func commandes() async {
        let spotify = FausseSource(.spotify), mac = FausseSource(.macSysteme, lecture: morceauFictif)
        let appels = Appels()
        let m = modele(spotify: spotify, mac: mac, appels: appels)
        m.control(.setVolume(40))
        #expect(m.display.now.volume == 40, "optimiste, comme avant")
        await attendre { appels.actions.count == 1 }
        #expect(appels.actions == ["setVolume(40)"])
        #expect(mac.commandes.isEmpty && spotify.commandes.isEmpty, "Spotify garde son chemin complet")

        m.choisirSource(.macSysteme)
        m.display.now.volume = 80
        m.control(.setVolume(5)); m.control(.seek(10)); m.control(.toggleShuffle); m.control(.volumeUp)
        #expect(m.display.now.volume == 80 && !m.display.now.shuffling, "pas de geste optimiste que la source ne sait pas faire")
        m.control(.next)
        await attendre { mac.commandes == [.suivant] }
        #expect(mac.commandes == [.suivant])
        #expect(appels.actions == ["setVolume(40)"], "aucun geste propre à Spotify n'est parti pour une autre source")
        // Le temps que les tâches de fin (relecture à 300 ms) se terminent avant que les faux ne disparaissent.
        try? await Task.sleep(for: .milliseconds(400))
    }

    // MARK: Un plugin comme source (V2 §2.4d)

    @Test("un plugin source : fabriqué au premier choix, ses gestes déclarés seuls sont permis et seuls partent")
    func pluginSource() async {
        let plugin = FausseSource(.plugin("radio#salon"), lecture: morceauFictif, gestes: [.pause, .suivant], nom: "Radio · Salon")
        var fabriquees: [String] = []
        let appels = Appels()
        let m = modele(appels: appels)
        m.fabriqueSourcePlugin = { cle in fabriquees.append(cle); return plugin }
        m.choisirSource(.plugin("radio#salon"))
        #expect(m.display.now.gestesPermis.isEmpty, "aucun bouton avant la première lecture : on ne sait pas encore")
        #expect(!m.display.now.gestesComplets)
        await m.refreshNowPlaying()
        await m.refreshNowPlaying()
        #expect(fabriquees == ["radio#salon"], "une seule source par exemplaire, gardée")
        let n = m.display.now
        #expect(n.title == "Midnight City" && n.isPlaying && !n.sourceEnPanne)
        #expect(n.gestesPermis == [.pause, .suivant])
        #expect(n.peut(.pause) && n.peut(.suivant) && !n.peut(.precedent) && !n.peut(.lecture))
        #expect(n.peutBasculer, "en lecture, le bouton est « pause », déclaré")
        m.control(.previous); m.control(.play); m.control(.setVolume(10))
        m.control(.pause)
        await attendre { plugin.commandes == [.pause] }
        #expect(plugin.commandes == [.pause], "seul le geste déclaré est parti")
        #expect(appels.actions.isEmpty, "rien vers Spotify")
        #expect(!m.display.now.isPlaying)
        #expect(!m.display.now.peutBasculer, "en pause, le bouton serait « lecture », non déclaré : il n'est pas dessiné")
        try? await Task.sleep(for: .milliseconds(400))
    }

    // MARK: La musique lue et commandée par les plugins (V2 §2.4e)

    @Test("le geste d'une carte passe par la garde des boutons du mur ; ce que joue le mur part vers les plugins lecteurs")
    func gesteDUneCarteEtPublication() async {
        let plugin = FausseSource(.plugin("radio#salon"), lecture: morceauFictif, gestes: [.pause, .suivant], nom: "Radio · Salon")
        let appels = Appels()
        let m = modele(appels: appels)
        var publiees: [(lecture: LectureTransmise?, identite: String?)] = []
        m.publierMusique = { l, id in publiees.append((l, id)) }
        m.fabriqueSourcePlugin = { _ in plugin }
        m.choisirSource(.plugin("radio#salon"))
        #expect(!m.commanderDepuisPlugin(.suivant), "avant la première lecture, on ne sait pas ce que la source prend : rien ne part")

        let avant = Date()
        await m.refreshNowPlaying()
        let apres = Date()
        #expect(publiees.count == 1)
        let l = publiees.first?.lecture
        #expect(l?.titre == "Midnight City" && l?.artiste == "M83" && l?.enLecture == true && l?.positionSecondes == 61.5)
        #expect(l.map { $0.releveeA >= avant && $0.releveeA <= apres } == true, "relevée pendant l'appel")
        #expect(publiees.first?.identite == morceauFictif.cle)

        #expect(!m.commanderDepuisPlugin(.precedent), "un geste que la source choisie ne déclare pas ne part pas d'une carte non plus")
        #expect(m.commanderDepuisPlugin(.suivant))
        await attendre { plugin.commandes == [.suivant] }
        #expect(plugin.commandes == [.suivant], "seul le geste permis est parti, par le chemin d'un bouton du mur")
        #expect(appels.actions.isEmpty, "rien vers Spotify")

        plugin.poser(lecture: nil, sante: .saine)
        await m.refreshNowPlaying()
        #expect(publiees.last.map { $0.lecture == nil && $0.identite == nil } == true, "plus rien ne joue : les lecteurs le voient")
        try? await Task.sleep(for: .milliseconds(400))
    }

    @Test("un plugin qui n'est plus une source : la phrase nomme le plugin, jamais un repli silencieux")
    func pluginAbsent() async {
        let plugin = FausseSource(.plugin("radio#salon"), lecture: nil, sante: .indisponible(.pluginAbsent), gestes: [],
                                  nom: "Radio · Salon")
        let spotify = FausseSource(.spotify, lecture: morceauFictif)
        let m = modele(spotify: spotify)
        m.fabriqueSourcePlugin = { _ in plugin }
        m.choisirSource(.plugin("radio#salon"))
        await m.refreshNowPlaying()
        let n = m.display.now
        #expect(n.sourceEnPanne && n.title == "Source indisponible")
        #expect(n.artist.hasPrefix("Le plugin « Radio · Salon » n'est plus une source de musique"))
        #expect(n.gestesPermis.isEmpty)
        #expect(spotify.lectures == 0, "Spotify n'est pas lu à sa place")
    }
}

// MARK: - Le réglage et le plan

@Suite("Réglages › Musique : le réglage et ce qu'il dit")
@MainActor
struct ReglageMusiqueTests {
    private func suite() -> (UserDefaults, String) {
        let nom = "fr.exemple.dashboard.test.musique.\(UUID().uuidString)"
        return (UserDefaults(suiteName: nom)!, nom)
    }
    private func reglages(_ defaults: UserDefaults) -> SettingsStore {
        SettingsStore(dossierThemes: FileManager.default.temporaryDirectory
            .appendingPathComponent("themes-musique-absent-\(UUID().uuidString)", isDirectory: true),
                      dossierGabarits: FileManager.default.temporaryDirectory
            .appendingPathComponent("gabarits-musique-absent-\(UUID().uuidString)", isDirectory: true), defaults: defaults)
    }

    @Test("Automatique par défaut ; le choix tient d'un lancement à l'autre sous la clé de M3")
    func persistance() {
        let (defaults, nom) = suite()
        defer { defaults.removePersistentDomain(forName: nom) }
        let s = reglages(defaults)
        #expect(s.choixMusique == .automatique)
        s.choixMusique = .macSysteme
        #expect(defaults.string(forKey: "choixSourceMusique") == "mac")
        #expect(reglages(defaults).choixMusique == .macSysteme)
        s.choixMusique = .spotify
        #expect(reglages(defaults).choixMusique == .spotify, "« Spotify seulement » se relit forcé, pas Automatique")
        s.choixMusique = .automatique
        #expect(defaults.string(forKey: "choixSourceMusique") == "auto")
        #expect(reglages(defaults).choixMusique == .automatique)
        #expect(defaults.string(forKey: "sourceMusique") == nil, "l'ancienne clé n'est plus jamais écrite")
    }

    @Test("migration de l'ancien choix exclusif : spotify → Automatique, mac et plugin gardés forcés, sans rien écrire")
    func migration() {
        let cas: [(String?, ChoixSourceMusique)] = [
            (nil, .automatique), ("spotify", .automatique), ("mac", .macSysteme),
            ("plugin:radio#salon", .forcee(.plugin("radio#salon"))), ("tidal", .automatique), ("plugin:abime", .automatique)]
        for (ancienne, attendu) in cas {
            let (defaults, nom) = suite()
            defer { defaults.removePersistentDomain(forName: nom) }
            if let ancienne { defaults.set(ancienne, forKey: "sourceMusique") }
            #expect(reglages(defaults).choixMusique == attendu, "« \(ancienne ?? "rien") »")
            #expect(defaults.string(forKey: "choixSourceMusique") == nil, "lire n'écrit pas")
            #expect(defaults.string(forKey: "sourceMusique") == ancienne, "l'ancienne valeur n'est pas effacée")
        }
        // La clé de M3 l'emporte toujours sur l'ancienne.
        #expect(ChoixSourceMusique.relire(nouvelle: "spotify", ancienne: "mac") == .spotify)
        #expect(ChoixSourceMusique.relire(nouvelle: "auto", ancienne: "mac") == .automatique)
        #expect(ChoixSourceMusique.relire(nouvelle: "n'importe", ancienne: "mac") == .automatique, "une valeur future se relit Automatique")
    }

    @Test("Automatique : ce que le mur peut montrer, sans rien à proposer (il prend déjà ce qui marche)")
    func automatique() {
        func plan(spotify: SanteSource = .saine, mac: SanteSource = .saine, livre: Bool = true) -> MusiquePlan {
            MusiquePlan.calculer(choix: .automatique, sante: { $0 == .spotify ? spotify : mac }, adaptateurLivre: livre, macOS: "27.2")
        }
        #expect(plan() == MusiquePlan(etat: "Fonctionne. Le mur montre ce qui joue : Spotify quand il joue, sinon ce que le Mac annonce.",
                                      enPanne: false, proposition: nil))
        #expect(plan(livre: false).etat == "Le mur montre Spotify seulement : « ce qui joue sur le Mac » est non livrée dans cette version de l'app.")
        #expect(plan(mac: .indisponible(.sonde(code: 1))).etat == "Le mur montre Spotify seulement : « ce qui joue sur le Mac » est en panne sous macOS 27.2.")
        #expect(plan(mac: .indisponible(.sonde(code: 1))).enPanne)
        #expect(plan(spotify: .indisponible(.delai)).etat == "Spotify ne répond plus : le mur montre ce qui joue sur le Mac en attendant.")
        #expect(plan(spotify: .indisponible(.delai), livre: false).etat
                == "Spotify ne répond plus, et « ce qui joue sur le Mac » est non livrée dans cette version de l'app.")
        #expect([plan(), plan(livre: false), plan(spotify: .indisponible(.delai))].allSatisfy { $0.proposition == nil })
    }

    @Test("source forcée saine : « Fonctionne. » et rien à proposer ; jamais sondée : « Pas encore vérifiée. »")
    func saine() {
        let p = MusiquePlan.calculer(choix: .spotify, sante: { _ in .saine }, adaptateurLivre: true, macOS: "15.4")
        #expect(p.etat == "Fonctionne." && !p.enPanne && p.proposition == nil)
        let q = MusiquePlan.calculer(choix: .spotify, sante: { _ in .inconnue }, adaptateurLivre: true, macOS: "15.4")
        #expect(q.etat == "Pas encore vérifiée." && !q.enPanne && q.proposition == nil)
    }

    @Test("source forcée en panne : la même phrase que le mur, l'autre proposée ; jamais un Mac qui ne peut pas marcher")
    func enPanne() {
        let mac = MusiquePlan.calculer(choix: .macSysteme, sante: { _ in .indisponible(.sonde(code: 1)) }, adaptateurLivre: true, macOS: "15.4")
        #expect(mac.enPanne && mac.proposition == .spotify)
        #expect(mac.etat == PhraseSourceMusique.phrase(source: .macSysteme, sante: .indisponible(.sonde(code: 1)), macOS: "15.4"))
        let absent = MusiquePlan.calculer(choix: .macSysteme, sante: { _ in .saine }, adaptateurLivre: false, macOS: "15.4")
        #expect(absent.enPanne && absent.etat == PhraseSourceMusique.phrase(source: .macSysteme, sante: .indisponible(.adaptateurAbsent), macOS: "15.4"),
                "adaptateur absent : dit tel quel, même si la dernière santé notée était autre")
        let spotify = MusiquePlan.calculer(choix: .spotify, sante: { $0 == .spotify ? .indisponible(.delai) : .saine },
                                           adaptateurLivre: true, macOS: "15.4")
        #expect(spotify.enPanne && spotify.proposition == .macSysteme)
        let spotifyMacMort = MusiquePlan.calculer(choix: .spotify, sante: { _ in .indisponible(.delai) }, adaptateurLivre: true, macOS: "15.4")
        #expect(spotifyMacMort.enPanne && spotifyMacMort.proposition == nil, "le Mac en panne n'est pas proposé")
    }

    @Test("la page Musique (réglages de l'unité musique, ouverts depuis sa fiche) a son titre et sa phrase")
    func section() {
        #expect(SousPageReglages.musique.titre == "Musique" && SousPageReglages.musique.uniteId == "musique")
        #expect(!SousPageReglages.musique.resume.isEmpty)
    }
}
