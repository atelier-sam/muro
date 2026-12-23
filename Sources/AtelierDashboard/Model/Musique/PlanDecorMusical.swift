import SwiftUI
import MonitorEngine

// CE QUE LE DÉCOR DE LA MUSIQUE MONTRE, décidé hors des vues (pur, testé : `PlanDecorMusicalTests`). Les vues (l'onde du
// Dashboard et des gabarits, le halo de l'Ambient, la tuile héros, la pochette de l'Ambient, le bouton de lecture) lisent
// toutes la même scène (`SceneMusicale`) et la même chorégraphie résolue (`ChoregraphieMusique`) : une même chose, un même
// visage sur toutes les surfaces.
//
// Deux sortes d'effets :
//   - la POSE, durable : ce que le décor tient tant que la phase ne change pas (vivant, assoupi, figé, effacé) ;
//   - l'effet PONCTUEL, joué une fois par passage (l'anneau de l'éveil, la relève, le balayage d'une lumière).

/// Ce que le décor tient. `nil` côté plan = plus de décor (l'arrêt).
enum PoseDecor: Equatable, Sendable {
    /// La musique joue : les boucles tournent, la réaction suit le son.
    case vivant
    /// En pause : décoloré, assombri, ralenti ; l'onde couchée en ligne basse qui respire. Aucune capture audio.
    case assoupi
    /// En pause : tout s'arrête net à l'état courant.
    case fige
    /// En pause : l'onde et le halo se sont effacés en fondu (rien ne tourne dessous).
    case efface

    /// La pochette recule et s'assombrit seulement quand le décor s'assoupit.
    var pochetteEnRetrait: Bool { self == .assoupi }
    /// Les boucles Core Animation tournent (vite ou lentement).
    var boucles: Bool { self == .vivant || self == .assoupi }
    /// La réaction à la musique (la minuterie qui lit les niveaux) tourne.
    var reagit: Bool { self == .vivant }
}

/// Un effet joué une fois, à un passage.
enum EffetPonctuel: Equatable, Sendable {
    /// L'anneau de la couleur de la pochette part du bouton de lecture (puis la relève).
    case anneau
    /// L'onde se relève d'une ligne plate, la pochette revient avec un léger rebond.
    case releve
    /// Une lumière passe de gauche à droite sur l'onde.
    case balayage
}

enum PlanDecorMusical {

    /// La pose du décor pour une phase, nil à l'arrêt (le décor part, par l'effet de l'arrêt).
    static func pose(_ phase: PhaseMusique, _ c: ChoregraphieMusique) -> PoseDecor? {
        switch phase {
        case .lecture: .vivant
        case .arret: nil
        case .pause:
            switch c.pause {
            case .figer: .fige
            case .effacer: .efface
            default: .assoupi
            }
        }
    }

    /// Le décor (halo, onde) est-il monté ? Monté en lecture et en pause (assoupi, figé ou effacé : l'effacement est un
    /// fondu de la vue montée, pour que seul l'arrêt la démonte, avec l'effet de l'arrêt).
    static func decorMonte(_ phase: PhaseMusique) -> Bool { phase != .arret }

    /// Le fond de la pochette de l'Ambient (le halo et la palette lisible) : en lecture, et en pause sauf s'il s'efface.
    static func fondPochette(_ phase: PhaseMusique, _ c: ChoregraphieMusique, couleurs: Bool) -> Bool {
        guard couleurs else { return false }
        return pose(phase, c).map { $0 != .efface } ?? false
    }

    /// Les effets ponctuels d'un passage. Sous « Réduire les animations », aucun : les états finaux sont posés directement
    /// (ni anneau, ni rebond, ni balayage).
    static func effets(_ passage: Passage?, _ c: ChoregraphieMusique, reduit: Bool) -> Set<EffetPonctuel> {
        guard let passage, !reduit else { return [] }
        switch (passage.moment, c[passage.moment]) {
        case (.lecture, .eveil): return [.anneau, .releve]
        case (.lecture, .releve): return [.releve]
        case (.apparition, .balayage), (.changement, .balayage): return [.balayage]
        default: return []
        }
    }

    /// Comment l'onde ENTRE (apparition) et SORT (arrêt), en style d'apparition SwiftUI. Le balayage entre en fondu (la
    /// lumière passe ensuite, jouée par Core Animation).
    static func entreeOnde(_ c: ChoregraphieMusique) -> Mouvement.Apparition {
        switch c.apparition {
        case .montee: .remontee(PlanOnde.montee)
        case .aucun: .aucune
        default: .fondu
        }
    }

    static func sortieOnde(_ c: ChoregraphieMusique) -> Mouvement.Apparition {
        switch c.arret {
        case .descente: .remontee(PlanOnde.descente)
        case .aucun: .aucune
        default: .fondu
        }
    }

    /// Le jeton qui anime la pochette et le fond de la tuile vers leur nouvel état (nil : posé d'un coup). En retrait :
    /// l'assoupissement lent. Au retour : l'éveil (rebond) quand la lecture se relève, posé d'un coup quand la
    /// chorégraphie ne veut rien à la lecture, un fondu sinon (l'arrêt, un morceau qui arrive).
    static func jetonPochette(retrait: Bool, scene: SceneMusicale, _ c: ChoregraphieMusique) -> Mouvement.Jeton? {
        if retrait { return .assoupir }
        if scene.passage?.moment == .lecture {
            switch c.lecture {
            case .aucun: return nil
            case .eveil, .releve: return .eveil
            default: return .fondu
            }
        }
        return .fondu
    }

    // MARK: La teinte assoupie

