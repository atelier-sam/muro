import XCTest
import MonitorEngine
@testable import AtelierDashboard

// V1 §1.1 et §1.2 côté app : une lecture COMMENCÉE avec l'ancien état d'un exemplaire (ses réglages, ses jetons) ne doit
// jamais se terminer et s'afficher. La découverte compare l'entrée d'avant et celle d'après (`ModelePlugins.decouvrir`) ;
// ces tests tiennent une lecture EN ROUTE (un lecteur qui lit tant qu'on ne l'annule pas) et touchent l'exemplaire par
// les gestes de la personne : retoucher ses réglages, effacer son jeton. Ils fermaient deux trous de mutation (E10, E11) :
// les essais précédents ne retenaient aucune lecture, donc ne voyaient jamais ce qu'une retouche en fait.
//
// ⚠ Valeurs FICTIVES, trousseau de TEST (`fr.exemple.dashboard.test.…`) effacé au `tearDown`.

private actor LecturesEnRoute {
    private(set) var demarrees = 0
    private(set) var annulees = 0
    func demarre() { demarrees += 1 }
    func annulee() { annulees += 1 }
}

private let JETON_FICTIF = "jeton-fictif-en-route-0123456789"

@MainActor
final class LectureEnRouteExemplaireTests: XCTestCase {
    private var banc: BancPlugins!
    private var horloge: HorlogeDeTest!
    private var suivi: LecturesEnRoute!
    private var trousseau: JetonsPlugin!

    private let reglages: [[String: Any]] = [["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true]]

    override func setUpWithError() throws {
        banc = try BancPlugins.creer()
        horloge = HorlogeDeTest()
        suivi = LecturesEnRoute()
        trousseau = JetonsPlugin(racine: "fr.exemple.dashboard.test.en-route-\(UUID().uuidString).")
    }

    override func tearDown() {
        for ex in ["principal", "salon", "cave"] { trousseau.effacer(plugin: "lampe", exemplaire: ex, nom: "jeton") }
        banc.nettoyer()
    }

    /// Un modèle dont le lecteur « lit » jusqu'à ce qu'on l'annule (10 s au plus : jamais un test qui pend).
    private func modeleQuiLit() async -> ModelePlugins {
        let h = horloge!, s = suivi!
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              horloge: { h.maintenant }, jetons: trousseau,
                              lecteur: { _, _, _, _ in
                                  await s.demarre()
                                  for _ in 0..<1000 {
                                      if Task.isCancelled { await s.annulee(); return .failure(.annule) }
                                      try? await Task.sleep(for: .milliseconds(10))
                                  }
                                  return .success(try! reponse(reponseJSON(epoch: h.epoch)))
                              })
        await m.decouvrir()
        return m
    }

    private func attendre(_ condition: @escaping () async -> Bool) async -> Bool {
        for _ in 0..<500 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    private func approuver(_ m: ModelePlugins, _ id: String) async throws {
        let vue = try XCTUnwrap(m.entrees.first { $0.pluginId == id }?.empreinte)
        await XCTAssertTrueAsync(await m.approuver(id, vue: vue, alerteEchec: false))
    }

    /// Le témoin commun : la lecture est partie, et SANS geste elle n'est pas annulée (c'est le geste qui l'arrête).
    private func attendreUneLectureEnRoute() async throws {
        let partie = await attendre { await self.suivi.demarrees >= 1 }
        XCTAssertTrue(partie, "la lecture n'a pas commencé")
        try await Task.sleep(for: .milliseconds(150))
        let sansGeste = await suivi.annulees
        XCTAssertEqual(sansGeste, 0, "la lecture a été annulée sans geste")
    }

    // MARK: - E10 : une retouche des réglages

    func testRetoucherLesReglagesAnnuleLaLectureCommenceeAvecLesAnciennesValeurs() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        let m = await modeleQuiLit()
        try await approuver(m, "lampe")
        let ajout = m.ajouterExemplaire(plugin: "lampe", nom: "Salon", saisies: ["entite": "avant"])
        let salon = try XCTUnwrap(ajout.exemplaire, "refus : \(ajout.refus)")
        try await attendreUneLectureEnRoute()

        m.modifierExemplaire(plugin: "lampe", id: salon.id, nom: "Salon", saisies: ["entite": "apres"])
        let annulee = await attendre { await self.suivi.annulees >= 1 }
        XCTAssertTrue(annulee, "la lecture commencée avec « avant » n'a pas été annulée par la retouche")
        XCTAssertFalse(m.entree("lampe#\(salon.id)")?.lecture.terminee ?? false,
                       "le résultat d'une lecture faite avec les anciennes valeurs a été gardé")
        await m.refuser("lampe")   // arrête la lecture relancée avec les nouvelles valeurs
    }

    // MARK: - E11 : un jeton effacé

    func testEffacerLeJetonAnnuleLaLectureCommenceeAvecLAncienEtat() async throws {
        try banc.installerAvecJeton("lampe", reglages: reglages)
        let m = await modeleQuiLit()
        try await approuver(m, "lampe")
        let ajout = m.ajouterExemplaire(plugin: "lampe", nom: "Salon",
                                        saisies: ["entite": "light.salon", "secret.jeton": JETON_FICTIF])
        let salon = try XCTUnwrap(ajout.exemplaire, "refus : \(ajout.refus)")
        XCTAssertEqual(m.jetonsPoses(plugin: "lampe", id: salon.id), ["jeton"])
        try await attendreUneLectureEnRoute()

        m.effacerJeton(plugin: "lampe", id: salon.id, nom: "jeton")
        let annulee = await attendre { await self.suivi.annulees >= 1 }
        XCTAssertTrue(annulee, "la lecture commencée avec le jeton posé n'a pas été annulée quand il a été effacé")
        XCTAssertEqual(m.entree("lampe#\(salon.id)")?.etatExemplaire, .aRegler(["Jeton maison"]))
        XCTAssertFalse(m.entree("lampe#\(salon.id)")?.lecture.terminee ?? false,
                       "le résultat d'une lecture faite avec le jeton posé a été gardé")
        await m.refuser("lampe")
    }
}
