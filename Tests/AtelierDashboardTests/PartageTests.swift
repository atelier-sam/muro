import ImageIO
import MonitorEngine
import SwiftUI
import XCTest
@testable import AtelierDashboard

/// « Partager mon mur » : la liste de ce qui a le droit de paraître, les décors, le fichier produit.
@MainActor
final class PartageTests: XCTestCase {

    /// Une marque posée partout où une donnée de la personne peut vivre.
    private static let marque = "ZZSECRET"

    private struct EtatBavard: EtatAffiche { var texte: String }

    /// Une unité qui garde une donnée dans son module, comme un plugin ou une unité privée.
    private struct ModuleBavard: WidgetModule {
        let ref: WidgetRef
        let donnee: String
        var detail: DetailDecision { .aucune }
        var formes: [Forme] { [.medium] }
        func vue(forme: Forme, contexte: ContexteWidget) -> AnyView { AnyView(Text(verbatim: donnee)) }
    }

    private static let inconnues: [WidgetRef] = [
        .natif(WidgetKind(id: "unite-de-demain")), .natif(WidgetKind(id: "caisse")), .plugin("un.plugin", exemplaire: "1"),
    ]

    /// Une carte seulement posée dans le panneau de droite de la page musique, que personne ne sait dessiner.
    private static let sansModuleDuPanneau = WidgetRef.natif(WidgetKind(id: "sans-module-du-panneau"))

    private func instantane(page: DashPage = .dashboard) -> InstantaneMur {
        let m = Self.marque
        var d = DisplayState.empty
        d.clock = "14:32"
        d.dayLabel = "dimanche 31 mai"
        d.now = NowPlaying(title: "Rive claire", artist: "Les Toits", album: m, progress: 0.4, elapsed: "1:56",
                           duration: "4:05", isPlaying: true, device: m)
        d.now.sourceNom = m
        d.now.playlist = m
        d.now.upNext = [m]
        d.services = [ServiceItem(name: m, status: .down, meta: m, log: m, container: m, webURL: m)]
        d.appointments = [Appointment(day: m, time: m, title: m, place: m, source: m)]
        d.weather = WeatherInfo(icon: "sun.max.fill", temp: "14°", place: m)
        d.unites[EtatBavard.self] = EtatBavard(texte: m)

        let refs = [WidgetRef.natif(.spotify)] + Self.inconnues + [.natif(WidgetKind(id: "sans-module"))]
        let placements = refs.enumerated().map { i, ref in Placement(ref: ref, forme: .medium, colonne: 0, ligne: i) }
        let page1 = AffichageMur.Page(placements: placements, grille: .mur)
        let panneau = AffichageMur.Page(placements: [WidgetRef.natif(.rdv), Self.inconnues[0], Self.sansModuleDuPanneau].enumerated().map { i, ref in
            Placement(ref: ref, forme: .medium, colonne: 0, ligne: i)
        }, grille: .mur)
        let affichage = AffichageMur(premiere: page1, seconde: page1, composition: nil, panneauMusique: panneau)
        var modules: [any WidgetModule] = RegistreWidgets.natifs.filter { PartageMasque.widgetsPermis.contains($0.ref) }
        modules += Self.inconnues.map { ModuleBavard(ref: $0, donnee: m) }
        return InstantaneMur(
            d: d, page: page, palette: .day, plan: .reference, affichage: { _ in affichage }, modules: modules,
            raccourcis: [Raccourci(libelle: m, icone: .symbole("key.fill"), action: .app(m))], objectif: 4321,
            teintes: [], pochetteSombre: true, dynamisme: 0.6,
            // La phrase d'un gabarit disparu ou illisible nomme le fichier de la personne.
            gabarit: ResolutionGabaritMusique(tuile: .dashboard, ambient: .dashboard, phrase: "Le gabarit « \(m) » est illisible."))
    }

