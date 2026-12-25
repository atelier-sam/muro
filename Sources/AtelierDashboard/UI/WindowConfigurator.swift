import AppKit
import MonitorEngine
import SwiftUI

// Fait remplir l'écran à la fenêtre (mode mural).
//
// Sur un écran dédié, le mur COUVRE l'écran : une fenêtre sans bord, au-dessus de la barre des menus, présente dans tous les
// espaces. Il était en plein écran de macOS jusqu'au 24/12. Ce plein écran crée un espace à part, qu'une app lancée par le système
// n'a pas le droit de montrer (« Rejecting the request… activation count being 0 ») : après chaque lancement automatique, le mur
// tournait sans être vu. Sur l'écran principal, le plein écran de macOS reste : couvrir cacherait toutes les autres apps.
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
        c.jetons.append(centre.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: nil, queue: .main) { [weak v] note in
            let entree = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let entree else { return }
                let parLApp = Self.enBascule.remove(entree) != nil
                guard let w = v?.window, entree == ObjectIdentifier(w) else { return }
                // Une fenêtre qui couvre son écran ne propose pas le plein écran : c'est macOS qui restaure l'ancien état.
                if Self.couvertes[entree] != nil || Self.sortieDemandee.contains(entree) { Self.sortirDuPleinEcran(w) } else { Self.retenirLEcran(w, parLApp: parLApp) }
            }
        })
        for nom in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeScreenNotification] {
            c.jetons.append(centre.addObserver(forName: nom, object: nil, queue: .main) { [weak v] note in
                let id = (note.object as AnyObject?).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let mur = v?.window, let autre = NSApp.windows.first(where: { ObjectIdentifier($0) == id }) else { return }
                    Self.garderAuDessus(autre, du: mur)
                }
            })
        }
        c.jetons.append(centre.addObserver(forName: ChoixEcran.change, object: nil, queue: .main) { [weak v, weak c] _ in
            MainActor.assumeIsolated { if let c { Self.choixChange(v?.window, bg: c.bg) } }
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

    /// L'écran du mur, s'il est branché.
    @MainActor private static func dalleDuMur() -> NSScreen? {
        // Un banc (`ModeBanc`) n'est JAMAIS en kiosque : la dalle murale reste à l'app du mur (la garde du banc lit cette ligne).
        ModeBanc.actif ? nil : EcranMural.choisir(EcranBranche.branches(), choix: .lire()).map { NSScreen.screens[$0] }
    }

    /// La personne vient de mettre le mur en plein écran sur un autre écran : il y reviendra au prochain démarrage.
    @MainActor private static func retenirLEcran(_ w: NSWindow, parLApp: Bool) {
        guard !ModeBanc.actif, let e = w.screen else { return }
        let id = EcranBranche.identifiant(e)
        guard ChoixEcran.lire().retient(id: id, principal: e == NSScreen.screens.first, parLApp: parLApp) else { return }
        ChoixEcran.ecran(id: id, nom: e.localizedName).ecrire()
    }

    /// Un autre écran choisi dans les Réglages : le mur y va tout de suite, en plein écran.
    @MainActor private static func choixChange(_ w: NSWindow?, bg: Color) {
        guard let w, !ModeBanc.actif else { return }
        pleinEcranDemande.remove(ObjectIdentifier(w))
        guard w.styleMask.contains(.fullScreen) else { return configure(w, bg: bg) }
        guard dalleDuMur() == nil else { return ecransChanges(w, bg: bg) }
        sortirDuPleinEcran(w)
    }

    @MainActor private static func ecransChanges(_ w: NSWindow?, bg: Color) {
        guard let w else { return }
        let dalle = dalleDuMur()
        // L'écran du mur dort ou est débranché : rendre une fenêtre ordinaire, sans l'imposer sur l'écran où macOS vient de la pousser.
        if dalle == nil { return liberer(w, devant: false) }
        // Comparer les ÉCRANS par leur numéro d'affichage, jamais les objets : `NSScreen.screens` rend des objets neufs après
        // un changement, et la même dalle passait pour un autre écran.
        let numero = { (e: NSScreen?) in e?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber }
        let pleinEcran = w.styleMask.contains(.fullScreen)
        // Le cadre compte : un écran qui change de définition laisse la fenêtre sur lui, mais trop petite.
        let surLaDalle = numero(w.screen) == numero(dalle) && (pleinEcran || w.frame == dalle?.frame)
        switch EcranMural.retour(dallePresente: dalle != nil, surLaDalle: surLaDalle,
                                 pleinEcran: pleinEcran) {
        case .rien: return
        case .reconfigurer:
            // `pleinEcranDemande` n'est PAS vidé : la bascule vers le plein écran a pu être demandée et être en cours (son
            // animation change elle-même les paramètres d'écran) ; une seconde bascule l'annulerait. Une fenêtre ouverte sans
            // dalle n'y est jamais entrée : `configure` la bascule alors une fois.
            configure(w, bg: bg)
        case .sortirDuPleinEcran:
            pleinEcranDemande.remove(ObjectIdentifier(w))
            sortirDuPleinEcran(w)
        }
    }

    /// `configure` repose la fenêtre une fois sortie. Au lancement, macOS peut être en train de restaurer ce plein écran, et il
    /// ignore une sortie demandée pendant la bascule : on redemande tant que la fenêtre y est encore.
    @MainActor private static func sortirDuPleinEcran(_ w: NSWindow) {
        let id = ObjectIdentifier(w)
        guard sortieDemandee.insert(id).inserted else { return }
        w.toggleFullScreen(nil)
        Task { [weak w] in
            for _ in 0..<5 {
                try? await Task.sleep(for: .seconds(1.5))   // une sortie dure moins d'une seconde
                guard let w, sortieDemandee.contains(id), w.styleMask.contains(.fullScreen) else { return }
                w.toggleFullScreen(nil)
            }
            IdentiteProduit.journal("fenetre").error("le mur n'a pas pu quitter le plein écran de macOS")
            sortieDemandee.remove(id)
        }
    }

    /// Fenêtres pour lesquelles le plein écran a déjà été demandé : jamais deux bascules (la seconde
    /// le quitterait), et la personne reste libre d'en sortir à la main.
    @MainActor private static var pleinEcranDemande = Set<ObjectIdentifier>()

    /// La fenêtre est-elle VUE, à sa place définitive ? L'ouverture du mur attend ce moment pour jouer.
    @MainActor static func prete(_ w: NSWindow?) -> Bool {
        guard let w, w.occlusionState.contains(.visible) else { return false }
        return !enBascule.contains(ObjectIdentifier(w)) && !sortieDemandee.contains(ObjectIdentifier(w))
    }

    /// Les fenêtres dont la bascule en plein écran est demandée et pas encore finie.
    @MainActor private static var enBascule = Set<ObjectIdentifier>()

    @MainActor private static func configure(_ w: NSWindow?, bg: Color) {
        guard let w else { return }
        // Un seul mur. Au premier lancement après une mise à jour, macOS restaure l'ancienne fenêtre et SwiftUI en ouvre une neuve :
        // deux murs l'un sur l'autre, qui se dessinent tous les deux (vu le 24/12). ⌘N en ferait autant.
        if EcranMural.enTrop(dejaLa: FenetreMurale.fenetre.map { $0 !== w && $0.isVisible } ?? false, banc: ModeBanc.actif) { return w.close() }
        FenetreMurale.fenetre = w   // « Chercher un projet » (⌥⌘P) amène CETTE fenêtre devant
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        // Les mouvements de souris arrivent au moniteur de gestes (`SuiviGeste`) : sans cela, AppKit ne les envoie qu'aux
        // zones de suivi qui les demandent, et la bascule automatique ne verrait un geste qu'au clic, à la molette ou à une touche.
        w.acceptsMouseMovedEvents = true
        // FOND OPAQUE assorti au contenu affiché : sinon le fond système (clair) ou le
        // letterbox transparaît sous l'Ambient sombre → « bordures blanches ».
        w.isOpaque = true
        w.backgroundColor = NSColor(bg)

        let id = ObjectIdentifier(w)
        let premiere = reglees.insert(id).inserted
        guard let dalle = dalleDuMur() else { return liberer(w, devant: true) }
        feux(w, caches: true)
        switch EcranMural.pose(ecranPrincipal: dalle == NSScreen.screens.first, enPleinEcran: w.styleMask.contains(.fullScreen),
                               premiere: premiere) {
        case .laisser: return
        case .sortirPuisCouvrir: sortirDuPleinEcran(w)
        case .couvrir: couvrir(w, dalle)
        case .pleinEcran:
            decouvrir(w)
            if w.frame != dalle.frame { Fenetres.poser(w, cadre: dalle.frame) }
            // Une seule fois par fenêtre : la personne reste libre d'en sortir à la main.
            w.collectionBehavior.insert(.fullScreenPrimary)
            if !pleinEcranDemande.contains(id) {
                pleinEcranDemande.insert(id)
                enBascule.insert(id)
                DispatchQueue.main.async { if !w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) } }
            }
        }
    }

    // MARK: Couvrir l'écran

    /// Les fenêtres déjà passées par `configure` depuis le lancement : un plein écran vu AVANT est celui que macOS a restauré.
    @MainActor private static var reglees = Set<ObjectIdentifier>()
    /// Les fenêtres qui couvrent leur écran, et le masque à leur rendre.
    @MainActor private static var couvertes: [ObjectIdentifier: NSWindow.StyleMask] = [:]
    /// Les autres fenêtres de l'app montées au-dessus du mur, et leur niveau d'avant.
    @MainActor private static var montees: [ObjectIdentifier: NSWindow.Level] = [:]
    /// Au-dessus de la barre des menus (24) et des icônes qu'elle porte (25), sous les menus déroulants (101).
    static let niveauDuMur = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)

    /// Sans titre : titrée, macOS la cale sous la barre des menus et arrondit ses coins (essayé le 24/12).
    static let masqueDuMur: NSWindow.StyleMask = [.borderless, .fullSizeContentView]

    @MainActor private static func couvrir(_ w: NSWindow, _ dalle: NSScreen) {
        let id = ObjectIdentifier(w)
        let neuve = couvertes[id] == nil
        if neuve { couvertes[id] = w.styleMask }
        ClavierSansTitre.accorder(w)
        if w.styleMask != masqueDuMur { w.styleMask = masqueDuMur }
        w.level = niveauDuMur
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenNone]
        w.isMovable = false
        w.isMovableByWindowBackground = false
        w.isRestorable = false   // sinon macOS remet l'ancien plein écran au lancement suivant
        w.hasShadow = false
        if w.frame != dalle.frame { Fenetres.poser(w, cadre: dalle.frame, reduit: neuve) }
        if neuve { Fenetres.montrerSansPrendreLaMain(w) }
    }

    @discardableResult
    @MainActor private static func decouvrir(_ w: NSWindow) -> Bool {
        guard let masque = couvertes.removeValue(forKey: ObjectIdentifier(w)) else { return false }
        w.styleMask = masque
        ClavierSansTitre.retirer(w)
        w.level = .normal
        w.collectionBehavior = [.fullScreenPrimary]
        w.isMovable = true
        w.isRestorable = true
        w.hasShadow = true
        return true
    }

    /// Pas d'écran du mur : une fenêtre ordinaire, ses boutons, et le plein écran possible (bouton vert).
    @MainActor private static func liberer(_ w: NSWindow, devant: Bool) {
        let couvrait = decouvrir(w)
        feux(w, caches: false)
        w.isMovableByWindowBackground = true
        w.collectionBehavior.insert(.fullScreenPrimary)
        if couvrait, let zone = NSScreen.screens.first?.visibleFrame {
            let t = NSSize(width: 960, height: 540)
            Fenetres.poser(w, cadre: NSRect(x: zone.midX - t.width / 2, y: zone.midY - t.height / 2, width: t.width, height: t.height),
                           reduit: true)
            if !devant { Fenetres.rangerDerriere(w) }
        }
        ModeBanc.poser(w)   // banc : hors de la dalle murale (sans effet autrement)
    }

    @MainActor private static func feux(_ w: NSWindow, caches: Bool) {
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = caches }
    }

    /// Réglages, une alerte ou un panneau d'enregistrement ouverts sur l'écran du mur seraient cachés DESSOUS, et une alerte
    /// invisible fige l'app. Ils montent d'un cran, et reprennent leur niveau en changeant d'écran.
    @MainActor private static func garderAuDessus(_ autre: NSWindow, du mur: NSWindow) {
        guard autre !== mur else { return }
        let id = ObjectIdentifier(autre)
        if couvertes[ObjectIdentifier(mur)] != nil, autre.screen == mur.screen {
            guard autre.level <= niveauDuMur else { return }
            montees[id] = autre.level
            autre.level = NSWindow.Level(rawValue: niveauDuMur.rawValue + 1)
        } else if let avant = montees.removeValue(forKey: id) {
            autre.level = avant
        }
    }
}

