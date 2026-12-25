import XCTest
import MonitorEngine
@testable import AtelierDashboard

// L'écran d'approbation : ce que la personne lit avant de dire oui. Dit-il tout, ne cache-t-il rien, ne laisse-t-il
// pas le plugin écrire autre chose que ce qu'il fera ?
@MainActor
final class PlanApprobationPluginTests: XCTestCase {

    private var banc: BancPlugins!
    override func setUpWithError() throws { banc = try BancPlugins.creer() }
    override func tearDown() { banc.nettoyer() }

    private func entree(_ id: String) async throws -> EntreePlugin {
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path)
        await m.decouvrir()
        return try XCTUnwrap(m.entree(id))
    }

    /// Un script `lire.sh` DANS le dossier du plugin `id` : la grammaire fermée des lancements n'approuve qu'un
    /// exécutable du dossier (ou un interpréteur de la liste et son script du dossier), jamais un fichier d'ailleurs.
    private func script(dans id: String) throws -> String {
        try FileManager.default.createDirectory(at: banc.dossier(id), withIntermediateDirectories: true)
        let url = banc.dossier(id).appendingPathComponent("lire.sh")
        try Data("#!/bin/sh\nprintf '{}'\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    func testUnPluginExecDitCeQuiEstLanceEtLesFichiersEmpreints() async throws {
        let chemin = try script(dans: "sonde")
        try banc.installer("sonde",
                           actions: [["type": "url", "schemas": ["https"], "hotes": ["exemple.fr", "*.exemple.fr"]],
                                     ["type": "app", "ids": ["com.apple.Notes"]]],
                           transport: ["type": "exec", "argv": [chemin, "--json"]])
        let plan = PlanApprobationPlugin.calculer(try await entree("sonde"))
        XCTAssertEqual(plan.etat, .aApprouver)
        XCTAssertTrue(plan.peutApprouver)
        XCTAssertTrue(plan.demandeAccord)
        XCTAssertTrue(plan.lancement[0].contains(chemin), plan.lancement[0])
        XCTAssertTrue(plan.lancement[0].contains("avec 1 argument"))
        XCTAssertTrue(plan.lancement[0].contains("toutes les 1 min"), plan.lancement[0])
        XCTAssertTrue(plan.lancement.contains { $0.contains("Jamais par un shell") })
        XCTAssertTrue(plan.lancement.contains { $0.contains("bac à sable") }, "les limites de la protection doivent être dites")
        XCTAssertEqual(plan.commande, "\(chemin) --json")
        // Le script du dossier ET l'interpréteur de son shebang (`/bin/sh`) : les deux sont empreints (rangés par chemin).
        XCTAssertEqual(plan.fichiers.map(\.chemin), ["/bin/sh", chemin])
        XCTAssertEqual(plan.fichiers[1].nom, "lire.sh")
        XCTAssertEqual(plan.fichiers[1].empreinte.count, 12)
        XCTAssertEqual(plan.empreinteManifeste?.count, 12)
        XCTAssertEqual(plan.actions.count, 2)
        XCTAssertTrue(plan.actions[0].contains("https") && plan.actions[0].contains("*.exemple.fr"), plan.actions[0])
        XCTAssertTrue(plan.actions[1].contains("com.apple.Notes"), plan.actions[1])
        XCTAssertNotNil(plan.affichage)
        XCTAssertTrue(plan.affichage?.contains("dans les formes") == true, plan.affichage ?? "")
    }

    /// D7 : l'écran dit ce que le plugin NE décide PAS (sa place, son importance), et pose la seule question de
    /// déplacement qu'on lui laisse, éteinte par défaut.
    func testL_EcranDitQueLePluginNeChoisitNiSaPlaceNiSonImportanceEtPoseLaQuestionDeLAlerte() async throws {
        try banc.installer("sonde")
        let plan = PlanApprobationPlugin.calculer(try await entree("sonde"))
        let place = try XCTUnwrap(plan.place)
        XCTAssertTrue(place.contains("hors du mur") && place.contains("Réglages › Disposition"), place)
        XCTAssertFalse(place.contains("page 2"), "approuver un plugin ne promet plus de page 2 : \(place)")
        XCTAssertTrue(place.contains("ni sa place ni son importance"), place)
        XCTAssertTrue(place.contains("jamais en page 1"), place)
        XCTAssertTrue(plan.alerteEchec.contains("en panne") && plan.alerteEchec.contains("Éteint par défaut"), plan.alerteEchec)
        XCTAssertFalse(plan.alerteEchecPermise, "la permission est éteinte tant que la personne ne l'a pas donnée")
        // Une fois donnée à l'approbation, l'écran le rappelle ; le manifeste n'y est pour rien.
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path)
        await m.decouvrir()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte), alerteEchec: true))
        XCTAssertTrue(PlanApprobationPlugin.calculer(try XCTUnwrap(m.entree("sonde"))).alerteEchecPermise)
        // Rien dans l'écran ne laisse croire qu'un plugin peut régler une note : le mot n'existe plus.
        let tout = [plan.place, plan.affichage, plan.alerteEchec].compactMap { $0 }.joined(separator: " ").lowercased()
        XCTAssertFalse(tout.contains("importance_max") || tout.contains("plafond"), tout)
    }

    func testFichierEtHttpDisentOuIlsVont() async throws {
        try banc.installer("a", transport: ["type": "file", "chemin": "/tmp/etat-a.json"])
        try banc.installer("b", transport: ["type": "http", "url": "https://exemple.fr/etat.json"])
        let a = PlanApprobationPlugin.calculer(try await entree("a"))
        XCTAssertTrue(a.lancement[0].hasPrefix("Lit le fichier /tmp/etat-a.json"), a.lancement[0])
        XCTAssertNil(a.commande)
        XCTAssertTrue(a.lancement[1].contains("ne lance rien"))
        let b = PlanApprobationPlugin.calculer(try await entree("b"))
        XCTAssertTrue(b.lancement[0].hasPrefix("Interroge https://exemple.fr/etat.json"), b.lancement[0])
        XCTAssertTrue(b.lancement[0].contains("sans suivre de redirection"))
    }

    /// La personne lit ce qui sera réellement lancé ou lu : jamais le jeton « {dossier} » brut, qui lui cacherait
    /// le chemin qu'elle approuve.
    func testLeJetonDossierEstResoluSurLEcran() async throws {
        try banc.installer("brut")   // transport par défaut : fichier {dossier}/etat.json
        let plan = PlanApprobationPlugin.calculer(try await entree("brut"))
        let attendu = banc.dossier("brut").path + "/etat.json"
        XCTAssertTrue(plan.lancement[0].contains(attendu), plan.lancement[0])
        XCTAssertFalse(plan.lancement.joined().contains("{dossier}"))

        try banc.installer("prog", transport: ["type": "exec", "argv": ["{dossier}/bin/lire", "--once"]])
        let exec = PlanApprobationPlugin.calculer(try await entree("prog"))
        XCTAssertEqual(exec.commande, banc.dossier("prog").path + "/bin/lire --once")
        XCTAssertFalse(exec.lancement.joined().contains("{dossier}"))
    }

    func testLesFormesSeDisentCommeDansLesReglages() async throws {
        try banc.installer("sonde", formes: ["small", "wide"])
        let plan = PlanApprobationPlugin.calculer(try await entree("sonde"))
        let phrase = try XCTUnwrap(plan.affichage)
        XCTAssertTrue(phrase.contains("petite") && phrase.contains("bandeau"), phrase)
        XCTAssertFalse(phrase.contains("small") || phrase.contains("wide"), phrase)
    }

    func testSansActionLEcranDitRien() async throws {
        try banc.installer("sonde")
        let plan = PlanApprobationPlugin.calculer(try await entree("sonde"))
        XCTAssertEqual(plan.actions.count, 1)
        XCTAssertTrue(plan.actions[0].hasPrefix("Rien"), plan.actions[0])
    }

    func testLaSuspensionDitCeQuiAChange() async throws {
        let chemin = try script(dans: "sonde")
        try banc.installer("sonde", transport: ["type": "exec", "argv": [chemin]])
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path)
        await m.decouvrir()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        XCTAssertEqual(PlanApprobationPlugin.calculer(m.entrees[0]).etat, .approuve)   // témoin : approuvé, pas d'écran
        XCTAssertFalse(PlanApprobationPlugin.calculer(m.entrees[0]).demandeAccord)

        // Le programme est modifié, le manifeste aussi.
        try Data("#!/bin/sh\nprintf '{\"x\":1}'\n".utf8).write(to: URL(fileURLWithPath: chemin))
        try banc.modifierManifeste("sonde") { $0["version"] = "2.0.0" }
        await m.decouvrir()
        let plan = PlanApprobationPlugin.calculer(try XCTUnwrap(m.entree("sonde")))
        XCTAssertEqual(plan.etat, .suspendu)
        XCTAssertTrue(plan.demandeAccord, "l'écran d'approbation doit revenir")
        XCTAssertTrue(plan.peutApprouver)
        // La version (1.0.0 → 2.0.0, notée à l'approbation), le manifeste, le programme.
        XCTAssertEqual(plan.changements.count, 3)
        XCTAssertTrue(plan.changements[0].contains("1.0.0") && plan.changements[0].contains("2.0.0"), "la version vient en premier : \(plan.changements[0])")
        XCTAssertTrue(plan.changements.contains { $0 == "Sa description technique a changé." })
        XCTAssertTrue(plan.changements.contains { $0.contains("lire.sh") && $0.contains("a changé") })
        XCTAssertNil(plan.descente, "une version qui monte n'est pas une descente")
        XCTAssertNil(plan.phraseCaseDescente)
    }

    /// V1.9 : une version plus ancienne que celle approuvée pose une case à part, avec les deux numéros.
    func testUneVersionPlusAncienneDemandeLeGesteExplicite() async throws {
        let chemin = try script(dans: "sonde")
        try banc.installer("sonde", transport: ["type": "exec", "argv": [chemin]])
        try banc.modifierManifeste("sonde") { $0["version"] = "2.0.0" }
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path)
        await m.decouvrir()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        try banc.modifierManifeste("sonde") { $0["version"] = "1.0.0" }
        await m.decouvrir()
        let plan = PlanApprobationPlugin.calculer(try XCTUnwrap(m.entree("sonde")))
        XCTAssertEqual(plan.etat, .suspendu)
        XCTAssertEqual(plan.descente, PlanApprobationPlugin.Descente(de: "2.0.0", a: "1.0.0"))
        XCTAssertEqual(plan.phraseCaseDescente, "J'accepte une version plus ancienne : de 2.0.0 à 1.0.0.")
        XCTAssertTrue(plan.changements[0].hasPrefix("Version plus ancienne que celle que tu avais approuvée (2.0.0 → 1.0.0)"), plan.changements[0])
    }

    func testUnProgrammeIntrouvableNEstPasApprouvable() async throws {
        try banc.installer("sonde", transport: ["type": "exec", "argv": ["/nulle/part/absent"]])
        let plan = PlanApprobationPlugin.calculer(try await entree("sonde"))
        XCTAssertFalse(plan.peutApprouver)
        XCTAssertFalse(plan.problemes.isEmpty)
        XCTAssertTrue(plan.problemes[0].contains("introuvable"), plan.problemes[0])
    }

    func testUnRefusNeSeLanceJamaisEtSeRevoit() async throws {
        try banc.installer("sonde")
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path)
        await m.decouvrir()
        await m.refuser("sonde")
        let plan = PlanApprobationPlugin.calculer(try XCTUnwrap(m.entree("sonde")))
        XCTAssertEqual(plan.etat, .refuse)
        XCTAssertFalse(plan.demandeAccord)
    }

    func testLeTexteDuPluginEstAssainiAvantDEtreMontre() {
        let piege = "Docs\u{202E}fdp.exe\u{200B}\nligne"
        let propre = PlanApprobationPlugin.assainir(piege)
        XCTAssertFalse(propre.unicodeScalars.contains { $0.value == 0x202E || $0.value == 0x200B })
        XCTAssertFalse(propre.contains("\n"))
        XCTAssertLessThanOrEqual(PlanApprobationPlugin.assainir(String(repeating: "x", count: 5000), max: 400).unicodeScalars.count, 400)
    }

    func testChaqueEtatADesMotsDistincts() {
        let etats: [PlanApprobationPlugin.Etat] = [.aApprouver, .suspendu, .refuse, .approuve, .desactive, .invalide, .retire]
        XCTAssertEqual(Set(etats.map(PlanApprobationPlugin.titre)).count, etats.count)
    }

    func testLesActionsDeLaDerniereReponseSontAccordeesOuRefuseesAvecLeurPhrase() async throws {
        let p = try await PluginApprouve.creer(
            actions: [["type": "url", "schemas": ["https"], "hotes": ["exemple.fr"]]],
            reponseActions: #"[{"type":"url","label":"Suivi","url":"https://exemple.fr/suivi"},{"type":"url","label":"Pirate","url":"https://pirate.example.org/x"},{"type":"app","label":"Terminal","id":"com.apple.Terminal"}]"#)
        defer { p.nettoyer() }
        let lues = PlanApprobationPlugin.actionsDemandees(p.entree)
        XCTAssertEqual(lues.map(\.libelle), ["Suivi", "Pirate", "Terminal"])
        XCTAssertEqual(lues.map(\.accordee), [true, false, false])
        XCTAssertNil(lues[0].phraseRefus)
        XCTAssertNotNil(lues[1].phraseRefus)
        XCTAssertTrue(lues[1].phraseRefus?.contains("pirate.example.org") == true, lues[1].phraseRefus ?? "")
        XCTAssertTrue(lues[2].phraseRefus?.contains("ne déclare pas") == true, lues[2].phraseRefus ?? "")
    }
}

