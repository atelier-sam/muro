// MagasinCooldown.swift
//
// Où le moteur lit et note le DERNIER ENVOI d'une alerte par service, pour ne pas la redire avant
// `telegram.cooldown_seconds` (P2f). Avant, le cœur ne savait le faire que dans le state.json DISTANT du serveur, par
// SSH (le cooldown partagé avec le watchdog du serveur). Depuis, c'est un protocole :
//  - le magasin distant du serveur vit dans le module du moteur privé (implémentation du cooldown partagé) ;
//  - le cœur a un magasin LOCAL, en mémoire (`MagasinCooldownEnMemoire`), celui d'une build sans module.
//
// Le magasin n'est jamais la seule défense : le Backend passe aussi son PLANCHER LOCAL (le `lastAlertTs` de SON state.json,
// qu'il est le seul à écrire), qui survit aux redémarrages. Le magasin en mémoire n'a donc pas à écrire un fichier de plus :
// ce qu'il oublie au redémarrage, le plancher le sait (et un second écrivain du state.json est exclu, cf AGENTS.md).

import Foundation

/// Le dernier envoi connu de chaque service (`lastAlertTs`, `lastAlertSource`), lu et réécrit en bloc.
public protocol MagasinCooldown: Sendable {
    /// Tolère l'absence et l'illisible : un magasin vide (le plancher local borne alors le cooldown).
    func lire() async -> RuntimeStore
    /// Vrai si l'écriture a réussi. Un échec ne rejoue pas l'alerte (elle est partie) : il se dit au journal.
    @discardableResult
    func ecrire(_ store: RuntimeStore) async -> Bool
}

/// Le magasin du cœur : en mémoire, pour la vie du processus.
public actor MagasinCooldownEnMemoire: MagasinCooldown {
    private var store = RuntimeStore()

    public init() {}

    public func lire() async -> RuntimeStore { store }

    @discardableResult
    public func ecrire(_ store: RuntimeStore) async -> Bool {
        self.store = store
        return true
    }
}
