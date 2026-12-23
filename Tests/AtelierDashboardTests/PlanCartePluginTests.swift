import XCTest
import AppKit
import SwiftUI
import MonitorEngine
@testable import AtelierDashboard

// La mise en page des cartes de plugin : pure, vérifiée sur TOUTES les formes et tous les nombres de lignes.
final class PlanCartePluginTests: XCTestCase {

    private let formes: [Forme] = [.small, .medium, .wide, .tall, .large, .full]

    func testChaqueFormeADeLaPlaceUtile() {
        for f in formes {
            XCTAssertGreaterThan(PlanCartePlugin.hauteurUtile(f), 100, "\(f)")
            XCTAssertGreaterThan(PlanCartePlugin.largeurUtile(f), 100, "\(f)")
        }
    }

    func testUneListeNeDepasseJamaisSaCarte() {
        for f in formes {
            // Des boutons d'action n'existent que dans les formes hautes : ailleurs la vue ne les réserve pas.
            for avecActions in [false, true] where !avecActions || PlanCartePlugin.formesAvecActions.contains(f) {
                for avecTitre in [false, true] {
                    for n in 0...14 {
                        let g = PlanCartePlugin.liste(forme: f, nombre: n, avecActions: avecActions, avecTitre: avecTitre)
                        let tag = "\(f) n=\(n) actions=\(avecActions) titre=\(avecTitre)"
                        XCTAssertEqual(g.visibles + g.reste, n, tag)
                        XCTAssertLessThanOrEqual(g.visibles, g.colonnes * g.lignesParColonne, tag)
                        // Le total dessiné : les lignes d'une colonne, le titre, « et N autres », la rangée d'actions.
                        let lignes = min(g.lignesParColonne, Int((Double(g.visibles) / Double(g.colonnes)).rounded(.up)))
                        let dessine = CGFloat(lignes) * g.hauteurLigne + (avecTitre ? g.hauteurLigne : 0)
                            + (g.reste > 0 ? g.hauteurLigne : 0) + (avecActions ? PlanCartePlugin.hauteurActions : 0)
                        XCTAssertLessThanOrEqual(dessine, PlanCartePlugin.hauteurUtile(f) + 0.5, "\(tag) : \(dessine) pt pour \(PlanCartePlugin.hauteurUtile(f))")
                    }
                }
            }
        }
    }

    func testUneListeQuiTientToutNeDitPasEtNAutres() {
        let g = PlanCartePlugin.liste(forme: .tall, nombre: 3)
        XCTAssertEqual(g.reste, 0)
        XCTAssertEqual(g.visibles, 3)
        // Témoin : trop de lignes pour la forme → « et N autres » et rien de caché sans le dire.
        let trop = PlanCartePlugin.liste(forme: .medium, nombre: 12)
        XCTAssertGreaterThan(trop.reste, 0)
        XCTAssertEqual(trop.visibles + trop.reste, 12)
    }

    /// Un bandeau à deux colonnes partage ses lignes (3 + 2) : cinq lignes dans la première colonne laissaient la
    /// moitié de la carte vide. Sous quatre lignes, une seule colonne prend toute la largeur.
    func testLesColonnesDUneListeSePartagentLesLignes() {
        for forme in [Forme.wide, .full] {
            for n in 1...5 {
                let g = PlanCartePlugin.liste(forme: forme, nombre: n)
                XCTAssertEqual(g.visibles, n, "\(forme) \(n) lignes")
                XCTAssertEqual(g.reste, 0)
                XCTAssertGreaterThanOrEqual(g.colonnes * g.lignesParColonne, n, "\(forme) \(n) : une ligne n'a pas de place")
                if n < 4 { XCTAssertEqual(g.colonnes, 1, "\(forme) \(n) lignes : une seule colonne") }
                else { XCTAssertEqual(g.colonnes, 2); XCTAssertEqual(g.lignesParColonne, (n + 1) / 2, "\(forme) \(n) lignes") }
            }
        }
        // Une forme à une colonne ne change pas.
        XCTAssertEqual(PlanCartePlugin.liste(forme: .tall, nombre: 3).colonnes, 1)
    }

    func testLesActionsNeSontMontreesQueDansLesFormesHautes() {
        for f in formes {
            let n = PlanCartePlugin.actionsVisibles(forme: f, accordees: 5)
            if PlanCartePlugin.formesAvecActions.contains(f) {
                XCTAssertEqual(n, PlanCartePlugin.actionsMax, "\(f)")
            } else {
                XCTAssertEqual(n, 0, "\(f) : aucun bouton là où il n'y a pas la place")
            }
            XCTAssertEqual(PlanCartePlugin.actionsVisibles(forme: f, accordees: 0), 0)
        }
        XCTAssertEqual(PlanCartePlugin.formesAvecActions, [.tall, .large, .full])
    }

