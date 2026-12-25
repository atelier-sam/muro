import SwiftUI
import AppKit
import MonitorEngine

// MARK: - La fenêtre de Réglages : UNE, ouverte par ⌘,, le bouton Paramètres du popover et le voyant cookies
//
// `FenetreReglages.show` crée la fenêtre une fois et la réutilise : un second appel (autre bouton, autre cible) ramène la même
// fenêtre au premier plan SUR la cible demandée. Elle remplace la scène `Settings` de SwiftUI (qui doublait la fenêtre) et
// l'ancien `SettingsWindow`.
//
// Depuis la refonte (PLAN §1.10) la fenêtre est celle de la planche de référence : une barre de titre transparente, un rail de sept
// entrées en trois groupes, et des pages faites de primitives (`UI/Reglages/Primitives`). Aucune page ne pose une couleur, une
// police ou un arrondi : tout vient du thème en service par `jetonsReglages`.

@MainActor
public enum FenetreReglages {
    private static var fenetre: NSWindow?
    /// Le modèle de navigation de la fenêtre ouverte : un second `show` change sa cible.
    private static var navigation: NavigationReglages?

    /// Tout ce qui passe ici vient du DEHORS de la fenêtre (Dock, menu, lien, voyant du mur) : `demander`, jamais `aller`.
    public static func show(cible: CibleReglages = .general, settings: SettingsStore) {
        if let fenetre, let navigation {
            navigation.demander(cible)
            ramenerSousLePointeur(fenetre)
            Fenetres.montrer(fenetre)
            NSApplication.shared.activate(ignoringOtherApps: true)
            return
        }
        let nav = NavigationReglages(cible: cible)
        let hote = NSHostingController(
            // Le démon des cookies est celui de son unité (P1c), et ses pages le prennent elles-mêmes (P1d) : la fenêtre ne le
            // porte plus.
            rootView: ReglagesHoteVue(navigation: nav, settings: settings).mouvementSysteme().themeDuMur(settings))
        // La vue ne laisse pas SwiftUI redimensionner la fenêtre : la planche mesure 1100 × 650 et c'est ce qu'on ouvre.
        hote.sizingOptions = []
        let win = Fenetres.creer(contenu: hote)
        win.title = L("Réglages — \(IdentiteProduit.courante.nomAffiche)")
        win.styleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
        // La barre de titre est transparente : le rail et la page montent dessous, les trois pastilles du système flottent
        // sur le rail comme sur la planche. Le titre reste (Mission Control, VoiceOver), invisible.
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        // PAS `isMovableByWindowBackground` : déplaçable par tout son fond, la fenêtre pouvait prendre pour elle le glissé
        // d'un curseur (« Le fond bat avec la musique ») ; 30/11 : « la plupart des options ne fonctionnent pas ». Elle se
        // déplace par la bande du haut, comme toute fenêtre du Mac.
        win.isMovableByWindowBackground = false
        win.setContentSize(NSSize(width: Dimensions.largeur, height: Dimensions.hauteur))
        win.contentMinSize = NSSize(width: Dimensions.largeurMin, height: Dimensions.hauteurMin)
        win.center()
        win.isReleasedWhenClosed = false
        win.setFrameAutosaveName("AtelierDashboard.Reglages.refonte")
        fenetre = win
        navigation = nav
        ramenerSousLePointeur(win)   // après l'autosave, qui peut la remettre sur le petit écran du mur
        Fenetres.montrer(win)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// POURQUOI (30/11 : « Et c'est où, réglage ? Je ne vois toujours rien. ») : la fenêtre s'ouvrait à la place
    /// mémorisée par l'autosave, sur le petit écran Wokyis, PAR-DESSUS le mur, pendant que la personne regardait le grand écran.
    /// Elle s'ouvre désormais sur l'écran où est le pointeur (celui du clic : Dock, barre des menus, ⌘,).
    private static func ramenerSousLePointeur(_ win: NSWindow) {
        let ecrans = NSScreen.screens.map { (cadre: $0.frame, visible: $0.visibleFrame) }
        if let cadre = cadreSousLePointeur(cadre: win.frame, ecrans: ecrans, pointeur: NSEvent.mouseLocation) {
            Fenetres.poser(win, cadre: cadre)   // visible, elle glisse jusqu'à l'écran du pointeur ; pas encore, posée d'un coup
        }
    }

    /// La décision, PURE (`FenetreReglagesPlacementTests`) : nil si la fenêtre est déjà sur l'écran du pointeur (on ne la
    /// déplace pas sous la main de la personne) ou si le pointeur n'est sur aucun écran ; sinon le cadre centré dans la zone
    /// visible de cet écran, réduit à cette zone si l'écran est plus petit que la fenêtre.
    nonisolated static func cadreSousLePointeur(cadre: NSRect, ecrans: [(cadre: NSRect, visible: NSRect)],
                                                pointeur: NSPoint) -> NSRect? {
        guard let ecran = ecrans.first(where: { NSPointInRect(pointeur, $0.cadre) }) else { return nil }
        if NSPointInRect(NSPoint(x: cadre.midX, y: cadre.midY), ecran.cadre) { return nil }
        let zone = ecran.visible
        let largeur = min(cadre.width, zone.width), hauteur = min(cadre.height, zone.height)
        return NSRect(x: (zone.midX - largeur / 2).rounded(), y: (zone.midY - hauteur / 2).rounded(),
                      width: largeur, height: hauteur)
    }

    /// Les dimensions de la fenêtre : celles de la planche, celles des captures aussi (un seul endroit).
    enum Dimensions {
        static let largeur: CGFloat = 1100
        static let hauteur: CGFloat = 650
        static let largeurMin: CGFloat = 1000
        static let hauteurMin: CGFloat = 600
        static let largeurRail: CGFloat = 232
    }
}

/// Où la fenêtre en est : la section affichée, et dans Plugins ou Thèmes la fiche choisie et la page de réglages ouverte.
@MainActor
@Observable
final class NavigationReglages {
    var section: SectionReglages
    /// L'identifiant de la fiche choisie (`natif:services`, `plugin:lampe`, `theme:Atelier`) ; `nil` = la première de la liste.
    var fiche: String?
    /// La page de réglages d'un plugin, ouverte par-dessus sa fiche.
    var sousPage: SousPageReglages?

