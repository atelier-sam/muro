import XCTest
import SwiftUI
import MonitorEngine
@testable import AtelierDashboard

/// La carte détaillée d'un plugin (tâche #82) : le plan (pur), et l'épreuve « aucune pièce ne sort de sa case » (chaque
/// pièce MESURÉE à la largeur que le plan lui donne tient dans la hauteur qu'il lui réserve ; la somme tient dans la zone).
@MainActor
final class CarteDetailPluginTests: XCTestCase {

    /// La zone de contenu de la carte plein écran au canevas : 960 − 2 × 34 de large, 540 − 2 × 34 − l'en-tête de haut.
    private let zone = CGSize(width: 892, height: 416)
    private typealias Plan = PlanCarteDetailPlugin

    // MARK: Le plan

    func testLaNuitDeLaMaquetteTientSansRienCacherDAutreQueLaFile() {
        let plan = Plan.calculer(FixturesCartesPlugin.nuit, zone: zone)
        XCTAssertEqual(plan.colonnes.map(\.masquees), [0, 0])
        // Le serveur (quatre places) est plus large que le Mac (trois).
        XCTAssertGreaterThan(plan.largeursColonnes[1], plan.largeursColonnes[0])
        guard case .liste(_, let visibles, let plus, _)? = plan.colonnes[1].pieces.last else { return XCTFail("liste") }
        XCTAssertGreaterThan(visibles, 0)
        // Ce qui ne tient pas est compté avec les dix que le plugin n'a pas écrits.
        XCTAssertEqual(plus, 8 - visibles + 10)
    }

    func testUneFileDeCinquanteLignesSeBorneEtDitLeReste() {
        let plan = Plan.calculer(FixturesCartesPlugin.fileLongue, zone: zone)
        let serveur = plan.colonnes[1]
        guard let liste = serveur.pieces.first(where: { if case .liste = $0 { true } else { false } }),
              case .liste(_, let visibles, let plus, _) = liste else { return XCTFail("la file doit rester montrée") }
        XCTAssertLessThan(visibles, 50)
        XCTAssertEqual(plus, 50 - visibles + 30)
    }

    func testHuitPlacesPassentSurDeuxRangeesPlutotQueDeDevenirIllisibles() {
        let places = FixturesCartesPlugin.libres(7)
        let (largeur, rangees) = Plan.largeurPlace(places, largeur: 420)
        XCTAssertEqual(rangees, 2)
        XCTAssertGreaterThanOrEqual(largeur, Plan.largeurPlaceMin)
        XCTAssertEqual(Plan.largeurPlace(FixturesCartesPlugin.libres(3), largeur: 420).1, 1)
    }

    func testLesPlacesPrennentLaLargeurDeLeurColonne() {
        // Colonne du Mac au canevas (deux places et la courte) : bien plus que les 104 pt fixes d'avant.
        let mac = FixturesCartesPlugin.libres(2)
        let (largeur, rangees) = Plan.largeurPlace(mac, largeur: 343)
        XCTAssertEqual(rangees, 1)
        XCTAssertGreaterThan(largeur, 104)
        XCTAssertLessThanOrEqual(largeur, Plan.largeurPlaceMax)
        // La rangée remplit sa colonne : lourdes + courte (deux tiers relevés à douze caractères, 17/12) + écarts.
        let remplie = 2 * largeur + Plan.largeurCourte(normale: largeur) + 2 * Plan.ecartPlaces
        XCTAssertLessThanOrEqual(remplie, 343)
        XCTAssertGreaterThan(remplie, 343 - 3)
        XCTAssertEqual(Plan.facteurCourte, 2.0 / 3.0, accuracy: 0.01)
        // Une colonne à une place ne fait pas une tuile géante.
        XCTAssertEqual(Plan.largeurPlace(FixturesCartesPlugin.libres(1, courte: false), largeur: 800).0, Plan.largeurPlaceMax)
    }

