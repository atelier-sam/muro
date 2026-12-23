import XCTest
import SwiftUI
import AppKit
import MonitorEngine
@testable import AtelierDashboard

// Raccourcis › libellé, et les réglages simples de `SettingsStore` (audit des réglages du 30/11) : le geste de la page, puis
// ce que le modèle partagé (le mur) et les préférences (une relance) en retiennent.

@MainActor
final class ReglagesSimplesTests: XCTestCase {


    /// AVANT : le libellé ne passait au modèle (donc au mur) que sur Entrée ; un clic ailleurs le perdait en silence. Chaque
    /// frappe s'enregistre maintenant ; un champ vidé pour retaper ne retire pas le nom.
    func testLeLibelleDUnRaccourciPasseAuMurAChaqueFrappe() throws {
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent("reglages-libelle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dossier) }
        let modele = ModeleRaccourcis(magasin: MagasinRaccourcis(fichier: dossier.appendingPathComponent("raccourcis.json")))
        let r = try XCTUnwrap(modele.raccourcis.first)
        let avant = r.libelle

        var brouillon = avant
        let champ = ReglagesRaccourcisVue.liaisonLibelle(Binding(get: { brouillon }, set: { brouillon = $0 }), modele: modele, id: r.id)

        champ.wrappedValue = ""
        XCTAssertEqual(modele.raccourcis.first { $0.id == r.id }?.libelle, avant, "un champ vidé ne retire pas le nom")
        champ.wrappedValue = "Relais fort"
        XCTAssertEqual(modele.raccourcis.first { $0.id == r.id }?.libelle, "Relais fort", "sans Entrée, le mur a le nouveau nom")
        XCTAssertEqual(brouillon, "Relais fort")

        // Relu depuis le fichier : un autre modèle (le mur après relance) a le nom.
        let relu = ModeleRaccourcis(magasin: MagasinRaccourcis(fichier: dossier.appendingPathComponent("raccourcis.json")))
        XCTAssertEqual(relu.raccourcis.first { $0.id == r.id }?.libelle, "Relais fort")
    }

    // MARK: Réglages simples (SettingsStore) : ce que le mur lit, et ce qui survit à une relance

    private func store() throws -> (SettingsStore, UserDefaults, () -> Void) {
        let suite = "reglages-qui-marchent-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let s = SettingsStore(dossierThemes: dossier.appendingPathComponent("themes"),
                              dossierGabarits: dossier.appendingPathComponent("gabarits"), defaults: defaults)
        return (s, defaults, {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dossier)
            ThemeActif.reinitialiser()
        })
    }

    /// Thèmes › Mode : le thème que le mur peint (`RootView.effectiveTheme` lit `theme(hour:)`) suit le choix, tout de suite.
    func testLeModeDuThemeChangeLaPaletteDuMur() throws {
        let (s, _, fin) = try store()
        defer { fin() }
        s.themeMode = .sombre
        XCTAssertEqual(s.theme(hour: 12), .night, "Sombre à midi")
        s.themeMode = .clair
        XCTAssertEqual(s.theme(hour: 23), .day, "Clair à 23 h")
        s.themeMode = .auto
        XCTAssertEqual(s.theme(hour: 7), .day, "Auto : clair dès 7 h, comme la page le dit")
        XCTAssertEqual(s.theme(hour: 20), .night, "Auto : sombre dès 20 h")
    }

    /// Chaque réglage simple survit à une relance (un second magasin sur les mêmes préférences relit la valeur posée).
    func testLesReglagesSimplesSurviventAUneRelance() throws {
        let (s, defaults, fin) = try store()
        defer { fin() }
        s.themeMode = .sombre
        s.keepDisplayAwake = true
        s.notifyIncidents = false
        s.glowDynamism = 0
        s.monthlyGoal = 3500
        s.atelierChromeProfile = "Profile 1"
        s.choixMusique = .forcee(.macSysteme)   // M3 : « Automatique / Spotify seulement / Le Mac seulement »

        let relu = SettingsStore(dossierThemes: s.dossierThemes, dossierGabarits: s.dossierGabarits, defaults: defaults)
        XCTAssertEqual(relu.themeMode, .sombre)
        XCTAssertTrue(relu.keepDisplayAwake)
        XCTAssertFalse(relu.notifyIncidents)
        XCTAssertEqual(relu.glowDynamism, 0)
        XCTAssertEqual(relu.monthlyGoal, 3500)
        XCTAssertEqual(relu.atelierChromeProfile, "Profile 1")
        XCTAssertEqual(relu.choixMusique, .forcee(.macSysteme))
    }
    // L'objectif de la caisse lu comme on l'écrit : avec son unité, dans `ModuleCaisseTests` (P2c).
}
