import XCTest
import MonitorEngine
@testable import AtelierDashboard

// La page Disposition (PLAN §1.10, D-R9) : les phrases et les cases qui ne dépendent que des données sont calculées par
// `PlanDisposition`, pur, jamais par la vue.
final class PlanDispositionTests: XCTestCase {

    // MARK: Les onglets

    func testSeulHorsDuMurDitSonCompte() {
        XCTAssertEqual(PlanDisposition.titreOnglet(.premiere, nombre: 3), "Page 1", "une page du mur se voit en l'ouvrant")
        XCTAssertEqual(PlanDisposition.titreOnglet(.seconde, nombre: 0), "Page 2")
        XCTAssertEqual(PlanDisposition.titreOnglet(.masque, nombre: 2), "Hors du mur (2)")
        XCTAssertEqual(PlanDisposition.titreOnglet(.masque, nombre: 0), "Hors du mur", "zéro n'est pas dit : « (0) » ne dit rien")
    }

    // MARK: La source et la version sous le titre de la tuile

    func testUneUniteOfficielleEtUneUniteDeLAtelierNeSeDisentPasPareil() {
        XCTAssertEqual(PlanDisposition.sourceNative(portee: .publique, version: "1.1.0"), "Plugin officiel, version 1.1.0")
        XCTAssertEqual(PlanDisposition.sourceNative(portee: .atelier, version: "2.0.1"), "Plugin de l'atelier, version 2.0.1")
    }

    func testUneVersionInconnueNEstJamaisInventee() {
        XCTAssertNil(PlanDisposition.sourceNative(portee: .publique, version: nil))
        XCTAssertNil(PlanDisposition.sourceNative(portee: .atelier, version: ""))
        XCTAssertNil(PlanDisposition.sourcePlugin(version: nil))
        XCTAssertNil(PlanDisposition.sourcePlugin(version: ""))
    }

    func testUnPluginDuDossierEstCeluiQueLaPersonneAAjoute() {
        XCTAssertEqual(PlanDisposition.sourcePlugin(version: "0.3.0-beta.2"), "Plugin ajouté par toi, version 0.3.0-beta.2")
    }

    func testLaVersionDUnPluginEstAssainieAvantDEtreDite() {
        // Le manifeste est écrit par un tiers : un retour à la ligne ou un contrôle ne passe pas dans une phrase de l'écran.
        let phrase = try? XCTUnwrap(PlanDisposition.sourcePlugin(version: "1.0.0\n\u{7}pirate"))
        XCTAssertFalse(phrase?.contains("\n") ?? true)
        XCTAssertFalse(phrase?.contains("\u{7}") ?? true)
    }

    // MARK: Les cases libres

    func testUnMurVideRendToutesSesCases() {
        let libres = PlanDisposition.casesLibres([])
        XCTAssertEqual(libres.count, GeometrieGrille.mur.colonnes * GeometrieGrille.mur.lignes)
        XCTAssertEqual(Set(libres).count, libres.count, "aucune case dite deux fois")
    }

    func testUneTuileCouvreToutesLesCasesDeSaForme() {
        // `tall` = 2 × 2, posée en (colonne 1, ligne 0) : quatre cases prises.
        let libres = PlanDisposition.casesLibres([Placement(ref: .natif(.spotify), forme: .tall, colonne: 1, ligne: 0)])
        XCTAssertEqual(libres.count, GeometrieGrille.mur.colonnes * GeometrieGrille.mur.lignes - 4)
        for c in 1...2 { for l in 0...1 { XCTAssertFalse(libres.contains(.init(colonne: c, ligne: l)), "(\(c), \(l)) est prise") } }
        XCTAssertTrue(libres.contains(.init(colonne: 0, ligne: 0)))
    }

    func testLeMurPleinNAUneCaseLibre() {
        XCTAssertEqual(PlanDisposition.casesLibres([Placement(ref: .natif(.spotify), forme: .full, colonne: 0, ligne: 0)]), [])
    }

    func testUneTuileQuiDeborDeLaGrilleNeFaitPasPlanter() {
        // Un fichier se lit : une tuile écrite hors de la grille ne prend que les cases qui existent.
        let libres = PlanDisposition.casesLibres([Placement(ref: .natif(.spotify), forme: .large, colonne: 4, ligne: 1)])
        XCTAssertEqual(libres.count, GeometrieGrille.mur.colonnes * GeometrieGrille.mur.lignes - 1, "seule la case (4, 1) existe")
    }

    func testLesCasesLibresSontRangeesLigneParLigne() {
        let libres = PlanDisposition.casesLibres([])
        XCTAssertEqual(libres.first, .init(colonne: 0, ligne: 0))
        XCTAssertEqual(libres.last, .init(colonne: GeometrieGrille.mur.colonnes - 1, ligne: GeometrieGrille.mur.lignes - 1))
    }
}
