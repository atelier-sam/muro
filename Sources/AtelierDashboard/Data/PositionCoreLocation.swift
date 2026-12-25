import CoreLocation
import Foundation
import MonitorEngine

// MARK: - La porte de position branchée sur CoreLocation (« Utiliser ma position », Réglages › Météo › Lieu)
//
// Le seul fichier qui touche CoreLocation et CLGeocoder. Aucune épreuve ne l'appelle (elles passent un double à
// `PositionLieuModele`) : la vraie demande de permission et la vraie position ne se prouvent que sur le Mac du mur.
//
// Une demande = un `CLLocationManager` NEUF, créé au toucher du bouton et rendu à la fin : rien n'est créé à l'ouverture de la
// page, et aucun gestionnaire ne survit à sa demande (pas de suivi). `requestLocation` (une position, puis l'arrêt) et non
// `startUpdatingLocation` ; précision au kilomètre (le Wi-Fi suffit, aucune puce GPS sur un Mac).
//
// Échéance : 30 s après l'envoi de `requestLocation` (CoreLocation finit d'ordinaire par une erreur, mais sans délai documenté).
// L'attente de la réponse de la personne à la demande de permission N'EST PAS bornée : elle lit la fenêtre du système, on ne la
// presse pas.
//
// Le nom : `CLGeocoder.reverseGeocodeLocation` (la ville, son fuseau). Un repère inverse en échec n'est pas un échec de position :
// la porte rend la position sans nom, et le modèle l'appelle « Ma position ».

@MainActor
final class PositionCoreLocation: FournisseurPosition {
    static let echeance: Duration = .seconds(30)

    init() {}

    func positionUnique() async -> IssuePosition {
        // `locationServicesEnabled` peut bloquer : macOS le signale s'il est appelé sur le fil principal.
        let serviceActif = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
        guard serviceActif else { return .serviceCoupe }
        let demande = DemandeUnique()
        let position: CLLocation
        switch await demande.lancer() {
        case .position(let p): position = p
        case .issue(let issue): return issue
        }
        let (ville, fuseau) = await Self.nommer(position)
        return .trouvee(ReperePosition(latitude: position.coordinate.latitude, longitude: position.coordinate.longitude,
                                       ville: ville, fuseau: fuseau))
    }

    nonisolated static var phraseParDefaut: String { L("La position du Mac n'a pas pu être lue.") }

    /// La ville et le fuseau de la position ; (nil, nil) si le repère inverse échoue.
    /// Hors de l'acteur principal : les repères (`CLPlacemark`) ne traversent pas d'acteur, seuls deux textes en sortent.
    private nonisolated static func nommer(_ position: CLLocation) async -> (String?, String?) {
        guard let repere = try? await CLGeocoder().reverseGeocodeLocation(position).first else { return (nil, nil) }
        return (repere.locality, repere.timeZone?.identifier)
    }

    /// Une erreur de CoreLocation, en phrase (le refus a son propre état).
    nonisolated static func issue(_ erreur: Error) -> IssuePosition {
        switch (erreur as? CLError)?.code {
        case .denied?: return .refusee
        case .locationUnknown?: return .echec(L("Le Mac n'a pas trouvé sa position (aucun réseau Wi-Fi alentour ?)."))
        case .network?: return .echec(L("Pas de réseau : la position du Mac n'a pas pu être lue."))
        default: return .echec(phraseParDefaut)
        }
    }
}

/// Le délégué d'UNE demande : il garde le gestionnaire, demande la permission si elle n'est pas décidée, puis une position.
/// Il ne rend qu'une fois (les rappels qui suivent sont ignorés).
@MainActor
private final class DemandeUnique: NSObject, @preconcurrency CLLocationManagerDelegate {
    /// Ce qu'une demande rend : une position à nommer, ou déjà l'issue (refus, échec).
    enum Lue { case position(CLLocation), issue(IssuePosition) }

    private let gestionnaire = CLLocationManager()
    private var suite: CheckedContinuation<Lue, Never>?
    private var positionDemandee = false
    private var echeance: Task<Void, Never>?

    func lancer() async -> Lue {
        await withCheckedContinuation { c in
            suite = c
            gestionnaire.delegate = self
            gestionnaire.desiredAccuracy = kCLLocationAccuracyKilometer
            evaluer(gestionnaire.authorizationStatus)
        }
    }

    private func evaluer(_ statut: CLAuthorizationStatus) {
        switch statut {
        case .notDetermined:
            // La fenêtre du système s'ouvre ; la suite arrive par `locationManagerDidChangeAuthorization`.
            gestionnaire.requestWhenInUseAuthorization()
        case .denied:
            finir(.issue(.refusee))
        case .restricted:
            finir(.issue(.echec(L("La localisation est bloquée sur ce Mac (profil de gestion ou contrôle parental)."))))
        case .authorizedAlways, .authorizedWhenInUse:
            guard !positionDemandee else { return }
            positionDemandee = true
            gestionnaire.requestLocation()
            echeance = Task { [weak self] in
                try? await Task.sleep(for: PositionCoreLocation.echeance)
                guard !Task.isCancelled else { return }
                self?.finir(.issue(.echec(L("Le Mac n'a pas donné sa position (\(PositionCoreLocation.echeance.components.seconds) s)."))))
            }
        @unknown default:
            finir(.issue(.echec(PositionCoreLocation.phraseParDefaut)))
        }
    }

    private func finir(_ r: Lue) {
        echeance?.cancel()
        echeance = nil
        gestionnaire.delegate = nil
        suite?.resume(returning: r)
        suite = nil
    }

    // CoreLocation rappelle sur le fil où le gestionnaire a été créé : le principal (ce type est `@MainActor`).

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard suite != nil else { return }
        evaluer(manager.authorizationStatus)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let derniere = locations.last else { return }
        finir(.position(derniere))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finir(.issue(PositionCoreLocation.issue(error)))
    }
}
