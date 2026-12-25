// AideProduit.swift
//
// Où un produit PUBLIÉ envoie la personne qui a un problème. Comme la vente : le cœur dessine, l'exécutable public dit les
// adresses (le nom de l'éditeur n'a le droit d'apparaître que chez lui). Un produit qui ne déclare rien, comme l'app de
// l'atelier, a `ProduitDashboard.aide == nil` : pas de section Aide.

import Foundation

public struct AideProduit: Sendable {
    /// `mailto:` de l'éditeur.
    let contact: URL
    let question: URL
    let idee: URL
    let guide: URL

    public init(contact: URL, question: URL, idee: URL, guide: URL) {
        self.contact = contact; self.question = question; self.idee = idee; self.guide = guide
    }

    /// L'adresse seule, à montrer ou à coller.
    var adresse: String { URLComponents(url: contact, resolvingAgainstBaseURL: false)?.path ?? contact.absoluteString }
}

/// À déclarer sur `ProduitDashboard`, dans l'exécutable.
public protocol AideDuProduit {
    static var aideDuProduit: AideProduit { get }
}

extension ProduitDashboard {
    static let aide: AideProduit? = ((ProduitDashboard.self as Any.Type) as? any AideDuProduit.Type)?.aideDuProduit
}
