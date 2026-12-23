import XCTest
import MonitorEngine
@testable import AtelierDashboard

// V2 §2.4d côté app : le modèle des plugins relu comme SOURCE DE MUSIQUE. Un exemplaire n'est une source que s'il est
// approuvé, allumé, réglé, et que son manifeste approuvé REMPLIT `musique.source@1` ; la réponse périmée ne dit plus ce
// qui joue ; un geste part par le chemin d'un bouton de carte (filtre refait au toucher), et seulement s'il est déclaré.
//
// ⚠ AUCUN socket : la lecture et l'envoi sont des faux. Plugin, réponses et adresses FICTIFS ; rien ne vise Spotify.

/// Ce que le faux envoi a vu.
private final class EnvoisNotes: @unchecked Sendable {
    private let verrou = NSLock()
    private var _requetes: [String] = []
    var requetes: [String] { verrou.withLock { _requetes } }
    func envoyer(_ r: RequeteCommande) async -> Result<Void, EchecCommande> {
        verrou.withLock { _requetes.append(r.description) }
        return .success(())
    }
}

private func commande(_ id: String) -> [String: Any] {
    ["id": id, "libelle": id, "methode": "POST", "url": "http://127.0.0.1:8123/radio/\(id)"]
}

private func reponseMusique(epoch: Int, lecture: String = #"{"titre":"Nocturne","artiste":"Quatuor","album":"Nuits","en_lecture":true,"position_s":74.5,"duree_s":312,"pochette":"https://images.exemple.fr/nuits.jpg"}"#) -> String {
    #"{"schema":2,"generated_at_epoch":\#(epoch),"status":"ok","donnees":{"valeur":"1"},"actions":[],"musique":{"lecture":\#(lecture)}}"#
}

@MainActor
final class SourcePluginModeleTests: XCTestCase {
    private var banc: BancPlugins!
    private var horloge: HorlogeDeTest!
    private var envois: EnvoisNotes!

    override func setUpWithError() throws {
        banc = try BancPlugins.creer()
        horloge = HorlogeDeTest()
        envois = EnvoisNotes()
    }

    override func tearDown() { banc.nettoyer() }

    private func modele() async -> ModelePlugins {
        let h = horloge!
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              horloge: { h.maintenant },
                              jetons: JetonsPlugin(racine: "fr.exemple.dashboard.test.source-\(UUID().uuidString)."),
                              lecteur: { _, _, _, _ in .success(try! reponse(reponseMusique(epoch: h.epoch))) })
        let e = envois!
        m.executeurCommande = { r in await e.envoyer(r) }
        await m.decouvrir()
        return m
    }

    /// La radio fictive : deux gestes déclarés sur quatre, et le point `musique.source@1` rempli (ou non).
    private func installerRadio(remplit: Bool = true) throws {
        try banc.installerAvecCommandes("radio", commandes: [commande("pause"), commande("suivant"), commande("volume")])
        if remplit { try banc.modifierManifeste("radio") { $0["points"] = ["remplit": ["musique.source@1"]] } }
    }

    private func approuverEtLire(_ m: ModelePlugins) async throws {
        let vue = try XCTUnwrap(m.entrees.first?.empreinte)
        let ok = await m.approuver("radio", vue: vue, alerteEchec: false)
        XCTAssertTrue(ok)
        await m.lire(["radio"])
    }

    func testUnPluginNonApprouveNEstPasUneSourceEtNeRecoitRien() async throws {
        try installerRadio()
        let m = await modele()
        XCTAssertTrue(m.sourcesMusique.isEmpty)
        let s = m.sourceMusique("radio#principal")
        let lecture = await s.lecture()
        XCTAssertNil(lecture)
        let sante = await s.sante()
        XCTAssertEqual(sante, .indisponible(.pluginAbsent))
        let parti = await s.commander(.pause)
        XCTAssertFalse(parti)
        XCTAssertTrue(envois.requetes.isEmpty)
    }

    func testApprouveEtLuIlDitCeQuiJoueEtSeulsSesGestesDeclaresPartent() async throws {
        try installerRadio()
        let m = await modele()
        try await approuverEtLire(m)
        XCTAssertEqual(m.sourcesMusique.map(\.id), ["radio#principal"], "témoin positif : la source est proposée")
        let s = m.sourceMusique("radio#principal")
        horloge.avancer(10)
        let lue = await s.lecture()
        let l = try XCTUnwrap(lue)
        XCTAssertEqual(l.titre, "Nocturne")
        XCTAssertEqual(l.positionSecondes, 84.5, "la position avance sur l'horloge du modèle")
        XCTAssertNil(l.urlPochette, "un site que l'exemplaire n'a pas le droit de joindre : pas d'image")
        let gestes = await s.gestes()
        XCTAssertEqual(gestes, [.pause, .suivant])
        let nom = await s.nom()
        XCTAssertEqual(nom, m.entree("radio#principal")?.nomComplet)
        let pause = await s.commander(.pause)
        XCTAssertTrue(pause)
        let precedent = await s.commander(.precedent)
        XCTAssertFalse(precedent, "non déclaré : rien ne part")
        XCTAssertEqual(envois.requetes.count, 1)
        XCTAssertTrue(envois.requetes.first?.contains("/radio/pause") == true, envois.requetes.first ?? "")
    }

    func testUneReponsePerimeeNeDitPlusCeQuiJoue() async throws {
        try installerRadio()
        let m = await modele()
        try await approuverEtLire(m)
        let s = m.sourceMusique("radio#principal")
        horloge.avancer(24 * 3600)
        let lecture = await s.lecture()
        XCTAssertNil(lecture, "jamais un morceau d'hier affiché comme en cours")
        let sante = await s.sante()
        XCTAssertEqual(sante, .indisponible(.delai))
    }

    func testSansLePointRempliCeNEstPasUneSource() async throws {
        try installerRadio(remplit: false)
        let m = await modele()
        try await approuverEtLire(m)
        XCTAssertTrue(m.sourcesMusique.isEmpty)
        let sante = await m.sourceMusique("radio#principal").sante()
        XCTAssertEqual(sante, .indisponible(.pluginAbsent))
    }

    func testUnManifesteModifieDepuisLApprobationNEstPlusUneSource() async throws {
        try installerRadio()
        let m = await modele()
        try await approuverEtLire(m)
        try banc.modifierManifeste("radio") { $0["nom"] = "Radio changée" }
        await m.decouvrir()
        XCTAssertTrue(m.sourcesMusique.isEmpty)
        let s = m.sourceMusique("radio#principal")
        let sante = await s.sante()
        XCTAssertEqual(sante, .indisponible(.pluginAbsent))
        let parti = await s.commander(.pause)
        XCTAssertFalse(parti)
        XCTAssertTrue(envois.requetes.isEmpty)
    }
}
