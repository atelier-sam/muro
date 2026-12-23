// NotificationsSansSecretTests.swift
//
// Correction de sécurité de la phase P3 (09/11/2026) : le token du bot Telegram n'a qu'UNE maison, la ligne
// secrète de Réglages > Connexions (Keychain). La section Notifications ne le saisit plus : un champ ici
// l'aurait écrit dans UserDefaults, un plist en clair. Ces gardes relisent les sources (une vue SwiftUI ne
// s'inspecte pas sans fenêtre) pour qu'un champ secret ne revienne pas par commodité, et pour que la purge
// du lancement ne soit pas débranchée sans que rien ne rougisse.

import Testing
import Foundation

@Suite("Notifications : aucun secret saisi ici, purge branchée au lancement")
struct NotificationsSansSecretTests {
    private func source(_ chemin: String) throws -> String {
        try String(contentsOf: DossierSnapshots.depot.appendingPathComponent("Sources/AtelierDashboard/" + chemin),
                   encoding: .utf8)
    }

    @Test("la section Notifications n'a aucun champ secret ni aucune écriture de token")
    func notificationsSansToken() throws {
        let texte = try source("UI/Reglages/ReglagesNotificationsVue.swift")
        #expect(!texte.contains("SecureField"))
        #expect(!texte.contains("botToken"))
        #expect(!texte.contains("tokenDraft"))
        #expect(!texte.contains("Bot token"))
    }

    @Test("Connexions garde la ligne secrète Telegram, seule maison du token")
    func connexionsPorteLeToken() throws {
        // Bibliothèque des connecteurs (30/11) : le token est un SECRET du connecteur Telegram (son champ est marqué secret,
        // `RegistreConnecteursTests.champs`), et la vue dessine un secret par un champ masqué (jamais un champ ordinaire,
        // jamais une préférence).
        let declaration = try String(contentsOf: DossierSnapshots.depot.appendingPathComponent(
            "Sources/MonitorEngine/Connecteurs/Connecteur.swift"), encoding: .utf8)
        #expect(declaration.contains("secrets: [.telegramToken]"))
        let vue = try source("UI/Reglages/ReglagesConnexionsVue.swift")
        #expect(vue.contains("if c.secret {\n                        ChampSecretReglage"), "un champ secret passe par le champ masqué")
        #expect(!vue.contains("TextField") && !vue.contains("UserDefaults"), "un secret ne se saisit jamais dans un champ ordinaire")
    }

    @Test("le lancement de l'app purge les jetons restés dans UserDefaults")
    func purgeBrancheeAuLancement() throws {
        let texte = try source("AtelierDashboardApp.swift")
        #expect(texte.contains("PurgeSecretsUserDefaults.purger()"))
        // Elle passe avant le préchauffage des secrets : rien de ce qui suit ne doit croiser ces clés.
        let purge = try #require(texte.range(of: "Self.purgerSecretsEnClair()"))
        let prechauffe = try #require(texte.range(of: "SecretStore.prechauffer()"))
        #expect(purge.lowerBound < prechauffe.lowerBound)
    }
}
