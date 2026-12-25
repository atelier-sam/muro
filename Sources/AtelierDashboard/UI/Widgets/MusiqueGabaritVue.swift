import SwiftUI
import MonitorEngine

// Les surfaces de musique d'un GABARIT de plugin (V1.7 étape 4). Le gabarit est une composition déclarative des blocs que
// le Dashboard sait dessiner : cette vue ne fait que POSER chaque bloc dans le cadre que `PlanGabaritMusique` a calculé.
// Aucun dessin ne vient du gabarit, jamais : un bloc est TOUJOURS le dessin du Dashboard (même pochette, mêmes polices,
// même barre que celles de `MusicBlock`).
//
// Deux vues : `MusiqueGabaritVue` (une surface, au repos) et `MusiqueGabaritGlisseVue` (le passage d'une surface à l'autre à
// un avancement donné, pour les planches de film et le glissement par identité de bloc).

/// Les couleurs de la pochette en cours, telles que le fond de la scène les utilise. Le néon et l'onde d'un gabarit les
/// prennent : sur l'Ambient la palette lisible (`legibleOver`) a son accent à l'ENCRE, donc un néon ou une onde à la teinte
/// d'accent y étaient gris (retouche du 23/11 : « un fond brun terne, une onde en bande grise »).
struct TeintePochette: Equatable {
    var couleurs: [Color] = []

    static let aucune = TeintePochette()

    /// Le néon se tire sur trois taches au plus, comme le fond de la scène (`GlowBackground`), dans l'ordre des couleurs. Vives ET
    /// claires : le fond de la scène pose les siennes à 34 % de luminosité, un néon à la même luminosité ne se distinguait pas
    /// de lui (relu le 23/11 : un brun terne). Le texte reste lisible, la palette lisible de l'Ambient décide de l'encre sur
    /// le fond effectif et le texte porte son ombre.
    var taches: [Color] { couleurs.prefix(3).map { $0.vivid.withBrightness(0.92) } }
    /// L'onde prend la couleur dominante, comme celle du Dashboard (`DashboardScene.musicGlow`), relevée pour rester vive.
    var onde: Color? { couleurs.first?.vivid }
}

private struct TeintePochetteCle: EnvironmentKey {
    static let defaultValue = TeintePochette.aucune
}

extension EnvironmentValues {
    /// Posée par la scène qui connaît les couleurs de la pochette (Dashboard, Ambient, couche de glissement) : les vues de
    /// musique, tuile comprise, la lisent sans qu'on la passe à travers tout le mur.
    var teintePochette: TeintePochette {
        get { self[TeintePochetteCle.self] }
        set { self[TeintePochetteCle.self] = newValue }
    }
}

/// Le CONTENU d'un bloc, dans le cadre qu'on lui donne (il le remplit).
struct BlocMusiqueVue: View {
    let p: Palette
    let now: NowPlaying
    let bloc: BlocMusique
    let style: PlanGabaritMusique.StyleBloc
    var lyrics: Lyrics? = nil
    var position: () -> Double = { 0 }
    var levels: () -> AudioLevels = { .zero }
    var dynamism: Double = 0.6
    var onControl: (SpotifyAction) -> Void = { _ in }
    @Environment(\.teintePochette) private var teinte
    @Environment(\.sceneMusicale) private var sceneMusicale
    /// La scène de la musique (tâche #73) : celle de la racine, sinon déduite de l'état affiché.
    private var scene: SceneMusicale { sceneMusicale ?? .depuis(now) }

    var body: some View {
        switch bloc {
        case .pochette: pochette
        case .titre: titre
        case .artiste: artiste
        case .paroles: paroles
        case .onde: onde
        case .controles: controles
        case .progression: progression
        case .neon: neon
        }
    }

    /// Carrée, au centre de son cadre : un cadre qui n'est pas carré ne déforme pas la pochette.
    private var pochette: some View {
        GeometryReader { g in
            let cote = max(1, min(g.size.width, g.size.height))
            CoverArt(url: now.artURL, corner: style.rayon).frame(width: cote, height: cote)
                .shadow(color: .black.opacity(style.ombreOpacite), radius: style.ombreRayon, y: style.ombreDecalage)
                .effetPochette(now, arrondi: style.rayon)
                .frame(width: g.size.width, height: g.size.height)
        }
    }

