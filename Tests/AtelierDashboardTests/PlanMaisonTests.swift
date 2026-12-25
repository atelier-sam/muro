// PlanMaisonTests.swift
//
// La mise en page d'une carte de commandes riches (V1.7) et la couleur d'une lampe : des fonctions PURES, sans vue. Les
// chiffres attendus sont calculés à la main dans les commentaires (la grille du mur est 912 x 364, gouttière 16).

import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

@Suite("Plan de la page Maison : tuiles, pièces, variantes, reste")
struct PlanMaisonTests {

    // MARK: Fixtures fictives

    private func lampe(_ id: String, piece: String? = "Salon", variantes: [VarianteRiche] = VarianteRiche.allCases,
                       niveau: Int = 60, couleur: CouleurRiche? = nil) -> ElementRiche {
        ElementRiche(id: id, libelle: "Lampe \(id)", piece: piece,
                     genre: .variateur(variantes: variantes, allume: niveau > 0, niveau: niveau, couleur: couleur),
                     basculer: "bascule", regler: "regle")
    }

    private func interrupteur(_ id: String, piece: String? = "Salon") -> ElementRiche {
        ElementRiche(id: id, libelle: "Prise \(id)", piece: piece, genre: .interrupteur(allume: true), basculer: "bascule")
    }

    private func thermostat(_ id: String, piece: String? = "Salon") -> ElementRiche {
        ElementRiche(id: id, libelle: "Chauffage", piece: piece,
                     genre: .thermostat(consigne: 20.5, mesure: 19.2, bornes: BornesRiche(min: 10, max: 28, pas: 0.5)),
                     regler: "consigne")
    }

    private func volet(_ id: String, piece: String? = "Salon") -> ElementRiche {
        ElementRiche(id: id, libelle: "Volet", piece: piece, genre: .volet(ouverture: 40), regler: "ouvrir")
    }

    private func scene(_ id: String, boutons: Int = 3, piece: String? = nil) -> ElementRiche {
        ElementRiche(id: id, libelle: "Ambiances", piece: piece,
                     genre: .scene(boutons: (0..<boutons).map { BoutonSceneRiche(commande: "s\($0)", libelle: "Scène \($0)") },
                                   active: "s0"))
    }

    // MARK: La page empilée (écran en hauteur)

    @Test("debout, les pièces s'empilent : tuiles à hauteur fixe, rien hors de la carte, tout élément posé ou compté")
    func deboutLesPiecesSEmpilent() {
        let grille = PlanCanevas.pour(CGSize(width: 480, height: 854)).grille
        let elements = (0..<20).map { lampe("l\($0)", piece: "Pièce \($0 / 3)") }
        let taille = CGSize(width: 540, height: 900)
        let plan = PlanMaison.plan(elements: elements, forme: .large, grille: grille, taille: taille)
        #expect(plan.debout)
        for e in plan.emplacements {
            let cadre = e.cadre ?? .zero
            #expect(cadre.height == PlanMaison.hauteurTuileDebout)
            #expect(cadre.maxX <= taille.width + 0.01 && cadre.maxY <= taille.height + 0.01)
        }
        for (i, a) in plan.emplacements.enumerated() {
            for b in plan.emplacements.dropFirst(i + 1) {
                #expect(!(a.cadre ?? .zero).intersects(b.cadre ?? .zero))
            }
        }
        #expect(plan.emplacements.filter { $0.id != "autres" }.count + plan.reste == elements.count)
        // Le mur 16:9 garde sa grille.
        #expect(!PlanMaison.plan(elements: elements, forme: .full).debout)
        #expect(!PlanMaison.plan(elements: elements, forme: .large).debout)
        #expect(!PlanMaison.plan(elements: elements, forme: .tall).debout)
    }

    // MARK: La grille de chaque forme

    @Test("chaque forme a sa grille de tuiles ; le plein mur en a quatre de large, comme la maquette")
    func grilles() {
        #expect(PlanMaison.grille(.small) == PlanMaison.Grille(colonnes: 1, lignes: 1))
        #expect(PlanMaison.grille(.medium) == PlanMaison.Grille(colonnes: 2, lignes: 1))
        #expect(PlanMaison.grille(.wide) == PlanMaison.Grille(colonnes: 3, lignes: 1))
        #expect(PlanMaison.grille(.tall) == PlanMaison.Grille(colonnes: 2, lignes: 2))
        #expect(PlanMaison.grille(.large) == PlanMaison.Grille(colonnes: 3, lignes: 2))
        #expect(PlanMaison.grille(.full) == PlanMaison.Grille(colonnes: 4, lignes: 2))
    }

