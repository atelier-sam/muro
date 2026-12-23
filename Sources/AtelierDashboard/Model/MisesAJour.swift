// MisesAJour.swift
//
// Les mises à jour d'un produit PUBLIÉ. Le cœur montre l'état et les gestes (Réglages › Avancé, menu de l'application) ; la
// bibliothèque qui télécharge et installe (Sparkle) vit dans l'exécutable public seulement. Un produit qui n'en déclare pas,
// comme l'app de l'atelier, n'a ni la carte ni la commande.

import Foundation
import MonitorEngine

@MainActor public protocol ServiceMisesAJour: AnyObject {
    /// Chercher une nouvelle version tout seul, une fois par jour.
    var automatiques: Bool { get set }
    var derniereRecherche: Date? { get }
    /// Faux quand l'application ne peut pas se mettre à jour (construite à la main, sans adresse de mise à jour).
    var disponible: Bool { get }
    /// Appelé une fois au lancement, jamais sur un banc.
    func demarrer()
    /// Montre la fenêtre de recherche.
    func chercher()
}

/// À déclarer sur `ProduitDashboard`, dans l'exécutable.
@MainActor public protocol MisesAJourDuProduit {
    static var misesAJour: any ServiceMisesAJour { get }
}

@MainActor enum MisesAJour {
    static let service: (any ServiceMisesAJour)? =
        ((ProduitDashboard.self as Any.Type) as? any MisesAJourDuProduit.Type)?.misesAJour

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// La phrase sous « Version » : quand la dernière recherche a eu lieu, ou pourquoi il n'y en aura pas.
    static func phrase(disponible: Bool, derniere: Date?) -> String {
        guard disponible else { return L("Cette copie a été construite à la main : elle ne se met pas à jour seule.") }
        guard let derniere else { return L("Aucune recherche pour l'instant.") }
        let format = DateFormatter()
        format.dateStyle = .medium
        format.timeStyle = .short
        format.locale = Traduction.locale
        let quand = format.string(from: derniere)
        return L("Dernière recherche : \(quand).")
    }
}
