// VariantesMaison.swift
//
// La variante de lampe que la personne préfère, PAR EXEMPLAIRE de plugin (V1.7, PLAN §1.7) : « remplissage », « détaillée »
// ou « interrupteur ». Elle se choisit dans les Réglages comme la taille d'une carte ; la mise en page (`PlanMaison.variante`)
// la prend si le plugin l'accepte et si la tuile la porte, sinon la première que le plugin accepte et qui tient.
//
// Une préférence de présentation, pas un secret ni une donnée du plugin : elle vit dans les préférences de l'app, sous une clé
// par exemplaire. Une valeur qu'on ne connaît plus (une variante retirée d'une version future) est ignorée, jamais une erreur.

import Foundation
import MonitorEngine
import Observation

@MainActor @Observable
final class VariantesMaison {
    /// La clé des préférences : un dictionnaire exemplaire → nom de variante.
    static let cle = "maison.variantes"

    private(set) var choix: [String: VarianteRiche] = [:]
    @ObservationIgnored private let defauts: UserDefaults

    init(defauts: UserDefaults = .standard) {
        self.defauts = defauts
        let brut = defauts.dictionary(forKey: Self.cle) as? [String: String] ?? [:]
        choix = brut.compactMapValues { VarianteRiche(rawValue: $0) }
    }

    /// La préférence de cet exemplaire ; `nil` = aucune (la première que le plugin accepte).
    func preferee(pour exemplaire: String) -> VarianteRiche? { choix[exemplaire] }

    /// Choisit (ou, avec `nil`, efface) la variante de cet exemplaire.
    func choisir(_ variante: VarianteRiche?, pour exemplaire: String) {
        if let variante { choix[exemplaire] = variante } else { choix[exemplaire] = nil }
        defauts.set(choix.mapValues(\.rawValue), forKey: Self.cle)
    }

    /// L'exemplaire est retiré : sa préférence part avec lui.
    func oublier(_ exemplaire: String) {
        guard choix[exemplaire] != nil else { return }
        choisir(nil, pour: exemplaire)
    }
}

extension VarianteRiche {
    /// Le nom que les Réglages montrent à la personne.
    var libelle: String {
        switch self {
        case .remplissage: L("Remplissage")
        case .detaillee: L("Détaillée")
        case .interrupteur: L("Interrupteur")
        }
    }
}
