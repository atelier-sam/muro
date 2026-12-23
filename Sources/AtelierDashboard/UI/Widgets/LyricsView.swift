import SwiftUI

// Paroles synchronisées, style Apple Music : SOBRE (texte blanc/encre), ligne
// courante grande (zoom) + bloom doux, autres estompées. Interligne SERRÉ et
// INTELLIGENT : chaque ligne prend sa hauteur NATURELLE (1 ou 2 lignes wrap), le
// centrage est calculé sur les hauteurs RÉELLES mesurées (pas de slot fixe qui
// éloignait tout). Zoom de la ligne active = scaleEffect (zéro reflow, donc aucun
// mot qui saute). Défilement centré, sans ScrollView (rend partout).
//
// DEUX modes. Celui du Dashboard (`entieres == false`) : la pile déborde du cadre et un fondu au dessus et au dessous
// l'estompe. Celui d'un GABARIT de plugin (`entieres == true`, V1.7 étape 4) : le cadre est celui que le gabarit a donné au
// bloc, souvent bas. Un fondu y coupait la ligne voisine en deux (retouche du 23/11 : « des moitiés de glyphes »). Ici une
// ligne se montre ENTIÈRE ou pas du tout, estompée par son opacité seulement ; le corps et l'interligne se resserrent pour que
// la ligne d'avant, l'active et celle d'après tiennent dans le cadre (`MesureParoles`).
struct LyricsView: View {
    let p: Palette
    let lyrics: Lyrics
    let position: () -> Double
    var entieres: Bool = false

    /// La pile d'un morceau qui s'en va (relais, `\.vueEnPartance`) garde sa dernière ligne : `position` lit déjà le
    /// morceau SUIVANT, et l'ancienne pile défilait jusqu'à sa première ligne pendant qu'elle s'effaçait.
    @Environment(\.vueEnPartance) private var enPartance
    @State private var memoire = MemoireLigneActive()
    @Environment(\.instantFige) private var instantFige
    @Environment(\.mouvementReduit) private var reduit
    @Environment(\.animationsVivantes) private var vivantes

    var body: some View {
        // L'horloge ne fait QUE situer la ligne active, et ne se réveille qu'aux débuts de ligne (`PlanParoles`) :
        // jamais un calendrier `.animation`, qui tient un lien d'affichage ouvert et fait repasser tout le mur à
        // chaque image de l'écran (≈ 143 passes/s mesurées le 23/11). La pile de lignes est une sous-vue
        // ÉGALITAIRE qui ne se réévalue que si la ligne active change.
        // Capture (instant figé) ou page cachée : calendrier vide, la ligne de l'instant et aucun réveil. Une seule
        // structure dans les deux cas : une branche `if` ferait perdre à la pile ses hauteurs mesurées à chaque
        // retour sur la page (les paroles sauteraient).
        let reveils = instantFige == nil && vivantes
            ? PlanParoles.reveils(lyrics, position: position(), maintenant: Date()) : []
        TimelineView(.explicit(reveils)) { _ in
            pile(active: ligneActive())
        }
    }

    /// DEUX formes de la même pile. En direct, le passage d'une ligne (ressort de défilement, puis échelle, opacité et
    /// ombre de la ligne) est joué par Core Animation (`ParolesCA`) : SwiftUI repassait tout le mur à chaque image de
    /// ces 0,55 s, et c'était, avec le temps écoulé qui défile, la cause des 13-15 % de processeur en musique. Les
    /// captures (instant figé) et « Réduire les animations » gardent la forme SwiftUI (`LyricsLignes`) : un instant
    /// figé n'a pas de mouvement à confier, et sous « Réduire » la ligne s'allume en fondu court sans glisser.
    /// Les paroles d'un GABARIT de plugin (`entieres`) restent aussi en SwiftUI : leur corps, leur interligne et les
    /// lignes montrées dépendent du cadre (`MesureParoles`), ce que la forme Core Animation ne sait pas faire.
    @ViewBuilder private func pile(active: Int) -> some View {
        if instantFige != nil || reduit || entieres {
            LyricsLignes(p: p, lyrics: lyrics, active: active, entieres: entieres).equatable()
        } else {
            // Une vue Core Animation ne dit rien à VoiceOver : la ligne chantée est lue comme le faisait son `Text`.
            ParolesCA(p: p, lyrics: lyrics, active: active, anime: vivantes)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: lyrics.lines.indices.contains(active) ? lyrics.lines[active].text : ""))
        }
    }

    private func ligneActive() -> Int {
        if enPartance, let figee = memoire.derniere { return figee }
        let ligne = lyrics.index(at: position())
        memoire.derniere = ligne
        return ligne
    }
}