    init(cible: CibleReglages = .general) {
        section = cible.section; fiche = cible.fiche; sousPage = cible.sousPage
    }

    convenience init(section: SectionReglages) { self.init(cible: CibleReglages(section)) }

    var cible: CibleReglages { CibleReglages(section, fiche: fiche, sousPage: sousPage) }

    /// Une autre section : la fiche et la page d'avant ne la suivent pas.
    func aller(_ section: SectionReglages) { aller(CibleReglages(section)) }

    /// Un geste de la personne DANS la fenêtre : il l'emporte toujours, même sur une saisie en cours.
    func aller(_ cible: CibleReglages) {
        section = cible.section; fiche = cible.fiche; sousPage = cible.sousPage; murChoisi = nil
    }

    /// Une demande venue du DEHORS. Pendant une saisie que la page tient (« Connecter », « Placer »), la fenêtre revient devant et rien
    /// d'autre ne bouge : un clic sur le Dock ou le lien d'un site n'efface pas une clé à moitié tapée.
    func demander(_ cible: CibleReglages) {
        guard saisieEnCours?() != true else { return }
        aller(cible)
    }

    /// Posée par la page affichée, le temps qu'elle l'est : a-t-elle une saisie à protéger, à cet instant ?
    @ObservationIgnored var saisieEnCours: (@MainActor () -> Bool)?

    /// La tuile que la Disposition choisit en s'ouvrant (« Placer sur le mur » après une approbation) : sur SA page (hors du
    /// mur pour un plugin qui vient d'arriver), déjà sélectionnée. Remis à nil par toute autre navigation.
    private(set) var murChoisi: WidgetRef?

