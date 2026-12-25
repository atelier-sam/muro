import SwiftUI

// MARK: - Le contrat d'un widget pour le mur
//
// Un module dit à la grille COMMENT il se dessine dans chacune des formes qu'il déclare (`formes`, la préférée
// d'abord) ; la PERSONNE le range (`DispositionMur`), seules les alertes le déplacent (`Alertes`). Depuis R2 un
// module n'a plus de « signal » : pas de note d'importance, pas d'état « rien à montrer » qui le ferait
// disparaître. Les natifs et, plus tard, les plugins passent par le même contrat.

/// Ce qui arrive quand la personne touche le widget : une décision EXPLICITE, jamais un oubli.
enum DetailDecision: Equatable, Sendable {
    /// Ouvre la carte plein écran du widget (`DetailOverlay`, ou la page Agents pour sa tuile).
    case carte(WidgetKind)
    /// Le toucher ne fait rien. À justifier là où c'est déclaré.
    case aucune
}

/// Tout ce dont un module a besoin pour se dessiner : la palette, l'état affiché et les gestes.
public struct ContexteWidget {
    public let p: Palette
    public let d: DisplayState
    let ns: Namespace.ID
    public var goal: Double = 2000                 // objectif CA mensuel (jauge Caisse)
    var onControl: (SpotifyAction) -> Void = { _ in }
    /// Ouvre la carte plein cadre du widget, depuis l'endroit touché.
    var onOpen: (SourceCarte) -> Void = { _ in }
    /// La grille qui place le widget : un module qui remplit sa case en lit la taille (`Forme.taille`).
    var grille: GeometrieGrille = .mur
}

/// Comment la vue d'un module occupe sa case.
enum HauteurDeVue: Equatable, Sendable {
    /// Elle remplit EXACTEMENT le cadre de sa case (`Forme.taille`) et se pose à l'origine de la case.
    case cadre
    /// Elle garde sa hauteur NATURELLE, alignée en haut, empilée en bande avec ses voisines (le rail
    /// d'avant la grille, que les natifs reproduisent : `Grille.bandes`).
    case naturelle
    /// Comme `.naturelle` (sa hauteur naturelle quand elle tient), mais JAMAIS plus haute que ce que la bande lui laisse :
    /// elle n'est pas figée à sa hauteur idéale, la bande lui donne ce qui reste sous ses voisines, et c'est la vue qui compte
    /// les lignes qui y tiennent (la tuile des rendez-vous, `RdvTuilePlan`). Une carte à hauteur naturelle, elle, déborde de sa
    /// case dès que son contenu grandit (7 RDV à venir : la tuile sortait de l'écran par le bas).
    case naturelleBornee
}

@MainActor
protocol WidgetModule {
    var ref: WidgetRef { get }

    /// Ce que le toucher ouvre. Obligatoire : un widget neuf ne compile pas sans dire ce qu'il en fait.
    var detail: DetailDecision { get }

    /// Les formes que le widget SAIT remplir, la préférée d'abord. C'est la liste que l'éditeur propose et que la
    /// disposition vérifie : une pose dans une autre forme est corrigée en la première de cette liste.
    var formes: [Forme] { get }

    /// La plus grande place où le widget reste beau (`ModuleUnite.plafond`).
    var plafond: Etendue { get }

    /// Le widget dessiné dans la forme que la disposition lui a donnée.
    func vue(forme: Forme, contexte: ContexteWidget) -> AnyView

    /// Comment la vue occupe la case que la forme lui donne. Par défaut : le rendu héros remplit sa case, le
    /// rendu rail garde sa hauteur naturelle. Un module écrit par forme (`WidgetParFormes`) remplit toujours
    /// sa case.
    func hauteur(pour forme: Forme) -> HauteurDeVue

    /// Dans une bande qui partage sa hauteur libre (P4b, `PileBande`), la tuile peut-elle grandir ? Oui par défaut.
    func extensible(pour forme: Forme) -> Bool
}

extension WidgetModule {
    func hauteur(pour forme: Forme) -> HauteurDeVue { forme.rendHeros ? .cadre : .naturelle }
    func extensible(pour forme: Forme) -> Bool { true }
    var plafond: Etendue { .plafondParDefaut }
}

// MARK: - Un rendu PAR FORME (le mécanisme des widgets neufs : raccourcis, puis plugins)
//
// Les natifs n'ont que deux rendus, hérités du mur d'avant la grille (héros ou rail). Un widget NEUF
// déclare, pour chaque forme qu'il sait remplir, la vue qui la remplit : la liste des formes déclarées
// ET la vue de chacune viennent du même endroit, elles ne peuvent pas diverger. La préférence est l'ordre
// de déclaration. P4 y branche les plugins (leur manifeste dit les formes, l'hôte demande la vue de
// chacune).

/// Les vues d'un widget, une par forme déclarée, dans l'ordre de préférence.
@MainActor
struct RendusParForme {
    typealias Rendu = @MainActor (ContexteWidget) -> AnyView

    private let declarations: [(forme: Forme, rendu: Rendu)]

    /// Une forme déclarée deux fois garde sa première déclaration.
    init(_ declarations: [(Forme, Rendu)]) {
        var vues = Set<Forme>()
        self.declarations = declarations.filter { vues.insert($0.0).inserted }.map { (forme: $0.0, rendu: $0.1) }
    }

    /// Les formes déclarées, la préférée d'abord : c'est la liste que le module donne à la disposition.
    var formes: [Forme] { declarations.map(\.forme) }

    /// La vue de `forme`, ou `nil` si le module ne la déclare pas.
    func vue(_ forme: Forme, _ contexte: ContexteWidget) -> AnyView? {
        declarations.first { $0.forme == forme }?.rendu(contexte)
    }
}

/// Un module dont chaque forme a son rendu. Il remplit toujours sa case (`HauteurDeVue.cadre`).
@MainActor
protocol WidgetParFormes: WidgetModule {
    var rendus: RendusParForme { get }
}

extension WidgetParFormes {
    /// Un module écrit par forme déclare ses formes UNE fois, avec leur vue (`rendus`) : la liste ne peut pas
    /// diverger de ce qu'il sait dessiner.
    var formes: [Forme] { rendus.formes }

    func vue(forme: Forme, contexte: ContexteWidget) -> AnyView {
        // La disposition ne donne que les formes déclarées ; une autre ne s'affiche pas plutôt que de
        // s'afficher faux.
        rendus.vue(forme, contexte) ?? AnyView(EmptyView())
    }

    func hauteur(pour forme: Forme) -> HauteurDeVue { .cadre }
}
