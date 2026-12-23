import XCTest
import SwiftUI
import AppKit
import MonitorEngine
@testable import AtelierDashboard

// Réglages › Avancé (audit des réglages du 30/11) : la découverte horaire de services.yaml, `launchctl` et le script passent
// par un faux exécuteur. Aucun processus réel n'est lancé.

@MainActor
final class ReglagesAvanceTests: XCTestCase {


    /// Un faux `launchctl` : ce qu'il répond à `load`/`unload`, et si le LaunchAgent est chargé après.
    private final class FauxLaunchctl: @unchecked Sendable {
        var charge = false
        var reponseBascule = SortieProcessus(statut: 0, stdout: Data(), stderr: Data())
        var prendLeGeste = true
        var appels: [[String]] = []
        // Capture forte (un cycle, voulu) : le pilotage garde le faux vivant tant qu'il s'en sert.
        lazy var executeur: PilotageRegeneration.Executeur = { _, args, _, _ in
            self.appels.append(args)
            switch args.first {
            case "list": return SortieProcessus(statut: self.charge ? 0 : 113, stdout: Data(), stderr: Data())
            case "load": if self.prendLeGeste { self.charge = true }; return self.reponseBascule
            case "unload": if self.prendLeGeste { self.charge = false }; return self.reponseBascule
            default: return SortieProcessus(statut: 0, stdout: Data("12 services lus\nservices.yaml écrit\n".utf8), stderr: Data())
            }
        }
    }

    /// AVANT : `launchctl load` qui répond 0 en écrivant son échec sur stderr laissait l'interrupteur revenir en arrière sans un
    /// mot (seul un code non nul était dit). La raison est maintenant dite dès que launchd n'a pas pris le geste.
    func testRegenerationRefuseeParLaunchdLeDit() async {
        let faux = FauxLaunchctl()
        faux.prendLeGeste = false
        faux.reponseBascule = SortieProcessus(statut: 0, stdout: Data(), stderr: Data("Load failed: 5: Input/output error\n".utf8))
        let pilotage = PilotageRegeneration(executer: faux.executeur)

        let issue = await pilotage.basculer(true)

        XCTAssertFalse(issue.charge)
        XCTAssertEqual(issue.raison, "launchctl : Load failed: 5: Input/output error")
    }

    func testRegenerationPriseNeDitRienEtSuitLaunchd() async {
        let faux = FauxLaunchctl()
        let pilotage = PilotageRegeneration(executer: faux.executeur)

        let allume = await pilotage.basculer(true)
        XCTAssertTrue(allume.charge)
        XCTAssertNil(allume.raison)
        let eteint = await pilotage.basculer(false)
        XCTAssertFalse(eteint.charge)
        XCTAssertEqual(faux.appels.map(\.first), ["load", "list", "unload", "list"])
        XCTAssertEqual(faux.appels[0].last, PilotageRegeneration.plist)
    }

    func testDecouvrirMaintenantDitLesDeuxDernieresLignes() async {
        let pilotage = PilotageRegeneration(executer: FauxLaunchctl().executeur)
        let journal = await pilotage.lancerMaintenant()
        XCTAssertEqual(journal, "12 services lus · services.yaml écrit")
    }

}
