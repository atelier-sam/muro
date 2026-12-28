import SwiftUI
import AppKit
import MonitorEngine

// MARK: - Le clic sur l'icône du Dock
//
// POURQUOI (30/11/2026 : « Quand je clique sur l'application, le Mac ne le reconnaît pas ») : la seule fenêtre de
// l'app est le mur, sur le petit écran Wokyis. Un clic sur l'icône du Dock activait l'app SANS RIEN montrer sur l'écran
// où la personne regarde, et le comportement par défaut de SwiftUI n'ouvre une fenêtre que s'il n'y en a aucune de visible. Les
// Réglages n'avaient alors que la pastille de la barre des menus (retirée le 28/12) et ⌘, (app déjà au premier plan). Le
// clic du Dock est la porte la plus évidente.

/// Ce que fait un clic sur l'icône du Dock. Décision PURE (testée par `ClicDockTests`) ; `DelegueApp` l'exécute.
enum ClicDock {
    enum Geste: Equatable {
        /// Le mur est fermé (⌘W) : on le rouvre, c'est la raison d'être de l'app.
        case rouvrirMur
        /// Le mur est dans le Dock (réduit) : on le ramène, on n'en crée pas un second.
        case ramenerMur
        /// Le mur est là, sur son écran : le clic ouvre les Réglages, sur l'écran où l'on regarde.
        case ouvrirReglages
        /// Un banc (`ModeBanc`) : AppKit fait ce qu'il fait d'habitude, l'app de banc n'ouvre rien d'elle-même.
        case parDefaut
    }

    static func geste(murVisible: Bool, murReduit: Bool, banc: Bool) -> Geste {
        if banc { return .parDefaut }
        if murReduit { return .ramenerMur }
        if murVisible { return .ouvrirReglages }
        return .rouvrirMur
    }

    /// Ouvre les Réglages. Posé par le mur à son apparition (`PoseClicDock`), et gardé après sa fermeture : le délégué de
    /// l'app n'a accès ni à `SettingsStore` ni au démon d'une unité.
    @MainActor static var ouvrirReglages: (@MainActor () -> Void)?
    /// Ouvre les Réglages à une page et une fiche (« Reconnecter » d'une tuile dont le connecteur est retiré). Posé au même
    /// endroit, pour la même raison.
    @MainActor static var ouvrirReglagesA: (@MainActor (CibleReglages) -> Void)?
    /// Une page demandée avant que la porte soit posée (un lien qui LANCE l'app) : servie dès qu'elle l'est.
    @MainActor private static var enAttente: CibleReglages?

    @MainActor static func ouvrirQuandPret(_ cible: CibleReglages) {
        guard let ouvrir = ouvrirReglagesA else { enAttente = cible; return }
        ouvrir(cible)
    }

    @MainActor static func servirLAttente() {
        guard let cible = enAttente else { return }
        enAttente = nil
        ouvrirReglagesA?(cible)
    }
}

/// Le délégué AppKit de l'app, branché par `@NSApplicationDelegateAdaptor`. Il sert au clic du Dock et aux liens `muro://`.
final class DelegueApp: NSObject, NSApplicationDelegate {
    /// Les liens arrivent ici et pas par `onOpenURL` : SwiftUI ouvrirait une seconde fenêtre du mur à chaque lien. Seul un paquet
    /// qui déclare le schéma (`Scripts/dev-build.sh`) en reçoit.
    @MainActor
    func applicationWillFinishLaunching(_ notification: Notification) {
        guard !ModeBanc.actif else { return }
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(recevoirLien(_:reponse:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    @MainActor @objc
    private func recevoirLien(_ evenement: NSAppleEventDescriptor, reponse: NSAppleEventDescriptor) {
        guard let lien = evenement.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let cible = AiguillageLiens.cible(lien) else { return }
        ClicDock.ouvrirQuandPret(cible)
    }

    /// Mur fermé, l'app continue : la surveillance et ses alertes ne dépendent d'aucune fenêtre.
    @MainActor
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @MainActor
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let mur = FenetreMurale.fenetre
        let geste = ClicDock.geste(murVisible: mur?.isVisible ?? false,
                                   murReduit: mur?.isMiniaturized ?? false,
                                   banc: ModeBanc.actif)
        switch geste {
        case .parDefaut:
            return true
        case .ramenerMur:
            mur?.deminiaturize(nil)
            if let mur { Fenetres.montrer(mur) }
            return false
        case .ouvrirReglages:
            // Rien pour les ouvrir (mur pas encore apparu) : AppKit garde la main, jamais un clic muet de notre fait.
            guard let ouvrir = ClicDock.ouvrirReglages else { return true }
            ouvrir()
            return false
        case .rouvrirMur:
            guard let rouvrir = FenetreMurale.rouvrir else { return true }
            rouvrir()
            return false
        }
    }
}

/// Pose `ClicDock.ouvrirReglages` depuis le mur.
struct PoseClicDock: ViewModifier {
    let settings: SettingsStore
    func body(content: Content) -> some View {
        content.onAppear {
            let settings = settings
            ClicDock.ouvrirReglages = {
                FenetreReglages.show(cible: .general, settings: settings)
            }
            ClicDock.ouvrirReglagesA = { cible in
                FenetreReglages.show(cible: cible, settings: settings)
            }
            ClicDock.servirLAttente()
        }
    }
}
