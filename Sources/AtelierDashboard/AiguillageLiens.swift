import Foundation
import MonitorEngine

// MARK: - Les liens `muro://…`
//
// N'importe quelle page web peut ouvrir un de ces liens. Règle pour tous : un lien amène à une page des Réglages et prépare ce
// qu'elle montre, il ne fait jamais le geste à la place de la personne (installer, approuver, activer). Un lien que personne ne
// reconnaît n'ouvre rien.
//
// Une sorte de lien = un receveur dans la liste : il prépare sa page et rend où aller, ou nil si le lien n'est pas pour lui.

@MainActor
enum AiguillageLiens {
    typealias Receveur = @MainActor (String) -> CibleReglages?

    static let receveurs: [Receveur] = [
        { plugin($0) },
        { licence($0) },
    ]

    static func cible(_ lien: String) -> CibleReglages? {
        for r in receveurs { if let cible = r(lien) { return cible } }
        return nil
    }

    /// `muro://plugin/<id>` : la fiche du plugin dans la bibliothèque, son module téléchargé et vérifié jusqu'à la demande
    /// d'accord (`ModeleCatalogue.preparer`).
    static func plugin(_ lien: String, catalogue: ModeleCatalogue = .partage) -> CibleReglages? {
        guard let id = LienPlugin.id(lien) else { return nil }
        Task { await catalogue.preparer(id) }
        return .page(.catalogue)
    }

    /// `muro://licence?cle=…` : la clé remplit le champ et attend le toucher « Activer ». Rien pour un produit qui ne se vend pas.
    static func licence(_ lien: String, modele: ModeleLicence? = .partage) -> CibleReglages? {
        guard let url = URL(string: lien), modele?.recevoir(url) == true else { return nil }
        return CibleReglages(.licence)
    }
}
