import XCTest
import SwiftUI
import AppKit
@testable import AtelierDashboard

/// Les jetons de la fenêtre des Réglages (PLAN §1.10, D-R1 à D-R3) : la correspondance avec la `Palette`, et le contraste de
/// l'ambre (le seul jeton que la planche ne peut pas lire tel quel dans un thème : le contrat d'un thème ne juge pas `alerte`).
@MainActor
final class JetonsReglagesTests: XCTestCase {
    private func c(_ hex: String) -> Color { Color(hex: hex) }

    // MARK: Correspondance avec la palette

    func testLesJetonsLisentLaPaletteDuThemeEnServiceEnClairEtEnSombre() {
        for schema in [ColorScheme.light, .dark] {
            let j = JetonsReglages(schema)
            let p = schema == .dark ? Palette.night : Palette.day
            XCTAssertEqual(j.palette.bg.srgb.r, p.bg.srgb.r, accuracy: 1e-9)
            XCTAssertEqual(j.fond.srgb.g, p.bg.srgb.g, accuracy: 1e-9)
            XCTAssertEqual(j.carte.srgb.b, p.surface.srgb.b, accuracy: 1e-9)
            XCTAssertEqual(j.rail.srgb.r, p.surfaceDeep.srgb.r, accuracy: 1e-9)
            XCTAssertEqual(j.accent.srgb.r, p.accent.srgb.r, accuracy: 1e-9)
            XCTAssertEqual(j.mousse.srgb.g, p.moss.srgb.g, accuracy: 1e-9)
        }
    }

    func testLaPaletteDeLAtelierEstCelleDeLaPlanche() {
        // Les valeurs de la planche v3 (clair puis sombre) : si l'Atelier bouge, la planche est à rouvrir avec son auteur.
        let clair = JetonsReglages(.light), sombre = JetonsReglages(.dark)
        for (lu, attendu) in [(clair.fond, "#f6f1ea"), (clair.carte, "#fffdfa"), (clair.rail, "#ece3d7"), (clair.texte, "#26201a"),
                              (clair.muet, "#6b6460"), (clair.discret, "#a39a8e"), (clair.accent, "#D84D2B"), (clair.mousse, "#5C7A4F"),
                              (sombre.fond, "#14110d"), (sombre.carte, "#1e1914"), (sombre.rail, "#2a231b"), (sombre.texte, "#f3ede4"),
                              (sombre.muet, "#b3a895"), (sombre.discret, "#7d7163"), (sombre.accent, "#E86A47"), (sombre.mousse, "#8BA06A")] {
            let (a, b) = (lu.srgb, c(attendu).srgb)
            XCTAssertEqual(a.r, b.r, accuracy: 1.0 / 255, "\(attendu)")
            XCTAssertEqual(a.g, b.g, accuracy: 1.0 / 255, "\(attendu)")
            XCTAssertEqual(a.b, b.b, accuracy: 1.0 / 255, "\(attendu)")
        }
    }

    func testLesDeuxOmbresDeLaPlancheSontLesMemesEnClairEtEnSombre() {
        for schema in [ColorScheme.light, .dark] {
            let o = JetonsReglages(schema).ombres
            XCTAssertEqual(o.count, 2)
            // 0 10px 30px : flou 30 = rayon 15 ; 0 1px 2px : flou 2 = rayon 1.
            XCTAssertEqual(o[0].rayon, 15); XCTAssertEqual(o[0].y, 10)
            XCTAssertEqual(o[1].rayon, 1); XCTAssertEqual(o[1].y, 1)
        }
    }

    // MARK: L'ambre

    func testLAmbreDeLAtelierTientLePlancherAASurLaCarteEtSurLAvis() {
        for schema in [ColorScheme.light, .dark] {
            let j = JetonsReglages(schema)
            let avis = j.carte.entre(j.palette.gold, JetonsReglages.opaciteAmbreDoux(estClair: j.palette.estClair))
            XCTAssertGreaterThanOrEqual(JetonsReglages.contraste(j.ambre, j.carte), 4.5, "\(schema) sur la carte")
            XCTAssertGreaterThanOrEqual(JetonsReglages.contraste(j.ambre, avis), 4.5, "\(schema) sur l'avis")
        }
    }

    func testLAmbreClairResteProcheDeCeluiDeLaPlanche() {
        // La planche : 9A6A14 en clair. Dérivé du thème, il ne s'en éloigne pas de plus de 0,08 par composante : l'ambre lisible
        // est celui de la planche, pas un brun quelconque. Il est un peu plus profond qu'elle PAR CONSTRUCTION : 9A6A14 tient
        // 4,65:1 sur la carte mais 4,07:1 sur le fond d'avis (l'ambre doux), et l'ambre des Réglages tient 4,5:1 aux deux endroits.
        let lu = JetonsReglages(.light).ambre.srgb, planche = c("#9A6A14").srgb
        XCTAssertEqual(lu.r, planche.r, accuracy: 0.08)
        XCTAssertEqual(lu.g, planche.g, accuracy: 0.08)
        XCTAssertEqual(lu.b, planche.b, accuracy: 0.08)
    }

