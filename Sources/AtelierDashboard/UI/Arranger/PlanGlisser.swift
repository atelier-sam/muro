import CoreGraphics
import Foundation
import MonitorEngine

// MARK: - Glisser dans le mode « arranger » (#72, A2b) : les décisions PURES du geste
//
// Pendant un glisser, rien n'est écrit : la vue montre une OMBRE de destination (le cadre des cases visées, valide ou
// refusée) et une phrase. Les deux viennent du `Resultat` que le modèle rend pour ce geste sans le faire
// (`ModeleDispositionMur.essai`) : ici on ne fait que le LIRE (déplacement ou échange, forme obtenue, refus), jamais
// rejouer une règle d'`EditionMur`. Au lâcher, le geste passe par le modèle (`deposer`, `poserDepuisLeBac`,
// `changerFormeParLaMain`, `changerPage`), qui écrit ou dit son refus : la phrase qui reste au bandeau est la sienne.

enum PlanGlisser {

    /// Ce que la main tient.
    enum Source: Equatable, Sendable {
        /// Une carte du mur, prise n'importe où sur elle.
        case carte(WidgetRef)
        /// Le coin bas-droit d'une carte : sa taille.
        case coin(WidgetRef)
        /// Une carte du bac (hors du mur).
        case bac(WidgetRef)

        var ref: WidgetRef {
            switch self {
            case .carte(let r), .coin(let r), .bac(let r): r
            }
        }
    }

    /// Où est le pointeur, dans le repère de l'arrangeur (`ArrangerMurVue.espace`).
    enum Cible: Equatable, Sendable {
        /// Sur la grille : le point dans le repère de la GRILLE (912 × 364 sur le mur).
        case grille(CGPoint)
        /// Sur l'onglet d'une page du bandeau.
        case onglet(PageMur)
        /// Ailleurs (le bac, la phrase, les marges) : un lâcher n'y fait rien.
        case dehors
    }

    /// Les cadres que la vue a MESURÉS dans son repère : la grille et les deux onglets.
    struct Reperes: Equatable, Sendable {
        var grille: CGRect = .null
        var onglets: [PageMur: CGRect] = [:]
    }

    /// Le cadre de cases à dessiner : où la carte irait, et sous quelle forme.
    struct Ombre: Equatable, Sendable {
        let colonne: Int
        let ligne: Int
        let forme: Forme
        let valide: Bool
        /// Le mot posé sur l'ombre (« Ici », « Large (3 × 2) », « Pas ici »…) ; la phrase entière est au bandeau.
        let etiquette: String
        /// La même, plus courte, pour une ombre d'une case où l'étiquette ne tient pas à 22 pt (« Échange », « 3 × 2 »).
        let etiquetteCourte: String

        init(colonne: Int, ligne: Int, forme: Forme, valide: Bool, etiquette: String, courte: String? = nil) {
            self.colonne = colonne; self.ligne = ligne; self.forme = forme; self.valide = valide
            self.etiquette = etiquette; self.etiquetteCourte = courte ?? etiquette
        }
    }

    /// Le geste que le lâcher passera au modèle.
    enum Lacher: Equatable, Sendable {
        case deposer(WidgetRef, colonne: Int, ligne: Int)
        case poser(WidgetRef, PageMur, colonne: Int, ligne: Int)
        case forme(WidgetRef, colonnes: Int, lignes: Int)
        case page(WidgetRef, PageMur)
    }

    struct Verdict: Equatable, Sendable {
        let ombre: Ombre?
        /// L'onglet sous la main (cerné pendant le glisser).
        let ongletVise: PageMur?
        let phrase: PlanArranger.Phrase
        /// Nil : lâcher ici ne fait rien (la carte à sa place, le pointeur hors de la grille).
        let lacher: Lacher?
        /// Un échange : où irait l'AUTRE carte (la place que la carte tenue libère), lu dans le résultat.
        var ombreEchange: Ombre? = nil
    }

