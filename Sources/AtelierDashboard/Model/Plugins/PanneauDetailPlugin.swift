import CoreGraphics
import Foundation
import MonitorEngine

// MARK: - Le PANNEAU DE DÉTAIL d'une place ou d'une ligne de carte de plugin (17/12) : la logique PURE, testée sans SwiftUI
//
// 17/12, sur la carte de Tâches lourdes : « J'aurais bien aimé avoir une action quand je clique sur l'une des tâches
// pour voir les détails, puis un petit overlay, quelque chose de sympa. » Le plugin écrit `details` (1 à 6 paires libellé /
// valeur) sur une place ou une ligne ; l'hôte rend l'élément touchable et ouvre un PETIT panneau ancré à lui (jamais une
// carte plein cadre : `Presentation` sert les cartes, pas un détail d'élément).
//
// Ce fichier tient trois choses, la vue (`PanneauDetailPluginVue`) ne fait que les dessiner :
//  - QUI est ouvert : `ElementTouche`, le chemin d'identité de l'élément (colonne, pièce, élément), lu par `IdentiteCarte`
//    (la `cle` du plugin d'abord). Le panneau suit l'élément par ce chemin, jamais par sa position : une place qui glisse
//    garde son panneau, une place qui part le ferme ;
//  - QUOI il montre : `ContenuPanneau`, RÉSOLU à chaque réponse dans la carte du moment (`resoudre`). Les valeurs qui
//    changent (une durée qui avance) suivent ; un élément disparu, ou qui n'a plus de détail, ne se résout plus ;
//  - OÙ il se pose : `poser`, sous l'élément et aligné sur son bord gauche, retourné au-dessus ou vers la gauche quand il
//    sortirait de la zone de la carte (qui est dans le canevas 960 × 540), jamais posé hors d'elle.
//
// La machine (`EtatPanneauDetail`) décide des gestes : un seul panneau à la fois ; ouvert, TOUT geste de la personne le
// ferme d'abord (toucher ailleurs ou sur lui, Échap, ⌘←, bouton « précédent ») et ce geste ne va pas plus loin : un retour
// remonte d'UN niveau, comme `Presentation.retour` dans une carte. Ainsi la carte n'est jamais photographiée pour sa
// fermeture (`MorphInstantane`) avec un panneau ouvert : un geste qui fermerait la carte ferme d'abord le panneau.

/// Le chemin d'identité d'un élément touchable : la colonne, la pièce, l'élément, chacun sous son identité d'`IdentiteCarte`.
struct ElementTouche: Hashable, Sendable {
    /// L'identité de la colonne (`IdentiteCarte.colonnes`, « t:Mac#0 »).
    let colonne: String
    /// L'identité de la pièce dans sa colonne (`IdentiteCarte.pieces` sur les types des pièces, « t:places#0 »).
    let piece: String
    /// L'identité de la place ou de la ligne (`IdentiteCarte.places` / `lignes` : « c:job-4182-… » quand le plugin a écrit
    /// une clé).
    let element: String
}

/// Ce que le panneau montre : le titre de l'élément, son état (mot et symbole, comme la case), puis les paires, puis les
/// BLOCS de ce que la carte cache (17/12 : les lignes d'une file après « + N autres », les pièces qui ne tiennent pas, le
/// texte entier d'une phrase coupée).
struct ContenuPanneau: Equatable, Sendable {
    let titre: String
    /// Le mot de l'état (« prise », « à surveiller », « rang 2 ») ; `nil` : rien à dire.
    let mot: String?
    /// Le symbole qui accompagne le mot (jamais une couleur seule).
    let symbole: String?
    /// Un état qui demande un geste (à surveiller, en panne) : dit en terracotta.
    let chaud: Bool
    let details: [DetailCarte]
    var blocs: [BlocPanneau] = []
}

/// Un bloc de ce que la carte cache, dans le panneau.
enum BlocPanneau: Equatable, Sendable {
    /// Un texte entier (une phrase coupée ou cachée), sur plusieurs lignes.
    case texte(String)
    /// Le nom d'une pièce cachée (« file de la voie longue »).
    case intertitre(String)
    /// Une ligne de file ou une place cachée : son rang, son titre, sa précision, sa durée.
    case ligne(rang: Int?, titre: String, precision: String?, duree: String?)
    /// Ce que le plugin n'écrit pas (« + 12 autres, que le plugin ne détaille pas »).
    case reste(String)

