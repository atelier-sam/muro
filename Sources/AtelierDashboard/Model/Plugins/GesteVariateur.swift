// GesteVariateur.swift
//
// Le GESTE d'un variateur (lampe) ou d'un volet, en logique PURE : aucun SwiftUI, aucune horloge, aucun minuteur. La vue
// transmet ce que fait la personne (doigt posé, déplacé, levé, molette, flèche, Échap) avec l'instant `t` (secondes
// d'une horloge monotone) ; la logique répond ce qu'il faut ENVOYER, et l'état à dessiner (`niveau`, `phase`).
//
// Pourquoi pure : un geste mal compris sur un mur tactile se paie en lampes qui clignotent (PLAN §1.7). Les seuils, la
// valeur, l'annulation et « une requête par geste » se prouvent ici par des tests sur des suites d'événements, sans
// fenêtre ni attente réelle.
//
// Les règles (PLAN §1.7, « Gestes ») :
//  - TOUCHER COURT (relâcher avant 0,35 s, sans bouger de plus de `toleranceToucher`) = BASCULER ;
//  - APPUI LONG (0,35 s sans bouger) = MODE RÉGLAGE (la tuile se soulève) ; ensuite un glissé VERTICAL de toute la
//    hauteur de la tuile = 100 %. Le glissé est RELATIF : la valeur au moment de l'appui long est le point de départ,
//    elle ne saute pas sous le doigt ;
//  - le doigt qui bouge avant 0,35 s n'est ni un toucher ni un réglage (c'est un défilement, un glissé de page) : le
//    geste est abandonné, rien ne part ;
//  - ENVOI AU RELÂCHER seulement, UNE requête par geste, et seulement si la valeur a changé ;
//  - MOLETTE et FLÈCHES : ±5 % (au moins un pas du paramètre) ; l'envoi part après 400 ms de CALME (la dernière action
//    repousse l'échéance), une seule requête pour toute la rafale ;
//  - ÉCHAP annule le geste en cours : la valeur d'avant revient, rien ne part, même au relâcher qui suit.
//
// Le temps : `echeance` dit quand la vue doit rappeler `battement(t:)` (une seule minuterie, à coup unique, armée à
// cette échéance : jamais une boucle). Les événements du DOIGT portent eux aussi `t` : un événement qui arrive APRÈS
// l'échéance de l'appui long est traité comme si le battement l'avait précédé, de sorte que le résultat ne dépend pas
// de l'ordre dans lequel la minuterie et le doigt se sont fait servir. Une molette qui reprend après la fin d'un
// calme que personne n'a constaté rejoint la rafale (une seule requête, la dernière valeur) : rien ne se perd.

import Foundation

struct GesteVariateur: Equatable, Sendable {

    // MARK: Seuils

    /// L'appui long qui entre en mode réglage (secondes).
    static let dureeAppuiLong: Double = 0.35
    /// Le calme qui précède l'envoi d'une molette ou d'une flèche (secondes).
    static let calmeClavier: Double = 0.4
    /// Ce que le doigt peut dériver (points) pendant l'appui sans que le toucher cesse d'en être un.
    static let toleranceToucher: Double = 10
    /// Un cran de molette ou de flèche, en pour cent (au moins un pas du paramètre).
    static let pasClavier = 5
    /// Défilement cumulé (points de `scrollingDeltaY`) qui vaut un cran : un clic de molette en fait ≈ 8, un glissé de
    /// pavé tactile en cumule autant en quelques événements.
    static let seuilMolette: Double = 8

    // MARK: Entrées et sorties

    enum Phase: Equatable, Sendable {
        /// Rien en cours.
        case repos
        /// Doigt posé, l'appui long n'est pas encore atteint.
        case appui
        /// Mode réglage : la tuile est soulevée, le glissé règle la valeur.
        case reglage
        /// Une molette ou une flèche a changé la valeur ; l'envoi attend 400 ms de calme.
        case clavier
        /// Geste fini ou abandonné (Échap, doigt qui défile) : plus rien ne part jusqu'au relâcher.
        case termine
    }

    /// Ce que l'hôte doit faire.
    enum Sortie: Equatable, Sendable {
        case rien
        /// Toucher court : envoyer la commande `basculer`.
        case basculer
        /// Envoyer la commande `regler` avec ce niveau (l'hôte le borne encore au pas du paramètre).
        case envoyer(Int)
    }

    // MARK: État

