import CoreGraphics
import CoreImage
import Foundation

// Le FOND de la tuile musique : la pochette elle-même, agrandie, floutée et à peine saturée, sous un voile sombre UNIFORME
// (maquette « Retenu », 1/12, gardé par « Retenu, groupé » : la version précédente était « trop lourde »). Toute l'encre de la tuile est
// alors BLANCHE, dans les deux thèmes ; le disque de lecture reste terracotta.
//
// Deux règles, pures et testées :
//  1. Le VOILE se calcule. Le texte blanc doit tenir un contraste d'au moins 4,5:1 (WCAG AA) contre la zone la plus
//     claire du fond flouté SOUS le texte. On lit ces zones sur l'image floutée elle-même (celle qui est peinte) et on
//     cherche l'opacité de voile minimale qui ramène leur pixel le plus clair sous la luminance permise. Une pochette
//     sombre garde le voile léger de la maquette (0,34), une pochette crème l'épaissit (≈ 0,52).
//  2. Le flou se calcule UNE fois par pochette (CoreImage, sur une image réduite), mis en cache par adresse : jamais un
//     `.blur` SwiftUI recalculé à chaque image (la garde CPU du mur).
//
// Repli : pas de pochette, ou une pochette illisible → aucun fond, la carte normale (encre du thème). Jamais un fond
// inventé.

enum FondPochette {

    /// Une couleur sRGB, composantes de 0 à 1.
    struct Couleur: Equatable, Sendable {
        var r: Double, g: Double, b: Double

