import XCTest
import MonitorEngine
@testable import AtelierDashboard

// L'élément TOUCHÉ, du dessin à l'envoi : l'entité qui part est celle de l'élément que la personne a VU. Une réponse arrive entre
// le dessin et le toucher, deux éléments portent le même identifiant, un domaine est en majuscules, l'entité vient d'un autre
// exemplaire : dans chaque cas, c'est l'appareil vu qui part, ou rien.
//
// Aucun socket ni trousseau : la préparation (celle du moteur, sans jeton) et l'envoi sont relevés ici.

/// Les entités ENVOYÉES, lues dans la requête que le moteur a formée (pas dans ce qu'on lui a demandé).
private final class Envois: @unchecked Sendable {
    private let verrou = NSLock()
    private var _entites: [String?] = []
    private var _envoyees = 0
    var entites: [String?] { verrou.withLock { _entites } }
    var envoyees: Int { verrou.withLock { _envoyees } }
    func former(_ r: RequeteCommande) {
        let corps = r.corps.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        verrou.withLock { _entites.append(corps?["entity_id"] as? String) }
    }
    func envoyer() { verrou.withLock { _envoyees += 1 } }
}

/// Ce que chaque exemplaire répond, modifiable en cours d'essai.
private final class Reponses: @unchecked Sendable {
    private let verrou = NSLock()
    private var _elements: [String: String] = [:]
    subscript(_ exemplaire: String) -> String {
        get { verrou.withLock { _elements[exemplaire] ?? "[]" } }
        set { verrou.withLock { _elements[exemplaire] = newValue } }
    }
}

private func lampe(_ id: String, _ entite: String, commande: String = "basculer") -> String {
    #"{"composant":"interrupteur","id":"\#(id)","libelle":"\#(id)","entite":"\#(entite)","etat":{"allume":true},"basculer":"\#(commande)"}"#
}

@MainActor
final class ElementToucheModeleTests: XCTestCase {
    private var banc: BancPlugins!
    private var horloge: HorlogeDeTest!
    private var envois: Envois!
    private var reponses: Reponses!

    override func setUpWithError() throws {
        banc = try BancPlugins.creer(); horloge = HorlogeDeTest(); envois = Envois(); reponses = Reponses()
    }
    override func tearDown() { banc.nettoyer() }

    private var commandes: [[String: Any]] {
        let services = "http://127.0.0.1:8123/api/services"
        return [
            ["id": "basculer", "libelle": "Basculer", "methode": "POST", "url": "\(services)/light/toggle", "domaines": ["light", "switch"],
             "corps": ["entity_id": "{element.entite}"]],
            ["id": "ouvrir", "libelle": "Ouvrir", "methode": "POST", "url": "\(services)/lock/unlock", "domaines": ["lock"], "corps": ["entity_id": "{element.entite}"]],
        ]
    }

