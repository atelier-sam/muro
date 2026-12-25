import CoreGraphics
import Foundation
import MonitorEngine

// MARK: - La carte détaillée d'un plugin, en plein écran : mise en page PURE, testée sans SwiftUI (tâche #82)
//
// Le plugin décrit sa carte par des pièces fermées (`CartePlugin`) ; ce plan décide ce qui TIENT dans la zone de contenu
// de la carte plein écran (`DetailOverlay`, ≈ 892 × 416 pt au canevas) : combien de lignes d'une liste, quelle largeur de
// place, sur une ou deux rangées, quelles heures sous la frise. La vue (`CarteDetailPluginVue`) ne fait que dessiner ce
// qu'il a décidé, aux mesures d'ici. Trois règles :
//  - JAMAIS de défilement (la molette change de page sur le mur) : une liste qui ne tient pas se borne et dit
//    « + N autres » ; une pièce qui ne tient plus du tout est NOMMÉE (« + 2 : file de la voie longue, mémoire ») ; les
//    deux se touchent et ouvrent le panneau qui montre ce qui est caché (17/12) : rien n'est perdu sans être atteignable ;
//  - rien sous 14 pt (BRIEF du 15/12) ;
//  - « rien » et « je ne sais pas » ne se dessinent jamais pareil (place libre ≠ place inconnue, zéro ≠ non mesuré).

enum PlanCarteDetailPlugin {

    // MARK: Mesures (pt au canevas)

    static let ecartZones: CGFloat = 12
    static let policePhrase: CGFloat = 24
    static let hauteurPhrase: CGFloat = 34
    /// Une frise d'un rail : le rail, l'instant présent, les heures dessous.
    static let hauteurFriseUnRail: CGFloat = 46
    /// Par rail de plus (libellé à gauche).
    static let hauteurRailEnPlus: CGFloat = 20
    static let largeurLibelleRail: CGFloat = 76
    static let hauteurBarres: CGFloat = 46
    static let hauteurLibellesBarres: CGFloat = 22
    static let hauteurChiffres: CGFloat = 46
    static let hauteurPhrasePied: CGFloat = 22
    static let hauteurEcartees: CGFloat = 22
    static let ecartColonnes: CGFloat = 12
    static let margeColonneV: CGFloat = 12
    static let margeColonneH: CGFloat = 12
    static let hauteurTitreColonne: CGFloat = 28
    static let ecartPieces: CGFloat = 8
    static let hauteurTitrePiece: CGFloat = 20
    /// Un titre et sa durée, serrés : une cible touchable, et une rangée de plus par colonne (24/12 : « voir toutes les vraies
    /// places qu'il y a, quitte à rogner un petit peu »).
    static let hauteurPlace: CGFloat = 46
    static let ecartPlaces: CGFloat = 6
    /// Les places d'une rangée se partagent la largeur de leur colonne (« hub… », « Dashboar… » dans 104 pt fixes alors que
    /// la colonne avait la place) ; ce plafond évite des tuiles géantes dans une colonne à deux places.
    static let largeurPlaceMax: CGFloat = 220
    /// Le dernier recours : plus étroite, une place ne dit plus qui la tient.
    static let largeurPlaceMin: CGFloat = 66
    /// Des rangées de places, au plus.
    static let rangeesMax = 4
    /// Ce qu'une ligne de liste garde au moins pour son nom avant que ses étiquettes perdent leur mot.
    static let largeurNomLisible: CGFloat = 92
    /// La largeur visée d'une place (« Ai cluster » y tient) : les places passent sur assez de rangées pour l'avoir. Même ainsi trop
    /// étroites, les places libres se regroupent (`repliee`).
    static let largeurPlaceLisible: CGFloat = 88
    /// Une place courte est plus étroite : environ deux tiers d'une place lourde, quand la colonne a la place.
    static let facteurCourte: CGFloat = 2.0 / 3.0
    /// Le retrait intérieur d'une place, de chaque côté.
    static let margePlaceH: CGFloat = 8
    /// Le titre d'une place courte TIENT jusqu'à douze caractères (17/12 : « Bureau nord » finissait en « Bureau »
    /// dans une case aux deux tiers, l'éclair devant le titre). L'éclair est parti au pied de la case ; la case courte prend
    /// au moins de quoi écrire douze caractères, et jamais plus qu'une place lourde.
    static let caracteresTitreCourte = 12
    /// Largeur moyenne d'un caractère d'un TITRE de place (Inter 15 pt semi-gras), MESURÉE : « Atelier sams » fait 89,3 pt
    /// (7,44 par caractère), arrondi au-dessus. Le test `PanneauDetailPluginTests` remesure avec la vraie police.
    static let largeurCaractereTitre: CGFloat = 7.6
    /// La largeur sous laquelle une place courte ne descend pas (douze caractères et les deux retraits).
    static var largeurCourteMin: CGFloat {
        (CGFloat(caracteresTitreCourte) * largeurCaractereTitre + 2 * margePlaceH).rounded(.up)
    }

    /// La largeur d'une place courte d'une rangée dont les places lourdes font `normale` : les deux tiers, relevés jusqu'à
    /// `largeurCourteMin`, jamais plus large qu'une place lourde.
    static func largeurCourte(normale: CGFloat) -> CGFloat {
        min(normale, max((normale * facteurCourte).rounded(.down), largeurCourteMin))
    }
    static let hauteurLigne: CGFloat = 27
    /// La cible minimale d'un élément touchable (règle d'Apple : 44 pt).
    static let cibleMin: CGFloat = 44
    /// Ce qu'une ligne touchable gagne en haut et en bas pour atteindre `cibleMin` sans bouger la mise en page.
    static var debordLigne: CGFloat { max(0, (cibleMin - hauteurLigne) / 2) }
    /// De même pour « + N autres » et la ligne des pièces cachées (24 pt), et une phrase coupée (21 pt).
    static var debordPlus: CGFloat { max(0, (cibleMin - hauteurPlus) / 2) }
    static var debordPhrase: CGFloat { max(0, (cibleMin - hauteurLigneTexte) / 2) }
    static let hauteurPlus: CGFloat = 24
    static let policeTexte: CGFloat = 15
    static let policeMin: CGFloat = 14
    static let hauteurLigneTexte: CGFloat = 21
    /// Largeur moyenne d'un caractère à 15 pt (Poppins) : sert à estimer si une phrase tient sur une ligne.
    static let largeurCaractere: CGFloat = 8.2
    static let largeurHeure: CGFloat = 48

