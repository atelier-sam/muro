import Foundation
import MonitorEngine
import os

// Les noms et pictogrammes des widgets, tels que les Réglages les disent. Une seule table : l'éditeur du mur,
// son aperçu et les phrases d'alerte la lisent.

enum TitresWidgets {

    /// Ce que l'on sait d'un plugin pour le nommer : son nom (celui du manifeste, assaini) et ce qu'il dessine.
    struct FichePlugin: Equatable, Sendable {
        let nom: String
        let composant: ComposantPlugin
    }

    /// Les plugins que le modèle a découverts. Une table PARTAGÉE parce que des phrases pures (`Reparation.phrase`,
    /// `EditionMur.Refus.phrase`) nomment des widgets sans connaître le modèle des plugins ; le modèle la remplit à
    /// chaque découverte. Un plugin inconnu est nommé par son identifiant (le nom de son dossier), jamais par rien.
    private static let fichesPlugins = OSAllocatedUnfairLock<[String: FichePlugin]>(initialState: [:])

    static func connaitre(plugins fiches: [String: FichePlugin]) {
        fichesPlugins.withLock { $0 = fiches }
    }

    static func fiche(plugin id: String) -> FichePlugin? { fichesPlugins.withLock { $0[id] } }

    /// Le nom que l'unité déclare (`ModuleUnite.titre`, P1) ; un widget qu'aucune unité enregistrée ne porte est nommé
    /// par son identifiant, jamais par rien.
    static func titre(_ kind: WidgetKind) -> String { RegistreModules.module(kind)?.titre ?? kind.rawValue }

    /// Le pictogramme que l'unité déclare ; celui d'un module pour un widget inconnu.
    static func symbole(_ kind: WidgetKind) -> String {
        RegistreModules.module(kind)?.symbole ?? symbole(composant: nil)
    }

    static func titre(_ ref: WidgetRef) -> String {
        switch ref {
        case .natif(let kind): titre(kind)
        case .plugin(let id, let exemplaire):
            // La fiche est rangée sous la clé de l'EXEMPLAIRE (`plugin#exemplaire`) : « Sonde · Salon ». Un plugin que
            // personne n'a découvert est nommé par son dossier (et son exemplaire quand ce n'est pas le principal).
            fiche(plugin: "\(id)#\(exemplaire)")?.nom
                ?? (exemplaire == ExemplairePlugin.principal ? id : "\(id) · \(exemplaire)")
        }
    }

    static func symbole(_ ref: WidgetRef) -> String {
        switch ref {
        case .natif(let kind): symbole(kind)
        case .plugin(let id, let exemplaire): symbole(composant: fiche(plugin: "\(id)#\(exemplaire)")?.composant)
        }
    }

    /// Le pictogramme d'un plugin dit ce qu'il dessine ; un plugin inconnu a celui d'un module.
    static func symbole(composant: ComposantPlugin?) -> String {
        switch composant {
        case .stat?: "number"
        case .list?: "list.bullet"
        case .status?: "checkmark.seal"
        case .gauge?: "gauge.with.dots.needle.33percent"
        case .text?: "text.alignleft"
        case nil: "puzzlepiece.extension"
        }
    }
}