    /// Une carte qui note l'instant où elle est dessinée, et ce qu'elle dirait des rendez-vous qu'on lui donne.
    private final class Temoin { var instants: [Date] = []; var jours: Set<String> = [] }
    private struct ModuleTemoin: WidgetModule {
        let ref: WidgetRef
        let temoin: Temoin
        var detail: DetailDecision { .aucune }
        var formes: [Forme] { [.medium] }
        func vue(forme: Forme, contexte: ContexteWidget) -> AnyView {
            AnyView(HorlogeVivante(intervalle: 60, decor: false) { [temoin] instant in
                let _ = temoin.instants.append(instant)
                let _ = temoin.jours.formUnion(contexte.d.appointments.compactMap { RdvTuilePlan.jour($0, maintenant: instant) })
                Color.red
            })
        }
    }

    /// Tout ce qu'une valeur contient, champ par champ.
    private func contenu(_ valeur: Any) -> String {
        var sortie = ""
        dump(valeur, to: &sortie)
        return sortie
    }

    // MARK: La règle principale

    func testMasqueAllumeAucuneDonneeDeLaPersonneNArriveAuDessin() {
        XCTAssertTrue(contenu(instantane().d).contains(Self.marque), "le témoin ne porte pas ses marques")
        for page in [DashPage.dashboard, .murSuite, .ambient] {
            let scene = SceneMur.depuis(instantane(page: page), masque: true)
            XCTAssertFalse(contenu(scene).contains(Self.marque), "une donnée de la personne atteint le dessin (\(page))")
            XCTAssertEqual(scene.salutImpose, "Bonjour")
            XCTAssertTrue(scene.raccourcis.isEmpty)
        }
    }

    /// Dessinée pour de vrai sur un écran très large : la page musique montre ses cartes de droite, et le masque les couvre toutes.
    func testLePanneauDeLaPageMusiqueEstMontreEtMasque() async throws {
        let scene = SceneMur.depuis(instantane(page: .ambient), masque: true)
        let panneau = try XCTUnwrap(scene.panneau, "la moitié droite de l'image reste vide")
        for ref in panneau.placements.map(\.ref) where !PartageMasque.widgetsPermis.contains(ref) {
            XCTAssertTrue(scene.modules.first { $0.ref == ref } is ModuleFloute, "\(ref) échappe au masque")
        }
        for masque in [true, false] {
            let secrete = Temoin(), permise = Temoin()
            var i = instantane(page: .ambient)
            i.plan = .pour(CGSize(width: 2560, height: 720))
            XCTAssertTrue(i.plan.doublePanneau)
            i.modules = [ModuleTemoin(ref: Self.inconnues[0], temoin: secrete), ModuleTemoin(ref: .natif(.rdv), temoin: permise)]
            _ = try await dessiner(i, masque: masque)
            XCTAssertFalse(permise.instants.isEmpty, "la carte de droite n'est pas dessinée (masque \(masque))")
            XCTAssertEqual(secrete.instants.isEmpty, masque, "la carte d'une unité inconnue (masque \(masque))")
        }
    }

    private func dessiner(_ i: InstantaneMur, masque: Bool) async throws -> CGImage {
        let mur = await ModelePartage.dessinerLeMur(i, masque: masque)
        return try XCTUnwrap(mur).image
    }

    /// Une pochette claire donne au vrai mur une page musique claire : l'image aussi.
    func testLaPageMusiqueSuitLaPochetteClaire() async throws {
        func clarte(_ sombre: Bool) async throws -> Double {
            var i = instantane(page: .ambient)
            i.teintes = [Color(hex: "F4E3C1"), Color(hex: "EFD9D0"), Color(hex: "E8EDF2")]
            i.pochetteSombre = sombre
            let rep = NSBitmapImageRep(cgImage: try await dessiner(i, masque: true))
            // Un coin sans texte : le fond seul.
            return Double(try XCTUnwrap(rep.colorAt(x: rep.pixelsWide - 12, y: rep.pixelsHigh - 12)?.usingColorSpace(.sRGB)).brightnessComponent)
        }
        let (claire, sombre) = (try await clarte(false), try await clarte(true))
        XCTAssertGreaterThan(claire, sombre + 0.2)
    }