    @Test("les titres de pièce ne se posent que sur deux lignes et deux colonnes au moins")
    func titresPossibles() {
        #expect(!PlanMaison.titresPossibles(.small))
        #expect(!PlanMaison.titresPossibles(.medium))
        #expect(!PlanMaison.titresPossibles(.wide))
        #expect(PlanMaison.titresPossibles(.tall))
        #expect(PlanMaison.titresPossibles(.large))
        #expect(PlanMaison.titresPossibles(.full))
    }

    @Test("mesures du plein mur : (912 - 3 x 16) / 4 = 216 de large, (364 - 34 - 16) / 2 = 157 de haut")
    func mesuresDuPleinMur() {
        let m = PlanMaison.mesures(forme: .full, avecTitres: true)
        #expect(m.largeurCase == 216)
        #expect(m.hauteurCase == 157)
        #expect(m.decalage == 34)
        // La tuile de la colonne 1, ligne 1 : x = 216 + 16, y = 34 + 157 + 16.
        let c = m.cadre(colonne: 1, ligne: 1, colonnes: 1, lignes: 1)
        #expect(c == CGRect(x: 232, y: 207, width: 216, height: 157))
        // Une tuile haute prend deux lignes et la gouttière entre elles : 157 + 16 + 157.
        #expect(m.cadre(colonne: 0, ligne: 0, colonnes: 1, lignes: 2).height == 330)
        // Aucune tuile ne dépasse la forme : le bas de la dernière ligne est le bas de la forme.
        #expect(m.cadre(colonne: 3, ligne: 1, colonnes: 1, lignes: 1).maxY == 364)
        #expect(m.cadre(colonne: 3, ligne: 1, colonnes: 1, lignes: 1).maxX == 912)
    }

    // MARK: La variante d'une lampe

    @Test("la préférence de la personne gagne quand le plugin l'accepte et que la tuile la porte")
    func varianteChoisie() {
        let acceptees: [VarianteRiche] = [.remplissage, .detaillee, .interrupteur]
        #expect(PlanMaison.variante(acceptees: acceptees, preferee: .interrupteur, detailleePossible: true) == .interrupteur)
        #expect(PlanMaison.variante(acceptees: acceptees, preferee: .detaillee, detailleePossible: true) == .detaillee)
    }

    @Test("la première variante acceptée et qui tient : détaillée écartée si la tuile est trop étroite")
    func variantePremiereQuiTient() {
        #expect(PlanMaison.variante(acceptees: [.detaillee, .remplissage], preferee: nil, detailleePossible: false) == .remplissage)
        #expect(PlanMaison.variante(acceptees: [.detaillee, .remplissage], preferee: .detaillee, detailleePossible: false) == .remplissage)
        #expect(PlanMaison.variante(acceptees: [.detaillee, .remplissage], preferee: nil, detailleePossible: true) == .detaillee)
    }

    @Test("une préférence que le plugin n'accepte pas est ignorée ; aucune variante acceptée : nil")
    func varianteRefusee() {
        #expect(PlanMaison.variante(acceptees: [.remplissage], preferee: .interrupteur, detailleePossible: true) == .remplissage)
        #expect(PlanMaison.variante(acceptees: [], preferee: .remplissage, detailleePossible: true) == nil)
    }

    // MARK: Les emplacements

