import Foundation

// Les formes que chaque widget NATIF sait remplir, la préférée d'abord, telles que les unités les DÉCLARENT
// (`ModuleUnite.formes`, P1). Une lecture pure du registre, hors du fil principal : la disposition par défaut
// (`DispositionMur.parDefautDesNatifs`) et les modules natifs (`ModuleNatif`) la lisent toutes deux, elles ne peuvent pas
// diverger.
//
// Ce que `full` (tout le mur) et `tall` demanderaient n'existe pas encore : aucun natif ne les déclare.

enum FormesNatives {
    /// Les natifs que le mur sait poser : les unités qui déclarent au moins une forme, dans l'ordre du registre. Celles
    /// qui n'en déclarent aucune vivent dans l'en-tête ou s'ouvrent par un bouton : jamais une tuile du mur.
    static var kinds: [WidgetKind] { RegistreModules.tous.filter { !$0.formes.isEmpty }.map(\.kind) }

    /// Les formes d'un widget ; aucune pour un widget qu'aucune unité enregistrée ne porte.
    static func formes(_ kind: WidgetKind) -> [Forme] { RegistreModules.module(kind)?.formes ?? [] }

    static var declarations: FormesDeclarees {
        Dictionary(uniqueKeysWithValues: kinds.map { (WidgetRef.natif($0), formes($0)) })
    }
}
