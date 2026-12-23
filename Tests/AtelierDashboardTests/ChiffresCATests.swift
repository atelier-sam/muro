import AppKit
import SwiftUI
import QuartzCore
import XCTest
@testable import AtelierDashboard

// Le temps écoulé qui roule ses chiffres par Core Animation (23/11). Ces tests prouvent : quels chiffres roulent (les
// seuls qui changent), que la roulade est jouée par le serveur de rendu avec la durée du jeton `fondu` (jamais par un
// redessin), que la valeur change d'un coup quand rien ne se voit (page cachée, hors fenêtre), et que la couche montre
// la MÊME encre que le `Text` SwiftUI qu'elle remplace.
@MainActor
final class ChiffresCATests: XCTestCase {

    // MARK: - Le plan

    func testSeulsLesChiffresQuiChangentRoulent() {
        XCTAssertEqual(PlanChiffres.changes(de: "1:23", vers: "1:26"), [3])
        XCTAssertEqual(PlanChiffres.changes(de: "1:29", vers: "1:30"), [2, 3])
        XCTAssertEqual(PlanChiffres.changes(de: "1:23", vers: "1:23"), [])
    }

    func testUneLongueurQuiChangeFaitToutRouler() {
        XCTAssertEqual(PlanChiffres.changes(de: "9:59", vers: "10:00"), [0, 1, 2, 3, 4])
        XCTAssertEqual(PlanChiffres.changes(de: "", vers: "0:00"), [0, 1, 2, 3])
    }

    func testLesAbscissesSontLaSommeDesAvances() {
        XCTAssertEqual(PlanChiffres.abscisses(avances: [8, 4, 8, 8]), [0, 8, 12, 20])
        XCTAssertEqual(PlanChiffres.abscisses(avances: []), [])
    }

    // MARK: - La vue

    private func fenetre(_ vue: NSView, taille: CGSize) -> NSWindow {
        let f = NSWindow(contentRect: CGRect(origin: .zero, size: taille), styleMask: .borderless,
                         backing: .buffered, defer: false)
        f.isReleasedWhenClosed = false
        vue.frame = CGRect(origin: .zero, size: taille)
        f.contentView = vue
        vue.layoutSubtreeIfNeeded()
        return f
    }

    func testUnChiffreQuiChangeRouleEtLesAutresRestentEnPlace() throws {
        let vue = VueChiffresCA(frame: .zero)
        let f = fenetre(vue, taille: CGSize(width: 80, height: 24))
        defer { f.close() }
        vue.poser(texte: "1:23", taille: 13, couleur: .gray, anime: true)
        XCTAssertEqual(vue.nombreDeFentes, 4)
        XCTAssertEqual(vue.roulades, 0, "la première pose n'anime rien")
        let avant = vue.conteneur.sublayers ?? []
        XCTAssertEqual(avant.count, 4)

        vue.poser(texte: "1:24", taille: 13, couleur: .gray, anime: true)
        let pendant = vue.conteneur.sublayers ?? []
        XCTAssertEqual(pendant.count, 5, "quatre chiffres + l'ancien qui s'en va")
        for i in 0..<3 { XCTAssertTrue(avant[i] === pendant[i], "le chiffre \(i) ne change pas : même couche") }
        XCTAssertEqual(vue.roulades, 2, "un entrant, un sortant")

        let entrant = try XCTUnwrap(pendant[4].animation(forKey: "roule.o") as? CABasicAnimation)
        XCTAssertEqual(entrant.duration, Mouvement.Jeton.fondu.duree, accuracy: 1e-9, "même durée que le jeton `fondu`")
        XCTAssertEqual(entrant.fromValue as? Double, 0)
        XCTAssertEqual(entrant.toValue as? Double, 1)
        XCTAssertNotNil(pendant[4].animation(forKey: "roule.y"), "il monte d'en dessous")
        let sortant = try XCTUnwrap(pendant[3].animation(forKey: "roule.o") as? CABasicAnimation)
        XCTAssertEqual(sortant.toValue as? Double, 0)
        XCTAssertEqual(pendant[3].opacity, 0, "le modèle de l'ancien est déjà à zéro : rien ne revient en fin de roulade")
        XCTAssertEqual(pendant[4].opacity, 1)
        for i in 0..<3 { XCTAssertTrue(pendant[i].animationKeys() == nil, "un chiffre fixe n'anime rien") }

        // Quand la roulade est finie, l'ancien chiffre est retiré de l'arbre.
        RunLoop.main.run(until: Date().addingTimeInterval(Mouvement.dureeCA(.fondu) + 0.4))
        XCTAssertEqual(vue.conteneur.sublayers?.count, 4)
        XCTAssertEqual(vue.roulades, 0)
    }