    // MARK: Le plan

    struct Plan: Equatable {
        var hauteurColonnes: CGFloat
        var largeursColonnes: [CGFloat]
        var colonnes: [PlanColonne]
        var hauteurFrise: CGFloat
        var hauteurPied: CGFloat
        /// Le pied réduit, à droite de la phrase (nil : le pied garde sa rangée, ou il n'y en a pas).
        var piedReduit: PiedReduit?
        /// La ligne qui dit les pièces écartées (nil = aucune).
        var ecartees: String?
    }

    struct PlanColonne: Equatable {
        var pieces: [PlanPiece]
        /// Les pièces de la colonne (leur rang dans la CARTE) qui ne tiennent plus du tout : dites par une ligne touchable
        /// (« + 2 : file de la voie longue, mémoire ») qui les montre dans le panneau. Jamais perdues sans être atteignables.
        var cachees: [Int] = []
        /// Le libellé de la ligne des pièces cachées (nil = aucune).
        var libelleCachees: String? = nil

        var masquees: Int { cachees.count }
    }

    enum PlanPiece: Equatable {
        /// `rangees` : 1 à `rangeesMax` ; `largeur` d'une place normale (une courte en fait `facteurCourte`).
        case places(index: Int, largeur: CGFloat, rangees: Int, hauteur: CGFloat)
        /// `visibles` lignes dessinées ; `plus` = « + N autres » (N = lignes cachées + `autres` du plugin), nil = rien à dire.
        case liste(index: Int, visibles: Int, plus: Int?, hauteur: CGFloat)
        /// `version` : la phrase TELLE QU'ELLE SE DESSINE, sur UNE ligne (l'écrite si elle y tient, sinon coupée au mot avec
        /// « … », `PlanCarteDetailPlugin.phraseSurUneLigne` ; le texte entier est dans le panneau, au toucher).
        case phrase(index: Int, lignes: Int, hauteur: CGFloat, version: PhraseCarte)
        /// Des rangées de places CONSÉCUTIVES posées côte à côte sur une seule ligne (17/12) : les places du serveur et
        /// celles de sa voie longue quand la colonne manque de hauteur pour que la file montre ses lignes. Une seule largeur
        /// de place pour tout le groupe ; chacune garde son titre au-dessus d'elle.
        case groupePlaces(indices: [Int], largeur: CGFloat, hauteur: CGFloat)

        var hauteur: CGFloat {
            switch self {
            case .places(_, _, _, let h), .liste(_, _, _, let h), .phrase(_, _, let h, _), .groupePlaces(_, _, let h): h
            }
        }

        /// Les rangs, dans la carte, des pièces que cette pièce du plan dessine.
        var indices: [Int] {
            switch self {
            case .places(let i, _, _, _), .liste(let i, _, _, _), .phrase(let i, _, _, _): [i]
            case .groupePlaces(let ii, _, _): ii
            }
        }
    }

    /// L'écart entre deux rangées de places posées côte à côte (plus large que celui de deux places : deux groupes).
    static let ecartGroupePlaces: CGFloat = 18

    /// La carte telle qu'elle se dessine : quand les places restent trop serrées sur toutes leurs rangées, les places libres deviennent UNE
    /// case (« 4 places », libre), les fermées une autre. Les places prises gardent chacune la leur : ce sont elles qu'on lit.
    /// La case regroupée garde la clé et le détail de la première, que le panneau sait retrouver dans la carte d'origine.
    static func repliee(_ carte: CartePlugin, largeur: CGFloat) -> CartePlugin {
        let largeurs = largeursColonnes(carte.colonnes, largeur: largeur)
        let colonnes = zip(carte.colonnes, largeurs).map { colonne, l in
            ColonneCarte(titre: colonne.titre, sousTitre: colonne.sousTitre, icone: colonne.icone, pieces: colonne.pieces.map { piece in
                guard case .places(let titre, let places) = piece,
                      largeurPlace(places, largeur: l - 2 * margeColonneH, visee: largeurPlaceLisible).0 < largeurPlaceLisible else { return piece }
                return .places(titre: titre, places: replier(places))
            })
        }
        return CartePlugin(phrase: carte.phrase, frise: carte.frise, colonnes: colonnes, pied: carte.pied, ecartees: carte.ecartees)
    }

    static func replier(_ places: [PlaceCarte]) -> [PlaceCarte] {
        var sortie: [PlaceCarte] = []
        for etat in [EtatPlaceCarte.libre, .suspendue] where places.filter({ $0.etat == etat && !$0.courte }).count > 1 {
            let groupe = places.filter { $0.etat == etat && !$0.courte }
            guard let premiere = groupe.first else { continue }
            sortie.append(PlaceCarte(cle: premiere.cle, etat: etat, titre: L("\(groupe.count) places"),
                                     precision: etat == .libre ? L("libres") : L("fermées"), icone: premiere.icone,
                                     details: premiere.details))
        }
        let regroupes = Set(sortie.map(\.etat))
        // Chaque groupe à la place de son premier membre : l'ordre du plugin ne change pas.
        var poses = Set<EtatPlaceCarte>()
        return places.compactMap { p in
            guard regroupes.contains(p.etat), !p.courte else { return p }
            return poses.insert(p.etat).inserted ? sortie.first { $0.etat == p.etat } : nil
        }
    }

    /// Le pied en tout petit, sur la ligne de la phrase, sous « Retour » : une rangée de barres et un chiffre. Le reste se lit au toucher.
    struct PiedReduit: Equatable {
        /// Le rang, dans le pied, des barres montrées (les plus fines) ; celui de la pièce dont on montre le premier chiffre.
        var barres: Int?
        var chiffres: Int?
    }

