import CoreGraphics
import Foundation

// D'où une carte plein cadre s'ouvre. Remplace le couple `(WidgetKind, CGPoint)` que seize sites se passaient
// (chantier « Animations de base », phase B1) : un couple ne dit pas QUEL endroit a été touché, donc la carte ne
// peut pas y revenir en se refermant (phase C), et le même `WidgetKind` (`.agents`) a au moins trois sources.
//
// Rien d'ici ne dépend de SwiftUI : tout est testé sans fenêtre.

/// L'identité d'un endroit d'où une carte peut s'ouvrir : ce que le registre des sources mesure (phase C) et ce que
/// la carte retrouve, À SA POSITION DU MOMENT, en se refermant.
/// `package` depuis P2d : la page Agents (module privé des sessions) nomme ses sources et en déclare (`element`).
public enum SourceId: Hashable, Sendable {
    /// Une tuile de la grille du mur, nommée par son widget.
    case tuile(WidgetKind)
    /// La pastille CPU/RAM de l'en-tête (« Qui charge le serveur ? »).
    case pastilleServeur
    /// La pastille des services de l'en-tête du Dashboard (le compte, ou l'état du flux quand on ne peut plus le croire) :
    /// elle ouvre la carte Services, où la phrase complète du flux se lit.
    case pastilleServices
    /// La capsule des services de la page musique (« Tout va bien · 45/45 ») : la même carte, depuis une autre page. Une
    /// identité à elle, car les deux pages voisines sont montées ensemble et la carte revient là d'où elle est partie.
    case capsuleServices
    /// Un bouton rond de la rangée de raccourcis (sur les trois pages qui en ont une : la même identité).
    case raccourci(UUID)
    /// Le bouton « … » de la rangée.
    case plusRaccourcis
    /// Le bouton « Tous les projets » de l'en-tête de la page Agents.
    case tousProjets
    /// Un endroit propre à une unité, nommé par elle (`SourceId.groupeAgents`, dans ses fichiers) : le cœur ne le connaît pas.
    case element(String)
    /// Le bouton « Toutes › » du bandeau « T'attendent ».
    case toutesLesAttentes
    /// Le geste part d'une carte DÉJÀ ouverte (un raccourci de la carte « … » qui mène à une autre carte) : aucune
    /// source du mur, la nouvelle carte prend la place de l'ancienne.
    case uneCarte
}

/// L'endroit touché : son identité, et le point (repère canvas 960 × 540) où le doigt ou la souris est tombé.
/// Le point ne sert plus que de repli : une source dont le cadre n'est pas mesuré fait grandir la carte depuis lui.
/// `package` depuis P2d (la page Agents ouvre ses cartes depuis l'endroit touché).
public struct OrigineCarte: Equatable, Sendable {
    var id: SourceId
    var point: CGPoint

    /// Même signature que l'initialiseur membre à membre.
    public init(id: SourceId, point: CGPoint) { self.id = id; self.point = point }
}

/// Une carte à ouvrir : quel widget, et d'où.
/// `package` depuis P2d (le type et cet initialiseur : la page Agents ouvre sa carte).
public struct SourceCarte: Equatable, Sendable {
    var kind: WidgetKind
    var origine: OrigineCarte

    public init(kind: WidgetKind, origine: OrigineCarte) {
        self.kind = kind
        self.origine = origine
    }

    /// `package` depuis P2e (la pastille du serveur domestique ouvre sa carte d'un toucher).
    public init(kind: WidgetKind, id: SourceId, point: CGPoint) {
        self.init(kind: kind, origine: OrigineCarte(id: id, point: point))
    }
}
