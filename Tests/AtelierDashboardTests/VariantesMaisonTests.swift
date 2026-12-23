// VariantesMaisonTests.swift
//
// La variante de lampe préférée, par exemplaire (V1.7) : elle survit à un redémarrage, une valeur qu'on ne connaît plus est
// ignorée sans erreur, et le sélecteur des Réglages ne propose que ce que les lampes de la réponse acceptent.

import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

@Suite("Variantes de lampe : préférence par exemplaire et sélecteur des Réglages")
@MainActor
struct VariantesMaisonTests {

    /// Des préférences JETABLES : la suite ne touche jamais celles de l'app.
    private func defauts() -> UserDefaults {
        let nom = "VariantesMaisonTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: nom)!
        d.removePersistentDomain(forName: nom)
        return d
    }

    @Test("un choix se relit, y compris après un redémarrage (autre instance sur les mêmes préférences)")
    func persiste() {
        let d = defauts()
        let a = VariantesMaison(defauts: d)
        #expect(a.preferee(pour: "hass:salon") == nil)
        a.choisir(.detaillee, pour: "hass:salon")
        a.choisir(.interrupteur, pour: "hass:chambre")
        let b = VariantesMaison(defauts: d)
        #expect(b.preferee(pour: "hass:salon") == .detaillee)
        #expect(b.preferee(pour: "hass:chambre") == .interrupteur)
    }

    @Test("« automatique » (nil) efface le choix ; retirer un exemplaire emporte sa préférence")
    func efface() {
        let d = defauts()
        let a = VariantesMaison(defauts: d)
        a.choisir(.remplissage, pour: "x")
        a.choisir(nil, pour: "x")
        #expect(a.preferee(pour: "x") == nil)
        a.choisir(.detaillee, pour: "y")
        a.oublier("y")
        #expect(VariantesMaison(defauts: d).preferee(pour: "y") == nil)
        a.oublier("inconnu") // sans effet, sans erreur
    }

    @Test("une variante qu'on ne connaît plus est ignorée, les autres restent")
    func valeurInconnue() {
        let d = defauts()
        d.set(["a": "detaillee", "b": "hologramme"], forKey: VariantesMaison.cle)
        let v = VariantesMaison(defauts: d)
        #expect(v.preferee(pour: "a") == .detaillee)
        #expect(v.preferee(pour: "b") == nil)
    }

    @Test("le sélecteur propose l'union de ce que les lampes acceptent, dans l'ordre des variantes, et rien sans lampe")
    func variantesProposees() {
        func lampe(_ id: String, _ v: [VarianteRiche]) -> ElementRiche {
            ElementRiche(id: id, libelle: id, piece: nil, genre: .variateur(variantes: v, allume: true, niveau: 50, couleur: nil), regler: "r")
        }
        let prise = ElementRiche(id: "p", libelle: "Prise", piece: nil, genre: .interrupteur(allume: false), basculer: "b")
        #expect(ExemplairesPluginVue.variantesProposees([]) == [])
        #expect(ExemplairesPluginVue.variantesProposees([prise]) == [])
        #expect(ExemplairesPluginVue.variantesProposees([lampe("a", [.interrupteur]), lampe("b", [.remplissage]), prise])
                == [.remplissage, .interrupteur])
        #expect(ExemplairesPluginVue.variantesProposees([lampe("a", VarianteRiche.allCases)]) == VarianteRiche.allCases)
    }

    @Test("chaque variante a un libellé pour les Réglages")
    func libelles() {
        #expect(VarianteRiche.allCases.map(\.libelle) == ["Remplissage", "Détaillée", "Interrupteur"])
    }
}
