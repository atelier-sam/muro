import SwiftUI

// MARK: - Le registre : les widgets que le mur sait poser

/// Un widget natif : celui d'une unité enregistrée (`RegistreModules`, P1). Le dessin vient de `WidgetView` (le cadre,
/// la marge, le geste) et de l'unité (le contenu de chaque forme, `ModuleUnite.tuile`) : les formes héros (`large`) et
/// rail (`medium`) sont celles d'avant R2, la petite forme (`small`) et le bandeau de la musique (`wide`) ont chacune
/// LEUR rendu, jamais une réduction de la grande carte.
struct ModuleNatif: WidgetModule {
    let kind: WidgetKind

    var ref: WidgetRef { .natif(kind) }

    /// Tous les natifs ouvrent leur carte plein écran (l'horloge, la météo et le serveur n'ont pas de
    /// module : l'horloge et la météo vivent dans l'en-tête, le serveur s'ouvre par la pastille CPU/RAM).
    var detail: DetailDecision { .carte(kind) }

    /// Les formes que chaque natif sait dessiner, la préférée d'abord. Ce que `full` (tout le mur) et `tall`
    /// demanderaient n'existe pas encore : aucun natif ne les déclare.
    var formes: [Forme] { FormesNatives.formes(kind) }
    var plafond: Etendue { RegistreModules.module(kind)?.plafond ?? .plafondParDefaut }

    func vue(forme: Forme, contexte c: ContexteWidget) -> AnyView {
        // `.aucune` désarme le toucher ; les natifs n'en déclarent aucun, mais la décision est honorée.
        let ouvre = detail == .aucune ? { (_: SourceCarte) in } : c.onOpen
        return AnyView(WidgetView(kind: kind, p: c.p, d: c.d, ns: c.ns, forme: forme, goal: c.goal,
                                  onControl: c.onControl, onOpen: ouvre))
    }

    /// Le héros, la petite forme et le bandeau REMPLISSENT leur case ; la moyenne garde sa hauteur naturelle
    /// (le rail d'avant R2, que les natifs reproduisent à l'identique). Celle des rendez-vous est de plus BORNÉE par la bande :
    /// sa liste grandit avec les RDV à venir, la case, non (`borneeParLaBande`).
    func hauteur(pour forme: Forme) -> HauteurDeVue {
        // Une carte posée sur DEUX rangées (haute, large, pleine, colonne) remplit ses deux rangées : à sa hauteur naturelle,
        // la haute des RDV ou des Services laissait un grand vide sous elle à côté de la musique pleine hauteur (captures du
        // mur par priorité, 14/12). Son fond descend jusqu'en bas, son contenu profite de la place.
        if forme.cases.1 >= 2 { return .cadre }
        if Self.borneeParLaBande(kind, forme) { return .naturelleBornee }
        // Un rendu dessiné pour la case entière (le bandeau de la musique en 2 × 1) : dans une bande, à sa hauteur naturelle
        // et partagée avec ses voisines, il finissait plus court que la carte d'à côté (mur du 17/12, 25 pt de moins que la
        // caisse sur la même rangée).
        if RegistreModules.module(kind)?.remplitSaCase(forme) == true { return .cadre }
        // La colonne (1 × 2) remplit sa case comme la petite : c'est le même rendu, sur deux rangées.
        return forme.rendHeros || forme == .small || forme == .colonne || forme == .wide ? .cadre : .naturelle
    }

    /// Une seule réponse, lue par la grille (la bande) ET par la carte (`WidgetView` : sa carte bornée) : la liste des
    /// rendez-vous dans la forme moyenne. Les autres tuiles du rail restent à leur hauteur naturelle (le correctif du 28/11 ne vise que celle-ci).
    static func borneeParLaBande(_ kind: WidgetKind, _ forme: Forme) -> Bool {
        RegistreModules.module(kind)?.borneeParLaBande(forme) ?? false
    }

    /// L'unité le dit (`ModuleUnite.extensibleDansLaBande`) ; sans unité, oui.
    func extensible(pour forme: Forme) -> Bool {
        RegistreModules.module(kind)?.extensibleDansLaBande(forme) ?? true
    }
}

/// Isolé sur le fil principal comme `WidgetModule` : un module ne se lit que depuis la vue.
@MainActor
enum RegistreWidgets {
    static let natifs: [any WidgetModule] = FormesNatives.kinds.map { ModuleNatif(kind: $0) }

    /// Les natifs, plus les plugins que le mur peut poser (approuvés, allumés, inchangés : `EntreePlugin.estPosable`).
    /// Un plugin suspendu, coupé ou refusé n'a pas de module : sa place est gardée de côté par le modèle du mur.
    static func modules(plugins: [EntreePlugin], modele: ModelePlugins, maintenant: Date = Date()) -> [any WidgetModule] {
        natifs + plugins.filter(\.estPosable).map { ModulePlugin(entree: $0, modele: modele, maintenant: maintenant) }
    }

    /// Les mêmes pour l'aperçu des Réglages : un plugin y est une carte sans ses données (`ModulePluginApercu`).
    static func apercus(plugins: [EntreePlugin]) -> [any WidgetModule] {
        natifs + plugins.filter(\.estPosable).map { ModulePluginApercu(entree: $0) }
    }

    static func module(_ ref: WidgetRef, parmi modules: [any WidgetModule] = natifs) -> (any WidgetModule)? {
        modules.first { $0.ref == ref }
    }

    static func plafonds(_ modules: [any WidgetModule] = natifs) -> [WidgetRef: Etendue] {
        Dictionary(modules.map { ($0.ref, $0.plafond) }, uniquingKeysWith: { premier, _ in premier })
    }

    /// Ce que la disposition a besoin de savoir des modules : leurs formes déclarées.
    static func declarations(_ modules: [any WidgetModule] = natifs) -> FormesDeclarees {
        Dictionary(modules.map { ($0.ref, $0.formes) }, uniquingKeysWith: { premier, _ in premier })
    }
}
