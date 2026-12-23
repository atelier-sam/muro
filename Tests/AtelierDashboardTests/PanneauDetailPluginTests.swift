import XCTest
import AppKit
import MonitorEngine
@testable import AtelierDashboard

// Le détail au toucher d'une place ou d'une ligne de carte de plugin (17/12) et la place courte lisible. Tout est PUR : la
// machine du panneau, sa résolution dans la carte du moment, sa pose, et la largeur d'une place courte MESURÉE avec la vraie
// police (Inter), pas devinée.
@MainActor
final class PanneauDetailPluginTests: XCTestCase {

    private typealias Plan = PlanCarteDetailPlugin
    private typealias Panneau = PanneauDetailPlugin

    /// La zone de contenu de la carte plein écran au canevas (comme `CarteDetailPluginTests`).
    private let zone = CGSize(width: 892, height: 416)

    // MARK: Fixtures

    private func prise(_ cle: String, titre: String, depuis: String = "5 min", courte: Bool = false) -> PlaceCarte {
        PlaceCarte(cle: cle, etat: .prise, titre: titre, duree: depuis, courte: courte,
                   details: [DetailCarte(libelle: "projet", valeur: titre), DetailCarte(libelle: "en cours depuis", valeur: depuis)])
    }

    private func carte(_ places: [PlaceCarte], lignes: [LigneCarte] = []) -> CartePlugin {
        var pieces: [PieceCarte] = [.places(titre: nil, places: places)]
        if !lignes.isEmpty { pieces.append(.liste(titre: "En attente", lignes: lignes, autres: 0, pied: nil)) }
        return CartePlugin(colonnes: [
            ColonneCarte(titre: "Mac", sousTitre: nil, icone: nil, pieces: [.phrase(PhraseCarte(texte: "x"))]),
            ColonneCarte(titre: "Serveur", sousTitre: nil, icone: nil, pieces: pieces),
        ])
    }

    private let karn = ElementTouche(colonne: "t:Serveur#0", piece: "t:places#0", element: "c:job-1")

    // MARK: La machine

    func testUnToucherOuvreEtToutGesteFermeDAbord() {
        var e = EtatPanneauDetail()
        XCTAssertFalse(e.geste(.echap), "panneau fermé : Échap n'est pas pris, il ferme la carte comme avant")
        XCTAssertFalse(e.geste(.clic))
        e.toucher(karn)
        XCTAssertEqual(e.ouvert, karn)
        XCTAssertTrue(e.geste(.echap), "panneau ouvert : Échap le ferme et ne va pas plus loin")
        XCTAssertNil(e.ouvert)
        e.toucher(karn)
        XCTAssertTrue(e.geste(.retour), "⌘← ou « précédent » : le panneau d'abord, la carte au geste suivant")
        e.toucher(karn)
        XCTAssertTrue(e.geste(.clic), "un clic (sur l'élément, le panneau ou ailleurs) ferme, et n'atteint pas sa cible")
        XCTAssertNil(e.ouvert)
        e.toucher(karn)
        XCTAssertFalse(e.geste(.defilement), "un glissé ferme sans être pris : la page en fait ce qu'elle en fait")
        XCTAssertNil(e.ouvert)
    }

    func testLePanneauSuitSonElementEtSesValeursNeuves() {
        var e = EtatPanneauDetail(ouvert: karn)
        // L'élément glisse (une place arrive devant) et sa durée avance : toujours ouvert, valeurs neuves.
        let neuve = carte([prise("job-0", titre: "Relais"), prise("job-1", titre: "Karn", depuis: "6 min")])
        e.suivre(neuve)
        XCTAssertEqual(e.ouvert, karn)
        XCTAssertEqual(Panneau.resoudre(karn, dans: neuve)?.details.last?.valeur, "6 min")
        XCTAssertEqual(Panneau.resoudre(karn, dans: neuve)?.titre, "Karn")
    }

