import SwiftUI
import AppKit
import MonitorEngine

// MARK: - Réglages > Plugins : la bibliothèque (PLAN §1.10, D-R5 à D-R9)
//
// Un plugin est du CODE TIERS que le Dashboard lance ou dont il lit les données. Cet écran est la seule porte :
//
//  - un plugin jamais approuvé n'est ni lancé ni lu, pas même pour essayer ;
//  - l'accord porte sur ce que la personne VOIT (`PlanApprobationPlugin`, regroupé par `AccordRegroupe`). Si le plugin change
//    pendant qu'elle lit, rien n'est approuvé (`ModelePlugins.approuver` compare les empreintes) ;
//  - une modification du manifeste ou d'un fichier empreint SUSPEND le plugin : il ne tourne plus tant que la personne n'a pas
//    dit oui.
//
// La page est la bibliothèque (`UI/Reglages/Plugins`) ; ses pages de réglages (Musique, Services, les exemplaires…) restent des
// pages ouvertes depuis une fiche (`PagesDesUnitesVue`), pas des entrées du rail.

struct ReglagesPluginsVue: View {
    @Bindable var navigation: NavigationReglages
    let plan: PlanPlugins
    var modele: ModelePlugins
    @Bindable var settings: SettingsStore
    var sources: SourcesReglages = .reelles
    /// Pour les captures : l'instant dont la fraîcheur est jugée.
    var maintenant: Date = Date()
    /// Les formulaires d'exemplaire ouverts : l'état d'écran vit ici (et un test le pilote en le passant).
    @State private var formulaires: FormulairesExemplaire
    @State private var etat: EtatBibliotheque

    /// `etat` : les captures passent un parcours déjà avancé.
    /// Un parcours donné du dehors (les captures) appartient à qui le donne : le quitter n'est pas à cette vue.
    private let parcoursAMoi: Bool

    init(navigation: NavigationReglages, plan: PlanPlugins, modele: ModelePlugins, settings: SettingsStore,
         sources: SourcesReglages = .reelles, maintenant: Date = Date(),
         formulaires: FormulairesExemplaire = FormulairesExemplaire(), etat: EtatBibliotheque? = nil) {
        self.navigation = navigation; self.plan = plan; self.modele = modele; self.settings = settings
        self.sources = sources; self.maintenant = maintenant
        parcoursAMoi = etat == nil
        _formulaires = State(initialValue: formulaires)
        _etat = State(initialValue: etat ?? EtatBibliotheque(ajout: ModeleAjoutPlugin(
            catalogue: sources.catalogue ?? .partage, plugins: modele, mur: sources.mur,
            ajouterUnite: { settings.ajouterUnite($0) })))
    }

    var body: some View {
        Group {
            // `.catalogue` est ce qu'un lien `muro://plugin/<id>` demande : la bibliothèque est cette page.
            if let page = navigation.sousPage, page != .catalogue {
                PagesDesUnitesVue(page: page, retour: { retour(depuis: page) }, settings: settings,
                                  modele: modele, sources: sources, formulaires: formulaires, maintenant: maintenant)
                    .id(page.id)
            } else {
                BibliothequeVue(navigation: navigation, etat: etat, plan: plan, modele: modele, settings: settings,
                                sources: sources, maintenant: maintenant)
            }
        }
        // Une page de réglages qui s'ouvre sur la fiche, et la liste qui revient, se fondent (audit H4).
        .porte(.reglagesBlocs, value: navigation.sousPage?.id)
        .onAppear {
            let ajout = etat.ajout
            // La rubrique aussi : une page quittée peut mettre un moment à disparaître, et ne protège plus rien. Rien à retirer en partant.
            navigation.saisieEnCours = { [weak ajout, weak navigation] in
                navigation?.section == .plugins && ajout?.occupe == true
            }
        }
        // Changer de section ou fermer la fenêtre abandonne l'ajout : rien n'en reste.
        .onDisappear { abandonner() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { n in
            if (n.object as? NSWindow)?.frameAutosaveName == "AtelierDashboard.Reglages.refonte" {
                navigation.fiche = nil
                abandonner()
            }
        }
    }

    private func abandonner() {
        guard parcoursAMoi else { return }
        let ajout = etat.ajout
        Task { await ajout.quitter() }
    }

    /// On revient d'une page de réglages sur la fiche d'où elle s'est ouverte : celle de « Gérer ».
    private func retour(depuis page: SousPageReglages) {
        navigation.fiche = page.idFiche ?? navigation.fiche
        etat.gerer = page.idFiche != nil
        navigation.sousPage = nil
    }
}
