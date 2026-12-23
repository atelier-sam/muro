import XCTest
import MonitorEngine
@testable import AtelierDashboard

// V2 §2.4e côté app : un plugin qui LIT `musique.source@1` reçoit ce que joue le mur et il est relu quand le morceau
// change (ou passe de lecture à pause), jamais à chaque relevé ; un plugin qui ne la lit pas ne la voit jamais et n'est
// pas relu pour elle ; un plugin qui la COMMANDE a des boutons de geste, qui partent par la garde des boutons du mur.
//
// ⚠ AUCUN socket : lectures et gestes sont des faux. Plugins, morceaux et réponses FICTIFS ; rien ne vise Spotify.

/// Ce que les fausses lectures ont reçu, plugin par plugin.
private final class LecturesNotees: @unchecked Sendable {
    struct Vue { let plugin: String; let avecContexte: Bool; let musique: LectureTransmise? }
    private let verrou = NSLock()
    private var _vues: [Vue] = []
    func noter(_ plugin: String, avecContexte: Bool, musique: LectureTransmise?) {
        verrou.withLock { _vues.append(Vue(plugin: plugin, avecContexte: avecContexte, musique: musique)) }
    }
    func de(_ plugin: String) -> [Vue] { verrou.withLock { _vues.filter { $0.plugin == plugin } } }
}

private func reponseCarte(epoch: Int, actions: String = "[]") -> String {
    #"{"schema":2,"generated_at_epoch":\#(epoch),"status":"ok","donnees":{"valeur":"1"},"actions":\#(actions)}"#
}

private func morceau(_ titre: String = "Nocturne", enLecture: Bool = true, position: Double = 74.5) -> LectureTransmise {
    LectureTransmise(titre: titre, artiste: "Quatuor", album: "Nuits", enLecture: enLecture, positionSecondes: position,
                     dureeSecondes: 312, releveeA: Date(timeIntervalSince1970: 1_790_000_000))
}

@MainActor
final class MusiqueLueParPluginsTests: XCTestCase {
    private var banc: BancPlugins!
    private var horloge: HorlogeDeTest!
    private var notees: LecturesNotees!
    /// Les actions que la fausse lecture rend, par plugin.
    private var actions: [String: String] = [:]

    override func setUpWithError() throws {
        banc = try BancPlugins.creer()
        horloge = HorlogeDeTest()
        notees = LecturesNotees()
    }

    override func tearDown() { banc.nettoyer() }

