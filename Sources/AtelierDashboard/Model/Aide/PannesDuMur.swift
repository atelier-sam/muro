// PannesDuMur.swift
//
// Ce qui ne marche pas sur le mur, pour le rapport d'un problème. La liste des motifs est FERMÉE, et rien d'autre n'entre :
// un texte d'erreur brut peut contenir une adresse ou un nom, et le rapport part chez quelqu'un d'autre.

import Foundation
import MonitorEngine
import Observation

enum MotifPanne: Equatable, Sendable, CaseIterable {
    case pasDeReponse, accesRefuse, reponseIllisible

    var phrase: String {
        switch self {
        case .pasDeReponse: L("pas de réponse")
        case .accesRefuse: L("accès refusé")
        case .reponseIllisible: L("réponse illisible")
        }
    }
}

struct PanneCarte: Equatable, Sendable {
    /// Une carte native : son nom est celui du code, jamais un nom saisi par la personne.
    let carte: WidgetKind
    let motif: MotifPanne
}

enum ReleveDesPannes {
    static func relever(musique: SanteSource, meteoRatee: Bool, calendrier: EtatCalendrierMur, agenda: EtatAgenda) -> [PanneCarte] {
        var pannes: [PanneCarte] = []
        if case .indisponible(let cause) = musique {
            let motif: MotifPanne = switch cause {
            case .sonde, .lancement: .accesRefuse
            case .illisible: .reponseIllisible
            case .delai, .adaptateurAbsent, .pluginAbsent: .pasDeReponse
            }
            pannes.append(PanneCarte(carte: .spotify, motif: motif))
        }
        if meteoRatee { pannes.append(PanneCarte(carte: .weather, motif: .pasDeReponse)) }
        if calendrier == .aAutoriser {
            pannes.append(PanneCarte(carte: .rdv, motif: .accesRefuse))
        } else if agenda == .indisponible {
            pannes.append(PanneCarte(carte: .rdv, motif: .pasDeReponse))
        }
        return pannes
    }
}

/// Le dernier relevé du mur, que les Réglages lisent : le modèle du mur appartient à sa fenêtre, eux à la leur.
@MainActor
@Observable
final class PannesDuMur {
    static let partage = PannesDuMur()
    var liste: [PanneCarte] = []
}
