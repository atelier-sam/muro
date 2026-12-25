import MonitorEngine
import SwiftUI
import XCTest
@testable import AtelierDashboard

/// Les captures de « Partager mon mur » : la fenêtre et les trois images, depuis un mur INVENTÉ, dessinés hors écran.
/// Écrites seulement si `PARTAGE_CAPTURES` nomme un dossier.
@MainActor
final class PartageCapturesTests: XCTestCase {

    private func instantane(taille: CGSize = CGSize(width: 1280, height: 720), page: DashPage = .dashboard,
                            sombre: Bool = false) -> InstantaneMur {
        let plan = PlanCanevas.pour(taille)
        var d = CaptureBanc.journee
        d.clock = "14:32"
        d.dayLabel = L("dimanche 31 mai")
        d.weather.place = "Grenoble"
        d.appointments = [
            Appointment(start: Date().addingTimeInterval(7200), day: L("Auj."), time: "16:00", title: "Kiné Dr Martin",
                        place: "4 place du Marché", source: "exemple"),
            Appointment(start: Date().addingTimeInterval(86_400), day: L("Demain"), time: "12:30", title: "Repas chez Paul",
                        place: "", source: "exemple"),
        ]
        let placements = [Placement(ref: .natif(.spotify), forme: .large, colonne: 0, ligne: 0),
                          Placement(ref: .natif(.weather), forme: .medium, colonne: 3, ligne: 0),
                          Placement(ref: .natif(.rdv), forme: .medium, colonne: 3, ligne: 1)]
        let page1 = AffichageMur.Page(placements: placements, grille: .mur)
        let affichage = plan == .reference
            ? AffichageMur(premiere: page1, seconde: page1, composition: nil)
            : AdaptationMur.poser(DispositionMur(poses: placements.map {
                PoseWidget(ref: $0.ref, page: .premiere, colonne: $0.colonne, ligne: $0.ligne, forme: $0.forme)
            }), declarations: RegistreWidgets.declarations(), complements: [], verrous: [], ecran: plan)
        let teintes = [Color(hex: "D8487F"), Color(hex: "4458C4"), Color(hex: "F0704A")]
        return InstantaneMur(d: d, page: page, palette: sombre ? .night : .day, plan: plan, affichage: { _ in affichage },
                             modules: RegistreWidgets.natifs, raccourcis: [], objectif: 0, teintes: teintes, pochetteSombre: true,
                             dynamisme: 0.6, gabarit: .dashboard)
    }

