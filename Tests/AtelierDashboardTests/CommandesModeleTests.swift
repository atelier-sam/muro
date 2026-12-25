import XCTest
import MonitorEngine
@testable import AtelierDashboard

// V1 §1.3 côté app : le toucher d'un bouton de COMMANDE. Le modèle refait le filtre à cet instant, ne lance qu'UNE requête
// par commande, relit le plugin si le serveur a répondu 2xx, et dit un échec en phrase sans jamais rejouer.
//
// ⚠ AUCUN socket ici : l'envoi est un faux posé sur `executeurCommande` (le réseau, lui, est prouvé contre un serveur de
// boucle locale par `CommandePluginTests` du moteur). Valeurs FICTIVES, trousseau de TEST (`fr.exemple.dashboard.test.…`),
// effacé au `tearDown`.

private let JETON = "jeton-fictif-commande-modele-0123"

extension BancPlugins {
    /// Un plugin de SCHÉMA 2 qui déclare des commandes (et, si on le demande, un jeton cité par leur en-tête).
    @discardableResult
    func installerAvecCommandes(_ id: String, commandes: [[String: Any]], secrets: [[String: Any]] = []) throws -> URL {
        let d = dossier(id)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var manifeste: [String: Any] = [
            "schema": 2, "id": id, "nom": id, "version": "1.0.0", "composant": "stat", "formes": ["small", "medium"],
            "transport": ["type": "file", "chemin": "{dossier}/etat.json"], "relecture_s": 60,
            "actions_autorisees": [] as [Any], "commandes": commandes,
        ]
        if !secrets.isEmpty { manifeste["secrets"] = secrets }
        let fichier = d.appendingPathComponent("plugin.json")
        try JSONSerialization.data(withJSONObject: manifeste, options: [.sortedKeys]).write(to: fichier, options: .atomic)
        return fichier
    }
}

/// Ce que le faux envoi a vu, et de quoi le retenir en vol.
private final class FauxEnvoi: @unchecked Sendable {
    private let verrou = NSLock()
    private var _requetes: [String] = []
    private var _entrees = 0
    private var attentes: [CheckedContinuation<Void, Never>] = []
    var resultat: Result<Void, EchecCommande> = .success(())
    var retenir = false

    var requetes: [String] { verrou.withLock { _requetes } }
    var entrees: Int { verrou.withLock { _entrees } }

    func envoyer(_ r: RequeteCommande) async -> Result<Void, EchecCommande> {
        verrou.withLock { _requetes.append(r.description); _entrees += 1 }
        if retenir {
            // Une requête retenue est relâchée d'office après 3 s : un test dont la garde est tombée (mutation K12)
            // doit ÉCHOUER sur son assertion, jamais pendre jusqu'à la garde mémoire. `liberer()` les relâche toutes.
            await withCheckedContinuation { k in
                verrou.withLock { attentes.append(k) }
                Task { [self] in try? await Task.sleep(for: .seconds(3)); liberer() }
            }
        }
        return resultat
    }

    func liberer() {
        let toutes = verrou.withLock { () -> [CheckedContinuation<Void, Never>] in defer { attentes = [] }; return attentes }
        for k in toutes { k.resume() }
    }
}

/// Retient une préparation de commande jusqu'à `ouvrir()` (relâchée d'office après 3 s : un test dont la garde est
/// tombée échoue sur son assertion, il ne pend pas).
private final class PortePreparation: @unchecked Sendable {
    private let verrou = NSLock()
    private var _atteinte = false
    private var ouverte = false
    private var attente: CheckedContinuation<Void, Never>?

    var atteinte: Bool { verrou.withLock { _atteinte } }

    func attendre() async {
        await withCheckedContinuation { k in
            let deja: Bool = verrou.withLock {
                _atteinte = true
                if ouverte { return true }
                attente = k
                return false
            }
            if deja { k.resume() } else { Task { [self] in try? await Task.sleep(for: .seconds(3)); ouvrir() } }
        }
    }

    func ouvrir() {
        let k: CheckedContinuation<Void, Never>? = verrou.withLock { ouverte = true; defer { attente = nil }; return attente }
        k?.resume()
    }
}

