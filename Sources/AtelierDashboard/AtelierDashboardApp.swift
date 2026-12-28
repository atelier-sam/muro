import SwiftUI
import AppKit
import MonitorEngine
import os

@MainActor protocol MoteurDeSurveillance {
    func start() async
    func stop()
}

extension EngineRuntime: MoteurDeSurveillance {}

/// Le moteur de surveillance et ce qui le commande : UN par processus. Il tourne DANS l'app (plus de watchdog séparé), et sa
/// boucle ne dépend d'aucune fenêtre : les alertes partent même mur fermé ou écran éteint.
@MainActor final class Surveillance {
    static let partage = Surveillance(licence: .partage, engine: EngineRuntime())

    private let engine: any MoteurDeSurveillance
    /// `nil` : le produit ne se vend pas, rien n'arrête jamais le moteur.
    private let licence: ModeleLicence?

    init(licence: ModeleLicence?, engine: any MoteurDeSurveillance) {
        self.licence = licence; self.engine = engine
    }

    /// Le SEUL endroit qui démarre ou arrête le moteur. Il lit l'état du moment : l'ordre des appels ne compte pas, et le
    /// répéter ne lance pas un second moteur. Un banc n'en a aucun (`GardeBancTests` lit cette garde).
    func conduire() async {
        guard !ModeBanc.actif else { return }
        guard licence?.murArrete != true else { engine.stop(); return }
        await engine.start()     // l'app fait elle-même la surveillance
    }

    /// Un produit vendu seulement, une fois au lancement : compter l'essai, et tenir le moteur à ce que dit la licence, mur ouvert
    /// ou fermé. Le moteur démarre AVANT la lecture : le trousseau peut attendre une réponse que personne n'est là pour donner.
    @discardableResult
    func suivreLaLicence(canaux: [CanalDAlerte]) -> Task<Void, Never>? {
        guard let licence else { return nil }
        licence.canaux = canaux
        licence.quandLeMurChange = { [weak self] in Task { await self?.conduire() } }
        return Task { await conduire(); await licence.boucle() }
    }
}

/// L'application (le mur et les Réglages ; rien dans la barre des menus, retiré le 28/12). Depuis P2a elle vit dans la BIBLIOTHÈQUE : le point d'entrée
/// `@main` est celui de l'exécutable (`Sources/AtelierDashboardApp/Lancement.swift`), qui lie ses unités puis la lance.
/// `package` : seuls le type, `init()` et `body` (les témoins de `App`) sont vus de l'exécutable.
public struct AtelierDashboardApp: App {
    /// Le clic sur l'icône du Dock (`ClicDock`) : ouvre les Réglages quand le mur est là, rouvre le mur sinon.
    @NSApplicationDelegateAdaptor(DelegueApp.self) private var delegue
    @State private var settings: SettingsStore
    /// Le canal des tâches de fond des unités et du raccourci global. Aucune vue ne l'affiche : ses avertissements vont au
    /// journal (`ToastCenter.journal`).
    @State private var toaster = ToastCenter()
    // Les démons des unités (la synchronisation des cookies…) sont l'état de LEUR unité, démarrés par leurs tâches de
    // fond (`RegistreUnites.lancerTachesDeFond`, P1c) : l'app ne les nomme plus.

    public init() {
        let settings = SettingsStore()
        _settings = State(initialValue: settings)
        LangueEnService.poser()  // avant la première phrase, captures comprises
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
        // Ici et pas dans une fenêtre : fermer le mur annule ses tâches, l'essai ne se compterait plus.
        Surveillance.partage.suivreLaLicence(canaux: Self.canauxDAlerte(settings))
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

    /// Vraie dans tous les cas : essai terminé, licence retirée, ou licence qui ne reconnaît pas ce Mac.
    static var phraseDePause: String { L("\(IdentiteProduit.courante.nomAffiche) est en pause, les alertes aussi.") }

    /// Où partent les alertes de services, pour y dire une fois que le mur arrêté les met en pause.
    private static func canauxDAlerte(_ settings: SettingsStore) -> [CanalDAlerte] {
        let phrase = phraseDePause
        return [CanalDAlerte(id: "mac") { if settings.notifyIncidents { Notifier.pause(phrase) }; return true },
                CanalDAlerte(id: "telegram") { await EngineRuntime.direSurTelegram(phrase) }]
    }

    /// Le raccourci global que déclare une unité (⌥⌘P → « chercher un projet » sur le mur). Un échec ne se tait pas :
    /// journal (dans `RaccourciGlobalDuMur`) et ce que l'unité en fait (le bandeau de sa page).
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
                // La porte des Réglages (clic du Dock, engrenage, liens) : des fermetures statiques, qui survivent au mur fermé.
                .modifier(PoseClicDock(settings: settings))
                // Les tâches de fond de l'app DU MUR. Un banc (`ModeBanc`, `--banc-sans-moteur`) n'en lance AUCUNE : ni
                // surveillance (alertes en double), ni cookies, ni drapeau d'ouverture du gestionnaire de secrets, ni raccourci global, ni relance.
                // `GardeBancTests` lit chaque lancement : un de plus, non gardé, fait rougir.
                .task { await Surveillance.partage.conduire() }   // sans effet si elle tourne déjà
                .task { guard !ModeBanc.actif else { return }; await RegistreUnites.lancerTachesDeFond(toaster) } // celles des unités (le drapeau du gestionnaire de secrets)
                .task { guard !ModeBanc.actif else { return }; enregistrerRaccourciProjets() } // ⌥⌘P : le mur, page Agents, champ actif
                .task { guard !ModeBanc.actif else { return }; MisesAJour.service?.demarrer() }   // un produit publié seulement
                .task { guard !ModeBanc.actif else { return }; await GardeRendu.boucle() }     // textes vides → réparation seule (cf. GardeRendu)
                // #72 A6 : un mur jamais composé ouvre l'accueil sur l'écran du Mac (jamais sur un banc ; le mur tourne derrière).
                .task { guard !ModeBanc.actif else { return }; FenetreAccueil.ouvrirSiNecessaire(settings: settings) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 540) // écran Wokyis 960×540 (HiDPI) ; responsive
        .commands { CommandesDuMur(settings: settings) }
    }
}

/// Le menu de l'application. Il vit autant qu'elle, mur fermé compris : c'est donc ici que se prend l'action qui rouvre le
/// mur (`FenetreMurale.rouvrir`, servie par le clic du Dock).
private struct CommandesDuMur: Commands {
    let settings: SettingsStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let _ = poserLaReouverture()
        // ⌘, : la fenêtre de Réglages UNIQUE.
        CommandGroup(replacing: .appSettings) {
            Button(L("Réglages…")) {
                FenetreReglages.show(cible: .general, settings: settings)
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        // #72 : arranger le mur directement sur lui (aussi par un appui long sur une carte).
        CommandGroup(after: .appSettings) {
            Button(L("Arranger le mur")) { DemandeArrangement.demander() }
            Button(L("Partager mon mur…")) { FenetrePartage.ouvrir() }
            // #72 A6 : l'accueil, revu à volonté (le mur reste composé : rien ne se rouvre seul au lancement suivant).
            Button(L("Revoir l'accueil")) { FenetreAccueil.montrer(settings: settings) }
            if let service = MisesAJour.service {
                Button(L("Rechercher les mises à jour…")) { service.chercher() }.disabled(!service.disponible)
            }
        }
    }

    private func poserLaReouverture() {
        let ouvrir = openWindow
        FenetreMurale.rouvrir = { ouvrir(id: FenetreMurale.idScene) }
    }
}
