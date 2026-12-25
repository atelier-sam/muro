import CoreGraphics
import Foundation
import MonitorEngine

// MARK: - Arranger le mur sur le mur (#72, A2a) : les décisions PURES du mode
//
// Le mode « arranger » édite le RANGEMENT (`ModeleDispositionMur.disposition`) par les gestes d'`EditionMur`, jamais
// l'affichage (`resultat`, qui porte les échanges des alertes). Tout ce que la vue aurait à décider est ici, testé sans
// écran : l'appui long qui ouvre le mode, la carte sous le doigt, les touches, la forme suivante, les pages du bac, la
// phrase du bandeau. La vue n'a aucune règle : un refus est la phrase du modèle, jamais recalculée.

/// L'appui long qui ouvre le mode depuis le mur (décision #72 : 0,6 s sans bouger de plus de 8 pt).
enum PlanAppuiLong {
    static let duree: TimeInterval = 0.6
    /// En points de la FENÊTRE (ceux que le doigt parcourt sur la dalle) : sur la Wokyis le canevas est à l'échelle 1, ce sont
    /// les mêmes ; sur un écran plus grand, 8 pt d'écran restent 8 pt sous le doigt.
    static let tolerance: CGFloat = 8

    /// Le doigt a-t-il assez bougé pour que ce ne soit plus un appui (mais un glissé, un scrub) ? Un point abîmé compte pour
    /// « bougé » : on n'ouvre jamais le mode sur une mesure qu'on ne sait pas lire.
    static func abouge(depuis a: CGPoint, a b: CGPoint) -> Bool {
        let dx = b.x - a.x, dy = b.y - a.y
        guard dx.isFinite, dy.isFinite else { return true }
        return (dx * dx + dy * dy) > tolerance * tolerance
    }

    /// La carte sous `point` (repère de la grille, 912 × 364 sur le mur) : celle qui est DESSINÉE là. Nil hors de toute carte (une
    /// case vide, une gouttière, le bas d'une bande sous ses cartes) : l'appui n'ouvre rien.
    ///
    /// `cartes` (M10, revue AVAL #72) : les cadres MESURÉS des cartes de bande, à leur hauteur naturelle (`CadresTuilesCle`, ceux
    /// que la grille dessine). Une carte de bande plus haute que sa case pousse sa voisine vers le bas : la case d'en dessous montre
    /// encore la première carte. Sans mesure (héros, carte à sa case), le cadre de la case.
    static func carteSous(_ point: CGPoint, placements: [Placement], cartes: [String: CGRect] = [:],
                          geometrie: GeometrieGrille = .mur) -> WidgetRef? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return placements.first { pl in
            let mesure = cartes[pl.ref.cle].flatMap { $0.isNull || $0.isInfinite || $0.isEmpty ? nil : $0 }
            return (mesure ?? geometrie.cadre(pl)).contains(point)
        }?.ref
    }

    /// Un point de la FENÊTRE (origine en haut à gauche, celui du `mouseDown`) ramené dans le repère de la grille, par la même
    /// transformation que le rendu : le canevas `taille` est posé, mis à l'échelle, dans `canevas` (mesuré par
    /// `mesureCanevas`), et la grille occupe `grille` dans le canevas. Nil sur une mesure absente ou abîmée.
    static func pointDansLaGrille(_ pointFenetre: CGPoint, canevas: CGRect, grille: CGRect,
                                  taille: CGSize = RepereCanevas.mur) -> CGPoint? {
        guard !grille.isNull, !grille.isInfinite,
              let c = pointDansLeCanevas(pointFenetre, canevas: canevas, taille: taille) else { return nil }
        return CGPoint(x: c.x - grille.minX, y: c.y - grille.minY)
    }

    /// Un point de la fenêtre dans le repère du canevas (celui de l'arrangeur, posé à l'origine du canevas).
    static func pointDansLeCanevas(_ pointFenetre: CGPoint, canevas: CGRect, taille: CGSize = RepereCanevas.mur) -> CGPoint? {
        guard canevas.width > 1, taille.width > 0, pointFenetre.x.isFinite, pointFenetre.y.isFinite else { return nil }
        let echelle = canevas.width / taille.width
        return CGPoint(x: (pointFenetre.x - canevas.minX) / echelle, y: (pointFenetre.y - canevas.minY) / echelle)
    }

    /// Où l'éditeur des cases (à la forme de la référence) tombe dans la fenêtre : le plus grand possible, centré dans le canevas.
    static func cadreEditeur(dans canevas: CGRect) -> CGRect {
        let mur = RepereCanevas.mur
        let e = min(canevas.width / mur.width, canevas.height / mur.height)
        return CGRect(x: canevas.midX - mur.width * e / 2, y: canevas.midY - mur.height * e / 2, width: mur.width * e, height: mur.height * e)
    }

    /// La carte sous l'appui : au point APPUYÉ quand la grille est mesurée, au dernier survol sinon (appoint).
    static func carteDepuisLaFenetre(_ appui: AppuiSurLeMur, canevas: CGRect, taille: CGSize = RepereCanevas.mur, placements: [Placement],
                                     geometrie: GeometrieGrille = .mur) -> WidgetRef? {
        let point = appui.grille.flatMap { pointDansLaGrille(appui.pointFenetre, canevas: canevas, grille: $0, taille: taille) } ?? appui.survol
        return point.flatMap { carteSous($0, placements: placements, cartes: appui.cartes, geometrie: geometrie) }
    }

    /// La page du rangement que montre une page du carrousel ; nil pour une page qui n'est pas le mur (Ambient, unités).
    static func pageDuRangement(_ page: DashPage?) -> PageMur? {
        if page == .dashboard { return .premiere }
        if page == .murSuite { return .seconde }
        return nil
    }
}

