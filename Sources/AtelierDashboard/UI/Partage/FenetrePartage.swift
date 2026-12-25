import AppKit
import MonitorEngine
import SwiftUI

// La fenêtre « Partager mon mur », ouverte sur l'écran du Mac, jamais sur la dalle quand il y a un autre écran (même chemin
// que l'accueil). Le mur la branche une fois à son apparition ; elle lit ensuite l'état du moment à chaque image.

@MainActor
enum FenetrePartage {
    private static var fenetre: NSWindow?
    private static var delegue: DelegueFenetrePartage?
    private static var partage: ModelePartage?
    private static var source: (modele: AppModel, reglages: SettingsStore)?
    /// La page que la personne regarde, notée par le carrousel.
    static var pageRegardee: DashPage = .dashboard

    static func brancher(modele: AppModel, reglages: SettingsStore) { source = (modele, reglages) }

    /// Mur arrêté sur la carte de fin : rien à partager, et l'image montrerait ce que la carte cache.
    static func permise(_ licence: ModeleLicence?) -> Bool { licence?.murArrete != true }

    static func ouvrir() {
        guard !ModeBanc.actif, permise(.partage), let (modele, reglages) = source else { return }
        if let fenetre, let partage {
            partage.rouvrir()
            Fenetres.montrer(fenetre)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return
        }
        ModelePartage.oublierLesAnciensFichiers()
        let partage = ModelePartage { instantane(modele: modele, reglages: reglages) }
        self.partage = partage
        let hote = NSHostingController(rootView: PartageHoteVue(modele: partage, reglages: reglages).mouvementSysteme())
        let win = Fenetres.creer(contenu: hote)
        win.title = L("Partager mon mur")
        win.styleMask = [.titled, .closable, .fullSizeContentView]
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isReleasedWhenClosed = false
        win.setContentSize(PartageVue.taille)
        let ecrans = NSScreen.screens
        if let i = EcranAccueil.choisir(ecrans.map { ($0.localizedName, $0.frame.size) }) {
            Fenetres.poser(win, cadre: EcranAccueil.cadre(taille: PartageVue.taille, zoneVisible: ecrans[i].visibleFrame))
        } else {
            win.center()
        }
        let d = DelegueFenetrePartage()
        win.delegate = d
        delegue = d
        fenetre = win
        Fenetres.montrer(win)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// Le mur tel qu'il est à cet instant : les mêmes lectures que la racine du mur.
    static func instantane(modele: AppModel, reglages: SettingsStore,
                           mur: ModeleDispositionMur = .partage) -> InstantaneMur {
        var d = RegistreUnites.poser(dans: modele.display)
        if d.clock.isEmpty { (d.clock, d.dayLabel) = AppModel.heureEtJour(Date()) }
        let theme = reglages.theme(hour: Calendar.current.component(.hour, from: Date()))
        let plugins = ModelePlugins.partage
        let plan = mur.ecran
        return InstantaneMur(
            d: d, page: pageRegardee, palette: theme.palette, plan: plan,
            affichage: { mur.affichage(plan, sansAlertes: $0) },
            modules: RegistreWidgets.modules(plugins: plugins.entrees, modele: plugins),
            raccourcis: ModeleRaccourcis.partage.pourAffichage,
            objectif: reglages.monthlyGoal, teintes: modele.coverColors, pochetteSombre: modele.coverDark,
            dynamisme: reglages.glowDynamism, gabarit: reglages.resolutionGabarit)
    }

    fileprivate static func oublier() {
        fenetre = nil
        delegue = nil
        partage = nil
    }
}

@MainActor
private final class DelegueFenetrePartage: NSObject, NSWindowDelegate {
    func windowWillClose(_ notification: Notification) { FenetrePartage.oublier() }
}

private struct PartageHoteVue: View {
    let modele: ModelePartage
    let reglages: SettingsStore

    var body: some View {
        PartageVue(modele: modele)
            .jetonsReglages(versionTheme: reglages.versionTheme)
            .themeDuMur(reglages)
            .ignoresSafeArea()
    }
}
