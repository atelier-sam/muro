import SwiftUI
import AppKit
import MonitorEngine
import os

/// L'application (le mur, la barre des menus, les Réglages). Depuis P2a elle vit dans la BIBLIOTHÈQUE : le point d'entrée
/// `@main` est celui de l'exécutable (`Sources/AtelierDashboardApp/Lancement.swift`), qui lie ses unités puis la lance.
/// `package` : seuls le type, `init()` et `body` (les témoins de `App`) sont vus de l'exécutable.
public struct AtelierDashboardApp: App {
    /// Le clic sur l'icône du Dock (`ClicDock`) : ouvre les Réglages quand le mur est là, rouvre le mur sinon.
    @NSApplicationDelegateAdaptor(DelegueApp.self) private var delegue
    @State private var settings = SettingsStore()
    /// Moteur de surveillance — tourne DANS l'app (plus de watchdog séparé).
    /// Démarré au lancement ; sa boucle de poll est indépendante des fenêtres
    /// → les alertes partent même fenêtre fermée / écran éteint.
    @State private var engine = EngineRuntime()
    /// Vue de l'état pour la barre des menus (file-poll de l'état que le moteur
    /// écrit). @Observable → la pastille ●N/M + le popover se mettent à jour seuls.
    @State private var statusStore = StateStore()
    /// Toasts du popover (restart conteneur, copie cible, etc.).
    @State private var toaster = ToastCenter()
    // Les démons des unités (la synchronisation des cookies…) sont l'état de LEUR unité, démarrés par leurs tâches de
    // fond (`RegistreUnites.lancerTachesDeFond`, P1c) : l'app ne les nomme plus.

    public init() {
        LangueEnService.poser()   // avant la première phrase, captures comprises
        // Le mode « aperçu d'un plugin » rend un PNG et quitte, AVANT tout le reste : ni moteur, ni gestionnaire de secrets, ni
        // fenêtre, ni registre des plugins (`RenduPlugin`).
        if let code = RenduPlugin.siDemande(CommandLine.arguments) { exit(code) }
        // Même contrat pour les captures de banc du PRODUIT (P4) : son mur de démonstration et ses Réglages, puis quitter.
        if let code = CaptureBanc.siDemande(CommandLine.arguments) { exit(code) }
        // Le mur par priorité d'une COPIE de mur.json, page entière, avant de toucher au vrai fichier (BRIEF 14/12, §9).
        if let code = CaptureMur.siDemande(CommandLine.arguments) { exit(code) }
        Fonts.register()   // Inter, lue dans Contents/Resources, disque interne (cf. Fonts)
        Self.purgerSecretsEnClair()
        // Les secrets (tous dans le gestionnaire de secrets) se lisent en fond, deux à la fois, avant le premier tick :
        // sans ceci une dizaine d'appels au gestionnaire de secrets partaient ensemble au lancement. Ne bloque pas.
        SecretStore.prechauffer()
    }

    /// Un jeton n'a pas le droit de dormir dans UserDefaults (un plist en clair) : s'il y en a un quand même
    /// (version précédente, `defaults write`), il est SUPPRIMÉ, jamais recopié. UNE ligne de journal, sans la
    /// valeur, seulement quand il y avait quelque chose à retirer. Avant tout le reste : rien ne lit plus ces clés.
    private static func purgerSecretsEnClair() {
        let resultat = PurgeSecretsUserDefaults.purger()
        guard let ligne = PurgeSecretsUserDefaults.ligneDeJournal(resultat) else { return }
        IdentiteProduit.journal("secrets")
            .error("\(ligne, privacy: .public)")
    }

    /// Le raccourci global que déclare une unité (⌥⌘P → « chercher un projet » sur le mur). Un échec ne se tait pas :
    /// journal (dans `RaccourciGlobalDuMur`), ce que l'unité en fait (le bandeau de sa page), toast du popover.
    /// (Le nom reste celui que `GardeBancTests` lit.)
    private func enregistrerRaccourciProjets() {
        guard case .failure(let erreur) = RaccourciGlobalDuMur.enregistrer() else { return }
        RegistreUnites.raccourciGlobal?.echec(erreur.phrase)
        toaster.show(erreur.phrase, style: .warning, duration: 8)
    }

    public var body: some Scene {
        WindowGroup(IdentiteProduit.courante.nomAffiche, id: FenetreMurale.idScene) {
            RootView().environment(settings)
                .mouvementSysteme()      // « Réduire les animations » du système, pour tout l'arbre du mur
                // La porte des Réglages posée AUSSI par le mur : posée seulement par l'étiquette de la barre des menus, elle
                // restait vide quand macOS masque l'étiquette (barre pleine) ; le clic du Dock et l'engrenage ne faisaient rien.
                .modifier(PoseClicDock(settings: settings))
                // Les tâches de fond de l'app DU MUR. Un banc (`ModeBanc`, `--banc-sans-moteur`) n'en lance AUCUNE : ni
                // surveillance (alertes en double), ni cookies, ni drapeau d'ouverture du gestionnaire de secrets, ni raccourci global, ni relance.
                // `GardeBancTests` lit chaque lancement : un de plus, non gardé, fait rougir.
                .task {
                    guard !ModeBanc.actif else { return }
                    await engine.start()     // l'app fait elle-même la surveillance
                    statusStore.start()      // alimente la pastille + le popover
                }
                .task { guard !ModeBanc.actif else { return }; await RegistreUnites.lancerTachesDeFond(toaster) } // celles des unités (le drapeau du gestionnaire de secrets)
                .task { guard !ModeBanc.actif else { return }; enregistrerRaccourciProjets() } // ⌥⌘P : le mur, page Agents, champ actif
                .task { guard !ModeBanc.actif else { return }; MisesAJour.service?.demarrer() }   // un produit publié seulement
                .task { guard !ModeBanc.actif else { return }; await GardeRendu.boucle() }     // textes vides → réparation seule (cf. GardeRendu)
                // #72 A6 : un mur jamais composé ouvre l'accueil sur l'écran du Mac (jamais sur un banc ; le mur tourne derrière).
                .task { guard !ModeBanc.actif else { return }; FenetreAccueil.ouvrirSiNecessaire(settings: settings) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 540) // écran Wokyis 960×540 (HiDPI) ; responsive
        .commands {
            // ⌘, : la fenêtre de Réglages UNIQUE (même fenêtre que le bouton du popover).
            CommandGroup(replacing: .appSettings) {
                Button(L("Réglages…")) {
                    FenetreReglages.show(cible: .general, settings: settings)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            // #72 : arranger le mur directement sur lui (aussi par un appui long sur une carte, et dans le popover).
            CommandGroup(after: .appSettings) {
                Button(L("Arranger le mur")) { DemandeArrangement.demander() }
                // #72 A6 : l'accueil, revu à volonté (le mur reste composé : rien ne se rouvre seul au lancement suivant).
                Button(L("Revoir l'accueil")) { FenetreAccueil.montrer(settings: settings) }
                if let service = MisesAJour.service {
                    Button(L("Rechercher les mises à jour…")) { service.chercher() }.disabled(!service.disponible)
                }
            }
        }

        // Barre des menus : pastille ●N/M (label) + popover COMPLET du watchdog
        // (liste services, détail, restart/logs/stats conteneur, unités).
        MenuBarExtra {
            ContentView(store: statusStore, toaster: toaster, settings: settings)
                .mouvementSysteme()
        } label: {
            MenuBarStatusLabel(store: statusStore)
                .modifier(PoseRouvrirMur())
                .modifier(PoseClicDock(settings: settings))
        }
        .menuBarExtraStyle(.window)
    }
}
