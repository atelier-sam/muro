import AppKit
import Observation
import UserNotifications
import MonitorEngine

// Réglages › Notifications › « Sur ce Mac » (audit des réglages du 30/11).
//
// AVANT : « Notifier quand un service tombe » était allumé d'office, mais l'accord de macOS n'était demandé QUE par le bouton
// « Autoriser… », sans rien dire ensuite. Sans cet accord, `Notifier.incident` poste une bannière que macOS jette : l'interrupteur
// disait « oui » et aucune notification n'arrivait. Après un refus, « Autoriser… » ne faisait plus rien (macOS ne redemande pas).
//
// MAINTENANT : la page dit ce que macOS permet (autorisées, pas encore demandées, refusées) ; allumer l'interrupteur demande
// l'accord s'il n'a jamais été demandé ; après un refus, le bouton mène aux Réglages Système, le seul endroit où il se rend.
// macOS est derrière `CentreNotificationsMac`, injecté : un test ne demande jamais rien au vrai centre de notifications.

/// Ce que macOS permet, réduit à ce que la page doit dire.
enum StatutNotificationsMac: Equatable, Sendable {
    /// Pas encore lu.
    case inconnu
    /// Jamais demandé : macOS n'affichera rien avant l'accord.
    case aDemander
    case autorisees
    /// Refusé : macOS ne redemande plus, l'accord se rend dans Réglages Système › Notifications.
    case refusees
    /// Une copie lancée hors d'une application (`swift run`, un test) : macOS n'a pas de centre de notifications pour elle.
    case horsApplication
}

/// Le centre de notifications de macOS. Injecté : la vraie fenêtre prend `CentreNotificationsSysteme`, un test un faux.
protocol CentreNotificationsMac: Sendable {
    func statut() async -> StatutNotificationsMac
    /// Demande l'accord (la fenêtre de macOS, la première fois seulement).
    func demander() async
}

/// `UNUserNotificationCenter`. Hors d'un paquet `.app`, il n'est jamais touché (il s'arrête net sans paquet).
struct CentreNotificationsSysteme: CentreNotificationsMac {
    private var dansUneApplication: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func statut() async -> StatutNotificationsMac {
        guard dansUneApplication else { return .horsApplication }
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional: return .autorisees
        case .denied: return .refusees
        case .notDetermined: return .aDemander
        @unknown default: return .inconnu
        }
    }

    func demander() async {
        guard dansUneApplication else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }
}

/// Ce que la ligne « Notifications macOS » montre. Pur.
struct PlanNotificationsMac: Equatable, Sendable {
    enum Bouton: Equatable, Sendable {
        /// Demander l'accord à macOS.
        case autoriser
        /// L'accord a été refusé : il ne se rend que dans les Réglages Système.
        case ouvrirReglagesSysteme
    }

    let phrase: String?
    /// La phrase dit un problème : l'interrupteur promet des notifications que macOS n'affichera pas.
    let ambre: Bool
    let bouton: Bouton?

    static func calculer(statut: StatutNotificationsMac, notifier: Bool) -> PlanNotificationsMac {
        switch statut {
        case .inconnu:
            return PlanNotificationsMac(phrase: nil, ambre: false, bouton: .autoriser)
        case .autorisees:
            return PlanNotificationsMac(phrase: L("Autorisées : macOS les affiche."), ambre: false, bouton: nil)
        case .aDemander:
            return PlanNotificationsMac(
                phrase: notifier ? L("macOS ne les a pas encore autorisées : aucune ne s'affichera avant ton accord.")
                                 : L("Pas encore autorisées par macOS."),
                ambre: notifier, bouton: .autoriser)
        case .refusees:
            return PlanNotificationsMac(
                phrase: notifier ? L("macOS les refuse : aucune ne s'affiche. L'accord se rend dans Réglages Système › Notifications.")
                                 : L("Refusées par macOS (Réglages Système › Notifications)."),
                ambre: notifier, bouton: .ouvrirReglagesSysteme)
        case .horsApplication:
            return PlanNotificationsMac(phrase: L("Possible seulement depuis l'application installée."), ambre: false, bouton: nil)
        }
    }
}

@MainActor
@Observable
final class ModeleNotificationsMac {
    /// La page des notifications des Réglages Système.
    static let reglagesSysteme = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!

    @ObservationIgnored private let centre: any CentreNotificationsMac
    @ObservationIgnored private let ouvrirURL: @MainActor (URL) -> Void
    private(set) var statut: StatutNotificationsMac = .inconnu

    init(centre: any CentreNotificationsMac = CentreNotificationsSysteme(),
         ouvrirURL: @escaping @MainActor (URL) -> Void = { _ = NSWorkspace.shared.open($0) }) {
        self.centre = centre
        self.ouvrirURL = ouvrirURL
    }

    func plan(notifier: Bool) -> PlanNotificationsMac { .calculer(statut: statut, notifier: notifier) }

    func lire() async { statut = await centre.statut() }

    /// Le bouton de la ligne : demander l'accord, ou, refusé, ouvrir les Réglages Système (macOS ne redemande plus).
    func autoriser() async {
        await lire()
        if statut == .refusees { ouvrirURL(Self.reglagesSysteme); return }
        await centre.demander()
        await lire()
    }

    /// L'interrupteur « Notifier quand un service tombe » vient d'être allumé. WHY : sans accord, macOS jette chaque bannière ;
    /// un interrupteur allumé sans accord promettrait ce qui n'arrivera pas. L'accord est demandé tout de suite, une fois.
    func notifierAllume() async {
        await lire()
        guard statut == .aDemander else { return }
        await centre.demander()
        await lire()
    }
}