    @Test("plein mur : Salon (lampe haute, prise, thermostat) puis Chambre (lampe haute, volet) : deux titres, colonnes 0-1 et 2-3")
    func pleinMurDeuxPieces() {
        let plan = PlanMaison.plan(elements: [
            lampe("a"), interrupteur("b"), thermostat("c"),
            lampe("d", piece: "Chambre"), volet("e", piece: "Chambre"),
        ], forme: .full)
        #expect(plan.reste == 0)
        #expect(plan.titres == [PlanMaison.TitrePiece(titre: "Salon", colonne: 0, colonnes: 2),
                                PlanMaison.TitrePiece(titre: "Chambre", colonne: 2, colonnes: 2)])
        let parId = Dictionary(uniqueKeysWithValues: plan.emplacements.map { ($0.id, $0) })
        // La lampe principale prend les deux lignes.
        #expect(parId["a"].map { [$0.colonne, $0.ligne, $0.colonnes, $0.lignes] } == [0, 0, 1, 2])
        #expect(parId["a"]?.dessin == .lampeRemplissage)
        #expect(parId["b"].map { [$0.colonne, $0.ligne] } == [1, 0])
        #expect(parId["c"].map { [$0.colonne, $0.ligne] } == [1, 1])
        #expect(parId["d"].map { [$0.colonne, $0.ligne, $0.lignes] } == [2, 0, 2])
        // Le volet est lui aussi haut : il prend la colonne 3 entière.
        #expect(parId["e"].map { [$0.colonne, $0.ligne, $0.lignes] } == [3, 0, 2])
        // Aucune tuile n'en recouvre une autre.
        var vues = Set<Int>()
        for e in plan.emplacements {
            for c in e.colonne..<(e.colonne + e.colonnes) {
                for l in e.ligne..<(e.ligne + e.lignes) { #expect(vues.insert(l * 4 + c).inserted, "case \(c),\(l) prise deux fois") }
            }
        }
    }

    // MARK: Le planificateur ne replie que ce qui ne tient pas

    /// Les cases prises par le plan, une fois chacune : échoue si une tuile en recouvre une autre ou sort de la grille.
    private func cases(_ plan: PlanMaison.Plan) -> Set<Int> {
        var vues = Set<Int>()
        for e in plan.emplacements {
            #expect(e.colonne >= 0 && e.ligne >= 0 && e.colonne + e.colonnes <= plan.grille.colonnes
                    && e.ligne + e.lignes <= plan.grille.lignes, "\(e.id) sort de la grille")
            for c in e.colonne..<(e.colonne + e.colonnes) {
                for l in e.ligne..<(e.ligne + e.lignes) {
                    #expect(vues.insert(l * plan.grille.colonnes + c).inserted, "case \(c),\(l) prise deux fois")
                }
            }
        }
        return vues
    }

    /// Six éléments, deux pièces, comme la capture du 23/11 qui disait « +4 autres » alors que la grille avait la place.
    private var salonEtChambre: [ElementRiche] {
        [lampe("plafonnier"), lampe("liseuse"), interrupteur("tv"),
         lampe("chevet", piece: "Chambre"), volet("volet", piece: "Chambre"), thermostat("chauffage", piece: "Chambre")]
    }

    @Test("AVEC la place, aucune tuile n'est repliée : la chambre n'est plus réduite à « +4 autres »")
    func avecLaPlaceRienNEstReplie() {
        let plan = PlanMaison.plan(elements: salonEtChambre, forme: .full)
        #expect(plan.reste == 0)
        #expect(plan.emplacements.count == 6)
        #expect(!plan.emplacements.contains { if case .autres = $0.dessin { true } else { false } })
        _ = cases(plan)
        // Huit cases, sept demandées si les deux lampes ET le volet gardent leur hauteur : le volet (le dernier à la vouloir) la perd.
        let parId = Dictionary(uniqueKeysWithValues: plan.emplacements.map { ($0.id, $0) })
        #expect(parId["plafonnier"]?.lignes == 2)
        #expect(parId["chevet"]?.lignes == 2)
        #expect(parId["volet"]?.lignes == 1)
        #expect(plan.titres == [PlanMaison.TitrePiece(titre: "Salon", colonne: 0, colonnes: 2),
                                PlanMaison.TitrePiece(titre: "Chambre", colonne: 2, colonnes: 2)])
    }

    @Test("n'importe quelle suite de 1 à 8 éléments en 1 à 3 pièces tient sur le plein mur : jamais un seul « autres »")
    func toutTientJusqu_aHuit() {
        let fabriques: [(String, String?) -> ElementRiche] = [
            { self.lampe($0, piece: $1) }, { self.interrupteur($0, piece: $1) }, { self.thermostat($0, piece: $1) },
            { self.volet($0, piece: $1) }, { self.lampe($0, piece: $1, variantes: [.interrupteur]) },
        ]
        let pieces: [String?] = ["Salon", "Chambre", nil]
        for n in 1...8 {
            for nombrePieces in 1...3 {
                for decalage in 0..<fabriques.count {
                    let elements = (0..<n).map { i in fabriques[(i + decalage) % fabriques.count]("e\(i)", pieces[i % nombrePieces]) }
                    let plan = PlanMaison.plan(elements: elements, forme: .full)
                    #expect(plan.reste == 0, "\(n) éléments, \(nombrePieces) pièces, décalage \(decalage)")
                    #expect(plan.emplacements.count == n)
                    _ = cases(plan)
                }
            }
        }
    }

    @Test("huit éléments en deux pièces de quatre : plus aucune hauteur, deux blocs de deux colonnes côte à côte")
    func deuxPiecesDeQuatre() {
        let elements = [lampe("a"), lampe("b"), thermostat("c"), interrupteur("d"),
                        lampe("e", piece: "Chambre"), volet("f", piece: "Chambre"), scene("g", boutons: 2, piece: "Chambre"),
                        lampe("h", piece: "Chambre")]
        let plan = PlanMaison.plan(elements: elements, forme: .full)
        #expect(plan.reste == 0)
        #expect(plan.emplacements.allSatisfy { $0.colonnes == 1 && $0.lignes == 1 })
        #expect(cases(plan).count == 8, "la grille est pleine : aucun trou")
        #expect(plan.titres == [PlanMaison.TitrePiece(titre: "Salon", colonne: 0, colonnes: 2),
                                PlanMaison.TitrePiece(titre: "Chambre", colonne: 2, colonnes: 2)])
        #expect(plan.emplacements.allSatisfy { !$0.pieceSousLeNom }, "chaque tuile est sous le titre de sa pièce")
    }

    @Test("les pièces se suivent sans trou : la suivante reprend la colonne où la précédente s'est arrêtée, et le dit sous le nom")
    func piecesSansTrou() {
        // Aucune lampe ni volet : que des tuiles simples, pour que seul le rangement compte.
        let elements = [interrupteur("a"), interrupteur("b"), interrupteur("c"),
                        interrupteur("d", piece: "Chambre"), interrupteur("e", piece: "Chambre"), interrupteur("f", piece: "Chambre")]
        let plan = PlanMaison.plan(elements: elements, forme: .full)
        let parId = Dictionary(uniqueKeysWithValues: plan.emplacements.map { ($0.id, $0) })
        #expect(plan.reste == 0)
        // Les six premières cases, colonne après colonne : 0,0 0,1 1,0 puis 1,1 2,0 2,1.
        #expect(cases(plan) == [0, 4, 1, 5, 2, 6])
        #expect(parId["d"].map { [$0.colonne, $0.ligne] } == [1, 1])
        #expect(parId["d"]?.pieceSousLeNom == true, "la tuile de la chambre sous la prise du salon dit sa pièce")
        #expect(parId["e"]?.pieceSousLeNom == false)
        #expect(plan.titres == [PlanMaison.TitrePiece(titre: "Salon", colonne: 0, colonnes: 2),
                                PlanMaison.TitrePiece(titre: "Chambre", colonne: 2, colonnes: 1)])
    }

    @Test("quand la grille n'a pas la place même sans aucune hauteur, seul ce qui ne tient pas est replié")
    func repliSeulementSiNecessaire() {
        // Neuf tuiles simples pour huit cases : une seule « autres », qui en compte deux (celle qu'elle recouvre et la perdue).
        let plan = PlanMaison.plan(elements: (0..<9).map { interrupteur("i\($0)", piece: $0 < 5 ? "Salon" : "Chambre") }, forme: .full)
        #expect(plan.emplacements.count == 8)
        #expect(plan.emplacements.filter { if case .autres = $0.dessin { true } else { false } }.count == 1)
        #expect(plan.reste == 2)
        _ = cases(plan)
    }

    // MARK: L'en-tête de page et son résumé

    @Test("l'en-tête de page se pose sur les formes à deux lignes et trois colonnes au moins, nulle part ailleurs")
    func entetePossible() {
        #expect(!PlanMaison.entetePossible(.small))
        #expect(!PlanMaison.entetePossible(.medium))
        #expect(!PlanMaison.entetePossible(.wide))
        #expect(!PlanMaison.entetePossible(.tall))
        #expect(PlanMaison.entetePossible(.large))
        #expect(PlanMaison.entetePossible(.full))
    }

    @Test("avec l'en-tête et les titres, les lignes remplissent TOUTE la hauteur restante : (364 - 40 - 34 - 16) / 2 = 137")
    func mesuresAvecEntete() {
        let plan = PlanMaison.plan(elements: salonEtChambre, forme: .full)
        #expect(plan.avecEntete && plan.avecTitres)
        let m = plan.mesures()
        #expect(m.decalage == 74)
        #expect(m.hauteurCase == 137)
        #expect(m.largeurCase == 216)
        #expect(m.cadre(colonne: 3, ligne: 1, colonnes: 1, lignes: 1).maxY == 364, "aucune bande vide sous la dernière ligne")
        #expect(m.cadre(colonne: 0, ligne: 0, colonnes: 1, lignes: 1).minY == 74, "aucune bande vide entre les titres et la première ligne")
        // Sans titre (une seule pièce sans nom), l'en-tête seul : la grille reprend la place du bandeau des titres.
        let sansTitre = PlanMaison.plan(elements: [interrupteur("a", piece: nil)], forme: .full).mesures()
        #expect(sansTitre.decalage == 40)
        // (364 - 40 - 16) / 2 : l'en-tête seul, une seule gouttière entre les deux lignes. Le plan est juste (154,0
        // exactement). Piège de `#expect` : dans `cgfloat == (364 - 40 - 16) / 2`, un membre de droite qui est un calcul
        // d'entiers littéraux n'a aucun type imposé par la comparaison ; le compilateur le range en `AnyHashable`
        // (mesuré à part : T = CGFloat, U = AnyHashable), et l'égalité des `AnyHashable` est celle du TYPE d'abord :
        // CGFloat 154,0 n'est jamais égal à Int 154. Un littéral seul (`== 154`) prend, lui, le type CGFloat. D'où
        // l'attendu TYPÉ, calculé en CGFloat (une vraie division, pas une division entière).
        let attendu: CGFloat = (364 - 40 - 16) / 2
        #expect(sansTitre.hauteurCase == attendu)
        // Une forme sans en-tête garde ses mesures d'avant.
        #expect(PlanMaison.plan(elements: [interrupteur("a")], forme: .medium).mesures().decalage == 0)
    }

    @Test("le résumé compte les lumières allumées et dit la température dans sa pièce")
    func resumeLumieresEtTemperature() {
        let trois = [lampe("a"), lampe("b"), lampe("c", niveau: 0), lampe("d"), thermostat("t", piece: "Chambre")]
        #expect(PlanMaison.resume(elements: trois) == "3 lumières allumées · 19,2° dans la chambre")
        #expect(PlanMaison.resume(elements: [lampe("a"), interrupteur("b")]) == "1 lumière allumée")
        #expect(PlanMaison.resume(elements: [lampe("a", niveau: 0)]) == "Aucune lumière allumée")
        #expect(PlanMaison.resume(elements: [thermostat("t", piece: "Salon")]) == "19,2° dans le salon")
    }

    @Test("le résumé élide devant une voyelle, ne devine jamais l'article d'un nom inconnu, et dit la consigne sans mesure")
    func resumeArticles() {
        #expect(PlanMaison.temperature("19°", piece: "Atelier") == "19° dans l'atelier")
        #expect(PlanMaison.temperature("19°", piece: "Entrée") == "19° dans l'entrée")
        #expect(PlanMaison.temperature("19°", piece: "Chambre d'amis") == "19° dans la chambre d'amis")
        #expect(PlanMaison.temperature("19°", piece: "Sous-sol") == "19° dans le sous-sol")
        #expect(PlanMaison.temperature("19°", piece: "Étude") == "19° (Étude)", "un nom hors de la liste n'a pas d'article deviné")
        #expect(PlanMaison.temperature("19°", piece: "Chez Zoé") == "19° (Chez Zoé)")
        #expect(PlanMaison.temperature("19°", piece: nil) == "19°")
        #expect(PlanMaison.temperature("19°", piece: "") == "19°")
        let sansMesure = ElementRiche(id: "t", libelle: "Chauffage", piece: "Salon",
                                      genre: .thermostat(consigne: 20.5, mesure: nil, bornes: nil), regler: "consigne")
        #expect(PlanMaison.resume(elements: [sansMesure]) == "consigne 20,5° dans le salon")
    }

    @Test("le résumé sans lumière ni thermostat compte les éléments ; une page vide dit qu'il n'y a rien")
    func resumeSansLumiere() {
        #expect(PlanMaison.resume(elements: []) == "Rien à montrer")
        #expect(PlanMaison.resume(elements: [interrupteur("a")]) == "1 élément")
        #expect(PlanMaison.resume(elements: [interrupteur("a"), volet("b")]) == "2 éléments")
    }

    @Test("sans titre de pièce possible (petite forme, bandeau), la pièce se lit sous le nom de la tuile")
    func pieceSousLeNom() {
        let plan = PlanMaison.plan(elements: [lampe("a"), interrupteur("b")], forme: .wide)
        #expect(plan.titres.isEmpty)
        #expect(plan.emplacements.allSatisfy { $0.pieceSousLeNom })
        // Une ligne : la lampe n'est pas haute.
        #expect(plan.emplacements.first?.lignes == 1)
    }

    @Test("la petite forme montre le premier élément et compte le reste")
    func petiteForme() {
        let plan = PlanMaison.plan(elements: [lampe("a"), interrupteur("b"), thermostat("c")], forme: .small)
        #expect(plan.emplacements.map(\.id) == ["a"])
        #expect(plan.reste == 2)
    }

    @Test("une tuile « autres » remplace la dernière tuile posée et compte les éléments perdus ET celui qu'elle recouvre")
    func tuileAutres() {
        // Moyenne : 2 x 1 = 2 cases. Quatre interrupteurs : deux posés, deux perdus.
        let plan = PlanMaison.plan(elements: (0..<4).map { interrupteur("i\($0)") }, forme: .medium)
        #expect(plan.emplacements.count == 2)
        #expect(plan.emplacements.first?.id == "i0")
        #expect(plan.emplacements.last?.id == "autres")
        #expect(plan.emplacements.last?.dessin == .autres(3))
        #expect(plan.reste == 3)
    }

    @Test("vingt-quatre éléments sur le plein mur : huit cases, la dernière dit « autres »")
    func vingtQuatreSurLePleinMur() {
        let plan = PlanMaison.plan(elements: (0..<24).map { interrupteur("i\($0)", piece: nil) }, forme: .full)
        #expect(plan.emplacements.count == 8)
        #expect(plan.emplacements.last?.dessin == .autres(17))
        #expect(plan.reste == 17)
    }

    @Test("un composant inconnu garde sa tuile : une phrase, jamais un trou ni un geste")
    func composantInconnu() {
        let inconnu = ElementRiche(id: "x", libelle: "", piece: nil, genre: .inconnu(composant: "aquarium"))
        let plan = PlanMaison.plan(elements: [inconnu], forme: .medium)
        let e = plan.emplacements.first
        #expect(e?.dessin == .inconnu("aquarium"))
        #expect(e?.phrase == "Le composant « aquarium » n'existe pas dans cette app.")
        #expect(e?.geste == false)
    }

    @Test("un composant inconnu sans nom dit quand même la phrase")
    func composantInconnuSansNom() {
        let inconnu = ElementRiche(id: "x", libelle: "", piece: nil, genre: .inconnu(composant: ""))
        let e = PlanMaison.plan(elements: [inconnu], forme: .medium).emplacements.first
        #expect(e?.phrase == "Ce composant n'existe pas dans cette app.")
    }

    @Test("un élément refusé par le manifeste reste, sans geste, avec la phrase du refus")
    func elementRefuse() {
        var l = lampe("a")
        l.refus = RefusRiche(code: .commandeHorsManifeste, detail: "bascule")
        l.basculer = nil
        l.regler = nil
        let e = PlanMaison.plan(elements: [l], forme: .medium).emplacements.first
        #expect(e?.geste == false)
        #expect(e?.phrase == "Le manifeste du plugin ne déclare pas la commande « bascule ».")
    }

    @Test("un geste n'existe que si une commande est citée ; une scène sans bouton n'en a pas")
    func gesteSelonLesCommandes() {
        let sansCommande = ElementRiche(id: "a", libelle: "Lampe", piece: nil,
                                        genre: .variateur(variantes: [], allume: true, niveau: 50, couleur: nil))
        #expect(PlanMaison.plan(elements: [sansCommande], forme: .medium).emplacements.first?.geste == false)
        #expect(PlanMaison.plan(elements: [lampe("b")], forme: .medium).emplacements.first?.geste == true)
        #expect(PlanMaison.plan(elements: [scene("s", boutons: 0)], forme: .medium).emplacements.first?.geste == false)
        #expect(PlanMaison.plan(elements: [scene("s")], forme: .medium).emplacements.first?.geste == true)
    }

    @Test("la variante préférée de l'exemplaire change le dessin de la lampe, pas son identité")
    func preferenceDeLExemplaire() {
        let defaut = PlanMaison.plan(elements: [lampe("a")], forme: .medium).emplacements.first
        let interr = PlanMaison.plan(elements: [lampe("a")], forme: .medium, preferee: .interrupteur).emplacements.first
        #expect(defaut?.dessin == .lampeRemplissage)
        #expect(interr?.dessin == .lampeInterrupteur)
        #expect(defaut?.id == interr?.id)
    }

    @Test("une lampe détaillée prend deux cases quand sa tuile est trop étroite pour le curseur")
    func detailleeSurDeuxCases() {
        // Large : (541 - 2 x 16) / 3 = 169,67 pt de large par tuile, sous les 200 pt demandés.
        let plan = PlanMaison.plan(elements: [lampe("a")], forme: .large, preferee: .detaillee)
        let e = plan.emplacements.first
        #expect(e?.dessin == .lampeDetaillee)
        #expect(e?.colonnes == 2)
    }

    // MARK: Textes

    @Test("le niveau d'une lampe à zéro dit « Éteinte », celui d'un volet « 0 % »")
    func texteNiveau() {
        #expect(PlanMaison.texteNiveau(0, lampe: true) == "Éteinte")
        #expect(PlanMaison.texteNiveau(0, lampe: false) == "0 %")
        #expect(PlanMaison.texteNiveau(63, lampe: true) == "63 %")
    }

    @Test("la température prend la virgule française et une décimale seulement quand elle compte")
    func texteTemperature() {
        #expect(PlanMaison.texteTemperature(20) == "20°")
        #expect(PlanMaison.texteTemperature(20.5) == "20,5°")
        #expect(PlanMaison.texteTemperature(19.04) == "19°")
        #expect(PlanMaison.texteTemperature(.nan) == "–")
    }

    @Test("un doigt à x désigne un niveau sur la grille du pas, borné à 0-100")
    func niveauSurCurseur() {
        #expect(PlanMaison.niveauSurCurseur(x: 0, largeur: 200) == 0)
        #expect(PlanMaison.niveauSurCurseur(x: 100, largeur: 200) == 50)
        #expect(PlanMaison.niveauSurCurseur(x: 500, largeur: 200) == 100)
        #expect(PlanMaison.niveauSurCurseur(x: -40, largeur: 200) == 0)
        #expect(PlanMaison.niveauSurCurseur(x: 99, largeur: 200, pas: 10) == 50)
        #expect(PlanMaison.niveauSurCurseur(x: 100, largeur: 0) == 0)
        #expect(PlanMaison.niveauSurCurseur(x: .nan, largeur: 200) == 0)
    }
}

