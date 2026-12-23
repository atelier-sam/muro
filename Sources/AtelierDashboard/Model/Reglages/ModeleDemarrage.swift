import Foundation
import Observation
import ServiceManagement
import MonitorEngine

// Réglages › Général › « Lancer au démarrage de la session » (audit des réglages du 30/11).
//
// AVANT : l'interrupteur était un `@State` posé une fois à l'ouverture, et le geste appelait `SMAppService.register()` dans un
// `try` qui avalait l'erreur. Un refus de macOS (copie non signée, accord en attente dans Réglages Système) laissait
// l'interrupteur ALLUMÉ alors que rien n'était inscrit : la page disait le contraire de ce que macOS retenait.
//
// MAINTENANT : l'interrupteur dit ce que macOS a RETENU, relu après chaque geste ; un refus est dit en toutes lettres ; un accord
// en attente est dit avec la porte des Réglages Système. macOS est derrière `ServiceOuverture`, injecté : un test ne s'inscrit
// jamais à la connexion de la personne.

/// Ce que macOS dit de l'ouverture de l'application à la connexion, réduit à ce que la page doit dire.
enum StatutOuverture: Equatable, Sendable {
    /// Inscrite et permise.
    case active
    /// Inscrite, mais macOS attend l'accord de la personne (Réglages Système › Général › Ouverture).
    case aAutoriser
    /// Pas inscrite.
    case inactive
    /// Une copie lancée hors d'une application (`swift run`, un test) : macOS n'inscrit que l'application installée.
    case horsApplication
}

/// La porte vers macOS. Injectée : la vraie fenêtre prend `ServiceOuvertureSysteme`, un test un faux.
@MainActor
protocol ServiceOuverture {
    var statut: StatutOuverture { get }
    func inscrire() throws
    func desinscrire() throws
    func ouvrirReglagesSysteme()
}

/// `SMAppService.mainApp`. Hors d'un paquet `.app`, rien n'est demandé à macOS : la réponse est `horsApplication`.
struct ServiceOuvertureSysteme: ServiceOuverture {
    var statut: StatutOuverture {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return .horsApplication }
        switch SMAppService.mainApp.status {
        case .enabled: return .active
        case .requiresApproval: return .aAutoriser
        case .notFound: return .horsApplication
        case .notRegistered: return .inactive
        @unknown default: return .inactive
        }
    }
    func inscrire() throws { try SMAppService.mainApp.register() }
    func desinscrire() throws { try SMAppService.mainApp.unregister() }
    func ouvrirReglagesSysteme() { SMAppService.openSystemSettingsLoginItems() }
}

/// Ce que la ligne montre. Pur : l'état de macOS et le dernier refus entrent, l'interrupteur et la phrase sortent.
struct PlanDemarrage: Equatable, Sendable {
    /// L'interrupteur : ce que macOS a retenu, jamais le dernier clic.
    let allume: Bool
    /// Le geste a-t-il un sens ici (une copie hors application ne peut pas s'inscrire) ?
    let actif: Bool
    let phrase: String?
    let ambre: Bool
    /// Montrer « Ouvrir les Réglages Système » (l'accord se donne là, pas ici).
    let ouvrirReglages: Bool

    static let phraseHorsApplication = L("Possible seulement depuis l'application installée.")
    static let phraseAAutoriser = L("macOS attend ton accord : Réglages Système › Général › Ouverture.")

    static func calculer(statut: StatutOuverture, refus: String?) -> PlanDemarrage {
        let allume = statut == .active || statut == .aAutoriser
        switch statut {
        case .horsApplication:
            return PlanDemarrage(allume: false, actif: false, phrase: phraseHorsApplication, ambre: false, ouvrirReglages: false)
        case .aAutoriser:
            return PlanDemarrage(allume: true, actif: true, phrase: refus.map(phraseRefus) ?? phraseAAutoriser, ambre: true,
                                 ouvrirReglages: true)
        case .active, .inactive:
            return PlanDemarrage(allume: allume, actif: true, phrase: refus.map(phraseRefus), ambre: refus != nil,
                                 ouvrirReglages: false)
        }
    }

    static func phraseRefus(_ raison: String) -> String { L("macOS a refusé : \(raison)") }
}

@MainActor
@Observable
final class ModeleDemarrage {
    @ObservationIgnored private let service: any ServiceOuverture
    private(set) var statut: StatutOuverture
    /// La raison du dernier refus de macOS ; effacée au geste suivant.
    private(set) var refus: String?

    init(service: any ServiceOuverture = ServiceOuvertureSysteme()) {
        self.service = service
        statut = service.statut
    }

    var plan: PlanDemarrage { .calculer(statut: statut, refus: refus) }

    /// Relit macOS (à l'ouverture de la page : l'accord a pu être donné dans Réglages Système entre-temps).
    func relire() { statut = service.statut }

    func basculer(_ allumer: Bool) {
        refus = nil
        do {
            if allumer { try service.inscrire() } else { try service.desinscrire() }
        } catch {
            refus = (error as NSError).localizedDescription
        }
        // WHY : l'interrupteur suit ce que macOS a retenu, relu APRÈS le geste ; un refus le laisse là où il était.
        statut = service.statut
    }

    func ouvrirReglagesSysteme() { service.ouvrirReglagesSysteme() }
}