    static func piedReduit(_ carte: CartePlugin) -> PiedReduit? {
        guard carte.phrase != nil, !carte.colonnes.isEmpty else { return nil }
        var r = PiedReduit()
        var finesse = 0
        for (i, piece) in carte.pied.enumerated() {
            switch piece {
            case .barres(let v, _, _, _, _): if v.count > finesse { (r.barres, finesse) = (i, v.count) }
            case .chiffres(let c): if r.chiffres == nil, !c.isEmpty { r.chiffres = i }
            // Une phrase du pied (« Statistiques : je ne sais pas ») a besoin de sa ligne.
            case .phrase: return nil
            case .places, .liste: continue
            }
        }
        return r == PiedReduit() ? nil : r
    }

    /// Le pied tient déjà en une rangée de barres et un chiffre : il n'a pas besoin d'une ligne à lui.
    static func piedMinimal(_ pied: [PieceCarte]) -> Bool {
        let barres = pied.filter { if case .barres = $0 { true } else { false } }.count
        let chiffres = pied.reduce(0) { n, p in if case .chiffres(let c) = p { n + c.count } else { n } }
        return barres <= 1 && chiffres <= 1
    }

    /// Une colonne cache-t-elle une pièce, ou des lignes de sa file ?
    static func cache(_ plan: Plan) -> Bool {
        plan.colonnes.contains { c in
            !c.cachees.isEmpty || c.pieces.contains { if case .liste(_, _, let plus, _) = $0 { plus != nil } else { false } }
        }
    }

    /// Le pied cède sa rangée dès qu'une colonne cache quelque chose : ce qui se passe maintenant compte plus que les statistiques.
    static func calculer(_ carte: CartePlugin, zone: CGSize) -> Plan {
        guard let reduit = piedReduit(carte) else { return calculer(carte, zone: zone, reduit: nil) }
        if !piedMinimal(carte.pied) {
            let entier = calculer(carte, zone: zone, reduit: nil)
            if !cache(entier) { return entier }
        }
        return calculer(carte, zone: zone, reduit: reduit)
    }

    private static func calculer(_ carte: CartePlugin, zone: CGSize, reduit: PiedReduit?) -> Plan {
        let hauteurFrise = carte.frise.map { hauteurFriseUnRail + CGFloat(max(0, $0.rails.count - 1)) * hauteurRailEnPlus } ?? 0
        let hauteurPied = reduit == nil ? planPied(carte.pied, largeur: zone.width).hauteur : 0
        let ecartees = phraseEcartees(carte.ecartees)
        let fixes: [CGFloat] = [carte.phrase == nil ? 0 : hauteurPhrase, hauteurFrise, hauteurPied, ecartees == nil ? 0 : hauteurEcartees]
        let presentes = fixes.filter { $0 > 0 }.count + (carte.colonnes.isEmpty ? 0 : 1)
        let hauteurColonnes = carte.colonnes.isEmpty ? 0
            : max(0, zone.height - fixes.reduce(0, +) - CGFloat(max(0, presentes - 1)) * ecartZones)
        let largeurs = largeursColonnes(carte.colonnes, largeur: zone.width)
        let colonnes = zip(carte.colonnes, largeurs).map { colonne, largeur in
            planColonne(colonne, largeur: largeur - 2 * margeColonneH,
                        hauteur: hauteurColonnes - 2 * margeColonneV - hauteurTitreColonne)
        }
        return Plan(hauteurColonnes: hauteurColonnes, largeursColonnes: largeurs, colonnes: colonnes,
                    hauteurFrise: hauteurFrise, hauteurPied: hauteurPied, piedReduit: reduit, ecartees: ecartees)
    }

    /// Le pied mis en RANGÉES (17/12) : les pièces dans l'ordre, sur une rangée tant qu'elles y tiennent, puis sur la
    /// suivante ; une pièce seule trop large pour une rangée perd sa légende. Avant, une pièce qui ne tenait pas dans la
    /// largeur disparaissait sans rien dire (deux rangées de barres, 7 jours et 24 heures, ne tenaient pas côte à côte).
    /// Estimation pessimiste des largeurs ; une phrase prend ce qui reste, 140 pt au moins.
    struct PlanPied: Equatable {
        var rangees: [[Int]]
        /// Les pièces qui gardent leur légende.
        var legendes: Set<Int>
        var hauteur: CGFloat
    }

    static func largeurPiecePied(_ p: PieceCarte, legende: Bool) -> CGFloat {
        switch p {
        case .barres(let v, _, _, let lg, _):
            largeurBarres(v.count) + (legende && lg != nil ? 14 + largeurLegende : 0)
        case .chiffres(let c):
            // Le libellé d'un chiffre se dessine à `policeMin` (14), pas à `policeTexte` (15) : l'estimation suit sa police.
            c.map { max(CGFloat($0.valeur.unicodeScalars.count) * 15,
                        CGFloat($0.libelle.unicodeScalars.count) * largeurCaractere * policeMin / policeTexte) }
                .reduce(0, +) + CGFloat(max(0, c.count - 1)) * 26
        case .phrase: 140
        default: 0
        }
    }

    /// Dans l'ordre : tout sur UNE rangée avec les légendes ; sinon une rangée sans légende (le survol d'une barre dit ce
    /// qu'elle mesure) ; sinon des rangées (chaque pièce garde sa légende si elle tient dans la sienne). Une rangée de plus
    /// coûte sa hauteur aux colonnes : elle ne vient qu'en dernier recours.
    static func planPied(_ pied: [PieceCarte], largeur: CGFloat) -> PlanPied {
        let indices = pied.indices.filter { i in
            switch pied[i] {
            case .places, .liste: false
            case .phrase, .barres, .chiffres: true
            }
        }
        func hauteur(_ rangees: [[Int]]) -> CGFloat {
            rangees.map { r in r.map { hauteurPiecePied(pied[$0]) }.max() ?? 0 }.reduce(0, +)
                + CGFloat(max(0, rangees.count - 1)) * ecartRangeesPied
        }
        func largeurRangee(_ r: [Int], legende: Bool) -> CGFloat {
            r.map { largeurPiecePied(pied[$0], legende: legende) }.reduce(0, +) + CGFloat(max(0, r.count - 1)) * ecartPied
        }
        guard !indices.isEmpty else { return PlanPied(rangees: [], legendes: [], hauteur: 0) }
        for legende in [true, false] where largeurRangee(indices, legende: legende) <= largeur {
            return PlanPied(rangees: [indices], legendes: legende ? Set(indices) : [], hauteur: hauteur([indices]))
        }
        var rangees: [[Int]] = []
        var legendes = Set<Int>()
        var courante: [Int] = []
        var total: CGFloat = 0
        for i in indices {
            let p = pied[i]
            let avec = largeurPiecePied(p, legende: true)
            let gardeLegende = avec <= largeur
            let w = gardeLegende ? avec : largeurPiecePied(p, legende: false)
            if !courante.isEmpty, total + ecartPied + w > largeur {
                rangees.append(courante)
                courante = []
                total = 0
            }
            total += (courante.isEmpty ? 0 : ecartPied) + w
            courante.append(i)
            if gardeLegende { legendes.insert(i) }
        }
        if !courante.isEmpty { rangees.append(courante) }
        return PlanPied(rangees: rangees, legendes: legendes, hauteur: hauteur(rangees))
    }