    /// La valeur à dessiner, de 0 à 100, sur la grille du pas.
    private(set) var niveau: Int
    private(set) var phase: Phase = .repos
    /// Le pas de la grille (1 pour un variateur ordinaire, 5 pour un volet réglé de 5 en 5).
    let pas: Int
    /// La hauteur de la tuile (points) : la course d'un glissé de 0 à 100 %.
    var hauteur: Double

    /// La valeur d'avant le geste : ce que Échap rend.
    private var niveauInitial: Int
    private var debutAppui: Double = 0
    private var yAppui: Double = 0
    private var derniereY: Double = 0
    private var yAncre: Double = 0
    private var niveauAncre: Int = 0
    private var derniereAction: Double = 0
    private var resteMolette: Double = 0

    init(niveau: Int, hauteur: Double, pas: Int = 1) {
        let p = Swift.max(1, Swift.min(pas, 100))
        self.pas = p
        self.hauteur = hauteur
        // Le niveau d'ARRIVÉE est celui du plugin, tel quel (63 reste 63) : seules les valeurs que le geste produit
        // se posent sur la grille du pas.
        let n = Self.borne(niveau)
        self.niveau = n
        self.niveauInitial = n
    }

    /// Quand la vue doit rappeler `battement(t:)` : l'appui long, ou la fin du calme de la molette. `nil` = rien à attendre.
    var echeance: Double? {
        switch phase {
        case .appui: debutAppui + Self.dureeAppuiLong
        case .clavier: derniereAction + Self.calmeClavier
        case .repos, .reglage, .termine: nil
        }
    }

    /// La tuile est soulevée (mode réglage).
    var estEnReglage: Bool { phase == .reglage }

    /// Le niveau confirmé ou rendu par le plugin (ou la valeur d'avant, après un échec) : reprise À L'ARRÊT seulement, un
    /// geste en cours garde sa valeur.
    mutating func poser(niveau n: Int) {
        guard phase == .repos else { return }
        niveau = Self.borne(n)
        niveauInitial = niveau
    }

    // MARK: Le doigt

    /// Le doigt se pose, à la hauteur `y` de la tuile (0 = le haut). Un doigt qui arrive pendant l'attente d'une molette
    /// la CLÔT : sa valeur part (une requête), puis le nouveau geste commence de la valeur qu'elle a posée.
    @discardableResult
    mutating func toucher(t: Double, y: Double) -> Sortie {
        guard phase == .repos || phase == .clavier else { return .rien }
        var sortie = Sortie.rien
        if phase == .clavier {
            if niveau != niveauInitial { sortie = .envoyer(niveau) }
            niveauInitial = niveau
            resteMolette = 0
        }
        phase = .appui
        debutAppui = t
        yAppui = Self.fini(y) ?? 0
        derniereY = yAppui
        return sortie
    }

    /// Le doigt bouge. Hors du mode réglage, un déplacement de plus de `toleranceToucher` abandonne le geste.
    mutating func deplacer(t: Double, y: Double) -> Sortie {
        entrerEnReglageSiAppuiLong(t: t)
        guard let y = Self.fini(y) else { return .rien }
        switch phase {
        case .appui:
            derniereY = y
            if abs(y - yAppui) > Self.toleranceToucher { phase = .termine }
        case .reglage:
            derniereY = y
            guard hauteur > 0, hauteur.isFinite else { return .rien }
            let brut = Double(niveauAncre) + (yAncre - y) / hauteur * 100
            // Une demi-marche autour du départ ne change rien : un doigt qui tremble ne déplace pas 63 sur 65.
            niveau = abs(brut - Double(niveauAncre)) < Double(pas) / 2 ? niveauAncre : Self.sur(grille: pas, brut)
        case .repos, .clavier, .termine:
            break
        }
        return .rien
    }

    /// Le doigt se lève.
    mutating func relacher(t: Double) -> Sortie {
        entrerEnReglageSiAppuiLong(t: t)
        defer { if phase != .clavier { phase = .repos } }
        switch phase {
        case .appui:
            return .basculer
        case .reglage:
            guard niveau != niveauInitial else { return .rien }
            niveauInitial = niveau
            return .envoyer(niveau)
        case .repos, .clavier, .termine:
            return .rien
        }
    }

    // MARK: Molette et flèches

    /// Un cran de flèche : `haut` augmente. Sans effet pendant un doigt posé.
    mutating func fleche(t: Double, haut: Bool) {
        cran(t: t, signe: haut ? 1 : -1)
    }

