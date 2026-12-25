// AideMuro.swift
//
// Où Muro envoie qui a un problème. Les adresses sont dans `EditeurPublic`, comme tout ce qui nomme l'éditeur.

import AtelierDashboard
import Foundation

extension ProduitDashboard: AideDuProduit {
    public static var aideDuProduit: AideProduit {
        AideProduit(contact: URL(string: EditeurPublic.contact)!, question: URL(string: EditeurPublic.questions)!,
                    idee: URL(string: EditeurPublic.idees)!, guide: URL(string: EditeurPublic.guidePlugins)!)
    }
}