    /// Son identité dans le panneau (`IdentiteCarte.identifier`) : son genre et son texte.
    var nom: String {
        switch self {
        case .texte(let t): "texte:" + t
        case .intertitre(let t): "intertitre:" + t
        case .ligne(_, let titre, _, _): "ligne:" + titre
        case .reste: "reste"
        }
    }
}

/// Ce qu'un chemin d'élément désigne au-delà d'une place ou d'une ligne (17/12) : des éléments que l'HÔTE rend touchables
/// (leur identité commence par « + », que `IdentiteCarte` n'emploie jamais : aucune collision avec une clé du plugin).
enum ElementSynthetique {
    /// La colonne du pied (les barres).
    static let pied = "+pied"
    /// Le pied entier, quand il est réduit à droite de la phrase.
    static let piedEntier = ElementTouche(colonne: pied, piece: "+tout", element: "+tout")
    /// La pièce de la ligne des pièces cachées d'une colonne.
    static let cachees = "+cachees"
    /// « + N autres » d'une liste qui montre `visibles` lignes.
    static func autres(visibles: Int) -> String { "+autres:\(visibles)" }
    /// Le cadre d'un élément ouvert. « + N autres » porte le nombre de lignes visibles, qui change quand une place se libère :
    /// la liste ouverte suit alors la même ligne de la même pièce, au lieu de disparaître sous la souris.
    static func cadre<Cadre>(de e: ElementTouche, dans cadres: [ElementTouche: Cadre]) -> Cadre? {
        if let c = cadres[e] { return c }
        guard e.element.hasPrefix("+autres:") else { return nil }
        return cadres.first { $0.key.colonne == e.colonne && $0.key.piece == e.piece && $0.key.element.hasPrefix("+autres:") }?.value
    }
    /// La phrase d'une colonne, coupée.
    static let phrase = "+phrase"
    /// La barre `i` d'une pièce `barres`.
    static func barre(_ i: Int) -> String { "+barre:\(i)" }
    /// Les pièces cachées d'une colonne, par leur rang dans la carte.
    static func pieces(_ rangs: [Int]) -> String { rangs.map(String.init).joined(separator: ",") }

    static func entier(apres prefixe: String, dans s: String) -> Int? {
        s.hasPrefix(prefixe) ? Int(s.dropFirst(prefixe.count)) : nil
    }
}

/// Où le panneau se pose, dans le repère de la carte.
struct PosePanneau: Equatable {
    let cadre: CGRect
    /// Le point du panneau d'où il grandit (le plus proche de l'élément) : l'échelle part de lui, pas du centre.
    let ancre: CGPoint
    /// Posé au-dessus de l'élément (il ne tenait pas dessous).
    let dessus: Bool
}

/// Ce qui arrive de la personne pendant qu'un panneau est ouvert.
enum GestePanneau: Equatable {
    /// Un clic (ou un toucher) n'importe où : sur le panneau, sur l'élément, ailleurs.
    case clic
    /// Échap.
    case echap
    /// Un RETOUR (⌘←, bouton latéral « précédent » de la souris).
    case retour
    /// Un défilement (glissé à deux doigts, molette) : il peut devenir un retour qui fermera la carte.
    case defilement
}

/// La machine du panneau : qui est ouvert, et ce que chaque geste ou chaque réponse en fait.
struct EtatPanneauDetail: Equatable {
    private(set) var ouvert: ElementTouche?
    /// Le panneau ouvert l'a été par le SURVOL de la souris (une barre, 17/12) : il suit la souris d'une barre à l'autre et
    /// se ferme quand elle sort. Ouvert au toucher, le survol ne le prend jamais.
    private(set) var parSurvol = false

    init(ouvert: ElementTouche? = nil) { self.ouvert = ouvert }

    /// Le toucher d'un élément touchable, panneau FERMÉ : il s'ouvre sur lui. (Panneau ouvert, le toucher n'arrive jamais
    /// jusqu'ici : il est d'abord un `geste(.clic)`, qui ferme ; toucher le même élément ferme donc, et toucher un autre
    /// élément ferme seulement : un geste, un niveau.)
    mutating func toucher(_ e: ElementTouche) {
        ouvert = ouvert == nil ? e : nil
        parSurvol = false
    }

    /// La souris s'est posée sur un élément qui se survole (une barre) : le panneau s'ouvre sur lui, ou GLISSE vers lui s'il
    /// était déjà ouvert par le survol d'une voisine (jamais fermé entre les deux : pas de clignotement). Un panneau ouvert au
    /// toucher reste où il est. Rend `true` quand le panneau a changé.
    @discardableResult
    mutating func survoler(_ e: ElementTouche) -> Bool {
        guard ouvert == nil || parSurvol, ouvert != e else { return false }
        ouvert = e
        parSurvol = true
        return true
    }

