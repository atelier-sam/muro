// MisesAJourSparkle.swift
//
// Les mises à jour de Muro, par Sparkle 2. L'adresse du flux et la clé publique sont dans l'Info.plist du paquet publié
// (`Scripts/dev-build.sh`) : un binaire lancé par `swift run`, ou un paquet construit sans clé, n'en a pas et ne démarre rien.
// Aucun profil du Mac n'est envoyé (`SUEnableSystemProfiling` absent). Sparkle demande l'accord avant de chercher tout seul.

import AtelierDashboard
import Foundation
import Sparkle

@MainActor final class MisesAJourSparkle: ServiceMisesAJour {
    static let partage = MisesAJourSparkle()

    let disponible = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        && Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
    private lazy var controleur = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)

    var automatiques: Bool {
        get { disponible && controleur.updater.automaticallyChecksForUpdates }
        set { if disponible { controleur.updater.automaticallyChecksForUpdates = newValue } }
    }
    var derniereRecherche: Date? { disponible ? controleur.updater.lastUpdateCheckDate : nil }

    func demarrer() { if disponible { controleur.startUpdater() } }
    func chercher() { if disponible { controleur.checkForUpdates(nil) } }
}

extension ProduitDashboard: MisesAJourDuProduit {
    public static var misesAJour: any ServiceMisesAJour { MisesAJourSparkle.partage }
}