    /// LA RÈGLE PRINCIPALE (mutation du 17/12) : la clé de l'élément ouvert quitte la réponse, le panneau se ferme.
    func testLaCleQuiQuitteLaReponseFermeLePanneau() {
        var e = EtatPanneauDetail(ouvert: karn)
        e.suivre(carte([prise("job-2", titre: "Relais")]))
        XCTAssertNil(e.ouvert, "la place de Karn est partie : le panneau part avec elle")
        // Elle revient à la réponse suivante : le panneau ne se rouvre pas tout seul.
        e.suivre(carte([prise("job-1", titre: "Karn")]))
        XCTAssertNil(e.ouvert)
    }

    func testUnElementSansDetailOuUneCarteDisparueFerment() {
        var e = EtatPanneauDetail(ouvert: karn)
        e.suivre(carte([PlaceCarte(cle: "job-1", etat: .prise, titre: "Karn")]))
        XCTAssertNil(e.ouvert, "l'élément n'a plus de détail : rien à montrer")
        e = EtatPanneauDetail(ouvert: karn)
        e.suivre(nil)
        XCTAssertNil(e.ouvert, "réponse périmée, plugin parti : plus de carte, plus de panneau")
    }

    func testUneLigneEnAttenteSeResoutParSaCle() {
        let ligne = LigneCarte(cle: "attente-7", rang: 1, titre: "Nesos", duree: "3 min",
                               details: [DetailCarte(libelle: "outil", valeur: "cargo test")])
        let c = carte([prise("job-1", titre: "Karn")], lignes: [ligne])
        let chemin = ElementTouche(colonne: "t:Serveur#0", piece: "t:liste#0", element: "c:attente-7")
        let contenu = Panneau.resoudre(chemin, dans: c)
        XCTAssertEqual(contenu?.titre, "Nesos")
        XCTAssertEqual(contenu?.mot, "rang 1")
        XCTAssertEqual(contenu?.details.map(\.valeur), ["cargo test"])
        // Une ligne sans détail n'est pas touchable : pas de chemin.
        XCTAssertNil(Panneau.contenu(ligne: LigneCarte(titre: "Baluchon")))
        XCTAssertEqual(Panneau.chemins(c).count, 2)
    }

    func testLesGestesDuClavierEtDeLaSourisSeTrient() {
        typealias M = ModelePanneauDetail
        XCTAssertEqual(M.geste(type: .keyDown, keyCode: 53, modificateurs: [], bouton: 0, dx: 0, dy: 0), .echap)
        XCTAssertEqual(M.geste(type: .keyDown, keyCode: 123, modificateurs: .command, bouton: 0, dx: 0, dy: 0), .retour)
        XCTAssertNil(M.geste(type: .keyDown, keyCode: 123, modificateurs: [], bouton: 0, dx: 0, dy: 0), "← seul ne revient pas")
        XCTAssertNil(M.geste(type: .keyDown, keyCode: 0, modificateurs: [], bouton: 0, dx: 0, dy: 0))
        XCTAssertEqual(M.geste(type: .leftMouseDown, keyCode: 0, modificateurs: [], bouton: 0, dx: 0, dy: 0), .clic)
        XCTAssertEqual(M.geste(type: .otherMouseDown, keyCode: 0, modificateurs: [], bouton: 3, dx: 0, dy: 0), .retour)
        XCTAssertEqual(M.geste(type: .scrollWheel, keyCode: 0, modificateurs: [], bouton: 0, dx: 40, dy: 2), .defilement)
        XCTAssertNil(M.geste(type: .scrollWheel, keyCode: 0, modificateurs: [], bouton: 0, dx: 1, dy: 30),
                     "un défilement vertical (la file) ne ferme pas le panneau")
    }

    // MARK: Le survol des barres (17/12)

    private func barre(_ i: Int) -> ElementTouche {
        ElementTouche(colonne: ElementSynthetique.pied, piece: IdentiteCarte.pieces(["barres"])[0].id, element: ElementSynthetique.barre(i))
    }