    /// La souris a quitté l'élément (et ne s'est pas posée sur une voisine à temps) : le panneau qu'ELLE avait ouvert sur lui
    /// se ferme. Un panneau ouvert au toucher, ou déjà passé à une voisine, reste.
    @discardableResult
    mutating func quitterSurvol(_ e: ElementTouche) -> Bool {
        guard parSurvol, ouvert == e else { return false }
        ouvert = nil
        parSurvol = false
        return true
    }

    /// Un geste de la personne. Rend `true` quand il est CONSOMMÉ par le panneau (il ne va pas plus loin : ni la carte ne se
    /// ferme, ni le clic n'atteint ce qu'il visait). Panneau fermé : rien n'est consommé, le geste suit son chemin habituel.
    /// Le défilement ferme sans être consommé : la page ou la carte en font ce qu'elles en font d'habitude.
    mutating func geste(_ g: GestePanneau) -> Bool {
        guard ouvert != nil else { return false }
        ouvert = nil
        parSurvol = false
        return g != .defilement
    }

    /// Une réponse neuve (ou la même, relue) : le panneau suit SON élément ; un élément disparu, ou qui n'a plus de détail,
    /// le ferme pour de bon (s'il revenait à la réponse suivante, le panneau ne se rouvrirait pas tout seul). `carte` nil :
    /// la réponse ne montre plus de carte (périmée, plugin retiré) : fermé.
    mutating func suivre(_ carte: CartePlugin?) {
        guard let e = ouvert else { return }
        if carte.flatMap({ PanneauDetailPlugin.resoudre(e, dans: $0) }) == nil { ouvert = nil; parSurvol = false }
    }
}

enum PanneauDetailPlugin {

    // MARK: Mesures (pt au canevas)

    /// 400 : une valeur de 31 caractères tient sur une ligne (« en tête (attente trop longue) », la plus longue de Tâches
    /// lourdes) ; un panneau bas couvre moins de la carte.
    static let largeur: CGFloat = 400
    static let marge: CGFloat = 16
    static let hauteurEntete: CGFloat = 24
    /// Le filet sous l'en-tête et ses écarts.
    static let hauteurFilet: CGFloat = 17
    static let hauteurLigne: CGFloat = 20
    static let ecartLignes: CGFloat = 6
    static let largeurLibelle: CGFloat = 118
    static let ecartColonnes: CGFloat = 12
    /// Entre l'élément et le panneau.
    static let ecartAncre: CGFloat = 8
    static let rayon: CGFloat = 16
    /// Largeur moyenne d'un caractère d'une valeur (Inter 15 pt, estimation pessimiste) : une valeur plus longue que sa
    /// colonne passe sur deux lignes, jamais plus.
    static let largeurCaractere: CGFloat = 7.6

    static var largeurValeur: CGFloat { largeur - 2 * marge - largeurLibelle - ecartColonnes }

    /// Une valeur occupe une ligne, ou deux si elle ne tient pas sur une (estimation pessimiste, comme les phrases).
    static func lignes(_ valeur: String) -> Int {
        CGFloat(valeur.unicodeScalars.count) * largeurCaractere <= largeurValeur ? 1 : 2
    }

    /// La hauteur du panneau pour ces paires (en-tête, filet, une ou deux lignes par paire).
    static func hauteur(_ details: [DetailCarte]) -> CGFloat {
        hauteur(ContenuPanneau(titre: "", mot: nil, symbole: nil, chaud: false, details: details))
    }

    /// La hauteur ENTIÈRE du contenu (paires puis blocs), avant le plafond `hauteurMax`.
    static func hauteur(_ c: ContenuPanneau) -> CGFloat {
        2 * marge + hauteurEntete + hauteurFilet + hauteurCorps(c)
    }

    /// Ce que le panneau occupe à l'écran : sa hauteur entière, plafonnée à `hauteurMax` (au-delà, son corps défile).
    static func hauteurAffichee(_ c: ContenuPanneau) -> CGFloat { min(hauteur(c), hauteurMax) }

    /// Le panneau ne couvre jamais plus que ça de la carte (416 pt de zone) : une file de quarante lignes cachées défile
    /// DANS le panneau (le seul défilement de la carte, voulu : 17/12, « C'est quoi, les 2 éléments qui ne tiennent
    /// pas ici ? »).
    static let hauteurMax: CGFloat = 320
    static let hauteurIntertitre: CGFloat = 24
    static let hauteurLigneBloc: CGFloat = 24
    static let hauteurLigneTexte: CGFloat = 20

