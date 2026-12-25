import SwiftUI

// MARK: - Le contrat d'une unité native : ce qu'elle APPORTE au mur, déclaré par elle (P1)
//
// Décision « unités en modules » du 30/11 (session de reprise du 27/11/2026), phase
// P1 : le cœur ne nomme plus les unités. Avant, une énumération fermée (`WidgetKind`) et une dizaine de `switch`
// exhaustifs (la tuile, la petite forme, la carte plein écran, le titre, le pictogramme, la version, le mur par défaut,
// les alertes) citaient chaque unité, l'atelier compris. Désormais chaque unité déclare ici ce qu'elle apporte, et le
// cœur ne fait qu'itérer le registre (que l'exécutable remplit depuis P2a : `ModulesEnregistres`, `InscriptionsUnites`).
//
// Ce qui ne change PAS (exigence du brief P1) : les clés de `mur.json` (`natif.<kind>`), les poses, l'ordre des pages, les
// captures. Le registre garde l'ordre de l'ancienne énumération : tout ce qui itérait `allCases` itère dans le même ordre.
//
// La règle d'AGENTS.md « un widget neuf sans détail ne compile pas sans décision » tient TOUJOURS, par le compilateur :
// `carte(_:)` est une exigence SANS implémentation par défaut. Une unité qui ne la déclare pas ne se conforme pas au
// protocole, donc ne compile pas ; celle qui n'a pas de carte le DIT (`DetailUnite.aucune`), avec sa raison écrite là.
// (La mutation de P1 le prouve : retirer `carte(_:)` d'un module rend la build rouge.) `tuile(forme:contexte:)` est
// obligatoire pour la même raison : une unité qui déclare des formes doit les dessiner.
//
// Alternatives écartées (stack pre-flight du brief) :
//  - `#if ATELIER` autour des sites du cœur : refusé par la décision du 30/11 (le cœur continuerait de nommer les unités,
//    et rien ne prouverait l'absence de l'atelier dans la build publique) ;
//  - un registre par chaînes (`[String: (Contexte) -> AnyView]`, une table de « kinds » sans types) : un détail oublié
//    serait une clé absente découverte à l'exécution (une carte vide au mur), plus une erreur de compilation.

/// Ce que le toucher d'une unité ouvre en plein écran.
public enum DetailUnite {
    /// Comment la carte occupe la page.
    public enum Defilement: Equatable, Sendable {
        /// Paginée par boutons ‹ › ou à hauteur fixe : JAMAIS de zone défilante. Un conteneur défilant capte la molette
        /// même quand rien ne défile, et sur le mur la molette change de page.
        case paginee
        /// Elle défile « comme un doigt » (clic-glisser) et à la molette (`DragScroll`).
        case defile
        /// La carte pose ELLE-MÊME ses zones défilantes (`DragScroll`, une par colonne ou par liste) : le cœur ne l'enveloppe
        /// pas dans un second défilement. Retour du 19/12 : « là où le scroll ne pose pas problème, on devrait pouvoir
        /// scroller dans les listes » ; une colonne de la carte Priorités défile, ses voisines et son en-tête restent en place.
        case zonesPropres
    }

    /// La carte plein écran : son titre (une question ou un nom), comment elle occupe la page, son contenu.
    case carte(titre: String, defilement: Defilement, contenu: AnyView)
    /// Aucune carte : aucun chemin ne l'ouvre (l'horloge n'est jamais une tuile). La raison est écrite dans le module.
    case aucune
}

/// Des modèles que les captures et les épreuves injectent dans une carte, à la place des instances partagées de l'app.
/// Rangés par TYPE : la carte du serveur demande un `ChargeServeurModel`, celle des sessions un `ProjetsModel`, sans que le
/// cœur nomme l'un ou l'autre (chaque module lit le sien).
/// `package` depuis P2d : la page Agents et ses cartes (module privé des sessions) y lisent leur modèle injecté.
public struct InjectionsCartes: ExpressibleByArrayLiteral {
    private var parType: [ObjectIdentifier: AnyObject] = [:]

    public init(arrayLiteral objets: AnyObject...) {
        for o in objets { parType[ObjectIdentifier(type(of: o))] = o }
    }

    /// Le modèle injecté de ce type, nil = la carte prend l'instance de l'app.
    public func modele<T: AnyObject>(_ type: T.Type) -> T? { parType[ObjectIdentifier(type)] as? T }
}

