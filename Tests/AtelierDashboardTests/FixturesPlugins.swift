import Foundation
import XCTest
import MonitorEngine
@testable import AtelierDashboard

// Fixtures des tests de plugins : de VRAIS dossiers de plugin dans un répertoire jetable, un VRAI registre des
// approbations, un horloge qu'on avance à la main. Tout est fictif ; rien ne touche les plugins de la personne.

/// Une horloge que le test fait avancer (le modèle lit `horloge()` à chaque décision).
final class HorlogeDeTest: @unchecked Sendable {
    private let verrou = NSLock()
    private var instant: Date
    init(_ depart: Date = Date(timeIntervalSince1970: 1_790_000_000)) { instant = depart }
    var maintenant: Date { verrou.withLock { instant } }
    func avancer(_ secondes: TimeInterval) { verrou.withLock { instant = instant.addingTimeInterval(secondes) } }
    var epoch: Int { Int(maintenant.timeIntervalSince1970) }
}

struct BancPlugins {
    let racine: URL
    var plugins: URL { racine.appendingPathComponent("plugins", isDirectory: true) }
    var registre: URL { racine.appendingPathComponent("plugins-approbations.json") }

    static func creer() throws -> BancPlugins {
        // Le chemin réel (`/private/var/...`) : les empreintes comparent des chemins, pas des liens.
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
        let racine = base.appendingPathComponent("plugins-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: racine.appendingPathComponent("plugins"), withIntermediateDirectories: true)
        return BancPlugins(racine: racine)
    }

    func nettoyer() { try? FileManager.default.removeItem(at: racine) }

    func dossier(_ id: String) -> URL { plugins.appendingPathComponent(id, isDirectory: true) }

    /// Écrit `plugins/<id>/plugin.json` (transport « fichier » vers `{dossier}/etat.json` par défaut).
    @discardableResult
    func installer(_ id: String, nom: String? = nil, composant: String = "stat", formes: [String] = ["small", "medium"],
                   relecture: Int = 60, actions: [[String: Any]] = [],
                   transport: [String: Any]? = nil, version: String = "1.0.0") throws -> URL {
        let d = dossier(id)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let manifeste: [String: Any] = [
            "schema": 1, "id": id, "nom": nom ?? id, "version": version, "composant": composant, "formes": formes,
            "transport": transport ?? ["type": "file", "chemin": "{dossier}/etat.json"],
            "relecture_s": relecture, "actions_autorisees": actions,
        ]
        let url = d.appendingPathComponent("plugin.json")
        try JSONSerialization.data(withJSONObject: manifeste, options: [.sortedKeys]).write(to: url, options: .atomic)
        return url
    }

    /// Réécrit le manifeste avec un champ de plus ou changé (donc une empreinte différente).
    func modifierManifeste(_ id: String, _ changer: (inout [String: Any]) -> Void) throws {
        let url = dossier(id).appendingPathComponent("plugin.json")
        var o = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
        changer(&o)
        try JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]).write(to: url, options: .atomic)
    }

    func ecrireEtat(_ id: String, _ json: String) throws {
        try Data(json.utf8).write(to: dossier(id).appendingPathComponent("etat.json"), options: .atomic)
    }
}

/// Une réponse de plugin valide, datée de `epoch`.
func reponseJSON(epoch: Int, statut: String = "ok", donnees: String = #"{"valeur":"42","libelle":"Commandes"}"#,
                 actions: String = "[]", carte: String? = nil) -> String {
    // Une carte détaillée n'existe qu'en schéma 2 (tâche #82).
    guard let carte else {
        return #"{"schema":1,"generated_at_epoch":\#(epoch),"status":"\#(statut)","donnees":\#(donnees),"actions":\#(actions)}"#
    }
    return #"{"schema":2,"generated_at_epoch":\#(epoch),"status":"\#(statut)","donnees":\#(donnees),"actions":\#(actions),"carte":\#(carte)}"#
}

func reponse(_ json: String, composant: ComposantPlugin = .stat) throws -> ReponsePlugin {
    try ReponsePlugin.depuis(json: Data(json.utf8), composant: composant)
}

/// Un manifeste valide (transport « fichier ») pour les tests purs.
func manifestePlugin(id: String = "sonde", composant: String = "stat", formes: [String] = ["small", "medium"],
                     relecture: Int = 60, actions: [[String: Any]] = [],
                     transport: [String: Any]? = nil) throws -> ManifestePlugin {
    let o: [String: Any] = [
        "schema": 1, "id": id, "nom": "Sonde \(id)", "version": "1.0.0", "composant": composant, "formes": formes,
        "transport": transport ?? ["type": "file", "chemin": "/tmp/etat-\(id).json"],
        "relecture_s": relecture, "actions_autorisees": actions,
    ]
    return try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
}

/// Un modèle avec UN plugin approuvé et lu par un lecteur qui rend `json` (daté d'aujourd'hui pour l'horloge).
@MainActor
struct PluginApprouve {
    let banc: BancPlugins
    let horloge: HorlogeDeTest
    let modele: ModelePlugins
    var entree: EntreePlugin { modele.entrees[0] }

    static func creer(id: String = "sonde", composant: String = "stat", formes: [String] = ["small", "medium"],
                      actions: [[String: Any]] = [], alerteEchec: Bool = false,
                      donnees: String = #"{"valeur":"42","libelle":"Commandes"}"#, reponseActions: String = "[]",
                      statut: String = "ok", carte: String? = nil) async throws -> PluginApprouve {
        let banc = try BancPlugins.creer()
        try banc.installer(id, composant: composant, formes: formes, actions: actions)
        let h = HorlogeDeTest()
        let comp = ComposantPlugin(rawValue: composant) ?? .stat
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              horloge: { h.maintenant },
                              lecteur: { _, _, _, _ in
                                  .success(try! ReponsePlugin.depuis(
                                      json: Data(reponseJSON(epoch: h.epoch, statut: statut,
                                                             donnees: donnees, actions: reponseActions, carte: carte).utf8),
                                      composant: comp))
                              })
        await m.decouvrir()
        guard let vue = m.entrees.first?.empreinte else { throw ErreurDeTest.pasApprouve }
        guard await m.approuver(id, vue: vue, alerteEchec: alerteEchec) else { throw ErreurDeTest.pasApprouve }
        await m.lire([id])
        return PluginApprouve(banc: banc, horloge: h, modele: m)
    }

    func nettoyer() { banc.nettoyer() }
}

enum ErreurDeTest: Error { case pasApprouve }

// MARK: Assertions d'un geste `async`

// Les assertions XCTest prennent une expression SYNCHRONE : `XCTAssertTrue(await m.approuver(…))` ne compile pas.
// Ces deux-là attendent le geste, puis affirment (une erreur levée dans l'expression est un échec, pas un crash).

@MainActor
func XCTAssertTrueAsync(_ expression: @autoclosure () async throws -> Bool, _ message: @autoclosure () -> String = "",
                        file: StaticString = #filePath, line: UInt = #line) async {
    do { let v = try await expression(); XCTAssertTrue(v, message(), file: file, line: line) }
    catch { XCTFail("l'expression a levé \(error)", file: file, line: line) }
}

@MainActor
func XCTAssertFalseAsync(_ expression: @autoclosure () async throws -> Bool, _ message: @autoclosure () -> String = "",
                         file: StaticString = #filePath, line: UInt = #line) async {
    do { let v = try await expression(); XCTAssertFalse(v, message(), file: file, line: line) }
    catch { XCTFail("l'expression a levé \(error)", file: file, line: line) }
}
