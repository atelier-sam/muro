// LienPlugin.swift
//
// `muro://plugin/<id>` : le lien « Ajouter à Muro » du site. N'importe quelle page web peut l'ouvrir : il amène le plugin jusqu'à
// la demande d'accord, et s'arrête là. Il n'installe rien, n'approuve rien, et ne porte rien d'autre que l'identifiant.
//
// Comparé mot pour mot, sans analyseur d'adresses ni décodage : tout ce qui n'est pas exactement cette forme est refusé. Même
// règle que le SDK (`publication::id_du_lien`), prouvée par `plugin-sdk/vecteurs/liens.json`.

import Foundation

public enum LienPlugin {
    static let debut = "muro://plugin/"

    public static func id(_ lien: String) -> String? {
        guard lien.utf8.starts(with: debut.utf8) else { return nil }
        let id = String(decoding: lien.utf8.dropFirst(debut.utf8.count), as: UTF8.self)
        return ManifestePlugin.idValide(id) ? id : nil
    }

    public static func lien(_ id: String) -> String { debut + id }
}