/// Tout ce dont une carte plein écran a besoin : l'état affiché, les gestes, et ce que le cœur sait du mur.
public struct ContexteCarte {
    public let p: Palette
    public let d: DisplayState
    let ns: Namespace.ID
    public var goal: Double = 2000
    /// Le profil du navigateur où s'ouvrent les liens d'une carte (Réglages › Général).
    public var profilNavigateur: String = ""
    var onControl: (SpotifyAction) -> Void = { _ in }
    public var onClose: () -> Void = {}
    /// Pourquoi les états des services ne sont pas fiables (nil = flux sain).
    var flux: BandeauFlux? = nil
    /// Les raccourcis de la rangée de l'en-tête, en entier.
    var raccourcis: [Raccourci] = []
    /// Un geste de la carte mène à une page ou une autre carte du Dashboard.
    public var onPage: (PageInterne, OrigineCarte) -> Void = { _, _ in }
    public var injections: InjectionsCartes = []
}

/// Une unité native, telle que le mur la connaît. Les données (identité, formes, titre, mur par défaut, alertes) sont
/// pures et lues hors du fil principal (la disposition, les phrases) ; les vues, sur le fil principal.
/// Ce qu'une unité apporte HORS de sa tuile (page du carrousel, état, en-tête, raccourcis) est dans `UniteDashboard`.
/// `package` depuis P2c : une unité à tuile d'un module séparé (la caisse) s'y conforme. Ce que ses exigences nomment est donc
/// `package` au niveau du TYPE (le compilateur l'exige) ; leurs membres restent internes tant qu'aucun module ne les lit.
public protocol ModuleUnite: UniteDashboard {
    /// Le widget de l'unité. Sa clé `natif.<rawValue>` est celle de `mur.json`, inchangée depuis l'énumération fermée.
    var kind: WidgetKind { get }
    /// Son nom dans les Réglages, l'éditeur du mur et les phrases d'alerte.
    var titre: String { get }
    /// Une phrase pour la personne qui choisit quoi mettre sur son mur (bibliothèque). Défaut : nil, on dit alors ce que l'unité
    /// apporte (`ReglagesUnite.apporte`). La phrase vit dans le module : une unité privée ne la pose pas dans le cœur.
    var resume: String? { get }
    /// Son pictogramme SF Symbols.
    var symbole: String { get }
    /// Les formes de tuile qu'elle sait remplir, la préférée d'abord. Vide : jamais une tuile du mur (elle vit dans
    /// l'en-tête, ou s'ouvre par un bouton).
    var formes: [Forme] { get }
    /// La plus grande place où sa tuile reste belle : le mur ne l'agrandit jamais au-delà (`AdaptationMur.remplir`), sauf la
    /// forme que la personne a choisie elle-même. Défaut : 2 × 2.
    var plafond: Etendue { get }
    /// Sa case dans le mur par défaut ; nil = absente de la table (posée hors du mur par la réparation).
    var poseParDefaut: PoseParDefaut? { get }
    /// Sa forme moyenne est-elle BORNÉE par la bande (une liste qui grandit avec les données, pas sa case) ?
    func borneeParLaBande(_ forme: Forme) -> Bool
    /// Sa tuile dans cette forme peut-elle grandir pour absorber la hauteur libre de sa bande (P4b, `Grille.partagerHauteur`) ?
    /// Oui par défaut (une liste, une phrase) ; non pour un rendu prévu sur une ligne (la barre musique compacte).
    func extensibleDansLaBande(_ forme: Forme) -> Bool
    /// Sa tuile dans cette forme REMPLIT-elle sa case, comme le héros ou la petite (`HauteurDeVue.cadre`), au lieu de garder
    /// sa hauteur naturelle dans une bande ? Non par défaut : la moyenne est le rail d'avant R2. Oui pour un rendu dessiné
    /// pour la case entière (le bandeau de la musique en 2 × 1).
    func remplitSaCase(_ forme: Forme) -> Bool
    /// Les alertes qu'elle lève sur l'état affiché, à l'instant `now` (pur).
    func alertes(_ d: DisplayState, now: Date) -> [AlerteMur]
    /// Les causes d'alerte qui sont à elle (P1d), avec leur force : elles prennent leur rang dans `TableAlertes.production`.
    var causesAlerte: [CauseAlerte] { get }

    // MARK: Le mur par priorité (BRIEF du 14/12) : ce que l'unité déclare de sa présence