/// La dernière ligne active vue par une pile. Une référence, pas un `@State` de valeur : l'écrire pendant le dessin ne
/// redemande aucun dessin.
@MainActor final class MemoireLigneActive {
    var derniere: Int?
}

/// Le corps et l'interligne des paroles d'un cadre donné. PUR : le dessin ne fait que l'appliquer, les tests le rejouent.
enum MesureParoles {
    /// Le corps du Dashboard (la pile de l'Ambient), à pleine hauteur.
    static let corpsMax: CGFloat = 24
    /// L'interligne et la respiration de l'active, au corps maximal. Un cadre de gabarit est plus serré que celui du Dashboard :
    /// ils se resserrent avec le corps (rapport `corps / corpsMax`), plus vite que lui pour garder des lignes lisibles.
    static let interligneMax: CGFloat = 6
    static let respirationMax: CGFloat = 4
    /// En dessous, une ligne devient illisible à un mètre : le cadre ne montre alors que celles qui tiennent entières.
    static let corpsMin: CGFloat = 14
    /// Ce que demandent trois lignes entières, en multiples du corps : 3 hauteurs de ligne (1,25 fois le corps, wrap exclu),
    /// 2 interlignes et la respiration de l'active au-dessus et au-dessous (`interligneMax` et `respirationMax` sur
    /// `corpsMax`). Soit 4,58 ; une marge de 5 % pour l'arrondi des polices (le zoom de l'active, 1,18, se fait sur place et
    /// déborde de moins que l'interligne).
    static let besoinEnCorps: CGFloat = (3 * 1.25 + 2 * interligneMax / corpsMax + 2 * respirationMax / corpsMax) * 1.05

    struct Mesure: Equatable {
        let corps: CGFloat
        let interligne: CGFloat
        /// La respiration de l'active, au-dessus et au-dessous.
        let respiration: CGFloat
    }

    static func mesure(hauteur: CGFloat) -> Mesure {
        let corps = min(corpsMax, max(corpsMin, hauteur / besoinEnCorps))
        let r = corps / corpsMax
        return Mesure(corps: corps, interligne: interligneMax * r, respiration: respirationMax * r)
    }

    /// Une ligne posée en `haut` (dans le repère du cadre), de hauteur `h`, est-elle ENTIÈRE dans un cadre de hauteur `cadre` ?
    static func entiere(haut: CGFloat, hauteur h: CGFloat, cadre: CGFloat) -> Bool {
        haut >= -0.5 && haut + h <= cadre + 0.5
    }
}

/// Où poser la pile pour centrer la ligne active. PUR : la vue l'applique, les tests le rejouent.
enum PlacementParoles {
    /// - Parameters:
    ///   - active: la ligne chantée, -1 avant la première.
    ///   - hauteurs: la hauteur du TEXTE de chaque ligne, sans la respiration de l'active.
    ///   - respiration: la marge ajoutée au-dessus et au-dessous de l'active.
    /// - Returns: le décalage vertical de la pile dans un cadre de hauteur `cadre`.
    static func decalage(active: Int, hauteurs: [CGFloat], cadre: CGFloat, interligne: CGFloat,
                         respiration: CGFloat) -> CGFloat {
        guard !hauteurs.isEmpty else { return cadre / 2 }
        // Avant la première ligne : la première, pas encore active, est DÉJÀ centrée. Quand elle le devient, seuls son zoom et
        // sa couleur changent, elle ne monte pas (avant le 24/11 elle partait d'une position fixe, 30 pt au-dessus du centre).
        guard active >= 0 else { return cadre / 2 - hauteurs[0] / 2 }
        let i = min(active, hauteurs.count - 1)
        let dessus = hauteurs[..<i].reduce(0) { $0 + $1 + interligne }
        return cadre / 2 - dessus - respiration - hauteurs[i] / 2
    }
}

/// La pile de paroles pour UNE ligne active. Égalitaire sur (palette, paroles, ligne active) : SwiftUI ne
/// la réévalue pas tant que rien de cela ne bouge, et son état (`heights`) survit aux images.
struct LyricsLignes: View, Equatable {
    let p: Palette
    let lyrics: Lyrics
    let active: Int
    var entieres: Bool = false

    // Les nombres de la pile vivent dans `PlanParolesCA`, lus aussi par la forme Core Animation.
    private let gap = PlanParolesCA.ecart
    private let activeScale = PlanParolesCA.echelleActive

    @State private var heights: [Int: CGFloat] = [:]   // hauteur réelle mesurée par ligne

    nonisolated static func == (a: LyricsLignes, b: LyricsLignes) -> Bool {
        a.active == b.active && a.p == b.p && a.lyrics == b.lyrics && a.entieres == b.entieres
    }

