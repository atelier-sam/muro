import Testing
import Foundation
@testable import MonitorEngine

// Revue Codex du 04/11/2026 : « mass outage résolu » partait sans aucune mesure.
//
// Scénario : une panne massive est annoncée (verrou levé, 25 membres down). Au cycle suivant le Mac n'a plus
// de flux réseau : les 25 membres passent en DÉFAUT DE SONDE (ils sortent de `mesures`, n'atteignent jamais la
// machine à états), les 8 autres répondent OK. `confirmedDown` (qui ne contient que du MESURÉ) est vide ; la
// résolution partait sur Telegram, le verrou tombait, et les 25 restaient `down` dans le magasin.
//
// Règle : une sonde exclue reste INCONNUE, elle ne compte jamais comme rétablie. « Résolue » exige que CHAQUE
// membre ait été MESURÉ ok dans le cycle.

private func statuts(ok: [String] = [], pending: [String] = [], down: [String] = []) -> [String: String] {
    var d: [String: String] = [:]
    for i in ok { d[i] = "ok" }
    for i in pending { d[i] = "down_pending" }
    for i in down { d[i] = "down" }
    return d
}

private func panne(_ membres: [String]) -> PanneMassive {
    var p = PanneMassive()
    p.declarer(down: membres)
    return p
}

@Suite("Panne massive : sa résolution se mesure")
struct PanneMassiveIssueTests {

    /// LE TÉMOIN. Avec l'ancienne règle (`aucun down mesuré` ⇒ résolu) ce cas rendait `.resolue`.
    @Test("membres en défaut de sonde + les autres OK : PAS résolue, en attente")
    func defautDeSondeNEstPasUneReprise() {
        let p = panne(["a", "b", "c"])
        // a, b, c absents (défaut de sonde) ; d, e mesurés ok.
        #expect(p.issue(statuts: statuts(ok: ["d", "e"])) == .enAttente)
    }

    @Test("tous les membres mesurés ok : résolue")
    func tousOk() {
        #expect(panne(["a", "b", "c"]).issue(statuts: statuts(ok: ["a", "b", "c", "d"])) == .resolue)
    }

    /// Contrôle de l'axe fragile : UN seul membre non mesuré suffit à empêcher la résolution.
    @Test("un seul membre non mesuré sur trente : toujours en attente")
    func unSeulManquant() {
        let ids = (0..<30).map { "s\($0)" }
        let p = panne(ids)
        #expect(p.issue(statuts: statuts(ok: Array(ids.dropLast()))) == .enAttente)
        #expect(p.issue(statuts: statuts(ok: ids)) == .resolue)
    }

    @Test("un membre revenu en « down_pending » n'est pas rétabli")
    func membreEnAttenteDeConfirmation() {
        #expect(panne(["a", "b"]).issue(statuts: statuts(ok: ["a"], pending: ["b"])) == .enAttente)
    }

    @Test("un down confirmé (membre ou non) : partielle, comme avant")
    func partielle() {
        #expect(panne(["a", "b"]).issue(statuts: statuts(ok: ["a"], down: ["b"])) == .partielle)
        #expect(panne(["a"]).issue(statuts: statuts(ok: ["a"], down: ["z"])) == .partielle)
    }

    @Test("un down confirmé gagne sur les membres non mesurés")
    func partielleGagne() {
        #expect(panne(["a", "b"]).issue(statuts: statuts(down: ["z"])) == .partielle)
    }

    @Test("pas de panne massive en cours : aucune issue")
    func pasDeVerrou() {
        #expect(PanneMassive().issue(statuts: statuts(ok: ["a"])) == nil)
        var p = panne(["a"])
        p.cloturer()
        #expect(p.issue(statuts: statuts(down: ["a"])) == nil)
    }

    @Test("verrou levé sans aucun membre connu : rien à attendre, résolue (compatible avec l'ancien test)")
    func sansMembre() {
        var p = PanneMassive()
        p.declarer(down: [])
        #expect(p.active)
        #expect(p.issue(statuts: statuts(ok: ["a"])) == .resolue)
        #expect(p.issue(statuts: [:]) == .resolue)
    }

