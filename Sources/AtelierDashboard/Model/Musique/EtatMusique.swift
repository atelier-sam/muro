import Foundation
import MonitorEngine

/// La santé de chaque source de musique, telle que la dernière lecture du mur l'a vue (V1 §1.5).
///
/// Écrit par `AppModel` (une source qui répond, ou dit pourquoi elle ne répond pas), lu par Réglages › Musique pour
/// dire la même chose que le mur. Partagé comme `ModeleDispositionMur.partage` : la fenêtre de Réglages n'a pas le
/// modèle du mur, elle lit cet état commun. Une instance neuve par test.
@MainActor
@Observable
final class EtatMusique {
    static let partage = EtatMusique()

    private(set) var sante: [IdentifiantSource: SanteSource] = [:]

    func sante(de source: IdentifiantSource) -> SanteSource { sante[source] ?? .inconnue }

    func noter(_ valeur: SanteSource, de source: IdentifiantSource) {
        if sante[source] != valeur { sante[source] = valeur }
    }

    /// Une source qu'on vient de quitter n'a plus de santé connue : la prochaine lecture la dira.
    func oublier(_ source: IdentifiantSource) { sante[source] = nil }
}