    static let ecartPied: CGFloat = 28
    static let ecartRangeesPied: CGFloat = 10
    static let largeurLegende: CGFloat = 170

    // MARK: La largeur des barres

    /// Jusqu'à quatorze barres (une semaine, deux) : 26 pt et 7 d'écart. Au-delà (vingt-quatre heures), étroites, pour que
    /// les sept jours, les vingt-quatre heures et trois chiffres tiennent sur UNE rangée du pied (24 × 7 + 23 × 2 = 214 pt ;
    /// à 8 pt, la rangée dépassait la carte de 14 pt et passait sur deux) : une rangée de plus prendrait deux lignes à la file.
    static func largeurBarre(_ n: Int) -> CGFloat { n <= 14 ? 26 : 7 }
    static func ecartBarres(_ n: Int) -> CGFloat { n <= 14 ? 7 : 2 }
    static func largeurBarres(_ n: Int) -> CGFloat {
        CGFloat(n) * largeurBarre(n) + CGFloat(max(0, n - 1)) * ecartBarres(n)
    }

    /// Un libellé sur combien de barres : tous quand les barres sont larges, un sur quatre quand elles sont étroites (40 pt
    /// entre deux, « 13h » en fait 26), comptés DEPUIS LA DERNIÈRE (l'heure en cours est toujours nommée).
    static func libelleMontre(_ i: Int, sur n: Int) -> Bool {
        n <= 14 || (n - 1 - i) % 4 == 0
    }

    static func hauteurPiecePied(_ piece: PieceCarte) -> CGFloat {
        switch piece {
        case .barres(_, let libelles, _, _, _): hauteurBarres + (libelles == nil ? 0 : hauteurLibellesBarres)
        case .chiffres: hauteurChiffres
        default: hauteurPhrasePied
        }
    }

    /// Deux colonnes se partagent la largeur selon leurs places (trois au moins) : la colonne du serveur (quatre places)
    /// est plus large que celle du Mac (trois), comme sur la maquette. Toutes les rangées comptent (17/12) : celles de la
    /// voie longue peuvent passer côte à côte avec les places (`groupePlaces`), et six places dans la largeur de quatre
    /// coupaient chaque titre (« Whis… », « fer… »).
    ///
    /// Deux bornes (23/12 : à trois colonnes, les neuf places de la troisième ne laissaient que 150 pt au Mac, dont le contenu passait
    /// sous la colonne voisine) : au-delà de `placesQuiElargissent`, les places n'élargissent plus ; et aucune colonne ne descend sous
    /// `largeurColonneMin` (deux places lisibles côte à côte), les autres se partagent le reste.
    ///
    /// Le plancher d'une colonne est aussi son EN-TÊTE : « MacBook Air » coupait « 3 en attente » en « 3… » (24/12).
    static let placesQuiElargissent = 10
    static let largeurColonneMin: CGFloat = 212
    static func largeursColonnes(_ colonnes: [ColonneCarte], largeur: CGFloat) -> [CGFloat] {
        guard colonnes.count > 1 else { return colonnes.map { _ in largeur } }
        let poids = colonnes.map { c -> CGFloat in
            let places = c.pieces.reduce(0) { n, p in if case .places(_, let pl) = p { n + pl.count } else { n } }
            return CGFloat(min(placesQuiElargissent, max(3, places)))
        }
        let utile = largeur - ecartColonnes * CGFloat(colonnes.count - 1)
        // Trop étroit pour que toutes aient le minimum : parts égales, jamais un débordement.
        var planchers = colonnes.map { max(largeurColonneMin, largeurEntete($0)) }
        if planchers.reduce(0, +) > utile {
            planchers = colonnes.map { _ in min(largeurColonneMin, utile / CGFloat(colonnes.count)) }
        }
        var auPlancher = Set<Int>()
        // Chaque tour met au moins une colonne au plancher : jamais plus de tours que de colonnes.
        for _ in colonnes {
            let reste = utile - auPlancher.reduce(0) { $0 + planchers[$1] }
            let total = poids.indices.filter { !auPlancher.contains($0) }.map { poids[$0] }.reduce(0, +)
            let largeurs = poids.indices.map { auPlancher.contains($0) ? planchers[$0] : reste * poids[$0] / max(1, total) }
            let nouvelles = largeurs.indices.filter { !auPlancher.contains($0) && largeurs[$0] < planchers[$0] - 0.01 }
            if nouvelles.isEmpty { return largeurs.map { $0.rounded(.down) } }
            auPlancher.formUnion(nouvelles)
        }
        return planchers.map { $0.rounded(.down) }
    }

    /// La largeur qu'il faut à l'en-tête d'une colonne : pictogramme, titre (20 pt), sous-titre (15 pt) et les deux marges.
    static func largeurEntete(_ c: ColonneCarte) -> CGFloat {
        let titre = CGFloat(c.titre.unicodeScalars.count) * 11.5
        let sous = c.sousTitre.map { 10 + CGFloat($0.unicodeScalars.count) * 7.8 } ?? 0
        return (c.icone == nil ? 0 : 27) + titre + sous + 2 * margeColonneH
    }

