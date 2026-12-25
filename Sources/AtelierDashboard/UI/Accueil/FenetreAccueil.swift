import SwiftUI
import AppKit
import Observation
import MonitorEngine

// MARK: - La fenêtre de l'accueil (#72, A6) : ouverte SEULE au lancement tant que le mur n'est pas composé
//
// Même chemin que la fenêtre de Réglages (`FenetreReglages`) : AppKit, créée et montrée par la porte des fenêtres
// (`Fenetres.creer` / `montrer`, `GardeMouvementTests`), une vue SwiftUI dedans. Écartés (stack pre-flight) : un `WindowGroup`
// déclaratif (ouverture au lancement et choix de l'écran mal tenus, déjà évités pour les Réglages) ; une feuille sur le mur
// (l'invite de macOS et le clavier sont devant l'écran du Mac, BRIEF).
//
// - Au lancement (`ouvrirSiNecessaire`, `.task` de l'app) : rien sur un banc (`ModeBanc`, `GardeBancTests`), rien si le mur est
//   composé (le mur existant : son fichier existe, sans le champ). L'accueil ne bloque rien : le mur tourne derrière.
// - Écran : `EcranAccueil` (jamais la dalle du mur quand il y a un autre écran).
// - Fermer la fenêtre (le bouton rouge, ⌘W) = le mur est composé : la personne a vu l'accueil et l'a écarté ; il ne revient
//   que par « Revoir l'accueil » (menu de l'app), qui ne remet jamais `compose` à faux.
// - `EtatAccueil.partage.ouvert` : le petit mur sans carte dit « Je te propose quelques cartes sur l'écran du Mac. » tant que
//   la fenêtre est là.

/// L'accueil est-il ouvert ? Lu par le mur (sa phrase quand il n'a aucune carte).
@MainActor
@Observable
final class EtatAccueil {
    static let partage = EtatAccueil()
    fileprivate(set) var ouvert = false
}

@MainActor
enum FenetreAccueil {
    private static var fenetre: NSWindow?
    private static var delegue: DelegueFenetreAccueil?

    /// Au lancement de l'app : l'accueil s'ouvre si (et seulement si) le mur n'a jamais été composé.
    static func ouvrirSiNecessaire(settings: SettingsStore, mur: ModeleDispositionMur = .partage) {
        guard !ModeBanc.actif, !mur.compose else { return }
        montrer(settings: settings, mur: mur)
    }