    /// Un plugin de schéma 2 dont le manifeste déclare ces points ou aucun. Le contrat : `lit` demande un transport exec ou
    /// wasm (la musique passe sur l'entrée), et `commande` ne va pas sans `lit`. La fausse lecture ne lance rien.
    /// L'exécutable doit exister : son empreinte fait partie de ce qu'on approuve (il ne sert jamais, ne fait que sortir).
    private func installer(_ id: String, points: [String: Any]?) throws {
        try banc.installerAvecCommandes(id, commandes: [])
        if let points {
            let script = banc.dossier(id).appendingPathComponent("lire.sh")
            try Data("#!/bin/sh\nexit 1\n".utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            try banc.modifierManifeste(id) {
                $0["points"] = points
                $0["transport"] = ["type": "exec", "argv": ["{dossier}/lire.sh"]]
            }
        }
    }

    private static let lit: [String: Any] = ["lit": ["musique.source@1"]]
    private static let litEtCommande: [String: Any] = ["lit": ["musique.source@1"], "commande": ["musique.source@1"]]

    private func modele() async -> ModelePlugins {
        let h = horloge!, n = notees!, a = actions
        let m = ModelePlugins(
            dossier: banc.plugins, registre: banc.registre, home: banc.racine.path, horloge: { h.maintenant },
            jetons: JetonsPlugin(racine: "fr.exemple.dashboard.test.musique-lue-\(UUID().uuidString)."),
            lecteur: { p, _, _, _ in
                n.noter(p.id, avecContexte: false, musique: nil)
                return .success(try! reponse(reponseCarte(epoch: h.epoch, actions: a[p.id] ?? "[]")))
            },
            lecteurContexte: { p, _, _, _, contexte in
                n.noter(p.id, avecContexte: true, musique: contexte.musique)
                return .success(try! reponse(reponseCarte(epoch: h.epoch, actions: a[p.id] ?? "[]")))
            })
        m.delaiRelectureMusique = .milliseconds(30)
        await m.decouvrir()
        return m
    }

    private func approuver(_ m: ModelePlugins, _ ids: [String]) async throws {
        for id in ids {
            let e = m.entrees.first { $0.decouvert.id == id }
            let vue = try XCTUnwrap(e?.empreinte, "\(id) : \(String(describing: e?.decouvert.lecture))")
            let ok = await m.approuver(id, vue: vue, alerteEchec: false)
            XCTAssertTrue(ok, id)
        }
        await m.lire(ids)
        // `approuver` lance aussi sa propre lecture sans l'attendre : on la laisse finir, tout se compte à partir de là.
        try? await Task.sleep(for: .milliseconds(150))
    }

    /// Attend (au plus 2 s) que `plugin` ait été lu `n` fois, puis laisse passer 150 ms : une lecture DE PLUS rougirait.
    private func attendreLectures(_ plugin: String, _ n: Int, ligne: UInt = #line) async {
        for _ in 0..<200 where notees.de(plugin).count < n { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(notees.de(plugin).count, n, "lectures de \(plugin)", line: ligne)
    }

    // MARK: - Ce que reçoit un plugin

    func testLaMusiqueNePartQueVersLePluginQuiLaLitEtIlEstReluAuChangementDeMorceauSeulement() async throws {
        try installer("paroles", points: Self.lit)
        try installer("meteo", points: nil)
        let m = await modele()
        try await approuver(m, ["paroles", "meteo"])
        XCTAssertEqual(m.lecteursMusique, ["paroles#principal"])
        let base = notees.de("paroles").count, baseMeteo = notees.de("meteo").count
        XCTAssertTrue(notees.de("paroles").allSatisfy { $0.avecContexte && $0.musique == nil },
                      "un lecteur passe TOUJOURS par le contexte, la musique à null tant que rien n'est posé")

        m.poserMusique(morceau(), identite: "a")
        await attendreLectures("paroles", base + 1)
        XCTAssertEqual(notees.de("paroles").last?.musique?.titre, "Nocturne")

        // Le même morceau qui avance : la position est retenue pour la prochaine lecture, personne n'est relu.
        m.poserMusique(morceau(position: 80), identite: "a")
        await attendreLectures("paroles", base + 1)
        XCTAssertEqual(m.lectureMusique?.positionSecondes, 80)

        // La pause relit ; une rafale de morceaux fait UNE relecture, du dernier.
        m.poserMusique(morceau(enLecture: false), identite: "a")
        await attendreLectures("paroles", base + 2)
        XCTAssertEqual(notees.de("paroles").last?.musique?.enLecture, false)
        m.poserMusique(morceau("B"), identite: "b")
        m.poserMusique(morceau("C"), identite: "c")
        m.poserMusique(morceau("D"), identite: "d")
        await attendreLectures("paroles", base + 3)
        XCTAssertEqual(notees.de("paroles").last?.musique?.titre, "D")

        // Plus rien ne joue : relu une fois, avec la musique à null ; le silence qui dure ne relit plus.
        m.poserMusique(nil, identite: nil)
        await attendreLectures("paroles", base + 4)
        let derniere = try XCTUnwrap(notees.de("paroles").last)
        XCTAssertTrue(derniere.avecContexte && derniere.musique == nil)
        m.poserMusique(nil, identite: nil)
        await attendreLectures("paroles", base + 4)

        XCTAssertEqual(notees.de("meteo").count, baseMeteo, "un plugin qui ne lit pas la musique n'est jamais relu pour elle")
        await m.lire(["meteo"])
        XCTAssertTrue(notees.de("meteo").allSatisfy { !$0.avecContexte && $0.musique == nil },
                      "et il ne la reçoit jamais, même quand quelque chose joue")
    }

    func testUneRelectureEnAttenteSAnnuleAvecLesAutres() async throws {
        try installer("paroles", points: Self.lit)
        let m = await modele()
        try await approuver(m, ["paroles"])
        let base = notees.de("paroles").count
        m.poserMusique(morceau(), identite: "a")
        m.annulerRelecturesDifferees()
        await attendreLectures("paroles", base)
    }

    func testUnLecteurNonApprouveNEstPasRelu() async throws {
        try installer("paroles", points: Self.lit)
        let m = await modele()
        XCTAssertTrue(m.lecteursMusique.isEmpty)
        m.poserMusique(morceau(), identite: "a")
        await attendreLectures("paroles", 0)
    }

    // MARK: - Le geste d'une carte qui commande la musique

    func testLeGesteDUneCarteDitPourquoiIlNEstPasParti() async throws {
        let m = await modele()
        let injoignable = await m.lancerGesteMusique(.pause)
        XCTAssertEqual(injoignable, "La musique du mur n'est pas joignable d'ici : rien n'est parti.")
        var recus: [CommandeMusique] = []
        m.commanderMusique = { g in recus.append(g); return false }
        let refuse = await m.lancerGesteMusique(.precedent)
        XCTAssertEqual(refuse, "« Précédent » : la source de musique choisie ne prend pas ce geste.")
        m.commanderMusique = { g in recus.append(g); return true }
        let parti = await m.lancerGesteMusique(.suivant)
        XCTAssertNil(parti)
        XCTAssertEqual(recus, [.precedent, .suivant])
    }

    func testToucherLeBoutonDUnPluginQuiCommandeLaMusiqueEnvoieLeGeste() async throws {
        actions = ["telecommande": #"[{"type":"musique","geste":"suivant"}]"#]
        try installer("telecommande", points: Self.litEtCommande)
        let m = await modele()
        try await approuver(m, ["telecommande"])
        var recus: [CommandeMusique] = []
        m.commanderMusique = { g in recus.append(g); return true }
        let entree = try XCTUnwrap(m.entrees.first)
        let bouton = try XCTUnwrap(entree.actionsAccordees(maintenant: horloge.maintenant).first)
        XCTAssertEqual(bouton.libelle, "Suivant", "le bouton est nommé par l'app")
        let module = ModulePlugin(entree: entree, modele: m, maintenant: horloge.maintenant)
        var dit: [String] = []
        await module.ouvrirAction(bouton) { dit.append($0) }
        XCTAssertEqual(recus, [.suivant])
        XCTAssertTrue(dit.isEmpty, "un geste parti ne dit rien : \(dit)")

        m.commanderMusique = { _ in false }
        await module.ouvrirAction(bouton) { dit.append($0) }
        XCTAssertEqual(dit, ["« Suivant » : la source de musique choisie ne prend pas ce geste."])
    }

    func testUnPluginQuiLitSeulementNAPasDeBoutonDeGeste() async throws {
        actions = ["paroles": #"[{"type":"musique","geste":"suivant"}]"#]
        try installer("paroles", points: Self.lit)
        let m = await modele()
        try await approuver(m, ["paroles"])
        var recus: [CommandeMusique] = []
        m.commanderMusique = { g in recus.append(g); return true }
        let entree = try XCTUnwrap(m.entrees.first)
        XCTAssertTrue(entree.actionsAccordees(maintenant: horloge.maintenant).isEmpty, "lire ne suffit pas pour commander")
        // Même touché de force (une vue qui se tromperait), le filtre refait au toucher refuse.
        let module = ModulePlugin(entree: entree, modele: m, maintenant: horloge.maintenant)
        var dit: [String] = []
        await module.ouvrirAction(ActionPluginAffichee(id: 0, libelle: "Suivant", demandee: .musique(geste: .suivant))) {
            dit.append($0)
        }
        XCTAssertTrue(recus.isEmpty, "rien n'est parti")
        XCTAssertEqual(dit.count, 1, "le refus est dit : \(dit)")
    }
}
