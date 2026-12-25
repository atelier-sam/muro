import SwiftUI
import MonitorEngine

// L'unité horloge (publique, d'office) telle que le mur la connaît (`ModuleUnite`, P1). Elle vit dans l'en-tête.

struct ModuleHorloge: ModuleUnite {
    var kind: WidgetKind { .clock }
    var idUnite: String { "horloge" }
    var titre: String { L("Horloge") }
    var resume: String? { L("L'heure en grand, avec la date.") }
    var symbole: String { "clock" }
    var formes: [Forme] { [] }
    var page: PageUnite { .aucune(raison: "l'heure est dans les en-têtes, jamais un écran à elle") }
    @MainActor var etat: EtatUnite { .aucun(raison: "l'heure et la date sont dans DisplayState.clock / dayLabel") }
    var reglages: ReglagesUnite { ReglagesUnite(apporte: L("un widget"), pages: .aucune(raison: L("l'heure de ce Mac, rien à régler"))) }

    @MainActor func tuile(forme: Forme, contexte c: ContexteWidget) -> AnyView { AnyView(EmptyView()) }

    /// Sans carte : l'horloge n'est jamais une tuile (aucune forme déclarée), aucun chemin n'ouvre sa carte. Décision
    /// écrite, jamais un oubli : avant, un `default` affichait « Détail bientôt disponible. » sur une tuile touchable.
    @MainActor func carte(_ c: ContexteCarte) -> DetailUnite { .aucune }
}