@Suite("Couleur d'une lampe : rgb, kelvin, défaut à 2 700 K")
struct CouleurLampeTests {

    @Test("rgb se lit tel quel, sur 0-1")
    func rgb() {
        let t = LampeCouleur.teinte(.rgb(255, 0, 128))
        #expect(t.rouge == 1)
        #expect(t.vert == 0)
        #expect(abs(t.bleu - 128.0 / 255) < 1e-9)
    }

    @Test("sans couleur, le blanc chaud d'une ampoule : 2 700 K")
    func parDefaut() {
        #expect(LampeCouleur.teinte(nil) == LampeCouleur.depuisKelvin(2700))
        // 2 700 K : rouge plein, vert 166,7 / 255, bleu 87,4 / 255 (formule de Tanner Helland, calculée à la main).
        let t = LampeCouleur.depuisKelvin(2700)
        #expect(t.rouge == 1)
        #expect(abs(t.vert - 0.654) < 0.01)
        #expect(abs(t.bleu - 0.343) < 0.01)
    }

    @Test("6 600 K est blanc ; le chaud est plus rouge que le froid ; 1 000 K n'a pas de bleu")
    func echelle() {
        let blanc = LampeCouleur.depuisKelvin(6600)
        #expect(blanc.rouge == 1 && blanc.vert > 0.99 && blanc.bleu == 1)
        let chaud = LampeCouleur.depuisKelvin(2200), froid = LampeCouleur.depuisKelvin(9000)
        #expect(chaud.bleu < froid.bleu)
        #expect(froid.rouge < chaud.rouge)
        #expect(LampeCouleur.depuisKelvin(1000).bleu == 0)
    }

