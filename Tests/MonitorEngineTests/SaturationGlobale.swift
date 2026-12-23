import Foundation

// Banc partagé : tenir TOUS les fils de `DispatchQueue.global()`, pour prouver qu'un code n'en dépend pas.
//
// POURQUOI (26/11) : une échéance posée sur la file globale n'est servie que quand elle trouve un fil. Dans la suite
// complète, d'autres tests y tiennent leurs fils (trousseau, `DispatchSemaphore`, `Thread.sleep`) et des échéances de
// 1 s étaient servies après 22 à 27 s. Ce banc fabrique cette situation à volonté : des blocs qui dorment jusqu'à
// `relacher()` (ou 20 s : jamais sans borne) jusqu'à ce que le système n'en démarre plus un seul (le plateau).
//
// Il perturbe les autres tests le temps qu'il tient la file : à n'utiliser que dans une suite `.serialized`, et
// à relâcher dès la mesure faite.
final class SaturationGlobale: @unchecked Sendable {
    private let condition = NSCondition()
    private var demarres = 0
    private var libere = false
    private let blocs: Int

    init(blocs: Int = 600) { self.blocs = blocs }

    /// Rend le nombre de blocs que le système a réellement démarrés quand ce nombre ne bouge plus depuis
    /// 400 ms (le plateau : la file n'offre plus un seul fil). Synchrone et bloquant : à appeler hors pool
    /// (`HorsPool.executer`).
    func saturer() -> Int {
        for _ in 0..<blocs {
            DispatchQueue.global().async { [self] in
                condition.lock()
                demarres += 1
                let limite = Date().addingTimeInterval(20)
                while !libere, condition.wait(until: limite) {}
                condition.unlock()
            }
        }
        var dernier = -1
        var stableDepuis = Date()
        let borne = Date().addingTimeInterval(10)
        while Date() < borne {
            condition.lock(); let n = demarres; condition.unlock()
            if n != dernier { dernier = n; stableDepuis = Date() }
            else if Date().timeIntervalSince(stableDepuis) >= 0.4 { break }
            usleep(20_000)
        }
        return dernier
    }

    /// Rend les fils. Idempotent.
    func relacher() {
        condition.lock(); libere = true; condition.broadcast(); condition.unlock()
    }
}
