// SauvegardeJetons.swift
//
// Les jetons d'un exemplaire avant qu'on les remplace, pour les remettre si la suite échoue. L'interface tient cette valeur sans pouvoir
// la lire : elle sait la remettre, rien d'autre. Jamais écrite, jamais dite. Ce qui revient est l'élément du trousseau tel quel : la clé ET
// le site pour lequel elle a été donnée.

import Foundation

public struct SauvegardeJetons: Sendable {
    private let remise: @Sendable () -> Bool
    private let effacement: @Sendable () -> Bool

    fileprivate init(remise: @escaping @Sendable () -> Bool, effacement: @escaping @Sendable () -> Bool) {
        self.remise = remise; self.effacement = effacement
    }

    /// Efface ces jetons, sans rendre ceux d'avant. `false` : il y en avait.
    public func effacer() -> Bool { effacement() }

    /// Chaque jeton redevient ce qu'il était ; un jeton qui n'existait pas s'efface. `false` : un ancien n'a pas pu revenir.
    @discardableResult
    public func remettre() -> Bool { remise() }
}

extension JetonsPlugin {
    public func sauvegarder(_ noms: [String], plugin: String, exemplaire: String) -> SauvegardeJetons {
        let ici = service(plugin: plugin, exemplaire: exemplaire)
        let avant = noms.map { nom in (nom: nom, existait: rangement.existe(nom, ici), element: rangement.lire(nom, ici)) }
        return SauvegardeJetons { [self] in
            var rendus = true
            for a in avant {
                if let element = a.element, !element.isEmpty, rangement.poser(element, a.nom, ici) { continue }
                effacer(plugin: plugin, exemplaire: exemplaire, nom: a.nom)
                if a.existait { rendus = false }
            }
            return rendus
        } effacement: { [self] in
            for a in avant { effacer(plugin: plugin, exemplaire: exemplaire, nom: a.nom) }
            return !avant.contains { $0.existait }
        }
    }
}