/// Où l'on arrange (#72, A3) : UN seul éditeur, deux surfaces. Le mur (la racine, sous les doigts) et la fenêtre de Réglages
/// (sur le Mac, au pointeur précis). Ce qui les distingue est ici, en règles nommées, jamais en `if` épars dans la vue.
enum SurfaceArranger: Equatable, Sendable {
    case mur
    case reglages

    /// « Terminé » : le mur sort du mode ; les Réglages n'en ont pas (le mode y est ouvert d'emblée, on ferme la fenêtre).
    var aUnBoutonTermine: Bool { self == .mur }
    /// Échap sans geste en cours : sur le mur il sort du mode (`RootView.closeDetail`) ; dans les Réglages il ne ferme RIEN
    /// d'autre que le geste en cours (ni la fenêtre, ni une page).
    var echapFermeLeMode: Bool { self == .mur }
    /// Tab choisit la carte suivante sur le mur (rien d'autre n'y prend le focus). Dans les Réglages, Tab reste au système :
    /// c'est lui qui mène le focus du clavier vers « Rétablir », « Voir une alerte », le rail. Les flèches y choisissent.
    var tabChoisitUneCarte: Bool { self == .mur }
}

/// Ce qu'une touche fait dans le mode (une « carte choisie », décision #72) : Tab et flèches choisissent quand aucune n'est
/// en main ; Entrée la prend ; flèches la déplacent ; + − changent sa forme ; Suppr la range au bac ; Entrée ou Échap la lâchent.
enum ActionClavierArranger: Equatable {
    /// Choisir la carte suivante (+1) ou précédente (−1) dans l'ordre de lecture.
    case choisir(Int)
    case prendre
    case lacher
    case decaler(colonnes: Int, lignes: Int)
    /// La forme déclarée suivante (+1, plus grande) ou précédente (−1).
    case forme(Int)
    case auBac
    /// Consommée sans effet (Tab pendant qu'une carte est en main : la main ne lâche pas en silence).
    case rien
}

enum PlanClavierArranger {
    /// Codes des touches (clavier Mac, indépendants de la disposition).
    enum Code {
        static let tab: UInt16 = 48, retour: UInt16 = 36, entree: UInt16 = 76, echap: UInt16 = 53
        static let effacer: UInt16 = 51, supprimer: UInt16 = 117
        static let gauche: UInt16 = 123, droite: UInt16 = 124, bas: UInt16 = 125, haut: UInt16 = 126
        static let plusPave: UInt16 = 69, moinsPave: UInt16 = 78
    }