    /// Un modèle approuvé, lu, avec un second exemplaire (« Cave »).
    private func modele() async throws -> ModelePlugins {
        try banc.installerV2("maison", reglages: [["cle": "nom", "type": "texte", "libelle": "Nom"]])
        try banc.modifierManifeste("maison") { $0["commandes"] = commandes }
        let h = horloge!, r = reponses!, e = envois!
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path, horloge: { h.maintenant },
                              lecteur: { plugin, exemplaire, _, _ in
                                  let json = #"{"schema":2,"generated_at_epoch":\#(h.epoch),"status":"ok","donnees":{"valeur":"1"},"commandes_riches":\#(r[exemplaire.cle])}"#
                                  return .success(try! ReponsePlugin.depuis(json: Data(json.utf8), manifeste: plugin.manifeste!))
                              })
        m.preparateurCommande = { c, mf, ex, j, g, entite in
            let r = await ExecutionCommandePlugin.preparerConnecte(c, manifeste: mf, exemplaire: ex, jetons: j, geste: g, entite: entite)
            if case .success(let requete) = r { e.former(requete) }
            return r
        }
        m.executeurCommande = { _ in e.envoyer(); return .success(()) }
        await m.decouvrir()
        let vue = try XCTUnwrap(m.entrees.first?.empreinte)
        await XCTAssertTrueAsync(await m.approuver("maison", vue: vue, alerteEchec: false))
        _ = m.ajouterExemplaire(plugin: "maison", nom: "Salon", saisies: [:])
        _ = m.ajouterExemplaire(plugin: "maison", nom: "Cave", saisies: [:])
        await m.lire(["maison"])
        return m
    }

    private let salon = "maison#principal", cave = "maison#cave"

    private func elements(_ m: ModelePlugins, _ cle: String) throws -> [ElementRiche] {
        try XCTUnwrap(m.entree(cle)?.lecture.reponse?.commandesRiches, "\(m.entrees.map(\.id))")
    }

    func testLEntiteDeLElementTouchePart() async throws {
        reponses[salon] = "[\(lampe("a", "light.a")),\(lampe("b", "light.b"))]"
        let m = try await modele()
        for e in try elements(m, salon) {
            let v = await m.lancerCommande(id: "basculer", pour: salon, entite: e.entite)
            XCTAssertEqual(v, .envoyee, "\(e.id) : \(v)")
        }
        XCTAssertEqual(envois.entites, ["light.a", "light.b"])
    }

    /// La personne voit la lampe A ; une réponse la remplace par B sous le MÊME identifiant ; son doigt se pose alors.
    func testUnElementQuiChangeEntreLAffichageEtLeToucherNEnvoieRien() async throws {
        reponses[salon] = "[\(lampe("x", "light.a"))]"
        let m = try await modele()
        let vu = try XCTUnwrap(elements(m, salon).first)
        let (etat, envoyeur) = m.maison(pour: salon)
        let seance = SeanceBouton(id: vu.id, entite: vu.entite, envoyeur: envoyeur)

        reponses[salon] = "[\(lampe("x", "light.b"))]"
        await m.lire([salon])
        XCTAssertEqual(try elements(m, salon).first?.entite, "light.b", "la réponse a bien changé")
        seance.basculer(commande: "basculer", allume: true, epoque: horloge.epoch)
        for _ in 0..<200 where etat.phrasePour("x") == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(etat.phrasePour("x"), EchecCommande.elementChange.phrase)
        XCTAssertEqual(envois.entites, [], "ni A (plus là) ni B (jamais vue) ne doit partir")

        // La même lampe, revenue sous un AUTRE identifiant, est toujours celle que la personne a vue.
        reponses[salon] = "[\(lampe("x", "light.b")),\(lampe("y", "light.a"))]"
        await m.lire([salon])
        let v = await m.lancerCommande(id: "basculer", pour: salon, entite: vu.entite)
        XCTAssertEqual(v, .envoyee)
        XCTAssertEqual(envois.entites, ["light.a"])
    }

    /// La préparation attend (trousseau, rafraîchissement d'un jeton) : une relecture peut retirer l'appareil PENDANT ce temps.
    func testUnElementRetirePendantLaPreparationNePartPas() async throws {
        reponses[salon] = "[\(lampe("x", "light.a"))]"
        let m = try await modele()
        let preparer = m.preparateurCommande, r = reponses!, cle = salon
        m.preparateurCommande = { c, mf, ex, j, g, entite in
            let requete = await preparer(c, mf, ex, j, g, entite)
            r[cle] = "[\(lampe("x", "light.b"))]"
            await m.lire([cle])
            return requete
        }
        let v = await m.lancerCommande(id: "basculer", pour: salon, entite: "light.a")
        XCTAssertEqual(v, .echec(.elementChange))
        XCTAssertEqual(envois.entites, ["light.a"], "la requête a bien été formée")
        XCTAssertEqual(envois.envoyees, 0, "et n'est pas partie")
    }

    /// Deux tuiles ne partagent jamais un identifiant : la seconde est écartée, et son entité ne part pas non plus.
    func testDeuxElementsDeMemeIdentifiantLePremierSeulSePilote() async throws {
        reponses[salon] = "[\(lampe("x", "light.a")),\(lampe("x", "light.b"))]"
        let m = try await modele()
        XCTAssertEqual(try elements(m, salon).map(\.entite), ["light.a"])
        let b = await m.lancerCommande(id: "basculer", pour: salon, entite: "light.b")
        XCTAssertEqual(b, .echec(.elementChange))
        let a = await m.lancerCommande(id: "basculer", pour: salon, entite: "light.a")
        XCTAssertEqual(a, .envoyee)
        XCTAssertEqual(envois.entites, ["light.a"])
    }

    func testUnDomaineEnMajusculesNeSePiloteNiNeSeCorrige() async throws {
        reponses[salon] = "[\(lampe("x", "Light.a")),\(lampe("y", "light.a"))]"
        let m = try await modele()
        XCTAssertEqual(try elements(m, salon).map(\.entite), ["light.a"], "un élément mal écrit est écarté, jamais corrigé")
        for entite in ["Light.a", "LIGHT.a", "light.A"] {
            let v = await m.lancerCommande(id: "basculer", pour: salon, entite: entite)
            XCTAssertEqual(v, .echec(.elementChange), "\(entite) : \(v)")
        }
        XCTAssertEqual(envois.entites, [])
    }

    func testLEntiteDUnAutreExemplaireNePartPas() async throws {
        reponses[salon] = "[\(lampe("x", "light.salon"))]"
        reponses[cave] = "[\(lampe("x", "light.cave"))]"
        let m = try await modele()
        let v = await m.lancerCommande(id: "basculer", pour: salon, entite: "light.cave")
        XCTAssertEqual(v, .echec(.elementChange))
        XCTAssertEqual(envois.entites, [])
        let temoin = await m.lancerCommande(id: "basculer", pour: cave, entite: "light.cave")
        XCTAssertEqual(temoin, .envoyee)
    }

    /// L'élément affiché ne cite pas la commande : sa famille n'y change rien.
    func testUneCommandeQueLElementNeCitePasNePartPas() async throws {
        reponses[salon] = "[\(lampe("x", "light.a")),\(lampe("s", "lock.entree", commande: "ouvrir"))]"
        let m = try await modele()
        for (commande, entite) in [("basculer", "lock.entree"), ("ouvrir", "light.a")] {
            let v = await m.lancerCommande(id: commande, pour: salon, entite: entite)
            XCTAssertEqual(v, .echec(.elementChange), "\(commande) sur \(entite) : \(v)")
        }
        // Un bouton d'action, lui, ne montre aucun élément.
        let bouton = await m.lancerCommande(id: "basculer", pour: salon)
        guard case .refusee(let refus) = bouton else { return XCTFail("\(bouton)") }
        XCTAssertEqual(refus.code, .commandeSurElement)
        XCTAssertEqual(envois.entites, [])
    }

    /// Une action armée (« Confirmer ? ») vaut pour l'appareil vu : la tuile d'une autre entité a une autre identité, donc une
    /// autre séance, qui n'est pas armée.
    func testUneConfirmationNePasseJamaisAUnAutreAppareil() async throws {
        let m = try await modele()
        let envoyeur = m.maison(pour: salon).envoyeur
        let avant = SeanceAccessoire(id: "s", entite: "light.a", envoyeur: envoyeur)
        avant.toucherAction(commande: "basculer", confirmer: true)
        XCTAssertEqual(avant.confirmation.armee, "basculer")
        XCTAssertNil(SeanceAccessoire(id: "s", entite: "light.b", envoyeur: envoyeur).confirmation.armee)
        let vue = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/AtelierDashboard/UI/Plugins/Maison/MaisonVue.swift"), encoding: .utf8)
        XCTAssertTrue(vue.contains(#".id("\(e.id)|\(parId[e.id]?.entite ?? "")|"#), "l'identité d'une tuile porte son entité")
    }

    // MARK: L'écran d'approbation

    func testLEcranDitLesFamillesEtMontreLeContenuExactDUneLecture() async throws {
        let m = try ManifestePlugin.depuis(json: Data(#"""
        {"schema":2,"id":"maison","nom":"M","version":"1.0.0","composant":"stat","formes":["small"],
         "transport":{"type":"wasm","module":"m.wasm"},
         "reglages":[{"cle":"serveur","type":"adresse","libelle":"Serveur","requis":true}],
         "secrets":[{"nom":"jeton","libelle":"Jeton","hotes":"adresse:serveur"}],
         "lectures":[{"id":"etats","methode":"POST","url":"{reglage.serveur.origine}/api/template","corps":{"template":"a\u202eb"},
                      "entetes":{"Authorization":"Bearer {secret.jeton}"}}],
         "commandes":[{"id":"basculer","libelle":"Basculer","methode":"POST","url":"{reglage.serveur.origine}/api/services/light/toggle",
                       "domaines":["light","lock"],"corps":{"entity_id":"{element.entite}"}}]}
        """#.utf8))
        let lecture = try XCTUnwrap(PlanApprobationPlugin.lectures(m).first)
        XCTAssertTrue(lecture.phrase.hasPrefix("Lit le site que tu écriras (« Serveur ») (demande POST, contenu fixe)."), lecture.phrase)
        XCTAssertTrue(lecture.phrase.contains("agir sur le serveur") && lecture.phrase.contains("Authorization"), lecture.phrase)
        XCTAssertEqual(lecture.requete, "POST {reglage.serveur.origine}/api/template\nAuthorization: Bearer {secret.jeton}")
        XCTAssertEqual(lecture.contenu, #"{"template":"a\u{202e}b"}"#, "un caractère qui retourne la lecture se voit")
        let ligne = try XCTUnwrap(PlanApprobationPlugin.commandes(m).last)
        XCTAssertTrue(ligne.phrase.contains("Pilote n'importe quel appareil de ces familles sur le site que tu écriras (« Serveur ») : lampes, serrures."), ligne.phrase)
        XCTAssertEqual(ligne.requete, "POST {reglage.serveur.origine}/api/services/light/toggle")
        XCTAssertEqual(ligne.contenu, #"{"entity_id":"{element.entite}"}"#, "le corps d'une commande se lit aussi")
    }
}
