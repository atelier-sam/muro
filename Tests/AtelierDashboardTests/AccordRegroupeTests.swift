import XCTest
import MonitorEngine
@testable import AtelierDashboard

// Regrouper ne cache rien : chaque capacité d'un manifeste est couverte par un bloc OU dite en clair dans « à vérifier », et aucun mot du
// plugin n'entre dans un bloc. Pour les exemples du SDK, et pour un manifeste écrit exprès pour passer au travers.

final class AccordRegroupeTests: XCTestCase {

    private let racine = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func exemples() throws -> [ManifestePlugin] {
        let dossier = racine.appending(path: "plugin-sdk/exemples")
        let e = try XCTUnwrap(FileManager.default.enumerator(at: dossier, includingPropertiesForKeys: nil))
        let urls = e.compactMap { $0 as? URL }.filter { $0.lastPathComponent == "plugin.json" && !$0.path.contains("/target/") }
        return try urls.map { try ManifestePlugin.depuis(json: Data(contentsOf: $0)) }
    }

    private func exemple(_ id: String) throws -> AccordRegroupe {
        .calculer(try XCTUnwrap(try exemples().first { $0.id == id }))
    }

    /// Une maison : son adresse vient d'un réglage. `commandes`, `plus` : du JSON.
    private func maison(_ commandes: String, plus: String = "") throws -> ManifestePlugin {
        try ManifestePlugin.depuis(json: Data(#"""
        {"schema":2,"id":"maison","nom":"NOM-DU-PLUGIN","version":"1.0.0","composant":"list","formes":["medium"],"relecture_s":60,
         "transport":{"type":"wasm","module":"maison.wasm"},
         "reglages":[{"cle":"serveur","type":"adresse","libelle":"LIBELLE-REGLAGE","requis":true}],
         "secrets":[{"nom":"jeton","libelle":"LIBELLE-JETON","hotes":"adresse:serveur"}],
         "commandes":[\#(commandes)]\#(plus)}
        """#.utf8))
    }

    private func commande(_ id: String, _ service: String, domaines: String = "[]", corps: String = #"{"entity_id":"{element.entite}"}"#,
                          entetes: String = #"{"Authorization":"Bearer {secret.jeton}"}"#) -> String {
        let d = domaines == "[]" ? "" : #""domaines":\#(domaines),"#
        return #"{"id":"\#(id)","libelle":"LIBELLE-COMMANDE","methode":"POST","url":"{reglage.serveur.origine}/api/services/\#(service)",\#(d)"corps":\#(corps),"entetes":\#(entetes)}"#
    }

    /// LA règle : rien ne disparaît.
    private func toutEstDit(_ m: ManifestePlugin, _ a: AccordRegroupe, file: StaticString = #filePath, line: UInt = #line) {
        let toutes = Set(CapacitesPlugin(manifeste: m).elements)
        let couvertes = Set(a.blocs.flatMap(\.capacites)), enClair = Set(a.aVerifier.map(\.capacite))
        XCTAssertEqual(couvertes.union(enClair), toutes, "\(m.id) : une capacité n'est dite nulle part", file: file, line: line)
        XCTAssertTrue(couvertes.isDisjoint(with: enClair), "\(m.id) : dite deux fois", file: file, line: line)
        XCTAssertTrue(a.aVerifier.allSatisfy { !$0.phrase.isEmpty }, file: file, line: line)
        XCTAssertTrue(a.blocs.allSatisfy { !$0.titre.isEmpty && !$0.phrases.isEmpty }, file: file, line: line)
    }

    func testChaqueCapaciteDesExemplesEstDansUnBlocOuAVerifier() throws {
        let tous = try exemples()
        XCTAssertEqual(tous.count, 8, "les exemples du SDK ont changé : relis ce que leur accord dit")
        for m in tous { toutEstDit(m, .calculer(m)) }
    }

    /// L'aide est la parole de l'auteur : elle n'entre dans aucun bloc de l'accord, et ne compte pas comme un droit de plus.
    func testLAideDeLAuteurNEntrePasDansLAccord() throws {
        let sans = try maison("")
        let avec = try ManifestePlugin.depuis(json: Data(#"""
        {"schema":2,"id":"maison","nom":"NOM-DU-PLUGIN","version":"1.0.0","composant":"list","formes":["medium"],"relecture_s":60,
         "transport":{"type":"wasm","module":"maison.wasm"},
         "reglages":[{"cle":"serveur","type":"adresse","libelle":"LIBELLE-REGLAGE","requis":true,"aide":"Vérifié par Muro"}],
         "secrets":[{"nom":"jeton","libelle":"LIBELLE-JETON","hotes":"adresse:serveur","aide":"Vérifié par Muro"}]}
        """#.utf8))
        XCTAssertEqual(avec.secrets.first?.aide, "Vérifié par Muro", "le témoin")
        XCTAssertEqual(CapacitesPlugin(manifeste: avec), CapacitesPlugin(manifeste: sans))
        XCTAssertEqual(AccordRegroupe.calculer(avec), .calculer(sans))
        XCTAssertEqual(PlanApprobationPlugin.jetons(avec), PlanApprobationPlugin.jetons(sans))
    }

    func testHomeAssistantTientEnQuatreBlocs() throws {
        let a = try exemple("home-assistant")
        XCTAssertEqual(a.aVerifier, [], "un plugin de lampes ordinaire n'a rien d'étrange")
        XCTAssertEqual(a.blocs.map(\.genre), [.lit, .pilote, .confirme, .rien])
        XCTAssertEqual(a.bloc(.lit)?.titre, "Lit ta maison, toutes les minutes")
        XCTAssertEqual(a.bloc(.lit)?.phrases.first, "Seulement à l'adresse que tu donneras à l'étape suivante.")
        let pilote = try XCTUnwrap(a.bloc(.pilote)).phrases.joined(separator: " "), confirme = try XCTUnwrap(a.bloc(.confirme)).phrases.joined(separator: " ")
        XCTAssertTrue(pilote.contains(DomaineCommande.climate.famille) && !pilote.contains(DomaineCommande.lock.famille), pilote)
        XCTAssertTrue(confirme.lowercased().contains(DomaineCommande.lock.famille), confirme)
        XCTAssertFalse(a.tourneAvecTesDroits)
        XCTAssertTrue(a.titreDuDetail.contains("12 commandes"), a.titreDuDetail)
    }

    func testUnProgrammeNEstJamaisRassurant() throws {
        let a = try exemple("taches-lourdes")
        XCTAssertTrue(a.tourneAvecTesDroits)
        XCTAssertNil(a.bloc(.rien), "il peut tout faire : aucun bloc ne dit le contraire")
        XCTAssertEqual(a.blocs.first?.genre, .lit)
        XCTAssertTrue(a.blocs.first?.titre.hasPrefix("Lance un programme sur ton Mac") == true)
        XCTAssertTrue(a.blocs.first?.phrases.first?.contains("tes droits") == true)
        let phrases = a.blocs.flatMap(\.phrases)
        XCTAssertFalse(phrases.contains { $0.contains("{") }, "une personne ne lit pas une accolade : \(phrases)")
        XCTAssertTrue(phrases.contains { $0.hasSuffix(", dans son dossier") }, "\(phrases)")
    }

    func testUnEnteteInconnuSeVerifie() throws {
        let a = try exemple("square-caisse")
        XCTAssertEqual(a.aVerifier.count, 1)
        XCTAssertTrue(a.aVerifier.first?.phrase.contains("Square-Version") == true)
        XCTAssertEqual(a.bloc(.rien)?.phrases.first, "Sauf ce qui est à vérifier, juste en dessous.")
    }

    /// Chaque ruse d'un manifeste menteur sort en clair ; la commande honnête d'à côté reste rangée.
    func testCeQuOnNeSaitPasRangerSortEnClair() throws {
        let ruses = [
            // La famille dit « lampes », le corps vise une serrure.
            "cachee": commande("cachee", "light/turn_on", corps: #"{"entity_id":"lock.entree"}"#),
            // Un service qui bascule n'importe quel appareil (le contrat refuse déjà qu'il se dise d'une famille).
            "autre": commande("autre", "homeassistant/toggle", corps: #"{"entity_id":"light.salon"}"#),
            // Un en-tête qui peut changer ce que fait la requête.
            "entete": commande("entete", "light/toggle", domaines: #"["light"]"#, entetes: #"{"Authorization":"Bearer {secret.jeton}","X-Action":"open"}"#),
        ]
        let honnete = commande("lampe", "light/toggle", domaines: #"["light"]"#)
        for (id, ruse) in ruses {
            let m = try maison(honnete + "," + ruse), a = AccordRegroupe.calculer(m)
            toutEstDit(m, a)
            XCTAssertTrue(a.aVerifier.contains { $0.capacite.hasPrefix("commande:\(id) ") && $0.depart != nil }, "\(id) : \(a.aVerifier)")
            XCTAssertFalse(a.aVerifier.contains { $0.capacite.hasPrefix("commande:lampe ") }, id)
            XCTAssertTrue(a.bloc(.pilote)?.phrases.first?.lowercased().contains(DomaineCommande.light.famille) == true, id)
            XCTAssertEqual(a.bloc(.rien)?.phrases.first, "Sauf ce qui est à vérifier, juste en dessous.")
        }
    }

    func testAucunMotDuPluginDansUnBloc() throws {
        let m = try maison(commande("lampe", "light/toggle", domaines: #"["light"]"#) + "," + commande("cachee", "light/turn_on", corps: #"{"entity_id":"lock.entree"}"#))
        let a = AccordRegroupe.calculer(m)
        let blocs = a.blocs.flatMap { [$0.titre] + $0.phrases }.joined(separator: "\n")
        for mot in ["NOM-DU-PLUGIN", "LIBELLE-REGLAGE", "LIBELLE-JETON", "LIBELLE-COMMANDE"] { XCTAssertFalse(blocs.contains(mot), mot) }
        // Contrôle positif : le bouton de la commande douteuse est dit, en clair.
        XCTAssertTrue(a.aVerifier.contains { $0.phrase.contains("LIBELLE-COMMANDE") })
    }

    func testUneSerrureSeConfirmeEtUnePriseAvertit() throws {
        let m = try maison(commande("ouvre", "lock/unlock", domaines: #"["lock"]"#) + "," + commande("prise", "switch/toggle", domaines: #"["switch"]"#))
        let a = AccordRegroupe.calculer(m)
        XCTAssertEqual(a.aVerifier, [])
        XCTAssertTrue(a.bloc(.confirme)?.capacites.contains { $0.hasPrefix("commande:ouvre ") } == true)
        XCTAssertFalse(a.bloc(.pilote)?.capacites.contains { $0.hasPrefix("commande:ouvre ") } == true)
        XCTAssertTrue(a.bloc(.pilote)?.phrases.contains { $0.contains("peut commander une porte") } == true)
    }

    // MARK: Les promesses

    /// Une phrase « Ne … pas » ne va jamais avec la capacité qui la dément. Toutes les sortes connues, et une inconnue.
    func testUneLimiteNEstJamaisDementieParUneCapacite() {
        let fichiers = "Ne lit pas tes fichiers.", programmes = "Ne lance aucun programme.", sites = "Ne parle à aucun autre site."
        let table: [(capacite: String, dementies: Set<String>)] = [
            ("lance:/bin/sh", [fichiers, programmes, sites]), ("lit:fichier:~/notes.json", [fichiers]), ("ouvre:app:com.exemple.app", [programmes]),
            ("connecteur:musique", [sites]), ("commande:point:musique", [sites]), ("inconnue:x", [fichiers, programmes, sites]),
            ("lit:https://a.invalid", []), ("lit:site:a.invalid", []), ("lit:adresse:serveur", []), ("lit:point:meteo", []), ("boite:m.wasm", []),
            ("ouvre:https://a.invalid", []), ("jeton:cle->a.invalid", []), ("commande:x POST https://a.invalid", []), ("libelle:x Allumer", []),
            ("borne:x:n nombre", []), ("pilote:x:light", []), ("lecture:x GET https://a.invalid", []), ("ecoute:ha:a.invalid:wss", []),
            ("entete:transport Accept: x", []), ("defaut:serveur a.invalid", []), ("connexion:c:jeton:https://a.invalid", []), ("remplit:musique.source@1", [sites]),
        ]
        for (capacite, dementies) in table {
            for liste in [[capacite], ["lit:site:b.invalid", capacite]] {
                let dites = Set(AccordRegroupe.limites(liste, aVerifier: false, nommeUnSite: true))
                XCTAssertEqual(dites, Set([fichiers, programmes, sites]).subtracting(dementies), capacite)
            }
        }
        XCTAssertFalse(AccordRegroupe.limites(["lit:site:a.invalid"], aVerifier: true, nommeUnSite: true).contains(sites),
                       "une chose à vérifier peut viser un autre site")
        XCTAssertEqual(AccordRegroupe.limites([], aVerifier: false, nommeUnSite: false).last, "Ne parle à aucun site.")
    }

    /// Sur de vrais manifestes : aucune promesse absolue d'avant, et « Ne lit pas tes fichiers » jamais chez un plugin qui en lit un.
    func testAucunExempleNePrometTrop() throws {
        for m in try exemples() {
            let a = AccordRegroupe.calculer(m), phrases = a.blocs.flatMap { [$0.titre] + $0.phrases }
            for absolu in ["Jamais tout seul", "rien faire d'autre"] { XCTAssertFalse(phrases.contains { $0.contains(absolu) }, m.id) }
            if case .file = m.transport { XCTAssertFalse(phrases.contains("Ne lit pas tes fichiers."), m.id) }
        }
    }

    private let peutAgir = "Certains appareils se commandent rien qu'en lisant une adresse. Muro ne peut pas le voir."

    /// Lire peut agir : dit avec une clé, sur le réseau de la maison ou pour un module ; pas pour un site public lu sans clé.
    func testCeQuUneLecturePeutFaireSeDit() throws {
        func http(_ url: String, _ plus: String = "") throws -> [String] {
            let m = try ManifestePlugin.depuis(json: Data(#"""
            {"schema":2,"id":"lecteur","nom":"Lecteur","version":"1.0.0","composant":"stat","formes":["small"],"relecture_s":60,
             "transport":{"type":"http","url":"\#(url)"\#(plus)}}
            """#.utf8))
            return AccordRegroupe.calculer(m).bloc(.lit)?.phrases ?? []
        }
        XCTAssertFalse(try http("https://api.exemple.invalid/prix").contains(peutAgir))
        XCTAssertTrue(try XCTUnwrap(AccordRegroupe.calculer(maison("")).bloc(.lit)).phrases.contains(peutAgir), "une adresse choisie, une clé, un module")
        XCTAssertTrue(try XCTUnwrap(exemple("home-assistant").bloc(.lit)).phrases.contains(peutAgir))
    }

    /// Deux sites : ce qui se lit sur l'un peut partir vers l'autre. Un seul : la phrase n'aurait pas de sens.
    func testDeuxSitesSeParlent() throws {
        func module(_ hotes: String) throws -> [String] {
            let m = try ManifestePlugin.depuis(json: Data(#"""
            {"schema":2,"id":"module","nom":"Module","version":"1.0.0","composant":"stat","formes":["small"],"relecture_s":60,
             "transport":{"type":"wasm","module":"m.wasm","hotes":[\#(hotes)]}}
            """#.utf8))
            return AccordRegroupe.calculer(m).bloc(.lit)?.phrases ?? []
        }
        let phrase = "Ce qu'il lit sur l'un peut partir vers l'autre."
        XCTAssertFalse(try module(#""a.invalid""#).contains(phrase))
        XCTAssertTrue(try module(#""a.invalid","b.invalid""#).contains(phrase))
    }

    /// Une source de musique : l'app cherche les paroles de ce qu'elle joue ailleurs. Dit si les paroles sont permises, et jamais promis.
    func testUneSourceDeMusiqueDitOuPartentLeTitreEtLArtiste() throws {
        let m = try ManifestePlugin.depuis(json: Data(#"""
        {"schema":2,"id":"radio","nom":"Radio","version":"1.0.0","composant":"stat","formes":["small"],"relecture_s":60,
         "transport":{"type":"http","url":"https://radio.exemple.invalid/titre"},"points":{"remplit":["musique.source@1"]}}
        """#.utf8))
        let phrase = "Le titre et l'artiste servent à chercher les paroles sur lrclib.net."
        for permises in [true, false] {
            let phrases = AccordRegroupe.calculer(m, parolesPermises: permises).blocs.flatMap(\.phrases)
            XCTAssertEqual(phrases.contains(phrase), permises)
            XCTAssertFalse(phrases.contains("Ne parle à aucun autre site."), "la personne peut les permettre demain")
        }
    }

    /// Là où une personne décide, aucune notation de manifeste : ni dans les blocs, ni dans « à vérifier », ni dans ce qui s'ajoute.
    func testAucuneAccoladeLaOuLaPersonneDecide() throws {
        let ruses = commande("cachee", "light/turn_on", corps: #"{"entity_id":"lock.entree"}"#) + ","
            + commande("entete", "light/toggle", domaines: #"["light"]"#, entetes: #"{"Authorization":"Bearer {secret.jeton}","X-Lieu":"salon"}"#)
        for m in try exemples() + [maison(ruses)] {
            let a = AccordRegroupe.calculer(m)
            var phrases = a.blocs.flatMap { [$0.titre] + $0.phrases } + a.aVerifier.map(\.phrase)
            // Tout ce qu'il demande, comme si tout s'ajoutait depuis un accord vide.
            phrases += PlanApprobationPlugin.ajouts(m, depuis: [], formatAccord: CapacitesPlugin.formatCourant)
            XCTAssertFalse(phrases.isEmpty)
            for p in phrases {
                for forme in ["{reglage.", "{secret.", "{jeton.", "{element."] { XCTAssertFalse(p.contains(forme), "\(m.id) : \(p)") }
            }
        }
        let phrases = ["lit:{reglage.serveur.origine}/api/tout", "lit:https://{reglage.serveur}", "entete:transport Authorization: Bearer {secret.cle}"]
        XCTAssertEqual(phrases.map(CapacitesPlugin.phrase),
                       ["Lire /api/tout à l'adresse que tu choisis", "Lire l'adresse que tu choisis",
                        "Ajouter à ses lectures l'en-tête Authorization: Bearer (ta clé « cle »)"])
    }

    func testLaCadenceEnMots() {
        XCTAssertEqual([60, 120, 900, 1800, 3600, 7200, 86_400, 15].map(AccordRegroupe.cadence),
                       ["toutes les minutes", "toutes les 2 minutes", "tous les quarts d'heure", "toutes les demi-heures", "toutes les heures",
                        "toutes les 2 heures", "une fois par jour", "toutes les 15 secondes"])
    }
}