    /// L'image se date du moment où elle est faite, pas du jour figé des captures : l'exemple de demain s'écrit « Demain ».
    func testLesRendezVousSeDatentDuJourDeLImage() async throws {
        let temoin = Temoin(), rdv = WidgetRef.natif(.rdv)
        var i = instantane()
        i.modules = [ModuleTemoin(ref: rdv, temoin: temoin)]
        let page = AffichageMur.Page(placements: [Placement(ref: rdv, forme: .medium, colonne: 0, ligne: 0)], grille: .mur)
        i.affichage = { _ in AffichageMur(premiere: page, seconde: page, composition: nil) }
        _ = try await dessiner(i, masque: true)
        XCTAssertTrue(temoin.jours.contains("Demain"), "\(temoin.jours)")
        XCTAssertLessThan(abs(try XCTUnwrap(temoin.instants.last).timeIntervalSinceNow), 60)
    }

    private struct UniteBavarde: UniteDashboard {
        var idUnite: String { "bavarde" }
        var page: PageUnite { .aucune(raison: "épreuve") }
        @MainActor var etat: EtatUnite { .aucun(raison: "épreuve") }
        var reglages: ReglagesUnite { ReglagesUnite(apporte: "rien", pages: .aucune(raison: "épreuve")) }
        func capsuleAmbient(_ d: DisplayState) -> CapsuleAmbient? {
            CapsuleAmbient(texte: "ZZSECRET", teinte: .calme, page: .dashboard, aide: "")
        }
    }

    /// Une unité peut lire son propre modèle, que l'état masqué ne vide pas : sa capsule ne se demande même pas.
    func testLaCapsuleDUneUniteDisparaitSousLeMasque() {
        XCTAssertNotNil(AmbientScene.capsuleUnite(.empty, masquee: false, unites: [UniteBavarde()]))
        XCTAssertNil(AmbientScene.capsuleUnite(.empty, masquee: true, unites: [UniteBavarde()]))
    }

    // MARK: La fenêtre

    /// La fenêtre restée ouverte derrière les autres, masque éteint, puis redemandée par le menu.
    func testRouvrirRallumeLeMasqueEtRefaitLImage() async throws {
        var lectures = 0
        let modele = ModelePartage { lectures += 1; return self.instantane() }
        modele.choix.masque = false
        await modele.fabriquer()
        XCTAssertNotNil(modele.image)
        let avant = lectures, demande = modele.ouverture
        modele.rouvrir()
        XCTAssertTrue(modele.choix.masque); XCTAssertNil(modele.rendu, "l'image de la veille s'en va tout de suite")
        XCTAssertNotEqual(modele.ouverture, demande, "la vue ne referait pas l'image si le choix n'a pas changé")
        let apresOuverture = lectures
        await modele.fabriquer()
        XCTAssertNotNil(modele.image); XCTAssertGreaterThan(apresOuverture, avant)
        XCTAssertEqual(lectures, apresOuverture + 1, "le mur est relu, pas repris du cache")
        modele.choix.masque = false
        await modele.fabriquer()
        XCTAssertEqual(lectures, apresOuverture + 2, "le mur sans masque aussi")
    }

    /// Mur arrêté sur la carte de fin : le menu n'ouvre plus rien. Un produit qui ne se vend pas partage toujours.
    func testRienAPartagerQuandLeMurEstArrete() {
        let vente = VenteDEssai.vente()
        XCTAssertFalse(FenetrePartage.permise(.fige(.termine, vente: vente)))
        XCTAssertTrue(FenetrePartage.permise(.fige(.essai(restants: 0), vente: vente)))
        XCTAssertTrue(FenetrePartage.permise(nil))
    }

    func testUneUniteInconnueSortFloue() {
        let scene = SceneMur.depuis(instantane(), masque: true)
        for ref in Self.inconnues + [.natif(WidgetKind(id: "sans-module"))] {
            let module = scene.modules.first { $0.ref == ref }
            XCTAssertTrue(module is ModuleFloute, "\(ref) se dessine avec ses données")
        }
        XCTAssertFalse(scene.modules.first { $0.ref == .natif(.spotify) } is ModuleFloute)
    }