    func testUnChiffreQuiNeChangePasNePoseRien() {
        let vue = VueChiffresCA(frame: .zero)
        let f = fenetre(vue, taille: CGSize(width: 80, height: 24))
        defer { f.close() }
        vue.poser(texte: "1:23", taille: 13, couleur: .gray, anime: true)
        let avant = vue.conteneur.sublayers ?? []
        vue.poser(texte: "1:23", taille: 13, couleur: .gray, anime: true)
        XCTAssertEqual(vue.conteneur.sublayers?.count, 4)
        XCTAssertTrue(zip(avant, vue.conteneur.sublayers ?? []).allSatisfy { $0 === $1 }, "idempotent : SwiftUI rappelle souvent")
        XCTAssertEqual(vue.roulades, 0)
    }

    /// Le BILAN est la preuve des bancs (`FuiteGlyphesTemoinTests`) : le processus ne dessine plus rien, seul ce que l'app
    /// pose sur les couches dit que ça roule. Il compte les valeurs qui changent, les glyphes posés et les couches animées,
    /// jamais un appel idempotent, et ne compte aucune roulade quand rien ne roule.
    func testLeBilanCompteCeQueLaVuePoseEtRouleVraiment() {
        let vue = VueChiffresCA(frame: .zero)
        let f = fenetre(vue, taille: CGSize(width: 80, height: 24))
        defer { f.close() }
        let depart = VueChiffresCA.bilan

        vue.poser(texte: "1:23", taille: 13, couleur: .gray, anime: true)
        XCTAssertEqual(VueChiffresCA.bilan.depuis(depart),
                       .init(changements: 1, glyphesPoses: 4, rouladesJouees: 0), "la première pose : quatre glyphes, aucune roulade")

        vue.poser(texte: "1:24", taille: 13, couleur: .gray, anime: true)
        XCTAssertEqual(VueChiffresCA.bilan.depuis(depart),
                       .init(changements: 2, glyphesPoses: 5, rouladesJouees: 2), "un chiffre change : un glyphe posé, un entrant et un sortant")

        vue.poser(texte: "1:24", taille: 13, couleur: .gray, anime: true)
        XCTAssertEqual(VueChiffresCA.bilan.depuis(depart),
                       .init(changements: 2, glyphesPoses: 5, rouladesJouees: 2), "un appel idempotent ne compte rien")

        vue.poser(texte: "1:25", taille: 13, couleur: .gray, anime: false)
        XCTAssertEqual(VueChiffresCA.bilan.depuis(depart),
                       .init(changements: 3, glyphesPoses: 9, rouladesJouees: 2), "page cachée : tout est reposé, aucune roulade de plus")
    }

    func testUnePageQuOnNeRegardePasChangeSansRouler() {
        let vue = VueChiffresCA(frame: .zero)
        let f = fenetre(vue, taille: CGSize(width: 80, height: 24))
        defer { f.close() }
        vue.poser(texte: "1:23", taille: 13, couleur: .gray, anime: false)
        vue.poser(texte: "1:24", taille: 13, couleur: .gray, anime: false)
        XCTAssertEqual(vue.conteneur.sublayers?.count, 4, "l'ancien chiffre est retiré d'un coup")
        XCTAssertEqual(vue.roulades, 0)
        XCTAssertTrue((vue.conteneur.sublayers ?? []).allSatisfy { $0.animationKeys() == nil })
        XCTAssertEqual(vue.texte, "1:24")
    }

    func testUneVueHorsFenetreNeRouleRien() {
        let vue = VueChiffresCA(frame: CGRect(x: 0, y: 0, width: 80, height: 24))
        vue.poser(texte: "1:23", taille: 13, couleur: .gray, anime: true)
        vue.poser(texte: "1:24", taille: 13, couleur: .gray, anime: true)
        XCTAssertEqual(vue.roulades, 0, "sans fenêtre, rien ne se voit : rien ne tourne")
        XCTAssertEqual(vue.conteneur.sublayers?.count, 4)
    }