    /// Ouvre l'accueil à sa première étape, ou ramène celui qui est ouvert. « Revoir l'accueil » passe par ici : `compose` ne
    /// change pas.
    static func montrer(settings: SettingsStore, mur: ModeleDispositionMur = .partage) {
        if let fenetre {
            // « Revoir l'accueil » (L2) : l'écran se rechoisit (la dalle a pu être branchée, un écran retiré depuis l'ouverture).
            placer(fenetre)
            Fenetres.montrer(fenetre)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return
        }
        let modele = ModeleAccueil(mur: mur, reglerLieu: { settings.lieuMeteo = $0 }, parolesAChoisir: settings.parolesAChoisir,
                                   repondreAuxParoles: { settings.repondreAuxParoles($0) })
        modele.fermer = { FenetreAccueil.fermer() }
        let hote = NSHostingController(rootView: AccueilHoteVue(modele: modele, settings: settings,
                                                                surHauteur: { FenetreAccueil.ajusterHauteur($0) })
            .mouvementSysteme())
        // La fenêtre prend la hauteur de CHAQUE étape (L5) par `ajusterHauteur`, par la porte des fenêtres (le glissement du
        // système, jamais sous « Réduire ») : SwiftUI ne la redimensionne pas lui-même.
        hote.sizingOptions = []
        let win = Fenetres.creer(contenu: hote)
        win.title = L("Bienvenue — \(IdentiteProduit.courante.nomAffiche)")
        win.styleMask = [.titled, .closable, .fullSizeContentView]
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isReleasedWhenClosed = false
        // La première étape à sa hauteur dès l'ouverture : pas de fenêtre qui rétrécit sous les yeux.
        let premiere = hote.view.fittingSize.height
        win.setContentSize(NSSize(width: AccueilVue.taille.width,
                                  height: premiere > 0 ? min(premiere, AccueilVue.taille.height) : AccueilVue.taille.height))
        placer(win)
        let d = DelegueFenetreAccueil(mur: mur, modele: modele)
        win.delegate = d
        delegue = d
        fenetre = win
        EtatAccueil.partage.ouvert = true
        Fenetres.montrer(win)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// La fin de l'accueil (« Arranger le mur », « C'est bien comme ça ») ferme la fenêtre comme le bouton rouge.
    static func fermer() { fenetre?.close() }

    /// La hauteur VOULUE du contenu (celle de l'étape montrée) : le placement repart d'elle, jamais du cadre actuel qu'un écran
    /// plus petit a pu réduire (R7).
    private static var hauteurVoulue: CGFloat?

    /// Pose la fenêtre sur l'écran de l'accueil (`EcranAccueil`), centrée dans sa zone visible ; aucun écran : centrée.
    /// Largeur ET hauteur recalculées à chaque placement (R7, re-revue Codex #72) : une fenêtre réduite par un petit écran reprend
    /// sa taille sur un grand, et la vue (largeur au plus 620) se replie au lieu d'être rognée.
    private static func placer(_ win: NSWindow) {
        let ecrans = NSScreen.screens
        if let i = EcranAccueil.choisir(ecrans.map { ($0.localizedName, $0.frame.size) }) {
            // Pas encore visible : posée d'un coup ; visible (« Revoir l'accueil ») : elle glisse (`Fenetres.poser`).
            Fenetres.poser(win, cadre: cadreAuPlacement(hauteurVoulue: hauteurVoulue ?? win.contentLayoutRect.height,
                                                        zoneVisible: ecrans[i].visibleFrame))
        } else {
            win.center()
        }
    }

    /// Le cadre au placement (pur, testé) : la taille VOULUE (largeur de l'accueil, hauteur de l'étape), centrée et réduite à la
    /// zone visible. La barre de titre est transparente sur le contenu (`fullSizeContentView`) : cadre = contenu.
    nonisolated static func cadreAuPlacement(hauteurVoulue: CGFloat, zoneVisible: NSRect) -> NSRect {
        let h = hauteurVoulue.isFinite && hauteurVoulue > 0 ? hauteurVoulue : AccueilVue.taille.height
        return EcranAccueil.cadre(taille: CGSize(width: AccueilVue.taille.width, height: h), zoneVisible: zoneVisible)
    }

    /// La hauteur de l'étape montrée (L5) : le cadre change en gardant son BORD HAUT (le titre ne saute pas), borné à l'écran.
    static func ajusterHauteur(_ hauteurContenu: CGFloat) {
        hauteurVoulue = hauteurContenu
        guard let win = fenetre else { return }
        let voulu = win.frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: AccueilVue.taille.width,
                                                                                    height: hauteurContenu))).height
        let cadre = EcranAccueil.cadreAHauteur(win.frame, hauteur: voulu, zoneVisible: win.screen?.visibleFrame)
        guard cadre != win.frame else { return }
        // Hors de la mise à jour de SwiftUI qui l'a mesurée : le glissement d'AppKit (`animate: true`) tourne sa propre boucle,
        // jamais au milieu d'un passage de rendu.
        DispatchQueue.main.async { Fenetres.poser(win, cadre: cadre) }
    }

    fileprivate static func oublier() {
        fenetre = nil
        delegue = nil
        hauteurVoulue = nil
        EtatAccueil.partage.ouvert = false
    }
}

/// La fenêtre se ferme : le mur est composé (quelle que soit la façon), l'accueil oublié (le prochain repart de la 1re étape).
@MainActor
private final class DelegueFenetreAccueil: NSObject, NSWindowDelegate {
    private let mur: ModeleDispositionMur
    private let modele: ModeleAccueil
    init(mur: ModeleDispositionMur, modele: ModeleAccueil) { self.mur = mur; self.modele = modele }

    /// Bouton rouge et ⌘W (R4, re-revue Codex #72) : la fenêtre ne se ferme que si le mur a pu être écrit composé. Sinon elle reste
    /// ouverte et dit l'erreur, comme les boutons de la fin (M5) : fermée sans rien écrit, l'accueil se rouvrirait au lancement
    /// suivant sans que personne ne l'ait su. (`close()`, que la fin appelle après une écriture réussie, ne passe pas par ici.)
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        modele.fermetureDemandee()
    }

    func windowWillClose(_ notification: Notification) {
        // Les demandes en vol (position, géocodage, calendrier) : leurs réponses tardives sont ignorées (M15).
        modele.annuler()
        mur.marquerCompose()
        FenetreAccueil.oublier()
    }
}

/// La vue dans la fenêtre : les jetons du thème en service (suivis : un thème qui change redessine), le fond.
private struct AccueilHoteVue: View {
    let modele: ModeleAccueil
    let settings: SettingsStore
    let surHauteur: (CGFloat) -> Void

    var body: some View {
        AccueilVue(modele: modele, surHauteur: surHauteur)
            .jetonsReglages(versionTheme: settings.versionTheme)
            .themeDuMur(settings)
            .ignoresSafeArea()
    }
}
