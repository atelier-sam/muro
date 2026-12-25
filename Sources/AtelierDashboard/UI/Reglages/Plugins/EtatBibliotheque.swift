import SwiftUI
import MonitorEngine

// MARK: - Ce que la bibliothèque retient d'un écran à l'autre
//
// L'état d'ÉCRAN seulement (onglet, recherche, quelle vue est ouverte) : tout ce qui se décide vit dans `ModeleAjoutPlugin`. Il est
// tenu par la page Plugins et non par ses écrans, pour survivre au détour par une page de réglages d'un plugin.

@MainActor
@Observable
final class EtatBibliotheque {
    enum Onglet: String, Hashable { case decouvrir, surLeMur }

    /// Ce qui est dessiné. Chaque cas est UN écran ; l'aperçu passe de l'un à l'autre.
    enum Ecran: Equatable {
        case grille
        /// La liste et la fiche d'avant : tout ce qu'on fait d'un plugin déjà là, et les fonctions livrées.
        case gerer
        case natif(WidgetKind)
        case fiche, connecter, placer
    }

    let ajout: ModeleAjoutPlugin
    var onglet = Onglet.decouvrir
    var recherche = ""
    var gerer = false
    var natif: WidgetKind?

    init(ajout: ModeleAjoutPlugin) { self.ajout = ajout }

    /// L'écran à dessiner, d'après la fiche choisie dans les Réglages et l'étape du parcours.
    func ecran(fiche: String?) -> Ecran {
        if gerer { return .gerer }
        if let natif { return .natif(natif) }
        guard let id = fiche?.pluginDeFiche, let sujet = ajout.sujet, sujet.id == id else { return .grille }
        switch ajout.etape {
        // « Voir » et « accord » sont un SEUL écran : ce que la personne lit est ce qu'elle accepte.
        case .voir?, .accord?: return .fiche
        case .connecter?: return .connecter
        case .placer?: return .placer
        case .fini?, .quitte?, nil: return .grille
        }
    }
}

extension String {
    /// L'identifiant de plugin d'une fiche `plugin:<id>` ; `nil` pour tout le reste.
    var pluginDeFiche: String? { hasPrefix("plugin:") ? String(dropFirst("plugin:".count)) : nil }
}
