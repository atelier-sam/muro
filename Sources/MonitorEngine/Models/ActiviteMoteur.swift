import Foundation

// L'ACTIVITÉ QUE LE MOTEUR TIENT PENDANT TOUTE SA VIE (enquête du 1/12/2026, `enquete-correle/` de la session).
//
// Le moteur tourne DANS le processus de l'app du mur. Écran éteint (et souvent même allumé, l'app n'ayant pas de fenêtre
// clé), macOS la passait en App Nap : priorité 4 (celle d'une app endormie), minuteries regroupées (cycles étirés de 15 s à
// 45–120 s), sockets en arrière-plan. Mesuré : SYN émis jusqu'à 19 s après l'ouverture de la connexion, requêtes jamais
// parties (`request_start_ms=0`), d'où 20 à 29 sondes URLSession sur 39 KO dans le même cycle pendant que `curl` répondait en
// 0,2 s, et le disjoncteur « CORRELE » qui fige l'état : 14 053 gels dans `engine.log`, 2,5 par heure écran éteint contre
// 0,5 écran allumé. Les sondes par SSH et par socket BSD, elles, restaient bonnes.
//
// Le correctif : une activité `userInitiatedAllowingIdleSystemSleep` (pas d'App Nap, mais le Mac peut encore dormir : la
// boucle se met déjà en pause au sommeil, `SleepObserver`) et `latencyCritical` (minuteries non regroupées : un cycle
// toutes les 15 s, pas toutes les deux minutes). JAMAIS `idleSystemSleepDisabled` : le moteur n'a pas à empêcher le Mac de
// dormir. Critère de l'enquête : si la priorité remonte (≥ 31) mais que les gels écran éteint ne tombent pas sous 0,5 par
// heure sur 24 h, c'est le manque de processeur qui domine, et l'alternative est le moteur dans son propre processus.
enum ActiviteMoteur {
    static let options: ProcessInfo.ActivityOptions = [.userInitiatedAllowingIdleSystemSleep, .latencyCritical]
    static let raison = "Surveillance des services : les sondes doivent partir à l'heure, écran éteint compris"

    /// Le résumé des sondes KO pour la ligne « CORRELE » du journal : sans lui, la ligne disait combien tombaient, jamais
    /// lesquelles ni pourquoi. Au plus `maximum` sondes, par identifiant (stable), avec leur statut brut, puis « +N ».
    static func resumeKO(_ mesures: [(service: ServiceConfig, result: CheckResult)], maximum: Int = 8) -> String {
        let ko = mesures.filter { !$0.result.ok }.sorted { $0.service.id < $1.service.id }
        guard !ko.isEmpty else { return "aucune sonde KO" }
        let tete = ko.prefix(maximum).map { "\($0.service.id) (\($0.result.rawStatus))" }
        let reste = ko.count - tete.count
        return "KO : " + tete.joined(separator: ", ") + (reste > 0 ? " +\(reste)" : "")
    }
}