    func testUnePhraseNEstJamaisCoupeeAuMilieuDUnMot() {
        let phrases = [
            PhraseCarte(texte: "La file garde 1 fiche d'un processus arrêté, non comptée."),
            PhraseCarte(texte: "Mémoire critique sur la ferme :", accent: "plus aucun départ", suite: ", sauf la place courte, tant que la garde reste haute.", statut: .warn),
            PhraseCarte(texte: "Le Mac n'est pas en pause : un essai lancé maintenant part tout de suite."),
        ]
        for ph in phrases {
            let entiere = Plan.phraseComplete(ph)
            for largeur in stride(from: CGFloat(120), through: 900, by: 20) {
                let (v, lignes) = Plan.phraseQuiTient(ph, largeur: largeur)
                let dite = Plan.phraseComplete(v)
                XCTAssertLessThanOrEqual(lignes, 2, "\(dite) @\(largeur)")
                if dite != entiere {
                    // Une version plus courte : un début de la phrase écrite, qui s'arrête devant une espace ou une ponctuation.
                    let tete = dite.hasSuffix("…") ? String(dite.dropLast()) : dite
                    XCTAssertTrue(entiere.hasPrefix(tete), "« \(dite) » n'est pas un début de « \(entiere) »")
                    let suivant = entiere.dropFirst(tete.count).first
                    XCTAssertTrue(suivant.map { !$0.isLetter && !$0.isNumber } ?? true, "« \(dite) » coupe un mot (@\(largeur))")
                }
                // Assez de place pour deux lignes : jamais de version raccourcie pour rien.
                if Plan.lignesEstimees(caracteres: entiere.unicodeScalars.count, largeur: largeur, pictogramme: ph.statut != nil) <= 2 {
                    XCTAssertEqual(dite, entiere, "@\(largeur)")
                }
            }
        }
        // Situation 12 dans la colonne du Mac (343 pt utiles) : deux lignes, la phrase entière.
        let fiche = phrases[0]
        let (v, n) = Plan.phraseQuiTient(fiche, largeur: 343)
        XCTAssertEqual(Plan.phraseComplete(v), Plan.phraseComplete(fiche))
        XCTAssertEqual(n, 2)
    }

    func testLesHeuresDeLaFriseNeSeChevauchentJamais() {
        for (_, carte) in FixturesCartesPlugin.toutes {
            guard let f = carte.frise else { continue }
            let heures = Plan.heures(f, largeur: 800, fuseau: FixturesCartesPlugin.fuseau)
            for (a, b) in zip(heures, heures.dropFirst()) { XCTAssertGreaterThanOrEqual(b.x - a.x, Plan.largeurHeure) }
        }
        let nuit = Plan.heures(FixturesCartesPlugin.nuit.frise!, largeur: 800, fuseau: FixturesCartesPlugin.fuseau)
        XCTAssertEqual(nuit.first { $0.forte }?.texte, "02:05")
        XCTAssertTrue(nuit.contains { $0.texte == "04:41" })
    }

    func testNonMesureNEstJamaisDessineCommeZero() {
        let h = Plan.hauteursBarres([nil, 0, 2, 4])
        XCTAssertNil(h[0])
        XCTAssertEqual(h[1], 0)
        XCTAssertEqual(h[3], Plan.hauteurBarres)
        XCTAssertGreaterThanOrEqual(h[2] ?? 0, 3)
    }

    func testLesMotsQueLeDashboardEcrit() {
        XCTAssertEqual(Plan.motPlace(.libre), "libre")
        XCTAssertEqual(Plan.motPlace(.inconnue), "je ne sais pas")
        XCTAssertEqual(Plan.plus(1), "+ 1 autre")
        XCTAssertEqual(Plan.plus(12), "+ 12 autres")
        XCTAssertEqual(Plan.phraseComplete(PhraseCarte(texte: "Reprise à", accent: "04:41", suite: ", au plus tard 08:00")),
                       "Reprise à 04:41, au plus tard 08:00")
        XCTAssertEqual(Plan.phraseEcartees([EcarteeCarte(zone: "pied", piece: "graphe", inconnue: true)]),
                       "Une pièce « graphe » est inconnue de cette app : elle n'est pas dessinée.")
        XCTAssertEqual(Plan.etiquette(.priorite).mot, "priorité")
    }

