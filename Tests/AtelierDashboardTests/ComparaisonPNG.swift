import Foundation
import ImageIO
import CoreGraphics

/// Compare deux PNG pixel par pixel. Sert à PROUVER qu'un mur « sans préférence » est identique à celui d'avant
/// (la preuve de non-régression de P3) : un œil ne voit pas un pixel de trop.
enum ComparaisonPNG {

    struct Resultat: Equatable {
        let largeur: Int
        let hauteur: Int
        /// Pixels dont au moins un canal diffère.
        let pixelsDifferents: Int
        /// Plus grand écart d'un canal (0 à 255).
        let ecartMax: Int
        /// Rectangle englobant les différences (x, y, largeur, hauteur), nil si identiques.
        let zone: (x: Int, y: Int, w: Int, h: Int)?

        static func == (a: Resultat, b: Resultat) -> Bool {
            a.largeur == b.largeur && a.hauteur == b.hauteur && a.pixelsDifferents == b.pixelsDifferents && a.ecartMax == b.ecartMax
        }
        var identiques: Bool { pixelsDifferents == 0 }
    }

    enum Erreur: Error, CustomStringConvertible {
        case illisible(URL)
        case tailles(String)
        var description: String {
            switch self {
            case .illisible(let u): "PNG illisible : \(u.path)"
            case .tailles(let s): s
            }
        }
    }

    static func comparer(_ a: URL, _ b: URL) throws -> Resultat {
        let (pa, wa, ha) = try pixels(a), (pb, wb, hb) = try pixels(b)
        guard wa == wb, ha == hb else { throw Erreur.tailles("\(a.lastPathComponent) fait \(wa)×\(ha), \(b.lastPathComponent) \(wb)×\(hb)") }
        var diff = 0, maxEcart = 0
        var x0 = wa, y0 = ha, x1 = -1, y1 = -1
        for y in 0..<ha {
            for x in 0..<wa {
                let o = (y * wa + x) * 4
                var ecart = 0
                for c in 0..<4 { ecart = max(ecart, abs(Int(pa[o + c]) - Int(pb[o + c]))) }
                if ecart > 0 {
                    diff += 1; maxEcart = max(maxEcart, ecart)
                    x0 = min(x0, x); y0 = min(y0, y); x1 = max(x1, x); y1 = max(y1, y)
                }
            }
        }
        return Resultat(largeur: wa, hauteur: ha, pixelsDifferents: diff, ecartMax: maxEcart,
                        zone: diff == 0 ? nil : (x0, y0, x1 - x0 + 1, y1 - y0 + 1))
    }

    private static func pixels(_ url: URL) throws -> ([UInt8], Int, Int) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let im = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw Erreur.illisible(url) }
        let w = im.width, h = im.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let ctx = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(im, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { throw Erreur.illisible(url) }
        return (px, w, h)
    }
}