    static func hauteurCorps(_ c: ContenuPanneau) -> CGFloat {
        let paires = c.details.map { CGFloat(lignes($0.valeur)) * hauteurLigne }
        let blocs = c.blocs.map(hauteurBloc)
        let toutes = paires + blocs
        return toutes.reduce(0, +) + CGFloat(max(0, toutes.count - 1)) * ecartLignes
    }

    static func hauteurBloc(_ b: BlocPanneau) -> CGFloat {
        switch b {
        case .texte(let t): CGFloat(lignesTexte(t)) * hauteurLigneTexte
        case .intertitre: hauteurIntertitre
        case .ligne, .reste: hauteurLigneBloc
        }
    }

    /// Les lignes d'un texte entier dans la largeur du panneau (estimation pessimiste, comme les phrases de la carte).
    static func lignesTexte(_ t: String) -> Int {
        let dispo = largeur - 2 * marge
        let besoin = CGFloat(t.unicodeScalars.count) * PlanCarteDetailPlugin.largeurCaractere
        return besoin <= dispo ? 1 : Int((besoin / (dispo * 0.9)).rounded(.up))
    }

    // MARK: L'identité

    /// Le chemin d'une place ou d'une ligne, construit depuis la CARTE (jamais depuis le plan : une pièce que le plan cache ne
    /// change pas l'identité des suivantes).
    static func chemins(_ carte: CartePlugin) -> [ElementTouche: ContenuPanneau] {
        var tout: [ElementTouche: ContenuPanneau] = [:]
        for colonne in IdentiteCarte.colonnes(carte.colonnes) {
            let pieces = IdentiteCarte.pieces(colonne.element.pieces.map(\.type))
            for piece in pieces {
                for (element, contenu) in elements(colonne.element.pieces[piece.rang]) {
                    tout[ElementTouche(colonne: colonne.id, piece: piece.id, element: element)] = contenu
                }
            }
        }
        return tout
    }

    /// Le contenu d'un élément dans la carte du moment ; `nil` quand il n'y est plus, ou n'a plus de détail (ou plus rien à
    /// montrer : une file revenue à toutes ses lignes visibles, une barre sans détail).
    static func resoudre(_ e: ElementTouche, dans carte: CartePlugin) -> ContenuPanneau? {
        if e == ElementSynthetique.piedEntier { return contenuPied(carte.pied) }
        if e.colonne == ElementSynthetique.pied { return contenuBarre(e, pied: carte.pied) }
        guard let colonne = IdentiteCarte.colonnes(carte.colonnes).first(where: { $0.id == e.colonne }) else { return nil }
        if e.piece == ElementSynthetique.cachees {
            let rangs = e.element.split(separator: ",").compactMap { Int($0) }
            return contenuCachees(rangs.compactMap { colonne.element.pieces[safe: $0] })
        }
        guard let piece = IdentiteCarte.pieces(colonne.element.pieces.map(\.type)).first(where: { $0.id == e.piece })
        else { return nil }
        let p = colonne.element.pieces[piece.rang]
        if let visibles = ElementSynthetique.entier(apres: "+autres:", dans: e.element) {
            return contenuAutres(p, visibles: visibles)
        }
        if e.element == ElementSynthetique.phrase {
            guard case .phrase(let ph) = p else { return nil }
            return contenuPhrase(ph, colonne: colonne.element.titre)
        }
        return elements(p).first { $0.0 == e.element }?.1
    }

    // MARK: Ce que la carte cache (17/12)

    /// « + N autres » d'une liste qui montre `visibles` lignes : les lignes suivantes (avec leur rang), puis ce que le
    /// plugin n'écrit pas. Rien de caché : `nil` (le panneau se ferme).
    static func contenuAutres(_ p: PieceCarte, visibles: Int) -> ContenuPanneau? {
        guard case .liste(let titre, let lignes, let autres, _) = p else { return nil }
        let cachees = Array(lignes.dropFirst(visibles))
        guard !cachees.isEmpty || autres > 0 else { return nil }
        return ContenuPanneau(titre: titre ?? L("La suite de la liste"), mot: L("\(cachees.count + autres) de plus"), symbole: "list.bullet",
                              chaud: false, details: [], blocs: blocs(lignes: cachees, autres: autres))
    }

