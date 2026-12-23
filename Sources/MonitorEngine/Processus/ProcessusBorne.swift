// ProcessusBorne.swift
//
// Exécuteur de sous-processus BORNÉ, partagé par les unités qui lancent un outil (le lanceur de sessions, le lecteur de
// clients tmux, le pilote `osascript` de l'atelier) : environnement EXPLICITE, délai dur, sortie lue sans
// blocage, stdin fermé (ou un document donné par `entree`, puis fermé).
//
// Pourquoi un exécuteur de plus alors que `DockerActions.runSSH` existe : celui-ci lit les tubes
// APRÈS la fin du processus (`readDataToEndOfFile` dans le terminationHandler), donc un tube
// plein de plus de 64 Ko bloque le fils pour toujours ; il hérite aussi de l'environnement du
// parent. Ici l'environnement est construit de zéro — jamais `TMUX` (incident du 05/10 23:32 :
// `$TMUX` prime sur `TMUX_TMPDIR` et vise le serveur principal) — et les tubes sont drainés au
// fil de l'eau.
//
// Primitive du CŒUR depuis P1 (décision « unités en modules » du 30/11) : elle vivait dans l'unité projets (de
// l'atelier) alors que la musique, la boîte des plugins, les secrets et les Réglages s'en servent ; l'environnement
// fixe (PATH + HOME) la suit, pour la même raison.

import Foundation

public struct SortieProcessus: Sendable, Equatable {
    public let statut: Int32
    public let stdout: Data
    public let stderr: Data

    public init(statut: Int32, stdout: Data, stderr: Data) {
        self.statut = statut; self.stdout = stdout; self.stderr = stderr
    }

    public var texteStdout: String { String(decoding: stdout, as: UTF8.self) }
    public var texteStderr: String { String(decoding: stderr, as: UTF8.self) }

    /// Dernière ligne non vide de stderr — pour un script Python, c'est le message de
    /// l'exception ; bornée pour rester affichable dans un toast.
    public var derniereLigneStderr: String? {
        let ligne = texteStderr.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
        guard let ligne else { return nil }
        return ligne.count > 240 ? String(ligne.prefix(240)) + "…" : ligne
    }
}

public enum ErreurProcessus: Error, Equatable, Sendable {
    /// `Process.run()` a échoué (exécutable absent, droits, format).
    case lancement(String)
    /// Le délai est écoulé : le processus a été terminé (SIGTERM puis SIGKILL).
    case delai(TimeInterval)
}

public enum ProcessusBorne {

    /// PATH fixe d'un environnement launchd « enrichi » : Homebrew (tmux), puis le système.
    public static let pathFixe = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"

    /// Environnement d'un fils : PATH + HOME, rien d'autre — surtout pas `TMUX`.
    public static func environnementFixe(home: String) -> [String: String] {
        ["PATH": pathFixe, "HOME": home]
    }

    /// Lance `executable`, attend sa fin (au plus `delai` secondes) et rend statut + sorties.
    /// - `environnement` remplace INTÉGRALEMENT celui du parent.
    /// - `graceLecture` : après la mort du fils, un petit-fils qui garderait les tubes ouverts
    ///   (démon hérité) ne bloque pas la réponse plus de ce délai ; ce qui a été lu est rendu.
    /// - `entree` : donné au fils sur son entrée standard, qui est ensuite fermée. La voie d'un secret : un argument ou
    ///   une variable d'environnement se lit dans la liste des processus. `nil` : entrée vide.
    public static func executer(
        executable: URL,
        arguments: [String],
        environnement: [String: String],
        delai: TimeInterval,
        graceLecture: TimeInterval = 1.5,
        entree: Data? = nil
    ) async throws -> SortieProcessus {
        let execution = ExecutionBornee()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                execution.lancer(
                    executable: executable, arguments: arguments, environnement: environnement,
                    delai: delai, graceLecture: graceLecture, capturerStderr: true, entree: entree,
                    fini: { continuation.resume(with: $0) })
            }
        } onCancel: {
            execution.interrompre(.annulation)
        }
    }

    /// Même exécuteur, pour un appelant SYNCHRONE (lecture d'un secret). Bloque le fil appelant au
    /// plus `delai` + grâce + 5 s. La fin (comme l'échéance et l'escalade SIGKILL) est signalée depuis
    /// des files GCD PROPRES à l'exécution (`ExecutionBornee`) : jamais le pool coopératif, et jamais
    /// `DispatchQueue.global()` non plus. Celle-ci est PARTAGÉE par toute l'app : quand d'autres appelants
    /// bloqués y tiennent tous les fils, un bloc posé dessus attend (mesuré le 26/11 : une échéance de
    /// 1 s servie après 22 à 27 s dans la suite de tests). Une file à soi obtient toujours un fil,
    /// donc l'attente ne peut ni s'interbloquer avec elle-même ni être affamée par les autres.
    /// - `capturerStderr: false` : stderr part vers /dev/null, un tube de moins.
    public static func executerBloquant(
        executable: URL,
        arguments: [String],
        environnement: [String: String],
        delai: TimeInterval,
        graceLecture: TimeInterval = 1.5,
        capturerStderr: Bool = true,
        entree: Data? = nil
    ) -> Result<SortieProcessus, Error> {
        let execution = ExecutionBornee()
        let boite = BoiteResultat()
        let fin = DispatchSemaphore(value: 0)
        execution.lancer(
            executable: executable, arguments: arguments, environnement: environnement,
            delai: delai, graceLecture: graceLecture, capturerStderr: capturerStderr,
            entree: entree,
            fini: { boite.poser($0); fin.signal() })
        // Garde-fou au-delà du chemin normal (délai → SIGTERM → SIGKILL à 2 s → grâce de lecture).
        if fin.wait(timeout: .now() + delai + graceLecture + 5) == .timedOut {
            execution.interrompre(.delai)
            return .failure(ErreurProcessus.delai(delai))
        }
        return boite.resultat ?? .failure(ErreurProcessus.delai(delai))
    }
}

