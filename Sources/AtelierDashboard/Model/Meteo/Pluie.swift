import CoreGraphics
import MonitorEngine

/// La pluie d'une heure ou d'un jour, telle que le service la donne : une probabilité, ou une quantité. Les deux ne se
/// convertissent pas : chacune a ses seuils, et la carte montre l'unité qu'elle a reçue.
public enum Pluie: Equatable, Sendable {
    /// En %.
    case probabilite(Int)
    /// En millimètres : dans l'heure pour une heure, sur la journée pour un jour.
    case quantite(Double)

    /// Pour comparer deux heures d'un même relevé.
    var valeur: Double {
        switch self {
        case .probabilite(let p): Double(p)
        case .quantite(let mm): mm
        }
    }

    /// Assez pour être dessinée et chiffrée.
    var seVoit: Bool {
        switch self {
        case .probabilite(let p): p > 5
        case .quantite(let mm): mm >= 0.05
        }
    }

    /// Assez pour dire « Quelques gouttes possibles ».
    var gouttes: Bool {
        switch self {
        case .probabilite(let p): p > 15
        case .quantite(let mm): mm >= 0.05
        }
    }

    /// Assez pour annoncer la pluie : en dessous, la phrase alarmerait pour rien.
    var tombe: Bool {
        switch self {
        case .probabilite(let p): p >= 50
        case .quantite(let mm): mm >= 0.2
        }
    }

    /// La hauteur de la barre d'une heure, 45 points au plus. Une averse de 4 mm la remplit.
    var hauteurDeBarre: CGFloat {
        switch self {
        case .probabilite(let p): CGFloat(p) * 0.45
        case .quantite(let mm): CGFloat(min(1, mm / 4)) * 45
        }
    }

    /// « 1,2 mm » est plus large que « 60 % » : la colonne des jours s'élargit, le chiffre d'une heure se resserre.
    func largeurDuTexte(_ pourUnPourcentage: CGFloat) -> CGFloat {
        if case .quantite = self { return 58 }
        return pourUnPourcentage
    }
    var echelleDuTexte: CGFloat {
        if case .quantite = self { return 0.7 }
        return 0.9
    }

    /// `colle` : « 60% » dans la carte couchée, « 60 % » ailleurs. Une quantité s'écrit toujours avec son espace.
    func texte(colle: Bool = false, unite: Bool = true, langue: Langue = Traduction.langue) -> String {
        // `unite: false` : une rangée d'heures serrées écrit « mm » une seule fois, les suivantes n'ont que le nombre.
        let suffixe = unite ? "\u{00A0}mm" : ""
        switch self {
        case .probabilite(let p): return colle ? "\(p)%" : "\(p) %"
        case .quantite(let mm):
            let dixiemes = Int((mm * 10).rounded())
            // Au-delà de 10 mm, le dixième n'apprend rien et ne tient pas dans la colonne.
            if dixiemes >= 100 { return "\(Int(mm.rounded()))" + suffixe }
            return "\(dixiemes / 10)\(langue == .francais ? "," : ".")\(dixiemes % 10)" + suffixe
        }
    }
}