    /// Les lignes qu'une liste qui en a montre TOUJOURS, quand sa colonne a la place de ses places : `min(n, 3)`.
    static let lignesGaranties = 3

    /// Les pièces d'une colonne, par ORDRE DE PRIORITÉ (17/12 : « On voit parfois 9 autres, des fois 11 » ; « C'est
    /// quoi, les 2 éléments qui ne tiennent pas ici ? ») :
    ///  1. les places, dans l'ordre ;
    ///  2. chaque liste à son minimum garanti (`min(n, 3)` lignes et son « + N autres ») ;
    ///  3. les phrases, UNE ligne chacune (coupées au mot avec « … », le texte entier au toucher) : une phrase ne mange
    ///     donc jamais plus d'une ligne de la file, quelle que soit sa longueur ;
    ///  4. ce qui reste agrandit les listes, dans l'ordre.
    /// Une phrase s'efface avant le minimum d'une file, jamais l'inverse. Le nombre de lignes d'une file ne dépend plus de la
    /// longueur des phrases (seulement de leur NOMBRE). Ce qui ne tient pas est nommé par une ligne touchable qui le montre
    /// (« + 2 : file de la voie longue, mémoire ») ; sa hauteur est réservée d'avance (deux passes au plus).
    static func planColonne(_ colonne: ColonneCarte, largeur: CGFloat, hauteur: CGFloat) -> PlanColonne {
        // Du plus lisible au plus serré : des places larges, avec une file de trois lignes, puis deux, puis une ; seulement ensuite
        // des places étroites. Le nom de qui tient une place passe avant une ligne de file (« + N autres » la rend au toucher).
        // Le premier essai qui ne cache aucune pièce et tient sa file l'emporte ; sinon celui qui cache le moins de pièces, puis celui
        // à qui il manque le moins de lignes.
        func plan(_ h: CGFloat) -> PlanColonne {
            var meilleur: (plan: PlanColonne, cachees: Int, manquantes: Int)?
            for visee in [largeurPlaceLisible, largeurPlaceMin] {
                for garanties in stride(from: lignesGaranties, through: 1, by: -1) {
                    for grouper in [false, true] {
                        let p = allouer(colonne, largeur: largeur, hauteur: h, grouper: grouper, visee: visee, garanties: garanties)
                        let (c, m) = (p.cachees.count, lignesManquantes(p, colonne))
                        if c == 0, lignesManquantes(p, colonne, garanties: garanties) == 0 { return p }
                        if let deja = meilleur, (deja.cachees, deja.manquantes) <= (c, m) { continue }
                        meilleur = (p, c, m)
                    }
                }
            }
            return meilleur?.plan ?? PlanColonne(pieces: [])
        }
        let premier = plan(hauteur)
        guard !premier.cachees.isEmpty else { return premier }
        var second = plan(hauteur - hauteurPlus - ecartPieces)
        if second.cachees.isEmpty { second.cachees = premier.cachees }
        second.libelleCachees = libelleCachees(second.cachees.compactMap { colonne.pieces[safe: $0] }, largeur: largeur)
        return second
    }

    /// Ce qui manque aux listes pour leur minimum garanti (une liste cachée manque de tout son minimum).
    private static func lignesManquantes(_ plan: PlanColonne, _ colonne: ColonneCarte, garanties: Int = lignesGaranties) -> Int {
        colonne.pieces.enumerated().reduce(0) { n, e in
            guard case .liste(_, let lignes, _, _) = e.element else { return n }
            let montrees = plan.pieces.lazy.compactMap { p -> Int? in
                if case .liste(e.offset, let v, _, _) = p { v } else { nil }
            }.first ?? 0
            return n + max(0, min(lignes.count, garanties) - montrees)
        }
    }

    private static func allouer(_ colonne: ColonneCarte, largeur: CGFloat, hauteur: CGFloat, grouper: Bool,
                                visee: CGFloat, garanties: Int) -> PlanColonne {
        var gardees: [Int: PlanPiece] = [:]
        func total(_ g: [Int: PlanPiece]) -> CGFloat {
            g.values.map(\.hauteur).reduce(0, +) + CGFloat(max(0, g.count - 1)) * ecartPieces
        }
        func tient(_ i: Int, _ p: PlanPiece) -> Bool {
            var essai = gardees
            essai[i] = p
            return total(essai) <= hauteur
        }
        // 1. Les places (côte à côte si `grouper` et qu'elles tiennent sur une ligne à `largeurPlaceMin` au moins).
        var i = 0
        while i < colonne.pieces.count {
            guard case .places(let titre, let places) = colonne.pieces[i] else { i += 1; continue }
            var fin = i
            if grouper {
                while case .places? = colonne.pieces[safe: fin + 1],
                      planGroupe(colonne, Array(i...(fin + 1)), largeur: largeur) != nil {
                    fin += 1
                }
            }
            let p: PlanPiece
            if fin > i, let g = planGroupe(colonne, Array(i...fin), largeur: largeur) {
                p = g
            } else {
                let (l, rangees) = largeurPlace(places, largeur: largeur, visee: visee)
                let h = (titre == nil ? 0 : hauteurTitrePiece) + CGFloat(rangees) * hauteurPlace + CGFloat(rangees - 1) * ecartPlaces
                p = .places(index: i, largeur: l, rangees: rangees, hauteur: h)
                fin = i
            }
            if tient(i, p) { gardees[i] = p }
            i = fin + 1
        }
        // 2. Chaque liste à son minimum garanti ; si même lui ne tient pas, moins de lignes (jusqu'à « + N autres » seul).
        for (i, piece) in colonne.pieces.enumerated() {
            guard case .liste(let titre, let lignes, let autres, let pied) = piece else { continue }
            for v in stride(from: min(lignes.count, garanties), through: 0, by: -1) {
                let p = planListe(i, titre: titre, toutes: lignes.count, autres: autres, pied: pied, visibles: v)
                if tient(i, p) { gardees[i] = p; break }
            }
        }
        // 3. Les phrases, une ligne chacune.
        for (i, piece) in colonne.pieces.enumerated() {
            guard case .phrase(let ph) = piece else { continue }
            let p = PlanPiece.phrase(index: i, lignes: 1, hauteur: hauteurLigneTexte, version: phraseSurUneLigne(ph, largeur: largeur))
            if tient(i, p) { gardees[i] = p }
        }
        // 4. Le reste agrandit les listes, dans l'ordre.
        for (i, piece) in colonne.pieces.enumerated() {
            guard case .liste(let titre, let lignes, let autres, let pied) = piece,
                  case .liste(_, let deja, _, _)? = gardees[i] else { continue }
            for v in stride(from: lignes.count, to: deja, by: -1) {
                let p = planListe(i, titre: titre, toutes: lignes.count, autres: autres, pied: pied, visibles: v)
                if tient(i, p) { gardees[i] = p; break }
            }
        }
        // Les barres et les chiffres n'ont pas de place dans une colonne : le contrat les écarte déjà, jamais dessinés ici.
        let dessinees = Set(gardees.values.flatMap(\.indices))
        let cachees = colonne.pieces.indices.filter { i in
            if case .barres = colonne.pieces[i] { return false }
            if case .chiffres = colonne.pieces[i] { return false }
            return !dessinees.contains(i)
        }
        return PlanColonne(pieces: gardees.keys.sorted().compactMap { gardees[$0] }, cachees: cachees)
    }