    @Test("hors de 1 000-10 000 K, la couleur est bornée, jamais NaN")
    func bornes() {
        #expect(LampeCouleur.depuisKelvin(-5) == LampeCouleur.depuisKelvin(1000))
        #expect(LampeCouleur.depuisKelvin(1_000_000) == LampeCouleur.depuisKelvin(10_000))
        let t = LampeCouleur.depuisKelvin(Int.max)
        #expect([t.rouge, t.vert, t.bleu].allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    @Test("le mélange est borné à 0-1 et ignore un NaN")
    func melange() {
        let a = TeinteLampe(rouge: 0, vert: 0, bleu: 0), b = TeinteLampe(rouge: 1, vert: 0.5, bleu: 1)
        #expect(a.melange(vers: b, 0.5) == TeinteLampe(rouge: 0.5, vert: 0.25, bleu: 0.5))
        #expect(a.melange(vers: b, 7) == b)
        #expect(a.melange(vers: b, -3) == a)
        #expect(a.melange(vers: b, .nan) == a)
    }

    @Test("le texte de température : « 2 700 K » (espace fine insécable), rien en rgb, 2 700 K par défaut")
    func libelle() {
        #expect(LampeCouleur.libelleTemperature(.kelvin(2700)) == "2\u{202F}700 K")
        #expect(LampeCouleur.libelleTemperature(.kelvin(1000)) == "1\u{202F}000 K")
        #expect(LampeCouleur.libelleTemperature(.rgb(1, 2, 3)) == nil)
        #expect(LampeCouleur.libelleTemperature(nil) == "2\u{202F}700 K")
    }
}

@Suite("Thermostat : du frais au chaud par trois jetons")
struct ThermostatCouleurTests {

