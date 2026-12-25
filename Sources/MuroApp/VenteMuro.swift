// VenteMuro.swift
//
// Ce que Muro vend : 14 jours d'essai, puis une licence payée une fois. Le code se lit et se modifie (Elastic License 2.0), sans retirer la clé ;
// on vend l'app signée, prête et mise à jour. La clé publique ci-dessous vérifie les licences sans réseau ; la clé privée est au service.

import AtelierDashboard
import Foundation

extension ProduitDashboard: VenteDuProduit {
    /// Fermée le 25/12/2026 : le compte d'encaissement n'est pas encore ouvert, et un essai qui finit sans moyen d'acheter
    /// couperait le mur pour rien. À passer à `true` le jour où `licence.muro.atelier-sam.fr` encaisse.
    public static let venteOuverte = false

    public static var venteDuProduit: VenteProduit {
        VenteProduit(produit: "muro", service: URL(string: EditeurPublic.serviceLicence)!,
                     clePublique: Data(base64Encoded: "XGbDWIYAiegbNAXZuXCK+HaHkqeCxEka5R4oNEl1gMM=")!,
                     contact: URL(string: EditeurPublic.contact)!, schema: "muro", prix: 20)
    }
}
