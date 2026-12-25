import AppKit
import SwiftUI

// MARK: - `<binaire> --capture-banc <dossier> --film heure|ouverture` : un mouvement, image par image
//
// Une capture fixe ne dit rien d'un mouvement : un chiffre flou entre deux chiffres nets, un saut au milieu d'un voyage ne se
// voient que sur les images du milieu. Ce mode joue le mouvement AU RALENTI (`Mouvement.ralentiDeBanc`, qui étire le temps sans
// déformer la courbe), photographie la vraie vue toutes les 16 ms de film, puis écrit une planche et ses mesures.
// Mêmes données inventées que `CaptureBanc` ; la fenêtre, presque transparente, veut un écran allumé (sinon rien ne s'anime).

@MainActor
enum CaptureFilm {
    static let drapeau = "--film"
    /// Le temps de film entre deux images : une image d'un écran à 60 Hz.
    static let pas = 0.016

    enum Sujet: String, CaseIterable { case heure, ouverture }

    struct Image { let t: Double; let image: CGImage }

    /// nil = pas ce mode ; sinon le code de sortie.
    static func siDemande(_ argv: [String], dossier: URL, taille: CGSize) -> Int32? {
        guard let i = argv.firstIndex(of: drapeau) else { return nil }
        guard i + 1 < argv.count, let sujet = Sujet(rawValue: argv[i + 1]) else {
            FileHandle.standardError.write(Data("\(drapeau) attend heure ou ouverture.\n".utf8))
            return 64
        }
        let ralenti = argv.firstIndex(of: "--ralenti").flatMap { $0 + 1 < argv.count ? Double(argv[$0 + 1]) : nil } ?? 40
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        do {
            switch sujet {
            case .heure: try heure(dossier, taille: taille, ralenti: ralenti)
            case .ouverture: try ouverture(dossier, taille: taille, ralenti: ralenti)
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("film impossible : \(error)\n".utf8))
            return 70
        }
    }

    // MARK: L'heure qui change

    @MainActor @Observable final class EtatFilm {
        var d: DisplayState
        var auMur = false
        let ouverture: OuvertureDuMur
        init(_ d: DisplayState, _ phase: OuvertureDuMur.Phase = .finie) { self.d = d; ouverture = OuvertureDuMur(phase: phase) }
    }

    private static func aLHeure(_ heure: String) -> DisplayState {
        var d = CaptureBanc.journee
        d.now.isPlaying = false   // sans musique, l'heure est en grand (96 points)
        d.clock = heure
        return d
    }

    private struct MurFilme: View {
        let etat: EtatFilm
        let page: DashPage
        let taille: CGSize
        var body: some View {
            CaptureBanc.poser(CaptureBanc.murDeDemo(etat.d, page: page, taille: taille), taille: taille)
        }
    }

    private static func heure(_ dossier: URL, taille: CGSize, ralenti: Double) throws {
        let grand = CGRect(x: 52, y: 60, width: 420, height: 150), entete = CGRect(x: 26, y: 106, width: 330, height: 40)
        let passages = [("14:59", "15:00"), ("09:09", "09:10"), ("12:31", "12:37"), ("9:59", "10:00")]
        var lignes = ["cas;t_ms;nettete"]
        for (nom, page, zone) in [("grand", DashPage.ambient, grand), ("entete", .dashboard, entete)] {
            for (de, vers) in passages {
                let etat = EtatFilm(aLHeure(de))
                let images = try filmer(AnyView(MurFilme(etat: etat, page: page, taille: taille)), taille: taille, zone: zone,
                                        chauffe: 2, ralenti: ralenti, duree: 0.72) { etat.d = aLHeure(vers) }
                let cas = "\(nom)-\(de)-\(vers)".replacingOccurrences(of: ":", with: "h")
                let mesures = Nettete.relative(images.map(\.image))
                lignes += zip(images, mesures).map { "\(cas);\(Int(($0.t * 1000).rounded()));\(String(format: "%.3f", $1))" }
                try ecrire(planche(images, colonnes: 6, notes: mesures.map { String(format: "%.0f %%", $0 * 100) }),
                           dossier.appending(path: "heure-\(cas).png"))
                print(cas, "netteté la plus basse :", String(format: "%.3f", mesures.min() ?? 0))
            }
        }
        try lignes.joined(separator: "\n").write(to: dossier.appending(path: "heure-nettete.csv"), atomically: true, encoding: .utf8)
    }

    // MARK: L'ouverture

    private struct OuvertureFilmee: View {
        let etat: EtatFilm
        let taille: CGSize
        /// Pour mesurer le voyage : l'heure en vol, seule sur le fond.
        var heureSeule = false
        var body: some View {
            CaptureBanc.poser(OuvertureVue(ouverture: etat.ouverture, heure: etat.d.clock, fond: Palette.day.bg, auMur: etat.auMur) {
                CaptureBanc.murDeDemo(etat.d, page: .dashboard, taille: taille).opacity(heureSeule ? 0 : 1)
            } reveil: {
                BriefingScene(p: .day, d: etat.d).opacity(heureSeule ? 0 : 1)
            }, taille: taille)
        }
    }