    /// Des rangées de places consécutives sur UNE ligne, si toutes leurs places y tiennent à `largeurPlaceMin` au moins
    /// (sinon `nil`). Entre deux rangées, `ecartGroupePlaces` au lieu de l'écart de deux places.
    static func planGroupe(_ colonne: ColonneCarte, _ indices: [Int], largeur: CGFloat) -> PlanPiece? {
        var toutes: [PlaceCarte] = []
        var titre = false
        for i in indices {
            guard case .places(let t, let pl)? = colonne.pieces[safe: i] else { return nil }
            toutes += pl
            titre = titre || t != nil
        }
        let dispo = largeur - CGFloat(max(0, indices.count - 1)) * (ecartGroupePlaces - ecartPlaces)
        let (l, rangees) = largeurPlace(toutes, largeur: dispo)
        guard rangees == 1, l >= largeurPlaceMin else { return nil }
        return .groupePlaces(indices: indices, largeur: l, hauteur: (titre ? hauteurTitrePiece : 0) + hauteurPlace)
    }

    /// Une liste qui montre `visibles` lignes : son en-tête, ses lignes, et « + N autres » quand des lignes restent cachées
    /// (ou que le plugin écrit un pied). Aucune ligne qui tient : la liste se réduit à « + N autres », jamais montrée vide.
    private static func planListe(_ i: Int, titre: String?, toutes: Int, autres: Int, pied: String?, visibles: Int) -> PlanPiece {
        let caches = toutes - visibles + autres
        let h = (titre == nil ? 0 : hauteurTitrePiece) + CGFloat(visibles) * hauteurLigne
            + ((caches > 0 || pied != nil) ? hauteurPlus : 0)
        return .liste(index: i, visibles: visibles, plus: caches > 0 ? caches : nil, hauteur: h)
    }

    // MARK: Ce qui ne tient pas : nommé, jamais compté en silence

    /// Le nom court d'une pièce, pour la ligne des pièces cachées : le titre d'une rangée ou d'une liste (« voie longue »,
    /// « file de la voie longue »), les premiers mots d'une phrase (jusqu'à sa première virgule ou ses deux-points, trois mots
    /// au plus : « 2 places fermées », « Mémoire critique »).
    static func nomPiece(_ p: PieceCarte) -> String {
        switch p {
        case .places(let titre, _): return titre ?? "places"
        case .liste(let titre, _, _, _): return titre ?? "liste"
        case .phrase(let ph):
            let tout = phraseComplete(ph)
            let proposition = tout.split(whereSeparator: { ",;:·.".contains($0) }).first.map(String.init) ?? tout
            let mots = proposition.split(separator: " ")
            let gardes = mots.prefix(3).joined(separator: " ")
            return mots.count > 3 ? gardes + "…" : gardes
        case .barres: return "barres"
        case .chiffres: return "chiffres"
        }
    }

    /// « + 2 : file de la voie longue, mémoire » quand les noms tiennent sur une ligne de la colonne, sinon les premiers
    /// noms puis « … », sinon « + N éléments ne tiennent pas ici ». Toujours touchable : le panneau montre tout.
    static func libelleCachees(_ pieces: [PieceCarte], largeur: CGFloat) -> String? {
        guard !pieces.isEmpty else { return nil }
        let noms = pieces.map(nomPiece)
        func tient(_ s: String) -> Bool { CGFloat(s.unicodeScalars.count) * largeurCaractere <= largeur }
        for n in stride(from: noms.count, through: 1, by: -1) {
            let s = "+ \(pieces.count) : " + noms.prefix(n).joined(separator: ", ") + (n < noms.count ? ", …" : "")
            if tient(s) { return s }
        }
        return masquees(pieces.count)
    }

    /// La largeur d'une place normale et le nombre de rangées : le plus petit nombre qui donne à chacune la largeur `visee`, sinon
    /// celui qui les fait les plus larges. Une place courte en fait `largeurCourte(normale:)`.
    static func largeurPlace(_ places: [PlaceCarte], largeur: CGFloat, visee: CGFloat = largeurPlaceMin) -> (CGFloat, Int) {
        func pour(_ dansLaRangee: [PlaceCarte]) -> CGFloat {
            guard !dansLaRangee.isEmpty else { return largeurPlaceMax }
            let courtes = CGFloat(dansLaRangee.filter(\.courte).count)
            let lourdes = CGFloat(dansLaRangee.count) - courtes
            let dispo = largeur - ecartPlaces * CGFloat(dansLaRangee.count - 1)
            // Une rangée de courtes seules (la seconde rangée d'une colonne très pleine) : elles se partagent la largeur.
            guard lourdes > 0 else { return min(largeurPlaceMax, (dispo / courtes).rounded(.down)) }
            // 1. Les courtes aux deux tiers, si cela leur laisse douze caractères.
            var normale = dispo / (lourdes + courtes * facteurCourte)
            if courtes > 0, normale * facteurCourte < largeurCourteMin {
                // 2. Sinon les courtes à leur minimum, les lourdes se partagent le reste ; 3. et si les lourdes deviendraient
                // plus étroites qu'elles, toutes les places ont la même largeur.
                let reste = (dispo - courtes * largeurCourteMin) / lourdes
                normale = reste >= largeurCourteMin ? reste : dispo / (lourdes + courtes)
            }
            return min(largeurPlaceMax, normale.rounded(.down))
        }
        var meilleure = (largeur: max(pour(places), 0), rangees: 1)
        for rangees in 1...rangeesMax where rangees <= max(1, places.count) {
            let parRangee = Self.parRangee(places.count, rangees: rangees)
            // Cinq places en quatre rangées n'en font que trois : ce nombre-là a déjà été essayé.
            guard rangees == 1 || Self.parRangee(places.count, rangees: rangees - 1) != parRangee else { continue }
            let l = stride(from: 0, to: places.count, by: parRangee).map { pour(Array(places.dropFirst($0).prefix(parRangee))) }.min() ?? 0
            if l > meilleure.largeur { meilleure = (l, rangees) }
            if l >= visee { return (l, rangees) }
        }
        return meilleure
    }

