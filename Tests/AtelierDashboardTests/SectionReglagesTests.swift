import XCTest
import AppKit
@testable import AtelierDashboard

// La fenêtre de Réglages est UNE (P3), et depuis la refonte (PLAN §1.10, D-R4) elle tient en SEPT entrées et trois groupes, ceux
// de la planche de référence. Chaque réglage a un seul endroit.
final class SectionReglagesTests: XCTestCase {

    func testSeptEntreesDansLOrdreDeLaPlanche() {
        XCTAssertEqual(SectionReglages.sections(vendu: false).map(\.titre),
                       ["Général", "Disposition", "Thèmes", "Plugins", "Connexions", "Notifications", "Avancé"])
    }

    func testTroisGroupesCommeLaPlanche() {
        XCTAssertEqual(SectionReglages.groupes(vendu: false).map(\.titre), ["Le mur", "Ce qui le nourrit", "Le Mac"])
        XCTAssertEqual(SectionReglages.groupes(vendu: false).map { $0.sections.map(\.titre) },
                       [["Général", "Disposition", "Thèmes"], ["Plugins", "Connexions"], ["Notifications", "Avancé"]])
        XCTAssertEqual(SectionReglages.groupes.flatMap(\.sections), SectionReglages.allCases, "chaque entrée est dans UN groupe, dans l'ordre")
    }

    func testNotificationsNeParaitQuUneFois() {
        XCTAssertEqual(SectionReglages.allCases.filter { $0.titre == "Notifications" }, [.notifications])
    }

    func testChaqueSectionAUnTitreUnSlugEtUneIconeUniques() {
        let toutes = SectionReglages.allCases
        XCTAssertEqual(Set(toutes.map(\.titre)).count, toutes.count, "deux sections de même titre")
        XCTAssertEqual(Set(toutes.map(\.id)).count, toutes.count, "deux sections de même slug")
        XCTAssertEqual(Set(toutes.map(\.icone)).count, toutes.count, "deux sections de même icône")
    }

    func testLesSlugsOntLeurNomStable() {
        XCTAssertEqual(SectionReglages.sections(vendu: false).map(\.rawValue),
                       ["general", "disposition", "themes", "plugins", "connexions", "notifications", "avance"])
    }

    func testChaqueSectionDitCeQuOnYRegle() {
        for s in SectionReglages.allCases {
            XCTAssertFalse(s.titre.isEmpty); XCTAssertFalse(s.resume.isEmpty)
            XCTAssertTrue(s.resume.hasSuffix("."), "« \(s.resume) » : une phrase, comme la planche")
        }
    }

    func testLesSousTitresDeLaPlancheSontLesSiens() {
        XCTAssertEqual(SectionReglages.plugins.resume, "Ce qui nourrit le mur : livré avec l'app, ou ajouté par toi.")
        XCTAssertEqual(SectionReglages.disposition.resume, "Ce que montre le mur, et où.")
        XCTAssertEqual(SectionReglages.general.resume, "Le mur, son écran et ses habitudes.")
        // Bibliothèque des connecteurs (30/11) : le sous-titre de la maquette.
        XCTAssertEqual(SectionReglages.connexions.resume,
                       "Un compte se connecte une fois, et tous les plugins qui en ont besoin s'en servent. Les secrets restent dans le trousseau du Mac.")
    }

    func testLesAnciennesPagesNeSontPlusDesEntrees() {
        // Musique, Services, Raccourcis, Cookies, Autorisations : les réglages de leur plugin ; Versions : dans chaque fiche.
        let slugs = Set(SectionReglages.allCases.map(\.rawValue))
        for ancien in ["musique", "services", "raccourcis", "cookie-sync", "autorisations", "versions", "widgets", "apparence"] {
            XCTAssertFalse(slugs.contains(ancien), "« \(ancien) » n'est plus une entrée du rail")
        }
    }

    func testUnProduitVenduALaPageLicenceEtRienDAutreNeBouge() {
        XCTAssertEqual(SectionReglages.sections(vendu: true), SectionReglages.sections(vendu: false) + [.licence])
        XCTAssertEqual(SectionReglages.groupes(vendu: true).flatMap(\.sections), SectionReglages.sections(vendu: true))
        XCTAssertEqual(SectionReglages.groupes(vendu: true).last?.sections, [.notifications, .avance, .licence])
    }

    // MARK: Les liens directs

    func testUneCibleParDefautOuvreGeneral() {
        XCTAssertEqual(CibleReglages.general, CibleReglages(.general))
        XCTAssertNil(CibleReglages.general.fiche)
        XCTAssertNil(CibleReglages.general.sousPage)
    }

    // Le voyant des cookies ouvre la fiche et la page des cookies : avec son unité, dans `ModuleCookiesTests` (P2c).

    func testLeBoutonServicesOuvreLaFicheEtLaPageDesServices() {
        XCTAssertEqual(CibleReglages.services.section, .plugins)
        XCTAssertEqual(CibleReglages.services.fiche, "natif:services")
        XCTAssertEqual(CibleReglages.services.sousPage?.id, "services")
    }
}