    private static func ouverture(_ dossier: URL, taille: CGSize, ralenti: Double) throws {
        let zone = CGRect(origin: .zero, size: taille)
        let nom = "\(Int(taille.width))x\(Int(taille.height))"
        let debut = EtatFilm(aLHeure("14:32"), .attente)
        let lever = try filmer(AnyView(OuvertureFilmee(etat: debut, taille: taille)), taille: taille, zone: zone,
                               chauffe: 1, ralenti: ralenti, duree: 1) { debut.ouverture.lever() }
        try ecrire(planche(lever, colonnes: 8, largeur: taille.width > taille.height ? 320 : 200),
                   dossier.appending(path: "ouverture-\(nom)-1-lever.png"))

        func passage(heureSeule: Bool) throws -> [Image] {
            let etat = EtatFilm(aLHeure("14:32"), .reveil)
            return try filmer(AnyView(OuvertureFilmee(etat: etat, taille: taille, heureSeule: heureSeule)), taille: taille, zone: zone,
                              chauffe: 7, ralenti: ralenti, duree: 1.3) {
                etat.ouverture.partir(vers: .dashboard, reduit: false)
                etat.auMur = true
            }
        }
        let vu = try passage(heureSeule: false)
        // L'en-tête à sa vraie taille, de l'arrivée à la fin : l'heure en vol cède la place à celle du mur sans que rien ne bouge.
        let coin = CGRect(x: 0, y: 0, width: min(400, taille.width), height: 160)
        let arrivee = vu.filter { $0.t > 0.2 }.compactMap { im in im.image.cropping(to: coin).map { Image(t: im.t, image: $0) } }
        try ecrire(planche(arrivee, colonnes: 6), dossier.appending(path: "ouverture-\(nom)-3-arrivee.png"))
        try ecrire(planche(vu, colonnes: 8, largeur: taille.width > taille.height ? 320 : 200),
                   dossier.appending(path: "ouverture-\(nom)-2-passage.png"))
        let vol = try passage(heureSeule: true)
        let lignes = vol.compactMap { im in
            Nettete.encre(im.image).map { e in
                String(format: "%.0f;%.0f;%.0f;%.0f;%.0f;%.2f", im.t * 1000, e.cadre.minX, e.cadre.minY, e.cadre.width, e.cadre.height, e.nettete)
            }
        }
        try (["t_ms;x;y;largeur;hauteur;nettete"] + lignes).joined(separator: "\n")
            .write(to: dossier.appending(path: "ouverture-\(nom)-vol.csv"), atomically: true, encoding: .utf8)
    }

    // MARK: La caméra

    /// Monte la vue, attend `chauffe` secondes à vitesse réelle, joue `geste`, puis photographie `duree` secondes de film.
    static func filmer(_ vue: AnyView, taille: CGSize, zone: CGRect, chauffe: Double, ralenti: Double, duree: Double,
                       geste: () -> Void) throws -> [Image] {
        let hote = NSHostingView(rootView: chauffe > 0 ? vue : AnyView(EmptyView()))
        hote.frame = NSRect(origin: .zero, size: taille)
        hote.appearance = NSAppearance(named: .aqua)
        let fenetre = Fenetres.creerPourDessiner(hote)
        fenetre.isReleasedWhenClosed = false
        Fenetres.montrerPourFilmer(fenetre)
        defer { Mouvement.ralentiDeBanc = 1; fenetre.contentView = nil; fenetre.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(max(0.5, chauffe)))
        Mouvement.ralentiDeBanc = ralenti
        var images = chauffe > 0 ? [Image(t: 0, image: try photo(hote, zone))] : []
        let depart = CACurrentMediaTime()
        if chauffe == 0 { hote.rootView = vue }
        geste()
        var n = images.count
        while Double(n) * pas <= duree {
            let reste = depart + Double(n) * pas * ralenti - CACurrentMediaTime()
            RunLoop.current.run(until: Date().addingTimeInterval(max(0.002, reste)))
            let t = (CACurrentMediaTime() - depart) / ralenti
            images.append(Image(t: t, image: try photo(hote, zone)))
            n = max(n + 1, Int((t / pas).rounded(.up)))   // une photo trop lente saute des images, elle ne les date jamais mal
        }
        return images
    }

    private static func photo(_ hote: NSView, _ zone: CGRect) throws -> CGImage {
        guard let rep = hote.bitmapImageRepForCachingDisplay(in: zone) else { throw ErreurRenduPlugin.dessin }
        hote.cacheDisplay(in: zone, to: rep)
        guard let image = rep.cgImage else { throw ErreurRenduPlugin.dessin }
        return image
    }

    // MARK: La planche