/// Résultat posé par la fin d'une exécution, relu par l'appelant bloqué.
private final class BoiteResultat: @unchecked Sendable {
    private let verrou = NSLock()
    private var r: Result<SortieProcessus, Error>?
    func poser(_ v: Result<SortieProcessus, Error>) { verrou.lock(); if r == nil { r = v }; verrou.unlock() }
    var resultat: Result<SortieProcessus, Error>? { verrou.lock(); defer { verrou.unlock() }; return r }
}

// MARK: - Mécanique interne

/// Tampon d'octets protégé par verrou, rempli par le `readabilityHandler` d'un tube.
private final class TamponLecture: @unchecked Sendable {
    private let verrou = NSLock()
    private var octets = Data()
    private var ferme = false

    func ajouter(_ d: Data) { verrou.lock(); octets.append(d); verrou.unlock() }
    func contenu() -> Data { verrou.lock(); defer { verrou.unlock() }; return octets }

    /// Vrai une seule fois : la première fin de flux. Garde-fou contre un second événement EOF.
    func marquerFerme() -> Bool {
        verrou.lock(); defer { verrou.unlock() }
        if ferme { return false }
        ferme = true
        return true
    }
}

/// Attente de N fins de flux, avec échéance. `NSCondition` plutôt que `DispatchGroup` : un
/// groupe détruit alors que des `enter` restent ouverts fait planter libdispatch, et c'est
/// précisément le cas d'un petit-fils qui tient un tube.
private final class FinsDeFlux: @unchecked Sendable {
    private let condition = NSCondition()
    private var restantes: Int

    init(_ n: Int) { restantes = n }

    func signaler() {
        condition.lock(); restantes -= 1; condition.broadcast(); condition.unlock()
    }

    func attendre(jusqu echeance: Date) {
        condition.lock()
        while restantes > 0, condition.wait(until: echeance) {}
        condition.unlock()
    }
}

private final class ExecutionBornee: @unchecked Sendable {
    enum Interruption { case delai, annulation }

    // Deux files séries À CETTE EXÉCUTION, jamais `DispatchQueue.global()`. Une file créée cible la file
    // racine « surengagée » de libdispatch : elle obtient un fil même quand tous ceux de la file globale
    // sont tenus par des appels bloquants (Keychain, `DispatchSemaphore`, `Thread.sleep`). Sur la file
    // globale, l'échéance d'un fils de 1 s n'a été servie qu'après 22 à 27 s (suite de tests du 26/11, mesuré
    // par traces) : le fils restait vivant, et l'app attendait. Deux files et non une : la grâce de lecture
    // BLOQUE son fil jusqu'à `graceLecture`, elle ne doit jamais retarder une échéance.
    /// Échéance (`delai`) puis escalade SIGKILL à 2 s : des blocs courts, qui ne bloquent jamais.
    private let fileEcheances = DispatchQueue(label: "processus-borne.echeance", qos: .userInitiated)
    /// Grâce de lecture après la mort du fils : attend la fin des flux, au plus `graceLecture`.
    private let fileGrace = DispatchQueue(label: "processus-borne.grace-lecture", qos: .userInitiated)
    /// Écriture de `entree` : bloque tant que le fils ne lit pas et que le tube est plein, au plus jusqu'à sa mort.
    private lazy var fileEntree = DispatchQueue(label: "processus-borne.entree", qos: .userInitiated)

    private let verrou = NSLock()
    private let process = Process()
    private var interruption: Interruption?
    private var termine = false
    private var delaiSecondes: TimeInterval = 0

