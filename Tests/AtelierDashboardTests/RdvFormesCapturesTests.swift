import XCTest
import SwiftUI
@testable import AtelierDashboard

// La tuile « Rendez-vous » dans CHACUNE de ses formes, avec des données datées : en cours, bientôt, journée entière, deux à la
// même heure, rien… Le banc commun (`--capture-banc --cas`) ne date pas ses rendez-vous : ici les heures sont vraies, comptées
// depuis l'instant figé des horloges. Noms FICTIFS. Sortie : `RDV_FORMES_DIR` ou `build/snapshots/rdv-formes`.
@MainActor
final class RdvFormesCapturesTests: XCTestCase {

    /// L'instant que lisent les horloges : un mardi à 10 h 20 (heure locale).
    static let maintenant: Date = {
        var c = DateComponents(); c.year = 2027; c.month = 3; c.day = 9; c.hour = 10; c.minute = 20
        return Calendar.current.date(from: c)!
    }()

    private var dossier: URL {
        if let d = ProcessInfo.processInfo.environment["RDV_FORMES_DIR"] { return URL(fileURLWithPath: d) }
        return DossierSnapshots.url("rdv-formes")
    }

    /// Un rendez-vous `dans` minutes après l'instant figé, `jours` plus tard, d'une durée de `duree` minutes.
    static func rdv(_ titre: String, jours: Int = 0, heure: (Int, Int)? = nil, dans: Int? = nil, duree: Int = 45,
                    lieu: String = "", atelier: Bool = false, journee: Bool = false) -> Appointment {
        let cal = Calendar.current
        let jour = cal.date(byAdding: .day, value: jours, to: cal.startOfDay(for: maintenant))!
        var debut = heure.map { cal.date(bySettingHour: $0.0, minute: $0.1, second: 0, of: jour)! } ?? jour
        if let dans { debut = maintenant.addingTimeInterval(TimeInterval(dans * 60)) }
        let fin = journee ? cal.date(byAdding: .day, value: 1, to: jour)! : debut.addingTimeInterval(TimeInterval(duree * 60))
        let etiquettes = EtiquettesRdv(maintenant: maintenant, calendar: cal)
        return Appointment(start: debut, end: fin, day: etiquettes.jour(debut), time: journee ? "" : etiquettes.heure(debut),
                           title: titre, place: lieu, source: "iCal", categorie: atelier ? .atelier : .perso)
    }

    static var scenarios: [(String, [Appointment])] {
        [
            ("journee", [
                rdv("Dentiste", heure: (16, 0), lieu: "Cabinet du centre"),
                rdv("Courses", heure: (18, 30), duree: 30),
                rdv("Déjeuner d'équipe", jours: 1, heure: (12, 30), duree: 90, lieu: "Chez Marcel"),
                rdv("Livraison de pièces", jours: 1, heure: (15, 0), atelier: true),
                rdv("Cinéma avec Jeanne", jours: 3, heure: (19, 0)),
                rdv("Contrôle technique", jours: 9, heure: (8, 15), lieu: "Garage des Platanes"),
                rdv("Révision du vélo", jours: 12, heure: (17, 0)),
            ]),
            ("un", [rdv("Dentiste", heure: (16, 0), lieu: "Cabinet du centre")]),
            ("en-cours", [
                rdv("Atelier soudure avec Léon Vasseur", heure: (9, 45), duree: 75, lieu: "Atelier", atelier: true),
                rdv("Appel fournisseur", heure: (14, 0), duree: 20),
                rdv("Déjeuner d'équipe", jours: 1, heure: (12, 30)),
            ]),
            ("bientot", [
                rdv("Appel avec le fournisseur", dans: 25, duree: 30),
                rdv("Courses", heure: (18, 30)),
            ]),
            ("journee-entiere", [
                rdv("Congés", jours: 0, journee: true),
                rdv("Anniversaire de Jeanne", jours: 1, journee: true),
                rdv("Dentiste", jours: 3, heure: (16, 0)),
            ]),
            ("meme-heure", [
                rdv("Appel avec le fournisseur", heure: (14, 0)),
                rdv("Livraison du matériel", heure: (14, 0), lieu: "Atelier", atelier: true),
                rdv("Courses", heure: (18, 30)),
            ]),
            ("plus-tard", [rdv("Bilan de l'année", jours: 4, heure: (9, 30)), rdv("Vœux", jours: 300, heure: (18, 0))]),
            ("long", [
                rdv("Réunion de préparation du déménagement de l'atelier avec le propriétaire, le transporteur et les voisins",
                    heure: (11, 30), lieu: "Résidence Les Jardins du Lot, bâtiment C, troisième étage à gauche"),
                rdv("Donaudampfschifffahrtsgesellschaft Besprechung", heure: (15, 0)),
                rdv("Anticonstitutionnellementissimement-2042", jours: 1, heure: (9, 0)),
            ]),
            ("rien", []),
        ]
    }

    private struct Tuile: View {
        @Namespace private var ns
        let p: Palette
        let d: DisplayState
        let forme: Forme
        var body: some View {
            let taille = forme.taille()
            let geometrie = GeometrieGrille(colonnes: forme.cases.colonnes, lignes: forme.cases.lignes, gouttiere: 16, zone: taille)
            GrilleVue(p: p, d: d, ns: ns, placements: [Placement(ref: .natif(.rdv), forme: forme, colonne: 0, ligne: 0)],
                      geometrie: geometrie)
                .frame(width: taille.width, height: taille.height, alignment: .topLeading)
                .padding(16)
                .background(p.bg)
        }
    }

    private func capturer(_ nom: String, _ d: DisplayState, forme: Forme, sombre: Bool,
                          instant: Date = RdvFormesCapturesTests.maintenant) throws {
        let p: Palette = sombre ? .night : .day
        let taille = forme.taille()
        let cadre = CGSize(width: taille.width + 32, height: taille.height + 32)
        let echelle: CGFloat = 2
        let vue = Tuile(p: p, d: d, forme: forme)
            .environment(\.instantFige, instant)
            .environment(\.colorScheme, sombre ? .dark : .light)
            .scaleEffect(echelle)
            .frame(width: cadre.width * echelle, height: cadre.height * echelle)
        let png = try XCTUnwrap(CaptureBanc.dessiner(AnyView(vue), taille: CGSize(width: cadre.width * echelle,
                                                                               height: cadre.height * echelle), sombre: sombre))
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        try png.write(to: dossier.appending(path: "\(nom)-\(forme.rawValue)-\(sombre ? "sombre" : "clair").png"))
    }

    func testChaqueFormeDansChaqueSituation() throws {
        Fonts.register()
        for (nom, rdv) in Self.scenarios {
            var d = CaptureBanc.journee
            d.appointments = rdv
            for forme in [Forme.small, .medium, .colonne, .tall, .large] {
                for sombre in [false, true] { try capturer(nom, d, forme: forme, sombre: sombre) }
            }
        }
        // Les cas d'exception communs du banc, sur CE widget seulement, à l'instant figé du banc.
        for (nom, etat) in CaptureBanc.casExceptions {
            for forme in [Forme.small, .medium, .colonne, .tall, .large] {
                for sombre in [false, true] {
                    try capturer("cas-" + nom, etat, forme: forme, sombre: sombre,
                                 instant: Date(timeIntervalSinceReferenceDate: 800_000_000))
                }
            }
        }
    }
}
