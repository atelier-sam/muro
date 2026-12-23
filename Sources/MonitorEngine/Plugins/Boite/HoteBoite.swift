// HoteBoite.swift
//
// L'hôte de la boîte WebAssembly, vu de l'application : UN processus `dashboard-plugin-hote` (Contents/Helpers) pour
// tous les plugins `wasm`, lancé au premier rendu, mis au repos après deux minutes sans rendu, relancé au suivant.
//
// Ce que l'acteur garantit :
//  - un rendu reçoit TOUJOURS une issue : la ligne `fin` de l'hôte, ou `.indisponible` (hôte absent, mort, muet,
//    autre contrat), ou `.annule` (la tâche de l'appelant a été annulée : l'hôte reçoit `annuler`) ;
//  - un hôte qui ne rend pas sa ligne `fin` dans sa propre échéance (30 s) plus une marge est tué : il a failli ;
//  - les lectures demandées par le plugin sont jugées par l'APPELANT (`lire`), jamais ici : l'acteur relaie ;
//  - les lignes vers l'hôte partent en file (`ProcessusService.ecrireEnFile`) : une réponse de 1 Mo (1,4 Mo en base64)
//    dépasse le tube, elle ne bloque ni l'acteur ni les autres lignes, et deux lignes ne se mêlent jamais ;
//  - trois hôtes perdus de suite sans un rendu fini entre-temps : la boîte est hors service dix minutes, avec sa raison.
//    Un hôte absent de l'application ou qui parle un autre contrat l'est jusqu'au prochain lancement du Dashboard.

import Foundation

/// Ce qu'un rendu a coûté, tel que l'hôte le dit.
public struct MesuresBoite: Equatable, Sendable {
    public let calculMs: UInt64
    public let dureeMs: UInt64
    public let lectures: UInt32
    /// La dernière ligne de journal du plugin (bornée par l'hôte), jamais affichée telle quelle.
    public let journal: String?
}

/// L'issue d'un rendu.
public enum IssueBoite: Equatable, Sendable {
    case fini(FinBoite, MesuresBoite)
    case indisponible(String)
    case annule
}

/// Ce que l'application demande de rendre : la COPIE approuvée du module, son empreinte, la configuration, et le fuseau
/// du Mac (la table de ses changements d'heure autour du rendu, `TableFuseau`).
public struct DemandeRendu: Equatable, Sendable {
    public let module: String
    public let sha256: String
    public let config: String
    public let fuseau: TableFuseau

    public init(module: String, sha256: String, config: String, fuseau: TableFuseau) {
        self.module = module; self.sha256 = sha256; self.config = config; self.fuseau = fuseau
    }
}

/// Une lecture demandée par le plugin : l'adresse et les NOMS d'en-têtes. L'appelant la juge et rend le résultat.
public typealias LecteurBoite = @Sendable (_ url: String, _ entetes: [String]) async -> ResultatHttpBoite