/// Un plugin `wasm` (V2) : l'écran dit la boîte, ses bornes et CHAQUE site lisible, y compris celui que la personne
/// écrira ; jamais « aucun programme » sans dire ce qui tourne.
@MainActor
final class PlanApprobationWasmTests: XCTestCase {

    func testLaBoiteDitLeModuleSesBornesEtSesSites() {
        let l = PlanApprobationPlugin.lancement(.wasm(module: "maison.wasm", hotes: ["nas.local:8123", "api.open-meteo.com"]),
                                                relecture: 300, sitesChoisis: ["Serveur"])
        XCTAssertEqual(l.count, 4, "\(l)")
        XCTAssertEqual(l[3], "Une lecture peut agir si ton serveur a un webhook ouvert au GET.")
        XCTAssertTrue(l[0].contains("module maison.wasm") && l[0].contains("boîte de l'app") && l[0].contains("toutes les 5 min"), l[0])
        XCTAssertTrue(l[1].contains("2 s de calcul") && l[1].contains("32 Mo") && l[1].contains("30 s"), l[1])
        XCTAssertTrue(l[2].contains("« nas.local:8123 »") && l[2].contains("« api.open-meteo.com »"), l[2])
        XCTAssertTrue(l[2].contains("le site que tu écriras (« Serveur »)"), l[2])
        XCTAssertTrue(l[2].contains("sans suivre de redirection") && l[2].contains("16 lectures"), l[2])
    }