    func placerSurLeMur(_ ref: WidgetRef) {
        aller(.disposition)
        murChoisi = ref
    }
}

// MARK: - Le contenu

/// Les modèles que la fenêtre montre, injectables : la vraie fenêtre prend les partagés, les captures
/// y mettent des données FICTIVES (une capture ne montre jamais les données réelles de la personne).
public struct SourcesReglages {
    var mur: ModeleDispositionMur
    var plugins: ModelePlugins
    var raccourcis: ModeleRaccourcis
    var applications: ApplicationsInstallees
    var modulesImposes: [any WidgetModule]?
    var modeleServices: () -> ModeleVisibiliteServices
    /// Imposés par les captures (état FICTIF) ; `nil` = l'état réel de ce Mac.
    var poses: [SecretKey: Bool]? = nil
    /// Réglages › Connexions, pour les captures : le connecteur dont les champs sont déjà dépliés, celui dont la fiche demande
    /// déjà « Retirer X ? ».
    var connecteurOuvert: IdConnecteur? = nil
    var retraitDemande: IdConnecteur? = nil
    /// La bibliothèque des connecteurs ; les captures y mettent un modèle FICTIF (retraits dans un domaine jetable, faux
    /// trousseau). `nil` = le modèle partagé.
    var bibliotheque: ModeleBibliotheque? = nil
    /// Ce que les captures injectent dans les pages des unités, par type (un démon, une liste lue sur ce Mac) : la fenêtre ne
    /// les nomme pas, chaque page lit le sien. Vide = l'état réel de ce Mac.
    public var injections = InjectionsReglages()
    var identifiantChat: (@Sendable () async -> String)? = nil
    /// La santé des sources de musique ; les captures y mettent un état FICTIF. `nil` = l'état partagé du mur (un état
    /// `@MainActor` ne se nomme pas ici : ce type n'est pas isolé).
    var etatMusique: EtatMusique? = nil
    /// `nil` = on regarde si l'adaptateur est dans l'application.
    var adaptateurLivre: Bool? = nil
    /// Les connexions que l'application mène elle-même ; les captures y mettent un modèle FICTIF (sans connexion réelle :
    /// rien n'est lu au trousseau). `nil` = le modèle partagé.
    var connexionsApp: ModeleConnexionsApp? = nil
    /// L'ouverture à la connexion (Général) ; `nil` = macOS. Un test y met un faux : il ne s'inscrit jamais à la connexion.
    var serviceOuverture: (any ServiceOuverture)? = nil
    /// Les écrans branchés (Général) ; `nil` = ceux de ce Mac. Un essai ou une capture y met des écrans inventés.
    var ecrans: [EcranBranche]? = nil
    /// Le centre de notifications (Notifications) ; `nil` = macOS. Un test y met un faux : il ne demande jamais rien à macOS.
    var centreNotifications: (any CentreNotificationsMac)? = nil
    /// V5 : le catalogue des plugins (Plugins › Catalogue) ; les captures y mettent un modèle FICTIF (index signé par une clé
    /// de TEST, faux téléchargeur, dossier jetable). `nil` = le modèle partagé (configuration officielle).
    var catalogue: ModeleCatalogue? = nil
    /// La bibliothèque déjà ouverte sur un écran (les captures d'un parcours avancé) ; `nil` = un parcours neuf.
    var bibliothequeOuverte: EtatBibliotheque? = nil
    /// L'essai et la licence ; les captures y mettent un état FICTIF. `nil` = le modèle partagé, qui n'existe que si le produit se vend.
    var licence: ModeleLicence? = nil
    /// La page Aide ; les captures y mettent un rapport FICTIF et des gestes sans effet. `nil` = le vrai Mac.
    var aide: ModeleAide? = nil

    @MainActor static var reelles: SourcesReglages {
        SourcesReglages(mur: .partage, plugins: .partage, raccourcis: .partage, applications: .partage,
                        modulesImposes: nil, modeleServices: { ModeleVisibiliteServices() })
    }
}

struct ReglagesHoteVue: View {
    @Bindable var navigation: NavigationReglages
    let settings: SettingsStore
    var sources: SourcesReglages = .reelles
    var scenarioInitial = "musique"
    /// Posés par les captures : la page et le widget choisis de l'éditeur du mur, et l'heure de son aperçu.
    var pageInitiale: PageMur = .premiere
    var selectionInitiale: WidgetRef? = nil
    var maintenant: Date = Date()
    /// Les trois pastilles du rail sont DESSINÉES dans les captures seulement : dans la vraie fenêtre, ce sont celles du système.
    var feuxDessines = false

    var body: some View {
        // La mesure vient de la FENÊTRE, jamais du contenu : une page dont la largeur minimale dépasse la place (six points de
        // trop sur Thèmes, vus à la capture) élargissait la rangée, et la fenêtre la centrait en rognant le rail à gauche. Le
        // contenu prend ce qui reste du rail à la droite et se rogne dedans.
        GeometryReader { g in
            HStack(spacing: 0) {
                RailReglages(groupes: groupesRail, choix: choixSection, feuxDessines: feuxDessines)
                    .frame(width: FenetreReglages.Dimensions.largeurRail)
                // `.id` : chaque section est UNE vue qui arrive et une qui repart (leur état ne se mélange pas), en fondu.
                contenu.id(navigation.section).apparition(.fondu)
                    .frame(width: max(0, g.size.width - FenetreReglages.Dimensions.largeurRail), height: g.size.height,
                           alignment: .topLeading)
                    .clipped()
            }
        }
        // Un changement de section (clic dans le rail, `show(cible:)` d'un raccourci) se fond au lieu de sauter (audit H4) :
        // la porte est sur la racine, au-dessus du contenu qu'elle monte et de l'entrée choisie du rail.
        .porte(.reglagesSection, value: navigation.section)
        .background(FondReglages())
        .jetonsReglages(versionTheme: settings.versionTheme)
        // La barre de titre est transparente : le contenu monte jusqu'en haut de la fenêtre.
        .ignoresSafeArea()
        .frame(minWidth: FenetreReglages.Dimensions.largeurMin, minHeight: FenetreReglages.Dimensions.hauteurMin)
        // Le badge de Plugins compte ce qui attend une décision : il faut avoir lu le dossier avant d'ouvrir la page.
        .task { await sources.plugins.decouvrir() }
    }

