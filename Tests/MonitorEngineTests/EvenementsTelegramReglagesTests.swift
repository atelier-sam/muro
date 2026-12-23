// EvenementsTelegramReglagesTests.swift
//
// Réglages › Notifications › « Événements à notifier » (audit des réglages du 30/11) : l'interrupteur d'un événement écrit la
// préférence que les TROIS portes d'envoi du client lisent (`post`, `sendAlertWithCooldown`, `envoyer`). Éteint, rien ne part,
// et le refus a lieu AVANT tout réseau : aucun envoi réel n'est tenté par ce test (la porte répond sans lire de jeton).

import Testing
import Foundation
@testable import MonitorEngine

@MainActor
@Suite(.serialized)
struct EvenementsTelegramReglagesTests {

    /// Restaure la préférence de l'événement après le test (le domaine est celui du processus de test, jamais celui de l'app).
    private func garder(_ e: TelegramEvent, _ corps: () async -> Void) async {
        let cle = "watchdog.telegram.event.\(e.rawValue)"
        let avant = UserDefaults.standard.object(forKey: cle)
        await corps()
        if let avant { UserDefaults.standard.set(avant, forKey: cle) } else { UserDefaults.standard.removeObject(forKey: cle) }
    }

    @Test func unEvenementEteintNePartParAucuneDesTroisPortes() async {
        await garder(.cookieSync) {
            TelegramSettings.shared.setEnabled(.cookieSync, false)
            #expect(!TelegramSettings.shared.isEnabled(.cookieSync))
            #expect(await TelegramClient.post(text: "essai", event: .cookieSync) == false)
            #expect(await TelegramClient.envoyer(texte: "essai", ids: ["x"], source: "test", event: .cookieSync) == .skippedDisabled)
            let r = await TelegramClient.sendAlertWithCooldown(serviceId: "x", text: "essai", cooldownSeconds: 0, source: "test",
                                                                event: .cookieSync)
            #expect(r == .skippedDisabled)
        }
    }

    @Test func chaqueEvenementDeLaPageSEteintEtSeRallume() async {
        for e in TelegramEvent.allCases {
            await garder(e) {
                TelegramSettings.shared.setEnabled(e, false)
                #expect(!TelegramSettings.isEnabledStatic(e), "\(e.rawValue) éteint dans la page, éteint pour le moteur")
                TelegramSettings.shared.setEnabled(e, true)
                #expect(TelegramSettings.isEnabledStatic(e))
            }
        }
    }
}