    static func planche(_ images: [Image], colonnes: Int, largeur: CGFloat? = nil, notes: [String] = []) throws -> CGImage {
        guard let premiere = images.first?.image else { throw ErreurRenduPlugin.dessin }
        let l = largeur ?? CGFloat(premiere.width), h = (l * CGFloat(premiere.height) / CGFloat(premiere.width)).rounded()
        let bande: CGFloat = 18, ecart: CGFloat = 6
        let rangs = (images.count + colonnes - 1) / colonnes
        let total = CGSize(width: CGFloat(colonnes) * (l + ecart), height: CGFloat(rangs) * (h + bande + ecart))
        guard let c = CGContext(data: nil, width: Int(total.width), height: Int(total.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ErreurRenduPlugin.dessin }
        c.setFillColor(CGColor(gray: 0.2, alpha: 1)); c.fill(CGRect(origin: .zero, size: total))
        c.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        for (i, im) in images.enumerated() {
            let x = CGFloat(i % colonnes) * (l + ecart), y = total.height - CGFloat(i / colonnes + 1) * (h + bande + ecart)
            c.draw(im.image, in: CGRect(x: x, y: y, width: l, height: h))
            let note = "\(Int((im.t * 1000).rounded())) ms" + (notes.indices.contains(i) ? "   \(notes[i])" : "")
            NSAttributedString(string: note, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.white])
                .draw(at: NSPoint(x: x + 3, y: y + h + 1))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let image = c.makeImage() else { throw ErreurRenduPlugin.dessin }
        return image
    }

    private static func ecrire(_ image: CGImage, _ url: URL) throws {
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw ErreurRenduPlugin.dessin
        }
        try png.write(to: url, options: .atomic)
        print(url.path)
    }
}

/// La netteté d'une image : la force de ses bords les plus francs. Un bord net passe du fond à l'encre en un pixel ; un flou
/// l'étale, et la pente tombe. On compare un nombre FIXE de pixels (les plus francs), pour qu'un chiffre à moitié sorti, qui a
/// moins de bords, ne passe pas pour un chiffre flou.
enum Nettete {
    /// Chaque image rapportée à la moins nette des deux images au repos (la première et la dernière). L'image est lue par bandes
    /// verticales de la largeur d'un chiffre, et c'est la PIRE qui compte : un chiffre flou à côté de trois chiffres nets se voit.
    static func relative(_ images: [CGImage]) -> [Double] {
        guard let a = images.first, let b = images.last else { return [] }
        let bande = max(8, a.height / 2)
        var pires = [Double](repeating: .infinity, count: images.count)
        for x in stride(from: 0, to: a.width - bande / 2, by: bande) {
            let cadre = CGRect(x: x, y: 0, width: min(bande, a.width - x), height: a.height)
            func pentesIci(_ i: CGImage) -> [Float] { i.cropping(to: cadre).map(pentes) ?? [] }
            let pa = pentesIci(a), pb = pentesIci(b)
            guard let ma = pa.first, let mb = pb.first, min(ma, mb) > 40 else { continue }   // rien d'écrit ici
            let seuil = max(ma, mb) / 2
            let nombre = max(6, min(pa.filter { $0 > seuil }.count, pb.filter { $0 > seuil }.count) / 4)
            func force(_ p: [Float]) -> Double { Double(p.prefix(nombre).reduce(0, +)) / Double(nombre) }
            let repos = min(force(pa), force(pb))
            for (k, image) in images.enumerated() { pires[k] = min(pires[k], force(pentesIci(image)) / repos) }
        }
        return pires.map { $0.isFinite ? $0 : 0 }
    }

    /// Où est l'encre sur un fond uni, et la pente de ses bords rapportée au contraste (1 = du fond à l'encre en un pixel).
    /// nil : aucune encre.
    static func encre(_ image: CGImage) -> (cadre: CGRect, nettete: Double)? {
        let l = image.width, h = image.height
        let gris = luminance(image), fond = Int(gris[(h / 2) * l + l - 4])   // le bord même peut être à demi couvert
        var x0 = l, x1 = -1, y0 = h, y1 = -1, contraste = 0
        for y in 2..<(h - 2) {
            for x in 2..<(l - 2) {
                let e = abs(Int(gris[y * l + x]) - fond)
                contraste = max(contraste, e)
                if e > 24 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) }
            }
        }
        guard x1 >= 0 else { return nil }
        let franches = image.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)).map(pentes)?.prefix(40) ?? []
        return (CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1),
                Double(franches.reduce(0, +)) / Double(franches.count) / Double(contraste))
    }

    /// Les pentes de luminance de l'image, de la plus forte à la plus faible.
    static func pentes(_ image: CGImage) -> [Float] {
        let l = image.width, h = image.height, gris = luminance(image)
        var pentes: [Float] = []
        pentes.reserveCapacity(l * h)
        for y in 0..<(h - 1) {
            for x in 0..<(l - 1) {
                let i = y * l + x
                let dx = Float(gris[i + 1]) - Float(gris[i]), dy = Float(gris[i + l]) - Float(gris[i])
                pentes.append((dx * dx + dy * dy).squareRoot())
            }
        }
        return pentes.sorted(by: >)
    }

    private static func luminance(_ image: CGImage) -> [UInt8] {
        let l = image.width, h = image.height
        var gris = [UInt8](repeating: 0, count: l * h)
        gris.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: l, height: h, bitsPerComponent: 8, bytesPerRow: l, space: CGColorSpaceCreateDeviceGray(),
                      bitmapInfo: CGImageAlphaInfo.none.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: l, height: h))
        }
        return gris
    }
}