    func lancer(
        executable: URL, arguments: [String], environnement: [String: String],
        delai: TimeInterval, graceLecture: TimeInterval, capturerStderr: Bool, entree: Data?,
        fini: @escaping @Sendable (Result<SortieProcessus, Error>) -> Void
    ) {
        if consulterInterruption() == .annulation {
            fini(.failure(CancellationError()))
            return
        }
        delaiSecondes = delai

        process.executableURL = executable
        process.arguments = arguments
        process.environment = environnement
        let tubeEntree: Pipe? = entree == nil ? nil : Pipe()
        // Un fils mort sans avoir lu rend une erreur d'écriture, jamais le SIGPIPE qui tuerait l'app.
        if let tubeEntree { _ = fcntl(tubeEntree.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) }
        process.standardInput = tubeEntree ?? FileHandle.nullDevice
        let tubeOut = Pipe()
        let tubeErr: Pipe? = capturerStderr ? Pipe() : nil
        process.standardOutput = tubeOut
        process.standardError = tubeErr ?? FileHandle.nullDevice

        let out = TamponLecture(), err = TamponLecture()
        let fins = FinsDeFlux(tubeErr == nil ? 1 : 2)
        brancher(tubeOut, sur: out, fins: fins)
        if let tubeErr { brancher(tubeErr, sur: err, fins: fins) }

        process.terminationHandler = { [self] proc in
            // Dès la mort du fils plus aucune interruption n'est acceptée : un délai qui
            // expirerait pendant la grâce de lecture ne doit pas transformer une réussite en échec.
            marquerTermine()
            // Hors de la file du handler : l'attente de lecture peut durer jusqu'à la grâce. Sur SA file : la
            // fin de l'appel ne dépend d'aucun fil de la file globale (cf `fileGrace`).
            fileGrace.async { [self] in
                fins.attendre(jusqu: Date().addingTimeInterval(graceLecture))
                tubeOut.fileHandleForReading.readabilityHandler = nil
                tubeErr?.fileHandleForReading.readabilityHandler = nil
                try? tubeOut.fileHandleForReading.close()
                try? tubeErr?.fileHandleForReading.close()
                let raison = cloturer()
                // Rompt le cycle ExecutionBornee → process → terminationHandler → ExecutionBornee :
                // sans cela chaque appel laisserait un Process et ses descripteurs vivants.
                proc.terminationHandler = nil
                switch raison {
                case .delai: fini(.failure(ErreurProcessus.delai(delaiSecondes)))
                case .annulation: fini(.failure(CancellationError()))
                case nil:
                    fini(.success(SortieProcessus(
                        statut: proc.terminationStatus, stdout: out.contenu(), stderr: err.contenu())))
                }
            }
        }

        do {
            try process.run()
        } catch {
            // Lancement raté (fork refusé…) : le handler ne viendra jamais. Rompre le cycle et fermer
            // les DEUX bouts des tubes, sinon chaque échec laisse un Process et des descripteurs
            // (revue du 06/11 : un échec se réessaie toutes les 5 s par clé).
            process.terminationHandler = nil
            tubeOut.fileHandleForReading.readabilityHandler = nil
            tubeErr?.fileHandleForReading.readabilityHandler = nil
            try? tubeOut.fileHandleForReading.close()
            try? tubeErr?.fileHandleForReading.close()
            try? tubeOut.fileHandleForWriting.close()
            try? tubeErr?.fileHandleForWriting.close()
            try? tubeEntree?.fileHandleForReading.close()
            try? tubeEntree?.fileHandleForWriting.close()
            fini(.failure(ErreurProcessus.lancement(error.localizedDescription)))
            return
        }

        if let tubeEntree, let entree {
            // Le bout du fils ne reste pas ouvert ici : l'écriture vers un fils mort attendrait pour toujours.
            try? tubeEntree.fileHandleForReading.close()
            let ecriture = tubeEntree.fileHandleForWriting
            fileEntree.async {
                try? ecriture.write(contentsOf: entree)
                try? ecriture.close()   // la fin de l'entrée : sans elle, le fils attendrait la suite
            }
        }

        // Une annulation arrivée entre le test initial et `run()` n'a rien pu terminer : on la rattrape.
        if consulterInterruption() != nil { terminer() }

        fileEcheances.asyncAfter(deadline: .now() + delai) { [self] in
            interrompre(.delai)
        }
    }

    func interrompre(_ raison: Interruption) {
        verrou.lock()
        if termine || interruption != nil { verrou.unlock(); return }
        interruption = raison
        verrou.unlock()
        terminer()
    }

    // MARK: privé

    private func brancher(_ tube: Pipe, sur tampon: TamponLecture, fins: FinsDeFlux) {
        tube.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty {
                h.readabilityHandler = nil
                if tampon.marquerFerme() { fins.signaler() }
            } else {
                tampon.ajouter(d)
            }
        }
    }

    private func consulterInterruption() -> Interruption? {
        verrou.lock(); defer { verrou.unlock() }
        return interruption
    }

    private func marquerTermine() {
        verrou.lock(); termine = true; verrou.unlock()
    }

    private func cloturer() -> Interruption? {
        verrou.lock(); defer { verrou.unlock() }
        return interruption
    }

    /// SIGTERM, puis SIGKILL deux secondes plus tard si le fils s'obstine.
    private func terminer() {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        fileEcheances.asyncAfter(deadline: .now() + 2) { [process] in
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }
}