    func testLeTexteAAuMoinsUneLigneEtLaPoliceCroitAvecLaForme() {
        var precedente: CGFloat = 0
        for f in [Forme.small, .medium, .wide, .tall, .large, .full] {
            for avecActions in [false, true] {
                XCTAssertGreaterThanOrEqual(PlanCartePlugin.texte(f, avecActions: avecActions, avecTitre: true).lignes, 1, "\(f)")
            }
            let police = PlanCartePlugin.texte(f).police
            XCTAssertGreaterThanOrEqual(police, precedente, "\(f)")
            precedente = police
        }
    }

    func testLaJaugeEtLeChiffreSontLisiblesDeLoin() {
        XCTAssertGreaterThanOrEqual(PlanCartePlugin.stat(.small).valeur, 40)
        XCTAssertGreaterThan(PlanCartePlugin.stat(.full).valeur, PlanCartePlugin.stat(.small).valeur)
        for f in formes {
            switch PlanCartePlugin.jauge(f) {
            case .anneau(let d), .anneauEtTexte(let d):
                XCTAssertLessThanOrEqual(d, PlanCartePlugin.hauteurUtile(f), "\(f) : l'anneau déborde")
            case .barre: break
            }
        }
    }

    func testLesNombresSeLisentEnFrancaisEtNePlantentJamais() {
        XCTAssertEqual(PlanCartePlugin.nombre(73), "73")
        XCTAssertEqual(PlanCartePlugin.nombre(73.5), "73,5")
        XCTAssertEqual(PlanCartePlugin.nombre(-0.04), "0")
        XCTAssertEqual(PlanCartePlugin.nombre(.nan), "–")
        XCTAssertEqual(PlanCartePlugin.nombre(.infinity), "–")
        for extreme in [1e15, 1e20, 1e308, -1e308, .greatestFiniteMagnitude, 9.2e18, Double(Int.max), Double(Int.min)] {
            let s = PlanCartePlugin.nombre(extreme)
            XCTAssertFalse(s.isEmpty, "\(extreme)")
            XCTAssertFalse(s.contains("."), "\(extreme) → \(s) : séparateur décimal anglais")
        }
    }

    func testChaquePictogrammeExisteDansLeSysteme() {
        let noms = StatutPlugin.allCases.map(PlanCartePlugin.pictogramme)
            + TendancePlugin.allCases.map { PlanCartePlugin.tendance($0).symbole }
            + ["moon.zzz.fill", "puzzlepiece.extension"]
        for n in noms {
            XCTAssertNotNil(NSImage(systemSymbolName: n, accessibilityDescription: nil), "« \(n) » n'est pas un symbole SF")
        }
        for s in StatutPlugin.allCases { XCTAssertFalse(PlanCartePlugin.mot(s).isEmpty) }
    }

    func testLEtatNeSeDitJamaisParLaSeuleCouleur() {
        // Chaque statut a un pictogramme ET un mot distincts (daltonisme, mur vu de loin).
        XCTAssertEqual(Set(StatutPlugin.allCases.map(PlanCartePlugin.pictogramme)).count, StatutPlugin.allCases.count)
        XCTAssertEqual(Set(StatutPlugin.allCases.map(PlanCartePlugin.mot)).count, StatutPlugin.allCases.count)
    }

    // MARK: Replis d'une ligne (captures V3 : « CAISSE SQUA… », « 1640 € s… »)

    func testUnNomSeReplieAuxPointsPuisAuxMots() {
        XCTAssertEqual(PlanCartePlugin.replis("Caisse Square · Atelier", auxMots: true),
                       ["Caisse Square · Atelier", "Caisse Square", "Caisse"])
        XCTAssertEqual(PlanCartePlugin.replis("A · B · C", auxMots: false), ["A · B · C", "A · B", "A"],
                       "de droite à gauche, un morceau à la fois")
    }

    func testUnDetailGardeSesEspacesTellesQuEllesArrivent() {
        // L'espace insécable entre le chiffre et « € » reste : aucune espace n'est réécrite, et le détail ne se coupe
        // qu'aux points (jamais aux mots : « moy. 95 » sans son unité ne dirait plus rien).
        let detail = "moy. 95\u{A0}€/j · 1\u{A0}640\u{A0}€ sur 2\u{A0}000\u{A0}€ ce mois"
        XCTAssertEqual(PlanCartePlugin.replis(detail, auxMots: false), [detail, "moy. 95\u{A0}€/j"])
    }