    func testLeSurvolOuvreGlisseVersLaVoisineEtFermeALaSortie() {
        var e = EtatPanneauDetail()
        XCTAssertTrue(e.survoler(barre(2)))
        XCTAssertEqual(e.ouvert, barre(2))
        // La souris passe à la voisine : le panneau GLISSE (jamais fermé entre les deux).
        XCTAssertTrue(e.survoler(barre(3)))
        XCTAssertEqual(e.ouvert, barre(3))
        // La sortie de l'ancienne barre arrive après : elle ne ferme pas le panneau passé à la voisine.
        XCTAssertFalse(e.quitterSurvol(barre(2)))
        XCTAssertEqual(e.ouvert, barre(3))
        XCTAssertTrue(e.quitterSurvol(barre(3)))
        XCTAssertNil(e.ouvert)
    }

    func testLeSurvolNeVoleJamaisUnPanneauOuvertAuToucher() {
        var e = EtatPanneauDetail()
        e.toucher(karn)
        XCTAssertFalse(e.survoler(barre(1)), "ouvert au toucher : le survol d'une barre ne le prend pas")
        XCTAssertEqual(e.ouvert, karn)
        XCTAssertFalse(e.quitterSurvol(karn))
        XCTAssertEqual(e.ouvert, karn)
        // Ouvert au survol puis touché : un geste ferme, comme toujours.
        e = EtatPanneauDetail()
        e.survoler(barre(1))
        XCTAssertTrue(e.geste(.clic))
        XCTAssertNil(e.ouvert)
        XCTAssertFalse(e.parSurvol)
    }

    func testUneBarreSeResoutParSonDetailEtSeFermeQuandElleLePerd() {
        let carte = FixturesCartesPlugin.serveurReel()
        let jeudi = Panneau.resoudre(barre(6), dans: carte)
        XCTAssertEqual(jeudi?.titre, "jeu")
        XCTAssertEqual(jeudi?.details.first?.valeur, "jeudi 17/12")
        XCTAssertNil(jeudi?.mot)
        let vendredi = Panneau.resoudre(barre(0), dans: carte)
        XCTAssertEqual(vendredi?.mot, "non mesuré", "jamais un zéro")
        // La 2e rangée de barres (24 h) a sa propre identité.
        let heures = ElementTouche(colonne: ElementSynthetique.pied, piece: IdentiteCarte.pieces(["barres", "barres"])[1].id,
                                   element: ElementSynthetique.barre(23))
        XCTAssertEqual(Panneau.resoudre(heures, dans: carte)?.titre, "14h")
        // Les barres sans détail (Tâches lourdes ≤ 1.5) ne s'ouvrent pas ; une barre hors des valeurs non plus.
        XCTAssertNil(Panneau.resoudre(barre(1), dans: FixturesCartesPlugin.nuit))
        XCTAssertNil(Panneau.resoudre(barre(40), dans: carte))
        var e = EtatPanneauDetail()
        e.survoler(barre(6))
        e.suivre(FixturesCartesPlugin.nuit)
        XCTAssertNil(e.ouvert, "le détail de la barre est parti : le panneau aussi")
    }

    // MARK: Ce que la colonne cache se touche (17/12)

    func testPlusNAutresMontreLesLignesCacheesEtLeReste() throws {
        let carte = FixturesCartesPlugin.serveurReel()
        let liste = try XCTUnwrap(carte.colonnes[1].pieces.first { if case .liste = $0 { true } else { false } })
        let c = try XCTUnwrap(Panneau.contenuAutres(liste, visibles: 4))
        XCTAssertEqual(c.mot, "14 de plus")
        let lignes = c.blocs.filter { if case .ligne = $0 { true } else { false } }
        XCTAssertEqual(lignes.count, 11)
        if case .ligne(let rang, _, _, _)? = lignes.first { XCTAssertEqual(rang, 5) } else { XCTFail("une ligne") }
        XCTAssertTrue(c.blocs.contains { if case .reste = $0 { true } else { false } }, "les 3 que le plugin n'écrit pas")
        // Plus haut que le plafond : le corps défile, le panneau garde sa hauteur.
        XCTAssertEqual(Panneau.hauteurAffichee(c), min(Panneau.hauteur(c), Panneau.hauteurMax))
        XCTAssertNil(Panneau.contenuAutres(.liste(titre: nil, lignes: [LigneCarte(titre: "a")], autres: 0, pied: nil), visibles: 1))
    }

