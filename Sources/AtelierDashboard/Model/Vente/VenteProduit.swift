// VenteProduit.swift
//
// La vente d'un produit PUBLIÉ : un essai, puis une licence payée une fois. Comme les mises à jour : le cœur dessine et compte,
// l'exécutable public dit ce qui se vend et à quel service parler. Un produit qui ne déclare rien, comme l'app de l'atelier, a
// `ProduitDashboard.vente == nil` : ni page Licence, ni fichier, ni entrée au trousseau, ni requête.

import Foundation

public struct VenteProduit: Sendable {
    /// Ce que la charge signée doit nommer (`produit`).
    let produit: String
    /// Le service qui encaisse et signe les licences.
    let service: URL
    /// La clé publique ed25519 du service, 32 octets.
    let clePublique: Data
    /// Où écrire pour récupérer une place.
    let contact: URL
    /// Le schéma des liens que la page de paiement ouvre (`muro://licence?cle=…`).
    let schema: String
    /// En euros. Pour l'écran seulement : le montant débité est décidé par le service.
    let prix: Int

    public init(produit: String, service: URL, clePublique: Data, contact: URL, schema: String, prix: Int) {
        self.produit = produit; self.service = service; self.clePublique = clePublique; self.contact = contact
        self.schema = schema; self.prix = prix
    }

    /// La page de paiement.
    func pageAchat(langue: String) -> URL {
        service.appending(path: "acheter").appending(queryItems: [URLQueryItem(name: "lang", value: langue)])
    }
}

/// À déclarer sur `ProduitDashboard`, dans l'exécutable.
public protocol VenteDuProduit {
    static var venteDuProduit: VenteProduit { get }
    /// Faux tant que rien ne peut être acheté : ni essai compté, ni page Licence, ni blocage, ni requête au service.
    static var venteOuverte: Bool { get }
}

extension ProduitDashboard {
    /// Ce que ce produit vend ; `nil` = il ne se vend pas, et rien de la vente n'existe.
    static let vente: VenteProduit? = ((ProduitDashboard.self as Any.Type) as? any VenteDuProduit.Type)
        .flatMap { $0.venteOuverte ? $0.venteDuProduit : nil }
}