    /// L'action d'une touche, ou nil : la touche continue son chemin (⌘Q, ⌘,… ; sur le mur, Échap sans carte en main sort du
    /// mode par la fermeture de la racine, `RootView.closeDetail` ; dans les Réglages il est retenu, `SurfaceArranger`).
    static func action(code: UInt16, caracteres: String, majuscule: Bool, autreModificateur: Bool,
                       choisie: Bool, enMain: Bool, surface: SurfaceArranger = .mur) -> ActionClavierArranger? {
        if autreModificateur { return nil }
        switch code {
        case Code.tab:
            guard surface.tabChoisitUneCarte else { return nil }
            return enMain ? .rien : .choisir(majuscule ? -1 : 1)
        case Code.gauche, Code.droite, Code.haut, Code.bas:
            let (c, l): (Int, Int) = switch code {
            case Code.gauche: (-1, 0)
            case Code.droite: (1, 0)
            case Code.haut: (0, -1)
            default: (0, 1)
            }
            if enMain { return .decaler(colonnes: c, lignes: l) }
            return .choisir(c + l)
        case Code.retour, Code.entree:
            if enMain { return .lacher }
            return choisie ? .prendre : .choisir(1)
        case Code.echap:
            if enMain { return .lacher }
            return surface.echapFermeLeMode ? nil : .rien
        case Code.effacer, Code.supprimer:
            return choisie ? .auBac : nil
        case Code.plusPave:
            return choisie ? .forme(1) : nil
        case Code.moinsPave:
            return choisie ? .forme(-1) : nil
        default:
            guard choisie else { return nil }
            if caracteres == "+" || caracteres == "=" { return .forme(1) }
            if caracteres == "-" || caracteres == "_" { return .forme(-1) }
            return nil
        }
    }
}

enum PlanArranger {

    /// L'ordre de lecture d'une page (ligne, puis colonne) : celui de Tab et des flèches.
    static func ordreDeLecture(_ placements: [Placement]) -> [WidgetRef] {
        placements.sorted { ($0.ligne, $0.colonne, $0.ref.cle) < ($1.ligne, $1.colonne, $1.ref.cle) }.map(\.ref)
    }

    /// La carte suivante (`sens` +1) ou précédente (−1), en boucle ; la première (ou la dernière) quand rien n'est choisi.
    static func suivante(_ choisie: WidgetRef?, dans ordre: [WidgetRef], sens: Int) -> WidgetRef? {
        guard !ordre.isEmpty else { return nil }
        guard let choisie, let i = ordre.firstIndex(of: choisie) else { return sens < 0 ? ordre.last : ordre.first }
        let n = ordre.count
        return ordre[((i + sens) % n + n) % n]
    }

    /// La forme déclarée voisine de `actuelle` par taille (aire, puis ordre déclaré) : +1 la suivante plus grande, −1 la plus
    /// petite. Nil au bout : + sur la plus grande ne fait rien (et ne tourne pas vers la plus petite).
    static func formeVoisine(_ actuelle: Forme, declarees: [Forme], sens: Int) -> Forme? {
        let parTaille = declarees.enumerated().sorted { ($0.element.aire, $0.offset) < ($1.element.aire, $1.offset) }.map(\.element)
        guard let i = parTaille.firstIndex(of: actuelle) else { return parTaille.first }
        let j = i + (sens >= 0 ? 1 : -1)
        return parTaille.indices.contains(j) ? parTaille[j] : nil
    }

    /// Les cases libres à dessiner en pointillé : celles qu'aucune carte ne couvre, MOINS celles que la bande d'une carte à
    /// hauteur naturelle se réserve (`Grille.bandes` : une carte de rail seule dans sa colonne descend jusqu'au bas de la
    /// grille). Sans ce retrait, la case « libre » se dessinait SOUS la carte qui la recouvre (capture du 03/12).
    static func casesLibresVisibles(_ placements: [Placement], geometrie: GeometrieGrille = .mur,
                                    enBande: (Placement) -> Bool) -> [PlanDisposition.Case] {
        var couvertes = Set<PlanDisposition.Case>()
        for b in Grille.bandes(placements, geometrie: geometrie, enBande: enBande) {
            for c in b.colonne..<b.colonne.ajoutSature(b.largeur) {
                for l in b.ligne..<b.ligne.ajoutSature(b.lignes) { couvertes.insert(.init(colonne: c, ligne: l)) }
            }
        }
        return PlanDisposition.casesLibres(placements, geometrie: geometrie).filter { !couvertes.contains($0) }
    }

    // MARK: Le bac

    /// Les cartes du bac (hors du mur), dans l'ordre de leur titre : la liste ne saute pas quand une carte y entre.
    static func bac(_ disposition: DispositionMur, titre: (WidgetRef) -> String = { TitresWidgets.titre($0) }) -> [WidgetRef] {
        disposition.poses.filter { $0.page == .masque }.map(\.ref)
            .sorted { (titre($0).localizedLowercase, $0.cle) < (titre($1).localizedLowercase, $1.cle) }
    }

    /// Les pages du bac : jamais de défilement sur le mur (décision #72), des pages ‹ ›.
    static func pages(_ refs: [WidgetRef], parPage: Int) -> [[WidgetRef]] {
        let n = max(1, parPage)
        guard !refs.isEmpty else { return [[]] }
        return stride(from: 0, to: refs.count, by: n).map { Array(refs[$0..<min($0 + n, refs.count)]) }
    }

