import CoreGraphics
import Foundation

// Le VOL de la musique entre la tuile et l'Ambient (V1.7 étape 4, retouche du 23/11). Avec un gabarit de plugin sur les
// deux surfaces, les blocs que les deux ont en commun (la pochette, le titre, l'artiste…) ne voyagent PAS avec la bande du
// carrousel : ils glissent d'un cadre à l'autre en position et en taille, dans une couche posée AU-DESSUS de la bande, par la
// même courbe que la bande (AGENTS.md : « élément partagé entre deux états : transition continue de position et de taille,
// jamais de fondu »). Les blocs d'un seul côté se fondent sur place (`PlanGlissementMusique`).
//
// Ce fichier est la décision, PURE : quand le film se joue, où il en est, quand les copies de page se taisent. La vue
// (`VolMusiqueCouche`) ne fait que la peindre.

/// L'état du film : un avancement visé et la permission de le jouer.
struct EtatVolMusique: Equatable, Sendable {
    /// Où va le film : 0 = la page de la tuile, 1 = l'Ambient. Il ne bouge QUE par un passage direct entre les deux ;
    /// la valeur animée, elle, est celle que SwiftUI interpole d'une cible à l'autre (la même courbe que la bande).
    var cible: Double = 0
    /// Le film est-il joué pour ce passage ? Faux pour tout passage qui ne relie pas directement la tuile et l'Ambient
    /// (le mur glisse alors comme il l'a toujours fait), et quand le gabarit d'une des deux surfaces est celui du Dashboard.
    var enVol: Bool = false
}

enum PlanVolMusique {
    /// En deçà de cet écart au repos (0 ou 1), la couche n'est plus peinte et la copie de la page reprend sa place : à ce
    /// point les deux dessins sont identiques au pixel (même plan, mêmes cadres), la passation ne se voit pas.
    static let seuil = 0.0005

    /// L'état après un changement de page regardée.
    ///
    /// - Parameters:
    ///   - de: la page regardée avant (nil au premier affichage).
    ///   - vers: la page regardée maintenant.
    ///   - pageTuile: la page du mur qui porte la tuile de musique (le Dashboard, ou sa page 2) ; nil si le gabarit de la tuile
    ///     ou de l'Ambient est celui du Dashboard (rien à glisser par identité de bloc).
    static func apres(_ e: EtatVolMusique, de: DashPage?, vers: DashPage, pageTuile: DashPage?) -> EtatVolMusique {
        // La cible suit toujours la page regardée (l'Ambient = 1, tout le reste = 0) : le prochain film part ainsi du bon bord,
        // même après un détour par d'autres pages. Seuls les passages DIRECTS tuile ↔ Ambient jouent le film.
        let cible: Double = vers == .ambient ? 1 : 0
        guard let pageTuile, let de, (de == pageTuile && vers == .ambient) || (de == .ambient && vers == pageTuile) else {
            return EtatVolMusique(cible: cible, enVol: false)
        }
        return EtatVolMusique(cible: cible, enVol: true)
    }

    /// Le film se joue-t-il à cet avancement ? Alors les copies de la tuile et de l'Ambient (celles de leurs pages) se taisent
    /// ET la couche est peinte : une seule question pour les deux, donc jamais les deux dessins ensemble ni aucun des deux.
    /// Au repos et pendant un passage sans film : les copies seules.
    static func copieCachee(avancement a: Double, enVol: Bool) -> Bool {
        enVol && a > seuil && a < 1 - seuil
    }

    // MARK: Capture en plein vol

    /// Un vol FIGÉ à un instant : ce que les captures et les tests posent pour voir le film à 25, 50, 75 % de sa courbe sur la
    /// vraie hiérarchie du mur, sans attendre un ressort qu'une fenêtre occultée ne joue pas.
    struct Fige: Equatable, Sendable {
        /// La page quittée et la page rejointe.
        let depuis: DashPage
        let vers: DashPage
        /// L'avancement de la bande de `depuis` vers `vers`, déjà passé par la courbe du mouvement (un ressort peut dépasser 1).
        let avancement: Double

        /// Le rang affiché de la bande (virgule) : entre le rang de `depuis` et celui de `vers`.
        func rang(_ pages: [DashPage]) -> Double? {
            guard let a = pages.firstIndex(of: depuis), let b = pages.firstIndex(of: vers) else { return nil }
            return Double(a) + (Double(b) - Double(a)) * avancement
        }
    }

    /// L'état du film pour un vol figé : la cible reste celle de la page rejointe, l'avancement du film est celui du vol vu
    /// du côté de la tuile (0 = tuile, 1 = Ambient), `enVol` selon la même règle que le vrai passage.
    static func etatFige(_ f: Fige, pageTuile: DashPage?) -> (etat: EtatVolMusique, avancement: Double) {
        let etat = apres(EtatVolMusique(), de: f.depuis, vers: f.vers, pageTuile: pageTuile)
        // Vu du côté de la tuile : de la tuile vers l'Ambient l'avancement va de 0 à 1, dans l'autre sens de 1 à 0.
        let a = f.vers == .ambient ? f.avancement : 1 - f.avancement
        return (etat, a)
    }
}