    /// Propriété sur 500 cycles aléatoires : `.resolue` ⇔ chaque membre est ok et rien n'est down ; un statut
    /// retiré (sonde passée en défaut) ne peut JAMAIS faire passer d'`enAttente` à `resolue`.
    @Test("500 cycles aléatoires : résolue exactement quand tous les membres sont mesurés ok et rien n'est down")
    func propriete() {
        var rng = Generateur(graine: 0xC0DE)
        let tous = (0..<12).map { "s\($0)" }
        for _ in 0..<500 {
            let membres = tous.filter { _ in rng.suivant() % 3 != 0 }
            var st: [String: String] = [:]
            for id in tous {
                switch rng.suivant() % 5 {
                case 0: break                       // défaut de sonde : absent
                case 1: st[id] = "down_pending"
                case 2: st[id] = "down"
                default: st[id] = "ok"
                }
            }
            let p = panne(membres)
            let attendu: PanneMassive.Issue =
                st.values.contains("down") ? .partielle
                : (membres.allSatisfy { st[$0] == "ok" } ? .resolue : .enAttente)
            #expect(p.issue(statuts: st) == attendu)

            // Monotonie : retirer un statut ok (le service passe en défaut) ne rend jamais « résolue ».
            if p.issue(statuts: st) != .resolue, let id = st.first(where: { $0.value == "ok" })?.key {
                var moins = st; moins[id] = nil
                #expect(p.issue(statuts: moins) != .resolue)
            }
        }
    }
}

@Suite("Panne massive : membres, élagage, alerting par service")
struct PanneMassiveEtatTests {

    @Test("les membres se cumulent d'un cycle de déclaration à l'autre")
    func cumul() {
        var p = PanneMassive()
        p.declarer(down: ["a", "b"])
        p.declarer(down: ["b", "c"])
        #expect(p.membres == ["a", "b", "c"])
        // Un service qui tombe pendant la panne doit, lui aussi, être mesuré ok avant la résolution.
        #expect(p.issue(statuts: statuts(ok: ["a", "b"])) == .enAttente)
    }

    @Test("élagage : un membre qui n'est plus sondé ne garde pas la panne ouverte")
    func elagage() {
        var p = panne(["a", "b", "retire"])
        p.elaguer(sondes: ["a", "b", "c"])
        #expect(p.membres == ["a", "b"])
        #expect(p.issue(statuts: statuts(ok: ["a", "b"])) == .resolue)
    }

    @Test("élagage : un membre sondé mais en défaut RESTE membre (il n'est pas retiré, il est inconnu)")
    func elagageNeRetirePasLesDefauts() {
        var p = panne(["a", "b"])
        // Le lot sonde a ET b ; b est en défaut. L'élagage se fait sur le lot complet, défauts compris.
        p.elaguer(sondes: ["a", "b", "c"])
        #expect(p.membres == ["a", "b"])
        #expect(p.issue(statuts: statuts(ok: ["a", "c"])) == .enAttente)
    }

    @Test("clôture : verrou levé, membres vidés, la panne suivante repart de zéro")
    func cloture() {
        var p = panne(["a", "b"])
        p.cloturer()
        #expect(!p.active)
        #expect(p.membres.isEmpty)
        p.declarer(down: ["x"])
        #expect(p.membres == ["x"])
    }

    @Test("en attente : la reprise d'un membre n'est pas dite à part, celle d'un autre service l'est")
    func alerteParService() {
        let p = panne(["a", "b"])
        #expect(!p.alerteParService("a", issue: .enAttente))
        #expect(p.alerteParService("autre", issue: .enAttente))
    }

    @Test("hors « en attente » tout passe comme avant")
    func alerteParServiceHorsAttente() {
        let p = panne(["a"])
        #expect(p.alerteParService("a", issue: nil))
        #expect(p.alerteParService("a", issue: .resolue))
        #expect(p.alerteParService("a", issue: .partielle))
    }
}

/// Générateur déterministe (xorshift) : un échec se rejoue.
private struct Generateur {
    var etat: UInt64
    init(graine: UInt64) { etat = graine | 1 }
    mutating func suivant() -> UInt64 {
        etat ^= etat << 13; etat ^= etat >> 7; etat ^= etat << 17
        return etat
    }
}
