import SwiftUI
import AppKit

// Palette d'une pochette : couleurs vibrantes (pour le glow) + si la pochette est
// globalement SOMBRE (moyenne de TOUS les pixels) → décide fond sombre / clair.
struct CoverPalette: Sendable, Equatable { var colors: [Color]; var dark: Bool }

enum CoverColors {
    static func extract(_ url: URL) async -> CoverPalette? {
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let img = NSImage(data: data), let tiff = img.tiffRepresentation,
              let src = NSBitmapImageRep(data: tiff) else { return nil }

        let w = 24, h = 24
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        src.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()

        var samples: [(c: NSColor, score: CGFloat)] = []
        var lumSum = 0.0, lumN = 0.0
        for x in 0..<w { for y in 0..<h {
            guard let raw = rep.colorAt(x: x, y: y),
                  let c = raw.usingColorSpace(.sRGB) else { continue }
            lumSum += 0.2126 * Double(c.redComponent) + 0.7152 * Double(c.greenComponent) + 0.0722 * Double(c.blueComponent)
            lumN += 1
            let s = c.saturationComponent, b = c.brightnessComponent
            if b > 0.18, b < 0.96, s > 0.3 { samples.append((c, s * b)) }
        }}
        let avgLum = lumN > 0 ? lumSum / lumN : 0.5
        let sorted = samples.sorted { $0.score > $1.score }
        var chosen: [NSColor] = []
        for s in sorted {
            if chosen.allSatisfy({ abs($0.hueComponent - s.c.hueComponent) > 0.07 }) { chosen.append(s.c) }
            if chosen.count >= 3 { break }
        }
        if chosen.isEmpty, let first = sorted.first?.c { chosen = [first] }
        return CoverPalette(colors: chosen.map { Color(nsColor: $0) }, dark: avgLum < 0.42)
    }
}

// MARK: - Lisibilité du texte sur le glow