    func testUnModuleSansSiteDitQuIlNeLitRien() {
        let l = PlanApprobationPlugin.lancement(.wasm(module: "calcul.wasm", hotes: []), relecture: 60)
        XCTAssertTrue(l[2].contains("ne lit aucun site"), l[2])
        XCTAssertEqual(l.count, 3, "sans site, aucune lecture ne peut agir")
    }

    /// Chaque commande dit, avant l'accord, si l'app demandera au moment du geste.
    func testChaqueCommandeDitSiElleDemandera() throws {
        func commande(_ service: String) -> [String: Any] {
            ["id": service.replacingOccurrences(of: "/", with: "_"), "libelle": "x", "methode": "POST", "url": "http://nas.local/api/services/\(service)",
             "corps": ["entity_id": "\(service.split(separator: "/")[0]).a"]]
        }
        let services = ["lock/unlock", "light/toggle", "switch/toggle", "scene/turn_on", "select/select_option", "button/press"]
        let m = try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: [
            "schema": 2, "id": "maison", "nom": "Maison", "version": "1.0.0", "composant": "stat", "formes": ["small"], "transport": Self.wasm,
            "commandes": services.map(commande)] as [String: Any]))
        let demande = "L'app te demandera d'abord.", part = "Part dès que tu touches, sans autre question"
        XCTAssertEqual(PlanApprobationPlugin.commandes(m).map(\.depart),
                       [nil, demande, part + "."] + Array(repeating: part + ", même si l'appareil commande une porte.", count: 3) + [demande])
    }

    func testUnNomDeSiteHostileEstAssainiSurLEcran() {
        let l = PlanApprobationPlugin.lancement(.wasm(module: "m.wasm", hotes: ["a\u{202E}b.exemple"]), relecture: 60)
        XCTAssertFalse(l.joined().unicodeScalars.contains("\u{202E}"))
    }

    func testUnJetonSurUnModulePrevientDuHttpClairSansRefuser() throws {
        let o: [String: Any] = [
            "schema": 2, "id": "lampe", "nom": "Lampe", "version": "1.0.0", "composant": "stat", "formes": ["small"],
            "transport": ["type": "wasm", "module": "lampe.wasm", "hotes": ["nas.local:8123"],
                          "entetes": ["Authorization": "Bearer {secret.jeton}"]],
            "secrets": [["nom": "jeton", "libelle": "Jeton maison", "hotes": ["nas.local:8123"]]],
        ]
        let m = try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
        let lignes = PlanApprobationPlugin.jetons(m)
        XCTAssertTrue(lignes.contains { $0.contains("Authorization") }, "\(lignes)")
        XCTAssertTrue(lignes.contains { $0.contains("si le module lit") && $0.contains("en clair") }, "\(lignes)")
    }

    // MARK: Ce qu'on ne voit pas ne s'approuve pas

    private func manifeste(_ transport: [String: Any], securise: Bool? = nil, avecRequetes: Bool = false) throws -> ManifestePlugin {
        let entetes = ["Authorization": "Bearer {secret.jeton}", "X-HTTP-Method-Override": "DELETE"]
        var o: [String: Any] = [
            "schema": 2, "id": "maison", "nom": "Maison", "version": "1.0.0", "composant": "stat", "formes": ["small"],
            "transport": transport.merging(["entetes": entetes]) { a, _ in a },
            "reglages": [["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": true]],
            "secrets": [["nom": "jeton", "libelle": "Jeton maison", "hotes": "adresse:serveur"]],
        ]
        if avecRequetes {
            let requete: [String: Any] = ["id": "etats", "methode": "POST", "corps": ["a": 1], "entetes": entetes,
                                          "url": "{reglage.serveur.origine}/relais/" + String(repeating: "a", count: 1_500) + "?fin=1"]
            o["lectures"] = [requete]
            o["commandes"] = [requete.merging(["libelle": "Agir"]) { a, _ in a }]
        }
        if let securise {
            o["abonnement"] = ["type": "homeassistant", "hote": "adresse:serveur", "secret": "jeton", "securise": securise, "attributs": ["brightness"]] as [String: Any]
        }
        return try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
    }

    private static let wasm: [String: Any] = ["type": "wasm", "module": "m.wasm"]
    private static func http(_ protocole: String) -> [String: Any] { ["type": "http", "url": "\(protocole)/api"] }

    func testLAdresseEntiereEtTousLesEntetesDUneRequeteSeLisent() throws {
        let m = try manifeste(Self.wasm, avecRequetes: true)
        for r in [PlanApprobationPlugin.lectures(m).last, PlanApprobationPlugin.commandes(m).last] {
            let requete = try XCTUnwrap(r?.requete)
            XCTAssertTrue(requete.contains("aaa?fin=1\n"), "la fin d'une longue adresse est coupée")
            XCTAssertTrue(requete.contains("X-HTTP-Method-Override: DELETE"), "un en-tête sans jeton reste caché : \(requete.suffix(120))")
            XCTAssertEqual(r?.contenu, #"{"a":1}"#)
        }
        XCTAssertTrue(PlanApprobationPlugin.entetesDuTransport(m).joined().contains("X-HTTP-Method-Override: DELETE"))
        // L'adresse d'une source HTTP non plus n'est pas coupée.
        let longue = "https://exemple.fr/" + String(repeating: "b", count: 1_500) + "?fin=1"
        XCTAssertTrue(PlanApprobationPlugin.lancement(.http(url: longue), relecture: 60).joined().contains("bbb?fin=1"))
    }

    /// Un champ laissé vide envoie le défaut du manifeste : l'accord le dit, pour chaque requête qui le cite, et pour elle seule.
    func testLeDefautDesReglagesCitesSeLit() throws {
        let m = try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: [
            "schema": 2, "id": "maison", "nom": "Maison", "version": "1.0.0", "composant": "stat", "formes": ["small"],
            "transport": ["type": "http", "url": "http://nas.local/{reglage.ville}"],
            "reglages": [["cle": "ville", "type": "texte", "libelle": "Ville", "defaut": "Paris"], ["cle": "appareil", "type": "texte", "libelle": "Appareil", "defaut": "switch.portail"],
                         ["cle": "autre", "type": "texte", "libelle": "Autre", "defaut": "x"]],
            "commandes": [["id": "agir", "libelle": "Agir", "methode": "POST", "url": "http://nas.local/x", "corps": ["entity_id": "{reglage.appareil}"]]],
        ] as [String: Any]))
        XCTAssertEqual(PlanApprobationPlugin.commandes(m).last?.defauts, ["Si tu laisses « Appareil » vide, c'est \"switch.portail\" qui part."])
        XCTAssertEqual(PlanApprobationPlugin.entetesDuTransport(m), ["Si tu laisses « Ville » vide, c'est \"Paris\" qui part."])
    }

    func testUnModuleQuiLitEnPOSTNEstPasDitEnGETSeulement() {
        let seul = PlanApprobationPlugin.lancement(.wasm(module: "m.wasm", hotes: ["a.fr"]), relecture: 60)[2]
        XCTAssertTrue(seul.contains("(GET,"), seul)
        let avec = PlanApprobationPlugin.lancement(.wasm(module: "m.wasm", hotes: ["a.fr"]), relecture: 60, lecturesDeclarees: true)[2]
        XCTAssertFalse(avec.contains("(GET,"), avec)
        XCTAssertTrue(avec.contains("les lectures écrites plus bas"), avec)
    }

    func testLAccordDitQuandLeJetonPeutPartirSansChiffrement() throws {
        let attention = { (m: ManifestePlugin) in PlanApprobationPlugin.jetons(m).filter { $0.contains("sans chiffrement") } }
        XCTAssertEqual(attention(try manifeste(Self.http("{reglage.serveur.origine}"))).count, 1)
        XCTAssertEqual(attention(try manifeste(Self.http("https://{reglage.serveur}"))).count, 0)
        XCTAssertEqual(attention(try manifeste(Self.http("https://{reglage.serveur}"), securise: false)).count, 1, "l'écoute en ws")
        XCTAssertEqual(attention(try manifeste(Self.http("https://{reglage.serveur}"), securise: true)).count, 0)
        XCTAssertEqual(attention(try manifeste(Self.http("{reglage.serveur.origine}"), securise: false)).count, 1, "dit une seule fois")
    }

    func testLeFormulaireDitQuandLeJetonPartiraSansChiffrement() throws {
        func enClair(_ m: ManifestePlugin, _ tape: String) -> Bool {
            let b = BrouillonExemplaire(plugin: "maison", saisies: ["serveur": tape])
            return PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: b, poses: []).first?.enClair != nil
        }
        let origine = try manifeste(Self.http("{reglage.serveur.origine}"))
        for (tape, attendu) in [("nas.local:8123", true), ("10.1.2.3", true), ("http://ha.exemple.fr", true), (" 10.0.0.2 ", true),
                                ("ha.exemple.fr", false), ("https://nas.local:8123", false), ("", false), ("pas une adresse", false)] {
            XCTAssertEqual(enClair(origine, tape), attendu, "« \(tape) »")
        }
        XCTAssertTrue(enClair(try manifeste(Self.http("http://{reglage.serveur}")), "ha.exemple.fr"), "le plugin écrit http:// lui-même")
        XCTAssertFalse(enClair(try manifeste(Self.http("https://{reglage.serveur}")), "nas.local"))
        XCTAssertTrue(enClair(try manifeste(Self.http("https://{reglage.serveur}"), securise: false), "nas.local"), "l'écoute part en ws")
    }
}