    var body: some View {
        let idx = active
        GeometryReader { geo in
            let m = entieres ? MesureParoles.mesure(hauteur: geo.size.height)
                             : MesureParoles.Mesure(corps: PlanParolesCA.taillePolice, interligne: gap,
                                                    respiration: PlanParolesCA.respiration)
            let decalage = offset(activeIndex: idx, viewportH: geo.size.height, mesure: m)
            let visibles = entieres ? lignesEntieres(decalage: decalage, hauteur: geo.size.height, mesure: m, active: idx) : nil
            VStack(alignment: .leading, spacing: m.interligne) {
                ForEach(lyrics.lines) { line in
                    lineView(line, active: line.id == idx, sung: line.id < idx, mesure: m,
                             visible: visibles?.contains(line.id) ?? true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .offset(y: decalage)
            .animationMouvement(.paroles, value: idx)
            .onPreferenceChange(LineHeights.self) { heights = $0 }
        }
        .clipped()
        // Le fondu du Dashboard. Un gabarit n'en a pas : ses lignes voisines sont entières et estompées par leur opacité.
        .mask(alignment: .top) {
            if entieres {
                Color.black
            } else {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                    .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                    startPoint: .top, endPoint: .bottom)
            }
        }
    }

    // Décale la pile pour CENTRER la ligne active, d'après les hauteurs réelles (le calcul est `PlacementParoles`, lu
    // aussi par la forme Core Animation via `PlanParolesCA`).
    //
    // `heights` est la hauteur du TEXTE seul, mesurée avant la respiration de l'active : elle ne change pas quand une ligne
    // devient active ou cesse de l'être. Avant (24/11), la mesure comprenait la respiration ; à chaque changement de ligne la
    // pile se centrait d'abord sur les hauteurs de l'image précédente, puis se recalait sans animation une image plus tard.
    // La respiration est ajoutée ici par le calcul, au même instant que le reste.
    private func offset(activeIndex idx: Int, viewportH: CGFloat, mesure m: MesureParoles.Mesure) -> CGFloat {
        PlacementParoles.decalage(active: idx, hauteurs: lyrics.lines.map { heights[$0.id] ?? 36 },
                                  cadre: viewportH, interligne: m.interligne, respiration: m.respiration)
    }

    /// Les lignes ENTIÈRES dans le cadre, une fois la pile décalée : celles-là se montrent, les autres non.
    private func lignesEntieres(decalage: CGFloat, hauteur: CGFloat, mesure m: MesureParoles.Mesure, active: Int) -> Set<Int> {
        var y = decalage
        var dedans: Set<Int> = []
        for line in lyrics.lines {
            let h = (heights[line.id] ?? 36) + (line.id == active ? 2 * m.respiration : 0)
            if MesureParoles.entiere(haut: y, hauteur: h, cadre: hauteur) { dedans.insert(line.id) }
            y += h + m.interligne
            if y > hauteur { break }   // les suivantes sont plus bas : aucune n'est dans le cadre
        }
        return dedans
    }

    @ViewBuilder private func lineView(_ line: LyricLine, active: Bool, sung: Bool, mesure m: MesureParoles.Mesure,
                                       visible: Bool) -> some View {
        // Le glyphe vient de `TexteParole`, la même source que la forme Core Animation (même police, même encre) ; le corps
        // seul varie, dans un gabarit (`m.corps`).
        TexteParole(texte: line.text, couleur: active ? p.text : p.text.opacity(sung ? 0.32 : 0.45), corps: m.corps)
            // L'apparition d'une ligne qui entre dans le cadre se fond (jamais un saut). Posé EN PREMIER : une animation ne couvre
            // que ce qui la précède, donc le zoom et la couleur de l'active gardent le ressort des paroles. Sur le Dashboard
            // `visible` vaut toujours vrai : rien ne change.
            .opacity(visible ? 1 : 0)
            .animationMouvement(.fonduCourt, value: visible)
            // Mesure du TEXTE, avant la respiration : la même que la ligne soit active ou non (cf `offset`).
            .background(GeometryReader { g in
                Color.clear.preference(key: LineHeights.self, value: [line.id: g.size.height])
            })
            .padding(.vertical, active ? m.respiration : 0)            // respiration autour de l'active (zoom)
            .shadow(color: active ? p.text.opacity(Double(PlanParolesCA.ombreOpacite)) : .clear,
                    radius: active ? PlanParolesCA.ombreRayon : 0)
            .scaleEffect(active ? activeScale : 1, anchor: .leading)   // zoom visuel = zéro reflow
    }
}

// Hauteur réelle de chaque ligne (clé = LyricLine.id) → centrage intelligent.
private struct LineHeights: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { _, b in b }
    }
}
