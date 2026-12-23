import Foundation

// Banc partagé : compter les TUBES que ce processus tient, sans se laisser tromper par les autres tests.
//
// POURQUOI des tubes identifiés et pas un compte de `/dev/fd` (16/11, lecteur de secrets ; 26/11, OuvrirSessionClient) :
// le compte portait sur TOUT le processus de test, et Swift Testing fait tourner les autres suites EN MÊME TEMPS
// (`.serialized` ne sérialise que sa propre suite). Dans la suite complète, le compte passait de 98 à 161
// descripteurs sans aucune fuite du code sous test ; seuls, les tests passaient. On regarde donc LES tubes :
// chaque bout a un identifiant noyau (`pipe_handle`) et connaît celui de son pair (`pipe_peerhandle`, 0 quand le
// pair est fermé).
// - Petit-fils vivant : fuite ⇔ un bout de CE processus est le pair du stdout d'un petit-fils. Exact.
// - Fils mort : fuite ⇔ des bouts orphelins (pair fermé) s'accumulent ici. Les autres suites n'en ont qu'un
//   instant (entre la mort de leur fils et leur fermeture), d'où le plancher sur une fenêtre.
// Les mesures ont chacune leur contrôle positif (une vraie fuite fabriquée rougit) : les épreuves du lecteur de secrets.
enum TubesDuProcessus {

    /// Un bout de tube : son identifiant noyau et celui de son pair (0 = pair fermé).
    struct BoutDeTube: Hashable { let fd: Int32; let moi: UInt64; let pair: UInt64 }

    /// Les bouts de tube ouverts par le processus `pid`.
    static func tubes(de pid: pid_t) -> [BoutDeTube] {
        let pas = MemoryLayout<proc_fdinfo>.stride
        let taille = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard taille > 0 else { return [] }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(taille) / pas + 64)
        let lu = fds.withUnsafeMutableBytes {
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
        }
        guard lu > 0 else { return [] }
        return fds.prefix(Int(lu) / pas).compactMap { fd -> BoutDeTube? in
            guard fd.proc_fdtype == UInt32(PROX_FDTYPE_PIPE) else { return nil }
            var info = pipe_fdinfo()
            let attendu = Int32(MemoryLayout<pipe_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDPIPEINFO, &info, attendu) == attendu else { return nil }
            return BoutDeTube(fd: fd.proc_fd, moi: info.pipeinfo.pipe_handle, pair: info.pipeinfo.pipe_peerhandle)
        }
    }

    /// Bouts de CE processus reliés au stdout d'un des `pids` (ce qu'un petit-fils vivant retiendrait).
    static func boutsReliesAuStdout(de pids: [pid_t]) -> Int {
        let pairsDesFils = Set(pids.flatMap { tubes(de: $0).filter { $0.fd == 1 }.map(\.pair) }).subtracting([0])
        return tubes(de: getpid()).filter { pairsDesFils.contains($0.moi) }.count
    }

    /// Le plus petit nombre de bouts orphelins (pair fermé) vu ici pendant `pendant` secondes.
    /// Bloque le fil appelant : depuis un test `async`, l'appeler par `HorsPool.executer`.
    static func plancherOrphelins(pendant: TimeInterval = 1.5) -> Int {
        var plancher = Int.max
        let fin = Date().addingTimeInterval(pendant)
        repeat {
            plancher = min(plancher, tubes(de: getpid()).filter { $0.pair == 0 }.count)
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < fin
        return plancher
    }
}