public actor HoteBoite {

    public static let nomExecutable = "dashboard-plugin-hote"

    /// L'hôte de l'application. Hors d'un paquet .app (tests, `swift run`), il n'y en a pas : la boîte le dit.
    public static let commun = HoteBoite(executable: executableDuPaquet())

    /// `Contents/Helpers/dashboard-plugin-hote` du paquet, s'il existe et s'exécute.
    public static func executableDuPaquet(_ paquet: Bundle = .main) -> URL? {
        let u = paquet.bundleURL.appendingPathComponent("Contents/Helpers/\(nomExecutable)")
        return FileManager.default.isExecutableFile(atPath: u.path) ? u : nil
    }

    private let executable: URL?
    /// Vide en production (l'hôte n'en accepte aucun) ; un faux hôte d'essai y reçoit son mode.
    private let arguments: [String]
    private let echeanceLancement: TimeInterval
    private let inactiviteMax: TimeInterval
    private let maxEchecs: Int
    private let echeanceRendu: TimeInterval
    private let pauseHorsService: TimeInterval
    /// Une ligne vers l'hôte (au plus 1,4 Mo) doit être lue dans ce délai, sinon il ne lit plus : il est tué.
    private let echeanceEcriture: TimeInterval = 5

    private enum Etat {
        case arrete
        case demarrage(generation: Int)
        case pret(generation: Int)
        /// `reprise` nil : définitif pour ce lancement de l'application (hôte absent, autre contrat).
        case horsService(String, reprise: Date?)
    }

    private struct EnCours {
        let suite: CheckedContinuation<IssueBoite, Never>
        let lire: LecteurBoite
        var lectures: [Task<Void, Never>] = []
    }

    private var etat: Etat = .arrete
    private var processus: ProcessusService?
    private var generation = 0
    private var attentesPret: [CheckedContinuation<String?, Never>] = []
    private var rendus: [UInt64: EnCours] = [:]
    private var prochainId: UInt64 = 1
    /// Hôtes perdus (lancement raté, mort, illisible, muet) sans rendu fini entre-temps.
    private var perdusDeSuite = 0
    private var jetonRepos = 0
    private var version: String?
    /// La dernière raison d'un hôte perdu, ou la dernière plainte `protocole` de l'hôte (diagnostic, tests).
    public private(set) var derniereRaison: String?

    public init(executable: URL?, arguments: [String] = [], echeanceLancement: TimeInterval = 10,
                inactiviteMax: TimeInterval = 120, maxEchecs: Int = 3,
                echeanceRendu: TimeInterval = ContratBoite.dureeTotale + ContratBoite.margeApplication,
                pauseHorsService: TimeInterval = 600) {
        self.executable = executable
        self.arguments = arguments
        self.echeanceLancement = echeanceLancement
        self.inactiviteMax = inactiviteMax
        self.maxEchecs = maxEchecs
        self.echeanceRendu = echeanceRendu
        self.pauseHorsService = pauseHorsService
    }

    /// Pid de l'hôte vivant (tests, diagnostic).
    public var pid: Int32? { processus?.pid }
    /// Rendus en cours (tests).
    public var enCours: Int { rendus.count }

    // MARK: Rendre

    /// Rend un plugin. `lire` juge et sert chaque lecture que le plugin demande ; il est appelé hors de l'acteur, et
    /// annulé si le rendu finit avant lui.
    public func rendre(_ demande: DemandeRendu, lire: @escaping LecteurBoite) async -> IssueBoite {
        if Task.isCancelled { return .annule }
        if let raison = await demarrer() { return .indisponible(raison) }
        if Task.isCancelled { return .annule }
        guard case .pret(let gen) = etat, let p = processus else {
            return .indisponible(derniereRaison ?? "l'hôte s'est arrêté")
        }
        let id = prochainId
        prochainId += 1
        jetonRepos += 1   // un rendu commence : la mise au repos prévue n'a plus lieu d'être
        let ligne = ProtocoleBoite.rendre(id: id, module: demande.module, sha256: demande.sha256,
                                          config: demande.config, fuseau: demande.fuseau)
        let issue = await withTaskCancellationHandler {
            await withCheckedContinuation { (suite: CheckedContinuation<IssueBoite, Never>) in
                rendus[id] = EnCours(suite: suite, lire: lire)
                p.ecrireEnFile(ligne, echeance: echeanceEcriture) { [weak self] in
                    Task { await self?.ecritureRatee(generation: gen) }
                }
                let delai = echeanceRendu
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(delai))
                    await self?.renduTropLong(id: id, generation: gen)
                }
            }
        } onCancel: {
            // Tourne peut-être avant l'enregistrement ci-dessus : la tâche ne passe dans l'acteur qu'APRÈS que
            // `rendre` s'est suspendu, donc après.
            Task { await self.annuler(id) }
        }
        planifierRepos()
        return issue
    }

    /// Arrête l'hôte : les rendus en cours reçoivent `.annule`. Le prochain rendu en relance un. Attend sa sortie.
    public func arreter() async {
        liberer(.annule)
        libererAttentes("la boîte a été arrêtée")
        if case .horsService = etat {} else { etat = .arrete }
        generation += 1
        guard let p = processus else { return }
        processus = nil
        p.ecrireEnFile(ProtocoleBoite.quitter, echeance: 1) {}
        await p.arreterApresEcritures()
    }

    // MARK: Mécanique

    /// nil : l'hôte est prêt. Sinon, la raison pour laquelle il ne l'est pas.
    private func demarrer() async -> String? {
        switch etat {
        case .pret: return nil
        case .horsService(let raison, let reprise):
            guard let reprise, Date() >= reprise else { return raison }
            etat = .arrete
            perdusDeSuite = 0
            guard lancer() else { return derniereRaison ?? raison }
        case .demarrage: break
        case .arrete:
            guard lancer() else { return derniereRaison ?? "l'hôte ne se lance pas" }
        }
        return await withCheckedContinuation { attentesPret.append($0) }
    }

    /// Faux si rien n'a été lancé (la raison est dans `derniereRaison`, l'état déjà posé).
    private func lancer() -> Bool {
        guard let executable else {
            let r = "l'hôte « \(Self.nomExecutable) » manque dans l'application"
            derniereRaison = r
            etat = .horsService(r, reprise: nil)
            return false
        }
        generation += 1
        let gen = generation
        let (flux, suite) = AsyncStream<ProcessusService.Evenement>.makeStream()
        let p: ProcessusService
        do {
            // Un environnement vide de tout ce que l'application porte : l'hôte n'en a pas besoin.
            p = try ProcessusService(executable: executable, arguments: arguments, environnement: ["PATH": "/usr/bin:/bin"],
                                     etiquette: "boite.hote.evenements") {
                suite.yield($0)
                if case .fin = $0 { suite.finish() }
            }
        } catch {
            suite.finish()
            echecDeLancement("lancement impossible : \(error.localizedDescription)")
            return false
        }
        processus = p
        etat = .demarrage(generation: gen)
        Task { [weak self] in
            for await e in flux { await self?.recevoir(e, generation: gen) }
        }
        let delai = echeanceLancement
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delai))
            await self?.lancementTropLong(generation: gen)
        }
        return true
    }

    private func recevoir(_ e: ProcessusService.Evenement, generation gen: Int) {
        guard gen == generation else { return }   // un hôte déjà remplacé
        switch e {
        case .ligne(let donnees):
            switch ProtocoleBoite.decoder(donnees) {
            case .pret(let v, let wit, _):
                guard case .demarrage = etat else { return }
                guard wit == ContratBoite.paquet else {
                    // Définitif : le relancer ne lui fera pas parler un autre contrat.
                    let r = "l'hôte parle « \(TextePlugin.assainir(wit, max: 60)) », l'application « \(ContratBoite.paquet) »"
                    let p = processus
                    processus = nil
                    generation += 1
                    p?.tuer()
                    derniereRaison = r
                    etat = .horsService(r, reprise: nil)
                    libererAttentes(r)
                    return
                }
                version = v
                etat = .pret(generation: gen)
                libererAttentes(nil)
            case .http(let id, let lecture, let url, let entetes):
                guard var r = rendus[id] else { return }   // rendu annulé : l'hôte le sait déjà ou le saura
                let lire = r.lire
                let t = Task { [weak self] in
                    let resultat = await lire(url, entetes)
                    await self?.repondre(id: id, lecture: lecture, resultat, generation: gen)
                }
                r.lectures.append(t)
                rendus[id] = r
            case .fin(let id, let fin, let calcul, let duree, let lectures, let journal):
                guard let r = rendus.removeValue(forKey: id) else { return }   // id annulé : jeté
                for t in r.lectures { t.cancel() }
                perdusDeSuite = 0   // l'hôte a rendu : il marche
                r.suite.resume(returning: .fini(fin, MesuresBoite(calculMs: calcul, dureeMs: duree, lectures: lectures,
                                                                   journal: journal)))
                planifierRepos()
            case .protocole(let detail):
                // L'hôte n'a pas compris une ligne de l'application : une faute d'ICI. Gardée pour le diagnostic ; le
                // rendu concerné finira par sa propre échéance ou par sa ligne `fin`.
                derniereRaison = "l'hôte n'a pas compris l'app : \(TextePlugin.assainir(detail, max: 120))"
            case .journal, .autre:
                return
            case .illisible(let raison):
                let phrase = "réponse illisible de l'hôte \(version ?? "(version inconnue)") : \(raison)"
                if case .demarrage = etat {
                    let p = processus
                    processus = nil
                    p?.tuer()
                    echecDeLancement(phrase)
                } else {
                    tuer(raison: phrase)
                }
            }
        case .fin(let statut, let stderr):
            let raison = "l'hôte s'est arrêté (code \(statut))" + (stderr.map { " : \($0)" } ?? "")
            if case .demarrage = etat {
                processus = nil
                echecDeLancement(raison)
            } else {
                tuer(raison: raison)
            }
        }
    }

    private func repondre(id: UInt64, lecture: UInt32, _ r: ResultatHttpBoite, generation gen: Int) {
        guard gen == generation, rendus[id] != nil, let p = processus else { return }
        p.ecrireEnFile(ProtocoleBoite.http(id: id, lecture: lecture, r), echeance: echeanceEcriture) { [weak self] in
            Task { await self?.ecritureRatee(generation: gen) }
        }
    }

    private func annuler(_ id: UInt64) {
        guard let r = rendus.removeValue(forKey: id) else { return }
        for t in r.lectures { t.cancel() }
        r.suite.resume(returning: .annule)
        if let p = processus, case .pret(let gen) = etat {
            p.ecrireEnFile(ProtocoleBoite.annuler(id: id), echeance: echeanceEcriture) { [weak self] in
                Task { await self?.ecritureRatee(generation: gen) }
            }
        }
        planifierRepos()
    }

    private func ecritureRatee(generation gen: Int) {
        guard gen == generation else { return }
        tuer(raison: "l'hôte ne lit plus ce que l'app lui écrit")
    }

    private func renduTropLong(id: UInt64, generation gen: Int) {
        guard gen == generation, rendus[id] != nil else { return }
        // L'hôte tient lui-même une échéance de 30 s : ne pas avoir rendu `fin` après la marge, c'est avoir failli.
        tuer(raison: "l'hôte n'a pas rendu le plugin en \(Int(echeanceRendu)) s")
    }

    private func lancementTropLong(generation gen: Int) {
        guard gen == generation, case .demarrage = etat else { return }
        let p = processus
        processus = nil
        p?.tuer()
        echecDeLancement("l'hôte n'a pas dit « prêt » en \(Int(echeanceLancement)) s")
    }

    /// L'hôte courant est perdu : tout rendu en cours reçoit la raison ; le suivant relancera un hôte, sauf au troisième
    /// hôte perdu de suite (hors service, `pauseHorsService`).
    private func tuer(raison: String) {
        let p = processus
        processus = nil
        generation += 1
        p?.tuer()
        perdu(raison)
        liberer(.indisponible(raison))
    }

    private func echecDeLancement(_ raison: String) {
        generation += 1
        perdu(raison)
    }

    private func perdu(_ raison: String) {
        derniereRaison = raison
        perdusDeSuite += 1
        if perdusDeSuite >= maxEchecs {
            etat = .horsService("\(raison) (\(perdusDeSuite) fois de suite)", reprise: Date().addingTimeInterval(pauseHorsService))
        } else {
            etat = .arrete
        }
        libererAttentes(raison)
    }

    private func liberer(_ issue: IssueBoite) {
        let tous = rendus
        rendus = [:]
        for r in tous.values {
            for t in r.lectures { t.cancel() }
            r.suite.resume(returning: issue)
        }
    }

    private func libererAttentes(_ raison: String?) {
        let attentes = attentesPret
        attentesPret = []
        for a in attentes { a.resume(returning: raison) }
    }

    /// Sans rendu pendant `inactiviteMax`, l'hôte s'arrête : il ne garde pas sa mémoire pour rien.
    private func planifierRepos() {
        guard rendus.isEmpty, case .pret(let gen) = etat else { return }
        jetonRepos += 1
        let jeton = jetonRepos, delai = inactiviteMax
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delai))
            await self?.mettreAuRepos(jeton: jeton, generation: gen)
        }
    }

    private func mettreAuRepos(jeton: Int, generation gen: Int) async {
        guard jeton == jetonRepos, gen == generation, rendus.isEmpty, case .pret = etat else { return }
        await arreter()
    }
}
