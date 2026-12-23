import Foundation

// MARK: - Modèle de widget déclaratif (generative-UI ready)
//
// Le rendu DÉRIVE de ce modèle ; rien n'est codé en dur. Une IA pourra produire ou ranger des widgets en
// émettant ces valeurs : chaque widget déclare ses formes (`Forme`), la disposition (`DispositionMur`) dit où
// la personne l'a rangé, et seules les alertes (`Alertes`) déplacent quelque chose. Depuis R2 il n'y a plus
// de note d'importance : voir docs/DESIGN.md.

/// Nature d'un widget natif : l'identité qu'une unité DÉCLARE (`ModuleUnite.kind`), jamais une liste fermée du cœur (P1,
/// décision « unités en modules » du 30/11). Son texte est la clé de `mur.json` (`natif.<rawValue>`), inchangée depuis
/// l'ancienne énumération : `sales`, `agents`… gardent leur nom de fichier.
///
/// Les widgets des unités PUBLIQUES sont nommés ici ; ceux des unités de l'atelier le sont dans leurs propres fichiers
/// (`extension WidgetKind`), qui quitteront la build publique avec elles (P2).
///
/// `init?(rawValue:)` ne reconnaît que les widgets ENREGISTRÉS (`RegistreModules`) : un natif inconnu de ce Dashboard
/// (d'une version plus récente, ou d'une unité absente de cette build) n'est pas lu, comme avant avec l'énumération.
public struct WidgetKind: RawRepresentable, Hashable, Codable, Sendable, CaseIterable {
    public let rawValue: String

    /// Une identité DÉCLARÉE par une unité (sans consulter le registre : c'est elle qui le remplit).
    public init(id: String) { rawValue = id }

    /// Une identité LUE (un fichier, une clé) : nil si aucune unité enregistrée ne la porte.
    public init?(rawValue: String) {
        guard RegistreModules.kinds.contains(WidgetKind(id: rawValue)) else { return nil }
        self.rawValue = rawValue
    }

    /// Les widgets connus, dans l'ordre du registre (celui de l'ancienne énumération).
    public static var allCases: [WidgetKind] { RegistreModules.kinds }

    static let spotify = WidgetKind(id: "spotify")
    static let services = WidgetKind(id: "services")
    static let rdv = WidgetKind(id: "rdv")
    static let weather = WidgetKind(id: "weather")
    static let clock = WidgetKind(id: "clock")
    /// Les raccourcis de l'en-tête (R1) : jamais une tuile du mur. Ce widget ne nomme que leur CARTE plein écran,
    /// ouverte par le bouton « … » de la rangée.
    static let raccourcis = WidgetKind(id: "raccourcis")
}

/// États de l'app : briefing transitoire (réveil/événement) puis carousel de pages.
enum DashboardMode: String, Codable, Sendable {
    case briefing
    case paged
}
