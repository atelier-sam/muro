import CoreGraphics
import MonitorEngine

// Les trois décors de « Partager mon mur ». Les coins de l'écran des deux bureaux viennent de `fonds/coins.json` du cahier
// (fractions de l'image, depuis le haut à gauche) : ils vont avec les deux photos des ressources, à changer ensemble.

enum DecorPartage: String, CaseIterable, Identifiable {
    case bureauJour, bureauSoir, cadre

    var id: String { rawValue }

    var nom: String {
        switch self {
        case .bureauJour: L("Bureau de jour")
        case .bureauSoir: L("Bureau du soir")
        case .cadre: L("Cadre simple")
        }
    }

    /// La photo de fond ; nil : le cadre simple se peint.
    var fond: String? {
        switch self {
        case .bureauJour: "partage-bureau-jour"
        case .bureauSoir: "partage-bureau-soir"
        case .cadre: nil
        }
    }

    /// Haut gauche, haut droit, bas droit, bas gauche.
    var coins: [CGPoint] {
        switch self {
        case .bureauJour:
            [CGPoint(x: 0.29056, y: 0.40224), CGPoint(x: 0.63157, y: 0.41098),
             CGPoint(x: 0.62267, y: 0.75294), CGPoint(x: 0.28139, y: 0.72342)]
        case .bureauSoir:
            [CGPoint(x: 0.35674, y: 0.41166), CGPoint(x: 0.69767, y: 0.40279),
             CGPoint(x: 0.70694, y: 0.72378), CGPoint(x: 0.36576, y: 0.75374)]
        case .cadre: []
        }
    }

    /// Les écrans des bureaux sont en 16:9 : un autre mur y serait déformé.
    static func permis(mur: CGSize) -> [DecorPartage] {
        let ratio = mur.width / max(1, mur.height)
        return abs(ratio / (16.0 / 9.0) - 1) < 0.01 ? allCases : [.cadre]
    }
}