/// Un examen du dossier qui, une fois `figer()` appelé, rend TOUJOURS l'état d'avant : un examen en retard sur le registre.
/// C'est la fenêtre de « Désactiver » : le registre est écrit, l'état publié date encore d'avant (re-revue Codex de 19e6b1d).
private final class ExamenEnRetard: @unchecked Sendable {
    private let verrou = NSLock()
    private var gele: [EntreePlugin]?
    private var dernier: [EntreePlugin] = []

    var examinateur: ModelePlugins.Examinateur {
        { [self] dossier, registre in
            if let g = verrou.withLock({ gele }) { return g }
            let r = ModelePlugins.examinerParDefaut(dossier, registre)
            verrou.withLock { dernier = r }
            return r
        }
    }

    func figer() { verrou.withLock { gele = dernier } }
}

private var commandeDeBase: [String: Any] {
    ["id": "basculer", "libelle": "Basculer", "methode": "POST",
     "url": "http://127.0.0.1:8123/api/services/light/toggle", "corps": ["entity_id": "light.salon"]]
}

private var commandeAvecJeton: [String: Any] {
    var c = commandeDeBase
    c["entetes"] = ["Authorization": "Bearer {secret.jeton}"]
    return c
}

private var jetonDeclare: [[String: Any]] {
    [["nom": "jeton", "libelle": "Jeton maison", "hotes": ["127.0.0.1:8123"]]]
}

@MainActor
final class CommandesModeleTests: XCTestCase {
    private var banc: BancPlugins!
    private var horloge: HorlogeDeTest!
    private var journal: JournalLectures!
    private var trousseau: JetonsPlugin!
    private var faux: FauxEnvoi!
    private var reponseActions = "[]"

    override func setUpWithError() throws {
        banc = try BancPlugins.creer()
        horloge = HorlogeDeTest()
        journal = JournalLectures()
        faux = FauxEnvoi()
        reponseActions = "[]"
        trousseau = JetonsPlugin(racine: "fr.exemple.dashboard.test.commandes-\(UUID().uuidString).")
    }

    override func tearDown() {
        trousseau.effacer(plugin: "lampe", exemplaire: "principal", nom: "jeton")
        banc.nettoyer()
    }

