import XCTest
import SwiftUI
@testable import MonitorEngine
@testable import AtelierDashboard

// La question de l'hôte telle qu'elle se lit : français et anglais, clair et sombre, sur un mur couché (1280 × 720) et debout
// (480 × 854). Le fond est uni : c'est la feuille qu'on regarde. `testLaFeuilleSOuvre` prouve à part la vraie feuille sur sa fenêtre.
//
//   CONFIRMATION_CAPTURES=1 swift test --filter ConfirmationCapturesTests   → build/snapshots/confirmation
@MainActor
final class ConfirmationCapturesTests: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["CONFIRMATION_CAPTURES"] != nil else { throw XCTSkip("CONFIRMATION_CAPTURES absent") }
        Fonts.register()
    }
    override func tearDown() { Traduction.poser(.francais, table: [:]) }

    private func demande(_ chemin: String, _ corps: String?, bouton: String, nom: String? = nil, entetes: [EnteteApercu] = []) throws -> DemandeConfirmation {
        let a = ApercuCommande(adresse: "http://nas.local:8123" + chemin, corps: corps.map { Data($0.utf8) }, cheminEcrit: true, cibleEcrite: true, entetes: entetes)
        return DemandeConfirmation(id: 1, cible: try XCTUnwrap(CibleSensible.juger(a)),
                                   commande: CommandePlugin(id: "x", libelle: bouton, methode: .post, url: "http://nas.local"), nom: nom, plugin: "Maison")
    }

    private func cas() throws -> [(nom: String, demande: DemandeConfirmation)] {
        let longue = "/api/services/notify/" + String(repeating: "telephone_du_salon_", count: 12) + "fin"
        let corps = #"{"entity_id":["cover.garage_de_la_maison_principale","lock.entree_principale_rue_de_la_republique"],"message":""# + String(repeating: "bonjour ", count: 30) + #""}"#
        return [
            ("serrure", try demande("/api/services/lock/unlock", #"{"entity_id":"lock.entree"}"#, bouton: "Verrouiller", nom: "Entrée")),
            ("volet-case", try demande("/api/services/cover/close_cover", #"{"entity_id":"cover.garage"}"#, bouton: "Fermer", nom: "Garage")),
            ("leurre", try demande("/api/services/script/ouvrir_porte", #"{"entity_id":"cover.store_salon"}"#, bouton: "Baisser le store")),
            ("longue", try demande(longue, corps, bouton: "Prévenir",
                                   entetes: [EnteteApercu(nom: "x-http-method-override", valeur: "DELETE", connu: false), EnteteApercu(nom: "x-suite", valeur: "a {secret.jeton}", connu: false)])),
            ("nom-piege", try demande("/api/services/cover/open_cover", #"{"entity_id":"cover.garage"}"#, bouton: "Lumière", nom: "Salon », soit light.salon (")),
        ]
    }

    func testCaptures() throws {
        let dossier = DossierSnapshots.url("confirmation")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let table = try XCTUnwrap(Traduction.lire(DossierSnapshots.depot.appendingPathComponent("Sources/AtelierDashboard/Resources/en.strings")))
        for langue in Langue.allCases {
            Traduction.poser(langue, table: table)
            for c in try cas() {
                for sombre in [false, true] {
                    for taille in [CGSize(width: 1280, height: 720), CGSize(width: 480, height: 854)] {
                        let feuille = QuestionHoteVue(demande: c.demande, nePlusDemander: c.nom == "volet-case") { _, _ in }
                        let hauteur = NSHostingView(rootView: feuille).fittingSize.height
                        XCTAssertLessThanOrEqual(hauteur, taille.height, "\(c.nom) ne tient pas")
                        try photographier(feuille, taille, sombre: sombre,
                                          vers: dossier.appendingPathComponent("\(c.nom)-\(langue.rawValue)-\(sombre ? "sombre" : "clair")-\(Int(taille.width))x\(Int(taille.height)).png"))
                    }
                }
            }
        }
    }

    private func photographier(_ feuille: some View, _ taille: CGSize, sombre: Bool, vers fichier: URL) throws {
        let p: Palette = sombre ? .night : .day
        let hote = NSHostingView(rootView: ZStack {
            p.bg.overlay(Color.black.opacity(0.25))
            feuille.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .frame(width: taille.width, height: taille.height)
        .jetonsReglages()
        .environment(\.colorScheme, sombre ? .dark : .light))
        hote.frame = NSRect(origin: .zero, size: taille)
        hote.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
        let fenetre = NSWindow(contentRect: hote.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        fenetre.contentView = hote
        hote.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let rep = try XCTUnwrap(hote.bitmapImageRepForCachingDisplay(in: hote.bounds))
        hote.cacheDisplay(in: hote.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: fichier)
    }

    /// La vraie feuille : posée sur la fenêtre quand le modèle demande, retirée quand la personne répond.
    func testLaFeuilleSOuvreEtSeFerme() async throws {
        let banc = try BancPlugins.creer(); defer { banc.nettoyer() }
        try banc.installerV2("maison", reglages: [])
        try banc.modifierManifeste("maison") {
            $0["commandes"] = [["id": "ouvrir", "libelle": "Verrouiller", "methode": "POST", "url": "http://127.0.0.1:9/api/services/lock/unlock", "corps": ["entity_id": "lock.entree"]]]
        }
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path, lecteur: { _, _, _, _ in .failure(.nonLancable("essai")) })
        m.executeurCommande = { _ in XCTFail("rien ne part sur un non"); return .success(()) }
        await m.decouvrir()
        await XCTAssertTrueAsync(await m.approuver("maison", vue: try XCTUnwrap(m.entrees.first?.empreinte), alerteEchec: false))
        let hote = NSHostingView(rootView: Color.gray.frame(width: 480, height: 854).background(ConfirmationHoteVue(modele: m)))
        let fenetre = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 854), styleMask: [.titled], backing: .buffered, defer: false)
        fenetre.isReleasedWhenClosed = false
        fenetre.contentView = hote
        fenetre.orderFrontRegardless()
        let geste = Task { await m.lancerCommande(id: "ouvrir", pour: "maison#principal") }
        for _ in 0..<200 where fenetre.attachedSheet == nil { try await Task.sleep(for: .milliseconds(20)) }
        let feuille = try XCTUnwrap(fenetre.attachedSheet, "aucune feuille : \(String(describing: m.confirmation))")
        XCTAssertLessThanOrEqual(feuille.frame.width, 480)
        m.repondre(try XCTUnwrap(m.confirmation).id, accord: false)
        let v = await geste.value
        XCTAssertEqual(v, .annulee)
        for _ in 0..<200 where fenetre.attachedSheet != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(fenetre.attachedSheet)
        fenetre.orderOut(nil)
    }
}