    func testLesPiecesCacheesSeMontrentSousLeurNom() throws {
        let pieces: [PieceCarte] = [
            .liste(titre: "file de la voie longue", lignes: [LigneCarte(rang: 1, titre: "Karn")], autres: 0, pied: nil),
            .phrase(PhraseCarte(texte: "Mémoire critique :", accent: "plus aucun départ")),
        ]
        let c = try XCTUnwrap(Panneau.contenuCachees(pieces))
        XCTAssertEqual(c.mot, "2 éléments")
        XCTAssertEqual(c.blocs.map(\.nom), ["intertitre:file de la voie longue", "ligne:Karn", "texte:Mémoire critique : plus aucun départ"])
        // Le chemin de la ligne des cachées se résout dans la carte.
        let carte = CartePlugin(colonnes: [ColonneCarte(titre: "Serveur", sousTitre: nil, icone: nil, pieces: pieces)])
        let id = IdentiteCarte.colonnes(carte.colonnes)[0].id
        let chemin = ElementTouche(colonne: id, piece: ElementSynthetique.cachees, element: ElementSynthetique.pieces([0, 1]))
        XCTAssertEqual(Panneau.resoudre(chemin, dans: carte)?.blocs.count, 3)
    }

    // MARK: La pose

    func testLePanneauSePoseSousLElementPuisSeRetourneQuandIlDeborderait() {
        let limite = CGRect(x: 0, y: 0, width: 892, height: 416)
        let taille = CGSize(width: Panneau.largeur, height: 200)
        // En haut à gauche : dessous, aligné à gauche, grandit depuis le haut.
        let haut = Panneau.poser(element: CGRect(x: 20, y: 60, width: 110, height: 56), taille: taille, dans: limite)
        XCTAssertFalse(haut.dessus)
        XCTAssertEqual(haut.cadre.minX, 20)
        XCTAssertEqual(haut.cadre.minY, 60 + 56 + Panneau.ecartAncre)
        XCTAssertEqual(haut.ancre.y, haut.cadre.minY)
        // En bas à droite : au-dessus, aligné sur le bord droit de l'élément.
        let bas = Panneau.poser(element: CGRect(x: 760, y: 300, width: 110, height: 27), taille: taille, dans: limite)
        XCTAssertTrue(bas.dessus)
        XCTAssertEqual(bas.cadre.maxX, 870)
        XCTAssertEqual(bas.cadre.maxY, 300 - Panneau.ecartAncre)
        XCTAssertEqual(bas.ancre.y, bas.cadre.maxY)
        // Toujours dans la zone, même quand ni dessus ni dessous ne tiennent.
        for y in stride(from: 0.0, through: 400, by: 25) {
            let p = Panneau.poser(element: CGRect(x: 850, y: y, width: 40, height: 16), taille: CGSize(width: 340, height: 300), dans: limite)
            XCTAssertTrue(limite.contains(p.cadre), "y = \(y) : \(p.cadre)")
        }
    }

