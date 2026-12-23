import SwiftUI
import MonitorEngine

// L'unité « maison » (publique, facultative) telle que le Dashboard la connaît (`UniteDashboard`, P1d). Ses tuiles et ses
// commandes passent par les plugins (`ModulePlugin`, `MaisonVue`, l'adaptateur Home Assistant) ; elle ne déclare ici que ce
// qu'elle dit aux Réglages, comme toute unité.

struct UniteMaison: UniteDashboard {
    var idUnite: String { "maison" }
    var page: PageUnite { .aucune(raison: "ses tuiles sont celles de ses plugins (ModulePlugin)") }
    @MainActor var etat: EtatUnite { .aucun(raison: "l'état des appareils vit dans ses plugins (EtatMaison)") }
    var reglages: ReglagesUnite {
        ReglagesUnite(apporte: L("une page, des commandes"), pages: .aucune(raison: "ses réglages sont les exemplaires de ses plugins"))
    }
}
