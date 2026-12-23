// EvenementsAlertes.swift
//
// Les événements que les Réglages proposent de couper. Un événement qu'aucune unité du produit n'envoie n'y a pas sa place : la
// synchronisation des cookies est un module de l'atelier, Muro n'en montre pas l'interrupteur (23/12/2026).

import MonitorEngine

/// À déclarer sur `ProduitDashboard`, dans l'exécutable, quand une de ses unités envoie un événement à elle.
public protocol EvenementsDuProduit {
    static var evenementsDesModules: [TelegramEvent] { get }
}

enum EvenementsAlertes {
    /// Ceux qu'aucun code du cœur n'envoie.
    static let desModules: Set<TelegramEvent> = [.cookieSync]

    static var proposes: [TelegramEvent] {
        proposes(declares: ((ProduitDashboard.self as Any.Type) as? any EvenementsDuProduit.Type)?.evenementsDesModules ?? [])
    }

    static func proposes(declares: [TelegramEvent]) -> [TelegramEvent] {
        TelegramEvent.allCases.filter { !desModules.contains($0) || declares.contains($0) }
    }
}