    // MARK: La colonne du serveur du 17/12 (« On voit parfois 9 autres, des fois 11 »)

    /// Les lignes dessinées de la file principale (la première liste de la colonne) et son « + N ».
    private func filePrincipale(_ c: Plan.PlanColonne, _ colonne: ColonneCarte) -> (visibles: Int, plus: Int?)? {
        guard let k = colonne.pieces.firstIndex(where: { if case .liste = $0 { true } else { false } }) else { return nil }
        for p in c.pieces { if case .liste(k, let v, let plus, _) = p { return (v, plus) } }
        return nil
    }

    func testLaFileMontreAuMoinsTroisLignesDansLaFormeReelle() {
        for heures in [true, false] {
            let carte = FixturesCartesPlugin.serveurReel(heures: heures)
            let plan = Plan.calculer(carte, zone: zone)
            let file = filePrincipale(plan.colonnes[1], carte.colonnes[1])
            XCTAssertGreaterThanOrEqual(file?.visibles ?? 0, Plan.lignesGaranties, "24 h : \(heures)")
            // Ce qui ne se voit pas est compté : les 15 écrites moins les visibles, plus les 3 que le plugin n'a pas écrites.
            XCTAssertEqual(file?.plus, 15 - (file?.visibles ?? 0) + 3)
            // Le pied tient sur UNE rangée, même avec les vingt-quatre heures.
            XCTAssertEqual(Plan.planPied(carte.pied, largeur: zone.width).rangees.count, 1, "24 h : \(heures)")
        }
    }

    /// La règle principale : la longueur d'une phrase ne change jamais le nombre de lignes de la file (avant, une phrase qui
    /// passait sur deux ou trois lignes prenait la hauteur de la file : « des fois 9, des fois 11 »).
    func testLaLongueurDUnePhraseNeChangeJamaisLaFile() {
        let courte = "Deux fiches arrêtées."
        let longue = "Mémoire critique sur la ferme : plus aucun départ, sauf la place courte, tant que la garde de la mémoire "
            + "reste au-dessus de son seuil et que rien ne se libère."
        // Plusieurs hauteurs de zone : au minimum garanti de la file, et quand il reste de quoi l'agrandir.
        for hauteur in [zone.height, 480, 560, 640] {
            let compte = { (ph: String) -> Int? in
                let carte = FixturesCartesPlugin.serveurReel(phrase: ph)
                let plan = Plan.calculer(carte, zone: CGSize(width: self.zone.width, height: hauteur))
                return self.filePrincipale(plan.colonnes[1], carte.colonnes[1])?.visibles
            }
            XCTAssertNotNil(compte(courte))
            XCTAssertEqual(compte(courte), compte(longue), "@\(hauteur)")
        }
        // Une phrase prend UNE ligne, coupée au mot ; le texte entier est dans le panneau.
        let carte = FixturesCartesPlugin.serveurReel(phrase: longue)
        let plan = Plan.calculer(carte, zone: zone)
        for p in plan.colonnes[1].pieces {
            guard case .phrase(_, let n, let h, let version) = p else { continue }
            XCTAssertEqual(n, 1)
            XCTAssertEqual(h, Plan.hauteurLigneTexte)
            XCTAssertTrue(Plan.phraseComplete(version).hasSuffix("…"))
        }
    }

