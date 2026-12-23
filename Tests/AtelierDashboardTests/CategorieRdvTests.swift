import XCTest
import MonitorEngine
@testable import AtelierDashboard

// La catégorie d'un rendez-vous vient de SA SOURCE (P3) : la fusion du mur (`AppModel.assemblerRdv`) pose celle que chaque
// source déclare sur ses rendez-vous, et l'affichage ne lit qu'elle. Aucun nom de source n'est comparé : un rendez-vous
// d'une source nommée « Square » n'est pas « atelier » parce qu'il s'appelle ainsi, ni « perso » parce qu'il ne l'est pas.
// Sources FACTICES, sans réseau.
@MainActor
final class CategorieRdvTests: XCTestCase {

    private final class SourceFactice: ModeleDUnite {
        let liste: [Appointment]
        let categorie: CategorieRdv
        init(_ liste: [Appointment], _ categorie: CategorieRdv) { self.liste = liste; self.categorie = categorie }
        func sourceRendezVous(maintenant: Date) -> SourceRendezVous? {
            SourceRendezVous(liste: liste, configuree: true, lecture: true, retrait: nil, categorie: categorie)
        }
    }

    private func rdv(_ titre: String, dans minutes: Double, source: String) -> Appointment {
        // Construits SANS catégorie (donc « perso » par défaut) : c'est la fusion qui doit poser celle de la source.
        Appointment(start: Date().addingTimeInterval(minutes * 60), end: Date().addingTimeInterval(minutes * 60 + 3600),
                    day: "Auj.", time: "10:00", title: titre, place: "", source: source)
    }

    func testLaFusionPoseLaCategorieQueLaSourceDeclare() {
        let m = AppModel()
        let club = CategorieRdv(id: "club", mot: "club", accent: false)
        m.modelesDesUnites = [SourceFactice([rdv("boutique", dans: 30, source: "Square")], .atelier),
                              SourceFactice([rdv("entraînement", dans: 60, source: "Square")], club)]
        m.assemblerRdv()
        let parTitre = Dictionary(uniqueKeysWithValues: m.display.appointments.map { ($0.title, $0.categorie) })
        XCTAssertEqual(parTitre["boutique"], .atelier)
        XCTAssertEqual(parTitre["entraînement"], club, "même nom de source, autre catégorie : c'est la source qui décide")
        XCTAssertEqual(m.display.appointments.map(\.title), ["boutique", "entraînement"], "l'ordre reste celui des heures")
    }

    func testLAffichageLitLaCategorie() {
        let a = rdv("x", dans: 10, source: "iCal").range(dans: .atelier)
        XCTAssertEqual(RdvCartePlan.motSource(a), "atelier")
        XCTAssertTrue(a.categorie.accent)
        XCTAssertEqual(RdvCartePlan.motSource(rdv("y", dans: 10, source: "Square")), "perso")
        XCTAssertFalse(CategorieRdv.perso.accent)
    }
}