    /// Les pièces qu'une colonne ne peut pas montrer, chacune sous son nom.
    static func contenuCachees(_ pieces: [PieceCarte]) -> ContenuPanneau? {
        guard !pieces.isEmpty else { return nil }
        var b: [BlocPanneau] = []
        for p in pieces {
            switch p {
            case .places(_, let places):
                b.append(.intertitre(PlanCarteDetailPlugin.nomPiece(p)))
                b += places.map { pl in
                    .ligne(rang: nil, titre: pl.titre ?? PlanCarteDetailPlugin.motPlace(pl.etat),
                           precision: pl.precision ?? PlanCarteDetailPlugin.motPlace(pl.etat), duree: pl.duree)
                }
            case .liste(_, let lignes, let autres, let pied):
                b.append(.intertitre(PlanCarteDetailPlugin.nomPiece(p)))
                b += blocs(lignes: lignes, autres: autres)
                if let pied { b.append(.reste(pied)) }
            case .phrase(let ph):
                b.append(.texte(PlanCarteDetailPlugin.phraseComplete(ph)))
            case .barres, .chiffres:
                continue
            }
        }
        guard !b.isEmpty else { return nil }
        return ContenuPanneau(titre: L("Ce qui ne tient pas ici"), mot: pieces.count > 1 ? L("\(pieces.count) éléments") : nil,
                              symbole: pieces.count > 1 ? "square.stack" : nil, chaud: false, details: [], blocs: b)
    }

    /// Une phrase de colonne coupée : son texte entier.
    static func contenuPhrase(_ ph: PhraseCarte, colonne: String) -> ContenuPanneau {
        let (mot, symbole): (String?, String?) = switch ph.statut {
        case .warn?: (L("à surveiller"), "exclamationmark.triangle.fill")
        case .fail?: (L("en panne"), "exclamationmark.octagon.fill")
        case .unknown?: (L("je ne sais pas"), "questionmark")
        case .ok?, nil: (nil, nil)
        }
        return ContenuPanneau(titre: colonne, mot: mot, symbole: symbole, chaud: ph.statut == .warn || ph.statut == .fail,
                              details: [], blocs: [.texte(PlanCarteDetailPlugin.phraseComplete(ph))])
    }

    /// Tout le pied : ses chiffres, puis chaque rangée de barres sous sa légende, la plus récente d'abord.
    static func contenuPied(_ pied: [PieceCarte]) -> ContenuPanneau? {
        var details: [DetailCarte] = []
        var b: [BlocPanneau] = []
        for piece in pied {
            switch piece {
            case .chiffres(let c): details += c.map { DetailCarte(libelle: $0.libelle, valeur: $0.valeur) }
            case .barres(let valeurs, let libelles, _, let legende, let d):
                b.append(.intertitre(legende ?? L("Mesures")))
                b += valeurs.indices.reversed().map { i in
                    // La première paire redit le libellé (« jour : mardi 22/12 ») ; la suivante est la mesure.
                    let paire = d[safe: i]?.dropFirst().first
                    return .ligne(rang: nil, titre: d[safe: i]?.first?.valeur ?? libelles?[safe: i] ?? L("barre \(i + 1)"),
                                  precision: valeurs[i] == nil ? L("non mesuré") : paire?.libelle,
                                  duree: valeurs[i].flatMap { v in paire?.valeur ?? v.formatted(.number.precision(.fractionLength(0...1))) })
                }
            case .phrase(let ph): b.append(.texte(PlanCarteDetailPlugin.phraseComplete(ph)))
            case .places, .liste: continue
            }
        }
        guard !details.isEmpty || !b.isEmpty else { return nil }
        return ContenuPanneau(titre: L("Statistiques"), mot: nil, symbole: nil, chaud: false, details: details, blocs: b)
    }

    /// Une barre du pied (`ElementSynthetique.barre`) : son libellé, « non mesuré » si elle l'est, ses paires. Sans détail :
    /// `nil` (elle ne se survole ni ne se touche).
    static func contenuBarre(_ e: ElementTouche, pied: [PieceCarte]) -> ContenuPanneau? {
        guard let piece = IdentiteCarte.pieces(pied.map(\.type)).first(where: { $0.id == e.piece }),
              case .barres(let valeurs, let libelles, _, _, let details) = pied[piece.rang],
              let i = ElementSynthetique.entier(apres: "+barre:", dans: e.element),
              let d = details[safe: i], !d.isEmpty else { return nil }
        let nonMesure = valeurs[safe: i].map { $0 == nil } ?? false
        return ContenuPanneau(titre: libelles?[safe: i] ?? L("barre \(i + 1)"), mot: nonMesure ? L("non mesuré") : nil,
                              symbole: nonMesure ? "circle.dashed" : nil, chaud: false, details: d)
    }