    func testLeMorceauLaMeteoEtLesExemplesRestentLisibles() {
        let maintenant = Date()
        let d = PartageMasque.etat(instantane().d, maintenant: maintenant)
        XCTAssertEqual([d.now.title, d.now.artist, d.now.duration], ["Rive claire", "Les Toits", "4:05"])
        XCTAssertEqual(d.weather.temp, "14°")
        XCTAssertEqual(d.weather.place, "Lyon")
        XCTAssertEqual(d.appointments.map(\.title), ["Dentiste", "Déjeuner d'équipe"])
        XCTAssertTrue(d.appointments.allSatisfy { $0.start.timeIntervalSince(maintenant) > 3600 })
        XCTAssertTrue(d.services.allSatisfy { $0.status == .ok })
    }

    func testMasqueEteintLeMurResteTelQuel() {
        let i = instantane()
        let scene = SceneMur.depuis(i, masque: false)
        XCTAssertEqual(scene.d, i.d)
        XCTAssertEqual(scene.gabarit, i.gabarit)
        XCTAssertNil(scene.salutImpose)
        XCTAssertFalse(scene.modules.contains { $0 is ModuleFloute })
    }

    // MARK: Les décors et le fichier

    func testUnEcranQuiNEstPas16Neuviemes() {
        XCTAssertEqual(DecorPartage.permis(mur: CGSize(width: 960, height: 540)), DecorPartage.allCases)
        XCTAssertEqual(DecorPartage.permis(mur: CGSize(width: 2160, height: 540)), [.cadre])
        XCTAssertEqual(DecorPartage.permis(mur: CGSize(width: 540, height: 960)), [.cadre])
    }

    /// La licence de MET Norway demande son nom partout où ses prévisions paraissent, donc aussi sur l'image envoyée.
    func testUneImageQuiMontreLaMeteoCiteSaSource() throws {
        let met = FournisseurMeteo.metNorway(agent: "essai")
        let meteo = WeatherInfo(icon: "sun.max.fill", temp: "14°", place: "Lyon")
        XCTAssertTrue(try XCTUnwrap(ModelePartage.mention(meteo, de: met)).contains("MET Norway"))
        XCTAssertNil(ModelePartage.mention(.sansLieu, de: met), "pas de météo sur l'image, rien à citer")

        // La mention se dessine, même sans le nom du produit.
        let c = try XCTUnwrap(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let gris = CGColor(gray: 0.5, alpha: 1), image = try XCTUnwrap(c.makeImage())
        func png(_ mention: String?) throws -> Data {
            let mur = ComposeurPartage.Mur(image: image, teintes: [gris], fond: gris, mention: mention)
            return try XCTUnwrap(ComposeurPartage.png(try XCTUnwrap(ComposeurPartage.composer(.cadre, mur: mur, fond: nil, nom: nil))))
        }
        XCTAssertNotEqual(try png("Météo : MET Norway"), try png(nil))
    }

    func testChaqueDecorDonneUnPngDe2000PixelsSansDonneeSurLaMachine() throws {
        let c = try XCTUnwrap(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let gris = CGColor(gray: 0.5, alpha: 1)
        let mur = ComposeurPartage.Mur(image: try XCTUnwrap(c.makeImage()), teintes: [gris], fond: gris)
        for decor in DecorPartage.allCases {
            let fond = decor.fond.flatMap(ModelePartage.fond)
            XCTAssertEqual(fond == nil, decor == .cadre, "\(decor) : photo introuvable dans les ressources")
            let image = try XCTUnwrap(ComposeurPartage.composer(decor, mur: mur, fond: fond, nom: "Muro"))
            let png = try XCTUnwrap(ComposeurPartage.png(image))
            let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
            let proprietes = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            XCTAssertEqual(proprietes[kCGImagePropertyPixelWidth] as? Int, 2000)
            XCTAssertNil(proprietes[kCGImagePropertyTIFFDictionary])
            XCTAssertNil(proprietes[kCGImagePropertyGPSDictionary])
        }
    }
}
