import Foundation
import AppKit
import os

// SOURCE « CE QUI JOUE SUR LE MAC » (V1 §1.5, embarquée par M3) : ce que macOS sait de la lecture en cours, quelle que
// soit l'application (Apple Music, un navigateur, un lecteur de fichiers), par `mediaremote-adapter` 0.9.1 (BSD-3, Jonas
// van den Berg et contributeurs, https://github.com/ungive/mediaremote-adapter, tag v0.9.1 = ca788dc4375c).
//
// ⚠ CE QUE FAIT L'ADAPTATEUR, dit ici pour que personne ne l'apprenne en lisant le README d'un autre :
// depuis macOS 15.4, le framework privé MediaRemote refuse de répondre aux applications tierces. L'adaptateur
// contourne ce refus en faisant lire MediaRemote par `/usr/bin/perl`, un binaire d'Apple dont l'identifiant de
// paquet (`com.apple.perl`) a le droit d'y accéder, qui charge dynamiquement un petit framework tiers. Ce n'est
// pas une API publique : une mise à jour de macOS peut le fermer sans préavis. D'où la SONDE (`test`), d'où une source
// qui peut tomber en panne, d'où la phrase qui le dit (`PhraseSourceMusique`) au lieu d'un bloc muet.
//
// DEUX CHEMINS ÉCARTÉS (M3, pré-vol) :
//   - appeler MediaRemote DIRECTEMENT depuis l'app : macOS ≥ 15.4 le refuse à toute application qui n'est pas signée
//     par Apple ; c'est précisément le refus que l'adaptateur contourne par perl ;
//   - `NSAppleScript` vers chaque lecteur : une application par lecteur à connaître d'avance, une autorisation
//     d'automatisation par lecteur, et AUCUN accès à une vidéo YouTube dans un navigateur (28/11 : le repli sert
//     justement « une vidéo YouTube ou autre chose »).
//
// UN SEUL PROCESSUS QUI ÉCOUTE (`stream`), pas des `get` répétés. Mesuré le 30/11 sur ce Mac (0.9.1) : un `get` coûte
// ~60 ms de processeur et 0,39 s de lancement (perl + framework) ; à 3 s d'intervalle, 1,2 s de processeur par minute.
// Le flux, lui, a pris 20 ms de processeur en 12 s DÉMARRAGE COMPRIS, et n'écrit qu'au changement (la pochette, ~236 Ko,
// une fois par morceau en mode diff). La position se calcule (`elapsedTime` + `timestamp`), elle ne se relit pas.
//
// Discipline du processus fils (celle de tout service lancé par `ProcessusService`) : environnement PATH + HOME seulement, stdout
// découpé en lignes par `ProcessusService` (non bloquant, ligne bornée à 16 Mo), lancé à la première lecture, arrêté
// quand le réglage ne lit plus le Mac (`mettreAuRepos`) et à la fermeture de l'app (`arreterSansAttendre`). Un flux qui
// meurt est relancé à la lecture suivante ; trois morts de suite sans une ligne lue = source en panne jusqu'à la
// prochaine sonde. Une ligne illisible = panne dite (`illisible`), jamais un titre inventé.

/// Où sont les trois fichiers de l'adaptateur dans l'application : `Resources/mediaremote-adapter/` (posés et signés
/// par `Scripts/embarquer-mediaremote.sh`).
public struct AdaptateurMediaRemote: Sendable, Equatable {
    public let script: URL
    public let framework: URL
    public let clientTest: URL

    public static let dossier = "mediaremote-adapter"

    public init(script: URL, framework: URL, clientTest: URL) {
        self.script = script; self.framework = framework; self.clientTest = clientTest
    }

    /// nil si UN SEUL des trois manque : un adaptateur à moitié livré est un adaptateur absent.
    public static func chercher(
        ressources: URL?,
        existe: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> AdaptateurMediaRemote? {
        guard let racine = ressources?.appendingPathComponent(dossier, isDirectory: true) else { return nil }
        let a = AdaptateurMediaRemote(
            script: racine.appendingPathComponent("mediaremote-adapter.pl"),
            framework: racine.appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true),
            clientTest: racine.appendingPathComponent("MediaRemoteAdapterTestClient"))
        return [a.script, a.framework, a.clientTest].allSatisfy(existe) ? a : nil
    }
}

public enum ReponseAdaptateur: Sendable, Equatable {
    case sortie(statut: Int32, stdout: Data)
    case delai
    case echecLancement
}

