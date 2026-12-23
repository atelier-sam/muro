import AppKit
import Foundation
import MonitorEngine

// MARK: - Les connexions OAuth des exemplaires, vues du formulaire (PLAN V2 §2.4f)
//
// Un plugin qui déclare `secrets[].oauth2` ne demande pas qu'on colle un jeton : la personne « Se connecte », dans son
// navigateur, chez le fournisseur que l'approbation a nommé. Ce modèle tient où en est chaque autorisation (en attente du
// navigateur, ou la phrase de son échec) ; les jetons, eux, ne passent jamais par ici (`ConnexionsPlugins` les range au
// trousseau et les rafraîchit). Même patron que `ModeleConnexionsApp` (Spotify par l'application), dont il reprend l'état
// (`EtatAutorisationApp`) : une même chose a le même visage.
//
// Une autorisation vit dans le modèle des plugins, pas dans la vue : fermer le formulaire pendant que la personne termine
// dans le navigateur ne la coupe pas (le récepteur se ferme seul au bout de cinq minutes). Une seconde demande remplace la
// première, et le verdict tardif de la première n'écrase pas l'état de la seconde (`generations`).
//
// On ne se connecte que pour un exemplaire ENREGISTRÉ : les jetons vivent dans SON service du trousseau
// (`JetonsPlugin.service(plugin:exemplaire:)`), qui n'existe pas avant. Le formulaire d'un exemplaire neuf le dit.

@MainActor
@Observable
final class ConnexionsExemplaires {
    private(set) var etats: [String: EtatAutorisationApp] = [:]
    /// Le trousseau des jetons de plugin : SON préfixe de service (un banc a le sien) et SES connexions.
    @ObservationIgnored private let jetons: JetonsPlugin
    @ObservationIgnored private let ouvrir: @Sendable (URL) async -> Bool
    @ObservationIgnored private let echeance: Duration
    @ObservationIgnored private var generations: [String: Int] = [:]
    @ObservationIgnored private var taches: [String: Task<Void, Never>] = [:]
    /// Après chaque verdict et chaque déconnexion : le modèle des plugins relit ce que le trousseau détient (l'exemplaire
    /// passe de « à régler » à prêt, ou l'inverse) et relance la lecture.
    @ObservationIgnored var apres: (@MainActor (ExemplairePlugin) -> Void)?

    /// `ouvrir` : le navigateur de la personne en production ; un faux dans les bancs (aucun navigateur ne s'ouvre).
    init(jetons: JetonsPlugin,
         ouvrir: @escaping @Sendable (URL) async -> Bool = { url in await MainActor.run { NSWorkspace.shared.open(url) } },
         echeance: Duration = ClientOAuth.echeanceAutorisation) {
        self.jetons = jetons; self.ouvrir = ouvrir; self.echeance = echeance
    }

    static func cle(_ e: ExemplairePlugin, _ nom: String) -> String { "\(e.cle)|\(nom)" }

    func etat(_ e: ExemplairePlugin, nom: String) -> EtatAutorisationApp { etats[Self.cle(e, nom)] ?? .repos }

    /// Les états des connexions de CET exemplaire, par nom de secret (ce que le plan du formulaire lit).
    func etats(de e: ExemplairePlugin) -> [String: EtatAutorisationApp] {
        let prefixe = e.cle + "|"
        return Dictionary(uniqueKeysWithValues: etats.compactMap { k, v in
            k.hasPrefix(prefixe) ? (String(k.dropFirst(prefixe.count)), v) : nil
        })
    }

    /// « Se connecter » : ouvre le navigateur chez le fournisseur et attend le retour. La tâche est rendue pour les bancs.
    /// Un secret sans `oauth2` : rien ne se passe (`nil`).
    @discardableResult
    func connecter(_ e: ExemplairePlugin, secret: SecretPlugin) -> Task<Void, Never>? {
        guard secret.oauth2 != nil else { return nil }
        let k = Self.cle(e, secret.nom)
        taches[k]?.cancel()
        let g = (generations[k] ?? 0) + 1
        generations[k] = g
        etats[k] = .attente
        let connexions = jetons.connexions, ouvrir = self.ouvrir, echeance = self.echeance
        let service = jetons.service(plugin: e.plugin, exemplaire: e.id)
        let tache = Task { [weak self] in
            let r = await connexions.autoriser(service: service, secret: secret, echeance: echeance, ouvrir: ouvrir)
            guard let self, self.generations[k] == g else { return }
            self.taches[k] = nil
            switch r {
            case .success, .failure(.annulee): self.etats[k] = nil
            case .failure(let echec): self.etats[k] = .echec(echec)
            }
            self.apres?(e)
        }
        taches[k] = tache
        return tache
    }

    /// « Annuler » : la page du navigateur ne mène plus nulle part ; les jetons déjà rangés (aucun, puisque « Se
    /// connecter » n'est proposé qu'à un exemplaire non connecté) ne bougent pas.
    func annuler(_ e: ExemplairePlugin, nom: String) {
        let k = Self.cle(e, nom)
        generations[k, default: 0] += 1
        taches[k]?.cancel()
        taches[k] = nil
        etats[k] = nil
    }

    /// « Déconnecter » : l'autorisation en cours s'arrête et les jetons de l'exemplaire sont effacés du trousseau. Le
    /// fournisseur garde son autorisation : la personne la retire dans son compte si elle le veut.
    func deconnecter(_ e: ExemplairePlugin, nom: String) async {
        annuler(e, nom: nom)
        await jetons.connexions.deconnecter(service: jetons.service(plugin: e.plugin, exemplaire: e.id), nom: nom)
        apres?(e)
    }

    /// L'exemplaire est retiré : ses autorisations en cours sont oubliées (le trousseau, lui, est effacé par
    /// `JetonsPlugin.effacerTout`).
    func oublier(_ e: ExemplairePlugin) {
        for k in Array(etats.keys) + Array(taches.keys) where k.hasPrefix(e.cle + "|") {
            generations[k, default: 0] += 1
            taches[k]?.cancel()
            taches[k] = nil
            etats[k] = nil
        }
    }
}
