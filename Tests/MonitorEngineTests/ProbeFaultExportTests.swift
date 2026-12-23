import Testing
import Foundation
@testable import MonitorEngine

// Ce que le moteur ÉCRIT dans `services.json` pour que le mur dise juste (revue Codex du 04/11/2026) :
//   • `system.probe_fault_ids` : QUELS services n'ont pas pu être sondés. Sans cela le mur passait TOUS les
//     « en panne » en ambre dès qu'une seule sonde était en défaut, et masquait un vrai 503.
//   • `system.probe_fault_relaunch` : POURQUOI l'app se relancera ou non. Le mur ne voit ni le réglage, ni la
//     sentinelle launchd, ni l'horodatage de la dernière sortie : il ne peut pas le déduire, donc il ne doit
//     pas promettre « elle va se relancer » sur une simple supposition.
//
// Les NOMS DE CLÉS et les VALEURS sont un contrat avec le mur : ils sont épinglés ici par des littéraux, et
// du côté mur par `FluxNonFiableTests` (les deux cibles de test ne se voient pas).

private let maintenant = Date(timeIntervalSince1970: 2_000_000_000)

private func sortie(il_y_a secondes: TimeInterval) -> Date {
    maintenant.addingTimeInterval(-secondes)
}

private func raison(total: Bool = true, reglage: Bool = true, pause: Bool = false,
                    derniere: Date? = nil) -> ProbeFaultRelaunch.Raison {
    Backend.raisonDeRelance(defautTotal: total, reglageActif: reglage, pauseLaunchd: pause,
                            derniereSortie: derniere, maintenant: maintenant)
}

@Suite("Relance : la raison écrite pour le mur")
struct RaisonDeRelanceTests {

    @Test("tout est réuni : la relance est prévue")
    func prevue() {
        #expect(raison() == .prevue)
        #expect(raison(derniere: sortie(il_y_a: 7 * 3600)) == .prevue)
    }

    @Test("réglage coupé : « coupee »")
    func coupee() {
        #expect(raison(reglage: false) == .coupee)
    }

    @Test("launchd en pause : « en_pause »")
    func enPause() {
        #expect(raison(pause: true) == .enPause)
    }

    @Test("sortie il y a moins de 6 h : « trop_recente », borne STRICTE comme la décision")
    func tropRecente() {
        #expect(raison(derniere: sortie(il_y_a: 60)) == .tropRecente)
        #expect(raison(derniere: sortie(il_y_a: 5 * 3600 + 3599)) == .tropRecente)
        #expect(raison(derniere: sortie(il_y_a: 6 * 3600)) == .tropRecente)          // 6 h pile : pas assez
        #expect(raison(derniere: sortie(il_y_a: 6 * 3600 + 1)) == .prevue)
    }

    @Test("un horodatage dans le futur compte comme récent")
    func futur() {
        #expect(raison(derniere: maintenant.addingTimeInterval(3600)) == .tropRecente)
    }

    /// Un défaut PARTIEL n'arme jamais la relance (elle exige que TOUTES les sondes à session réseau soient
    /// en défaut) : promettre une relance serait faux, quel que soit le reste.
    @Test("défaut partiel : « partielle », même quand tout le reste autoriserait la relance")
    func partielle() {
        #expect(raison(total: false) == .partielle)
        #expect(raison(total: false, reglage: false, pause: true, derniere: sortie(il_y_a: 60)) == .partielle)
    }

    @Test("priorité : partielle > coupee > en_pause > trop_recente")
    func priorite() {
        let recente = sortie(il_y_a: 60)
        #expect(raison(reglage: false, pause: true, derniere: recente) == .coupee)
        #expect(raison(reglage: true, pause: true, derniere: recente) == .enPause)
        #expect(raison(reglage: true, pause: false, derniere: recente) == .tropRecente)
    }