    /// Un défilement de molette : `delta` positif = vers le haut = augmente. Cumulé jusqu'à `seuilMolette`.
    mutating func molette(t: Double, delta: Double) {
        guard phase == .repos || phase == .clavier, let d = Self.fini(delta), d != 0 else { return }
        // Une molette qui change de sens repart de zéro : le reste de l'autre sens n'est pas un demi-cran.
        if resteMolette != 0, (resteMolette > 0) != (d > 0) { resteMolette = 0 }
        resteMolette += d
        while abs(resteMolette) >= Self.seuilMolette {
            let signe = resteMolette > 0 ? 1 : -1
            resteMolette -= Double(signe) * Self.seuilMolette
            cran(t: t, signe: signe)
        }
    }

    private mutating func cran(t: Double, signe: Int) {
        guard phase == .repos || phase == .clavier else { return }
        let marche = Swift.max(Self.pasClavier, pas)
        // Un cran part du niveau AFFICHÉ (63 → 68 avec un pas de 1) puis se pose sur la grille du pas.
        let cible = Self.sur(grille: pas, Double(niveau + signe * marche))
        // À la butée la valeur ne change pas : `battement` ne renverra rien (niveau égal à la valeur d'avant la rafale).
        if phase == .repos { niveauInitial = niveau }
        niveau = cible
        phase = .clavier
        derniereAction = t
    }

    // MARK: Échap et minuterie

    /// Échap : la valeur d'avant revient, rien ne part (pas plus au relâcher qui suit).
    mutating func echap() {
        switch phase {
        case .appui, .reglage:
            niveau = niveauInitial
            phase = .termine
        case .clavier:
            niveau = niveauInitial
            phase = .repos
            resteMolette = 0
        case .repos, .termine:
            break
        }
    }

    /// La minuterie à coup unique est arrivée à son échéance : l'appui est devenu long, ou le calme de la molette a duré.
    mutating func battement(t: Double) -> Sortie {
        entrerEnReglageSiAppuiLong(t: t)
        guard phase == .clavier, t >= derniereAction + Self.calmeClavier else { return .rien }
        phase = .repos
        resteMolette = 0
        guard niveau != niveauInitial else { return .rien }
        niveauInitial = niveau
        return .envoyer(niveau)
    }

    // MARK: Interne

    private mutating func entrerEnReglageSiAppuiLong(t: Double) {
        guard phase == .appui, t >= debutAppui + Self.dureeAppuiLong else { return }
        phase = .reglage
        yAncre = derniereY
        niveauAncre = niveau
        niveauInitial = niveau
    }

    private static func fini(_ x: Double) -> Double? { x.isFinite ? x : nil }

    private static func borne(_ n: Int) -> Int { Swift.min(Swift.max(n, 0), 100) }

    /// Le niveau le plus proche sur la grille `0, pas, 2·pas…`, borné à 0…100 (la dernière marche entière au plus).
    private static func sur(grille pas: Int, _ v: Double) -> Int {
        guard v.isFinite else { return 0 }
        let derniere = 100 / pas
        let k = Swift.min(Swift.max((v / Double(pas) + 0.5).rounded(.down), 0), Double(derniere))
        return Int(k) * pas
    }
}

// MARK: - Une requête à la fois

/// UNE requête en vol par objet, jamais une file : un réglage qui arrive pendant qu'une requête est en vol REMPLACE
/// l'attente (la dernière valeur gagne), et part quand la requête en vol est finie. Trois gestes rapides = au plus
/// deux requêtes (celle en vol, puis la dernière valeur), jamais trois.
struct EnvoiUnique<Valeur: Equatable & Sendable>: Equatable, Sendable {
    private(set) var enVol: Valeur?
    private(set) var attente: Valeur?

    init() {}

    var estLibre: Bool { enVol == nil }

    /// Une valeur à envoyer : part tout de suite (`partir`) si rien n'est en vol, sinon remplace l'attente.
    mutating func demander(_ v: Valeur) -> Valeur? {
        guard enVol == nil else { attente = v; return nil }
        enVol = v
        return v
    }

    /// La requête en vol est finie (réussie ou non) : rend la valeur en attente, qui part à son tour.
    mutating func terminer() -> Valeur? {
        enVol = nil
        guard let suivante = attente else { return nil }
        attente = nil
        enVol = suivante
        return suivante
    }
}
