import SwiftUI
import MonitorEngine

// Courbe d'amplitude DIFFUSE pour le bas du Dashboard quand la musique joue.
// Très floutée + translucide = « derrière une grosse vitre acrylique ». Deux
// ondes superposées (fréquences/vitesses différentes) qui réagissent chacune à sa
// façon (la grande aux basses, la petite au niveau lissé) ; placée à moitié sous la
// bordure inférieure. Pur décor (pas d'interaction).
//
// Jouée par Core Animation (`OndeCA`, cf `DecorMusical.swift`) : l'app ne redessine plus l'onde. La forme SwiftUI
// ci-dessous reste pour les captures (instant figé) et pour « Réduire les animations » (onde figée). Les deux lisent
// `PlanOnde` : à l'instant figé, la forme SwiftUI dessine la MÊME onde que Core Animation (deux ampleurs, relief),
// sinon les captures mentiraient (`DecorMusicalTests`, profil comparé au pixel).
//
// En PAUSE (tâche #73) l'onde reste, assoupie : son socle seul, aux couleurs décolorées, couché en ligne basse qui
// respire lentement (ou figée, ou effacée, selon la chorégraphie). Elle ne part qu'à l'arrêt.
struct AmbientWave: View {
    let color: Color
    var levels: () -> AudioLevels = { .zero }
    var dynamism: Double = 0.6
    /// La scène de la musique (phase retenue, dernier passage). Par défaut : en lecture, sans passage (l'onde d'avant).
    var scene = SceneMusicale(phase: .lecture, passage: nil)
    @Environment(\.instantFige) private var instantFige
    @Environment(\.mouvementReduit) private var reduit
    @Environment(\.animationsVivantes) private var vivantes
    @Environment(\.choregraphieMusique) private var choregraphie

    private var passage: PassageDecor { PassageDecor.depuis(scene, choregraphie, reduit: reduit) }

    var body: some View {
        if instantFige != nil || reduit {
            let pose = passage.pose
            HorlogeVivante(intervalle: Cadence.fond) { date in
                // Un instant n'a pas d'histoire : la petite vague est à sa cible (ses lissages arrivés). Hors lecture, rien
                // ne réagit : le silence.
                Self.forme(couleur: color, t: date.timeIntervalSinceReferenceDate,
                           reaction: pose == .vivant ? PlanOnde.repos(levels(), dynamisme: dynamism) : .silence,
                           sommeil: pose == .assoupi ? 1 : 0)
            }
            .allowsHitTesting(false)
            .opacity(pose == .efface ? 0 : 1)
        } else {
            OndeCA(couleur: NSColor(color), niveaux: levels, dynamisme: dynamism, anime: vivantes, passage: passage)
                .allowsHitTesting(false)
                // L'effacement (pause « effacer ») est un fondu de la vue entière ; Core Animation, dessous, est figé.
                .opacity(passage.pose == .efface ? 0 : 1)
                .animationMouvement(.assoupir, value: passage.pose == .efface)
        }
    }

    /// La forme figée, la MÊME que Core Animation. `sommeil` (0 vivante, 1 assoupie, entre les deux pour les planches de
    /// film) : l'onde vive cède à son socle aux couleurs décolorées (`PlanDecorMusical.teinteAssoupie`), à l'opacité assoupie,
    /// couché de `PlanOnde.abaissementAssoupi`. `lumiere` (0…1, planches seulement) : où passe la lumière du balayage,
    /// le socle en blanc vu par une bande en dégradé, comme la couche `lumiere` de `VueOndeCA`.
    static func forme(couleur: Color, t: TimeInterval, reaction: PlanOnde.Reaction, sommeil: Double = 0,
                      abaissement: CGFloat? = nil, lumiere: Double? = nil) -> some View {
        let s = min(1, max(0, sommeil))
        let assoupie = Color(nsColor: PlanDecorMusical.teinteAssoupie(NSColor(couleur)))
        return Canvas { ctx, size in
            let w = Double(size.width), h = Double(size.height)
            for (k, vague) in PlanOnde.vagues.enumerated() {
                if s < 1 {
                    ctx.fill(PlanOnde.chemin(largeur: w, hauteurZone: h, t: t, vague: vague, ampleur: reaction.ampleur(k)),
                             with: .color(couleur.opacity(vague.opacite * (1 - s))))
                }
                if s > 0 {
                    ctx.fill(PlanOnde.chemin(largeur: w, hauteurZone: h, t: t, vague: vague, ampleur: PlanOnde.ampleurMin),
                             with: .color(assoupie.opacity(vague.opacite * Double(PlanOnde.opaciteAssoupie) * s)))
                }
            }
            if let x = lumiere {
                let l = w * Double(PlanOnde.largeurLumiere), centre = -l / 2 + x * (w + l)
                var trait = ctx
                trait.clip(to: Path(CGRect(x: centre - l / 2, y: 0, width: l, height: h)))
                for vague in PlanOnde.vagues {
                    trait.fill(PlanOnde.chemin(largeur: w, hauteurZone: h, t: t, vague: vague, ampleur: PlanOnde.ampleurMin),
                               with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(Double(PlanOnde.opaciteLumiere)),
                                                                       .white.opacity(0)]),
                                                     startPoint: CGPoint(x: centre - l / 2, y: 0),
                                                     endPoint: CGPoint(x: centre + l / 2, y: 0)))
                }
            }
        }
        .blur(radius: PlanOnde.flou)        // diffusion « vitre acrylique » (mais bien présente)
        .opacity(PlanOnde.opacite)
        .offset(y: abaissement ?? PlanOnde.abaissementAssoupi * s)
    }
}