/// La porte de test des appels ponctuels (`test`, `send`) : le vrai lanceur démarre `/usr/bin/perl`, les tests y mettent
/// un faux.
public typealias LanceurAdaptateur = @Sendable (_ arguments: [String], _ delai: TimeInterval) async -> ReponseAdaptateur

/// Ce que dit le flux : une ligne de stdout, puis sa fin (code de sortie, dernière ligne de stderr).
public enum EvenementFlux: Sendable, Equatable {
    case ligne(Data)
    case fin(statut: Int32, raison: String?)
}

/// Un flux lancé. `arreter` rend tout de suite, depuis n'importe quel fil (SIGTERM, puis SIGKILL s'il s'obstine).
public protocol FluxAdaptateur: AnyObject, Sendable {
    func arreter()
}

/// La porte de test du flux : nil = le lancement a échoué. Les événements arrivent DANS L'ORDRE, d'un seul fil.
public typealias LanceurFlux = @Sendable (_ arguments: [String],
                                          _ recevoir: @escaping @Sendable (EvenementFlux) -> Void) -> (any FluxAdaptateur)?

extension ProcessusService: FluxAdaptateur {
    public func arreter() { tuer() }
}

public enum LanceurMediaRemote {
    static func arguments(_ adaptateur: AdaptateurMediaRemote, _ commande: [String]) -> [String] {
        [adaptateur.script.path, adaptateur.framework.path, adaptateur.clientTest.path] + commande
    }

    static func environnement(home: String) -> [String: String] { ["PATH": "/usr/bin:/bin", "HOME": home] }

    /// `/usr/bin/perl <script> <framework> <client-test> <argumentsAdaptateur…>`, BORNÉ par `ProcessusBorne`
    /// (délai dur, SIGTERM puis SIGKILL), environnement réduit à PATH + HOME : comme tout processus que le
    /// Dashboard lance, il ne reçoit rien d'autre.
    public static func reel(_ adaptateur: AdaptateurMediaRemote, home: String = NSHomeDirectory()) -> LanceurAdaptateur {
        { commande, delai in
            do {
                let sortie = try await ProcessusBorne.executer(
                    executable: URL(fileURLWithPath: "/usr/bin/perl"),
                    arguments: arguments(adaptateur, commande),
                    environnement: environnement(home: home), delai: delai)
                return .sortie(statut: sortie.statut, stdout: sortie.stdout)
            } catch ErreurProcessus.delai {
                return .delai
            } catch {
                return .echecLancement
            }
        }
    }

    /// Le même lancement, mais un processus qui VIT (`stream`) : `ProcessusService`, comme tout service de longue durée.
    public static func fluxReel(_ adaptateur: AdaptateurMediaRemote, home: String = NSHomeDirectory()) -> LanceurFlux {
        { commande, recevoir in
            try? ProcessusService(
                executable: URL(fileURLWithPath: "/usr/bin/perl"), arguments: arguments(adaptateur, commande),
                environnement: environnement(home: home), etiquette: "mediaremote.flux") { e in
                switch e {
                case .ligne(let d): recevoir(.ligne(d))
                case .fin(let statut, let raison): recevoir(.fin(statut: statut, raison: raison))
                }
            }
        }
    }
}

extension ResolveurApplications {
    /// Ce que macOS sait des applications qui tournent : le paquet et le nom d'un pid, le nom d'un paquet. Une
    /// application qui n'est plus lancée n'est pas retrouvée : elle reste inconnue.
    public static let systeme = ResolveurApplications(
        parPid: { pid in
            guard let app = NSRunningApplication(processIdentifier: pid_t(pid)) else { return nil }
            return ApplicationLue(paquet: app.bundleIdentifier, nom: app.localizedName)
        },
        nomDuPaquet: { paquet in
            NSRunningApplication.runningApplications(withBundleIdentifier: paquet).first?.localizedName
        })
}

/// Le flux en service, tenu sous verrou pour être arrêté SANS attendre l'acteur (fermeture de l'app).
private final class GardienFlux: @unchecked Sendable {
    private let verrou = NSLock()
    private var flux: (any FluxAdaptateur)?

    func poser(_ f: (any FluxAdaptateur)?) { verrou.lock(); flux = f; verrou.unlock() }

    func arreter() {
        verrou.lock(); let f = flux; flux = nil; verrou.unlock()
        f?.arreter()
    }
}