    func testLePanneauLePlusHautTientDansLaCarteEtLesValeursDuPluginSurUneLigne() {
        // Le pire : six paires de 40 caractères, sur deux lignes chacune. Il tient dans la zone (la pose l'y ramène).
        let six = (0..<6).map { DetailCarte(libelle: "libellé \($0)", valeur: String(repeating: "m", count: 40)) }
        XCTAssertLessThanOrEqual(Panneau.hauteur(six), zone.height)
        // Les valeurs que Tâches lourdes écrit vraiment tiennent sur une ligne (un panneau bas, qui ne couvre pas la file).
        for v in ["Hub atelier de mas · worktree", "≈ 6,8 Go (sur 4 passages)", "pid 1025 · Serveur", "en tête (attente trop longue)"] {
            XCTAssertEqual(Panneau.lignes(v), 1, v)
        }
    }

    // MARK: La place courte lisible (retour du 17/12 : « Atelier mas » coupé en « Atelier »)

    /// La largeur d'un texte en Inter 15 pt semi-gras, celle d'un titre de place.
    private func largeurInter(_ s: String, graisse: Int = 600) throws -> CGFloat {
        Fonts.register()
        let base = try XCTUnwrap(NSFont(name: "Inter", size: 15), "Inter n'est pas enregistrée")
        let desc = base.fontDescriptor.addingAttributes([.variation: [0x7767_6874 as NSNumber: graisse]])
        let f = try XCTUnwrap(NSFont(descriptor: desc, size: 15))
        return ceil(NSAttributedString(string: s, attributes: [.font: f]).size().width)
    }

    func testUnTitreCourtDeDouzeCaracteresTientDansLaVraieColonneServeur() throws {
        // La vraie colonne du serveur : trois places lourdes et la courte « Atelier mas », à côté de la colonne du Mac.
        let serveur: [PlaceCarte] = [prise("a", titre: "Karn"), prise("b", titre: "Relais"), prise("c", titre: "Hub atelier de mas"),
                                    prise("d", titre: "Atelier mas", courte: true)]
        let c = CartePlugin(colonnes: [
            ColonneCarte(titre: "Mac", sousTitre: "libre", icone: nil, pieces: [.places(titre: nil, places: FixturesCartesPlugin.libres(2))]),
            ColonneCarte(titre: "Serveur", sousTitre: nil, icone: nil, pieces: [.places(titre: nil, places: serveur)]),
        ])
        let plan = Plan.calculer(c, zone: zone)
        guard case .places(_, let normale, let rangees, _)? = plan.colonnes[1].pieces.first else {
            return XCTFail("la colonne du serveur n'a pas ses places")
        }
        XCTAssertEqual(rangees, 1)
        let courte = Plan.largeurCourte(normale: normale)
        let interieur = courte - 2 * Plan.margePlaceH
        // Les titres de douze caractères au plus qu'une place courte porte vraiment (des projets réels), et le pire cas.
        for titre in ["Atelier mas", "Atelier mass", "Baluchon", "Hub atelier", "Relais", "Karn"] {
            let l = try largeurInter(titre)
            XCTAssertLessThanOrEqual(l, interieur, "« \(titre) » (\(l) pt) ne tient pas dans une courte de \(courte) pt")
        }
        // La rangée tient dans sa colonne.
        let rangee = 3 * normale + courte + 3 * Plan.ecartPlaces
        XCTAssertLessThanOrEqual(rangee, plan.largeursColonnes[1] - 2 * Plan.margeColonneH)
        // Et la largeur moyenne écrite dans le plan couvre la mesure réelle (sinon `largeurCourteMin` ment).
        XCTAssertGreaterThanOrEqual(Plan.largeurCaractereTitre * 12, try largeurInter("Atelier mass"))
    }

    func testUneCourteNEstJamaisPlusLargeQuUneLourdeNiPlusEtroiteQuIlNeFaut() {
        XCTAssertEqual(Plan.largeurCourte(normale: 180), 120, "assez de place : les deux tiers")
        XCTAssertEqual(Plan.largeurCourte(normale: 130), Plan.largeurCourteMin, "deux tiers trop étroits : relevée")
        XCTAssertEqual(Plan.largeurCourte(normale: 90), 90, "jamais plus large qu'une lourde")
    }
}
