import XCTest
@testable import AtelierDashboard

/// Le mur porté sur un écran d'une autre forme (`AdaptationMur`) : plus de cartes, aucune case vide, rien d'écrit.
final class AffichageMurTests: XCTestCase {
    private typealias C = CompositionMurTests
    private let large = PlanCanevas.pour(CGSize(width: 1920, height: 480))
    private let ultra = PlanCanevas.pour(CGSize(width: 2560, height: 1080))
    private let quatreTiers = PlanCanevas.pour(CGSize(width: 1024, height: 768))
    private let hauteur = PlanCanevas.pour(CGSize(width: 480, height: 854))
    private var ecrans: [PlanCanevas] { [large, ultra, quatreTiers, hauteur, .pour(CGSize(width: 1280, height: 800))] }

    /// Toutes les cases de la page sont couvertes, une seule fois, et chaque forme est permise.
    private func assertPleine(_ page: AffichageMur.Page, _ dit: String, file: StaticString = #filePath, line: UInt = #line) {
        var prises = Set<Int>()
        for p in page.placements {
            XCTAssertLessThanOrEqual(p.forme.cases.colonnes, p.cases.colonnes, dit, file: file, line: line)
            XCTAssertLessThanOrEqual(p.forme.cases.lignes, p.cases.lignes, dit, file: file, line: line)
            for c in p.colonne..<(p.colonne + p.cases.colonnes) {
                for l in p.ligne..<(p.ligne + p.cases.lignes) {
                    XCTAssertTrue(c < page.grille.colonnes && l < page.grille.lignes, "hors grille : \(dit)", file: file, line: line)
                    XCTAssertTrue(prises.insert(l * 100 + c).inserted, "superposées : \(dit)", file: file, line: line)
                }
            }
        }
        XCTAssertEqual(prises.count, page.grille.colonnes * page.grille.lignes, "case vide : \(dit)", file: file, line: line)
    }

    /// Un écran très large montre TOUTES les cartes, y compris celles qui attendaient ou n'avaient rien à dire.
    func testUnEcranLargeMontrePlusDeCartes() {
        let reference = CompositionMur.composer(C.cartes, aDire: [C.musique, C.caisse])
        let vu = AdaptationMur.ranger(C.cartes, aDire: [C.musique, C.caisse], urgentes: [], ecran: large)
        XCTAssertEqual(reference.poses.count, 2)
        XCTAssertEqual(Set(vu.premiere.placements.map(\.ref)), [C.musique, C.caisse, C.rdv, C.services, C.agents])
        XCTAssertGreaterThan(vu.premiere.grille.colonnes, 5)
        // Le plugin qui n'a rien à dire reste dehors.
        XCTAssertFalse(vu.premiere.placements.contains { $0.ref == C.taches })
    }

    /// Ce qui est refusé (`jamais`) ne revient sur aucun écran.
    func testJamaisResteDehors() {
        let cartes = C.cartes.map { c in var c = c; if c.ref == C.services { c.presence = .jamais }; return c }
        for e in ecrans {
            let vu = AdaptationMur.ranger(cartes, aDire: Set(cartes.map(\.ref)), urgentes: [], ecran: e)
            XCTAssertFalse(vu.premiere.placements.contains { $0.ref == C.services })
        }
    }

    func testAucuneCaseVideSurAucunEcran() {
        for e in ecrans {
            for (nom, s) in C.situations {
                let vu = AdaptationMur.ranger(C.cartes, aDire: s.aDire, urgentes: s.urgentes, ecran: e)
                assertSerree(vu.premiere, "\(nom) sur \(e.canevas)")
                XCTAssertTrue(s.urgentes.allSatisfy { u in vu.premiere.placements.contains { $0.ref == u } }, "\(nom) : l'alerte se voit")
            }
        }
    }

    // MARK: Le plafond d'étirement