extension Color {
    /// Composantes sRGB (repli gris neutre si non convertible).
    var srgb: (r: Double, g: Double, b: Double) {
        guard let n = NSColor(self).usingColorSpace(.sRGB) else { return (0.5, 0.5, 0.5) }
        return (Double(n.redComponent), Double(n.greenComponent), Double(n.blueComponent))
    }
    /// Luminance relative (WCAG) — sert à décider encre claire vs sombre.
    var luminance: Double {
        let c = srgb
        func lin(_ u: Double) -> Double { u <= 0.03928 ? u / 12.92 : pow((u + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }
    /// Mélange linéaire a→b (t ∈ [0,1]).
    func mixed(with o: Color, _ t: Double) -> Color {
        let a = srgb, b = o.srgb
        return Color(.sRGB, red: a.r * (1 - t) + b.r * t,
                     green: a.g * (1 - t) + b.g * t, blue: a.b * (1 - t) + b.b * t)
    }
    /// Teinte/saturation/luminosité (HSB).
    var hsb: (h: Double, s: Double, b: Double) {
        guard let n = NSColor(self).usingColorSpace(.deviceRGB) else { return (0, 0, 0.5) }
        return (Double(n.hueComponent), Double(n.saturationComponent), Double(n.brightnessComponent))
    }
    /// Même teinte/saturation, luminosité forcée (pour rendre un accent lisible).
    func withBrightness(_ b: Double) -> Color {
        let c = hsb
        return Color(nsColor: NSColor(hue: CGFloat(c.h), saturation: CGFloat(c.s),
                                      brightness: CGFloat(max(0, min(1, b))), alpha: 1))
    }
    /// Version VIVE (saturation + luminosité relevées) → glow riche, jamais gris/terne.
    var vivid: Color {
        let c = hsb
        return Color(nsColor: NSColor(hue: CGFloat(c.h),
                                      saturation: CGFloat(min(1, c.s * 1.5 + 0.2)),
                                      brightness: CGFloat(min(1, max(c.b, 0.62))), alpha: 1))
    }
}

extension View {
    /// Ombre OPPOSÉE à l'encre → le texte reste lisible même sur les zones colorées
    /// claires/sombres mouvantes du glow (filet de sécurité par-dessus l'encre adaptative).
    @ViewBuilder func glowLegible(_ ink: Color, active: Bool) -> some View {
        if active {
            // Bloom DOUX dans la teinte de l'encre (style Apple) — discret, pas une
            // grosse ombre ; juste de quoi décoller le texte du glow.
            shadow(color: ink.opacity(0.22), radius: 3)
        } else { self }
    }
}

extension Palette {
    /// Palette adaptée pour rester LISIBLE par-dessus le glow d'une pochette :
    /// l'encre (texte) suit la luminance du fond effectif, l'accent bascule sur
    /// l'encre s'il est trop proche du fond. Jamais « texte ≈ couleur du fond ».
    func legibleOver(_ glow: [Color], dark: Bool) -> Palette {
        guard !glow.isEmpty else { return self }
        // Teinte dominante de la pochette → on en fait une BASE assortie : très sombre
        // si pochette sombre, très claire si pochette claire (style Apple : le fond
        // épouse la pochette). L'encre est l'opposé → contraste garanti.
        let h = glow[0].hsb.h
        let base = Color(nsColor: NSColor(hue: CGFloat(h),
                                          saturation: CGFloat(dark ? 0.28 : 0.10),
                                          brightness: CGFloat(dark ? 0.09 : 0.95), alpha: 1))
        let ink = dark ? Color(hex: "F4EFE6") : Color(hex: "1A1510")
        // SOBRE (style Apple Music) : pas d'accent coloré criard dans l'Ambient —
        // contrôles/curseurs/paroles en ENCRE (blanc sur sombre, sombre sur clair).
        // `estClair: false` : comme avant les thèmes, où `bg == Palette.day.bg` ne reconnaissait jamais cette palette
        // (son fond vient de la pochette) et les ombres prenaient les opacités du sombre. Les ombres de l'Ambient ne bougent pas.
        return Palette(
            bg: base, surface: surface, surfaceDeep: ink.opacity(0.22),
            text: ink, textMuted: ink.opacity(0.78), textDim: ink.opacity(0.5),
            accent: ink, moss: moss, gold: gold,
            danger: danger, trait: trait, ombre: ombre, estClair: false)
    }
}

// Fond dynamique : vagues de glow lentes tirées des couleurs de la pochette.
// Reposant, ne s'active que quand on lui passe des couleurs (musique en lecture).
struct GlowBackground: View {
    let colors: [Color]
    let base: Color
    var dark: Bool = true               // pochette sombre → glow sombre légèrement + clair
    var dynamism: Double = 0.6          // 0 = statique, 1 = pulsation max (réglage)
    var levels: () -> AudioLevels = { .zero }   // niveaux audio temps réel (lus à chaque image, cf `Cadence.fond`)
    /// La pose et le passage de la musique (tâche #73) : assoupi en pause (décoloré, assombri, dérive lente), figé.
    var passage: PassageDecor = .vivant

    // Identité de la palette : au CHANGEMENT (nouveau morceau), on crossfade le
    // calque de vagues au lieu de muter les couleurs en place → jamais de saut.
    private var key: String { colors.map(\.description).joined(separator: "|") }
    @Environment(\.instantFige) private var instantFige
    @Environment(\.mouvementReduit) private var reduit
    @Environment(\.animationsVivantes) private var vivantes

    // Joué par Core Animation (`HaloMusicalCA`, cf `DecorMusical.swift`) : l'app ne redessine plus le halo. La forme
    // SwiftUI reste pour les captures (instant figé) et pour « Réduire les animations ». Les deux lisent `PlanHalo`.
    var body: some View {
        if instantFige != nil || reduit {
            formeSwiftUI
        } else {
            base.overlay {
                ZStack {
                    HaloMusicalCA(couleurs: colors.prefix(PlanHalo.ancrages.count)
                                    .map { NSColor($0.withBrightness(PlanHalo.luminosite(sombre: dark))) },
                                  niveaux: levels, dynamisme: dynamism, anime: vivantes, passage: passage)
                        .id(key + (dark ? "|sombre" : "|clair"))   // palette ou luminosité → vue neuve
                        .apparition(.fondu)          // → crossfade des deux halos
                }
                .animationMouvement(.fond, value: key)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    /// La couleur d'un blob de la forme SwiftUI, déjà à sa luminosité. Assoupi (pause, tâche #73) : décolorée et assombrie,
    /// la MÊME teinte que la photo assoupie de Core Animation (`PlanDecorMusical.teinteAssoupie` sur la couleur posée) ;
    /// jamais un filtre (`saturation`), que les captures hors écran ne rendraient pas.
    private func peinte(_ c: Color) -> Color {
        passage.pose == .assoupi ? Color(nsColor: PlanDecorMusical.teinteAssoupie(NSColor(c))) : c
    }

    private var formeSwiftUI: some View {
        HorlogeVivante(intervalle: Cadence.fond) { date in
            let t = date.timeIntervalSinceReferenceDate
            // base CONSTANTE dessous (aucune coupure) ; le calque de vagues, lui,
            // se fond d'une palette à l'autre. Clampé → n'impose aucune taille
            // intrinsèque (sinon il dilaterait le ZStack parent).
            base.overlay {
                ZStack {
                    waves(t: t)
                        .id(key)                     // change de palette → remove+insert
                        .apparition(.fondu)          // → crossfade des deux calques
                }
                .animationMouvement(.fond, value: key)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .ignoresSafeArea()
        }
    }

    // Vagues de glow lentes (respiration ~30–40 s, reposante). La musique fait
    // DANSER les blobs de couleur — chaque cercle a SA bande (basses / niveau /
    // mix), SA position d'ancrage et SA phase → jamais de flash uniforme central.
    // L'amplitude joue sur la TAILLE et le DÉPLACEMENT (pas un bump d'opacité).
    private func waves(t: TimeInterval) -> some View {
        let lv = levels()
        return GeometryReader { geo in
            let W = geo.size.width, H = geo.size.height
            ZStack {
                ForEach(Array(colors.prefix(PlanHalo.ancrages.count).enumerated()), id: \.offset) { i, c in
                    let react = PlanHalo.reaction(i, lv, dynamisme: dynamism)   // 0 si silence / réglage 0
                    let a = PlanHalo.ancrages[i]
                    let derive = PlanHalo.derive(i, t: t, largeur: W, hauteur: H, reaction: react)
                    Circle()
                        // Teinte de la pochette, posée à une luminosité LÉGÈREMENT plus
                        // claire que la base (style Apple : discret, même ambiance).
                        // Un dégradé qui a le profil du disque flouté, jamais `.blur` : les captures hors écran ne rendent pas
                        // les filtres, et le halo y sortait en trois disques à bord net (23/12).
                        .fill(RadialGradient(stops: PlanHalo.profilFloute(peinte(c.withBrightness(PlanHalo.luminosite(sombre: dark)))),
                                             center: .center, startRadius: 0, endRadius: PlanHalo.rayonFloute))
                        .frame(width: PlanHalo.rayonFloute * 2, height: PlanHalo.rayonFloute * 2)
                        .opacity(PlanHalo.opacite)                      // discret, STABLE (pas de flash)
                        // respiration lente + gonflement musical (taille, pas opacité)
                        .scaleEffect(PlanHalo.echelle(i, t: t, reaction: react))
                        // déplacement : trajectoire lente, AMPLIFIÉE par la musique → ça danse
                        .offset(x: a.x * W + derive.width, y: a.y * H + derive.height)
                }
            }
            .frame(width: W, height: H)
        }
    }
}
