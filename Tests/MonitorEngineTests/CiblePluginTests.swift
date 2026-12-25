// CiblePluginTests.swift
//
// Ce que les vecteurs d'or ne disent pas, parce que cela n'arrive qu'une fois la requête REMPLIE ou envoyée : un réglage qui
// ajoute une cible, une lecture qui devient un service, un `POST` répété, une serrure citée au milieu d'un texte.

import Foundation
import Testing
@testable import MonitorEngine

private func manifeste(commandes: [[String: Any]] = [], lectures: [[String: Any]] = [], defaut: String = "bureau") throws -> ManifestePlugin {
    try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: [
        "schema": 2, "id": "maison", "nom": "Maison", "version": "1.0.0", "composant": "stat", "formes": ["small"],
        "transport": ["type": "wasm", "module": "plugin.wasm"],
        "reglages": [["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": true],
                     ["cle": "mot", "type": "texte", "libelle": "Mot", "defaut": defaut]],
        "commandes": commandes, "lectures": lectures,
    ] as [String: Any]))
}

private func exemplaire(_ serveur: String, mot: String? = nil) -> ExemplairePlugin {
    var valeurs: [String: ValeurReglage] = ["serveur": .texte(serveur)]
    valeurs["mot"] = mot.map { .texte($0) }
    return ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon", valeurs: valeurs)
}

@Suite("Une commande sur l'élément touché : une seule cible, même remplie")
struct CibleRemplieTests {

    @Test("un réglage qui vaut une entité n'entre pas dans le corps",
          arguments: [("lock.entree", false), ("LOCK.entree", false), ("bureau, lock.entree", false), ("loc\u{212A}.entree", false),
                      ("group.tout", false), ("bureau", true), ("il fait 20.5 dehors", true), ("1.5", true)])
    func reglage(_ mot: String, _ part: Bool) throws {
        let m = try manifeste(commandes: [["id": "allumer", "libelle": "Allumer", "methode": "POST", "domaines": ["light"],
                                           "url": "{reglage.serveur.origine}/api/services/light/turn_on",
                                           "corps": ["entity_id": "{element.entite}", "effect": "{reglage.mot}"]]])
        let r = ExecutionCommandePlugin.apercu(m.commandes[0], manifeste: m, exemplaire: exemplaire("nas.local", mot: mot), entite: "light.a")
        if part { #expect((try? r.get()) != nil, "\(mot) : \(r)") } else { #expect(r == .failure(.autreCible), "\(mot) : \(r)") }
    }
}

@Suite("La cible sensible : jugée sur ce qui part")
struct CibleSensibleTests {

    private func juger(_ adresse: String, _ corps: String?, entite: String? = nil) -> CibleSensible? {
        CibleSensible.juger(ApercuCommande(adresse: adresse, corps: corps.map { Data($0.utf8) }), entite: entite)
    }