    private static func blocs(lignes: [LigneCarte], autres: Int) -> [BlocPanneau] {
        lignes.map { .ligne(rang: $0.rang, titre: $0.titre, precision: $0.precision, duree: $0.duree) }
            + (autres > 0 ? [.reste(autres > 1 ? L("+ \(autres) autres, que le plugin ne détaille pas") : L("+ 1 autre, que le plugin ne détaille pas"))] : [])
    }

    /// Les éléments TOUCHABLES d'une pièce (ceux qui portent un détail), sous leur identité.
    private static func elements(_ piece: PieceCarte) -> [(String, ContenuPanneau)] {
        switch piece {
        case .places(_, let places):
            return IdentiteCarte.places(places).compactMap { i in contenu(place: i.element).map { (i.id, $0) } }
        case .liste(_, let lignes, _, _):
            return IdentiteCarte.lignes(lignes).compactMap { i in contenu(ligne: i.element).map { (i.id, $0) } }
        case .phrase, .barres, .chiffres:
            return []
        }
    }

    static func contenu(place: PlaceCarte) -> ContenuPanneau? {
        guard !place.details.isEmpty else { return nil }
        let e = place.etat
        return ContenuPanneau(titre: place.titre ?? PlanCarteDetailPlugin.motPlace(e), mot: PlanCarteDetailPlugin.motPlace(e),
                              symbole: symbole(e), chaud: e == .surveiller || e == .panne, details: place.details)
    }

    static func contenu(ligne: LigneCarte) -> ContenuPanneau? {
        guard !ligne.details.isEmpty else { return nil }
        // Une ligne n'a pas d'état dans le contrat : son statut quand elle en porte un, sinon son rang.
        let (mot, symbole): (String?, String?) = switch ligne.statut {
        case .warn?: (L("à surveiller"), "exclamationmark.triangle.fill")
        case .fail?: (L("en panne"), "exclamationmark.octagon.fill")
        case .unknown?: (L("je ne sais pas"), "questionmark")
        case .ok?: ("ok", "checkmark.circle.fill")
        case nil: (ligne.rang.map { L("rang \($0)") },ligne.rang == nil ? nil : "number")
        }
        return ContenuPanneau(titre: ligne.titre, mot: mot, symbole: symbole,
                              chaud: ligne.statut == .warn || ligne.statut == .fail, details: ligne.details)
    }

    /// Le symbole de l'état d'une place, dans le panneau : chaque état a le sien (le mot ne s'y lit jamais seul).
    static func symbole(_ e: EtatPlaceCarte) -> String {
        switch e {
        case .libre: "circle.dashed"
        case .prise: "circle.fill"
        case .surveiller: "exclamationmark.triangle.fill"
        case .panne: "exclamationmark.octagon.fill"
        case .suspendue: "pause.fill"
        case .inconnue: "questionmark"
        }
    }

    // MARK: La pose

    /// Sous l'élément, aligné sur son bord gauche ; au-dessus s'il sortirait par le bas ; aligné sur son bord droit s'il
    /// sortirait par la droite ; puis ramené dans `limite` quoi qu'il arrive (un élément plus large que la zone, une zone plus
    /// basse que le panneau). `ancre` : le point du panneau le plus proche du centre de l'élément, d'où il grandit.
    static func poser(element: CGRect, taille: CGSize, dans limite: CGRect) -> PosePanneau {
        var x = element.minX
        var y = element.maxY + ecartAncre
        var dessus = false
        if y + taille.height > limite.maxY, element.minY - ecartAncre - taille.height >= limite.minY {
            y = element.minY - ecartAncre - taille.height
            dessus = true
        }
        if x + taille.width > limite.maxX { x = element.maxX - taille.width }
        x = min(max(x, limite.minX), max(limite.minX, limite.maxX - taille.width))
        y = min(max(y, limite.minY), max(limite.minY, limite.maxY - taille.height))
        let cadre = CGRect(x: x, y: y, width: taille.width, height: taille.height)
        let ancre = CGPoint(x: min(max(element.midX, cadre.minX), cadre.maxX), y: dessus ? cadre.maxY : cadre.minY)
        return PosePanneau(cadre: cadre, ancre: ancre, dessus: dessus)
    }
}
