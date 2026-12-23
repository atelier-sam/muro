import AppKit
import Foundation
import MonitorEngine

// MARK: - Les connexions que l'application mène elle-même, vues des Réglages (PLAN V2 §2.4b)
//
// Lesquelles ont des jetons au trousseau, laquelle attend le navigateur, la phrase du dernier échec. Les jetons ne passent
// jamais par ici : ce modèle ne voit que `estConnectee` et le verdict d'une autorisation.
//
// Une autorisation vit dans le modèle PARTAGÉ, pas dans la vue : fermer les Réglages pendant que la personne termine dans
// le navigateur ne la coupe pas (le récepteur se ferme seul au bout de cinq minutes). Une seconde demande sur la même
// connexion remplace la première, et le verdict tardif de la première n'écrase pas l'état de la seconde (`generations`).

/// Où en est une autorisation menée dans le navigateur (par l'application, ou pour l'exemplaire d'un plugin) : un seul visage
/// pour les deux.
enum EtatAutorisationApp: Equatable, Sendable {
    case repos
    /// Le navigateur est ouvert ; l'application attend le retour (cinq minutes au plus).
    case attente
    case echec(EchecOAuth)
}

@MainActor
@Observable
final class ModeleConnexionsApp {
    private(set) var connectees: Set<String>
    private(set) var etats: [String: EtatAutorisationApp]
    @ObservationIgnored private let connexions: [String: ConnexionOAuthApp]
    @ObservationIgnored private let ouvrir: @Sendable (URL) async -> Bool
    @ObservationIgnored private let echeance: Duration
    @ObservationIgnored private var generations: [String: Int] = [:]
    @ObservationIgnored private var taches: [String: Task<Void, Never>] = [:]

    /// - Parameters:
    ///   - connexions: par identifiant de déclaration. Vide dans les captures : rien n'est lu au trousseau.
    ///   - connectees, etats: imposés par les captures (un état FICTIF).
    init(connexions: [String: ConnexionOAuthApp], ouvrir: @escaping @Sendable (URL) async -> Bool,
         echeance: Duration = ClientOAuth.echeanceAutorisation,
         connectees: Set<String> = [], etats: [String: EtatAutorisationApp] = [:]) {
        self.connexions = connexions; self.ouvrir = ouvrir; self.echeance = echeance
        self.connectees = connectees; self.etats = etats
    }

    static let partage = ModeleConnexionsApp(connexions: ConnexionsApp.toutes, ouvrir: { url in
        await MainActor.run { NSWorkspace.shared.open(url) }
    })

    /// Relit au trousseau lesquelles ont des jetons (hors du fil de l'interface : chaque connexion est un acteur).
    func relire() async {
        var s = Set<String>()
        for (id, c) in connexions where await c.estConnectee { s.insert(id) }
        if s != connectees { connectees = s }
    }

    /// « Se connecter » : ouvre le navigateur et attend le retour. La tâche est rendue pour les bancs.
    @discardableResult
    func connecter(_ id: String) -> Task<Void, Never>? {
        guard let c = connexions[id] else { return nil }
        taches[id]?.cancel()
        let g = (generations[id] ?? 0) + 1
        generations[id] = g
        etats[id] = .attente
        let ouvrir = self.ouvrir, echeance = self.echeance
        let tache = Task { [weak self] in
            let r = await c.autoriser(echeance: echeance, ouvrir: ouvrir)
            guard let self, self.generations[id] == g else { return }
            self.taches[id] = nil
            switch r {
            case .success, .failure(.annulee): self.etats[id] = .repos
            case .failure(let e): self.etats[id] = .echec(e)
            }
            await self.relire()
        }
        taches[id] = tache
        return tache
    }

    /// « Annuler » : le récepteur se ferme, la page du navigateur ne mène plus nulle part.
    func annuler(_ id: String) {
        generations[id, default: 0] += 1
        taches[id]?.cancel()
        taches[id] = nil
        etats[id] = .repos
    }

    /// « Déconnecter » : les jetons de l'application sont effacés du trousseau. Spotify garde l'autorisation : la personne
    /// la retire dans son compte si elle le veut.
    func deconnecter(_ id: String) async {
        annuler(id)
        guard let c = connexions[id] else { return }
        await c.deconnecter()
        await relire()
    }
}
