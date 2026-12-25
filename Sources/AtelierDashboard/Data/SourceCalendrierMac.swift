import EventKit
import Foundation
import MonitorEngine

// MARK: - La porte vers l'app Calendrier du Mac, branchée sur EventKit (#72, PLAN.md A5)
//
// Le SEUL fichier qui importe EventKit. Aucune épreuve ne l'appelle (elles passent un `FournisseurCalendrier` factice) : la
// vraie invite et la vraie lecture ne se prouvent que sur le Mac du mur (modèle : `PositionCoreLocation`).
//
// - UN `EKEventStore` vivant (`partage`), créé au premier besoin : jamais au lancement, et jamais si la personne n'a pas choisi
//   « Calendrier du Mac » ni ouvert sa page. Lire l'état de l'autorisation n'en crée pas (méthode de classe).
// - `requestFullAccessToEvents` (macOS 14+) seulement depuis `demanderAcces`, que seul le bouton « Autoriser l'accès au
//   calendrier » appelle ; et seulement si personne n'a répondu (sinon macOS n'ouvrirait rien : on dit l'état).
// - La lecture (`events(matching:)`, synchrone et lente sur un gros agenda) se fait HORS du fil principal, comme Apple le
//   recommande ; seules des valeurs (`EvenementDuMac`) en sortent.
// - `EKEventStoreChanged` : un rappel qui ne lit rien (le modèle relira au tour suivant), donc aucune boucle.
// - Sans `NSCalendarsFullAccessUsageDescription` dans l'Info.plist, macOS refuse en silence : les deux produits la portent
//   (`Scripts/dev-build.sh`).

@MainActor
final class SourceCalendrierMac: FournisseurCalendrier {
    static let partage = SourceCalendrierMac()

    /// Le magasin, créé au premier besoin et gardé : un seul vivant pour toute l'app.
    private var magasinCree: EKEventStore?
    private var magasin: EKEventStore {
        if let m = magasinCree { return m }
        let m = EKEventStore()
        magasinCree = m
        return m
    }
    private var observateur: NSObjectProtocol?
    /// Les abonnés, UN par propriétaire (L3), tenus faiblement : un modèle disparu n'est ni retenu ni rappelé.
    private var abonnes: [ObjectIdentifier: (proprietaire: Faible, action: @MainActor () -> Void)] = [:]
    private struct Faible { weak var objet: AnyObject? }

    private init() {}

    var acces: AccesCalendrier { Self.acces(EKEventStore.authorizationStatus(for: .event)) }

    nonisolated static func acces(_ statut: EKAuthorizationStatus) -> AccesCalendrier {
        switch statut {
        case .notDetermined: .nonDemande
        case .restricted: .restreint
        case .fullAccess: .accorde
        // `.writeOnly` permet d'AJOUTER, pas de lire : pour le mur, c'est un refus.
        case .denied, .writeOnly: .refuse
        // `.authorized` (déprécié depuis macOS 14) n'est plus rendu par le système ; inconnu : on ne lit pas.
        default: .refuse
        }
    }

    func demanderAcces() async -> AccesCalendrier {
        guard acces == .nonDemande else { return acces }
        // Une erreur (plist sans la phrase, refus) n'est pas une raison de deviner : on relit l'état.
        _ = try? await magasin.requestFullAccessToEvents()
        return acces
    }

    func calendriers() async -> [CalendrierDuMac] {
        guard acces == .accorde else { return [] }
        let boite = Boite(magasin: magasin)
        return await Task.detached(priority: .utility) {
            boite.magasin.calendars(for: .event).map { c in
                CalendrierDuMac(id: c.calendarIdentifier, titre: c.title, compte: c.source?.title ?? "",
                                nature: PlanCalendrierMac.nature(titre: c.title, anniversaires: c.type == .birthday))
            }
        }.value
    }

    func evenements(de debut: Date, a fin: Date, calendriers ids: Set<String>) async -> [EvenementDuMac]? {
        guard acces == .accorde else { return nil }
        guard !ids.isEmpty else { return [] }
        let boite = Boite(magasin: magasin)
        return await Task.detached(priority: .utility) {
            let m = boite.magasin
            let choisis = m.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) }
            guard !choisis.isEmpty else { return [] }
            // Le prédicat déplie les récurrences : une occurrence par événement rendu (rien à repasser par ICalRecurrence).
            let predicat = m.predicateForEvents(withStart: debut, end: fin, calendars: choisis)
            return m.events(matching: predicat).map { e in
                EvenementDuMac(titre: e.title ?? L("(sans titre)"), debut: e.startDate, fin: e.endDate,
                               journeeEntiere: e.isAllDay, lieu: e.location ?? "", annule: e.status == .canceled,
                               calendrier: e.calendar?.calendarIdentifier ?? "")
            }
        }.value
    }

    func surChangement(pour proprietaire: AnyObject, _ action: @escaping @MainActor () -> Void) {
        oublierLesDisparus()
        abonnes[ObjectIdentifier(proprietaire)] = (Faible(objet: proprietaire), action)
        guard observateur == nil else { return }
        observateur = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: magasin,
                                                             queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.oublierLesDisparus()
                self.abonnes.values.forEach { $0.action() }
            }
        }
    }

    func retirerAbonnement(de proprietaire: AnyObject) {
        abonnes[ObjectIdentifier(proprietaire)] = nil
        oublierLesDisparus()
    }

    /// Les abonnés dont le propriétaire est parti s'en vont ; plus personne : l'écoute du système s'arrête.
    private func oublierLesDisparus() {
        abonnes = abonnes.filter { $0.value.proprietaire.objet != nil }
        if abonnes.isEmpty, let o = observateur {
            NotificationCenter.default.removeObserver(o)
            observateur = nil
        }
    }
}

/// Le magasin passé à la lecture hors du fil principal. EventKit le prévoit (`events(matching:)` « sur un fil d'arrière-plan »,
/// doc d'Apple) ; Swift ne le sait pas, d'où la boîte.
private struct Boite: @unchecked Sendable { let magasin: EKEventStore }