    /// Les places d'une rangée, quand `n` places en font `rangees`.
    static func parRangee(_ n: Int, rangees: Int) -> Int { max(1, Int((Double(n) / Double(max(1, rangees))).rounded(.up))) }

    /// Le nombre de lignes qu'une phrase de `caracteres` scalaires occupe dans `largeur` (estimation sur une largeur
    /// moyenne de caractère, toujours pessimiste ; au-delà d'une ligne, 10 % de perte à chaque retour à la ligne).
    static func lignesEstimees(caracteres: Int, largeur: CGFloat, pictogramme: Bool) -> Int {
        let dispo = max(1, largeur - (pictogramme ? 24 : 0))
        let besoin = CGFloat(caracteres) * largeurCaractere
        return besoin <= dispo ? 1 : Int((besoin / (dispo * 0.9)).rounded(.up))
    }

    /// Une phrase de colonne passe sur DEUX lignes au plus ; si elle n'y tient toujours pas, la VERSION PLUS COURTE (la
    /// plus longue des versions qui tient, `versionsPhrase`) plutôt qu'une coupure au milieu d'un mot (« …d'un processus
    /// arrêté, non co… », situation 12). Rend la version à dessiner et son nombre de lignes (1 ou 2).
    static func phraseQuiTient(_ ph: PhraseCarte, largeur: CGFloat, lignesMax: Int = 2) -> (PhraseCarte, Int) {
        let versions = versionsPhrase(ph)
        for v in versions {
            let n = lignesEstimees(caracteres: phraseComplete(v).unicodeScalars.count, largeur: largeur, pictogramme: v.statut != nil)
            if n <= lignesMax { return (v, n) }
        }
        return (versions.last ?? ph, lignesMax)
    }

    /// Une phrase de COLONNE sur une seule ligne (17/12) : l'écrite si elle y tient, sinon coupée à la fin d'un mot et
    /// suivie de « … » (la ponctuation qui pendrait devant est retirée). Le fragment accentué garde sa couleur tant que la
    /// coupe tombe après lui. Le texte entier se lit au toucher, dans le panneau. Pourquoi une ligne et pas deux : une
    /// phrase qui passait sur deux lignes mangeait une ligne de la file de plus, et le nombre de tâches visibles changeait
    /// d'une relecture à l'autre avec la longueur d'un texte (« parfois 9 autres, des fois 11 »).
    static func phraseSurUneLigne(_ ph: PhraseCarte, largeur: CGFloat) -> PhraseCarte {
        func tient(_ n: Int) -> Bool {
            lignesEstimees(caracteres: n, largeur: largeur, pictogramme: ph.statut != nil) <= 1
        }
        let complete = phraseComplete(ph)
        if tient(complete.unicodeScalars.count) { return ph }
        let m = morceaux(ph)
        let t = Array(m.texte), a = Array(m.accent ?? ""), s = Array(m.suite ?? "")
        let tout = t + a + s
        // Les fins de mot, de droite à gauche : juste avant chaque espace.
        for fin in tout.indices.reversed() where tout[fin] == " " && fin > 0 {
            var c = fin
            while c > 0, " ,;:·".contains(tout[c - 1]) { c -= 1 }
            guard c > 0 else { continue }
            let p = tout[..<c]
            guard tient(String(p).unicodeScalars.count + 1) else { continue }
            func morceau(_ x: ArraySlice<Character>) -> String? {
                let mot = String(x.drop(while: { $0 == " " }))
                return mot.isEmpty ? nil : mot
            }
            var texte = String(p.prefix(t.count))
            var accent = morceau(p.dropFirst(t.count).prefix(a.count))
            var suite = morceau(p.dropFirst(t.count + a.count))
            // « … » s'accroche au dernier morceau écrit.
            if let x = suite { suite = x + "…" } else if let x = accent { accent = x + "…" } else { texte += "…" }
            return PhraseCarte(texte: texte, accent: accent, suite: suite, statut: ph.statut)
        }
        // Un premier mot plus long que la ligne : le dessin le coupera en fin de ligne (jamais rien de plus court à offrir).
        return ph
    }