    /// Aucune pièce perdue sans être atteignable : chaque pièce de la colonne est dessinée, ou nommée dans la ligne des
    /// pièces cachées (touchable, le panneau la montre). Sur toutes les cartes de l'épreuve et dans une zone plus basse.
    func testAucunePieceNEstPerdueSansEtreAtteignable() {
        for (nom, carte) in FixturesCartesPlugin.toutes {
            for hauteur in [zone.height, 300, 220] {
                let plan = Plan.calculer(carte, zone: CGSize(width: zone.width, height: hauteur))
                for (colonne, pc) in zip(carte.colonnes, plan.colonnes) {
                    let dessinees = Set(pc.pieces.flatMap(\.indices))
                    for (i, piece) in colonne.pieces.enumerated() {
                        if case .barres = piece { continue }
                        if case .chiffres = piece { continue }
                        XCTAssertTrue(dessinees.contains(i) || pc.cachees.contains(i), "\(nom) @\(hauteur) : pièce \(i) perdue")
                    }
                    XCTAssertEqual(pc.libelleCachees == nil, pc.cachees.isEmpty, "\(nom) @\(hauteur)")
                }
            }
        }
    }

    func testLaLigneDesPiecesCacheesLesNomme() {
        let pieces: [PieceCarte] = [.liste(titre: "file de la voie longue", lignes: [], autres: 0, pied: nil),
                                    .phrase(PhraseCarte(texte: "2 places fermées : mémoire (10,1 Go disponibles)"))]
        XCTAssertEqual(Plan.libelleCachees(pieces, largeur: 400), "+ 2 : file de la voie longue, 2 places fermées")
        XCTAssertEqual(Plan.libelleCachees(pieces, largeur: 260), "+ 2 : file de la voie longue, …")
        XCTAssertEqual(Plan.libelleCachees(pieces, largeur: 80), Plan.masquees(2))
        XCTAssertNil(Plan.libelleCachees([], largeur: 400))
        XCTAssertEqual(Plan.nomPiece(.phrase(PhraseCarte(texte: "Mémoire critique sur la ferme : plus aucun départ"))), "Mémoire critique sur…")
    }

    func testUnePhraseSurUneLigneSeCoupeAuMot() {
        let ph = PhraseCarte(texte: "La file garde 2 fiches de processus arrêtés,", accent: "non comptées", suite: " depuis hier.")
        let entiere = Plan.phraseComplete(ph)
        XCTAssertEqual(Plan.phraseSurUneLigne(ph, largeur: 900), ph, "elle tient : telle qu'écrite")
        for largeur in stride(from: CGFloat(100), through: 400, by: 30) {
            let v = Plan.phraseComplete(Plan.phraseSurUneLigne(ph, largeur: largeur))
            XCTAssertTrue(v.hasSuffix("…"), "@\(largeur)")
            let tete = String(v.dropLast())
            XCTAssertTrue(entiere.hasPrefix(tete), "« \(v) » @\(largeur)")
            XCTAssertTrue(entiere.dropFirst(tete.count).first.map { !$0.isLetter && !$0.isNumber } ?? true, "« \(v) » coupe un mot")
            XCTAssertLessThanOrEqual(Plan.lignesEstimees(caracteres: v.unicodeScalars.count, largeur: largeur, pictogramme: false), 1)
        }
    }

    func testVingtQuatreBarresSeResserrentEtNeMontrentQuUnLibelleSurQuatre() {
        XCTAssertEqual(Plan.largeurBarre(7), 26)
        XCTAssertEqual(Plan.largeurBarre(24), 7)
        XCTAssertLessThan(Plan.largeurBarres(24), 300)
        XCTAssertTrue(Plan.libelleMontre(23, sur: 24), "l'heure en cours a son libellé")
        XCTAssertEqual((0..<24).filter { Plan.libelleMontre($0, sur: 24) }.count, 6)
        XCTAssertTrue((0..<7).allSatisfy { Plan.libelleMontre($0, sur: 7) })
    }

    // MARK: Rien ne sort de sa case