    /// Sa présence quand la personne ne l'a pas réglée (rangement neuf, migration d'un mur posé à la case). Défaut : toujours.
    var presenceParDefaut: PresenceCarte { get }
    /// Une carte apparue APRÈS le rangement de la personne arrive-t-elle éteinte (`jamais`), pour que son mur ne bouge pas
    /// tout seul ? Défaut : non.
    var attendSurUnMurDejaRange: Bool { get }
    /// Garde-t-elle sa plus grande taille par défaut (la musique : 14/12) ? Défaut : non.
    var verrouParDefaut: Bool { get }
    /// La largeur sous laquelle sa carte ouverte ne tient plus : sur un écran plus étroit, elle se réduit en entier (`contenuPlein`).
    var largeurMinimaleDeCarte: CGFloat { get }
    /// La même sur un écran en hauteur : une carte qui se met debout la baisse jusqu'à la largeur du canevas.
    var largeurMinimaleDeCarteDebout: CGFloat { get }
    /// A-t-elle quelque chose à dire à l'instant (pur) ? Lu pour la présence `siADire`. Défaut : oui.
    func aQuelqueChoseADire(_ d: DisplayState, now: Date) -> Bool
    /// Sa tuile a-t-elle quelque chose à montrer (une donnée, ou un bouton utile comme « Brancher ») ? Une carte sans
    /// contenu (« indisponible », « pas encore lu ») garde la plus petite forme que sa place permet, sur un écran qui n'est
    /// pas la référence. Défaut : oui.
    func aUnContenu(_ d: DisplayState) -> Bool

    /// Le contenu de sa tuile dans `forme` (le cadre, la marge et le geste sont ceux du mur : `WidgetView`).
    @MainActor func tuile(forme: Forme, contexte c: ContexteWidget) -> AnyView
    /// Sa carte plein écran. OBLIGATOIRE, sans implémentation par défaut : voir l'en-tête.
    @MainActor func carte(_ c: ContexteCarte) -> DetailUnite
    /// RETOUR dans sa carte ouverte (défaut : rien dedans).
    @MainActor func retourInterne() -> Bool
}

/// Une case du mur par défaut, et son RANG dans la table : l'ordre des poses est celui que `mur.json` écrit au premier
/// lancement (un tableau), il ne doit pas dépendre de l'ordre du registre.
public struct PoseParDefaut: Equatable, Sendable {
    let rang: Int
    let page: PageMur
    let colonne: Int
    let ligne: Int
    let forme: Forme
    /// Hors du mur (`page: .masque`), l'unité prend quand même une case de la page 1 que la build laisse VIDE (une voisine
    /// absente : le produit public n'a pas la caisse). Réservé à une unité qui a une donnée SANS COMPTE, pour qu'un mur neuf
    /// soit plein et vrai (`DispositionMur.table`, P4b).
    let comble: Bool

    /// `package` : une unité d'un module séparé déclare sa case. Même signature que l'initialiseur membre à membre.
    public init(rang: Int, page: PageMur, colonne: Int, ligne: Int, forme: Forme, comble: Bool = false) {
        self.rang = rang; self.page = page; self.colonne = colonne; self.ligne = ligne; self.forme = forme
        self.comble = comble
    }
}

// `package` : ces défauts servent aussi de témoins à une unité d'un autre module.
public extension ModuleUnite {
    /// RETOUR dans sa carte ouverte : remonte d'un niveau DANS la carte (un panneau, un dossier) plutôt que de la fermer.
    /// Rend vrai si la carte l'a pris. Par défaut : rien dedans, la carte se ferme.
    @MainActor func retourInterne() -> Bool { false }
    var resume: String? { nil }
    var plafond: Etendue { .plafondParDefaut }
    var poseParDefaut: PoseParDefaut? { nil }
    func borneeParLaBande(_ forme: Forme) -> Bool { false }
    func extensibleDansLaBande(_ forme: Forme) -> Bool { true }
    func remplitSaCase(_ forme: Forme) -> Bool { false }
    func alertes(_ d: DisplayState, now: Date) -> [AlerteMur] { [] }
    var causesAlerte: [CauseAlerte] { [] }
    var presenceParDefaut: PresenceCarte { .toujours }
    var attendSurUnMurDejaRange: Bool { false }
    var verrouParDefaut: Bool { false }
    /// Dessinée pour la référence tant que l'unité ne dit pas qu'elle se resserre.
    var largeurMinimaleDeCarte: CGFloat { 960 }
    var largeurMinimaleDeCarteDebout: CGFloat { largeurMinimaleDeCarte }
    func aQuelqueChoseADire(_ d: DisplayState, now: Date) -> Bool { true }
    func aUnContenu(_ d: DisplayState) -> Bool { true }
}

/// Le registre des unités du mur : le cœur ne connaît qu'elle, jamais une unité par son nom.
enum RegistreModules {
    /// Les unités à tuile que le produit lie, dans l'ordre de l'ancienne énumération (`ModulesEnregistres`, exécutable).
    static let tous: [any ModuleUnite] = ProduitDashboard.inscriptions.compactMap(\.module)

    /// L'unité qui dessine `kind`, nil pour un widget que ce Dashboard ne connaît pas.
    static func module(_ kind: WidgetKind) -> (any ModuleUnite)? { tous.first { $0.kind == kind } }

    /// Les widgets connus, dans l'ordre du registre.
    static var kinds: [WidgetKind] { tous.map(\.kind) }
}