    /// Les versions d'une phrase, de la plus longue (l'écrite) à la plus courte : coupée avant chaque virgule, point-
    /// virgule, deux-points ou « · » (de droite à gauche), le fragment accentué gardé tant que la coupe tombe après lui ;
    /// puis, en dernier recours, les premiers mots de la première proposition suivis de « … ». Jamais un mot coupé.
    static func versionsPhrase(_ ph: PhraseCarte) -> [PhraseCarte] {
        let m = morceaux(ph)
        let t = Array(m.texte), a = Array(m.accent ?? ""), s = Array(m.suite ?? "")
        let tout = t + a + s
        func sansEspaceDeTete(_ x: ArraySlice<Character>) -> String? {
            let mot = String(x.drop(while: { $0 == " " }))
            return mot.isEmpty ? nil : mot
        }
        func version(jusqua c: Int) -> PhraseCarte? {
            var fin = c
            while fin > 0, tout[fin - 1] == " " { fin -= 1 }
            guard fin >= 12 else { return nil }
            let p = tout[..<fin]
            return PhraseCarte(texte: String(p.prefix(t.count)),
                               accent: sansEspaceDeTete(p.dropFirst(t.count).prefix(a.count)),
                               suite: sansEspaceDeTete(p.dropFirst(t.count + a.count)), statut: ph.statut)
        }
        var versions = [ph]
        var premiere = tout.count
        for i in tout.indices.reversed() where i > 0 {
            // Un séparateur de proposition : « , », « ; », « : », « · » suivis d'une espace (jamais le 1,5 d'un nombre).
            guard ",;:·".contains(tout[i]), i + 1 < tout.count, tout[i + 1] == " " else { continue }
            if let v = version(jusqua: i) { versions.append(v) }
            premiere = i
        }
        // Dernier recours : les mots de la première proposition, un par un, et « … ».
        let mots = String(tout[..<premiere]).split(separator: " ")
        for n in stride(from: mots.count - 1, through: 1, by: -1) {
            versions.append(PhraseCarte(texte: mots.prefix(n).joined(separator: " ") + "…", statut: ph.statut))
        }
        var vues = Set<String>()
        return versions.filter { vues.insert(phraseComplete($0)).inserted }
    }

    // MARK: Les mots

    /// Le texte, le fragment accentué et la suite, joints par une espace, sauf devant une ponctuation qui se colle.
    static func morceaux(_ ph: PhraseCarte) -> (texte: String, accent: String?, suite: String?) {
        func colle(_ s: String) -> Bool { s.first.map { ",.)…".contains($0) } ?? false }
        let accent = ph.accent.map { " " + $0 }
        let suite = ph.suite.map { colle($0) ? $0 : " " + $0 }
        return (ph.texte, accent, suite)
    }

    static func phraseComplete(_ ph: PhraseCarte) -> String {
        let m = morceaux(ph)
        return m.texte + (m.accent ?? "") + (m.suite ?? "")
    }

    static func phraseEcartees(_ ecartees: [EcarteeCarte]) -> String? {
        switch ecartees.count {
        case 0: nil
        case 1: ecartees[0].phrase
        default: L("\(ecartees.count) pièces de cette carte sont écartées (mal écrites ou inconnues de cette app).")
        }
    }

    /// Le mot et le symbole d'une étiquette : écrits par le Dashboard, jamais par le plugin.
    static func etiquette(_ e: EtiquetteCarte) -> (symbole: String, mot: String) {
        switch e {
        case .priorite: ("arrow.up", L("priorité"))
        case .court: ("bolt.fill", "court")
        case .suspendu: ("pause.fill", "suspendu")
        case .longue: ("tortoise.fill", "longue")
        case .aVide: ("circle.dashed", L("à vide"))
        case .pret: ("arrow.uturn.right", L("prêtée"))
        case .equite: ("scalemass", L("équité"))
        }
    }

    /// Le mot d'une place sans titre, selon son état : « libre » et « je ne sais pas » ne se confondent jamais.
    static func motPlace(_ e: EtatPlaceCarte) -> String {
        switch e {
        case .libre: L("libre")
        case .prise: L("prise")
        case .surveiller: L("à surveiller")
        case .panne: L("en panne")
        case .suspendue: L("suspendue")
        case .inconnue: L("je ne sais pas")
        }
    }

    /// « + 12 autres », ou « + 1 autre ».
    static func plus(_ n: Int) -> String { n > 1 ? L("+ \(n) autres") : L("+ 1 autre") }

    static func masquees(_ n: Int) -> String { n > 1 ? L("+ \(n) éléments ne tiennent pas ici") : L("+ 1 élément ne tient pas ici") }

    // MARK: La frise

    struct HeureFrise: Equatable {
        var x: CGFloat
        var texte: String
        var forte: Bool
    }

    /// La position d'un instant sur la frise (0…largeur, bornée : une plage qui déborde est coupée au bord).
    static func position(_ t: Int, frise: FriseCarte, largeur: CGFloat) -> CGFloat {
        let f = CGFloat(t - frise.debut) / CGFloat(frise.fin - frise.debut)
        return min(max(f, 0), 1) * largeur
    }

    /// Les heures écrites sous la frise : l'instant présent d'abord (en gras), puis les bornes des plages, puis le début et
    /// la fin. Une heure qui chevaucherait une heure déjà gardée est sautée : jamais deux heures l'une sur l'autre.
    static func heures(_ frise: FriseCarte, largeur: CGFloat, fuseau: TimeZone = .current) -> [HeureFrise] {
        var candidates: [(Int, Bool)] = []
        if let m = frise.maintenant, m >= frise.debut, m <= frise.fin { candidates.append((m, true)) }
        for rail in frise.rails {
            for plage in rail.plages {
                for t in [plage.fin, plage.debut] where t > frise.debut && t < frise.fin { candidates.append((t, false)) }
            }
        }
        candidates += [(frise.debut, false), (frise.fin, false)]
        var gardees: [HeureFrise] = []
        for (t, forte) in candidates {
            let x = position(t, frise: frise, largeur: largeur)
            guard !gardees.contains(where: { abs($0.x - x) < largeurHeure + 6 }) else { continue }
            gardees.append(HeureFrise(x: x, texte: heure(t, fuseau: fuseau), forte: forte))
        }
        return gardees.sorted { $0.x < $1.x }
    }

    static func heure(_ t: Int, fuseau: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = fuseau
        let c = cal.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(t)))
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    // MARK: Les barres

    /// La hauteur de chaque barre (0…`hauteurBarres`) : nil = non mesuré (dessiné à part, jamais comme zéro). Une valeur
    /// positive a au moins 3 pt, pour se distinguer d'un zéro.
    static func hauteursBarres(_ valeurs: [Double?]) -> [CGFloat?] {
        let max = valeurs.compactMap { $0 }.max() ?? 0
        return valeurs.map { v in
            guard let v else { return nil }
            guard max > 0, v > 0 else { return 0 }
            return Swift.max(3, CGFloat(v / max) * hauteurBarres)
        }
    }
}
