// JournalMoteur.swift
//
// Le journal du moteur (`engine.log`) grandissait sans fin : 47 Mo en six mois, une ligne par cycle. Passé la borne, il
// devient `engine.log.1` (le précédent est remplacé) et un neuf commence : deux fichiers au plus, les derniers mois gardés.

import Foundation

enum JournalMoteur {
    static let borne = 10_000_000

    /// À appeler avant d'écrire. Un échec ne fait rien : on continue dans le même fichier, rien n'est perdu.
    static func tourner(_ url: URL, borne: Int = borne) {
        let taille = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard taille > borne else { return }
        // `rename` remplace la cible d'un seul geste : jamais un instant sans aucun des deux.
        _ = rename(url.path, url.path + ".1")
    }
}
