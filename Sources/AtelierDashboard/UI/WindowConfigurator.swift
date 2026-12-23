import SwiftUI
import AppKit

// Fait remplir l'écran à la fenêtre (mode mural). Le dashboard occupe toute la
// dalle Wokyis (960×540) au lieu d'une petite fenêtre flottante.
struct WindowConfigurator: NSViewRepresentable {
    var bg: Color = .black   // fond de la FENÊTRE = fond du thème (sinon blanc système)

    /// Garde le dernier fond et l'abonnement aux changements d'écrans, retiré avec la vue.
    @MainActor final class Coordinator {
        var bg: Color
        // Lu par `deinit` (non isolé) ; écrit seulement sur le fil principal, avant.
        nonisolated(unsafe) var jetons: [NSObjectProtocol] = []
        init(bg: Color) { self.bg = bg }
        deinit { jetons.forEach(NotificationCenter.default.removeObserver) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(bg: bg) }

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        let c = context.coordinator
        DispatchQueue.main.async { Self.configure(v.window, bg: c.bg) }
        // La dalle peut manquer au lancement (endormie, débranchée) puis revenir : relire les écrans à chaque changement,
        // sinon la fenêtre reste où le lancement l'a mise (`EcranMural.retour`).
        let centre = NotificationCenter.default
        c.jetons.append(centre.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                           queue: .main) { [weak v, weak c] _ in
            MainActor.assumeIsolated { if let c { Self.ecransChanges(v?.window, bg: c.bg) } }
        })
        // Sortie d'un plein écran demandée par `ecransChanges` : la fenêtre est libre, on la repose sur la dalle.
        c.jetons.append(centre.addObserver(forName: NSWindow.didExitFullScreenNotification, object: nil,
                                           queue: .main) { [weak v, weak c] note in
            // L'identité seule traverse vers le fil principal (la notification n'est pas `Sendable`).
            let sortie = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let c, let w = v?.window, sortie == ObjectIdentifier(w),
                      Self.sortieDemandee.remove(ObjectIdentifier(w)) != nil else { return }
                Self.configure(w, bg: c.bg)
            }
        })
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // Le thème change (jour/nuit) → re-synchroniser le fond fenêtre.
        context.coordinator.bg = bg
        Self.configure(nsView.window, bg: bg)
    }

    /// Fenêtres que `ecransChanges` a fait sortir du plein écran pour les reposer sur la dalle (et elles seules : une sortie
    /// faite à la main par la personne n'est jamais suivie d'une remise en plein écran).
    @MainActor private static var sortieDemandee = Set<ObjectIdentifier>()

    @MainActor private static func ecransChanges(_ w: NSWindow?, bg: Color) {
        guard let w else { return }
        let ecrans = NSScreen.screens
        // Un banc ne choisit jamais la dalle murale (la garde du banc lit cette ligne).
        let dalle = ModeBanc.actif ? nil : EcranMural.choisir(ecrans.map { ($0.localizedName, $0.frame.size) }).map { ecrans[$0] }
        // Comparer les ÉCRANS par leur numéro d'affichage, jamais les objets : `NSScreen.screens` rend des objets neufs après
        // un changement, et la même dalle passait pour un autre écran.
        let numero = { (e: NSScreen?) in e?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber }
        let surLaDalle = dalle != nil && numero(w.screen) == numero(dalle)
        switch EcranMural.retour(dallePresente: dalle != nil, surLaDalle: surLaDalle,
                                 pleinEcran: w.styleMask.contains(.fullScreen)) {
        case .rien: return
        case .reconfigurer:
            // `pleinEcranDemande` n'est PAS vidé : la bascule vers le plein écran a pu être demandée et être en cours (son
            // animation change elle-même les paramètres d'écran) ; une seconde bascule l'annulerait. Une fenêtre ouverte sans
            // dalle n'y est jamais entrée : `configure` la bascule alors une fois.
            configure(w, bg: bg)
        case .sortirDuPleinEcran:
            pleinEcranDemande.remove(ObjectIdentifier(w))
            sortieDemandee.insert(ObjectIdentifier(w))
            w.toggleFullScreen(nil)
        }
    }

    /// Fenêtres pour lesquelles le plein écran a déjà été demandé : jamais deux bascules (la seconde
    /// le quitterait), et la personne reste libre d'en sortir à la main.
    @MainActor private static var pleinEcranDemande = Set<ObjectIdentifier>()

    @MainActor private static func configure(_ w: NSWindow?, bg: Color) {
        guard let w else { return }
        FenetreMurale.fenetre = w   // « Chercher un projet » (⌥⌘P) amène CETTE fenêtre devant
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        // Les mouvements de souris arrivent au moniteur de gestes (`SuiviGeste`) : sans cela, AppKit ne les envoie qu'aux
        // zones de suivi qui les demandent, et la bascule automatique ne verrait un geste qu'au clic, à la molette ou à une touche.
        w.acceptsMouseMovedEvents = true
        // FOND OPAQUE assorti au contenu affiché : sinon le fond système (clair) ou le
        // letterbox transparaît sous l'Ambient sombre → « bordures blanches ».
        w.isOpaque = true
        w.backgroundColor = NSColor(bg)

        let ecrans = NSScreen.screens
        // Un banc (`ModeBanc`) n'est JAMAIS en kiosque : la dalle murale reste à l'app du mur.
        let wokyis = ModeBanc.actif ? nil : EcranMural.choisir(ecrans.map { ($0.localizedName, $0.frame.size) }).map { ecrans[$0] }
        if let wokyis {
            // Dalle Wokyis présente → mode KIOSQUE : sans chrome, remplit la dalle. Une fenêtre déjà
            // en plein écran (son propre espace) est laissée telle quelle.
            w.standardWindowButton(.closeButton)?.isHidden = true
            w.standardWindowButton(.miniaturizeButton)?.isHidden = true
            w.standardWindowButton(.zoomButton)?.isHidden = true
            if !w.styleMask.contains(.fullScreen), w.frame != wokyis.frame {
                Fenetres.poser(w, cadre: wokyis.frame)
            }
            // Puis PLEIN ÉCRAN sur la dalle (son propre espace, sans barre des menus), une seule
            // fois par fenêtre : une app relancée seule (relanceur, `GardeRendu`) revient ainsi
            // exactement dans l'état où la personne l'avait mise, au lieu de se caler sous la barre des menus.
            w.collectionBehavior.insert(.fullScreenPrimary)
            let id = ObjectIdentifier(w)
            if !w.styleMask.contains(.fullScreen), !pleinEcranDemande.contains(id) {
                pleinEcranDemande.insert(id)
                DispatchQueue.main.async { if !w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) } }
            }
        } else {
            // Pas de Wokyis (dev sur le Mac) → fenêtre NORMALE : boutons visibles +
            // plein écran possible (le bouton vert / View > Plein écran).
            w.standardWindowButton(.closeButton)?.isHidden = false
            w.standardWindowButton(.miniaturizeButton)?.isHidden = false
            w.standardWindowButton(.zoomButton)?.isHidden = false
            w.collectionBehavior.insert(.fullScreenPrimary)
            ModeBanc.poser(w)   // banc : hors de la dalle murale (sans effet autrement)
        }
    }
}

