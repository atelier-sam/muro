// ProcessusService.swift
//
// Un processus de LONGUE durée parlé en lignes (stdin / stdout), primitive du CŒUR : la boîte WebAssembly des plugins
// (`HoteBoite`), la musique MediaRemote (`SourceMediaRemote`) et le service de recherche d'une unité de l'atelier s'en
// servent (décision « unités en modules » du 30/11, phase P1 ; `package` depuis le lot L7, 17/12, pour que cette unité
// vive dans son module privé). Sans changement de comportement.

import Foundation

/// Un service vivant (le service de recherche d'une unité, l'hôte de la boîte WebAssembly) : stdin écrit ligne par
/// ligne, stdout découpé en lignes, stderr drainé (sa dernière ligne sert de raison). Les événements partent
/// dans l'ORDRE, d'une file série ; la fin part après la dernière ligne de stdout et de stderr (EOF des deux :
/// la raison d'un plantage est lue), ou 1 s après la mort si un petit-fils tient un tube.
///
/// Deux façons d'écrire, à ne JAMAIS mêler sur un même service : `ecrire` (une petite ligne, tout de suite, faux
/// si le tube est plein : le service de recherche) et `ecrireEnFile` (une ligne de n'importe quelle taille, en file, qui
/// attend que le lecteur vide le tube : la boîte, dont une réponse HTTP pèse jusqu'à 1,4 Mo en base64).
public final class ProcessusService: @unchecked Sendable {
    public enum Evenement: Sendable {
        case ligne(Data)
        case fin(statut: Int32, stderr: String?)
    }

    private let process = Process()
    private let entree = Pipe()
    private let sortie = Pipe()
    private let erreurs = Pipe()
    private let file: DispatchQueue
    /// Les écritures en file (`ecrireEnFile`) : série, une ligne entière après l'autre.
    private let fileEcriture: DispatchQueue
    private let verrou = NSLock()
    private let evenement: @Sendable (Evenement) -> Void
    // Protégés par `verrou`.
    private var tampon = Data()
    /// Au-delà, une ligne sans fin est jetée (cf `decouper`).
    static let ligneMax = 16 * 1_048_576
    private var derniereErreur: String?
    private var entreeFermee = false
    // Touchés seulement depuis `file`.
    private var sortieFermee = false
    private var erreursFermees = false
    private var statut: Int32?
    private var finDite = false

    public var pid: Int32 { process.processIdentifier }