    func testUnOrIllisibleDUnThemeNeRendPasLesReglagesIllisibles() {
        // Un thème dont l'`alerte` est un jaune pâle sur une surface claire, ou un brun sombre sur une surface sombre : le contrat
        // du thème ne juge pas ce jeton. L'ambre se rapproche de l'encre jusqu'à se lire.
        let cas: [(gold: String, texte: String, carte: String)] = [
            ("#FFE680", "#1a1a1a", "#ffffff"), ("#F2F2A0", "#222222", "#fbfbf6"),
            ("#3A2A00", "#f0f0f0", "#101010"), ("#222200", "#ffffff", "#0b0b0b"),
        ]
        for k in cas {
            let (gold, texte, carte) = (c(k.gold), c(k.texte), c(k.carte))
            let doux = 0.14
            let ambre = JetonsReglages.ambreLisible(gold: gold, texte: texte, carte: carte, doux: doux, depart: 0.3)
            XCTAssertGreaterThanOrEqual(JetonsReglages.contraste(ambre, carte), 4.5, "\(k)")
            XCTAssertGreaterThanOrEqual(JetonsReglages.contraste(ambre, carte.entre(gold, doux)), 4.5, "\(k)")
        }
    }

    func testQuandMemeLEncreNeSeLitPasSurLAvisLAmbreEstLEncreJamaisLOr() {
        // Le pire cas : une encre qui tient 4,5:1 sur la carte (tout ce que le contrat du thème juge) mais pas sur le fond d'avis.
        // Aucun mélange ne tient aux deux endroits ; l'ambre est alors l'encre, ce qui se lit le mieux, jamais l'or de départ.
        let (gold, texte, carte) = (c("#E0A000"), c("#707070"), c("#ffffff"))
        XCTAssertGreaterThanOrEqual(JetonsReglages.contraste(texte, carte), 4.5, "témoin : l'encre passe le contrat du thème")
        XCTAssertLessThan(JetonsReglages.contraste(texte, carte.entre(gold, 0.14)), 4.5, "témoin : mais pas sur l'avis")
        let (a, t) = (JetonsReglages.ambreLisible(gold: gold, texte: texte, carte: carte, doux: 0.14, depart: 0.3).srgb, texte.srgb)
        XCTAssertEqual(a.r, t.r, accuracy: 1e-9); XCTAssertEqual(a.g, t.g, accuracy: 1e-9); XCTAssertEqual(a.b, t.b, accuracy: 1e-9)
    }

    func testEnClairLAmbrePorteToujoursLaPartDEncreDeLaPlanche() {
        // Un thème clair dont l'or se lit DÉJÀ (un brun profond) : l'ambre des Réglages garde la part d'encre que la planche pose
        // en clair (30 %), il ne reprend pas l'or pur. Avec l'Atelier, l'or ne se lit qu'à 35 % d'encre : le départ ne s'y voit
        // pas, d'où ce thème témoin.
        let d = Palette.day, or = c("#7A5200")
        let p = Palette(bg: d.bg, surface: d.surface, surfaceDeep: d.surfaceDeep, text: d.text, textMuted: d.textMuted,
                        textDim: d.textDim, accent: d.accent, moss: d.moss, gold: or, danger: d.danger, trait: d.trait,
                        ombre: d.ombre, estClair: true)
        let avis = p.surface.entre(or, JetonsReglages.opaciteAmbreDoux(estClair: true))
        XCTAssertGreaterThanOrEqual(JetonsReglages.contraste(or, p.surface), 4.5, "témoin : l'or seul se lit sur la carte")
        XCTAssertGreaterThanOrEqual(JetonsReglages.contraste(or, avis), 4.5, "témoin : et sur l'avis")
        let (a, attendu) = (JetonsReglages(palette: p).ambre.srgb, or.entre(p.text, 0.30).srgb)
        XCTAssertEqual(a.r, attendu.r, accuracy: 1e-9); XCTAssertEqual(a.g, attendu.g, accuracy: 1e-9)
        XCTAssertEqual(a.b, attendu.b, accuracy: 1e-9)
    }