/// Reconnaît la dalle murale parmi les écrans — PUR et testé.
///
/// Par son NOM d'abord : macOS la déclare « Wokyis ». La taille seule ne suffit pas. L'ancienne règle
/// ne voyait que 960×540 (mode HiDPI), et la dalle tourne aussi en 1280×720. Mesuré le 12/10 : elle
/// n'était plus reconnue, l'app relancée s'ouvrait en petite fenêtre sur le grand écran, et le
/// mur restait sur le bureau. La relance automatique (`GardeRendu`, relanceur) n'aurait rien réparé.
/// Les deux tailles de la dalle restent un secours, pour un écran qui ne dirait pas son nom.
enum EcranMural {
    static let nom = "wokyis"
    static let tailles: [CGSize] = [CGSize(width: 960, height: 540), CGSize(width: 1280, height: 720)]

    static func choisir(_ ecrans: [(nom: String, taille: CGSize)]) -> Int? {
        if let i = ecrans.firstIndex(where: { $0.nom.lowercased().contains(nom) }) { return i }
        return ecrans.firstIndex { e in
            tailles.contains { abs(e.taille.width - $0.width) < 4 && abs(e.taille.height - $0.height) < 4 }
        }
    }

    /// Ce que la fenêtre du mur doit faire quand les écrans changent (une dalle qui s'éteint, se rallume, se rebranche).
    enum Retour: Equatable {
        /// Rien : pas de dalle, ou la fenêtre y est déjà.
        case rien
        /// La reconfigurer : elle n'est pas en plein écran, `configure` la pose sur la dalle et la met en plein écran.
        case reconfigurer
        /// Sortir d'abord du plein écran qu'elle tient sur un AUTRE écran ; la configuration suit, une fois sortie.
        case sortirDuPleinEcran
    }

    /// PUR et testé. Mesuré le 17/12 : l'app relancée pendant que la dalle dormait (macOS ne voyait plus qu'un écran) a
    /// ouvert une fenêtre normale sur le grand écran, et la dalle, rallumée, est restée sur le bureau : rien ne relisait les
    /// écrans après le lancement.
    static func retour(dallePresente: Bool, surLaDalle: Bool, pleinEcran: Bool) -> Retour {
        guard dallePresente, !surLaDalle else { return .rien }
        return pleinEcran ? .sortirDuPleinEcran : .reconfigurer
    }
}
