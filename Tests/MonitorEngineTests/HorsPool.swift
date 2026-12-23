import Foundation

// Banc partagé : exécuter un appel BLOQUANT sans jamais bloquer un fil du pool coopératif de Swift.
//
// POURQUOI (26/11) : Swift Testing joue les ~1 400 tests de MonitorEngineTests EN MÊME TEMPS sur le pool
// coopératif (autant de fils que de cœurs : 10 sur ce Mac). Un test qui attend sur ce pool (trousseau
// système, `DispatchSemaphore`, `Thread.sleep`) lui prend un fil ; mesuré par `sample` dans la suite complète,
// six fils sur dix étaient tenus à plein temps par des tests du trousseau et des lectures du gestionnaire de secrets
// synchrones. Tout test `async` du reste de la suite attendait alors un fil pour REPRENDRE après son `await` :
// un fils mort à 1,0 s était constaté à 12 s. Un test qui doit attendre ou dormir le fait donc ici, sur un fil
// à lui, et rend le pool à ceux qui en ont besoin. Une mesure qui doit rester juste sous charge (sonder un
// pid, compter des tubes sur une fenêtre) se fait elle aussi sur ce fil : son pas ne dépend plus du pool.
enum HorsPool {

    /// Exécute `f` sur un fil à lui et rend son résultat. Le fil appelant (du pool) est libéré pendant l'attente.
    static func executer<T: Sendable>(_ f: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in
            Thread.detachNewThread { c.resume(returning: f()) }
        }
    }

    /// Exécute chaque tâche sur SON fil, toutes lancées d'un même geste (jamais l'une après l'autre par le pool :
    /// un pool saturé les ferait démarrer à des heures différentes, et deux tâches qui ne se chevauchent pas ne
    /// prouvent rien du parallélisme). Rend la main quand toutes ont fini.
    static func enParallele(_ taches: [@Sendable () -> Void]) async {
        await withCheckedContinuation { (fin: CheckedContinuation<Void, Never>) in
            let groupe = DispatchGroup()
            for tache in taches {
                groupe.enter()
                Thread.detachNewThread { tache(); groupe.leave() }
            }
            // Attendu par un fil à lui : ni le pool, ni `DispatchQueue.global()` (non surengagée, elle aussi
            // affamée quand d'autres tests y tiennent tous les fils : `notify(queue: .global())` reprenait tard).
            Thread.detachNewThread { groupe.wait(); fin.resume() }
        }
    }
}