    private var titre: some View {
        Text(now.titreAffiche).font(Typo.serif(style.corpsTitre)).foregroundStyle(p.text)
            .lineLimit(style.lignesTitre).minimumScaleFactor(0.7)
            .contentTransition(.opacity).animationMouvement(.fondu, value: now.title)
            // Le titre s'aligne sur le BAS de son cadre, l'artiste sur le haut du sien : posés l'un sous l'autre ils forment une
            // paire serrée, que le titre tienne sur une ligne ou deux (sinon un titre court laissait un trou avant l'artiste).
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    /// La phrase d'une source muette tient en entier (elle propose l'autre source), comme sur le Dashboard.
    private var artiste: some View {
        Text(now.artist).font(Typo.sans(style.corpsArtiste)).foregroundStyle(p.textMuted)
            .lineLimit(now.sourceEnPanne ? 4 : 1)
            .fixedSize(horizontal: false, vertical: now.sourceEnPanne)
            .contentTransition(.opacity).animationMouvement(.fondu, value: now.artist)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Sans paroles pour ce morceau, le cadre reste vide : un gabarit ne fabrique pas de texte.
    @ViewBuilder private var paroles: some View {
        if let lyrics {
            // Lignes ENTIÈRES : un cadre de gabarit est bas, et le fondu du Dashboard y coupait la ligne voisine en deux.
            LyricsView(p: p, lyrics: lyrics, position: position, entieres: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        } else {
            Color.clear
        }
    }

    @ViewBuilder private var onde: some View {
        // Montée tant qu'un morceau est là, assoupie en pause, comme l'onde du Dashboard (tâche #73).
        if PlanDecorMusical.decorMonte(scene.phase) {
            // La vague est floue (36 pt) et son cadre la COUPE : sans fondu sur les quatre bords, la capture montrait un bandeau à
            // bord net au milieu de l'écran (relu le 23/11). Le dégradé la fond dans la scène, sans toucher à `AmbientWave`.
            // À la couleur de la pochette (celle de l'onde du Dashboard) : `p.accent` est l'encre sur l'Ambient, l'onde y était grise.
            AmbientWave(color: teinte.onde ?? p.accent, levels: levels, dynamism: dynamism, scene: scene).clipped()
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                             .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
                // Le bas porte l'ancrage de la vague : un fondu court (elle est déjà floue), le haut plus long.
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.4),
                                             .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
        } else {
            Color.clear
        }
    }

    private var controles: some View {
        HStack(spacing: 16) {
            // Les commandes natives communes (`CommandesLecture.swift`) : un bloc est toujours le dessin du Dashboard.
            GlypheTransport(sens: .precedent, encre: EncreTransport.theme(p), corps: 16) { onControl(.previous) }
                .seulementSi(now.peut(.precedent))
            BoutonLectureVerre(accent: p.accent, encre: EncreTransport.theme(p), support: .uni,
                               enLecture: now.isPlaying, diametre: 44, corps: 16) {
                onControl(now.isPlaying ? .pause : .play)
            }.seulementSi(now.peutBasculer)
            GlypheTransport(sens: .suivant, encre: EncreTransport.theme(p), corps: 16) { onControl(.next) }
                .seulementSi(now.peut(.suivant))
            // Le curseur de volume n'existe que si le gabarit le demande ET que la source règle le volume.
            if style.volume && now.gestesComplets {
                Spacer(minLength: 8)
                Image(systemName: now.volume == 0 ? "speaker.slash.fill" : now.volume < 50 ? "speaker.wave.1.fill" : "speaker.wave.3.fill")
                    .font(.system(size: 16)).foregroundStyle(p.textMuted).frame(width: 22)
                BarreScrub(p: p, valeur: Double(now.volume) / 100, hauteur: 6, actif: true) { onControl(.setVolume(Int(($0 * 100).rounded()))) }
                    .frame(minWidth: 60, maxWidth: 150)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }


    private var progression: some View {
        VStack(spacing: 5) {
            BarreScrub(p: p, valeur: now.progress, hauteur: 6, actif: now.gestesComplets) { frac in
                onControl(.seek(frac * max(1, now.durationSeconds)))
            }
            if style.temps {
                HStack { Text(now.elapsed); Spacer(); Text(now.duration) }
                    .font(Typo.sans(12)).foregroundStyle(p.textDim).chiffreAnime(now.elapsed)
            }
        }
        .seulementAvecMorceau(now)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    /// La lueur est FIXE et aux COULEURS DE LA POCHETTE (`NeonPochette`). Le fond qui bouge de l'Ambient (`GlowBackground`) reste
    /// celui de la scène, dessous ; un gabarit ne peut pas ajouter d'animation perpétuelle (règle CPU de la musique).
    private var neon: some View {
        NeonPochette(taches: teinte.taches, repli: p.accent, lueur: style.lueur)
            .allowsHitTesting(false)
    }
}

/// Le néon d'un gabarit : jusqu'à trois taches de lumière aux couleurs VIVES de la pochette, posées comme celles du fond de la
/// scène (`GlowBackground`) mais plus claires et plus franches. Une tache est un dégradé radial qui tombe à zéro : aucune
/// coupure nette, aucun filtre de flou (donc le même dessin dans l'app et dans une capture, et rien à recalculer à chaque image).
///
/// POURQUOI plus franc que le fond : le fond de la scène pose ses taches à 34 % de luminosité et 40 % d'opacité pour ne jamais
/// gêner le texte. Un néon qui reprenait la teinte d'accent de la palette lisible (l'encre) ne faisait que griser ce fond (retouche
/// du 23/11 : la personne a demandé un néon « plus beau, pas plus pauvre »). L'intensité du gabarit (`doux`, `normal`, `fort`) règle le cœur.
struct NeonPochette: View, Equatable {
    /// Les couleurs vives de la pochette, dans l'ordre ; vide = la couleur de repli.
    let taches: [Color]
    let repli: Color
    /// L'opacité de référence du gabarit (`StyleBloc.lueur` : 0,22 / 0,38 / 0,56).
    let lueur: CGFloat

    /// Où se posent les taches (fractions du cadre) et leur rayon (fraction de sa plus grande dimension) : trois pôles étalés,
    /// jamais un centre unique. Le même éparpillement que les ancrages du fond de la scène.
    static let ancrages: [(x: CGFloat, y: CGFloat, rayon: CGFloat)] = [(0.20, 0.30, 0.60), (0.80, 0.30, 0.55), (0.50, 0.88, 0.62)]
    /// Le cœur d'une tache, d'après l'intensité du gabarit : `doux` 0,52, `normal` 0,80, `fort` 0,90 (plafond : jamais une tache
    /// pleine, l'encre du texte doit rester lisible dessus).
    static func coeur(_ lueur: CGFloat) -> CGFloat { min(0.9, 0.12 + lueur * 1.8) }

    nonisolated static func == (a: NeonPochette, b: NeonPochette) -> Bool {
        a.taches == b.taches && a.repli == b.repli && a.lueur == b.lueur
    }

    var body: some View {
        GeometryReader { g in
            let couleurs = taches.isEmpty ? [repli] : taches
            let grande = max(g.size.width, g.size.height)
            ZStack {
                ForEach(0..<Self.ancrages.count, id: \.self) { i in
                    let a = Self.ancrages[i]
                    let c = couleurs[i % couleurs.count]
                    RadialGradient(colors: [c.opacity(Self.coeur(lueur)), c.opacity(0)],
                                   center: UnitPoint(x: a.x, y: a.y), startRadius: 0, endRadius: a.rayon * grande)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            // Le néon est plus petit que l'écran (la zone de l'Ambient) : un fondu COURT dessinait un rectangle lumineux au milieu
            // du fond (relu le 23/11 sur la capture claire). Un fondu LARGE et adouci (courbe en S) fond la lueur dans ce qui
            // l'entoure : aucun bord ne se devine, ni en haut ni sur les côtés.
            .mask(LinearGradient(stops: Self.fondu(marge: 0.16), startPoint: .leading, endPoint: .trailing))
            .mask(LinearGradient(stops: Self.fondu(marge: 0.30), startPoint: .top, endPoint: .bottom))
        }
    }

    /// Un fondu de bord à bord : transparent au bord, plein à `marge` du bord, par une courbe en S (smoothstep) plutôt qu'une rampe,
    /// dont les cassures se voient comme un liseré.
    static func fondu(marge: CGFloat) -> [Gradient.Stop] {
        let pas = 6
        let montee: [Gradient.Stop] = (0...pas).map { i in
            let t = CGFloat(i) / CGFloat(pas)
            return .init(color: .black.opacity(Double(t * t * (3 - 2 * t))), location: marge * t)
        }
        let descente: [Gradient.Stop] = montee.reversed().map { .init(color: $0.color, location: 1 - $0.location) }
        return montee + descente
    }
}

/// Une surface de musique (la tuile héros ou l'ambient) composée par un gabarit de plugin. Elle REMPLIT l'espace qu'on lui donne ;
/// les cadres se calculent sur sa taille mesurée.
struct MusiqueGabaritVue: View {
    let p: Palette
    let now: NowPlaying
    let surface: SurfaceMusique
    let placements: [PlacementBloc]
    var lyrics: Lyrics? = nil
    var position: () -> Double = { 0 }
    var levels: () -> AudioLevels = { .zero }
    var dynamism: Double = 0.6
    var onControl: (SpotifyAction) -> Void = { _ in }

    var body: some View {
        GeometryReader { geo in
            let cadres = PlanGabaritMusique.cadres(placements, dans: geo.size)
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(placements, cadres)), id: \.0.bloc) { placement, c in
                    BlocMusiqueVue(p: p, now: now, bloc: placement.bloc, style: PlanGabaritMusique.style(placement, sur: surface),
                                   lyrics: lyrics, position: position, levels: levels, dynamism: dynamism, onControl: onControl)
                        .frame(width: c.cadre.width, height: c.cadre.height)
                        .position(x: c.cadre.midX, y: c.cadre.midY)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        // Le carrousel mesure cette surface (où elle est dans sa page) et la fait taire pendant le film de la musique, que
        // peint alors la couche posée au-dessus de la bande (`VolMusiqueCouche`).
        .zoneMusique(surface)
        .silenceDuVol()
    }
}

/// Le passage d'une surface à l'autre, À UN AVANCEMENT DONNÉ (0 = départ, 1 = arrivée ; déjà passé par la courbe du mouvement).
///
/// Chaque bloc a le sort que `PlanGlissementMusique` lui donne par son IDENTITÉ : celui qui existe des deux côtés glisse
/// (position, taille, rayon, corps du texte), celui qui n'arrive que d'un côté remonte en se fondant, celui qui ne part que
/// d'un côté monte en se fondant. Les deux zones sont dans le MÊME repère (celui de la vue qui contient ce film) : `zoneDepuis`
/// et `zoneVers` disent où chaque surface est posée à l'écran.
struct MusiqueGabaritGlisseVue: View {
    let p: Palette
    let now: NowPlaying
    let depuis: GlisseSurface
    let vers: GlisseSurface
    let avancement: Double
    var lyrics: Lyrics? = nil
    var position: () -> Double = { 0 }
    var levels: () -> AudioLevels = { .zero }
    var dynamism: Double = 0.6

    /// Une surface, avec la place qu'elle prend dans le repère commun.
    struct GlisseSurface {
        let surface: SurfaceMusique
        let placements: [PlacementBloc]
        let zone: CGRect

        var cadres: [CadreBloc] {
            PlanGabaritMusique.cadres(placements, dans: zone.size).map { CadreBloc(bloc: $0.bloc, cadre: $0.cadre.offsetBy(dx: zone.minX, dy: zone.minY)) }
        }
        func placement(_ b: BlocMusique) -> PlacementBloc? { placements.first { $0.bloc == b } }
    }

    private var sorts: [BlocMusique: SortBloc] { PlanGlissementMusique.calculer(depuis: depuis.cadres, vers: vers.cadres) }

    /// L'ordre de peinture : les fonds d'abord, puis les blocs d'arrivée dans l'ordre du gabarit d'arrivée, puis ceux qui partent.
    private var ordre: [BlocMusique] {
        let arrivee = vers.placements.map(\.bloc)
        let partants = depuis.placements.map(\.bloc).filter { !arrivee.contains($0) }
        let tous = arrivee + partants
        return tous.filter(\.estFond) + tous.filter { !$0.estFond }
    }

    var body: some View {
        let sorts = sorts
        ZStack(alignment: .topLeading) {
            ForEach(ordre, id: \.self) { bloc in
                if let sort = sorts[bloc] {
                    let etat = PlanGlissementMusique.etat(sort, avancement: avancement)
                    let styleDe = depuis.placement(bloc).map { PlanGabaritMusique.style($0, sur: depuis.surface) }
                    let styleVers = vers.placement(bloc).map { PlanGabaritMusique.style($0, sur: vers.surface) }
                    let style = switch (styleDe, styleVers) {
                    case let (d?, v?): PlanGabaritMusique.StyleBloc.mixte(de: d, vers: v, avancement: avancement)
                    case let (d?, nil): d
                    case let (nil, v?): v
                    default: PlanGabaritMusique.style(PlacementBloc(bloc, colonne: 0, ligne: 0, colonnes: 1, lignes: 1), sur: .tuile)
                    }
                    BlocMusiqueVue(p: p, now: now, bloc: bloc, style: style, lyrics: lyrics, position: position,
                                   levels: levels, dynamism: dynamism)
                        .frame(width: max(1, etat.cadre.width), height: max(1, etat.cadre.height))
                        .position(x: etat.cadre.midX, y: etat.cadre.midY + etat.decalage)
                        .opacity(etat.opacite)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Le gabarit en vigueur, vu par les vues du mur

/// Quel gabarit sert chaque surface de musique, et pourquoi un gabarit choisi n'a pas pu servir (V1.7 étape 4). Posé par la
/// racine d'après les réglages ; une vue qui n'est pas dans l'application (un test, une capture) a le gabarit du Dashboard.
private struct GabaritMusiqueCle: EnvironmentKey {
    static let defaultValue = ResolutionGabaritMusique.dashboard
}

extension EnvironmentValues {
    var gabaritMusique: ResolutionGabaritMusique {
        get { self[GabaritMusiqueCle.self] }
        set { self[GabaritMusiqueCle.self] = newValue }
    }
}