    func testLaSommeDesZonesTientDansLaCarte() {
        for (nom, carte) in FixturesCartesPlugin.toutes {
            let plan = Plan.calculer(carte, zone: zone)
            let zones = [carte.phrase == nil ? 0 : Plan.hauteurPhrase, plan.hauteurFrise, plan.hauteurColonnes, plan.hauteurPied,
                         plan.ecartees == nil ? 0 : Plan.hauteurEcartees].filter { $0 > 0 }
            let total = zones.reduce(0, +) + CGFloat(max(0, zones.count - 1)) * Plan.ecartZones
            XCTAssertLessThanOrEqual(total, zone.height + 0.5, nom)
            for (i, c) in plan.colonnes.enumerated() {
                let interieur = plan.hauteurColonnes - 2 * Plan.margeColonneV - Plan.hauteurTitreColonne
                let pieces = c.pieces.map(\.hauteur).reduce(0, +) + CGFloat(max(0, c.pieces.count - 1)) * Plan.ecartPieces
                    + (c.masquees > 0 ? Plan.hauteurPlus + Plan.ecartPieces : 0)
                XCTAssertLessThanOrEqual(pieces, interieur + 0.5, "\(nom), colonne \(i)")
            }
        }
    }

    /// Chaque pièce, dessinée à la largeur que le plan lui donne, tient dans la hauteur qu'il lui réserve (mesure réelle).
    func testChaquePieceMesureeTientDansSaHauteur() {
        Fonts.register()
        for (nom, carte) in FixturesCartesPlugin.toutes {
            let plan = Plan.calculer(carte, zone: zone)
            for (i, (colonne, pc)) in zip(carte.colonnes, plan.colonnes).enumerated() {
                let largeur = plan.largeursColonnes[i] - 2 * Plan.margeColonneH
                for pp in pc.pieces {
                    let vue: AnyView
                    switch pp {
                    case .places(let k, let l, let r, _):
                        guard case .places(let t, let pl) = colonne.pieces[k] else { continue }
                        vue = AnyView(PlacesPluginVue(p: .day, titre: t, places: pl, largeur: l, rangees: r))
                    case .groupePlaces(let ks, let l, _):
                        let rangees = ks.compactMap { k -> (String?, [PlaceCarte])? in
                            if case .places(let t, let pl) = colonne.pieces[k] { (t, pl) } else { nil }
                        }
                        vue = AnyView(HStack(alignment: .bottom, spacing: Plan.ecartGroupePlaces) {
                            ForEach(rangees.indices, id: \.self) { j in
                                PlacesPluginVue(p: .day, titre: rangees[j].0, places: rangees[j].1, largeur: l, rangees: 1)
                            }
                        })
                    case .liste(let k, let v, let plus, _):
                        guard case .liste(let t, let lignes, _, let pied) = colonne.pieces[k] else { continue }
                        vue = AnyView(ListePluginVue(p: .day, titre: t, lignes: Array(lignes.prefix(v)), plus: plus, pied: pied))
                    case .phrase(let k, let n, _, let version):
                        guard case .phrase = colonne.pieces[k] else { continue }
                        vue = AnyView(PhrasePluginVue(p: .day, phrase: version, lignes: n))
                    }
                    let hote = NSHostingController(rootView: vue.frame(width: largeur))
                    let mesure = hote.sizeThatFits(in: CGSize(width: largeur, height: 10_000))
                    XCTAssertLessThanOrEqual(mesure.height, pp.hauteur + 0.5, "\(nom), colonne \(i), \(pp)")
                    XCTAssertLessThanOrEqual(mesure.width, largeur + 0.5, "\(nom), colonne \(i), \(pp)")
                }
            }
            // Le pied tient dans sa hauteur et dans la largeur de la carte.
            if !carte.pied.isEmpty {
                let pied = PiedPluginVue(p: .day, pied: carte.pied, largeur: zone.width).fixedSize()
                let mesure = NSHostingController(rootView: pied).sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
                XCTAssertLessThanOrEqual(mesure.height, plan.hauteurPied + 0.5, "\(nom), pied")
                XCTAssertLessThanOrEqual(mesure.width, zone.width + 0.5, "\(nom), pied")
            }
        }
    }
}