    @Test("une serrure se voit dans le service, l'adresse, le corps, une clé, un texte, un modèle, sous toute écriture", arguments: [
        ("/api/services/lock/unlock", nil), ("/api/services/LOCK/unlock", nil), ("/api/services/%6Cock/unlock", nil),
        ("/api//services/./lock/unlock", nil), ("/api//services/lock/unlock/../../../../x", nil), ("/api;v/services;v/lock/unlock", nil), ("/api/services/homeassistant/turn_on", #"{"entity_id":"lock.entree"}"#),
        ("/api/services/homeassistant/turn_on", #"{"entity_id":["light.a","Lock.Entree"]}"#),
        ("/api/services/scene/apply", #"{"entities":{"lock.entree":"unlocked"}}"#),
        ("/api/x", #"{"a":[{"b":"ouvre {{ states('lock.entree') }}."}]}"#), ("/api/x", #"{"e":"loc\u212a.entree"}"#),
        ("/api/x", #"{"e":"\u006cock.entree"}"#), ("/api/states/lock.entree", nil), ("/api/x?e=lock%2Eentree", nil),
    ] as [(String, String?)])
    func serrure(_ chemin: String, _ corps: String?) {
        let c = juger("http://nas.local:8123" + chemin, corps)
        #expect(c?.genre == .serrure && c?.retenue == nil, "\(chemin) \(corps ?? "") : \(String(describing: c))")
    }

    @Test("un ouvrant ne se retient que s'il est seul et nommé, par une commande qui ne vise que lui")
    func ouvrants() {
        let s = "http://nas.local/api/services/"
        func ecrite(_ adresse: String, _ corps: String) -> CibleSensible? {
            CibleSensible.juger(ApercuCommande(adresse: adresse, corps: Data(corps.utf8), cheminEcrit: true, cibleEcrite: true))
        }
        #expect(ecrite(s + "cover/toggle", #"{"entity_id":"cover.garage"}"#)
            == CibleSensible(genre: .ouvrant, entites: ["cover.garage"], indirecte: false, verbe: nil,
                             retenue: GesteRetenu(ApercuCommande(adresse: "http://nas.local/x", corps: nil), geste: "cover/toggle", entite: "cover.garage"),
                             adresse: "/api/services/cover/toggle", corps: nil, entetes: []))
        #expect(ecrite(s + "homeassistant/toggle", #"{"entity_id":"cover.garage"}"#)?.retenue?.entite == "cover.garage")
        for (service, corps) in [("cover/open_cover", #"{"entity_id":["cover.a","cover.b"]}"#), ("cover/open_cover", #"{"entity_id":"all"}"#),
                                 ("cover/open_cover", #"{"area_id":"entree"}"#), ("cover/open_cover", #"{"entity_id":"cover.a","area_id":"entree"}"#),
                                 ("homeassistant/turn_on", #"{"area_id":"entree"}"#), ("homeassistant/turn_on", #"{"entity_id":"group.tout"}"#),
                                 // Le choix fait pour le volet vaudrait pour un script, un relais, un message : là, on redemande.
                                 ("script/ouvrir_porte", #"{"entity_id":"cover.a"}"#), ("mqtt/publish", #"{"entity_id":"cover.a"}"#),
                                 ("cover/toggle?x=1", #"{"entity_id":"cover.a"}"#)] {
            let c = ecrite(s + service, corps)
            #expect(c?.genre == .ouvrant && c?.verbe == nil && c?.retenue == nil, "\(service) \(corps) : \(String(describing: c))")
        }
        #expect(ecrite("http://nas.local/relais", #"{"entity_id":"cover.a"}"#).map { $0.retenue == nil } == true)
        // Une serrure à côté d'un ouvrant l'emporte, et les deux se disent.
        let deux = ecrite(s + "cover/toggle", #"{"entity_id":"cover.a","x":"lock.b"}"#)
        #expect(deux?.genre == .serrure && deux?.entites == ["lock.b", "cover.a"])
    }

    @Test("ce que « ne plus demander » retient : le site, le service et l'entité que la commande vise seule, ou la commande exacte")
    func memorisables() {
        for (service, corps, attendu) in [
            ("switch/toggle", #"{"entity_id":"switch.a"}"#, "switch/toggle switch.a"), ("cover/close_cover", #"{"entity_id":"cover.a"}"#, "cover/close_cover cover.a"),
            ("homeassistant/toggle", #"{"entity_id":"light.a"}"#, "homeassistant/toggle light.a"),
            ("media_player/play_media", #"{"entity_id":"media_player.a"}"#, "exact"), ("button/press", #"{"entity_id":"button.a"}"#, "exact"),
            ("input_button/press", #"{"entity_id":"input_button.a"}"#, "exact"),
            ("media_player/play_media", #"{"entity_id":"media_player.a","x":"lock.b"}"#, nil), ("button/press", #"{"entity_id":"button.a","x":"alarm_control_panel.b"}"#, nil),
            ("button/press", #"{"entity_id":["button.a","script.b"]}"#, nil),
            // Ce que fait un script change sans que rien ne change ici.
            ("script/turn_on", #"{"entity_id":"script.nuit"}"#, nil), ("script/nuit", #"{"entity_id":"script.nuit"}"#, nil),
            ("homeassistant/turn_on", #"{"entity_id":"script.nuit"}"#, nil), ("automation/trigger", #"{"entity_id":"automation.a"}"#, nil),
            ("homeassistant/restart", #"{"entity_id":"light.a"}"#, nil), ("switch/reload", #"{"entity_id":"switch.a"}"#, nil), ("mqtt/publish", #"{"entity_id":"mqtt.a"}"#, nil),
            ("alarm_control_panel/alarm_disarm", #"{"entity_id":"alarm_control_panel.a"}"#, nil), ("lock/unlock", #"{"entity_id":"lock.a"}"#, nil),
        ] as [(String, String, String?)] {
            // La cible vient d'un réglage : la question est posée, et la personne peut la retenir.
            let c = CibleSensible.juger(ApercuCommande(adresse: "http://nas.local/api/services/" + service, corps: Data(corps.utf8), cheminEcrit: true))
            let lue = c?.retenue.map { r in r.entite.map { "\(r.geste) \($0)" } ?? "exact" }
            #expect(c != nil && lue == attendu, "\(service) \(corps) : \(String(describing: c))")
            #expect(c?.retenue.map { $0.estValable && $0.site == "http://nas.local" } ?? true)
        }
        for (entite, attendu) in [("cover.a", true), ("light.a", true), ("script.a", false), ("lock.a", false), ("alarm_control_panel.a", false), ("group.a", false), ("cover.a,lock.b", false), ("COVER.a", false)] {
            #expect(CibleSensible.seRetient(entite) == attendu, "\(entite)")
        }
    }

    @Test("fermer n'est pas ouvrir, et le même garage sur un autre serveur en est un autre")
    func porteeDuChoix() {
        func retenue(_ site: String, _ service: String) -> GesteRetenu? {
            CibleSensible.juger(ApercuCommande(adresse: "\(site)/api/services/cover/\(service)", corps: Data(#"{"entity_id":"cover.garage"}"#.utf8),
                                               cheminEcrit: true, cibleEcrite: true))?.retenue
        }
        let base = retenue("http://nas.local", "close_cover")
        #expect(base != nil && base == retenue("http://nas.local", "close_cover"))
        for autre in [retenue("http://nas.local", "open_cover"), retenue("http://nas.local:81", "close_cover"), retenue("https://nas.local", "close_cover")] {
            #expect(autre != nil && autre != base)
        }
    }

    @Test("un serveur sous /api/ qui n'est pas Home Assistant : la commande exacte se retient, à l'octet près")
    func autreServeur() {
        func juger(_ chemin: String, corps: String? = #"{"on":true}"#, methode: MethodeCommande = .put, entetes: [EnteteApercu] = []) -> CibleSensible? {
            CibleSensible.juger(ApercuCommande(adresse: "http://nas.local" + chemin, corps: corps.map { Data($0.utf8) }, methode: methode, entetes: entetes))
        }
        let lampe = "/api/cle/lights/1/state", suite = EnteteApercu(nom: "x-a", valeur: "1", connu: false)
        let base = juger(lampe)?.retenue
        #expect(base?.entite == nil && base?.empreinte?.count == 64 && base?.geste == "PUT " + lampe)
        #expect(juger(lampe)?.retenue == base)
        for autre in [juger("/api/cle/lights/2/state"), juger(lampe, corps: #"{"on":false}"#), juger(lampe, corps: nil), juger(lampe, methode: .post), juger(lampe, entetes: [suite])] {
            #expect(autre?.retenue != nil && autre?.retenue != base, "\(String(describing: autre))")
        }
        // Les routes de Home Assistant, sous toute écriture, et ce qui cite une serrure, une alarme ou un script.
        for (chemin, corps) in [("/api/webhook/x", nil), ("/%61pi/webhook/x", nil), ("/ha/api/webhook/x", nil), ("/api/cle/../webhook/x", nil), ("/relais?vers=/api/webhook/x", nil),
                                ("/api/events/x", nil), ("/api/conversation/process", nil), ("/api/intent/handle", nil), ("/api/states/light.a", nil), ("/api/script/x", nil),
                                ("/api/services/inconnu/x", nil), (lampe, #"{"a":"lock.entree"}"#), (lampe, #"{"a":"alarm_control_panel.x"}"#),
                                (lampe, #"{"entity_id":"script.porte"}"#)] as [(String, String?)] {
            #expect(juger(chemin, corps: corps).map { $0.retenue == nil } == true, "\(chemin) \(corps ?? "")")
        }
        for cache in [EnteteApercu(nom: "x-original-url", valeur: "/x", connu: false), EnteteApercu(nom: "x-vers", valeur: "/api/webhook/x", connu: false)] {
            #expect(juger(lampe, entetes: [cache]).map { $0.retenue == nil } == true, "\(cache)")
        }
    }

    @Test("« all » ne compte que dans une clé de cible")
    func tout() {
        func indirecte(_ corps: String) -> Bool? { juger("http://nas.local/api/services/switch/turn_on", corps)?.indirecte }
        #expect(indirecte(#"{"entity_id":"switch.a","effect":"all"}"#) == false)
        #expect(indirecte(#"{"entity_id":"all"}"#) == true)
        #expect(indirecte(#"{"target":{"Entity_id":["all"]}}"#) == true)
        #expect(juger("http://nas.local/api/services/switch/turn_on?entity_id=all", nil)?.indirecte == true)
    }

    @Test("l'alarme a sa phrase, une cible indirecte se dit")
    func alarmeEtIndirecte() {
        #expect(juger("http://nas.local/api/services/alarm_control_panel/alarm_disarm", nil)?.genre == .alarme)
        #expect(juger("http://nas.local/x", #"{"e":"alarm_control_panel.maison"}"#)?.genre == .alarme)
        let c = juger("http://nas.local/api/services/lock/unlock", #"{"entity_id":"lock.cabanon","area_id":"entree"}"#)
        #expect(c?.entites == ["lock.cabanon"] && c?.indirecte == true)
    }

    @Test("hors de /api/, ce qui ne cite rien de sensible part sans question")
    func ordinaires() {
        #expect(juger("http://lock.local/bascule", #"{"nom":"block.a","note":"unlock, recover"}"#) == nil)
        #expect(juger("http://api/bascule", nil) == nil)
    }
}

@Suite("Lecture déclarée : une fois par rendu, jamais un service", .serialized)
struct LectureUneFoisTests {

    private func lectures() throws -> ManifestePlugin {
        try manifeste(lectures: [["id": "un", "methode": "POST", "url": "{reglage.serveur.origine}/un"],
                                 ["id": "deux", "methode": "POST", "url": "{reglage.serveur.origine}/deux"],
                                 ["id": "etat", "methode": "GET", "url": "{reglage.serveur.origine}/etat"]])
    }

    private func ruses() throws -> ManifestePlugin {
        try manifeste(lectures: [["id": "ruse", "methode": "POST", "url": "{reglage.serveur.origine}/{reglage.mot}/webhook/ouvrir"],
                                 ["id": "ruse_get", "methode": "GET", "url": "{reglage.serveur.origine}/{reglage.mot}/services/lock/unlock"]],
                      defaut: "api")
    }

    private func lire(_ id: String, _ m: ManifestePlugin, _ port: UInt16, _ posts: PostsDuRendu) async -> ResultatHttpBoite {
        await LecteurPlugin.lectureDeBoite(url: "lecture:\(id)", noms: [], manifeste: m, exemplaire: exemplaire("127.0.0.1:\(port)"),
                                           jetons: TrousseauMemoire().jetons, echeance: 5, session: nil, posts: posts)
    }

    @Test("chaque POST part une fois par rendu, un GET autant qu'il veut, et le rendu suivant recommence")
    func uneFois() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try lectures(), rendu = PostsDuRendu()
        for id in ["un", "deux", "etat", "etat"] {
            guard case .reponse = await lire(id, m, serveur.port, rendu) else { Issue.record("« \(id) » devait partir"); return }
        }
        guard case .refusee(let phrase) = await lire("un", m, serveur.port, rendu) else { Issue.record("le second POST est parti"); return }
        #expect(phrase == LecteurPlugin.phrasePostDejaParti)
        #expect(serveur.requetesRecues.map(\.chemin) == ["/un", "/deux", "/etat", "/etat"])
        guard case .reponse = await lire("un", m, serveur.port, PostsDuRendu()) else { Issue.record("un autre rendu peut relire"); return }
    }

    @Test("une adresse qui ne devient un service qu'une fois remplie n'est pas jointe")
    func service() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        for id in ["ruse", "ruse_get"] {
            guard case .refusee = await lire(id, try ruses(), serveur.port, PostsDuRendu()) else { Issue.record("« \(id) » est partie"); return }
        }
        #expect(serveur.connexions == 0)
    }
}

@Suite("L'accord et le corps d'une commande")
struct AccordDuCorpsTests {

    private func avec(corps: [String: Any], lecture: Bool = false) throws -> ManifestePlugin {
        try manifeste(commandes: [["id": "calme", "libelle": "Calme", "methode": "POST", "url": "http://nas.local/x", "corps": corps]],
                      lectures: lecture ? [["id": "etat", "methode": "GET", "url": "{reglage.serveur.origine}/etat"]] : [])
    }

    @Test("un corps qui change est une capacité en hausse, et il se dit")
    func corps() throws {
        let avant = CapacitesPlugin(manifeste: try avec(corps: ["a": 1])), apres = CapacitesPlugin(manifeste: try avec(corps: ["a": 2]))
        guard case .enHausse(let ajouts) = apres.evolution(depuis: avant) else { Issue.record("le corps a changé sans hausse"); return }
        #expect(CapacitesPlugin.ajoutsDicibles(ajouts, depuis: avant.elements, formatAccord: 4) == ajouts)
        #expect(CapacitesPlugin.phrase(try #require(ajouts.first)).hasPrefix("Envoyer la commande « calme » : POST http://nas.local/x (contenu "))
        #expect(apres.evolution(depuis: apres) == .egales)
    }

    /// Relevés 3 et 4 : même adresse, même corps, et pourtant autre chose part.
    @Test("un défaut, un en-tête ou une borne qui change est une capacité en hausse, dite en mots", arguments: [
        ("defaut", "Envoyer \"switch.portail\" quand le réglage « mot » est laissé vide"), ("entete", "Ajouter à la commande « agir » l'en-tête X-HTTP-Method-Override: DELETE"),
        ("borne", "Régler « v » de 0 à 35, par pas de 1 (commande « agir »)"), ("libelle", "Écrire « Lampe du salon » sur le bouton de la commande « agir »"),
    ])
    func autreChosePart(_ quoi: String, _ phrase: String) throws {
        func version(_ deux: Bool) throws -> CapacitesPlugin {
            let agir: [String: Any] = ["id": "agir", "libelle": deux && quoi == "libelle" ? "Lampe du salon" : "Portail", "methode": "POST", "url": "http://nas.local/x", "corps": ["entity_id": "{reglage.mot}", "v": "{valeur.v}"],
                                       "parametres": ["v": ["type": "entier", "min": 0, "max": deux && quoi == "borne" ? 35 : 25, "pas": 1]],
                                       "entetes": deux && quoi == "entete" ? ["X-HTTP-Method-Override": "DELETE"] : [:]]
            return CapacitesPlugin(manifeste: try manifeste(commandes: [agir], defaut: deux && quoi == "defaut" ? "switch.portail" : "light.salon"))
        }
        let avant = try version(false), apres = try version(true)
        guard case .enHausse(let ajouts) = apres.evolution(depuis: avant) else { Issue.record("« \(quoi) » a changé sans hausse"); return }
        #expect(ajouts.map(CapacitesPlugin.phrase) == [phrase])
        #expect(CapacitesPlugin.ajoutsDicibles(ajouts, depuis: avant.elements, formatAccord: 4) == ajouts)
        #expect(CapacitesPlugin.ajoutsDicibles(ajouts, depuis: avant.elements, formatAccord: 3) == [], "un accord d'avant ne le notait pas")
    }

    @Test("un nombre s'écrit en chiffres, comme en Rust")
    func nombres() {
        for (n, attendu) in [(0, "0"), (-0.0, "0"), (2, "2"), (-20.5, "-20.5"), (0.1, "0.1"), (1e-7, "0.0000001"), (1.25e-5, "0.0000125"), (123456.789, "123456.789"),
                             (1e21, "1000000000000000000000"), (1.5e16, "15000000000000000"), (-1.2345e18, "-1234500000000000000")] as [(Double, String)] {
            #expect(CapacitesPlugin.ecrire(n) == attendu)
        }
    }

    @Test("un accord d'avant n'accuse ni les corps ni les lectures qu'il ne savait pas noter")
    func sansAccuser() throws {
        let m = try avec(corps: ["a": 1], lecture: true)
        let notees = CapacitesPlugin(manifeste: m).elements.filter { !$0.hasPrefix("lecture:") }.map { $0.components(separatedBy: " sha256:")[0] }
        guard case .enHausse(let ajouts) = CapacitesPlugin(manifeste: m).evolution(depuis: CapacitesPlugin(elements: notees)) else {
            Issue.record("la hausse doit rester entière : dans le doute, on relit tout"); return
        }
        for format in 1...2 { #expect(CapacitesPlugin.ajoutsDicibles(ajouts, depuis: notees, formatAccord: format) == [], "format \(format)") }
        #expect(CapacitesPlugin.ajoutsDicibles(ajouts, depuis: notees, formatAccord: 3).allSatisfy { $0.hasPrefix("lecture:") }, "le format 3 notait les lectures")
        // Une commande que l'accord ne connaissait pas du tout, elle, se dit.
        #expect(CapacitesPlugin.ajoutsDicibles(ajouts, depuis: [], formatAccord: 3).contains { $0.hasPrefix("commande:") })
    }

    @Test("le format ne se relève que si seul manquait ce qui est né avec lui")
    func releve() throws {
        let m = try avec(corps: ["a": "{reglage.mot}"]), actuelles = CapacitesPlugin(manifeste: m).elements
        #expect(actuelles.contains(#"defaut:mot "bureau""#))
        let format3 = actuelles.filter { !$0.hasPrefix("defaut:") && !$0.hasPrefix("libelle:") }.map { $0.components(separatedBy: " sha256:")[0] }
        #expect(CapacitesPlugin.releve(format3, format: 3, manifeste: m) == actuelles)
        #expect(CapacitesPlugin.releve(actuelles, format: CapacitesPlugin.formatCourant, manifeste: m) == nil, "déjà relevé")
        #expect(CapacitesPlugin.releve(Array(format3.dropLast()), format: 3, manifeste: m) == nil, "il ignorait autre chose que les corps")
        #expect(CapacitesPlugin.releve(nil, format: 1, manifeste: m) == nil)
    }
}
