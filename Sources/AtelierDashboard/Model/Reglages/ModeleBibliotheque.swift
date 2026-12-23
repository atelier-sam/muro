import AppKit
import Foundation
import MonitorEngine

// MARK: - Les gestes de la bibliothèque de connecteurs (Réglages › Connexions)
//
// Connecter, Reconnecter, Retirer. Le PLAN (`PlanBibliotheque`) dit quoi montrer ; ce modèle fait les gestes et retient ce
// qui vient de se passer (la confirmation verte, la phrase d'un échec) pour la fiche.
//
// Retirer EFFACE les secrets du compte du trousseau (par `SecretStore`, jamais le gestionnaire de secrets) puis note le connecteur comme
// retiré (`ConnecteursRetires`) : la lecture des secrets ne les sert plus, même si la source de secrets de développement ou une
// variable d'environnement les détient. L'autorisation menée par l'application (Spotify) est déconnectée aussi.
// Connecter et Reconnecter lèvent la note une fois le compte posé.
//
// Les écritures passent par `TrousseauConnecteurs` : la vraie fenêtre écrit au trousseau, un banc garde tout en mémoire
// (aucun essai ne lit ni n'écrit un secret de la personne).

/// Ce que les gestes écrivent. `SecretStore` en production ; un faux dans les bancs.
@MainActor
protocol TrousseauConnecteurs: AnyObject {
    func poser(_ cle: SecretKey, _ valeur: String)
    func effacer(_ cle: SecretKey)
}

/// Le trousseau de l'application. Jamais le gestionnaire de secrets : il n'appartient pas au Dashboard. La page relit l'état « posé » des
/// clés du connecteur après chaque geste (`SettingsStore.rafraichirPose`).
@MainActor
final class TrousseauDuDashboard: TrousseauConnecteurs {
    func poser(_ cle: SecretKey, _ valeur: String) { SecretStore.set(cle, valeur) }
    func effacer(_ cle: SecretKey) { SecretStore.set(cle, nil) }
}

@MainActor
@Observable
final class ModeleBibliotheque {

    /// Ce qui vient de réussir, dit en vert dans la fiche (`ConfirmationReglage`), ou le retrait qui vient d'avoir lieu.
    enum Confirmation: Equatable, Sendable {
        case connecte(IdConnecteur)
        case retire(IdConnecteur)
        /// Le navigateur est ouvert par le chemin d'une autre unité (« Ré-autoriser par Echo ») : la suite se fait là-bas.
        case navigateur(IdConnecteur)

        var id: IdConnecteur {
            switch self { case .connecte(let i), .retire(let i), .navigateur(let i): i }
        }
    }

    private(set) var retires: Set<IdConnecteur>
    private(set) var confirmation: Confirmation?
    /// La phrase d'un geste qui n'a pas pu se faire (« l'identifiant de l'application manque »), par connecteur.
    private(set) var echecs: [IdConnecteur: String] = [:]

    @ObservationIgnored private let registre: [Connecteur]
    @ObservationIgnored private let gardien: ConnecteursRetires
    @ObservationIgnored private let trousseau: TrousseauConnecteurs
    @ObservationIgnored let connexionsApp: ModeleConnexionsApp
    /// L'adresse d'autorisation du chemin d'une autre unité (Echo) ; nil = elle ne se construit pas.
    @ObservationIgnored private let adresseReautorisation: @Sendable (IdConnecteur) async -> URL?
    @ObservationIgnored private let ouvrir: @MainActor (URL) -> Void

    init(registre: [Connecteur] = RegistreConnecteurs.livres, gardien: ConnecteursRetires, trousseau: TrousseauConnecteurs,
         connexionsApp: ModeleConnexionsApp,
         adresseReautorisation: @escaping @Sendable (IdConnecteur) async -> URL? = { _ in nil },
         ouvrir: @escaping @MainActor (URL) -> Void = { _ in }) {
        self.registre = registre; self.gardien = gardien; self.trousseau = trousseau; self.connexionsApp = connexionsApp
        self.adresseReautorisation = adresseReautorisation; self.ouvrir = ouvrir
        retires = gardien.ids
    }

    /// Celui de l'application : la fenêtre de Réglages et les tuiles du mur lisent le MÊME (un retrait se voit partout).
    /// L'adresse de « Ré-autoriser par … » est celle que l'unité qui offre ce chemin DÉCLARE (`ReglagesUnite.reautorisation`).
    static let partage = ModeleBibliotheque(
        gardien: .partage, trousseau: TrousseauDuDashboard(), connexionsApp: .partage,
        adresseReautorisation: { id in await DeclarationsUnites.adresseReautorisation(id) }, ouvrir: { NSWorkspace.shared.open($0) })

