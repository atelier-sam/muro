import SwiftUI
import AppKit
import MonitorEngine

// Le VOL de la musique entre la tuile et l'Ambient, côté vue (V1.7 étape 4, retouche du 23/11). La décision est pure et testée
// (`PlanVolMusique`) ; ici : où sont les deux surfaces à l'écran (mesurées, jamais devinées), la couche posée AU-DESSUS de la
// bande du carrousel qui peint le film, et le silence des copies de page pendant qu'il joue.
//
// Le film et la bande partagent la MÊME transaction (la porte `murPages` enveloppe les deux) : un seul ressort, celui de la page.
// L'avancement du film est une donnée ANIMABLE (`Animatable`) : SwiftUI l'interpole d'une cible à l'autre à chaque image et
// redessine, sans qu'aucune vue ne porte d'horloge.

/// Le repère d'une page du mur : les cadres mesurés y sont relatifs à SA page, donc inchangés quand la bande glisse.
enum CoordonneesMur {
    static let page = "pageMur"
}

/// Où une surface de musique est posée, dans le repère de sa page, et sur quelle page du mur.
struct ZoneMusique: Equatable {
    let page: DashPage?
    let cadre: CGRect
}

/// Les zones mesurées par les surfaces de musique d'un gabarit de plugin, remontées jusqu'au carrousel.
struct ZonesMusiqueCle: PreferenceKey {
    static let defaultValue: [SurfaceMusique: ZoneMusique] = [:]
    static func reduce(value: inout [SurfaceMusique: ZoneMusique], nextValue: () -> [SurfaceMusique: ZoneMusique]) {
        value.merge(nextValue()) { _, nouveau in nouveau }
    }
}

private struct PageDuMurCle: EnvironmentKey { static let defaultValue: DashPage? = nil }
private struct VolMusiqueCle: EnvironmentKey { static let defaultValue = EtatVolMusique() }
private struct VolMusiqueFigeCle: EnvironmentKey { static let defaultValue: PlanVolMusique.Fige? = nil }

extension EnvironmentValues {
    /// La page du carrousel dans laquelle cette vue est posée (nil hors du mur : une capture, un test, Réglages).
    var pageDuMur: DashPage? {
        get { self[PageDuMurCle.self] }
        set { self[PageDuMurCle.self] = newValue }
    }
    /// L'état du film, posé par le carrousel pour les copies de ses pages.
    var volMusique: EtatVolMusique {
        get { self[VolMusiqueCle.self] }
        set { self[VolMusiqueCle.self] = newValue }
    }
    /// Un vol FIGÉ à un instant (captures, tests) : le carrousel le joue à la place du vrai passage de page. Nil dans l'app.
    var volMusiqueFige: PlanVolMusique.Fige? {
        get { self[VolMusiqueFigeCle.self] }
        set { self[VolMusiqueFigeCle.self] = newValue }
    }
}

extension View {
    /// Mesure cette surface de musique dans le repère de sa page et la remonte au carrousel.
    func zoneMusique(_ surface: SurfaceMusique) -> some View { modifier(RapportZoneMusique(surface: surface)) }

    /// Cette copie de surface se tait pendant que le film joue à sa place.
    func silenceDuVol() -> some View { modifier(LecteurSilenceDuVol()) }
}

private struct RapportZoneMusique: ViewModifier {
    let surface: SurfaceMusique
    @Environment(\.pageDuMur) private var page

    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            Color.clear.preference(key: ZonesMusiqueCle.self,
                                   value: [surface: ZoneMusique(page: page, cadre: g.frame(in: .named(CoordonneesMur.page)))])
        })
    }
}

/// Lit l'état du film dans l'environnement et le donne à `SilenceDuVol`, qui est ANIMABLE : l'avancement interpolé arrive
/// jusqu'à lui à chaque image (une valeur d'environnement, elle, ne change qu'une fois, au début du mouvement).
private struct LecteurSilenceDuVol: ViewModifier {
    @Environment(\.volMusique) private var vol
    func body(content: Content) -> some View {
        content.modifier(SilenceDuVol(avancement: vol.cible, enVol: vol.enVol))
    }
}

