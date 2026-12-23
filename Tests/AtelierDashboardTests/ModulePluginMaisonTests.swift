import AppKit
import SwiftUI
import XCTest
import MonitorEngine
@testable import AtelierDashboard

// PREUVE : `ModulePlugin` choisit `MaisonVue` quand la réponse FRAÎCHE d'un plugin décrit des commandes riches, et la carte de
// V1 (`CartePluginVue`) dans tous les autres cas. Jusqu'ici le choix n'était vu que par les captures (qui construisent
// `MaisonVue` directement) : rien ne prouvait que le module, sur une vraie réponse passée par le modèle, la discrimine.
//
// Le chemin est le VRAI : un manifeste de schéma 2 écrit sur disque, découvert, approuvé, lu par le modèle (le lecteur est un
// faux qui rend un JSON, parsé par le VRAI `ReponsePlugin.depuis(json:manifeste:)`, donc les commandes riches sont confrontées
// aux commandes du manifeste), puis `ModulePlugin.rendus` rend la vue d'une forme que SwiftUI évalue pour de bon.
//
// Valeurs FICTIVES ; aucun réseau, aucun trousseau.

private final class Prise: @unchecked Sendable { var vue: AnyView? }

/// Évalue le rendu d'un module DANS une vraie hiérarchie SwiftUI (le contexte demande un `Namespace.ID`, qui n'existe que dans
/// un `body`), et garde la vue produite.
private struct Extracteur: View {
    @Namespace private var ns
    let module: ModulePlugin
    let forme: Forme
    let prise: Prise
    var body: some View {
        let contexte = ContexteWidget(p: .day, d: .mock, ns: ns)
        prise.vue = module.rendus.vue(forme, contexte)
        return Color.clear
    }
}

@MainActor
final class ModulePluginMaisonTests: XCTestCase {

    private var banc: BancPlugins!

    override func setUpWithError() throws { banc = try BancPlugins.creer() }
    override func tearDown() { banc?.nettoyer() }

    private let commandes: [[String: Any]] = [
        ["id": "basculer", "libelle": "Basculer", "methode": "POST", "url": "http://127.0.0.1:8123/api/x"],
        ["id": "regler", "libelle": "Luminosité", "methode": "POST", "url": "http://127.0.0.1:8123/api/x",
         "corps": ["v": "{valeur.v}"], "parametres": ["v": ["type": "entier", "min": 0, "max": 100, "pas": 1]]],
    ]

    private nonisolated static func riches(epoch: Int, avecCommandes: Bool) -> String {
        let lampe = #"{"composant":"variateur","id":"salon","libelle":"Salon","piece":"Séjour","variantes":["remplissage"],"#
            + #""etat":{"allume":true,"niveau":63,"rgb":[255,180,80]},"basculer":"basculer","regler":"regler"}"#
        return #"{"schema":2,"generated_at_epoch":\#(epoch),"status":"ok","donnees":{"valeur":"1","libelle":"Maison"},"#
            + #""actions":[],"commandes_riches":[\#(avecCommandes ? lampe : "")]}"#
    }

    /// Un modèle avec UN plugin de schéma 2 approuvé et lu ; `age` = âge de la réponse au moment du rendu.
    private func modele(json: @escaping @Sendable (Int) -> String, age: TimeInterval = 0) async throws -> (ModelePlugins, HorlogeDeTest) {
        try banc.installer("maison", composant: "stat", formes: ["medium", "small"], relecture: 30)
        try banc.modifierManifeste("maison") { $0["schema"] = 2; $0["commandes"] = commandes }
        let h = HorlogeDeTest()
        let epoch = h.epoch - Int(age)
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path, horloge: { h.maintenant },
                              lecteur: { decouvert, _, _, _ in
                                  .success(try! ReponsePlugin.depuis(json: Data(json(epoch).utf8), manifeste: decouvert.manifeste!))
                              })
        await m.decouvrir()
        let vue = try XCTUnwrap(m.entrees.first?.empreinte)
        let approuve = await m.approuver("maison", vue: vue, alerteEchec: false)
        XCTAssertTrue(approuve)
        await m.lire(["maison"])
        return (m, h)
    }

    /// Le NOM du type de la vue que le module rend pour `forme` (celui que SwiftUI évalue), ou `nil` si rien n'a été rendu.
    private func vueRendue(_ module: ModulePlugin, forme: Forme = .medium) -> String? {
        let prise = Prise()
        let hote = NSHostingView(rootView: Extracteur(module: module, forme: forme, prise: prise))
        hote.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        let fenetre = NSWindow(contentRect: hote.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        fenetre.contentView = hote
        hote.layoutSubtreeIfNeeded()
        guard let vue = prise.vue else { return nil }
        // Le contenu d'un `AnyView` : `storage.view` (le type concret que SwiftUI évalue).
        let contenu = Mirror(reflecting: vue).descendant("storage", "view")
        return contenu.map { String(describing: type(of: $0)) }
    }

    func testUneReponseAvecCommandesRichesEstLaPageMaison() async throws {
        let (m, h) = try await modele(json: { Self.riches(epoch: $0, avecCommandes: true) })
        let entree = try XCTUnwrap(m.entrees.first)
        let reponseLue = try XCTUnwrap(entree.lecture.reponse)
        XCTAssertEqual(reponseLue.commandesRiches.count, 1, "la lampe a survécu à la confrontation avec les commandes du manifeste")
        let module = ModulePlugin(entree: entree, modele: m, maintenant: h.maintenant)
        for forme in module.rendus.formes {
            XCTAssertEqual(vueRendue(module, forme: forme), "MaisonVue", "forme \(forme)")
        }
        XCTAssertFalse(module.rendus.formes.isEmpty)
    }

    func testUneReponseSansCommandeRicheResteLaCarteDeV1() async throws {
        let (m, h) = try await modele(json: { Self.riches(epoch: $0, avecCommandes: false) })
        let entree = try XCTUnwrap(m.entrees.first)
        let module = ModulePlugin(entree: entree, modele: m, maintenant: h.maintenant)
        XCTAssertEqual(vueRendue(module), "CartePluginVue", "sans objet riche, la carte de V1")
    }

    func testUneReponsePerimeeNeFaitPasLaPageMaison() async throws {
        // Une réponse vieille d'une heure n'est plus FRAÎCHE : la carte dit son âge au lieu de montrer des lampes dont l'état
        // est peut-être faux (une lampe affichée allumée alors qu'elle est éteinte depuis longtemps).
        let (m, h) = try await modele(json: { Self.riches(epoch: $0, avecCommandes: true) }, age: 3600)
        let entree = try XCTUnwrap(m.entrees.first)
        let module = ModulePlugin(entree: entree, modele: m, maintenant: h.maintenant)
        XCTAssertEqual(vueRendue(module), "CartePluginVue", "périmée : jamais la page vivante")
    }

    func testUneReponseDeSchemaUnIgnoreSesObjetsRiches() async throws {
        // Un plugin qui déclare 1 et écrit quand même `commandes_riches` : le champ est ignoré, comme tout champ inconnu.
        let (m, h) = try await modele(json: { Self.riches(epoch: $0, avecCommandes: true).replacingOccurrences(of: #""schema":2"#, with: #""schema":1"#) })
        let entree = try XCTUnwrap(m.entrees.first)
        let module = ModulePlugin(entree: entree, modele: m, maintenant: h.maintenant)
        XCTAssertEqual(vueRendue(module), "CartePluginVue")
    }
}