    private func connecteur(_ id: IdConnecteur) -> Connecteur? { registre.first { $0.id == id } }

    /// Une fiche qu'on quitte oublie ce qui vient de s'y passer.
    func oublierConfirmation() { confirmation = nil }

    // MARK: Retirer

    /// Efface les secrets du compte, note le retrait, déconnecte l'autorisation de l'application. Les identifiants
    /// (l'identifiant de l'application, de la conversation, de la boutique) restent : reconnecter n'oblige pas à tout
    /// ressaisir.
    func retirer(_ id: IdConnecteur) async {
        guard let c = connecteur(id) else { return }
        // La note d'abord : entre deux écritures, plus aucune lecture ne sert le compte.
        gardien.retirer(id)
        for k in c.secrets { trousseau.effacer(k) }
        if let app = c.autorisationApp { await connexionsApp.deconnecter(app) }
        retires = gardien.ids
        echecs[id] = nil
        confirmation = .retire(id)
    }

    // MARK: Connecter, Reconnecter

    /// « Enregistrer » sous les champs : pose chaque valeur non vide d'une clé DU connecteur, puis lève le retrait. Rend
    /// `false` (et n'écrit rien) si aucun secret du compte n'est donné ni déjà posé : un connecteur sans secret n'est pas
    /// connecté.
    @discardableResult
    func enregistrer(_ id: IdConnecteur, valeurs: [SecretKey: String], dejaPose: (SecretKey) -> Bool = { _ in false }) -> Bool {
        guard let c = connecteur(id) else { return false }
        let propres = valeurs.compactMapValues { v -> String? in
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }.filter { c.cles.contains($0.key) }
        let secretDonne = c.secrets.contains { propres[$0] != nil }
        // Un retrait a effacé le secret : « dejaPose » ne compte que s'il n'est pas retiré.
        let secretDejaLa = !gardien.estRetire(id) && c.secrets.contains(where: dejaPose)
        guard secretDonne || secretDejaLa else {
            let manquant = c.champs.first { c.secrets.contains($0.cle) }?.libelle.lowercased() ?? L("le jeton")
            echecs[id] = L("Colle d'abord \(manquant).")
            return false
        }
        for k in c.cles { if let v = propres[k] { trousseau.poser(k, v) } }
        gardien.retablir(id)
        retires = gardien.ids
        echecs[id] = nil
        confirmation = .connecte(id)
        return true
    }

    /// « Connecter » / « Reconnecter » par l'application (OAuth) : le retrait n'est levé qu'une fois l'autorisation
    /// réussie (une connexion annulée ne rend pas au gestionnaire de secrets un compte que la personne a retiré). La tâche est rendue pour
    /// les bancs.
    @discardableResult
    func connecterParLApplication(_ id: IdConnecteur) -> Task<Void, Never>? {
        guard let c = connecteur(id), let app = c.autorisationApp else { return nil }
        echecs[id] = nil
        confirmation = nil
        guard let tache = connexionsApp.connecter(app) else { return nil }
        return Task { [weak self] in
            await tache.value
            guard let self else { return }
            if self.connexionsApp.connectees.contains(app) {
                self.gardien.retablir(id)
                self.retires = self.gardien.ids
                self.confirmation = .connecte(id)
            }
        }
    }

    func annulerConnexion(_ id: IdConnecteur) {
        guard let app = connecteur(id)?.autorisationApp else { return }
        connexionsApp.annuler(app)
    }

    /// « Ré-autoriser par … » : le chemin qu'une autre unité offre (Echo). L'adresse qui ne se construit pas le DIT (audit
    /// du 30/11 : le bouton ne faisait rien et ne disait rien). Le retrait est levé quand le navigateur s'ouvre : la suite
    /// (le jeton) arrive par cette unité, hors de la vue de l'application.
    func reautoriser(_ id: IdConnecteur) async {
        guard let url = await adresseReautorisation(id) else {
            echecs[id] = PlanBibliotheque.phraseSansIdentifiantApp
            confirmation = nil
            return
        }
        gardien.retablir(id)
        retires = gardien.ids
        echecs[id] = nil
        confirmation = .navigateur(id)
        ouvrir(url)
    }
}