public actor SourceMediaRemote: SourceMusique {
    public nonisolated let identifiant = IdentifiantSource.macSysteme

    /// La sonde (`test`) au premier appel puis toutes les 10 minutes TANT QUE le flux ne montre rien. Elle peut faire
    /// apparaître un instant une entrée factice dans « en lecture » quand rien ne joue (README) : un flux qui montre une
    /// lecture prouve déjà que l'adaptateur marche, on ne la relance donc pas « pour voir ».
    public static let intervalleSonde: TimeInterval = 600
    public static let delaiSonde: TimeInterval = 15
    public static let delaiCommande: TimeInterval = 4
    /// Trois morts du flux de suite, sans une ligne lue entre elles : la source ne répond plus.
    public static let mortsAvantPanne = 3
    /// `--debounce=200` : un changement de morceau arrive en rafale (titre, puis durée, puis pochette) ; une ligne au
    /// lieu de cinq. Pas de `--no-artwork` : en mode diff la pochette ne passe qu'une fois par morceau.
    public static let argumentsFlux = ["stream", "--debounce=200"]

    private static let journal = IdentiteProduit.journal("musique-mac")

    private let lanceur: LanceurAdaptateur?
    private let lanceurFlux: LanceurFlux?
    private let resolveur: ResolveurApplications
    private let magasin: MagasinPochettes?
    private let maintenant: @Sendable () -> Date
    private let journaliser: @Sendable (String) -> Void
    private let gardien = GardienFlux()

    private var etat: SanteSource = .inconnue
    private var derniereSonde: Date?
    private var sondeEnCours: Task<SanteSource, Never>?

    private var flux: (any FluxAdaptateur)?
    private var tacheFlux: Task<Void, Never>?
    /// Change à chaque flux lancé ou coupé : un événement d'un ancien flux n'écrit plus rien.
    private var generation = 0
    private var infos: InfosMediaRemote?
    private var application: ApplicationLue?
    private var urlPochette: String?
    private var mortsDeSuite = 0

    /// `lanceur` nil = adaptateur absent de l'application. `lanceurFlux` nil = pas de flux (la source ne lit rien).
    public init(lanceur: LanceurAdaptateur?, lanceurFlux: LanceurFlux? = nil, resolveur: ResolveurApplications = .aucun,
                magasin: MagasinPochettes? = nil, maintenant: @escaping @Sendable () -> Date = { Date() },
                journaliser: (@Sendable (String) -> Void)? = nil) {
        self.lanceur = lanceur; self.lanceurFlux = lanceurFlux; self.resolveur = resolveur; self.magasin = magasin
        self.maintenant = maintenant
        self.journaliser = journaliser ?? { Self.journal.notice("\($0, privacy: .public)") }
        if lanceur == nil { etat = .indisponible(.adaptateurAbsent) }
    }

    /// La source telle que l'application la livre : l'adaptateur de `Resources/mediaremote-adapter/`, ou absent.
    public static func livree(ressources: URL? = Bundle.main.resourceURL) -> SourceMediaRemote {
        guard let a = AdaptateurMediaRemote.chercher(ressources: ressources) else { return SourceMediaRemote(lanceur: nil) }
        return SourceMediaRemote(lanceur: LanceurMediaRemote.reel(a), lanceurFlux: LanceurMediaRemote.fluxReel(a),
                                 resolveur: .systeme, magasin: .parDefaut())
    }

    // MARK: Santé

    public func sante() async -> SanteSource {
        guard let lanceur else { return .indisponible(.adaptateurAbsent) }
        if let sondeEnCours { return await sondeEnCours.value }
        if etat == .saine, flux != nil, infos?.title?.isEmpty == false {
            derniereSonde = maintenant()
            return .saine
        }
        if let derniere = derniereSonde, maintenant().timeIntervalSince(derniere) < Self.intervalleSonde { return etat }
        let tache = Task<SanteSource, Never> {
            switch await lanceur(["test"], Self.delaiSonde) {
            case .sortie(let statut, _): statut == 0 ? .saine : .indisponible(.sonde(code: statut))
            case .delai: .indisponible(.delai)
            case .echecLancement: .indisponible(.lancement)
            }
        }
        sondeEnCours = tache
        let verdict = await tache.value
        sondeEnCours = nil
        derniereSonde = maintenant()
        if verdict != etat, case .indisponible(let cause) = verdict { journaliser("sonde de l'adaptateur : \(cause)") }
        etat = verdict
        mortsDeSuite = 0
        if verdict != .saine { couperFlux() }
        return verdict
    }

    // MARK: Lecture

    public func lecture() async -> LectureEnCours? {
        guard lanceur != nil, lanceurFlux != nil else { return nil }
        guard await sante() == .saine else { return nil }
        if flux == nil { demarrerFlux() }
        guard let infos else { return nil }
        return LectureMediaRemote.lecture(infos, maintenant: maintenant(), application: application, urlPochette: urlPochette)
    }

    public func gestes() async -> Set<CommandeMusique> {
        infos.map(LectureMediaRemote.gestes) ?? Set(CommandeMusique.allCases)
    }

    public func commander(_ commande: CommandeMusique) async -> Bool {
        guard let lanceur, let id = LectureMediaRemote.identifiant(commande, infos: infos ?? .vide) else { return false }
        guard case .sortie(0, _) = await lanceur(["send", String(id)], Self.delaiCommande) else { return false }
        return true
    }

    public func mettreAuRepos() async {
        couperFlux()
    }

    /// Arrête le flux tout de suite, sans passer par l'acteur : à la fermeture de l'app (`willTerminate`), il n'y a plus
    /// le temps d'attendre une tâche. Sans cela, perl survivrait à l'app jusqu'à sa prochaine écriture dans un tube mort.
    public nonisolated func arreterSansAttendre() {
        gardien.arreter()
    }

    /// Pour les tests : un flux est-il en service, et combien de morts de suite ?
    var fluxActif: Bool { flux != nil }
    var mortsConstatees: Int { mortsDeSuite }

    // MARK: Le flux

    private func demarrerFlux() {
        guard let lanceurFlux else { return }
        generation += 1
        let gen = generation
        let (flot, suite) = AsyncStream.makeStream(of: EvenementFlux.self)
        guard let f = lanceurFlux(Self.argumentsFlux, { e in
            suite.yield(e)
            if case .fin = e { suite.finish() }
        }) else {
            suite.finish()
            journaliser("le flux de l'adaptateur n'a pas pu être lancé")
            etat = .indisponible(.lancement)
            derniereSonde = maintenant()
            return
        }
        flux = f
        gardien.poser(f)
        tacheFlux = Task { [weak self] in
            for await e in flot { await self?.recevoir(e, generation: gen) }
        }
    }

    private func couperFlux() {
        generation += 1
        flux?.arreter()
        flux = nil
        gardien.poser(nil)
        tacheFlux?.cancel()
        tacheFlux = nil
        oublierLecture()
    }

    private func oublierLecture() {
        infos = nil; application = nil; urlPochette = nil
    }

    private func recevoir(_ e: EvenementFlux, generation gen: Int) {
        guard gen == generation else { return }
        switch e {
        case .ligne(let d):
            guard let nouvel = LectureMediaRemote.appliquer(ligne: d, a: infos ?? .vide) else {
                journaliser("ligne illisible de l'adaptateur (\(d.count) octets) : la source se tait jusqu'à la prochaine sonde")
                etat = .indisponible(.illisible)
                derniereSonde = maintenant()
                couperFlux()
                return
            }
            mortsDeSuite = 0
            let ancien = infos
            infos = nouvel
            if ancien?.bundleIdentifier != nouvel.bundleIdentifier
                || ancien?.parentApplicationBundleIdentifier != nouvel.parentApplicationBundleIdentifier
                || ancien?.processIdentifier != nouvel.processIdentifier || application == nil {
                // Résolue au CHANGEMENT d'application, pas à chaque lecture : `NSRunningApplication` n'est pas gratuit.
                application = LectureMediaRemote.application(nouvel, resolveur: resolveur)
            }
            if ancien?.artworkData != nouvel.artworkData {
                urlPochette = nouvel.artworkData.flatMap { magasin?.poser($0, type: nouvel.artworkMimeType) }
            }
        case .fin(let statut, let raison):
            flux = nil
            gardien.poser(nil)
            tacheFlux = nil
            oublierLecture()
            mortsDeSuite += 1
            journaliser("flux de l'adaptateur arrêté (code \(statut))\(raison.map { " : \($0)" } ?? "") ; \(mortsDeSuite)/\(Self.mortsAvantPanne)")
            if mortsDeSuite >= Self.mortsAvantPanne {
                // La sortie non nulle répétée est FATALE (README : ne pas relancer en boucle) : la source se tait jusqu'à
                // la prochaine sonde, qui dira si macOS l'a vraiment fermée.
                etat = .indisponible(.sonde(code: statut))
                derniereSonde = maintenant()
                mortsDeSuite = 0
            }
        }
    }
}
