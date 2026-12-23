// LangueDuProduit.swift
//
// Le produit dit quelles langues il propose. Sans déclaration, le français seul : l'app de l'atelier ne change pas de langue
// parce que le Mac est en anglais. Muro déclare les deux et suit la langue du Mac.

import Foundation
import MonitorEngine

/// À déclarer sur `ProduitDashboard`, dans l'exécutable.
public protocol LanguesDuProduit {
    static var langues: [Langue] { get }
}

enum LangueEnService {
    /// La langue du Mac si le produit la propose, sinon la première qu'il déclare.
    static func choisir(_ proposees: [Langue], preferee: Langue = .preferee()) -> Langue {
        proposees.contains(preferee) ? preferee : proposees.first ?? .francais
    }

    static var proposees: [Langue] {
        ((ProduitDashboard.self as Any.Type) as? any LanguesDuProduit.Type)?.langues ?? [.francais]
    }

    /// Avant toute phrase. Table illisible : tout reste en français, dates comprises, jamais un mélange.
    static func poser() {
        let langue = choisir(proposees)
        guard langue != .francais, let table = table(langue) else { return }
        Traduction.poser(langue, table: table)
    }

    static func table(_ langue: Langue) -> [String: String]? {
        Fonts.bundleRessources()?.url(forResource: langue.rawValue, withExtension: "strings").flatMap(Traduction.lire)
    }
}
