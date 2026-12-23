// SoutienProduit.swift
//
// Le don d'un produit PUBLIÉ. Comme les mises à jour : le cœur dessine la carte (Réglages › Avancé), l'exécutable public dit
// à quel service demander la page de paiement. Un produit qui n'en déclare pas, comme l'app de l'atelier, n'a pas la carte.
//
// L'app ne voit jamais un moyen de paiement : elle envoie un montant, reçoit l'adresse d'une page Stripe et l'ouvre dans le
// navigateur. Rien n'est envoyé d'autre, ni nom ni identifiant.

import AppKit
import Foundation
import MonitorEngine

public struct SoutienProduit: Sendable {
    /// Le service qui crée la page de paiement.
    let service: URL
    /// L'identifiant du projet chez lui.
    let projet: String

    public init(service: URL, projet: String) { self.service = service; self.projet = projet }

    /// Les montants proposés, en euros.
    static let montants = [3, 5, 10, 20]

    enum Refus: Error, Equatable { case injoignable, reponse }

    func requete(euros: Int) -> URLRequest {
        var r = URLRequest(url: service.appending(path: "checkout"), timeoutInterval: 15)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["amountCents": euros * 100, "project": projet, "isPublic": false] as [String: Any])
        return r
    }

    /// L'adresse de la page de paiement, ou un refus : seule une page de Stripe s'ouvre, jamais ce qu'un autre renverrait.
    static func page(_ octets: Data, statut: Int) throws(Refus) -> URL {
        guard statut == 200,
              let objet = try? JSONSerialization.jsonObject(with: octets) as? [String: Any],
              let url = (objet["url"] as? String).flatMap(URL.init(string:)),
              url.scheme == "https", url.host() == "checkout.stripe.com" else { throw .reponse }
        return url
    }

    /// Demande la page et l'ouvre. Rend la phrase d'échec, ou `nil` quand le navigateur s'est ouvert.
    @MainActor func donner(euros: Int) async -> String? {
        guard !ModeBanc.actif else { return nil }
        do {
            let (octets, reponse) = try await URLSession(configuration: .ephemeral).data(for: requete(euros: euros))
            NSWorkspace.shared.open(try Self.page(octets, statut: (reponse as? HTTPURLResponse)?.statusCode ?? 0))
            return nil
        } catch {
            return L("La page de paiement ne s'ouvre pas pour l'instant. Réessaie plus tard.")
        }
    }
}

/// À déclarer sur `ProduitDashboard`, dans l'exécutable.
@MainActor public protocol SoutienDuProduit {
    static var soutien: SoutienProduit { get }
}

@MainActor enum Soutien {
    static let courant: SoutienProduit? = ((ProduitDashboard.self as Any.Type) as? any SoutienDuProduit.Type)?.soutien
}