    /// Les pages du bac quand chaque puce a SA largeur (son titre seul, mesuré par la vue, A2b) : tout sur une page si tout
    /// tient sans flèches ; sinon des pages remplies dans l'ordre, dans `disponible − fleches`. Au moins une puce par page
    /// (une carte du bac est toujours atteignable, même plus large que la place). Une largeur illisible compte pour toute
    /// la place : elle a sa page à elle, elle ne fait pas déborder ses voisines.
    static func pages(_ refs: [WidgetRef], largeur: (WidgetRef) -> CGFloat, disponible: CGFloat, ecart: CGFloat,
                      fleches: CGFloat) -> [[WidgetRef]] {
        guard !refs.isEmpty else { return [[]] }
        guard disponible.isFinite, disponible > 0 else { return refs.map { [$0] } }
        let largeurs = refs.map { r -> CGFloat in let l = largeur(r); return l.isFinite && l >= 0 ? l : disponible }
        let toutes = largeurs.reduce(0, +) + ecart * CGFloat(refs.count - 1)
        if toutes <= disponible { return [refs] }
        let place = max(0, disponible - fleches)
        var pages: [[WidgetRef]] = [], courante: [WidgetRef] = [], occupe: CGFloat = 0
        for (ref, l) in zip(refs, largeurs) {
            let besoin = courante.isEmpty ? l : occupe + ecart + l
            if !courante.isEmpty, besoin > place {
                pages.append(courante); courante = [ref]; occupe = l
            } else {
                courante.append(ref); occupe = besoin
            }
        }
        if !courante.isEmpty { pages.append(courante) }
        return pages
    }

    /// Le prix d'une carte du bac (#72, A4) : celui que son unité déclare (`ReglagesUnite.prix`), celui du manifeste d'un
    /// plugin. Nil : on ne sait pas ce qu'elle demande (un plugin sans manifeste lisible), la puce garde son titre seul.
    @MainActor static func prix(_ ref: WidgetRef, modules: [any WidgetModule]) -> String? {
        switch ref {
        case .natif(let kind): RegistreModules.module(kind)?.reglages.prix
        case .plugin: (RegistreWidgets.module(ref, parmi: modules) as? any PrixDeCarte)?.prix
        }
    }

    /// Ce que montre une puce du bac et sa largeur (A4). Le prix vit sous le titre, sur UNE ligne, à 22 pt : s'il ne tient
    /// pas dans la puce la plus large (`plafond`), la puce garde son titre seul (jamais un prix coupé au milieu d'un mot).
    /// Avant la mesure (largeurs nil) : le plafond, titre seul.
    struct Puce: Equatable {
        let largeur: CGFloat
        let avecPrix: Bool
    }

    static func puce(titre: CGFloat?, prix: CGFloat?, marge: CGFloat, plafond: CGFloat) -> Puce {
        guard let titre, titre.isFinite, titre >= 0 else { return Puce(largeur: plafond, avecPrix: false) }
        let lisible = prix.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let avecPrix = lisible.map { $0 + 2 * marge <= plafond } ?? false
        let contenu = max(titre, avecPrix ? (lisible ?? 0) : 0)
        return Puce(largeur: min(contenu + 2 * marge, plafond), avecPrix: avecPrix)
    }

    /// La page du bac à montrer, ramenée dans les bornes (une carte posée peut vider la dernière page).
    static func pageBornee(_ page: Int, nombre: Int) -> Int { min(max(page, 0), max(nombre - 1, 0)) }

    // MARK: Le bandeau

    struct Phrase: Equatable {
        let texte: String
        /// Un refus ou une écriture ratée (dit autrement qu'une consigne).
        let refus: Bool
    }

