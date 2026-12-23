import XCTest
import SwiftUI
import AppKit
@testable import AtelierDashboard

// Le chiffre d'une lampe à remplissage reste LISIBLE quel que soit le niveau (relecture du 23/11 : à 35, 45 et 55 % le bord
// lumineux du remplissage passe juste sous les chiffres, les touche ou les traverse).
//
// La preuve est sur les PIXELS, pas sur une constante : la tuile est rendue en vrai (`ImageRenderer`), les LETTRES sont isolées
// par un second rendu du texte seul sur fond transparent (leur masque), puis on mesure, autour de chaque lettre, ce que
// l'encre a derrière elle (le fond de la tuile, le remplissage, le liseré) : le rapport de contraste WCAG le plus faible du
// pourtour doit tenir.
//
// Le REMPLISSAGE EST UNIFORME (retour du 23/11 : un rectangle de la couleur de la surface derrière le texte mangeait la moitié
// gauche du niveau). Seul le liseré s'interrompt sous le texte. Un TÉMOIN le dit en pixels : sous le bloc de texte, aucune
// zone n'est plus claire (thème clair) ou plus sombre (thème sombre) que le remplissage au même niveau, à 3 % près. Et deux
// détecteurs montrent que ce témoin n'est pas aveugle (un pavé de la couleur de la surface le fait crier).
//
// Fictif de bout en bout : une lampe inventée, aucune requête, aucun plugin.
@MainActor
final class ContrasteLampesRemplissageTests: XCTestCase {

    private let echelle: CGFloat = 2

    private struct Pixels {
        let l: Int, h: Int
        let rgba: [UInt8]
        func pixel(_ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double, a: Double) {
            let i = 4 * (y * l + x)
            return (Double(rgba[i]) / 255, Double(rgba[i + 1]) / 255, Double(rgba[i + 2]) / 255, Double(rgba[i + 3]) / 255)
        }
    }