    func testLesFondsDouxOntLesOpacitesDeLaPlanche() {
        // La planche : accent doux 10 % en clair, 14 % en sombre ; ambre doux 14 % en clair, 13 % en sombre.
        XCTAssertEqual(JetonsReglages.opaciteAmbreDoux(estClair: true), 0.14)
        XCTAssertEqual(JetonsReglages.opaciteAmbreDoux(estClair: false), 0.13)
        for (schema, accent, ambre) in [(ColorScheme.light, 0.10, 0.14), (.dark, 0.14, 0.13)] {
            let j = JetonsReglages(schema)
            XCTAssertEqual(NSColor(j.accentDoux).alphaComponent, accent, accuracy: 1e-6, "\(schema)")
            XCTAssertEqual(NSColor(j.ambreDoux).alphaComponent, ambre, accuracy: 1e-6, "\(schema)")
        }
    }

    func testUnAmbreDejaLisibleNEstPasAssombri() {
        // Sombre de l'Atelier : D6A93F sur 1e1914 est déjà au-dessus du plancher, départ 0 : on garde l'or du thème.
        let j = JetonsReglages(.dark)
        let (a, g) = (j.ambre.srgb, j.palette.gold.srgb)
        XCTAssertEqual(a.r, g.r, accuracy: 1e-9); XCTAssertEqual(a.g, g.g, accuracy: 1e-9); XCTAssertEqual(a.b, g.b, accuracy: 1e-9)
    }

    func testLeContrasteDeReferenceEstCeluiDeWCAG() {
        XCTAssertEqual(JetonsReglages.contraste(.black, .white), 21, accuracy: 0.01)
        XCTAssertEqual(JetonsReglages.contraste(.white, .white), 1, accuracy: 1e-9)
    }
}

/// Les icônes du rail : chacune est lue par le système (sans quoi une entrée n'aurait pas d'icône, en silence).
@MainActor
final class IconesReglagesTests: XCTestCase {
    func testChaqueIconeDuRailEstUneImageModeleDeSeizePoints() {
        for icone in IconeReglage.allCases {
            guard let image = icone.image else { return XCTFail("le système ne lit pas l'icône \(icone)") }
            XCTAssertTrue(image.isTemplate, "\(icone)")
            XCTAssertEqual(image.size.width, 16); XCTAssertEqual(image.size.height, 16)
        }
    }

    func testChaqueIconeDessineQuelqueChose() throws {
        // Une image modèle vide (un SVG mal lu) donnerait un rail sans icônes : on compte les pixels non transparents.
        for icone in IconeReglage.allCases {
            let image = try XCTUnwrap(icone.image)
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8,
                                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(x: 0, y: 0, width: 64, height: 64))
            NSGraphicsContext.restoreGraphicsState()
            var opaques = 0
            for y in 0..<64 { for x in 0..<64 where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { opaques += 1 } }
            XCTAssertGreaterThan(opaques, 40, "l'icône \(icone) est vide")
        }
    }

    func testLesIconesSontDistinctes() {
        XCTAssertEqual(Set(IconeReglage.allCases.map(\.corps)).count, IconeReglage.allCases.count)
    }
}

/// La déclaration d'un réglage remonte, même dans une vue montée hors écran (le test « aucun réglage perdu » en dépend).
@MainActor
final class ReglageIdTests: XCTestCase {
    private final class Recu { var ids: Set<ReglageId> = [] }

    func testLesIdentifiantsRemontentDUneVueMontee() {
        let recu = Recu()
        let racine = VStack {
            Text(verbatim: "a").reglage("general.autostart")
            HStack { Text(verbatim: "b").reglage("general.garder-allume"); Text(verbatim: "c").reglage("general.autostart") }
        }
        .onPreferenceChange(CleReglagesMontres.self) { recu.ids = $0 }
        let hote = NSHostingView(rootView: racine)
        hote.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let fenetre = NSWindow(contentRect: hote.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        fenetre.contentView = hote
        hote.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(recu.ids, ["general.autostart", "general.garder-allume"])
    }

    /// Une LIGNE qui porte son réglage et qui contient d'autres réglages (la ligne d'un raccourci et son bouton « Retirer ») les
    /// remonte TOUS : le premier jet, `preference(key:value:)`, perdait ceux des enfants.
    func testUnReglageDeLigneNeCacheJamaisCeuxDeSesEnfants() {
        let recu = Recu()
        let racine = VStack {
            HStack {
                Text(verbatim: "libellé").reglage("ligne.libelle")
                Text(verbatim: "retirer").reglage("ligne.retirer")
            }
            .reglage("ligne.bouton")
        }
        .onPreferenceChange(CleReglagesMontres.self) { recu.ids = $0 }
        let hote = NSHostingView(rootView: racine)
        hote.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        let fenetre = NSWindow(contentRect: hote.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        fenetre.contentView = hote
        hote.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(recu.ids, ["ligne.libelle", "ligne.retirer", "ligne.bouton"])
    }
}
