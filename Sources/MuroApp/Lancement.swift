// Lancement.swift
//
// Le point d'entrée de l'exécutable PUBLIC (P4). Comme celui de l'atelier : il lance l'application de la bibliothèque, dont
// les unités sont celles de `ModulesEnregistres.swift` et l'identité celle de `IdentiteDuProduit.swift`.

import Foundation
import AtelierDashboard
import MonitorEngine

@main
enum Lancement {
    @MainActor static func main() {
        // `Scripts/dev-build.sh` lit l'identité dans le binaire (nom, identifiant, icône du paquet), avant toute application.
        if let code = IdentiteProduit.imprimerSiDemande(CommandLine.arguments) { exit(code) }
        AtelierDashboard.AtelierDashboardApp.main()
    }
}