        /// Luminance relative WCAG (composantes linéarisées).
        var luminance: Double {
            func lin(_ u: Double) -> Double { u <= 0.03928 ? u / 12.92 : pow((u + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        }

        /// Mélange (dans l'espace sRGB, comme un calque à opacité `a` posé dessus).
        func sous(_ voile: Couleur, opacite a: Double) -> Couleur {
            Couleur(r: r * (1 - a) + voile.r * a, g: g * (1 - a) + voile.g * a, b: b * (1 - a) + voile.b * a)
        }
    }

    /// Le fond prêt à peindre : l'image floutée (cadrée comme la carte l'affiche) et l'opacité de son voile uniforme.
    struct Fond: @unchecked Sendable {
        let image: CGImage
        let voile: Double
        /// La même image ASSOUPIE (tâche #73, la pause) : décolorée à `PlanDecorMusical.saturationAssoupie` et assombrie à
        /// `luminositeAssoupie`, préparée avec elle. Posée en fondu croisé, jamais un filtre à l'affichage.
        var assoupie: CGImage? = nil
    }

    // MARK: Réglages (lus par les tests et la vue)

    /// La couleur du voile (la maquette : rgba(18,16,26,…)).
    static let couleurVoile = Couleur(r: 18 / 255, g: 16 / 255, b: 26 / 255)
    /// Le contraste visé pour le texte blanc (WCAG AA, 4,5:1), avec une marge pour l'arrondi des pixels.
    static let contrasteVise = 4.6
    /// Le voile d'une pochette sombre (la maquette : 0,34) : jamais moins, même quand le blanc tiendrait sans.
    static let voileMinimal = 0.34
    /// Jamais plus opaque : au-delà, la pochette ne se verrait plus.
    static let voileMaximal = 0.90
    /// Le débord du fond hors de la carte avant le flou (la maquette : 60 px → 45 pt) : le bord flou ne se voit pas.
    static let debord: CGFloat = 60 * PlanTuileMusique.echelle
    /// Le rayon du flou au canevas (la maquette : 56 px → 42 pt).
    static let rayonFlou: CGFloat = 56 * PlanTuileMusique.echelle
    /// La saturation du fond (la maquette : `saturate(1.05)`).
    static let saturation: CGFloat = 1.05
    /// Le côté de l'image floutée calculée (en pixels) : assez pour un fond flou, rien à payer.
    static let coteImage = 160

    // MARK: Le voile, pur

    /// Le contraste du blanc sur cette couleur (1 à 21).
    static func contrasteBlanc(sur c: Couleur) -> Double { 1.05 / (c.luminance + 0.05) }

    /// L'opacité minimale du voile pour que le blanc tienne `contrasteVise` sur cette couleur (0 si elle est déjà assez
    /// sombre). Monotone : une couleur plus claire n'obtient jamais un voile plus léger.
    static func opaciteRequise(_ c: Couleur) -> Double {
        if contrasteBlanc(sur: c) >= contrasteVise { return 0 }
        var bas = 0.0, haut = 1.0
        for _ in 0..<30 {
            let m = (bas + haut) / 2
            if contrasteBlanc(sur: c.sous(couleurVoile, opacite: m)) >= contrasteVise { haut = m } else { bas = m }
        }
        return haut
    }

    /// Le voile (uniforme) pour la couleur la plus claire sous le texte : l'opacité requise, jamais moins que le voile de
    /// la maquette, jamais plus que `voileMaximal`.
    static func voile(plusClaire c: Couleur) -> Double {
        min(voileMaximal, max(voileMinimal, opaciteRequise(c)))
    }

    // MARK: Où lire, sur l'image floutée

    /// La zone de l'image floutée (fractions 0 à 1, origine en haut à gauche) qui se trouve sous `zone` (en points, repère
    /// de la carte). L'image carrée est peinte en remplissage (`scaledToFill`) sur la carte agrandie de `debord` de chaque
    /// côté, centrée : un côté de la carte déborde, l'autre est coupé à parts égales.
    static func zoneImage(carte: CGSize, debord: CGFloat, zone: CGRect) -> CGRect {
        let l = carte.width + 2 * debord, h = carte.height + 2 * debord
        let s = max(l, h, 1)
        let ox = (s - l) / 2 + debord, oy = (s - h) / 2 + debord
        let r = CGRect(x: (zone.minX + ox) / s, y: (zone.minY + oy) / s, width: zone.width / s, height: zone.height / s)
        return r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// La couleur la plus claire (luminance) d'une image RGBA 8 bits prémultipliée, dans `zone` (fractions, origine en
    /// haut à gauche, première ligne du tampon = haut de l'image). nil si la zone est vide ou l'image tronquée.
    static func plusClaire(rgba: [UInt8], largeur: Int, hauteur: Int, zone: CGRect) -> Couleur? {
        guard largeur > 0, hauteur > 0, rgba.count >= largeur * hauteur * 4, !zone.isEmpty else { return nil }
        let x0 = max(0, Int((zone.minX * CGFloat(largeur)).rounded(.down)))
        let x1 = min(largeur, Int((zone.maxX * CGFloat(largeur)).rounded(.up)))
        let y0 = max(0, Int((zone.minY * CGFloat(hauteur)).rounded(.down)))
        let y1 = min(hauteur, Int((zone.maxY * CGFloat(hauteur)).rounded(.up)))
        var meilleure: Couleur?
        var lum = -1.0
        for y in y0..<max(y0, y1) { for x in x0..<max(x0, x1) {
            let i = (y * largeur + x) * 4
            let a = max(1, Double(rgba[i + 3])) / 255
            let c = Couleur(r: min(1, Double(rgba[i]) / 255 / a), g: min(1, Double(rgba[i + 1]) / 255 / a),
                            b: min(1, Double(rgba[i + 2]) / 255 / a))
            let l = c.luminance
            if l > lum { lum = l; meilleure = c }
        }}
        return meilleure
    }

    // MARK: Le flou (CoreImage), une fois par pochette

    private static let contexte = CIContext(options: [.useSoftwareRenderer: false])

    /// Le fond d'une pochette pour une carte de cette taille : la pochette réduite à `coteImage`, saturée, floutée (rayon à
    /// l'échelle de l'image : le flou de la maquette, rapporté au côté peint), bords étendus avant le flou pour qu'aucun
    /// bord transparent ne fonce les côtés ; puis le voile lu sur l'image floutée. nil si l'image ne se rend pas.
    static func preparer(_ pochette: CGImage, carte: CGSize) -> Fond? {
        let n = coteImage
        let peint = max(carte.width, carte.height) + 2 * debord   // le côté de l'image à l'écran
        let rayon = Double(rayonFlou) * Double(n) / Double(max(1, peint))
        let source = CIImage(cgImage: pochette)
        let echelle = CGFloat(n) / max(1, max(source.extent.width, source.extent.height))
        let reduite = source.transformed(by: CGAffineTransform(scaleX: echelle, y: echelle))
        let cadre = CGRect(x: 0, y: 0, width: n, height: n)
        let floutee = reduite.clampedToExtent()
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: saturation])
            .applyingGaussianBlur(sigma: rayon / 2)   // `blur(56px)` CSS : le rayon vaut environ deux écarts types
            .cropped(to: cadre)
        guard let image = contexte.createCGImage(floutee, from: cadre, format: .RGBA8,
                                                 colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        // La version assoupie : `saturate(.35) brightness(.82)` de la maquette (la luminosité CSS MULTIPLIE : une matrice).
        let l = CGFloat(PlanDecorMusical.luminositeAssoupie)
        let assoupie = floutee
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: PlanDecorMusical.saturationAssoupie])
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: l, y: 0, z: 0, w: 0),
                                                          "inputGVector": CIVector(x: 0, y: l, z: 0, w: 0),
                                                          "inputBVector": CIVector(x: 0, y: 0, z: l, w: 0)])
        let imageAssoupie = contexte.createCGImage(assoupie, from: cadre, format: .RGBA8,
                                                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Fond(image: image, voile: voile(pour: image, carte: carte), assoupie: imageAssoupie)
    }

    /// Le voile pour une image floutée déjà rendue (la même que celle qui est peinte) : la couleur la plus claire sous
    /// TOUTES les zones de texte de la grille (`PlanTuileMusique.zonesTexte`).
    static func voile(pour image: CGImage, carte: CGSize) -> Double {
        let n = 48
        var octets = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = octets.withUnsafeMutableBytes { tampon in
            guard let ctx = CGContext(data: tampon.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        let claires = PlanTuileMusique.zonesTexte(carte: carte).compactMap { z in
            plusClaire(rgba: octets, largeur: n, hauteur: n, zone: zoneImage(carte: carte, debord: debord, zone: z))
        }
        // Sans lecture possible : le voile le plus épais (le blanc doit rester lisible), jamais le plus léger.
        guard ok, let c = claires.max(by: { $0.luminance < $1.luminance }) else { return voileMaximal }
        return voile(plusClaire: c)
    }

    // MARK: Le cache, par adresse de pochette

    @MainActor private static var memoire: [String: Fond] = [:]
    @MainActor private static var ordre: [String] = []
    /// Quelques fonds de 160 × 160 : un aller-retour entre des morceaux sans rien recalculer.
    static let plafondMemoire = 8

    @MainActor static func connu(_ url: String) -> Fond? { memoire[url] }

    @MainActor static func retenir(_ f: Fond, pour url: String) {
        if memoire[url] == nil { ordre.append(url) }
        memoire[url] = f
        while ordre.count > plafondMemoire { memoire[ordre.removeFirst()] = nil }
    }
}