    // MARK: Le rail

    private var choixSection: Binding<SectionReglages> {
        Binding(get: { navigation.section }, set: { navigation.aller($0) })
    }

    /// Les trois groupes de la planche ; le badge ambre de Plugins dit combien de lignes attendent une décision.
    private var groupesRail: [GroupeRail<SectionReglages>] {
        let aRegler = planPlugins.aRegler
        return SectionReglages.groupes.map { g in
            GroupeRail(titre: g.titre, entrees: g.sections.map { s in
                EntreeRail(id: s, titre: s.titre, icone: s.icone, badge: s == .plugins ? aRegler : nil)
            })
        }
    }

    private var planPlugins: PlanPlugins {
        PlanPlugins.calculer(natifs: RegistreUnites.versionsDuProduit, plugins: sources.plugins.groupes, ajoutees: settings.unitesAjoutees,
                             bibliotheque: planBibliotheque(lireTrousseau: false))
    }

    // MARK: Le contenu

    @ViewBuilder private var contenu: some View {
        switch navigation.section {
        case .general:
            ReglagesGeneralVue(settings: settings, serviceOuverture: sources.serviceOuverture, ecrans: sources.ecrans)
        case .disposition:
            let choisi = navigation.murChoisi
            ReglagesWidgetsVue(mur: sources.mur, plugins: sources.plugins, modulesImposes: sources.modulesImposes,
                               scenarioInitial: scenarioInitial,
                               pageInitiale: choisi.flatMap { sources.mur.disposition.pose($0)?.page } ?? pageInitiale,
                               selectionInitiale: choisi ?? selectionInitiale, maintenant: maintenant)
                // La page garde sa sélection dans son état : une autre tuile demandée la refait.
                .id(choisi?.cle)
        case .themes:
            ReglagesThemesVue(settings: settings, mur: sources.mur, plugins: sources.plugins,
                              modulesImposes: sources.modulesImposes, scenarioInitial: scenarioInitial)
        case .plugins:
            ReglagesPluginsVue(navigation: navigation, plan: planPlugins, modele: sources.plugins, settings: settings,
                               sources: sources, etat: sources.bibliothequeOuverte)
        case .connexions:
            ReglagesConnexionsVue(navigation: navigation, settings: settings, plan: planBibliotheque(), bibliotheque: bibliotheque,
                                  poses: sources.poses, aRetirerInitial: sources.retraitDemande,
                                  formulaireInitial: sources.connecteurOuvert)
        case .notifications:
            ReglagesNotificationsVue(reglages: settings, identifiantChat: sources.identifiantChat,
                                     centreNotifications: sources.centreNotifications)
        case .avance:
            ReglagesAvanceVue()
        case .licence:
            if let licence = sources.licence ?? .partage { ReglagesLicenceVue(modele: licence) }
        case .aide:
            if let aide = sources.aide ?? ProduitDashboard.aide.map({
                ModeleAide(produit: $0, vendu: ProduitDashboard.vente != nil, groupes: sources.plugins.groupes)
            }) {
                ReglagesAideVue(modele: aide, plugins: sources.plugins)
            }
        }
    }

    /// La bibliothèque des connecteurs, lue par Connexions ET par la fiche d'un plugin (« Utilise : Square (connecté) »).
    /// Une capture (`sources.poses` imposés) ne lit jamais le trousseau. `lireTrousseau` : seule la phrase « où est le
    /// secret » en a besoin (une requête d'attributs par clé) ; l'état d'un connecteur n'en dépend pas, et le rail recalcule
    /// le plan des plugins à chaque rendu.
    private func planBibliotheque(lireTrousseau: Bool = true) -> PlanBibliotheque {
        let poses = sources.poses, lire = lireTrousseau && poses == nil
        return PlanBibliotheque.calculer(natifs: RegistreUnites.versionsDuProduit, plugins: sources.plugins.groupes,
                                         ajoutees: settings.unitesAjoutees, poses: { poses?[$0] ?? settings.isSet($0) },
                                         retires: bibliotheque.retires, parApp: connexionsApp.connectees,
                                         etatsApp: connexionsApp.etats,
                                         dansLeTrousseau: { lire ? SecretStore.dansLeTrousseau($0) : true })
    }

    private var connexionsApp: ModeleConnexionsApp { sources.connexionsApp ?? .partage }
    private var bibliotheque: ModeleBibliotheque { sources.bibliotheque ?? .partage }
}
