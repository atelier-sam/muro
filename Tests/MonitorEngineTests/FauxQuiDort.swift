import Foundation

// Banc partagé : un faux exécutable qui DORT, et un observateur de sa vie sur un fil à lui.
//
// POURQUOI (26/11) : trois tests de délai (`OuvrirSessionClientTests`, `RepriseClientTests`) chronométraient
// l'APPEL entier (« < 6 s », « < 10 s » pour un délai de 1 s) et rougissaient dans la suite complète
// (12,5 s) alors que le fils, lui, devait mourir à 1 s. Deux causes, mesurées : la REPRISE du test après son `await`
// attendait un fil du pool coopératif, tenu par d'autres tests (cf `HorsPool`) ; et l'échéance elle-même, posée sur
// `DispatchQueue.global()`, attendait un fil de cette file saturée (22 à 27 s : défaut de `ProcessusBorne`, corrigé,
// cf `ProcessusBorneEcheanceTests`). Un chronomètre sur l'appel mesurait donc le pool, pas l'échéance. Ce qu'on veut
// prouver est que le client TUE le fils à l'échéance au lieu de le laisser dormir : on le constate sur le fils
// lui-même, par un fil à nous (ni pool, ni GCD) qui sonde son pid (`kill(pid, 0)`) et date sa mort sur l'horloge
// monotone.
//
// Le faux dort `secondes` (30 par défaut, jamais sans borne) : un client qui ne terminerait pas son fils
// ferait vivre celui-ci 30 s, et une vie observée sous 10 s distingue « tué à l'échéance » de « pas tué ».
final class FauxQuiDort: @unchecked Sendable {
    let executable: URL
    private let fichierPid: URL
    private let secondes: Int
    private let condition = NSCondition()
    private var pid: pid_t?
    private var nee: UInt64?
    private var mort: UInt64?
    private var arretDemande = false

    /// `nom` : le faux se range dans le dossier du décor sous ce nom (deux faux d'un même décor, deux noms).
    /// `ignorerSigterm` : le faux ignore SIGTERM (un service obstiné) ; seul SIGKILL le tue. Le piège est posé AVANT
    /// l'écriture du pid : un pid observé garantit que SIGTERM sera bien ignoré.
    init(decor: Decor, secondes: Int = 30, nom: String = "dort", ignorerSigterm: Bool = false) throws {
        self.secondes = secondes
        fichierPid = decor.dossier.appendingPathComponent("\(nom).pid")
        // `exec` : le shell devient `sleep` SOUS LE MÊME PID. Pas de shell intermédiaire, donc pas de petit-fils
        // qui survive à la terminaison du fils. Une disposition « ignoré » traverse `exec` : le `sleep` l'hérite.
        let piege = ignorerSigterm ? "trap '' TERM\n" : ""
        executable = try decor.faux("\(piege)echo $$ > '\(fichierPid.path)'\nexec /bin/sleep \(secondes)", nom: nom)
        let observateur = Thread { [self] in observer() }
        observateur.start()
    }

    private static func maintenantNs() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    /// Fil d'observation : attend le pid écrit par le faux, puis sonde sa vie jusqu'à sa mort. Borné : le faux
    /// meurt de lui-même au bout de `secondes`, et l'observateur n'attend pas plus de 20 s de plus.
    private func observer() {
        let plafond = Self.maintenantNs() + UInt64(secondes + 20) * 1_000_000_000
        while Self.maintenantNs() < plafond {
            condition.lock()
            let stop = arretDemande
            let connu = pid
            condition.unlock()
            if stop { return }
            if let connu {
                if kill(connu, 0) != 0 {
                    condition.lock(); mort = Self.maintenantNs(); condition.broadcast(); condition.unlock()
                    return
                }
            } else if let texte = try? String(contentsOf: fichierPid, encoding: .utf8),
                      let lu = Int32(texte.trimmingCharacters(in: .whitespacesAndNewlines)) {
                condition.lock(); pid = lu; nee = Self.maintenantNs(); condition.unlock()
            }
            usleep(5_000)
        }
    }

    /// Synchrone à dessein : le verrou ne se prend pas depuis un contexte `async`.
    private func naissanceEtMort() -> (UInt64, UInt64)? {
        condition.lock(); defer { condition.unlock() }
        if let nee, let mort { return (nee, mort) }
        return nil
    }

    /// Le pid du faux, une fois qu'il l'a écrit.
    var pidObserve: pid_t? { condition.lock(); defer { condition.unlock() }; return pid }

    /// Le fils est mort MAINTENANT (sondé à l'instant, pas lu sur l'observateur).
    var estMort: Bool {
        guard let p = pidObserve else { return false }
        return kill(p, 0) != 0
    }

    /// Attend, au plus `attente` s et SANS bloquer un fil du pool, que le faux ait écrit son pid (donc qu'il tourne et,
    /// s'il ignore SIGTERM, que son piège soit posé).
    func attendreNaissance(attente: TimeInterval = 5) async -> Bool {
        let limite = Self.maintenantNs() + UInt64(attente * 1_000_000_000)
        while pidObserve == nil {
            if Self.maintenantNs() >= limite { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    /// Secondes vécues entre l'apparition de son pid et sa mort. Attend la mort au plus `attente` s, SANS bloquer
    /// un fil du pool. `nil` : le fils vit encore (ou n'a jamais écrit son pid).
    func dureeDeVie(attente: TimeInterval = 5) async -> TimeInterval? {
        let limite = Self.maintenantNs() + UInt64(attente * 1_000_000_000)
        while true {
            if let (n, m) = naissanceEtMort() { return Double(m - n) / 1_000_000_000 }
            if Self.maintenantNs() >= limite { return nil }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Fin de test : l'observateur s'arrête, et le fils, s'il vivait encore, est tué par SON pid (jamais par un motif).
    func arreter() {
        condition.lock()
        arretDemande = true
        let aTuer = (mort == nil) ? pid : nil
        condition.unlock()
        if let aTuer, kill(aTuer, 0) == 0 { kill(aTuer, SIGKILL) }
    }
}
