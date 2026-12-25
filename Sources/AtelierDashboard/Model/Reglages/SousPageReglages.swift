import Foundation
import MonitorEngine

// MARK: - Une page de réglages d'un plugin (PLAN §1.10, D-R6)
//
// Musique, Services, Raccourcis, Cookies, Autorisations, la caisse… ne sont plus des entrées du rail : ce sont les réglages de
// LEUR plugin, ouverts depuis sa fiche. Ce type est la forme COMMUNE de ces pages (un identifiant, un titre, une phrase, une
// icône, la fiche d'où l'on vient). Il ne connaît aucune unité : celles qui ont des pages les déclarent dans
// `DeclarationsUnites.swift`, le seul fichier (avec `PagesDesUnitesVue`) qui les nomme.

public struct SousPageReglages: Hashable, Sendable {
    /// Stable : un lien direct s'y fie (`musique`, `exemplaires:lampe`).
    let id: String
    let titre: String
    /// Ce qu'on y règle, en une phrase (sous le titre de la page et dans la ligne de la fiche).
    let resume: String
    let icone: IconeReglage
    /// L'unité du registre dont la fiche porte cette page : le retour d'une page ramène à SA fiche. `nil` : un plugin du
    /// dossier, dont la fiche se retrouve par `pluginId`.
    let uniteId: String?
    let pluginId: String?

    public init(id: String, titre: String, resume: String, icone: IconeReglage, uniteId: String? = nil, pluginId: String? = nil) {
        self.id = id; self.titre = titre; self.resume = resume; self.icone = icone
        self.uniteId = uniteId; self.pluginId = pluginId
    }

    /// Les exemplaires et les jetons d'un plugin du dossier (le formulaire de son manifeste).
    static func exemplaires(pluginId: String) -> SousPageReglages {
        SousPageReglages(id: "exemplaires:\(pluginId)", titre: L("Exemplaires"),
                         resume: L("Les réglages et les jetons de chaque exemplaire"), icone: .plugins, pluginId: pluginId)
    }

    /// V5 : la galerie du catalogue des plugins publiés, ouverte depuis l'en-tête de Réglages › Plugins. Elle n'appartient à
    /// aucune fiche : le retour ramène à la fiche qui était choisie.
    static let catalogue = SousPageReglages(id: "catalogue", titre: L("Bibliothèque"),
                                            resume: L("Les plugins publiés et signés, à installer ou à mettre à jour"), icone: .plugins)

    /// L'identifiant de la fiche d'où la page s'ouvre (celui de `PlanPlugins`).
    var idFiche: String? {
        if let u = uniteId { return "natif:\(u)" }
        if let p = pluginId { return "plugin:\(p)" }
        return nil
    }
}