/// AppKit refuse le clavier à toute fenêtre sans titre (macOS 27, quel que soit le reste du masque) : la recherche du mur ne
/// recevrait plus rien. Une sous-classe suffirait, mais SwiftUI crée la fenêtre lui-même : la réponse se pose donc sur sa classe,
/// et ne change que pour les fenêtres inscrites ici.
@MainActor enum ClavierSansTitre {
    private static var inscrites = Set<ObjectIdentifier>()
    private static var classes = Set<ObjectIdentifier>()

    static func accorder(_ w: NSWindow) {
        inscrites.insert(ObjectIdentifier(w))
        let classe: AnyClass = type(of: w)
        guard classes.insert(ObjectIdentifier(classe)).inserted else { return }
        for geste in [#selector(getter: NSWindow.canBecomeKey), #selector(getter: NSWindow.canBecomeMain)] {
            guard let methode = class_getInstanceMethod(classe, geste) else { continue }
            typealias Reponse = @convention(c) (NSWindow, Selector) -> Bool
            let avant = unsafeBitCast(method_getImplementation(methode), to: Reponse.self)
            let apres: @convention(block) (NSWindow) -> Bool = { f in
                MainActor.assumeIsolated { inscrites.contains(ObjectIdentifier(f)) } || avant(f, geste)
            }
            class_replaceMethod(classe, geste, imp_implementationWithBlock(apres), method_getTypeEncoding(methode))
        }
    }

    static func retirer(_ w: NSWindow) { inscrites.remove(ObjectIdentifier(w)) }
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

    /// Cette fenêtre du mur est-elle de trop ? Un banc peut en ouvrir plusieurs. PUR.
    static func enTrop(dejaLa: Bool, banc: Bool) -> Bool { dejaLa && !banc }

    /// Comment occuper l'écran du mur. PUR.
    enum Pose: Equatable {
        case couvrir
        /// Le plein écran de macOS : sur l'écran principal, une fenêtre au-dessus de tout cacherait les autres apps.
        case pleinEcran
        /// macOS a restauré l'ancien plein écran au lancement : en sortir d'abord.
        case sortirPuisCouvrir
        /// La personne l'a mis en plein écran elle-même.
        case laisser
    }

    static func pose(ecranPrincipal: Bool, enPleinEcran: Bool, premiere: Bool) -> Pose {
        if ecranPrincipal { return enPleinEcran ? .laisser : .pleinEcran }
        guard enPleinEcran else { return .couvrir }
        return premiere ? .sortirPuisCouvrir : .laisser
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