    /// Des cartes dans la grille, sans se chevaucher, et aucune ne peut encore prendre une case voisine sous son plafond.
    private func assertSerree(_ page: AffichageMur.Page, _ dit: String, plafonds: [WidgetRef: Etendue] = [:],
                              file: StaticString = #filePath, line: UInt = #line) {
        var prises = Set<Int>()
        for p in page.placements {
            for c in p.colonne..<(p.colonne + p.cases.colonnes) {
                for l in p.ligne..<(p.ligne + p.cases.lignes) {
                    XCTAssertTrue(c < page.grille.colonnes && l < page.grille.lignes, "hors grille : \(dit)", file: file, line: line)
                    XCTAssertTrue(prises.insert(l * 100 + c).inserted, "superposées : \(dit)", file: file, line: line)
                }
            }
        }
        for p in page.placements {
            let m = plafonds[p.ref] ?? .plafondParDefaut
            XCTAssertLessThanOrEqual(p.cases.colonnes, max(m.colonnes, p.forme.cases.colonnes), "plafond : \(dit)", file: file, line: line)
            XCTAssertLessThanOrEqual(p.cases.lignes, max(m.lignes, p.forme.cases.lignes), "plafond : \(dit)", file: file, line: line)
            let colonnes = p.colonne..<(p.colonne + p.cases.colonnes), lignes = p.ligne..<(p.ligne + p.cases.lignes)
            func libre(_ cs: Range<Int>, _ ls: Range<Int>) -> Bool {
                cs.lowerBound >= 0 && ls.lowerBound >= 0 && cs.upperBound <= page.grille.colonnes && ls.upperBound <= page.grille.lignes
                    && cs.allSatisfy { c in ls.allSatisfy { !prises.contains($0 * 100 + c) } }
            }
            if p.cases.colonnes < m.colonnes {
                XCTAssertFalse(libre(colonnes.upperBound..<(colonnes.upperBound + 1), lignes)
                    || libre((colonnes.lowerBound - 1)..<colonnes.lowerBound, lignes), "case perdue à côté de \(p.ref) : \(dit)",
                               file: file, line: line)
            }
            if p.cases.lignes < m.lignes {
                XCTAssertFalse(libre(colonnes, lignes.upperBound..<(lignes.upperBound + 1))
                    || libre(colonnes, (lignes.lowerBound - 1)..<lignes.lowerBound), "case perdue au-dessus ou sous \(p.ref) : \(dit)",
                               file: file, line: line)
            }
        }
    }

    /// Une carte seule sur un grand écran s'arrête à son plafond, garde ses cases à leur taille et se centre.
    /// Les cartes à droite d'une page plein cadre : ni celle qui est à gauche, ni une refusée, dans la grille, sans recouvrement.
    func testLePanneauDeDroite() {
        let cartes = C.cartes.map { c in var c = c; if c.ref == C.services { c.presence = .jamais }; return c }
        for e in [large, ultra] {
            let page = AdaptationMur.panneau(cartes, aDire: [C.musique, C.caisse], urgentes: [], sans: C.musique, ecran: e)
            let refs = page.placements.map(\.ref)
            XCTAssertFalse(refs.isEmpty)
            XCTAssertFalse(refs.contains(C.musique), "la carte de gauche ne revient pas à droite")
            XCTAssertFalse(refs.contains(C.services), "refusée")
            var prises = Set<Int>()
            for p in page.placements {
                for c in p.colonne..<(p.colonne + p.cases.colonnes) {
                    for l in p.ligne..<(p.ligne + p.cases.lignes) {
                        XCTAssertTrue(c < page.grille.colonnes && l < page.grille.lignes, "hors grille")
                        XCTAssertTrue(prises.insert(l * 100 + c).inserted, "superposées")
                    }
                }
            }
        }
    }

    func testUneCarteSeuleGardeSonPlafondEtSeCentre() {
        let seule = [CarteRangee(ref: C.rdv, formes: [.large, .tall, .medium, .small], presence: .toujours)]
        for e in [large, ultra, hauteur] {
            let page = AdaptationMur.ranger(seule, aDire: [], urgentes: [], ecran: e).premiere
            XCTAssertEqual(page.placements.map(\.cases.colonnes), [2])
            XCTAssertEqual(page.placements.map(\.cases.lignes), [2])
            let cadre = page.grille.cadre(page.placements[0])
            XCTAssertEqual(cadre.midX, e.grille.zone.width / 2, accuracy: 0.01)
            XCTAssertEqual(cadre.midY, e.grille.zone.height / 2, accuracy: 0.01)
            XCTAssertEqual(cadre.width, e.grille.taille(colonnes: 2, lignes: 2).width, accuracy: 0.01)
        }
    }