    /// LE LIEN AVEC LA DÉCISION. `.prevue` doit dire EXACTEMENT « la sortie aura lieu si le défaut dure » :
    /// total ∧ permise ∧ délai écoulé (le compteur de cycles ne fait qu'attendre). Si la décision change et
    /// que la raison ne suit pas, le mur promettrait une relance qui ne vient pas (ou l'inverse).
    @Test("« prevue » ⇔ défaut total ∧ relance permise ∧ délai écoulé, sur toutes les combinaisons")
    func coherenceAvecLaDecision() {
        let dernieres: [Date?] = [nil, sortie(il_y_a: 60), sortie(il_y_a: 6 * 3600),
                                  sortie(il_y_a: 6 * 3600 + 1), maintenant.addingTimeInterval(10)]
        var combinaisons = 0
        for total in [true, false] {
            for reglage in [true, false] {
                for pause in [true, false] {
                    for derniere in dernieres {
                        let r = raison(total: total, reglage: reglage, pause: pause, derniere: derniere)
                        let sortirait = total
                            && ProbeFaultRelaunch.permise(reglageActif: reglage, pauseLaunchd: pause)
                            && Backend.doitSeRelancer(cyclesTotaux: Backend.cyclesTotauxPourRelancer,
                                                      derniereSortie: derniere, maintenant: maintenant)
                        #expect((r == .prevue) == sortirait,
                                "total=\(total) reglage=\(reglage) pause=\(pause) derniere=\(String(describing: derniere))")
                        combinaisons += 1
                    }
                }
            }
        }
        #expect(combinaisons == 40)
    }

    @Test("les valeurs écrites dans le fichier, mot pour mot (contrat avec le mur)")
    func valeursBrutes() {
        #expect(ProbeFaultRelaunch.Raison.prevue.rawValue == "prevue")
        #expect(ProbeFaultRelaunch.Raison.coupee.rawValue == "coupee")
        #expect(ProbeFaultRelaunch.Raison.enPause.rawValue == "en_pause")
        #expect(ProbeFaultRelaunch.Raison.tropRecente.rawValue == "trop_recente")
        #expect(ProbeFaultRelaunch.Raison.partielle.rawValue == "partielle")
        #expect(ProbeFaultRelaunch.Raison.allCases.count == 5)
    }
}

@Suite("Bloc system : identifiants en défaut et raison de relance")
struct BlocSystemExportTests {

    private func bloc(ids: [String] = [], raison: ProbeFaultRelaunch.Raison? = nil,
                      probeFault: Int = 0) -> [String: Any] {
        Backend.systemBlock(pollIntervalSeconds: 30, flapThreshold: 2, stableCycles: 0,
                            configAgeSeconds: 5, totalServices: 33, macAsleep: false,
                            monitorBlind: false, probeFault: probeFault, probesSuspect: false,
                            probeFaultIds: ids, probeFaultRelaunch: raison)
    }

    @Test("probe_fault_ids est une liste TRIÉE de chaînes")
    func idsTries() {
        let b = bloc(ids: ["plex", "gitea", "netdata"], probeFault: 3)
        #expect(b["probe_fault_ids"] as? [String] == ["gitea", "netdata", "plex"])
    }

    @Test("probe_fault_ids est toujours présent, vide hors défaut")
    func idsVides() {
        #expect(bloc()["probe_fault_ids"] as? [String] == [])
    }

    @Test("probe_fault_relaunch porte la valeur brute, et n'existe pas sans défaut")
    func relanceEcrite() {
        #expect(bloc(raison: .enPause, probeFault: 2)["probe_fault_relaunch"] as? String == "en_pause")
        #expect(bloc(raison: .tropRecente, probeFault: 2)["probe_fault_relaunch"] as? String == "trop_recente")
        #expect(bloc()["probe_fault_relaunch"] == nil)
    }

    /// Les deux clés doivent survivre à la sérialisation réelle (le fichier n'était plus écrit quand un
    /// Optional vide s'y glissait : le mur le lisait « périmé »).
    @Test("le bloc reste sérialisable en JSON et se relit tel quel")
    func serialisable() throws {
        let b = bloc(ids: ["b", "a"], raison: .prevue, probeFault: 2)
        let data = try JSONSerialization.data(withJSONObject: ["system": b])
        let relu = try #require(try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        #expect(relu["system"]?["probe_fault_ids"] as? [String] == ["a", "b"])
        #expect(relu["system"]?["probe_fault_relaunch"] as? String == "prevue")
        #expect(relu["system"]?["probe_fault"] as? Int == 2)
    }

    /// Les clés d'AVANT ne bougent pas : un mur plus ancien continue de lire ce qu'il lisait.
    @Test("les clés historiques sont toujours là")
    func clesHistoriques() {
        let b = bloc()
        for cle in ["poll_interval_seconds", "flap_threshold", "stable_cycles", "config_age_seconds",
                    "total_services", "mac_asleep", "monitor_blind", "probe_fault", "probes_suspect"] {
            #expect(b[cle] != nil, "\(cle)")
        }
    }
}