    public init(executable: URL, arguments: [String], environnement: [String: String],
         etiquette: String = "processus.service.evenements",
         evenement: @escaping @Sendable (Evenement) -> Void) throws {
        self.evenement = evenement
        file = DispatchQueue(label: etiquette)
        fileEcriture = DispatchQueue(label: etiquette + ".ecriture")
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environnement
        process.standardInput = entree
        process.standardOutput = sortie
        process.standardError = erreurs
        // Écrire dans un tube dont le lecteur est mort enverrait SIGPIPE, qui tue l'APP entière.
        // Avec F_SETNOSIGPIPE, l'écriture échoue (EPIPE) et `ecrire` rend faux.
        _ = fcntl(entree.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        // Et NON BLOQUANT : un service qui ne lit plus stdin (ou une requête plus grosse que le tube)
        // bloquerait `ecrire` dans l'acteur et sous `verrou`, donc l'échéance ET l'arrêt. Tube plein =
        // EAGAIN = `ecrire` rend faux = voie tuée avec sa raison.
        let fd = entree.fileHandleForWriting.fileDescriptor
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        // Les gestionnaires tiennent `self` FORTEMENT jusqu'à la fin dite (`direFinSiPret` les retire) :
        // la voie lâche son service dès qu'elle le tue, mais la fin doit encore partir, sinon le flux
        // ne se termine jamais et sa tâche de lecture reste suspendue pour toujours.
        sortie.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty {
                h.readabilityHandler = nil
                self.file.async { self.sortieFermee = true; self.direFinSiPret() }
                return
            }
            let lignes = self.decouper(d)
            self.file.async { for l in lignes { self.evenement(.ligne(l)) } }
        }
        erreurs.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty {
                h.readabilityHandler = nil
                self.file.async { self.erreursFermees = true; self.direFinSiPret() }
                return
            }
            self.noterErreur(d)
        }
        process.terminationHandler = { proc in
            let code = proc.terminationStatus
            proc.terminationHandler = nil
            self.file.async { self.statut = code; self.direFinSiPret() }
            self.file.asyncAfter(deadline: .now() + 1) {
                self.sortieFermee = true; self.erreursFermees = true; self.direFinSiPret()
            }
        }
        do {
            try process.run()
        } catch {
            // Rompt les cycles gestionnaire → self posés plus haut : rien ne les retirerait sinon.
            sortie.fileHandleForReading.readabilityHandler = nil
            erreurs.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            throw error
        }
    }

    /// Faux si stdin est fermé ou le service mort.
    public func ecrire(_ d: Data) -> Bool {
        verrou.lock(); defer { verrou.unlock() }
        guard !entreeFermee, process.isRunning else { return false }
        // `write(2)` direct : `FileHandle.write(contentsOf:)` RÉESSAIE sur EAGAIN (mesuré : 30 s bloqué contre
        // un service qui ne lit plus, malgré O_NONBLOCK). Ici, tube plein = faux tout de suite.
        let fd = entree.fileHandleForWriting.fileDescriptor
        return d.withUnsafeBytes { (octets: UnsafeRawBufferPointer) -> Bool in
            guard var p = octets.baseAddress else { return true }
            var reste = octets.count
            while reste > 0 {
                let n = Darwin.write(fd, p, reste)
                if n > 0 {
                    p += n; reste -= n
                } else if n < 0, errno == EINTR {
                    continue
                } else {
                    return false   // EAGAIN (tube plein), EPIPE (lecteur mort), autre
                }
            }
            return true
        }
    }

    /// Met `d` en file : il part entier, après les lignes déjà en file, sans jamais se mêler à elles. Si le lecteur ne
    /// vide pas le tube en `echeance` (ou si l'entrée est fermée, le service mort), `siEchec` est appelé (depuis la file
    /// d'écriture) et le reste de la ligne n'est pas écrit. L'appel rend tout de suite : l'ordre des appels est
    /// l'ordre des lignes.
    func ecrireEnFile(_ d: Data, echeance: TimeInterval, siEchec: @escaping @Sendable () -> Void) {
        fileEcriture.async {
            if !self.ecrireEntier(d, echeance: echeance) { siEchec() }
        }
    }

    /// Sur la file d'écriture seulement. Le verrou n'est tenu que le temps d'UN `write(2)` : `fermerEntree` (donc
    /// `tuer`) n'attend jamais qu'un lecteur lent vide le tube.
    private func ecrireEntier(_ d: Data, echeance: TimeInterval) -> Bool {
        let limite = Date().addingTimeInterval(echeance)
        let fd = entree.fileHandleForWriting.fileDescriptor
        var envoye = 0
        while envoye < d.count {
            verrou.lock()
            guard !entreeFermee, process.isRunning else { verrou.unlock(); return false }
            let n = d.withUnsafeBytes { (o: UnsafeRawBufferPointer) -> Int in
                guard let base = o.baseAddress else { return 0 }
                return Darwin.write(fd, base + envoye, o.count - envoye)
            }
            let code = errno
            verrou.unlock()
            if n > 0 { envoye += n; continue }
            if n < 0, code == EINTR { continue }
            guard n < 0, code == EAGAIN, Date() < limite else { return false }
            // Le tube est plein : attendre qu'il se vide, par tranches de 50 ms (l'entrée a pu être fermée entre-temps :
            // `poll` rend alors aussitôt et le tour suivant le voit sous le verrou).
            var attente = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            _ = poll(&attente, 1, 50)
        }
        return true
    }

    /// Fin de stdin APRÈS les lignes en file (`ecrireEnFile`, `quitter` compris), puis SIGTERM après 2 s et SIGKILL 2 s
    /// plus tard. Rend quand il est sorti.
    func arreterApresEcritures() async {
        await withCheckedContinuation { (suite: CheckedContinuation<Void, Never>) in
            fileEcriture.async {
                self.fermerEntree()
                suite.resume()
            }
        }
        await attendreSortie()
    }

    /// `quit`, fin de stdin, puis SIGTERM après 2 s et SIGKILL 2 s plus tard. Rend quand il est sorti.
    public func arreter(quitter: Data) async {
        _ = ecrire(quitter)
        fermerEntree()
        await attendreSortie()
    }

    private func attendreSortie() async {
        for _ in 0..<20 where process.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
        if process.isRunning { process.terminate() }
        for _ in 0..<20 where process.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
        if process.isRunning { kill(pid, SIGKILL) }
    }

    /// Sans attendre : fin de stdin, SIGTERM, SIGKILL 2 s plus tard s'il s'obstine.
    public func tuer() {
        fermerEntree()
        guard process.isRunning else { return }
        process.terminate()
        let pid = pid, process = process
        // Sur la file du service (série, à lui), jamais `DispatchQueue.global()` : partagée, elle peut être tenue
        // en entier par d'autres appels bloquants, et un service qui ignore SIGTERM resterait vivant bien au-delà
        // des 2 s (cf `ProcessusBorne`, mesuré le 26/11).
        file.asyncAfter(deadline: .now() + 2) {
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    private func direFinSiPret() {
        guard !finDite, sortieFermee, erreursFermees, let statut else { return }
        finDite = true
        sortie.fileHandleForReading.readabilityHandler = nil
        erreurs.fileHandleForReading.readabilityHandler = nil
        fermerEntree()
        try? sortie.fileHandleForReading.close()
        try? erreurs.fileHandleForReading.close()
        evenement(.fin(statut: statut, stderr: erreurFinale()))
    }

    private func fermerEntree() {
        verrou.lock(); defer { verrou.unlock() }
        guard !entreeFermee else { return }
        entreeFermee = true
        try? entree.fileHandleForWriting.close()
    }

    /// Lignes complètes reçues (la fin d'une ligne coupée attend le morceau suivant).
    private func decouper(_ d: Data) -> [Data] {
        verrou.lock(); defer { verrou.unlock() }
        tampon.append(d)
        var lignes: [Data] = []
        while let i = tampon.firstIndex(of: 0x0A) {
            let ligne = tampon[tampon.startIndex..<i]
            if !ligne.isEmpty { lignes.append(Data(ligne)) }
            tampon.removeSubrange(tampon.startIndex...i)
        }
        // Une « ligne » sans fin ne doit pas grossir la mémoire de l'app sans borne (une réponse réelle de
        // 60 résultats pèse quelques dizaines de Ko) : jetée, et rendue comme une ligne illisible, ce qui
        // tue la voie avec sa raison.
        if tampon.count > Self.ligneMax {
            tampon.removeAll()
            lignes.append(Data("ligne de plus de \(Self.ligneMax / 1_048_576) Mo".utf8))
        }
        return lignes
    }

    private func noterErreur(_ d: Data) {
        let texte = String(decoding: d, as: UTF8.self)
        let ligne = texte.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
        guard let ligne else { return }
        verrou.lock(); derniereErreur = ligne.count > 160 ? String(ligne.prefix(160)) + "…" : ligne; verrou.unlock()
    }

    private func erreurFinale() -> String? {
        verrou.lock(); defer { verrou.unlock() }
        return derniereErreur
    }
}
