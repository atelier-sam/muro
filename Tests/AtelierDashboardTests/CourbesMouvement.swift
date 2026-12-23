import Foundation
@testable import AtelierDashboard

/// La valeur d'un jeton de mouvement à un instant, calculée à la main (les planches de film des captures).
///
/// POURQUOI : une `Animation` SwiftUI ne se lit pas image par image, et une capture hors écran ne sait pas figer un ressort
/// en vol. Les planches de film évaluent donc la vue SANS animation, aux valeurs que la courbe passe à 0, 25, 50, 75 et
/// 100 % de sa durée. La courbe est celle des NOMBRES du jeton (`Mouvement.Jeton.forme`), jamais une copie : changer un
/// jeton change la planche. Ce que SwiftUI joue est la même courbe ; ce fichier n'en est pas la preuve, il la montre.
///
/// - ressort `spring(response:dampingFraction:)` : masse 1, raideur (2π/response)², la réponse à un échelon sous-amortie ;
///   « 100 % » = l'instant où l'écart à la cible reste sous 0,5 % ;
/// - `easeInOut` et `easeOut` : les courbes de Bézier de CSS (0,42 0 0,58 1) et (0 0 0,58 1), résolues par dichotomie.
enum CourbesMouvement {

    /// L'avancement (0 au départ, 1 à la cible ; un ressort peut dépasser 1 un instant) à `t` secondes.
    static func valeur(_ forme: Mouvement.Forme, a t: Double) -> Double {
        guard t > 0 else { return 0 }
        switch forme {
        case let .ressort(reponse, amortissement):
            return ressort(reponse: reponse, amortissement: amortissement, t: t)
        case let .entreSortie(duree):
            return bezier(0.42, 0, 0.58, 1, x: t / duree)
        case let .sortie(duree):
            return bezier(0, 0, 0.58, 1, x: t / duree)
        }
    }

    /// La durée jusqu'au « 100 % » : celle de la courbe, ou l'instant où un ressort s'est posé (écart sous 0,5 %).
    static func duree(_ forme: Mouvement.Forme) -> Double {
        switch forme {
        case let .entreSortie(duree), let .sortie(duree):
            return duree
        case let .ressort(reponse, amortissement):
            var dernier = 0.0
            var t = 0.0
            while t < 5 {
                t += 0.001
                if abs(1 - ressort(reponse: reponse, amortissement: amortissement, t: t)) > 0.005 { dernier = t }
            }
            return dernier + 0.001
        }
    }

    /// L'avancement à `fraction` (0 à 1) de la durée de la courbe.
    static func a(fraction: Double, _ forme: Mouvement.Forme) -> Double {
        valeur(forme, a: fraction * duree(forme))
    }

    // MARK: Ressort

    private static func ressort(reponse: Double, amortissement zeta: Double, t: Double) -> Double {
        let omega = 2 * Double.pi / reponse
        if zeta >= 1 {
            // Critique ou sur-amorti : pas de dépassement ; la forme critique suffit pour un jeton à 1.
            return 1 - exp(-omega * t) * (1 + omega * t)
        }
        let omegaD = omega * (1 - zeta * zeta).squareRoot()
        let decroissance = exp(-zeta * omega * t)
        return 1 - decroissance * (cos(omegaD * t) + zeta * omega / omegaD * sin(omegaD * t))
    }

    // MARK: Bézier

    private static func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, x: Double) -> Double {
        let cible = min(max(x, 0), 1)
        func coord(_ a: Double, _ b: Double, _ s: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s
        }
        var bas = 0.0
        var haut = 1.0
        for _ in 0..<60 {
            let milieu = (bas + haut) / 2
            if coord(x1, x2, milieu) < cible { bas = milieu } else { haut = milieu }
        }
        return coord(y1, y2, (bas + haut) / 2)
    }
}