    /// La saturation et la luminosité d'un décor assoupi (la maquette validée : `saturate(.35) brightness(.82)`).
    static let saturationAssoupie: Double = 0.35
    static let luminositeAssoupie: Double = 0.82
    /// La pochette en retrait : son échelle et sa luminosité (la maquette : `scale(.94)`, `brightness(.8)`).
    static let echellePochetteAssoupie: CGFloat = 0.94
    static let luminositePochetteAssoupie: Double = 0.8
    /// L'anneau de l'éveil : jusqu'où il grandit (× le diamètre du bouton) et son trait.
    static let echelleAnneau: CGFloat = 2.4
    static let epaisseurAnneau: CGFloat = 3

    /// Une couleur sRGB (0…1) décolorée vers sa luminance (Rec. 709) à `saturationAssoupie`, puis assombrie à
    /// `luminositeAssoupie` : la même opération que les filtres CSS de la maquette, sur une couleur au lieu d'une image.
    /// Photographiée une fois (le décor Core Animation ne filtre jamais à l'affichage).
    static func teinteAssoupie(r: Double, g: Double, b: Double) -> (r: Double, g: Double, b: Double) {
        let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
        func f(_ c: Double) -> Double { min(1, max(0, (l + saturationAssoupie * (c - l)) * luminositeAssoupie)) }
        return (f(r), f(g), f(b))
    }

    static func teinteAssoupie(_ c: NSColor) -> NSColor {
        let s = c.usingColorSpace(.sRGB) ?? c
        let t = teinteAssoupie(r: Double(s.redComponent), g: Double(s.greenComponent), b: Double(s.blueComponent))
        return NSColor(srgbRed: t.r, green: t.g, blue: t.b, alpha: s.alphaComponent)
    }
}

// MARK: - Les effets SwiftUI de la pochette et du fond de la tuile

/// La pochette d'une surface de musique (tuile héros, Ambient, gabarits, bandeau compact) : en retrait quand le décor
/// s'assoupit (×0,94, assombrie à 0,8), de retour à l'éveil avec un léger rebond. Lit la scène de la racine, sinon la
/// déduit de `now` (captures, tests).
///
/// SANS filtre (`colorMultiply`, `saturation`) : un voile noir à 20 % multiplie exactement la couleur par 0,8, ne coûte
/// qu'un aplat à composer, et se voit aussi dans les captures hors écran (qui ne rendent aucun filtre SwiftUI).
struct EffetPochette: ViewModifier {
    let now: NowPlaying
    /// L'arrondi de la pochette (celui de `CoverArt`), pour que le voile la couvre exactement.
    let arrondi: CGFloat
    @Environment(\.sceneMusicale) private var sceneMusicale
    @Environment(\.choregraphieMusique) private var choregraphie

    func body(content: Content) -> some View {
        let scene = sceneMusicale ?? .depuis(now)
        let retrait = PlanDecorMusical.pose(scene.phase, choregraphie)?.pochetteEnRetrait ?? false
        content
            .overlay {
                RoundedRectangle(cornerRadius: arrondi)
                    .fill(Color.black.opacity(retrait ? 1 - PlanDecorMusical.luminositePochetteAssoupie : 0))
                    .allowsHitTesting(false)
            }
            .scaleEffect(retrait ? PlanDecorMusical.echellePochetteAssoupie : 1)
            .animationMouvement(siJeton: PlanDecorMusical.jetonPochette(retrait: retrait, scene: scene, choregraphie),
                                value: retrait)
    }
}

/// Ce qui ne se montre que quand le décor s'assoupit (le fond décoloré de la tuile héros, préparé une fois par
/// `FondPochette.preparer`), en fondu croisé au-dessus du fond vif.
struct VisibleAssoupi: ViewModifier {
    let now: NowPlaying
    @Environment(\.sceneMusicale) private var sceneMusicale
    @Environment(\.choregraphieMusique) private var choregraphie

    func body(content: Content) -> some View {
        let scene = sceneMusicale ?? .depuis(now)
        let assoupi = PlanDecorMusical.pose(scene.phase, choregraphie) == .assoupi
        content
            .opacity(assoupi ? 1 : 0)
            .animationMouvement(siJeton: PlanDecorMusical.jetonPochette(retrait: assoupi, scene: scene, choregraphie),
                                value: assoupi)
    }
}

extension View {
    func effetPochette(_ now: NowPlaying, arrondi: CGFloat) -> some View { modifier(EffetPochette(now: now, arrondi: arrondi)) }
    func visibleAssoupi(_ now: NowPlaying) -> some View { modifier(VisibleAssoupi(now: now)) }
}

// MARK: - Environnement

private struct SceneMusicaleCle: EnvironmentKey {
    /// nil : la vue déduit la scène de l'état qu'elle affiche (`SceneMusicale.depuis`), sans passage (captures, tests).
    static let defaultValue: SceneMusicale? = nil
}

private struct ChoregraphieMusiqueCle: EnvironmentKey {
    static let defaultValue = ChoregraphieMusique.defaut
}

extension EnvironmentValues {
    /// La scène de la musique (phase retenue par l'anti-rebond, dernier passage), posée par la racine.
    var sceneMusicale: SceneMusicale? {
        get { self[SceneMusicaleCle.self] }
        set { self[SceneMusicaleCle.self] = newValue }
    }

    /// La chorégraphie RÉSOLUE (plugin source > gabarit > thème > défaut), posée par la racine.
    var choregraphieMusique: ChoregraphieMusique {
        get { self[ChoregraphieMusiqueCle.self] }
        set { self[ChoregraphieMusiqueCle.self] = newValue }
    }
}