    func testUneAutreTailleOuUneAutreEncreRepartDeZeroSansRouler() {
        let vue = VueChiffresCA(frame: .zero)
        let f = fenetre(vue, taille: CGSize(width: 80, height: 24))
        defer { f.close() }
        vue.poser(texte: "1:23", taille: 13, couleur: .gray, anime: true)
        vue.poser(texte: "1:24", taille: 12, couleur: .gray, anime: true)
        XCTAssertEqual(vue.roulades, 0, "le thème ou la taille changent : tout est reposé, rien ne roule")
        XCTAssertEqual(vue.conteneur.sublayers?.count, 4)
    }

    // MARK: - Rendu : la couche montre l'encre du `Text` qu'elle remplace

    private struct Encre {
        let largeur: Int, hauteur: Int
        let alphas: [UInt8]
        var masse: Double { alphas.reduce(0) { $0 + Double($1) } / 255 }
        /// Boîte de l'encre (alpha > 25 %) : minX, minY, maxX, maxY en pixels, ligne 0 = haut.
        var boite: (Int, Int, Int, Int)? {
            var x0 = Int.max, y0 = Int.max, x1 = -1, y1 = -1
            for y in 0..<hauteur { for x in 0..<largeur where alphas[y * largeur + x] > 64 {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            } }
            return x1 < 0 ? nil : (x0, y0, x1, y1)
        }
    }

    private func encre(de image: CGImage, sur largeur: Int, _ hauteur: Int) -> Encre {
        let ctx = CGContext(data: nil, width: largeur, height: hauteur, bitsPerComponent: 8, bytesPerRow: largeur * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: CGFloat(hauteur - image.height), width: CGFloat(image.width), height: CGFloat(image.height)))
        return lire(ctx)
    }

    private func lire(_ ctx: CGContext) -> Encre {
        let l = ctx.width, h = ctx.height
        let p = ctx.data!.bindMemory(to: UInt8.self, capacity: l * h * 4)
        return Encre(largeur: l, hauteur: h, alphas: (0..<(l * h)).map { p[$0 * 4 + 3] })
    }

    func testLesChiffresCoreAnimationOntLEncreDuTextSwiftUI() throws {
        let echelle: CGFloat = 2
        let (l, h) = (160, 48)
        // Référence : le Text SwiftUI de la forme sans Core Animation, photographié.
        let ref = try XCTUnwrap(PhotoVue.photographier(
            Text(verbatim: "1:23").font(Typo.sans(13)).foregroundStyle(Color.black), echelle: echelle))
        let attendu = encre(de: ref.image, sur: l, h)

        // Couches : la vue, posée dans une fenêtre à 2x, rendue à 2x.
        let vue = VueChiffresCA(frame: .zero)
        let f = fenetre(vue, taille: CGSize(width: 80, height: 24))
        defer { f.close() }
        vue.poser(texte: "1:23", taille: 13, couleur: .black, anime: false)
        let ctx = CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: l * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: echelle, y: echelle)
        vue.layer!.render(in: ctx)
        let obtenu = lire(ctx)

        let ba = try XCTUnwrap(attendu.boite), bo = try XCTUnwrap(obtenu.boite)
        // Les glyphes sont photographiés à la définition de la fenêtre de test (jusqu'à 2x) : au plus 2 px d'écart sur la boîte.
        XCTAssertLessThanOrEqual(abs(ba.0 - bo.0), 3, "bord gauche de l'encre \(ba) / \(bo)")
        XCTAssertLessThanOrEqual(abs(ba.2 - bo.2), 3, "bord droit de l'encre \(ba) / \(bo)")
        XCTAssertLessThanOrEqual(abs(ba.1 - bo.1), 3, "haut de l'encre \(ba) / \(bo)")
        XCTAssertLessThanOrEqual(abs(ba.3 - bo.3), 3, "bas de l'encre \(ba) / \(bo)")
        XCTAssertEqual(obtenu.masse / attendu.masse, 1, accuracy: 0.12, "même masse d'encre")
    }
}
