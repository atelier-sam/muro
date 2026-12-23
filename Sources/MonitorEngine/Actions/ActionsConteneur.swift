// ActionsConteneur.swift
//
// Les GESTES sur le conteneur d'un service (statistiques, journaux, redémarrage) et le redémarrage AUTOMATIQUE
// (`auto_restart` de services.yaml) : depuis P2f, un point d'extension du moteur, rempli par un module
// (`ExtensionMoteur.actionsConteneur`, `.redemarreurAutomatique`). Dans le produit privé, le module du moteur les fait par SSH sur
// le serveur ; le cœur ne sait pas où vivent les conteneurs. Sans module, l'interface ne montre aucun de ces gestes, et un
// `auto_restart` est dit au journal sans rien lancer.

import Foundation

/// Les gestes de l'interface sur le conteneur d'un service.
public protocol ActionsConteneur: Sendable {
    /// Barre des menus : statistiques en direct du conteneur (détail d'un service).
    func statistiques(conteneur: String) async -> DockerStatsState
    /// Barre des menus : ouvre le Terminal sur le journal du conteneur, en continu.
    func ouvrirJournal(conteneur: String)
    /// Barre des menus : redémarre le conteneur, et la phrase à montrer.
    func redemarrer(conteneur: String) async -> String
    /// Mur (carte des services) : les dernières lignes du journal, nil si elles sont indisponibles.
    func derniersJournaux(conteneur: String, lignes: Int) async -> String?
    /// Mur (carte des services) : redémarre le conteneur ; vrai si c'est fait.
    func redemarrerDepuisLeMur(conteneur: String) async -> Bool
}

/// Le redémarrage automatique d'un conteneur confirmé en panne (`auto_restart`).
public protocol RedemarreurAutomatique: Sendable {
    /// `(fait, phrase)`. Le module borne lui-même ses tentatives (`cooldownSeconds` par conteneur).
    func tenter(hote: String, conteneur: String, cooldownSeconds: TimeInterval) async -> (Bool, String)
}
