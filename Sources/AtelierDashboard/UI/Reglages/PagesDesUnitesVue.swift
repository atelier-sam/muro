import SwiftUI
import MonitorEngine

// MARK: - Les pages de réglages des unités (PLAN §1.10, D-R6, D-R12 ; unités en modules, P1d)
//
// Musique, Services, Raccourcis, Cookies, Autorisations, la caisse et les exemplaires d'un plugin ne sont plus des entrées du rail :
// ce sont les réglages de LEUR plugin, ouverts depuis sa fiche. Ce fichier pose le cadre commun (titre en Playfair italique,
// retour à la fiche) ; le contenu d'une page d'unité est celui qu'ELLE déclare (`UniteDashboard.reglages`), lu par
// `DeclarationsUnites` : il ne nomme aucune unité. Une page d'une unité que le registre n'a pas n'est jamais atteinte : la fiche
// ne la propose pas (`PlanPlugins`).

struct PagesDesUnitesVue: View {
    let page: SousPageReglages
    /// Ramène à la fiche d'où la page s'est ouverte.
    let retour: () -> Void
    @Bindable var settings: SettingsStore
    var modele: ModelePlugins
    var sources: SourcesReglages
    var formulaires: FormulairesExemplaire
    var maintenant: Date = Date()

    var body: some View {
        PageReglages(titre: page.titre, sousTitre: page.resume) {
            BoutonReglage(titre: L("Retour aux plugins"), style: .discret, action: retour)
                .reglage("plugins.retour")
        } contenu: {
            corps
        }
    }

    @ViewBuilder private var corps: some View {
        if let declaree = DeclarationsUnites.page(page.id) {
            declaree.contenu(ContexteReglagesUnite(settings: settings, sources: sources, modele: modele))
        } else if let pluginId = page.pluginId, let groupe = modele.groupes.first(where: { $0.first?.pluginId == pluginId }),
                  let manifeste = groupe.first?.manifeste {
            ExemplairesPluginVue(plugin: pluginId, manifeste: manifeste, entrees: groupe, modele: modele,
                                 formulaires: formulaires, maintenant: maintenant)
        } else {
            CarteReglages {
                LigneReglage(premiere: true) {
                    NomSousReglage(nom: L("Ce plugin n'est plus là"), sous: L("Son dossier a disparu ou son manifeste n'est plus lisible."))
                } droite: { EmptyView() }
            }
        }
    }
}
