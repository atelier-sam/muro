// ModeleAide.swift
//
// Les gestes de la page Aide. L'application n'envoie RIEN sur le réseau : elle ouvre un e-mail que la personne envoie
// elle-même, copie un texte ou ouvre un lien. Les trois passent par des portes, pour qu'aucun essai n'ouvre de fenêtre.

import AppKit
import Foundation
import MonitorEngine
import Observation

@MainActor
struct GestesAide {
    /// `false` = ce Mac n'a pas de compte e-mail.
    var ecrireEmail: @MainActor (_ destinataire: String, _ objet: String, _ corps: String) -> Bool
    var copier: @MainActor (String) -> Void
    var ouvrir: @MainActor (URL) -> Void

    static let reels = GestesAide(
        ecrireEmail: { destinataire, objet, corps in
            // `composeEmail` et pas un lien `mailto:` : un long corps y survit entier.
            guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [corps]) else { return false }
            service.recipients = [destinataire]
            service.subject = objet
            service.perform(withItems: [corps])
            return true
        },
        copier: { texte in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(texte, forType: .string)
        },
        ouvrir: { NSWorkspace.shared.open($0) })
}

@MainActor
@Observable
final class ModeleAide {
    let produit: AideProduit
    /// Sans vente, pas de carte « Achat ».
    let vendu: Bool
    var message = ""
    private(set) var contexte: ContexteProbleme
    /// Ce que le dernier geste sur le rapport, puis sur la licence, a à dire.
    private(set) var retourRapport: String?
    private(set) var retourLicence: String?

    @ObservationIgnored private let gestes: GestesAide
    @ObservationIgnored private let lire: @MainActor ([[EntreePlugin]]) -> ContexteProbleme

    init(produit: AideProduit, vendu: Bool, gestes: GestesAide = .reels, groupes: [[EntreePlugin]] = [],
         lire: @escaping @MainActor ([[EntreePlugin]]) -> ContexteProbleme = { ContexteProbleme.lire(groupes: $0) }) {
        self.produit = produit; self.vendu = vendu; self.gestes = gestes; self.lire = lire
        contexte = lire(groupes)
    }

    var nomProduit: String { IdentiteProduit.courante.nomAffiche }
    var texte: String { contexte.texte(message: message, produit: nomProduit) }

    func relever(_ groupes: [[EntreePlugin]]) { contexte = lire(groupes) }

    func ecrire() {
        let envoye = texte
        let objet = L("\(nomProduit) \(contexte.version) : un problème")
        if gestes.ecrireEmail(produit.adresse, objet, envoye) {
            retourRapport = nil
        } else {
            gestes.copier(envoye)
            retourRapport = L("Copié. Envoie-le à \(produit.adresse).")
        }
    }

    func copier() {
        gestes.copier(texte)
        retourRapport = L("Copié.")
    }

    func ecrireLicence() {
        if gestes.ecrireEmail(produit.adresse, L("\(nomProduit) : ma licence"), "") {
            retourLicence = nil
        } else {
            gestes.copier(produit.adresse)
            retourLicence = L("Adresse copiée : \(produit.adresse)")
        }
    }

    func ouvrir(_ url: URL) { gestes.ouvrir(url) }
}