    func testUnTexteSansCoupeNaQuUneVersionEtLeVideAucune() {
        XCTAssertEqual(PlanCartePlugin.replis("Caisse", auxMots: true), ["Caisse"])
        XCTAssertEqual(PlanCartePlugin.replis("  Caisse  ", auxMots: false), ["Caisse"], "les bords sont retirés")
        XCTAssertEqual(PlanCartePlugin.replis("", auxMots: true), [])
        XCTAssertEqual(PlanCartePlugin.replis(" · ", auxMots: true), ["·"], "un point seul ne laisse pas de version vide")
        XCTAssertEqual(PlanCartePlugin.replis("A ·· B", auxMots: false), ["A ·· B", "A ·", "A"], "jamais deux fois la même")
    }

    // MARK: Marge (captures V3 : la carte du plugin débordait de 4 pt à gauche des tuiles natives)

    func testLaCarteDuPluginPrendLaMargeDeLaTuileNative() {
        for f in formes {
            XCTAssertEqual(PlanCartePlugin.marge(f), f.margeTuile, "\(f)")
        }
        // Les valeurs que les tuiles natives avaient avant la règle commune : elles ne bougent pas.
        XCTAssertEqual(Forme.small.margeTuile, Compacte.marge)
        XCTAssertEqual(Forme.wide.margeTuile, MusiqueBandeau.marge)
        XCTAssertEqual(Forme.small.margeTuile, 12)
        XCTAssertEqual(Forme.wide.margeTuile, 16)
        XCTAssertEqual(Forme.medium.margeTuile, 18, "la `card` des natifs")
        XCTAssertEqual(Forme.tall.margeTuile, 18)
        XCTAssertEqual(Forme.large.margeTuile, 16, "le héros, `cardFill`")
        XCTAssertEqual(Forme.full.margeTuile, 16)
    }

    // MARK: La réserve de la caisse Square en petite tuile (re-revue Codex du 26/11)

    /// En petite forme, le détail d'un chiffre tient sur UNE ligne et `CartePluginVue` ne montre que la version qui TIENT
    /// (`ViewThatFits` entre les coupes de `replis`) : un avertissement trop long pour la ligne est remplacé par du vide,
    /// et la carte ambre ne dit plus pourquoi. La caisse Square écrit ses réserves « COURT · complet » ; ce test mesure,
    /// avec la vraie police et la vraie largeur de la petite tuile, que chaque COURT (lu dans les sources du plugin, pas
    /// recopié) tient sur la ligne, et que le complet, lui, n'y tient pas : la mesure sait donc dire non.
    @MainActor
    func testLesPhrasesCourtesDeLaCaisseSquareTiennentSurLaLigneDeLaPetiteTuile() throws {
        Fonts.register()
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("plugin-sdk/exemples/square-caisse/src/caisse.rs")
        let rust = try String(contentsOf: source, encoding: .utf8)
        let motif = try NSRegularExpression(pattern: #"pub const (COURT_[A-Z_]+): &str = "([^"]+)";"#)
        let courts = motif.matches(in: rust, range: NSRange(rust.startIndex..., in: rust)).compactMap { m -> (String, String)? in
            guard let nom = Range(m.range(at: 1), in: rust), let phrase = Range(m.range(at: 2), in: rust) else { return nil }
            return (String(rust[nom]), String(rust[phrase]))
        }
        XCTAssertGreaterThanOrEqual(courts.count, 2, "les phrases courtes du plugin sont lues dans ses sources")

        let g = PlanCartePlugin.stat(.small)
        XCTAssertEqual(g.lignesDetail, 1, "la petite tuile ne donne qu'une ligne au détail : c'est ce qui rend la borne dure")
        let place = PlanCartePlugin.largeurUtile(.small)
        func largeur(_ texte: String) -> CGFloat {
            NSHostingView(rootView: Text(verbatim: texte).font(Typo.sans(g.detail)).lineLimit(1).fixedSize()).fittingSize.width
        }
        for (nom, phrase) in courts {
            XCTAssertLessThanOrEqual(largeur(phrase), place, "\(nom) : « \(phrase) » dépasse les \(place) pt de la petite tuile")
        }
        // Le témoin négatif : la phrase complète d'une réserve ne tient pas sur la ligne (sinon la mesure ne prouverait rien).
        XCTAssertGreaterThan(largeur("Lecture partielle · le jour lui-même est incomplet"), place)
    }
}
