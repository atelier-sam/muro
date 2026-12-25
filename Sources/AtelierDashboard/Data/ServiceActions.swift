import Foundation
import MonitorEngine

// Actions sur un service depuis la card détail. HTTP pour « tester ». Les gestes sur le CONTENEUR (logs, restart) sont
// ceux du module qui sait où vivent les conteneurs (`ActionsConteneur`, P2f : SSH sur le serveur avec les accès
// du gestionnaire de secrets via le module du moteur privé) ; sans module, la carte ne les montre pas. Le restart est une action infra → la
// confirmation est gérée côté UI avant l'appel.
enum ServiceActions {

    /// Les gestes sur le conteneur d'un service, nil si aucun module ne les fournit.
    static var conteneur: (any ActionsConteneur)? { RegistreMoteur.produit.actionsConteneur }

    /// Redémarre le conteneur (`docker restart`). true si succès.
    static func restart(container: String) async -> Bool {
        await conteneur?.redemarrerDepuisLeMur(conteneur: container) ?? false
    }

    /// Derniers logs d'un conteneur (`docker logs --tail N`).
    static func logs(container: String, lines: Int = 40) async -> String? {
        await conteneur?.derniersJournaux(conteneur: container, lignes: lines)
    }

    /// Test HTTP rapide d'une URL → code de réponse lisible.
    static func test(url: String) async -> String {
        guard let u = URL(string: url) else { return L("URL invalide") }
        var r = URLRequest(url: u); r.timeoutInterval = 8
        guard let (_, resp) = try? await URLSession.shared.data(for: r) else { return L("injoignable") }
        return "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1)"
    }
}