    /// Les mots courts de l'ombre.
    enum Etiquette {
        static let ici = L("Ici")
        static let refus = L("Pas ici")
        static let saPlace = L("Sa place")
        static let echangeCourt = L("Échange")
        static func echange(_ titre: String) -> String { L("Échange avec « \(titre) »") }
        static func cases(_ forme: Forme) -> String { "\(forme.cases.colonnes) × \(forme.cases.lignes)" }
    }

    // MARK: Où est la main

    /// L'onglet d'abord (il est hors de la grille), puis la grille (le point y est ramené à son repère), sinon dehors.
    static func cible(_ point: CGPoint, reperes: Reperes) -> Cible {
        guard point.x.isFinite, point.y.isFinite else { return .dehors }
        for page in [PageMur.premiere, .seconde] where reperes.onglets[page]?.contains(point) == true { return .onglet(page) }
        let g = reperes.grille
        guard !g.isNull, g.contains(point) else { return .dehors }
        return .grille(CGPoint(x: point.x - g.minX, y: point.y - g.minY))
    }

    /// La case SOUS le point (repère de la grille) : une gouttière se partage par moitié entre ses deux cases. Pas bornée
    /// (c'est le geste qui refuse « hors de la grille ») ; nil pour un point illisible.
    static func caseSous(_ point: CGPoint, geometrie: GeometrieGrille = .mur) -> (colonne: Int, ligne: Int)? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let pasX = geometrie.largeurColonne + geometrie.gouttiere, pasY = geometrie.hauteurLigne + geometrie.gouttiere
        guard pasX > 0, pasY > 0 else { return nil }
        let borne: CGFloat = 1_000_000
        let c = min(max(((point.x + geometrie.gouttiere / 2) / pasX).rounded(.down), -borne), borne)
        let l = min(max(((point.y + geometrie.gouttiere / 2) / pasY).rounded(.down), -borne), borne)
        return (Int(c), Int(l))
    }

    /// Le rectangle que dessine le coin tiré de `translation` : la taille de la forme actuelle plus le déplacement, en cases
    /// ARRONDIES (une colonne de plus dès la moitié de la suivante). Au départ (translation nulle), c'est exactement la forme
    /// actuelle, où que la poignée soit dessinée : un toucher sur le coin ne change rien. Au moins 1 × 1.
    static func rectangleTire(forme: Forme, translation: CGSize, geometrie: GeometrieGrille = .mur) -> (colonnes: Int, lignes: Int) {
        let taille = forme.taille(grille: geometrie)
        let pasX = geometrie.largeurColonne + geometrie.gouttiere, pasY = geometrie.hauteurLigne + geometrie.gouttiere
        func cases(_ longueur: CGFloat, _ pas: CGFloat, _ actuel: Int) -> Int {
            guard longueur.isFinite, pas > 0 else { return actuel }
            let n = ((longueur + geometrie.gouttiere) / pas).rounded()
            return Int(min(max(n, 1), 100))
        }
        return (cases(taille.width + translation.width, pasX, forme.cases.colonnes),
                cases(taille.height + translation.height, pasY, forme.cases.lignes))
    }

    /// L'ombre se DESSINE dans la grille même quand la case visée en sort (le refus le dit) : bornée pour le dessin seulement.
    static func bornee(colonne: Int, ligne: Int, forme: Forme, geometrie: GeometrieGrille = .mur) -> (colonne: Int, ligne: Int) {
        (min(max(colonne, 0), max(0, geometrie.colonnes - forme.cases.colonnes)),
         min(max(ligne, 0), max(0, geometrie.lignes - forme.cases.lignes)))
    }

    // MARK: Les verdicts (lecture du Resultat d'essai)

    /// Une carte lâchée à (`colonne`, `ligne`) de sa page : `resultat` est `EditionMur.deposer` joué en essai.
    static func verdictCarte(_ ref: WidgetRef, colonne: Int, ligne: Int, avant: DispositionMur, resultat: EditionMur.Resultat,
                             geometrie: GeometrieGrille = .mur,
                             titre: (WidgetRef) -> String = { TitresWidgets.titre($0) }) -> Verdict {
        guard let pose = avant.pose(ref) else { return dehors(.carte(ref)) }
        if colonne == pose.colonne, ligne == pose.ligne {
            return Verdict(ombre: Ombre(colonne: colonne, ligne: ligne, forme: pose.forme, valide: true, etiquette: Etiquette.saPlace),
                           ongletVise: nil,
                           phrase: .init(texte: L("« \(titre(ref)) » reste à sa place : lâche-la sur une autre case."), refus: false),
                           lacher: nil)
        }
        switch resultat {
        case .success(let apres):
            // L'échange se LIT dans le résultat : une autre carte de la page a changé de case.
            let echange = apres.poses.first { p in
                p.ref != ref && p.page == pose.page && avant.pose(p.ref).map { ($0.colonne, $0.ligne) != (p.colonne, p.ligne) } == true
            }?.ref
            let etiquette = echange.map { Etiquette.echange(titre($0)) } ?? Etiquette.ici
            let texte = echange.map { L("Lâche : « \(titre(ref)) » et « \(titre($0)) » échangent leur place.") }
                ?? L("Lâche ici pour poser « \(titre(ref)) ».")
            let autre = echange.flatMap { apres.pose($0) }.map {
                Ombre(colonne: $0.colonne, ligne: $0.ligne, forme: $0.forme, valide: true, etiquette: titre($0.ref))
            }
            return Verdict(ombre: Ombre(colonne: colonne, ligne: ligne, forme: pose.forme, valide: true, etiquette: etiquette,
                                        courte: echange == nil ? nil : Etiquette.echangeCourt),
                           ongletVise: nil, phrase: .init(texte: texte, refus: false),
                           lacher: .deposer(ref, colonne: colonne, ligne: ligne), ombreEchange: autre)
        case .failure(let refus):
            let b = bornee(colonne: colonne, ligne: ligne, forme: pose.forme, geometrie: geometrie)
            // Lâchée quand même, le modèle refuse et DIT sa phrase (la même) : elle reste au bandeau, rien n'a bougé.
            return Verdict(ombre: Ombre(colonne: b.colonne, ligne: b.ligne, forme: pose.forme, valide: false, etiquette: Etiquette.refus),
                           ongletVise: nil, phrase: .init(texte: refus.phrase, refus: true),
                           lacher: .deposer(ref, colonne: colonne, ligne: ligne))
        }
    }

    /// Le coin tiré à `colonnes` × `lignes` : `resultat` est `EditionMur.changerFormeParLaMain` joué en essai. Quand la forme
    /// dessinée n'est pas celle obtenue, la phrase dit pourquoi : la carte ne la prend pas (non déclarée), ou elle ne tient
    /// pas ici, et nomme la plus proche (comme la maquette).
    static func verdictCoin(_ ref: WidgetRef, colonnes: Int, lignes: Int, avant: DispositionMur, resultat: EditionMur.Resultat,
                            declarees: [Forme], titre: (WidgetRef) -> String = { TitresWidgets.titre($0) }) -> Verdict {
        guard let pose = avant.pose(ref) else { return dehors(.coin(ref)) }
        switch resultat {
        case .success(let apres):
            let obtenue = apres.pose(ref)?.forme ?? pose.forme
            let voulue = Forme.allCases.first { $0.cases.colonnes == colonnes && $0.cases.lignes == lignes }
            let texte: String
            if let voulue, voulue != obtenue {
                texte = declarees.contains(voulue)
                    ? L("« \(voulue.libelle) » ne tient pas ici : la plus proche est \(obtenue.libelleAvecCases).")
                    : L("« \(titre(ref)) » ne prend pas la taille « \(voulue.libelle) » : la plus proche est \(obtenue.libelleAvecCases).")
            } else {
                texte = L("Taille \(obtenue.libelleAvecCases).")
            }
            return Verdict(ombre: Ombre(colonne: pose.colonne, ligne: pose.ligne, forme: obtenue, valide: true,
                                        etiquette: obtenue.libelleAvecCases, courte: Etiquette.cases(obtenue)),
                           ongletVise: nil, phrase: .init(texte: texte, refus: false),
                           lacher: obtenue == pose.forme ? nil : .forme(ref, colonnes: colonnes, lignes: lignes))
        case .failure(let refus):
            return Verdict(ombre: Ombre(colonne: pose.colonne, ligne: pose.ligne, forme: pose.forme, valide: false,
                                        etiquette: Etiquette.refus),
                           ongletVise: nil, phrase: .init(texte: refus.phrase, refus: true),
                           lacher: .forme(ref, colonnes: colonnes, lignes: lignes))
        }
    }

    /// Une carte du bac au-dessus de la case (`colonne`, `ligne`) de `page` : `resultat` est `EditionMur.poserDepuisLeBac`
    /// joué en essai. L'ombre prend la forme que le modèle choisirait à cette case ; sur une carte, le refus en phrase.
    static func verdictBac(_ ref: WidgetRef, page: PageMur, colonne: Int, ligne: Int, resultat: EditionMur.Resultat,
                           geometrie: GeometrieGrille = .mur,
                           titre: (WidgetRef) -> String = { TitresWidgets.titre($0) }) -> Verdict {
        switch resultat {
        case .success(let apres):
            let forme = apres.pose(ref)?.forme ?? .small
            return Verdict(ombre: Ombre(colonne: colonne, ligne: ligne, forme: forme, valide: true, etiquette: forme.libelleAvecCases,
                                        courte: Etiquette.cases(forme)),
                           ongletVise: nil,
                           phrase: .init(texte: L("Lâche ici : « \(titre(ref)) », taille \(forme.libelleAvecCases)."), refus: false),
                           lacher: .poser(ref, page, colonne: colonne, ligne: ligne))
        case .failure(let refus):
            let b = bornee(colonne: colonne, ligne: ligne, forme: .small, geometrie: geometrie)
            return Verdict(ombre: Ombre(colonne: b.colonne, ligne: b.ligne, forme: .small, valide: false, etiquette: Etiquette.refus),
                           ongletVise: nil, phrase: .init(texte: refus.phrase, refus: true),
                           lacher: .poser(ref, page, colonne: colonne, ligne: ligne))
        }
    }

    /// Une carte (du mur ou du bac) au-dessus de l'onglet `page` : `resultat` est `EditionMur.changerPage` joué en essai. Une
    /// carte du mur sur l'onglet de SA page n'a nulle part où aller : rien au lâcher.
    static func verdictOnglet(_ source: Source, page: PageMur, avant: DispositionMur, resultat: EditionMur.Resultat,
                              titre: (WidgetRef) -> String = { TitresWidgets.titre($0) }) -> Verdict {
        let ref = source.ref
        if case .carte = source, avant.pose(ref)?.page == page {
            return Verdict(ombre: nil, ongletVise: nil,
                           phrase: .init(texte: L("« \(titre(ref)) » est déjà en \(page.libelle.lowercased())."), refus: false),
                           lacher: nil)
        }
        switch resultat {
        case .success:
            return Verdict(ombre: nil, ongletVise: page,
                           phrase: .init(texte: L("Lâche pour poser « \(titre(ref)) » en \(page.libelle.lowercased())."), refus: false),
                           lacher: .page(ref, page))
        case .failure(let refus):
            return Verdict(ombre: nil, ongletVise: page, phrase: .init(texte: refus.phrase, refus: true), lacher: .page(ref, page))
        }
    }

    /// Le pointeur hors de la grille et des onglets : rien au lâcher, la phrase dit où lâcher.
    static func dehors(_ source: Source) -> Verdict {
        let texte = switch source {
        case .bac: L("Lâche sur une case libre de la grille.")
        case .carte: L("Lâche sur la grille, ou sur l'onglet de l'autre page.")
        case .coin: L("Tire le coin sur la grille.")
        }
        return Verdict(ombre: nil, ongletVise: nil, phrase: .init(texte: texte, refus: false), lacher: nil)
    }
}