    /// Le plafond déclaré est respecté : la météo monte à 3 × 2 là où une carte ordinaire s'arrête à 2 × 2.
    func testUnPlafondDeclarePermetPlus() {
        let seule = [CarteRangee(ref: C.rdv, formes: [.large, .tall, .medium], presence: .toujours)]
        let plafonds = [C.rdv: Etendue(colonnes: 3, lignes: 2)]
        let page = AdaptationMur.ranger(seule, aDire: [], urgentes: [], ecran: large, plafonds: plafonds).premiere
        XCTAssertEqual(page.placements.map(\.forme), [.large])
        assertSerree(page, "plafond 3 × 2", plafonds: plafonds)
    }

    /// Sur la référence 16:9, le plafond ne change rien : une carte seule garde la taille qu'elle avait.
    func testLaReferenceNeChangePas() {
        let seule = [CarteRangee(ref: C.rdv, formes: [.large, .tall, .medium], presence: .toujours)]
        let page = AdaptationMur.ranger(seule, aDire: [], urgentes: [], ecran: .reference).premiere
        XCTAssertEqual(page.grille, .mur)
        XCTAssertEqual(page.placements.first?.cases.colonnes, 5)
    }

    /// Une carte sans contenu reste petite ; la même avec contenu monte à son plafond. La référence l'ignore.
    func testUneCarteSansContenuGardeSaPlusPetiteForme() {
        let seule = [CarteRangee(ref: C.rdv, formes: [.large, .tall, .medium, .small], presence: .toujours)]
        for e in [large, ultra, hauteur] {
            let page = AdaptationMur.ranger(seule, aDire: [], urgentes: [], ecran: e, vides: [C.rdv]).premiere
            XCTAssertEqual(page.placements.map(\.forme), [.small])
            XCTAssertEqual(page.placements.map(\.cases.colonnes), [1])
            XCTAssertEqual(page.placements.map(\.cases.lignes), [1])
        }
        let reference = AdaptationMur.ranger(seule, aDire: [], urgentes: [], ecran: .reference, vides: [C.rdv]).premiere
        XCTAssertEqual(reference.placements.first?.cases.colonnes, 5)
    }

    // MARK: Mur posé à la case

    private let declarations: FormesDeclarees = [
        C.musique: [.large, .wide, .medium], C.caisse: [.medium, .small, .large, .colonne, .tall],
        C.rdv: [.medium, .small, .large, .colonne, .tall], C.services: [.medium, .small, .large, .colonne, .tall],
    ]
    private let pose = DispositionMur(poses: [
        PoseWidget(ref: C.musique, page: .premiere, colonne: 0, ligne: 0, forme: .large),
        PoseWidget(ref: C.caisse, page: .premiere, colonne: 3, ligne: 0, forme: .medium),
        PoseWidget(ref: C.rdv, page: .premiere, colonne: 3, ligne: 1, forme: .medium),
        PoseWidget(ref: C.services, page: .masque, colonne: 0, ligne: 0, forme: .medium),
    ])

    private func poser(_ e: PlanCanevas, complements: [WidgetRef] = [C.services]) -> AffichageMur.Page {
        AdaptationMur.poser(pose, declarations: declarations, complements: complements, verrous: [C.musique], ecran: e).premiere
    }

    /// Les poses de la personne gardent leur case ; les colonnes en plus se comblent.
    func testLesPosesRestentEtLeResteSeComble() {
        for e in [large, ultra, quatreTiers] {
            let page = poser(e)
            for voulue in pose.placements(page: .premiere) {
                XCTAssertTrue(page.placements.contains(voulue), "\(voulue.ref.cle) sur \(e.canevas)")
            }
            XCTAssertTrue(page.placements.contains { $0.ref == C.services })
            // La carte ajoutée s'arrête à son plafond : il peut rester de la place à côté d'elle, jamais de chevauchement.
            let prises = page.placements.flatMap { p in
                (p.colonne..<(p.colonne + p.cases.colonnes)).flatMap { c in (p.ligne..<(p.ligne + p.cases.lignes)).map { $0 * 100 + c } }
            }
            XCTAssertEqual(prises.count, Set(prises).count, "superposées : \(e.canevas)")
            XCTAssertTrue(page.placements.allSatisfy { $0.cases.colonnes <= 3 && $0.cases.lignes <= 2 }, "plafond : \(e.canevas)")
        }
    }

