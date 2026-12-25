import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// L'image finale : le mur redessiné, posé dans son décor, puis le nom du produit. Tout se peint dans un contexte sRGB neuf :
// l'image ne porte ni le profil de l'écran du Mac (qui nomme le moniteur) ni aucune autre métadonnée.

enum ComposeurPartage {
    static let taille = CGSize(width: 2000, height: 1250)

    /// Le dessin du mur et les couleurs qui accompagnent le cadre simple.
    struct Mur {
        let image: CGImage
        let teintes: [CGColor]
        let fond: CGColor
        /// La source que les données montrées obligent à citer. Écrite même quand la personne retire le nom du produit.
        var mention: String?
    }

    static func composer(_ decor: DecorPartage, mur: Mur, fond: CGImage?, nom: String?) -> CGImage? {
        guard let espace = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: Int(taille.width), height: Int(taille.height), bitsPerComponent: 8,
                                bytesPerRow: 0, space: espace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        if decor == .cadre {
            peindreLeCadre(c, mur: mur, espace: espace)
        } else {
            guard let fond else { return nil }
            c.draw(fond, in: CGRect(origin: .zero, size: taille))
            poser(mur.image, dans: decor.coins, sur: c, espace: espace)
        }
        if let mention = mur.mention { citer(c, mention) }
        if let nom { signer(c, nom: nom) }
        return c.makeImage()
    }

    /// PNG sans aucune propriété : rien sur la personne ni sur son Mac.
    static func png(_ image: CGImage) -> Data? {
        let donnees = NSMutableData()
        guard let sortie = CGImageDestinationCreateWithData(donnees, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(sortie, image, nil)
        return CGImageDestinationFinalize(sortie) ? donnees as Data : nil
    }

    /// Le mur en perspective dans l'écran de la photo. Les coins sont donnés depuis le haut, Core Image compte depuis le bas.
    private static func poser(_ mur: CGImage, dans coins: [CGPoint], sur c: CGContext, espace: CGColorSpace) {
        let points = coins.map { CIVector(x: $0.x * taille.width, y: (1 - $0.y) * taille.height) }
        let penche = CIImage(cgImage: mur).applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": points[0], "inputTopRight": points[1],
            "inputBottomRight": points[2], "inputBottomLeft": points[3],
        ])
        let contexte = CIContext(options: [.workingColorSpace: espace, .outputColorSpace: espace])
        if let image = contexte.createCGImage(penche, from: penche.extent) { c.draw(image, in: penche.extent) }
    }

    /// Un fond flou aux couleurs de la pochette (sinon du thème), et le mur dans un cadre sombre arrondi avec son ombre.
    private static func peindreLeCadre(_ c: CGContext, mur: Mur, espace: CGColorSpace) {
        let tout = CGRect(origin: .zero, size: taille)
        c.setFillColor(mur.fond)
        c.fill(tout)
        let centres = [CGPoint(x: 300, y: 1050), CGPoint(x: 1750, y: 900), CGPoint(x: 1050, y: 80), CGPoint(x: 150, y: 150)]
        for (i, centre) in centres.enumerated() where !mur.teintes.isEmpty {
            let teinte = mur.teintes[i % mur.teintes.count]
            guard let pleine = teinte.copy(alpha: 0.85), let nulle = teinte.copy(alpha: 0),
                  let degrade = CGGradient(colorsSpace: espace, colors: [pleine, nulle] as CFArray, locations: [0, 1])
            else { continue }
            c.drawRadialGradient(degrade, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: 1100, options: [])
        }

        // Le mur garde sa forme dans la place que la maquette lui laisse.
        let forme = CGSize(width: mur.image.width, height: mur.image.height)
        let k = min(1550 / forme.width, 875 / forme.height)
        let ecran = CGRect(x: (taille.width - forme.width * k) / 2, y: 633 - forme.height * k / 2,
                           width: forme.width * k, height: forme.height * k)
        let cadre = CGPath(roundedRect: ecran.insetBy(dx: -14, dy: -14), cornerWidth: 45, cornerHeight: 45, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -34), blur: 90, color: CGColor(gray: 0, alpha: 0.45))
        c.setFillColor(CGColor(srgbRed: 0.11, green: 0.10, blue: 0.11, alpha: 1))
        c.addPath(cadre)
        c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(CGPath(roundedRect: ecran, cornerWidth: 32, cornerHeight: 32, transform: nil))
        c.clip()
        c.draw(mur.image, in: ecran)
        c.restoreGState()
    }

    /// En bas à gauche, sur la ligne du nom : assez petit pour ne pas se lire en premier.
    private static func citer(_ c: CGContext, _ mention: String) {
        let texte = NSAttributedString(string: mention, attributes: [.font: NSFont.systemFont(ofSize: 24, weight: .medium),
                                                                     .foregroundColor: NSColor.white.withAlphaComponent(0.85)])
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: CGColor(gray: 0, alpha: 0.7))
        let avant = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        texte.draw(at: CGPoint(x: 50, y: 54))
        NSGraphicsContext.current = avant
        c.restoreGState()
    }

    /// Le nom du produit en bas à droite, avec sa petite montagne (tracé de la maquette, repère 24 × 24 compté depuis le haut).
    private static func signer(_ c: CGContext, nom: String) {
        let attributs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 46, weight: .bold),
                                                        .foregroundColor: NSColor.white]
        let texte = NSAttributedString(string: nom, attributes: attributs)
        let taillet = texte.size()
        let origine = CGPoint(x: taille.width - 50 - taillet.width, y: 44)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -3), blur: 14, color: CGColor(gray: 0, alpha: 0.6))
        let avant = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        texte.draw(at: origine)
        NSGraphicsContext.current = avant
        var repere = CGAffineTransform(translationX: origine.x - 68, y: origine.y + 52).scaledBy(x: 2, y: -2)
        let montagne = CGMutablePath()
        montagne.move(to: CGPoint(x: 2, y: 20), transform: repere)
        montagne.addCurve(to: CGPoint(x: 8.2, y: 6.5), control1: CGPoint(x: 4.6, y: 11), control2: CGPoint(x: 6.2, y: 6.5),
                          transform: repere)
        montagne.addCurve(to: CGPoint(x: 12, y: 13), control1: CGPoint(x: 10, y: 6.5), control2: CGPoint(x: 10.9, y: 9.5),
                          transform: repere)
        montagne.addCurve(to: CGPoint(x: 15.8, y: 6.5), control1: CGPoint(x: 13.1, y: 9.5), control2: CGPoint(x: 14, y: 6.5),
                          transform: repere)
        montagne.addCurve(to: CGPoint(x: 22, y: 20), control1: CGPoint(x: 17.8, y: 6.5), control2: CGPoint(x: 19.4, y: 11),
                          transform: repere)
        montagne.closeSubpath()
        c.addPath(montagne)
        c.setFillColor(CGColor(srgbRed: 0.937, green: 0.514, blue: 0.329, alpha: 1))
        c.fillPath()
        c.restoreGState()
    }
}