// `@preconcurrency Animatable` : SwiftUI lit `animatableData` sur le fil principal (il redessine là) ; sans cela le modificateur,
// isolé au fil principal par `ViewModifier`, ne peut pas se déclarer animable en Swift 6.
private struct SilenceDuVol: ViewModifier, @preconcurrency Animatable {
    var avancement: Double
    let enVol: Bool
    var animatableData: Double {
        get { avancement }
        set { avancement = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(PlanVolMusique.copieCachee(avancement: avancement, enVol: enVol) ? 0 : 1)
    }
}

// MARK: - La couche

/// Le film des blocs partagés : une couche posée au-dessus de la bande, dans le repère de la page, qui peint
/// `MusiqueGabaritGlisseVue` à l'avancement interpolé. Elle ne peint RIEN au repos (la copie de la page est alors seule) ni
/// pendant un passage sans film.
///
/// Un `ViewModifier` et non une `View` : l'avancement interpolé arrive à `animatableData` à chaque image, ce qui redessine le
/// corps du modificateur (cf `SilenceDuVol`).
struct VolMusiqueCouche: ViewModifier, @preconcurrency Animatable {
    var avancement: Double
    let enVol: Bool
    /// La taille d'une page du mur (la couche la recouvre).
    let taille: CGSize
    let tuile: ZoneMusique
    let ambient: ZoneMusique
    let placementsTuile: [PlacementBloc]
    let placementsAmbient: [PlacementBloc]
    /// La palette de la tuile, celle de l'Ambient (lisible sur le glow), et si le glow est là.
    let p: Palette
    let pAmbient: Palette
    let glow: Bool
    let now: NowPlaying
    let lyrics: Lyrics?
    let position: () -> Double
    let levels: () -> AudioLevels
    let dynamism: Double

    var animatableData: Double {
        get { avancement }
        set { avancement = newValue }
    }

    func body(content: Content) -> some View {
        ZStack(alignment: .topLeading) {
            content
            if PlanVolMusique.copieCachee(avancement: avancement, enVol: enVol) {
                let a = min(1, max(0, avancement))
                MusiqueGabaritGlisseVue(
                    p: Palette.entre(p, pAmbient, a), now: now,
                    depuis: .init(surface: .tuile, placements: placementsTuile, zone: tuile.cadre),
                    vers: .init(surface: .ambient, placements: placementsAmbient, zone: ambient.cadre),
                    avancement: avancement, lyrics: lyrics, position: position, levels: levels, dynamism: dynamism)
                    .frame(width: taille.width, height: taille.height, alignment: .topLeading)
                    // L'ombre d'encre que l'Ambient pose sous son texte sur le glow (`glowLegible`), montée avec le film.
                    .shadow(color: glow ? pAmbient.text.opacity(0.22 * a) : .clear, radius: 3)
            }
        }
        .allowsHitTesting(false)
    }
}

extension Palette {
    /// Le milieu de deux palettes à `t` (0 = `a`, 1 = `b`), couleur par couleur, transparence comprise : la palette du film passe
    /// de celle de la tuile à celle de l'Ambient avec lui, sans saut de couleur à l'arrivée.
    static func entre(_ a: Palette, _ b: Palette, _ t: Double) -> Palette {
        func m(_ x: Color, _ y: Color) -> Color { x.entre(y, t) }
        return Palette(bg: m(a.bg, b.bg), surface: m(a.surface, b.surface), surfaceDeep: m(a.surfaceDeep, b.surfaceDeep),
                       text: m(a.text, b.text), textMuted: m(a.textMuted, b.textMuted), textDim: m(a.textDim, b.textDim),
                       accent: m(a.accent, b.accent), moss: m(a.moss, b.moss), gold: m(a.gold, b.gold),
                       danger: m(a.danger, b.danger), trait: m(a.trait, b.trait), ombre: m(a.ombre, b.ombre),
                       estClair: t < 0.5 ? a.estClair : b.estClair)
    }
}

extension Color {
    /// Le milieu de deux couleurs à `t`, dans sRGB, TRANSPARENCE COMPRISE (`mixed(with:)` la perd : l'encre à 78 % deviendrait
    /// pleine). Une couleur non convertible garde le côté dont `t` est le plus proche.
    func entre(_ autre: Color, _ t: Double) -> Color {
        guard let a = NSColor(self).usingColorSpace(.sRGB), let b = NSColor(autre).usingColorSpace(.sRGB) else {
            return t < 0.5 ? self : autre
        }
        let u = CGFloat(min(1, max(0, t)))
        func m(_ x: CGFloat, _ y: CGFloat) -> Double { Double(x + (y - x) * u) }
        return Color(.sRGB, red: m(a.redComponent, b.redComponent), green: m(a.greenComponent, b.greenComponent),
                     blue: m(a.blueComponent, b.blueComponent), opacity: m(a.alphaComponent, b.alphaComponent))
    }
}