    func testCaptures() async throws {
        guard let chemin = ProcessInfo.processInfo.environment["PARTAGE_CAPTURES"] else {
            throw XCTSkip("PARTAGE_CAPTURES non posé")
        }
        let dossier = URL(fileURLWithPath: chemin, isDirectory: true)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        Fonts.register()
        func ecrire(_ nom: String, _ png: Data?) throws {
            try XCTUnwrap(png, nom).write(to: dossier.appending(path: "\(nom).png"))
        }
        func fenetre(_ nom: String, _ modele: ModelePartage, sombre: Bool) throws {
            let vue = PartageVue(modele: modele).jetonsReglages().environment(\.colorScheme, sombre ? .dark : .light)
            // `jetonsReglages` lit le schéma de l'environnement : il se pose dessous.
            try ecrire(nom, CaptureBanc.dessiner(AnyView(vue), taille: PartageVue.taille, sombre: sombre))
        }

        // La source de la météo, que l'app de l'atelier n'a pas à citer (elle ne lit pas MET Norway) : dessinée ici pour être regardée.
        let met = FournisseurMeteo.metNorway(agent: "essai")
        let source = try XCTUnwrap(ModelePartage.mention(WeatherInfo(icon: "sun.max.fill", temp: "14°", place: "Lyon"), de: met))
        let vide = try XCTUnwrap(CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        for decor in DecorPartage.allCases {
            let mur = ComposeurPartage.Mur(image: vide, teintes: [CGColor(red: 0.85, green: 0.3, blue: 0.5, alpha: 1)], fond: CGColor(gray: 0.5, alpha: 1), mention: source)
            try ecrire("mention-\(decor)", ComposeurPartage.composer(decor, mur: mur, fond: decor.fond.flatMap(ModelePartage.fond), nom: "Muro").flatMap(ComposeurPartage.png))
        }

        let noms: [DecorPartage: String] = [.bureauJour: "bureau-jour", .bureauSoir: "bureau-soir", .cadre: "cadre-simple"]
        let anglais = try XCTUnwrap(Fonts.bundleRessources()?.url(forResource: "en", withExtension: "strings")
            ?? Fonts.bundleRessources()?.url(forResource: "en", withExtension: "strings", subdirectory: "en.lproj"))
        for (langue, suffixe) in [(Langue.francais, "fr"), (.anglais, "en")] {
            Traduction.poser(langue, table: Traduction.lire(anglais) ?? [:])
            defer { Traduction.poser(.francais, table: [:]) }
            for sombre in [false, true] {
                let ton = sombre ? "sombre" : "clair"
                let modele = ModelePartage { self.instantane(sombre: sombre) }
                for masque in [true, false] {
                    for decor in modele.decors {
                        modele.choix.decor = decor
                        modele.choix.masque = masque
                        await modele.fabriquer()
                        let image = try XCTUnwrap(modele.image)
                        let etat = masque ? "masque" : "sans-masque"
                        try fenetre("fenetre-\(noms[decor]!)-\(etat)-\(ton)-\(suffixe)", modele, sombre: sombre)
                        if langue == .francais, !sombre, masque {
                            try ecrire("image-\(noms[decor]!)", ComposeurPartage.png(image))
                        }
                    }
                }
            }
        }

        // Un écran en bandeau : seulement le cadre simple, à sa forme.
        let bandeau = ModelePartage { self.instantane(taille: CGSize(width: 1920, height: 480)) }
        XCTAssertEqual(bandeau.decors, [.cadre])
        await bandeau.fabriquer()
        try fenetre("fenetre-ecran-1920x480", bandeau, sombre: false)
        try ecrire("image-cadre-simple-1920x480", bandeau.image.flatMap(ComposeurPartage.png))

        // Un écran très large : le mur, puis la page musique avec ses cartes de droite, dont une que personne ne connaît (floue).
        let large = CGSize(width: 2560, height: 720), plan = PlanCanevas.pour(large)
        for (nom, page, sombre) in [("mur", DashPage.dashboard, true), ("musique", .ambient, true),
                                    ("musique-pochette-claire", .ambient, false)] {
            let modele = ModelePartage {
                var i = self.instantane(taille: large, page: page)
                var affichage = CaptureBanc.murNeuf(i.d, rangement: true).affichage(plan)
                if let derniere = affichage.panneauMusique?.placements.last {
                    affichage.panneauMusique?.placements.removeLast()
                    affichage.panneauMusique?.placements.append(
                        Placement(ref: .natif(WidgetKind(id: "inconnue")), forme: derniere.forme, colonne: derniere.colonne,
                                  ligne: derniere.ligne, etendue: derniere.etendue))
                }
                i.affichage = { _ in affichage }
                i.pochetteSombre = sombre
                if !sombre { i.teintes = [Color(hex: "F4E3C1"), Color(hex: "EFD9D0"), Color(hex: "E8EDF2")] }
                return i
            }
            await modele.fabriquer()
            try ecrire("image-cadre-simple-2560x720-\(nom)", modele.image.flatMap(ComposeurPartage.png))
        }

        // La page musique le soir, et une carte que personne ne connaît : elle doit sortir floue.
        let soir = ModelePartage { self.instantane(page: .ambient, sombre: true) }
        soir.choix.decor = .bureauSoir
        await soir.fabriquer()
        try ecrire("image-bureau-soir-page-musique", soir.image.flatMap(ComposeurPartage.png))
        let inconnue = ModelePartage {
            var i = self.instantane()
            let page = AffichageMur.Page(placements: [
                Placement(ref: .natif(.spotify), forme: .large, colonne: 0, ligne: 0),
                Placement(ref: .natif(WidgetKind(id: "inconnue")), forme: .medium, colonne: 3, ligne: 0),
            ], grille: .mur)
            i.affichage = { _ in AffichageMur(premiere: page, seconde: page, composition: nil) }
            return i
        }
        inconnue.choix.decor = .cadre
        await inconnue.fabriquer()
        try ecrire("image-carte-floue", inconnue.image.flatMap(ComposeurPartage.png))
    }
}