    private func rendre<V: View>(_ vue: V, taille: CGSize, sombre: Bool) throws -> Pixels {
        let r = ImageRenderer(content: vue.environment(\.colorScheme, sombre ? .dark : .light)
            .frame(width: taille.width, height: taille.height))
        r.scale = echelle
        let image = try XCTUnwrap(r.cgImage, "rendu impossible")
        let l = image.width, h = image.height
        var donnees = [UInt8](repeating: 0, count: l * h * 4)
        let espace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ok = donnees.withUnsafeMutableBytes { tampon -> Bool in
            guard let c = CGContext(data: tampon.baseAddress, width: l, height: h, bitsPerComponent: 8, bytesPerRow: 4 * l,
                                    space: espace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: l, height: h))
            return true
        }
        XCTAssertTrue(ok)
        return Pixels(l: l, h: h, rgba: donnees)
    }

    private func rvb(_ c: Color) -> (r: Double, g: Double, b: Double) {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .black
        return (Double(n.redComponent), Double(n.greenComponent), Double(n.blueComponent))
    }

    private func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    private func rapport(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    /// Le pire contraste, autour des lettres de l'encre `encre`, entre elle et ce qu'il y a derrière.
    private struct Mesure { var pire = Double.infinity; var points = 0 }

    private let tuile = CGSize(width: 216, height: 137)

    private func lampe(_ p: Palette, niveau: Double, teinte: TeinteLampe) -> DessinLampeRemplissage {
        DessinLampeRemplissage(p: p, taille: tuile, nom: "Tête de lit", lieu: "Chambre", niveau: niveau, allume: true, teinte: teinte)
    }

    /// Les lettres seules : même géométrie que `SurfaceTuile` (marge, coin haut gauche), fond transparent.
    private func lettresSeules(_ d: DessinLampeRemplissage, sombre: Bool) throws -> Pixels {
        try rendre(d.contenuTuile.padding(MesuresTuile.marge).frame(width: tuile.width, height: tuile.height, alignment: .topLeading),
                   taille: tuile, sombre: sombre)
    }

    private func mesurer(p: Palette, sombre: Bool, niveau: Double, teinte: TeinteLampe, encre: Color,
                         autre: Color) throws -> Mesure {
        let t = tuile
        let d = lampe(p, niveau: niveau, teinte: teinte)
        let complet = try rendre(d, taille: t, sombre: sombre)
        let masque = try lettresSeules(d, sombre: sombre)
        XCTAssertEqual(masque.l, complet.l)

        let moi = rvb(encre), lui = rvb(autre)
        func proche(_ c: (r: Double, g: Double, b: Double, a: Double), de k: (r: Double, g: Double, b: Double)) -> Double {
            // Le masque est prémultiplié : on le ramène à la couleur franche avant de comparer.
            let a = max(c.a, 0.0001)
            return abs(c.r / a - k.r) + abs(c.g / a - k.g) + abs(c.b / a - k.b)
        }
        // Le pied de la tuile seulement : l'ampoule du haut n'est pas du texte.
        let yMin = Int((t.height - 74) * echelle)
        var coeur = [Bool](repeating: false, count: masque.l * masque.h)
        var vide = [Bool](repeating: false, count: masque.l * masque.h)
        for y in 0..<masque.h {
            for x in 0..<masque.l {
                let m = masque.pixel(x, y)
                vide[y * masque.l + x] = m.a < 0.004
                guard y >= yMin, m.a > 0.92 else { continue }
                // Les lettres de CETTE encre, pas de l'autre (le nom et le chiffre contre la pièce en gris).
                if proche(m, de: moi) < proche(m, de: lui) { coeur[y * masque.l + x] = true }
            }
        }
        var mesure = Mesure()
        var vus = Set<Int>()
        let rayonMin = 3, rayonMax = 5
        let lumEncre = luminance(moi.r, moi.g, moi.b)
        for y in yMin..<masque.h {
            for x in 0..<masque.l where coeur[y * masque.l + x] {
                for dy in -rayonMax...rayonMax {
                    for dx in -rayonMax...rayonMax where max(abs(dx), abs(dy)) >= rayonMin {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, ny >= yMin, nx < masque.l, ny < masque.h else { continue }
                        let k = ny * masque.l + nx
                        guard vide[k], !vus.contains(k) else { continue }
                        vus.insert(k)
                        let c = complet.pixel(nx, ny)
                        guard c.a > 0.99 else { continue }
                        mesure.pire = min(mesure.pire, rapport(lumEncre, luminance(c.r, c.g, c.b)))
                        mesure.points += 1
                    }
                }
            }
        }
        return mesure
    }

    func testLeTexteGardeSonContrasteQuelQueSoitLeNiveau() throws {
        Fonts.register()
        var lignes = ["contraste le plus faible autour des lettres, remplissage uniforme et liseré interrompu (rapport WCAG ; plus haut = plus lisible)",
                      "thème    niveau   encre principale   encre secondaire"]
        // AA dans les DEUX thèmes, sans exception, par la MÊME règle (retour du 23/11 : « Salon » se lisait mal sur le Plafonnier en
        // sombre ; la règle vaut aussi en clair) : 4,5 pour le chiffre et le nom, 3,0 pour la pièce en gris. Le haut du
        // remplissage est la teinte à l'opacité la plus forte qui les tient (`RemplissageLampe.opaciteHautRetenue`) ; les
        // teintes d'essai comptent des teintes PÂLES (blanc, jaune, bleu clair), vives (vert) et vives ET sombres (magenta), celles
        // qui font échouer un remplissage à opacité fixe, en sombre pour les pâles, en clair pour le magenta.
        var pire: [Bool: Double] = [true: .infinity, false: .infinity], pireSecondaire = pire
        var oupire: [Bool: String] = [:]
        for sombre in [true, false] {
            let p: Palette = sombre ? .night : .day
            for teinte in teintesDEssai {
                for niveau in stride(from: 15, through: 100, by: 5) {
                    let n = Double(niveau)
                    let principale = try mesurer(p: p, sombre: sombre, niveau: n, teinte: teinte, encre: p.text, autre: p.textMuted)
                    let secondaire = try mesurer(p: p, sombre: sombre, niveau: n, teinte: teinte, encre: p.textMuted, autre: p.text)
                    XCTAssertGreaterThan(principale.points, 100, "le pourtour des lettres n'a pas été trouvé (niveau \(niveau))")
                    if principale.pire < pire[sombre]! {
                        pire[sombre] = principale.pire
                        oupire[sombre] = String(format: "%d %%, teinte %.2f/%.2f/%.2f", niveau, teinte.rouge, teinte.vert, teinte.bleu)
                    }
                    pireSecondaire[sombre] = min(pireSecondaire[sombre]!, secondaire.pire)
                    if [35, 45, 55].contains(niveau) {
                        lignes.append(String(format: "%@  %3d %%  teinte %3.0f/%3.0f/%3.0f     %5.2f              %5.2f",
                                             sombre ? "sombre" : "clair ", niveau, teinte.rouge * 255, teinte.vert * 255,
                                             teinte.bleu * 255, principale.pire, secondaire.pire))
                    }
                }
            }
        }
        for sombre in [false, true] {
            lignes.append(String(format: "pire cas thème %@, tous niveaux, toutes teintes d'essai : encre principale %.2f (%@), encre secondaire %.2f",
                                 sombre ? "sombre" : "clair", pire[sombre]!, oupire[sombre] ?? "?", pireSecondaire[sombre]!))
        }
        print(lignes.joined(separator: "\n"))
        ecrire(lignes, "contraste-lampes.txt")
        for sombre in [false, true] {
            let theme = sombre ? "sombre" : "clair"
            XCTAssertGreaterThanOrEqual(pire[sombre]!, RemplissageLampe.contrastePrincipal,
                                        "thème \(theme) : le chiffre et le nom doivent tenir le contraste AA sur la zone remplie")
            XCTAssertGreaterThanOrEqual(pireSecondaire[sombre]!, RemplissageLampe.contrasteSecondaire,
                                        "thème \(theme) : la pièce, en gris, doit tenir 3,0:1 sur la zone remplie")
        }
    }

    /// La VUE peint le haut du dégradé comme le PLAN le calcule, dans les deux thèmes : la teinte (saturée en sombre) à l'opacité
    /// qui tient AA. Sans ce lien un plan juste et une vue qui l'ignore passeraient chacun leurs tests.
    func testLeHautDuDegradeEstCeluiDuPlan() throws {
        for sombre in [true, false] {
            let p: Palette = sombre ? .night : .day
            func teinteDe(_ c: Color) -> TeinteLampe { let s = rvb(c); return TeinteLampe(rouge: s.r, vert: s.g, bleu: s.b) }
            let surface = teinteDe(p.surface)
            for teinte in teintesDEssai {
                let haute = RemplissageLampe.teinteHaut(teinte, claire: !sombre)
                let a = RemplissageLampe.opaciteHautRetenue(
                    teinte: haute, surface: surface, encrePrincipale: RemplissageLampe.luminance(teinteDe(p.text)),
                    encreSecondaire: RemplissageLampe.luminance(teinteDe(p.textMuted)), claire: !sombre)
                let attendu = surface.melange(vers: haute, a)
                let px = try remplissageSeul(p, niveau: 100, teinte: teinte, sombre: sombre)
                // Une rangée sous le bord haut, au milieu : loin des coins arrondis, le dégradé n'a pas encore bougé.
                let c = px.pixel(px.l / 2, 3)
                let nom = String(format: "%@, teinte %.2f/%.2f/%.2f", sombre ? "sombre" : "clair", teinte.rouge, teinte.vert, teinte.bleu)
                XCTAssertEqual(c.r, attendu.rouge, accuracy: 0.02, "rouge du haut du dégradé, \(nom)")
                XCTAssertEqual(c.g, attendu.vert, accuracy: 0.02, "vert du haut du dégradé, \(nom)")
                XCTAssertEqual(c.b, attendu.bleu, accuracy: 0.02, "bleu du haut du dégradé, \(nom)")
            }
        }
    }

    /// TÉMOIN (retour du 23/11) : en clair, une teinte qui tient déjà ne bouge PAS d'un pixel. Le remplissage rendu est comparé, pixel
    /// pour pixel et sans tolérance, à celui que peignait la vue AVANT la règle (la teinte brute à 0,50 en haut, 0,14 au pied :
    /// des littéraux, volontairement, pour qu'un changement des constantes ne déplace pas la référence). Le magenta, lui, doit
    /// avoir changé : sinon le témoin ne verrait rien.
    func testEnClairUneTeinteQuiTientNeBougePasDUnPixel() throws {
        let p = Palette.day
        let t = tuile
        var changees: [String] = []
        for teinte in teintesDEssai {
            var identique = true
            for niveau in [25.0, 45.0, 65.0, 100.0] {
                let h = t.height * CGFloat(niveau / 100)
                let avant = try rendre(SurfaceTuile(p: p, taille: t) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        LinearGradient(colors: [teinte.couleur.opacity(0.50), teinte.couleur.opacity(0.14)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: h)
                            .opacity(Double(min(1, h / 2)))
                    }
                    .frame(width: t.width, height: t.height)
                } contenu: { Color.clear }, taille: t, sombre: false)
                let apres = try remplissageSeul(p, niveau: niveau, teinte: teinte, sombre: false)
                if avant.rgba != apres.rgba { identique = false }
            }
            if !identique { changees.append(String(format: "%.0f/%.0f/%.0f", teinte.rouge * 255, teinte.vert * 255, teinte.bleu * 255)) }
        }
        XCTAssertEqual(changees, ["230/51/179"], "seul le magenta, trop vif pour tenir AA au plafond, a changé de rendu en clair : \(changees)")
    }

    /// Les teintes d'essai, dans les DEUX thèmes : or, orange, blanc, bleu clair, jaune pâle, vert vif, magenta 230/51/179.
    private var teintesDEssai: [TeinteLampe] {
        [LampeCouleur.teinte(.rgb(255, 214, 160)), LampeCouleur.teinte(.rgb(255, 150, 90)),
         LampeCouleur.teinte(.rgb(255, 255, 255)), LampeCouleur.teinte(.rgb(180, 217, 255)),
         LampeCouleur.teinte(.rgb(255, 255, 153)), LampeCouleur.teinte(.rgb(77, 255, 102)),
         LampeCouleur.teinte(.rgb(230, 51, 179))]
    }

    private func ecrire(_ lignes: [String], _ nom: String) {
        guard let dossier = ProcessInfo.processInfo.environment["CONTRASTE_LAMPES_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dossier, withIntermediateDirectories: true)
        try? (lignes.joined(separator: "\n") + "\n").write(toFile: dossier + "/" + nom, atomically: true, encoding: .utf8)
    }

    // MARK: Le remplissage reste uniforme sous le texte

    /// Le remplissage SEUL au même niveau : la surface et le dégradé, sans liseré, sans texte. La référence du témoin.
    private func remplissageSeul(_ p: Palette, niveau: Double, teinte: TeinteLampe, sombre: Bool) throws -> Pixels {
        let t = tuile
        return try rendre(SurfaceTuile(p: p, taille: t) {
            RemplissageLumineux(p: p, teinte: teinte, niveau: niveau, taille: t, lisere: false)
        } contenu: { Color.clear }, taille: t, sombre: sombre)
    }

    /// Le tuile telle qu'elle serait SANS découpe du liseré (le liseré entier, par-dessus le remplissage, sous le texte).
    private func lisereEntier(_ p: Palette, niveau: Double, teinte: TeinteLampe, sombre: Bool) throws -> Pixels {
        let d = lampe(p, niveau: niveau, teinte: teinte)
        let t = tuile
        return try rendre(SurfaceTuile(p: p, taille: t) {
            RemplissageLumineux(p: p, teinte: teinte, niveau: niveau, taille: t)
        } contenu: { d.contenuTuile }, taille: t, sombre: sombre)
    }

    /// La luminosité d'un pixel rendu (luma Rec. 709 des valeurs sRGB codées, 0 à 1) : ce que l'œil range en « plus clair » ou
    /// « plus sombre », sans passer par le rapport de contraste.
    private func luma(_ c: (r: Double, g: Double, b: Double, a: Double)) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }

    /// Le cadre des lettres du pied de tuile (pixels), grossi de `marge` points : la zone sous le texte.
    private func zoneDuTexte(_ lettres: Pixels, marge: CGFloat) -> (x0: Int, x1: Int, y0: Int, y1: Int) {
        let yMin = Int((tuile.height - 74) * echelle)
        var x0 = lettres.l, x1 = 0, y0 = lettres.h, y1 = 0
        for y in yMin..<lettres.h {
            for x in 0..<lettres.l where lettres.pixel(x, y).a > 0.004 {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        let m = Int(marge * echelle)
        return (max(x0 - m, 0), min(x1 + m, lettres.l - 1), max(y0 - m, 0), min(y1 + m, lettres.h - 1))
    }

    private struct Ecart { var plusClair = 0.0, plusSombre = 0.0, points = 0 }

    /// L'écart de luminosité de `rendue` à `reference`, sous le texte, hors des pixels que les lettres touchent : combien
    /// de plus clair, combien de plus sombre au pire.
    private func ecart(_ rendue: Pixels, _ reference: Pixels, lettres: Pixels, marge: CGFloat) -> Ecart {
        let z = zoneDuTexte(lettres, marge: marge)
        var e = Ecart()
        for y in z.y0...z.y1 {
            for x in z.x0...z.x1 where lettres.pixel(x, y).a < 0.004 {
                let a = rendue.pixel(x, y), b = reference.pixel(x, y)
                guard a.a > 0.99, b.a > 0.99 else { continue }
                let d = luma(a) - luma(b)
                e.plusClair = max(e.plusClair, d)
                e.plusSombre = max(e.plusSombre, -d)
                e.points += 1
            }
        }
        return e
    }

    /// Le TÉMOIN (retour du 23/11) : sous le bloc de texte, aucune zone n'est plus claire (thème clair) ou plus sombre (thème sombre)
    /// que le remplissage au même niveau, à 3 % près de l'échelle de luminosité. Un pavé de la couleur de la surface (le
    /// halo refusé) est plus clair que le remplissage en clair, plus sombre en sombre : il fait crier ce test.
    func testSousLeTexteLeRemplissageResteUniforme() throws {
        Fonts.register()
        var lignes = ["écart de luminosité sous le bloc de texte, tuile rendue contre remplissage seul (échelle 0 à 1 ; tolérance 0,03)",
                      "thème    niveau   plus clair   plus sombre   pixels"]
        var pireClair = 0.0, pireSombre = 0.0
        for sombre in [true, false] {
            let p: Palette = sombre ? .night : .day
            for teinte in [LampeCouleur.teinte(.rgb(255, 214, 160)), LampeCouleur.teinte(.rgb(255, 150, 90))] {
                for niveau in stride(from: 15, through: 100, by: 5) {
                    let n = Double(niveau)
                    let d = lampe(p, niveau: n, teinte: teinte)
                    let rendue = try rendre(d, taille: tuile, sombre: sombre)
                    let e = ecart(rendue, try remplissageSeul(p, niveau: n, teinte: teinte, sombre: sombre),
                                  lettres: try lettresSeules(d, sombre: sombre), marge: 3)
                    XCTAssertGreaterThan(e.points, 1_000, "la zone sous le texte n'a pas été trouvée (niveau \(niveau))")
                    // Le sens qui compte : pas plus clair en clair, pas plus sombre en sombre.
                    if sombre { pireSombre = max(pireSombre, e.plusSombre) } else { pireClair = max(pireClair, e.plusClair) }
                    if [35, 45, 55].contains(niveau) {
                        lignes.append(String(format: "%@  %3d %%     %6.4f       %6.4f      %d", sombre ? "sombre" : "clair ", niveau,
                                             e.plusClair, e.plusSombre, e.points))
                    }
                }
            }
        }
        lignes.append(String(format: "pire cas : en clair, plus clair de %.4f ; en sombre, plus sombre de %.4f", pireClair, pireSombre))
        print(lignes.joined(separator: "\n"))
        ecrire(lignes, "uniformite-lampes.txt")
        XCTAssertLessThanOrEqual(pireClair, 0.03, "thème clair : une zone sous le texte est plus claire que le remplissage")
        XCTAssertLessThanOrEqual(pireSombre, 0.03, "thème sombre : une zone sous le texte est plus sombre que le remplissage")
    }

    /// Le témoin n'est pas aveugle : un pavé de la couleur de la surface derrière le texte (ce qui a été refusé) le fait crier.
    func testLeTemoinVoitUnPaveDeLaCouleurDeLaSurface() throws {
        Fonts.register()
        let teinte = LampeCouleur.teinte(.rgb(255, 214, 160))
        for sombre in [true, false] {
            let p: Palette = sombre ? .night : .day
            let n = 45.0
            let d = lampe(p, niveau: n, teinte: teinte)
            let t = tuile
            let pave = try rendre(SurfaceTuile(p: p, taille: t) {
                RemplissageLumineux(p: p, teinte: teinte, niveau: n, taille: t)
            } contenu: {
                d.contenuTuile.background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(p.surface.opacity(0.74))
                        .padding(EdgeInsets(top: -2, leading: -16, bottom: -12, trailing: -30)).blur(radius: 10)
                }
            }, taille: tuile, sombre: sombre)
            let e = ecart(pave, try remplissageSeul(p, niveau: n, teinte: teinte, sombre: sombre),
                          lettres: try lettresSeules(d, sombre: sombre), marge: 3)
            if sombre { XCTAssertGreaterThan(e.plusSombre, 0.03, "un pavé de la surface doit assombrir la zone en thème sombre") }
            else { XCTAssertGreaterThan(e.plusClair, 0.03, "un pavé de la surface doit éclaircir la zone en thème clair") }
        }
    }

    // MARK: Le liseré s'interrompt sous le texte, et nulle part ailleurs

    /// Sous le texte le liseré a disparu : la tuile est celle du remplissage seul, à 3 % près, dans les deux sens. Le même
    /// test sur la tuile à liseré ENTIER le voit (contrôle positif), à au moins un des niveaux où le bord croise le texte.
    func testLeLisereSInterrompSousLeTexte() throws {
        Fonts.register()
        let teinte = LampeCouleur.teinte(.rgb(255, 150, 90))
        var lignes = ["écart de luminosité sous le texte, liseré interrompu contre liseré entier (tolérance 0,03)",
                      "thème    niveau   interrompu   entier"]
        for sombre in [true, false] {
            let p: Palette = sombre ? .night : .day
            var vuEntier = 0.0
            for niveau in stride(from: 25, through: 75, by: 5) {
                let n = Double(niveau)
                let d = lampe(p, niveau: n, teinte: teinte)
                let lettres = try lettresSeules(d, sombre: sombre)
                let ref = try remplissageSeul(p, niveau: n, teinte: teinte, sombre: sombre)
                let coupe = ecart(try rendre(d, taille: tuile, sombre: sombre), ref, lettres: lettres, marge: 3)
                let entier = ecart(try lisereEntier(p, niveau: n, teinte: teinte, sombre: sombre), ref, lettres: lettres, marge: 3)
                let cp = max(coupe.plusClair, coupe.plusSombre), en = max(entier.plusClair, entier.plusSombre)
                vuEntier = max(vuEntier, en)
                lignes.append(String(format: "%@  %3d %%     %6.4f       %6.4f", sombre ? "sombre" : "clair ", niveau, cp, en))
                XCTAssertLessThanOrEqual(cp, 0.03, "\(sombre ? "sombre" : "clair") \(niveau) % : le liseré passe encore sous le texte")
            }
            XCTAssertGreaterThan(vuEntier, 0.03, "\(sombre ? "sombre" : "clair") : le détecteur ne voit pas un liseré entier sous le texte")
        }
        print(lignes.joined(separator: "\n"))
        ecrire(lignes, "lisere-interrompu.txt")
    }

    /// Ailleurs le liseré est INTACT : à droite du bloc de texte (au-delà de la découpe et de son fondu) la tuile est celle du
    /// liseré entier, pixel pour pixel (à 1 % près).
    func testLeLisereResteIntactADroiteDuTexte() throws {
        Fonts.register()
        let teinte = LampeCouleur.teinte(.rgb(255, 150, 90))
        for sombre in [true, false] {
            let p: Palette = sombre ? .night : .day
            for niveau in [35, 45, 55] {
                let n = Double(niveau)
                let d = lampe(p, niveau: n, teinte: teinte)
                let z = zoneDuTexte(try lettresSeules(d, sombre: sombre), marge: 0)
                let coupe = try rendre(d, taille: tuile, sombre: sombre)
                let entier = try lisereEntier(p, niveau: n, teinte: teinte, sombre: sombre)
                // Au-delà de la découpe (8 pt à droite du bloc) et de son fondu (2 x 5 pt), avec 6 pt de sécurité.
                let x0 = z.x1 + Int((RemplissageLampe.decoupeDebordDroite + 2 * RemplissageLampe.decoupeFondu + 6) * echelle)
                XCTAssertLessThan(x0, coupe.l - 20, "il doit rester de la place à droite du texte")
                var pire = 0.0
                for y in 0..<coupe.h {
                    for x in x0..<coupe.l {
                        pire = max(pire, abs(luma(coupe.pixel(x, y)) - luma(entier.pixel(x, y))))
                    }
                }
                XCTAssertLessThanOrEqual(pire, 0.01, "\(sombre ? "sombre" : "clair") \(niveau) % : le liseré a bougé à droite du texte")
            }
        }
    }
}