    @Test("la fraction d'une consigne dans ses bornes, 0,5 quand elles sont dégénérées")
    func fraction() {
        #expect(ThermostatCouleur.fraction(consigne: 19, min: 10, max: 28) == 0.5)
        #expect(ThermostatCouleur.fraction(consigne: 5, min: 10, max: 28) == 0)
        #expect(ThermostatCouleur.fraction(consigne: 40, min: 10, max: 28) == 1)
        #expect(ThermostatCouleur.fraction(consigne: 20, min: 28, max: 10) == 0.5)
        #expect(ThermostatCouleur.fraction(consigne: .nan, min: 10, max: 28) == 0.5)
    }

    @Test("les poids : frais seul à 0, tiède seul à 0,5, chaud seul à 1 ; somme 1 partout")
    func poids() {
        #expect(ThermostatCouleur.poids(fraction: 0) == .init(frais: 1, tiede: 0, chaud: 0))
        #expect(ThermostatCouleur.poids(fraction: 0.5) == .init(frais: 0, tiede: 1, chaud: 0))
        #expect(ThermostatCouleur.poids(fraction: 1) == .init(frais: 0, tiede: 0, chaud: 1))
        for f in stride(from: 0.0, through: 1.0, by: 0.05) {
            let p = ThermostatCouleur.poids(fraction: f)
            #expect(abs(p.frais + p.tiede + p.chaud - 1) < 1e-12, "somme des poids à \(f)")
        }
        // Hors bornes, ou NaN : borné.
        #expect(ThermostatCouleur.poids(fraction: 9) == .init(frais: 0, tiede: 0, chaud: 1))
        #expect(ThermostatCouleur.poids(fraction: .nan) == .init(frais: 1, tiede: 0, chaud: 0))
    }
}
