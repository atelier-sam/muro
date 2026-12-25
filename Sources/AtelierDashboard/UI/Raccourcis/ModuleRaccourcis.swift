import SwiftUI
import MonitorEngine

// Le mécanisme des raccourcis (public depuis P0) tel que le mur le connaît (`ModuleUnite`, P1). Jamais une tuile : ce
// sont les boutons de l'en-tête ; ce module ne déclare que leur carte « … », la rangée en entier.

extension SousPageReglages {
    /// Sa page de réglages (P1d : déclarée par l'unité).
    static let raccourcis = SousPageReglages(id: "raccourcis", titre: L("Raccourcis"), resume: L("Les boutons ronds de l'en-tête du mur"),
                                             icone: .raccourcis, uniteId: "raccourcis")
}

struct ModuleRaccourcis: ModuleUnite {
    var kind: WidgetKind { .raccourcis }
    var idUnite: String { "raccourcis" }
    var titre: String { L("Raccourcis") }
    var resume: String? { L("Des boutons en haut du mur, pour ouvrir une page ou une application.") }
    var symbole: String { "square.grid.2x2" }
    var formes: [Forme] { [] }
    var page: PageUnite { .aucune(raison: "une rangée de l'en-tête et la carte « … »") }
    /// La rangée vit dans `ModeleRaccourcis.partage` (le fichier `raccourcis.json`), relue par la boucle du mur.
    @MainActor var etat: EtatUnite { .aucun(raison: "la rangée est le fichier raccourcis.json (ModeleRaccourcis)") }
    /// Les boutons de la rangée, et les applications qu'ils peuvent ouvrir.
    var reglages: ReglagesUnite {
        ReglagesUnite(apporte: L("des boutons dans l'en-tête"),
                      pages: .pages([PageReglagesUnite(page: .raccourcis, rang: 2) { c in
                          AnyView(ReglagesRaccourcisVue(modele: c.sources.raccourcis, applications: c.sources.applications))
                      }]))
    }

    @MainActor func tuile(forme: Forme, contexte c: ContexteWidget) -> AnyView { AnyView(EmptyView()) }

    @MainActor func carte(_ c: ContexteCarte) -> DetailUnite {
        .carte(titre: L("Raccourcis"), defilement: .zonesPropres,
               contenu: AnyView(RaccourcisCarte(p: c.p, raccourcis: c.raccourcis, onPage: c.onPage)))
    }
}