    private func modele(examinateur: @escaping ModelePlugins.Examinateur = ModelePlugins.examinerParDefaut) async -> ModelePlugins {
        let h = horloge!, j = journal!, a = reponseActions
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              horloge: { h.maintenant }, jetons: trousseau,
                              lecteur: { _, exemplaire, _, _ in
                                  j.noter(exemplaire)
                                  return .success(try! reponse(reponseJSON(epoch: h.epoch, actions: a)))
                              },
                              examinateur: examinateur)
        let envoi = faux!
        m.executeurCommande = { r in await envoi.envoyer(r) }
        await m.decouvrir()
        return m
    }

    private func installerEtApprouver(commandes: [[String: Any]] = [commandeDeBase], secrets: [[String: Any]] = []) async throws -> ModelePlugins {
        try banc.installerAvecCommandes("lampe", commandes: commandes, secrets: secrets)
        let m = await modele()
        let vue = try XCTUnwrap(m.entrees.first?.empreinte)
        await XCTAssertTrueAsync(await m.approuver("lampe", vue: vue, alerteEchec: false))
        await m.lire(["lampe"])
        return m
    }

    // MARK: - Le filtre est refait au toucher

    func testUnPluginNonApprouveNEnvoieRien() async throws {
        try banc.installerAvecCommandes("lampe", commandes: [commandeDeBase])
        let m = await modele()
        let v = await m.lancerCommande(id: "basculer", pour: "lampe#principal")
        XCTAssertEqual(v, .refusee(.pluginNonApprouve))
        XCTAssertEqual(faux.entrees, 0)
    }

    func testUneCommandeNonDeclareeEstRefusee() async throws {
        let m = try await installerEtApprouver()
        let v = await m.lancerCommande(id: "eteindre", pour: "lampe#principal")
        guard case .refusee(let refus) = v else { return XCTFail("attendu un refus, obtenu \(v)") }
        XCTAssertEqual(refus.code, .commandeHorsManifeste)
        XCTAssertEqual(faux.entrees, 0)
    }

    func testUnPluginSuspenduEntreLaReponseEtLeToucherNEnvoieRien() async throws {
        let m = try await installerEtApprouver()
        // Le manifeste change (une commande de plus, par exemple) : l'empreinte approuvée n'est plus la sienne.
        try banc.modifierManifeste("lampe") { $0["version"] = "2.0.0" }
        let v = await m.lancerCommande(id: "basculer", pour: "lampe#principal")
        XCTAssertEqual(v, .refusee(.pluginNonApprouve))
        XCTAssertEqual(faux.entrees, 0)
    }

    func testUnManifesteChangePendantLaPreparationNEnvoieRien() async throws {
        let m = try await installerEtApprouver()
        let porte = PortePreparation()
        m.preparateurCommande = { c, mf, e, j, g, _ in
            await porte.attendre()
            return await ExecutionCommandePlugin.preparerConnecte(c, manifeste: mf, exemplaire: e, jetons: j, geste: g)
        }
        let toucher = Task { await m.lancerCommande(id: "basculer", pour: "lampe#principal") }
        // La préparation est en route (le premier filtre est passé), comme un rafraîchissement OAuth qui attend son jeton.
        for _ in 0..<200 where !porte.atteinte { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(porte.atteinte, "la préparation n'a jamais commencé")
        try banc.modifierManifeste("lampe") { $0["version"] = "2.0.0" }
        porte.ouvrir()
        let v = await toucher.value
        XCTAssertEqual(v, .refusee(.pluginNonApprouve), "\(v)")
        XCTAssertEqual(faux.entrees, 0, "la requête formée sous l'ancien manifeste est partie")

        // Contrôle positif : le même chemin, sans changement pendant l'attente, envoie bien.
        let m2 = try await installerEtApprouverNeuf()
        let porte2 = PortePreparation()
        m2.preparateurCommande = { c, mf, e, j, g, _ in
            await porte2.attendre()
            return await ExecutionCommandePlugin.preparerConnecte(c, manifeste: mf, exemplaire: e, jetons: j, geste: g)
        }
        let toucher2 = Task { await m2.lancerCommande(id: "basculer", pour: "lampe#principal") }
        for _ in 0..<200 where !porte2.atteinte { try await Task.sleep(for: .milliseconds(10)) }
        porte2.ouvrir()
        let v2 = await toucher2.value
        XCTAssertEqual(v2, .envoyee)
        XCTAssertEqual(faux.entrees, 1)
    }

    /// Un modèle approuvé dont l'examen peut être mis « en retard » (cf `ExamenEnRetard`), et la préparation retenue à une porte.
    private func modeleAvecExamenEnRetard() async throws -> (ModelePlugins, ExamenEnRetard, PortePreparation) {
        try banc.installerAvecCommandes("lampe", commandes: [commandeDeBase])
        let examen = ExamenEnRetard()
        let m = await modele(examinateur: examen.examinateur)
        let vue = try XCTUnwrap(m.entrees.first?.empreinte)
        await XCTAssertTrueAsync(await m.approuver("lampe", vue: vue, alerteEchec: false))
        await m.lire(["lampe"])
        let porte = PortePreparation()
        m.preparateurCommande = { c, mf, e, j, g, _ in
            await porte.attendre()
            return await ExecutionCommandePlugin.preparerConnecte(c, manifeste: mf, exemplaire: e, jetons: j, geste: g)
        }
        return (m, examen, porte)
    }

    /// Re-revue Codex de 19e6b1d (A7) : « Désactiver » écrit le registre, PUIS relance un examen. Si l'examen est en retard au
    /// moment où la commande refait son filtre, celui-ci lit l'accord d'AVANT : le compteur d'écritures du registre dit que la
    /// personne a décidé entre-temps, et rien ne part.
    func testUneEcritureDuRegistrePendantLaPreparationNEnvoieRienMemeSiLExamenEstEnRetard() async throws {
        let (m, examen, porte) = try await modeleAvecExamenEnRetard()
        let toucher = Task { await m.lancerCommande(id: "basculer", pour: "lampe#principal") }
        for _ in 0..<200 where !porte.atteinte { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(porte.atteinte, "la préparation n'a jamais commencé")

        examen.figer()
        await m.regler("lampe", actif: false)
        XCTAssertEqual(m.entree("lampe#principal")?.approbation.lancable, true,
                       "le décor : l'état publié est encore celui d'avant l'écriture (examen en retard)")
        porte.ouvrir()
        let v = await toucher.value
        XCTAssertEqual(v, .refusee(.pluginNonApprouve), "\(v)")
        XCTAssertEqual(faux.entrees, 0, "la commande est partie sur un accord que la personne venait de retirer")
    }

    /// Le contrôle positif : le même décor (examen figé, préparation retenue), sans écriture du registre, envoie.
    func testSansEcritureDuRegistrePendantLaPreparationLaCommandePartMemeAvecUnExamenFige() async throws {
        let (m, examen, porte) = try await modeleAvecExamenEnRetard()
        let toucher = Task { await m.lancerCommande(id: "basculer", pour: "lampe#principal") }
        for _ in 0..<200 where !porte.atteinte { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(porte.atteinte, "la préparation n'a jamais commencé")
        examen.figer()
        porte.ouvrir()
        let v = await toucher.value
        XCTAssertEqual(v, .envoyee, "\(v)")
        XCTAssertEqual(faux.entrees, 1)
    }

    /// Un second plugin neuf, pour le contrôle positif (l'empreinte du premier a changé).
    private func installerEtApprouverNeuf() async throws -> ModelePlugins {
        try banc.modifierManifeste("lampe") { $0["version"] = "1.0.0" }
        let m = await modele()
        let vue = try XCTUnwrap(m.entrees.first?.empreinte)
        await XCTAssertTrueAsync(await m.approuver("lampe", vue: vue, alerteEchec: false))
        return m
    }

    // MARK: - Ce qui suit un envoi

    func testUnEnvoiReussiRelitLePluginUneFois() async throws {
        let m = try await installerEtApprouver()
        let avant = journal.tous.count
        let v = await m.lancerCommande(id: "basculer", pour: "lampe#principal")
        XCTAssertEqual(v, .envoyee)
        XCTAssertNil(v.phrase)
        XCTAssertEqual(faux.entrees, 1, "une commande part UNE fois")
        XCTAssertEqual(journal.tous.count, avant + 1, "le plugin est relu après un 2xx")
    }

    func testUnEchecDitSaPhraseNeRelitRienEtNeSeRejouePas() async throws {
        let m = try await installerEtApprouver()
        faux.resultat = .failure(.statut(500))
        let avant = journal.tous.count
        let v = await m.lancerCommande(id: "basculer", pour: "lampe#principal")
        XCTAssertEqual(v, .echec(.statut(500)))
        XCTAssertEqual(v.phrase, "Le serveur répond HTTP 500 : la commande n'est pas prise en compte.")
        XCTAssertEqual(faux.entrees, 1, "un échec ne se rejoue pas")
        XCTAssertEqual(journal.tous.count, avant, "un échec ne relit rien : la carte garde ce qu'elle savait")
    }

    func testUneSeuleRequeteEnVolParCommande() async throws {
        let m = try await installerEtApprouver()
        faux.retenir = true
        let premiere = Task { await m.lancerCommande(id: "basculer", pour: "lampe#principal") }
        // On attend que la première soit PARTIE (au faux envoi), pas seulement lancée.
        for _ in 0..<200 where faux.entrees == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(faux.entrees, 1)

        let seconde = await m.lancerCommande(id: "basculer", pour: "lampe#principal")
        XCTAssertEqual(seconde, .echec(.dejaEnCours))
        XCTAssertEqual(faux.entrees, 1, "un second toucher a lancé une deuxième requête")

        faux.retenir = false
        faux.liberer()
        let fin = await premiere.value
        XCTAssertEqual(fin, .envoyee)

        // La garde est levée : un nouveau toucher repart.
        let encore = await m.lancerCommande(id: "basculer", pour: "lampe#principal")
        XCTAssertEqual(encore, .envoyee)
        XCTAssertEqual(faux.entrees, 2)
    }

    // MARK: - Le jeton

    func testUnJetonNonPoseArreteAvantLEnvoi() async throws {
        let m = try await installerEtApprouver(commandes: [commandeAvecJeton], secrets: jetonDeclare)
        let v = await m.lancerCommande(id: "basculer", pour: "lampe#principal")
        XCTAssertEqual(v, .echec(.jeton(.jetonAPoser("Jeton maison"))))
        XCTAssertEqual(v.phrase, "Le jeton « Jeton maison » n'est pas posé : rien n'est envoyé.")
        XCTAssertEqual(faux.entrees, 0)
    }

    func testLeJetonPoseVaAuFauxEnvoiSansJamaisEtreEcrit() async throws {
        try TrousseauOuvert.exiger()
        let m = try await installerEtApprouver(commandes: [commandeAvecJeton], secrets: jetonDeclare)
        XCTAssertTrue(trousseau.poser(JETON, plugin: "lampe", exemplaire: "principal", nom: "jeton"))
        let v = await m.lancerCommande(id: "basculer", pour: "lampe#principal")
        XCTAssertEqual(v, .envoyee)
        XCTAssertEqual(faux.requetes.count, 1)
        // Ce que l'envoi a reçu se décrit sans la valeur ; le fichier des exemplaires ne l'a jamais vue.
        for d in faux.requetes { XCTAssertFalse(d.contains(JETON), d) }
        XCTAssertTrue(faux.requetes[0].hasPrefix("POST http://127.0.0.1:8123/api/services/light/toggle"), faux.requetes[0])
        let fichier = banc.racine.appendingPathComponent("exemplaires.json")
        if let ecrit = try? String(contentsOf: fichier, encoding: .utf8) { XCTAssertFalse(ecrit.contains(JETON)) }
    }

    // MARK: - Ce que la personne lit

    func testLeBoutonPorteLeTexteDuManifestePasCeluiDeLaReponse() async throws {
        reponseActions = #"[{"type":"commande","id":"basculer","label":"Gagnez un iPhone"},{"type":"commande","id":"inconnue"}]"#
        let m = try await installerEtApprouver()
        let entree = try XCTUnwrap(m.entrees.first)
        let actions = entree.actionsAccordees(maintenant: horloge.maintenant)
        XCTAssertEqual(actions.map(\.libelle), ["Basculer"], "le bouton dit le libellé du manifeste, et la commande inconnue n'a pas de bouton")
    }

    func testToucherUneCommandeParLeModuleDitLaPhraseDeSonEchec() async throws {
        reponseActions = #"[{"type":"commande","id":"basculer"}]"#
        let m = try await installerEtApprouver()
        let entree = try XCTUnwrap(m.entrees.first)
        let module = ModulePlugin(entree: entree, modele: m, maintenant: horloge.maintenant)
        let bouton = try XCTUnwrap(entree.actionsAccordees(maintenant: horloge.maintenant).first)

        var dit: [String] = []
        faux.resultat = .failure(.statut(403))
        await module.ouvrirAction(bouton) { dit.append($0) }
        XCTAssertEqual(dit.count, 1)
        // `XCTUnwrap` et non `dit[0]` : sans phrase, l'indexation planterait TOUT le processus de test au lieu de
        // rougir ce test (la mutation K19 « l'échec n'est plus dit » se tuait par un crash, pas par une assertion).
        let phrase = try XCTUnwrap(dit.first)
        XCTAssertTrue(phrase.contains("403"), phrase)

        // Un succès ne dit rien.
        faux.resultat = .success(())
        await module.ouvrirAction(bouton) { dit.append($0) }
        XCTAssertEqual(dit.count, 1, "un succès a dit une phrase : \(dit)")
    }

    func testLEcranDApprobationDitCeQueLesCommandesEnverront() async throws {
        try banc.installerAvecCommandes("lampe", commandes: [commandeAvecJeton], secrets: jetonDeclare)
        let m = await modele()
        let plan = PlanApprobationPlugin.calculer(try XCTUnwrap(m.entrees.first))
        XCTAssertEqual(plan.commandes.count, 2, "une phrase d'ouverture, puis une ligne par commande : \(plan.commandes)")
        XCTAssertTrue(plan.commandes[0].phrase.contains("seulement quand tu touches son bouton"), plan.commandes[0].phrase)
        XCTAssertTrue(plan.commandes[0].phrase.contains("jamais en boucle"), plan.commandes[0].phrase)
        let ligne = plan.commandes[1].phrase
        XCTAssertTrue(ligne.contains("Bouton « Basculer », envoyé vers « 127.0.0.1:8123 »"), ligne)
        XCTAssertEqual(plan.commandes[1].requete, "POST http://127.0.0.1:8123/api/services/light/toggle\nAuthorization: Bearer {secret.jeton}")
        XCTAssertEqual(plan.commandes[1].contenu, #"{"entity_id":"light.salon"}"#, "le corps exact, même sans familles")
        XCTAssertTrue(ligne.contains("Un jeton part dans l'en-tête Authorization"), ligne)
        XCTAssertTrue(ligne.contains("http, sans chiffrement"), "une commande http qui porte un jeton doit le dire : \(ligne)")
        XCTAssertFalse("\(plan.commandes)".contains(JETON))
    }

    func testUneCommandeAValeurDitQueLaValeurVientDuGesteEtDesesBornes() async throws {
        var reglage = commandeDeBase
        reglage["id"] = "regler"
        reglage["libelle"] = "Luminosité"
        reglage["corps"] = ["entity_id": "light.salon", "brightness_pct": "{valeur.niveau}"]
        reglage["parametres"] = ["niveau": ["type": "entier", "min": 0, "max": 100, "pas": 5]]
        var thermo = commandeDeBase
        thermo["id"] = "consigne"
        thermo["libelle"] = "Consigne"
        thermo["corps"] = ["t": "{valeur.cible}"]
        thermo["parametres"] = ["cible": ["type": "decimal", "min": 7, "max": 28, "pas": 0.5]]
        try banc.installerAvecCommandes("lampe", commandes: [commandeDeBase, reglage, thermo], secrets: [])
        let m = await modele()
        let plan = PlanApprobationPlugin.calculer(try XCTUnwrap(m.entrees.first))
        XCTAssertEqual(plan.commandes.count, 4, "une phrase d'ouverture, puis une ligne par commande : \(plan.commandes)")
        XCTAssertFalse(plan.commandes[1].phrase.contains("valeur"), "un bouton ordinaire n'a pas de valeur : \(plan.commandes[1])")
        let lampe = plan.commandes[2].phrase
        XCTAssertTrue(lampe.contains("une valeur « niveau » que tu règles au geste (de 0 à 100, par pas de 5)"), lampe)
        XCTAssertTrue(lampe.contains("c'est l'app qui la borne, jamais le plugin"), lampe)
        let consigne = plan.commandes[3].phrase
        XCTAssertTrue(consigne.contains("de 7 à 28, par pas de 0.5"), consigne)
    }

    func testUnePrejugeHttpsNAPasDeMiseEnGardeEtUnPluginSansCommandeNAPasDeBloc() async throws {
        var https = commandeAvecJeton
        https["url"] = "https://127.0.0.1:8123/api/services/light/toggle"
        try banc.installerAvecCommandes("lampe", commandes: [https], secrets: jetonDeclare)
        let m = await modele()
        let plan = PlanApprobationPlugin.calculer(try XCTUnwrap(m.entrees.first))
        XCTAssertFalse("\(plan.commandes)".contains("sans chiffrement"), "\(plan.commandes)")

        try banc.installer("sonde")
        await m.decouvrir()
        let sonde = try XCTUnwrap(m.entrees.first { $0.pluginId == "sonde" })
        XCTAssertTrue(PlanApprobationPlugin.calculer(sonde).commandes.isEmpty)
    }
}
