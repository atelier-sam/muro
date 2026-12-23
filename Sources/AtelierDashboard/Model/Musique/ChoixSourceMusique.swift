import Foundation
import MonitorEngine

/// Le réglage Musique (M3, `decision-musique.md` §2) : « Automatique » par défaut, le mur montre ce qui JOUE ; ou une
/// source forcée (« Spotify seulement », « Le Mac seulement », un plugin source).
///
/// Pourquoi un type à part d'`IdentifiantSource` : « Automatique » n'est pas une source qu'on lit, c'est une règle qui en
/// choisit une à chaque lecture (`ArbitreMusique`). Le mêler aux sources aurait fait d'« auto » une source sans lecture.
enum ChoixSourceMusique: Equatable, Hashable, Sendable {
    case automatique
    case forcee(IdentifiantSource)

    /// Raccourcis lisibles (les tests, les captures).
    static let spotify = ChoixSourceMusique.forcee(.spotify)
    static let macSysteme = ChoixSourceMusique.forcee(.macSysteme)

    /// La source forcée, nil en Automatique.
    var forcee: IdentifiantSource? { if case .forcee(let id) = self { id } else { nil } }

    // MARK: Stockage

    /// La clé du réglage depuis M3. L'ancienne (`sourceMusique`) n'est plus écrite : relue une fois pour la migration.
    static let cle = "choixSourceMusique"
    static let ancienneCle = "sourceMusique"
    static let valeurAutomatique = "auto"

    var valeurStockee: String {
        switch self {
        case .automatique: Self.valeurAutomatique
        case .forcee(let id): id.rawValue
        }
    }

    /// Relit le réglage. Avec la clé de M3, sa valeur ; une valeur inconnue (version future, fichier abîmé) = Automatique.
    ///
    /// MIGRATION de l'ancien choix exclusif (`sourceMusique`, d'avant M3) :
    ///   - « spotify » (ou rien) → Automatique. Avant M3, Spotify était la seule source qui marchait au mur (l'adaptateur
    ///     n'était pas livré) : l'avoir choisi ne disait pas « jamais le Mac ». Critère de la décision du 27/11 : « ce qui
    ///     sort des enceintes est ce qui est à l'écran, sans réglage » ;
    ///   - « mac » ou un plugin → gardé, forcé : un choix explicite d'une source qui n'est pas celle par défaut ;
    ///   - une valeur illisible → Automatique.
    /// Lire n'écrit rien : la nouvelle clé n'est posée qu'au premier changement de la personne.
    static func relire(nouvelle: String?, ancienne: String?) -> ChoixSourceMusique {
        if let nouvelle {
            if nouvelle == valeurAutomatique { return .automatique }
            return IdentifiantSource(rawValue: nouvelle).map(ChoixSourceMusique.forcee) ?? .automatique
        }
        guard let ancienne, let id = IdentifiantSource(rawValue: ancienne), id != .spotify else { return .automatique }
        return .forcee(id)
    }
}