    /// Ce que dit le bandeau : l'écriture ratée, puis le refus du dernier geste, puis la relecture d'un fichier changé ailleurs,
    /// puis la consigne de ce qu'on peut faire. Le refus est la phrase du MODÈLE (`EditionMur.Refus.phrase`).
    /// Pendant un glisser (A2b), le verdict du geste en cours passe devant tout, sauf une écriture ratée.
    /// Les consignes sont à 22 pt sur une ligne (rien sous 22 sur le mur) : elles restent COURTES.
    static func phrase(erreur: String?, glisser: Phrase? = nil, refus: String?, relecture: String?, choisie: WidgetRef?,
                       enMain: Bool, titre: (WidgetRef) -> String = { TitresWidgets.titre($0) }) -> Phrase {
        if let erreur { return Phrase(texte: erreur, refus: true) }
        if let glisser { return glisser }
        if let refus { return Phrase(texte: refus, refus: true) }
        if let relecture { return Phrase(texte: relecture, refus: false) }
        guard let choisie else { return Phrase(texte: L("Glisse une carte, ou tire son coin orange ; ✕ la range au bac."), refus: false) }
        if enMain {
            return Phrase(texte: L("« \(titre(choisie)) » en main : flèches, + −, puis Entrée."), refus: false)
        }
        return Phrase(texte: L("« \(titre(choisie)) » choisie : glisse-la, ou Entrée pour la prendre."), refus: false)
    }
}

/// Un module de plugin qui sait son prix (A4) : la carte du mur (`ModulePlugin`) et celle de l'aperçu des Réglages
/// (`ModulePluginApercu`) le lisent de la même entrée, le bac ne connaît que ce protocole.
@MainActor protocol PrixDeCarte { var prix: String? { get } }

extension ModulePlugin: PrixDeCarte { var prix: String? { entree.prix } }
extension ModulePluginApercu: PrixDeCarte {}

// MARK: - Revue AVAL #72 : les décisions pures du mode autour des gestes (M6, M7, M12)

/// Le mode « arranger » ouvert SUR LE MUR et oublié (M6) : sans geste depuis `delai`, il se ferme seul, comme « Terminé ». Un mur
/// laissé en mode gèlerait la bascule automatique et cacherait les alertes pour des heures. Pur : l'horloge est une entrée.
enum PlanFermetureArrangement {
    static let delai: TimeInterval = 180

    enum Decision: Equatable {
        case fermer
        /// Réévaluer à cette échéance (un geste a pu arriver entre-temps).
        case attendre(jusqua: Date)
    }

    /// `ouvertA` compte comme un geste (ouvrir le mode en est un) ; `dernierGeste` est le plus récent connu du mur ou de la
    /// session. Un geste daté du futur (horloge reculée) compte pour « à l'instant » : l'attente reste bornée à `delai`.
    static func decider(ouvertA: Date, dernierGeste: Date?, maintenant: Date) -> Decision {
        let reference = max(ouvertA, dernierGeste ?? ouvertA)
        let ecoule = max(0, maintenant.timeIntervalSince(reference))
        return ecoule >= delai ? .fermer : .attendre(jusqua: maintenant.addingTimeInterval(delai - ecoule))
    }
}

/// Le dernier geste fait DANS la session du mur (M6) : une boîte non observée, écrite par `SessionArranger`, lue par le
/// carrousel quand il réévalue la fermeture. Rien ne se redessine quand elle change.
@MainActor
enum ActiviteArrangement {
    private(set) static var derniere: Date?
    static func noter(_ instant: Date = Date()) { derniere = instant }
}

/// Le gel du mur par la fenêtre de Réglages (M7) : posé tant que la fenêtre est au premier plan ET qu'un geste y a été fait il y
/// a moins de `PlanAutoBascule.delaiSansGeste`. Une fenêtre de Réglages laissée au premier plan sur Disposition ne fige plus le
/// mur : passé le silence, la bascule reprend ; le prochain geste dans la fenêtre regèle. Pur : l'horloge est une entrée.
enum PlanGelReglages {
    enum Decision: Equatable {
        /// Gelé ; réévaluer à cette échéance.
        case gele(jusqua: Date)
        case libre
    }

    static func decider(cle: Bool, dernierGeste: Date?, maintenant: Date) -> Decision {
        guard cle, let geste = dernierGeste else { return .libre }
        let ecoule = max(0, maintenant.timeIntervalSince(geste))
        guard ecoule < PlanAutoBascule.delaiSansGeste else { return .libre }
        return .gele(jusqua: maintenant.addingTimeInterval(PlanAutoBascule.delaiSansGeste - ecoule))
    }
}

/// Une demande de page (⌥⌘P, un raccourci « page », une tuile qui mène à une page) pendant le mode « arranger » (M12) : ignorée.
/// Le mode se range sur le Dashboard ; une page qui glisse sous les cartes qu'on range ferait perdre ce qu'on tient.
enum PortePagesDuMur {
    static func servir(arrangement: Bool) -> Bool { !arrangement }

    static func ouvrir(_ page: DashPage, arrangement: Bool, fermer: () -> Void, aller: (DashPage) -> Void) {
        guard servir(arrangement: arrangement) else { return }
        fermer()
        aller(page)
    }
}