    /// Rien à ajouter : les cartes de la personne gardent leur taille, au milieu.
    func testSansComplementLeGroupeSeCentre() {
        let page = poser(large, complements: [])
        XCTAssertEqual(page.grille.colonnes, 5)
        XCTAssertEqual(page.placements, pose.placements(page: .premiere))
        XCTAssertEqual(page.grille.largeurColonne, large.grille.largeurColonne, accuracy: 0.01)
        XCTAssertGreaterThan(page.grille.marge.width, 0)
        assertPleine(page, "sans complément")
    }

    /// Un écran en hauteur : ce qui ne tient plus se recompose, tout le monde reste là.
    func testEnHauteurLaPageSeRecompose() {
        let page = poser(hauteur)
        XCTAssertEqual(Set(page.placements.map(\.ref)), [C.musique, C.caisse, C.rdv, C.services])
        XCTAssertEqual(page.placements.first?.ref, C.musique)
        assertPleine(page, "en hauteur")
    }

    /// Un mur sans carte reste sans carte : il dit quoi faire.
    func testUnMurVideResteVide() {
        let vide = DispositionMur(poses: [PoseWidget(ref: C.services, page: .masque, colonne: 0, ligne: 0, forme: .medium)])
        XCTAssertTrue(AdaptationMur.poser(vide, declarations: declarations, complements: [C.services], verrous: [], ecran: large)
            .premiere.placements.isEmpty)
    }

    // MARK: Rien ne s'écrit

    /// Passer par tous les écrans ne touche ni au fichier ni au rangement ; revenir à la référence redonne le mur d'origine.
    @MainActor func testChangerDEcranNEcritRien() throws {
        let dossier = FileManager.default.temporaryDirectory.appending(path: "affichage-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dossier) }
        for rangement in [false, true] {
            let fichier = dossier.appending(path: "mur-\(rangement).json")
            let mur = ModeleDispositionMur(magasin: MagasinDispositionMur(fichier: fichier), preferencesP3: nil, murNeuf: .parDefaut,
                                           rangementActif: rangement)
            let octets = try? Data(contentsOf: fichier)
            let avant = mur.affichage(.reference), range = mur.rangement, disposition = mur.disposition
            for e in ecrans { mur.ecran = e; XCTAssertFalse(mur.affichage(e).premiere.placements.isEmpty) }
            XCTAssertEqual(try? Data(contentsOf: fichier), octets)
            XCTAssertEqual(mur.rangement, range)
            XCTAssertEqual(mur.disposition, disposition)
            XCTAssertEqual(mur.affichage(.reference), avant)
            XCTAssertEqual(avant.premiere.placements, mur.resultat.disposition.placements(page: .premiere))
        }
    }

    // MARK: Le temps de calcul

    /// Douze colonnes et quinze cartes qui acceptent toutes les formes : le calcul reste borné (`noeudsMaximum`).
    func testLeCalculResteBorne() {
        let cartes = (0..<15).map { CarteRangee(ref: .pluginPrincipal("t\($0)"), formes: CompositionMur.ordreDesFormes,
                                                presence: .toujours, verrou: $0 == 2) }
        for e in [PlanCanevas.pour(CGSize(width: 9000, height: 1000)), .pour(CGSize(width: 500, height: 2000)), quatreTiers] {
            let debut = Date()
            let vu = AdaptationMur.ranger(cartes, aDire: [], urgentes: [], ecran: e)
            XCTAssertLessThan(Date().timeIntervalSince(debut), 0.4, "\(e.canevas)")
            assertPleine(vu.premiere, "\(e.canevas)")
        }
    }
}
