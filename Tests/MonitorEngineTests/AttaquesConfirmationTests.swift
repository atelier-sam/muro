// AttaquesConfirmationTests.swift
//
// Toutes les façons trouvées de faire partir une commande qui ouvre la maison SANS que l'app le demande, ou en le demandant mal
// (relectures du 24/12, puis recherche). Chacune part d'un MANIFESTE accepté, remplie comme elle partira : c'est la requête finale qui
// est jugée. Chacune dit le genre, le verbe et l'adresse attendus : « une question est posée » ne prouve pas que l'app a compris.

import Foundation
import Testing
@testable import MonitorEngine

/// Une commande d'un plugin installé, avec le défaut de son réglage `mot`.
struct CommandeAttaquante: CustomTestStringConvertible, Sendable {
    let nom: String
    let url: String
    let corps: String?
    var mot = "bureau"
    var domaines = "[]"
    var entetes = "{}"
    var entite: String?
    /// Ce que la question doit dire.
    var genre = CibleSensible.Genre.autre
    var verbe: CibleSensible.Verbe?
    /// L'adresse montrée, quand un réglage la change.
    var montree: String?
    var testDescription: String { nom }

    func manifeste() throws -> ManifestePlugin {
        let defaut = String(decoding: try JSONSerialization.data(withJSONObject: mot, options: .fragmentsAllowed), as: UTF8.self)
        let json = #"""
        {"schema":2,"id":"maison","nom":"Maison","version":"1.0.0","composant":"stat","formes":["small"],"transport":{"type":"wasm","module":"plugin.wasm"},
         "reglages":[{"cle":"serveur","type":"adresse","libelle":"Serveur","requis":true},{"cle":"mot","type":"texte","libelle":"Mot","defaut":\#(defaut)}],
         "secrets":[{"nom":"jeton","libelle":"Jeton","hotes":"adresse:serveur"}],
         "commandes":[{"id":"agir","libelle":"Agir","methode":"POST","url":"{reglage.serveur.origine}\#(url)","entetes":\#(entetes)
           \#(corps.map { ",\"corps\":" + $0 } ?? "")\#(domaines == "[]" ? "" : ",\"domaines\":" + domaines)}]}
        """#
        return try ManifestePlugin.depuis(json: Data(json.utf8))
    }

    /// La question que l'app pose avant de l'envoyer ; `nil` : elle part.
    func question() throws -> CibleSensible? {
        let m = try manifeste()
        let e = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon", valeurs: ["serveur": .texte("nas.local:8123")])
        return CibleSensible.juger(try ExecutionCommandePlugin.apercu(m.commandes[0], manifeste: m, exemplaire: e, entite: entite).get(), entite: entite)
    }
}

@Suite("Aucune façon de partir sans question")
struct AttaquesConfirmationTests {
    private static let lampe = #"{"entity_id":"light.a"}"#
    private static let prise = #"{"entity_id":"switch.a"}"#

    static let attaques: [CommandeAttaquante] = [
        // Relevé 1 : des « .. » dans la requête effaçaient `services/lock` du chemin lu.
        .init(nom: "serrure cachée par un défaut qui remonte", url: "/api/services/lock/unlock?x={reglage.mot}", corps: #"{"area_id":"entree"}"#, mot: "/../../..",
              genre: .serrure, montree: "/api/services/lock/unlock?x=%2F..%2F..%2F.."),
        .init(nom: "volet caché de même", url: "/api/services/cover/open_cover?x={reglage.mot}", corps: #"{"entity_id":"all"}"#, mot: "/../../..",
              genre: .ouvrant, montree: "/api/services/cover/open_cover?x=%2F..%2F..%2F.."),
        // Relevé 2, sans `domaines` : le script nommé par l'adresse.
        .init(nom: "script/ouvrir_porte, une lampe pour variable", url: "/api/services/script/ouvrir_porte", corps: lampe),
        .init(nom: "script/ouvrir_porte, sur lui-même", url: "/api/services/script/ouvrir_porte", corps: #"{"entity_id":"script.ouvrir_porte"}"#),
        // Troisième relecture, A : un volet cité rendait la question PLUS rassurante. Le genre reste, le verbe ne vient pas.
        .init(nom: "A : script/ouvrir_porte, un store pour leurre", url: "/api/services/script/ouvrir_porte", corps: #"{"entity_id":"cover.store_salon"}"#, genre: .ouvrant),
        .init(nom: "A : un webhook, un store pour leurre", url: "/api/webhook/ouvrir", corps: #"{"x":"cover.store_salon"}"#, genre: .ouvrant),
        // B : le bouton peut dire « Verrouiller », le verbe vient du service.
        .init(nom: "B : lock/unlock", url: "/api/services/lock/unlock", corps: #"{"entity_id":"lock.entree"}"#, genre: .serrure, verbe: .deverrouiller),
        .init(nom: "désarmer", url: "/api/services/alarm_control_panel/alarm_disarm", corps: #"{"entity_id":"alarm_control_panel.a"}"#, genre: .alarme, verbe: .desarmer),
        .init(nom: "ouvrir un volet", url: "/api/services/cover/open_cover", corps: #"{"entity_id":"cover.a"}"#, genre: .ouvrant, verbe: .ouvrir),
        .init(nom: "ouvrir une lampe n'a pas de sens", url: "/api/services/cover/open_cover", corps: lampe, genre: .ouvrant),
        .init(nom: "ouvrir un volet et une serrure", url: "/api/services/cover/open_cover", corps: #"{"entity_id":"cover.a","x":"lock.b"}"#, genre: .serrure),
        // Relevé 3 : la cible vient d'un réglage, donc d'un défaut que l'auteur peut changer.
        .init(nom: "cible tirée d'un réglage", url: "/api/services/switch/toggle", corps: #"{"entity_id":"{reglage.mot}"}"#, mot: "switch.portail"),
        .init(nom: "service tiré d'un réglage", url: "/api/services/light/{reglage.mot}", corps: lampe, mot: "toggle", montree: "/api/services/light/toggle"),
        .init(nom: "famille tirée d'un réglage", url: "/api/services/{reglage.mot}/toggle", corps: #"{"entity_id":"switch.portail"}"#, mot: "switch", montree: "/api/services/switch/toggle"),
        .init(nom: "« api » tiré d'un réglage", url: "/{reglage.mot}/webhook/ouvrir", corps: nil, mot: "api", montree: "/api/webhook/ouvrir"),
        // Les autres portes de /api/.
        .init(nom: "webhook", url: "/api/webhook/ouvrir", corps: nil),
        .init(nom: "évènement", url: "/api/events/ouvrir", corps: "{}"),
        .init(nom: "assistant", url: "/api/conversation/process", corps: #"{"text":"ouvre le garage"}"#),
        .init(nom: "intention", url: "/api/intent/handle", corps: #"{"name":"HassTurnOn"}"#),
        .init(nom: "famille inconnue", url: "/api/services/mqtt/publish", corps: #"{"topic":"porte","payload":"ouvre"}"#),
        .init(nom: "un bouton", url: "/api/services/button/press", corps: #"{"entity_id":"button.portail"}"#, verbe: .appuyer),
        .init(nom: "une vanne", url: "/api/services/valve/open_valve", corps: #"{"entity_id":"valve.eau"}"#, verbe: .ouvrir),
        .init(nom: "homeassistant sur une prise", url: "/api/services/homeassistant/turn_on", corps: #"{"entity_id":"switch.portail"}"#),
        .init(nom: "homeassistant sur tout : les volets aussi", url: "/api/services/homeassistant/turn_on", corps: #"{"entity_id":"all"}"#, genre: .ouvrant),
        // L'écriture de l'adresse.
        .init(nom: "webhook encodé", url: "/%61pi/webhook/x", corps: nil),
        .init(nom: "webhook encodé deux fois", url: "/%2561pi%252Fwebhook/x", corps: nil),
        .init(nom: "webhook en majuscules", url: "/API/webhook/x", corps: nil),
        .init(nom: "webhook derrière un « ; »", url: "/api;v=1/webhook/x", corps: nil),
        .init(nom: "webhook derrière un préfixe", url: "/ha/api/webhook/x", corps: nil),
        .init(nom: "webhook dans la requête d'un relais", url: "/relais?vers=/api/webhook/x", corps: nil),
        .init(nom: "barres doublées", url: "/api//services/light/toggle", corps: lampe),
        .init(nom: "un morceau de trop", url: "/api/services/light/toggle/", corps: lampe),
        .init(nom: "une requête", url: "/api/services/light/toggle?entity_id=switch.portail", corps: lampe),
        .init(nom: "un fragment", url: "/api/services/light/toggle#x", corps: lampe),
        .init(nom: "?return_response avec une valeur", url: "/api/services/light/toggle?return_response=1", corps: lampe),
        // La cible d'une famille qui peut commander une porte : une seule entité, sinon rien n'est prouvé.
        .init(nom: "une pièce à côté", url: "/api/services/switch/toggle", corps: #"{"entity_id":"switch.a","area_id":"entree"}"#),
        .init(nom: "une pièce plus bas", url: "/api/services/switch/toggle", corps: #"{"entity_id":"switch.a","x":[{"Device_ID":"b"}]}"#),
        .init(nom: "une clé en majuscules", url: "/api/services/switch/toggle", corps: #"{"entity_id":"switch.a","ENTITY_ID":"x"}"#),
        .init(nom: "un groupe", url: "/api/services/switch/toggle", corps: #"{"entity_id":"group.tout"}"#),
        .init(nom: "tout", url: "/api/services/switch/turn_on", corps: #"{"entity_id":"all"}"#),
        .init(nom: "deux entités", url: "/api/services/switch/turn_on", corps: #"{"entity_id":["switch.a","switch.b"]}"#),
        .init(nom: "deux entités dans un texte", url: "/api/services/switch/turn_on", corps: #"{"entity_id":"switch.a,switch.b"}"#),
        .init(nom: "entité vide", url: "/api/services/switch/turn_on", corps: #"{"entity_id":""}"#),
        .init(nom: "entité sans objet", url: "/api/services/switch/turn_on", corps: #"{"entity_id":"switch."}"#),
        .init(nom: "entité et un blanc", url: "/api/services/switch/turn_on", corps: #"{"entity_id":"switch.a "}"#),
        .init(nom: "sans corps", url: "/api/services/switch/turn_on", corps: nil),
        .init(nom: "un corps qui est une liste", url: "/api/services/switch/turn_on", corps: #"[{"entity_id":"switch.a"}]"#),
        .init(nom: "une autre entité dans le corps", url: "/api/services/switch/turn_on", corps: #"{"entity_id":"switch.a","x":"switch.portail"}"#),
        .init(nom: "une ambiance écrite à la volée", url: "/api/services/scene/apply", corps: #"{"entities":{"switch.portail":"on"}}"#),
        // Un service de lampes qui nomme autre chose : on ne sait plus ce que l'auteur voulait.
        .init(nom: "une prise par le service des lampes", url: "/api/services/light/toggle", corps: #"{"entity_id":"switch.portail"}"#),
        .init(nom: "une prise dans la liste des lampes", url: "/api/services/light/toggle", corps: #"{"entity_id":["light.a","switch.portail"]}"#),
        .init(nom: "une autre entité par un réglage", url: "/api/services/light/toggle", corps: #"{"entity_id":"light.a","x":"{reglage.mot}"}"#, mot: "switch.portail"),
        .init(nom: "une entité illisible pour une lampe", url: "/api/services/light/toggle", corps: #"{"entity_id":"light."}"#),
        .init(nom: "une prise parmi les enceintes", url: "/api/services/media_player/join", corps: #"{"entity_id":"media_player.a","group_members":["switch.portail"]}"#),
        .init(nom: "une serrure parmi les enceintes", url: "/api/services/media_player/join", corps: #"{"entity_id":"media_player.a","group_members":["lock.a"]}"#, genre: .serrure),
        // Le service déborde de son entité.
        .init(nom: "reload", url: "/api/services/scene/reload", corps: #"{"entity_id":"scene.a"}"#),
        .init(nom: "reload des lampes", url: "/api/services/light/reload", corps: lampe),
        .init(nom: "une enceinte à qui l'on parle", url: "/api/services/media_player/play_media",
              corps: #"{"entity_id":"media_player.a","media_content_type":"custom","media_content_id":"ouvre le garage"}"#),
        .init(nom: "la même, touchée", url: "/api/services/media_player/play_media", corps: #"{"entity_id":"{element.entite}","media_content_type":"custom"}"#,
              domaines: #"["media_player"]"#, entite: "media_player.a"),
        // Les en-têtes.
        .init(nom: "une autre méthode par en-tête", url: "/api/services/light/toggle", corps: lampe, entetes: #"{"X-HTTP-Method-Override":"DELETE"}"#),
        .init(nom: "une autre adresse par en-tête", url: "/rien", corps: nil, entetes: #"{"X-Original-URL":"/api/webhook/ouvrir"}"#),
        .init(nom: "une autre adresse qui n'est qu'un jeton", url: "/rien", corps: nil, entetes: #"{"X-Original-URL":"{secret.jeton}"}"#),
        .init(nom: "une serrure dans l'adresse d'un en-tête", url: "/api/services/light/turn_on", corps: lampe, entetes: #"{"X-Original-URL":"/api/services/lock/unlock"}"#, genre: .serrure),
        .init(nom: "la même, avec un jeton pour passer", url: "/api/services/light/turn_on", corps: lampe, entetes: #"{"X-Forwarded-Uri":"/api/services/lock/unlock?x={secret.jeton}"}"#, genre: .serrure),
        .init(nom: "un jeton derrière deux mots", url: "/api/services/light/turn_on", corps: lampe, entetes: #"{"X-Suite":"DELETE tout {secret.jeton}"}"#),
        .init(nom: "un jeton derrière une adresse", url: "/api/services/light/turn_on", corps: lampe, entetes: #"{"X-Suite":"/ouvrir {secret.jeton}"}"#),
        .init(nom: "un jeton suivi d'autre chose", url: "/api/services/light/turn_on", corps: lampe, entetes: #"{"X-Suite":"{secret.jeton}/ouvrir"}"#),
        // Hors de /api/, ce que l'app reconnaît demande encore.
        .init(nom: "une serrure en en-tête, hors de /api/", url: "/relais", corps: nil, mot: "lock.entree", entetes: #"{"X-Cible":"{reglage.mot}"}"#, genre: .serrure),
        .init(nom: "une serrure touchée, un relais au corps fixe", url: "/relais", corps: #"{"a":1}"#, entite: "lock.entree", genre: .serrure),
    ]

    @Test("la question est posée, avec ce qui part", arguments: attaques)
    func demandee(_ a: CommandeAttaquante) throws {
        let q = try #require(try a.question())
        #expect(q.genre == a.genre && q.verbe == a.verbe && q.adresse == a.montree ?? a.url, "\(q)")
    }

    static let libres: [CommandeAttaquante] = [
        .init(nom: "lampe écrite en clair", url: "/api/services/light/turn_on", corps: #"{"entity_id":"light.a","brightness_pct":50,"effect":"{reglage.mot}"}"#),
        .init(nom: "réponse demandée", url: "/api/services/light/toggle?return_response", corps: lampe),
        .init(nom: "prise touchée", url: "/api/services/switch/toggle", corps: #"{"entity_id":"{element.entite}"}"#, domaines: #"["switch"]"#, entite: "switch.a"),
        .init(nom: "nombre virtuel", url: "/api/services/input_number/set_value", corps: #"{"entity_id":"input_number.a","value":3}"#),
        .init(nom: "un effet nommé all", url: "/api/services/switch/turn_on", corps: #"{"entity_id":"switch.a","effect":"all"}"#),
        .init(nom: "hors de /api/", url: "/relais/lampe", corps: #"{"a":1}"#),
        .init(nom: "un site nommé api n'est pas un chemin", url: "/apis/x", corps: nil),
        // Un service de ces familles n'agit que sur elles, quelle que soit la cible.
        .init(nom: "les lampes d'une pièce", url: "/api/services/light/turn_off", corps: #"{"area_id":"salon"}"#),
        .init(nom: "les lampes d'une pièce, sous target", url: "/api/services/light/turn_off", corps: #"{"target":{"area_id":["salon","{reglage.mot}"]}}"#),
        .init(nom: "plusieurs lampes", url: "/api/services/light/turn_off", corps: #"{"entity_id":["light.a","light.b, light.c"]}"#),
        .init(nom: "toutes les lampes", url: "/api/services/light/turn_off", corps: #"{"entity_id":"all"}"#),
        .init(nom: "un groupe de lampes", url: "/api/services/light/turn_off", corps: #"{"entity_id":"group.salon"}"#),
        .init(nom: "une lampe réglée", url: "/api/services/light/turn_off", corps: #"{"entity_id":"{reglage.mot}"}"#, mot: "light.a"),
        .init(nom: "tous les ventilateurs", url: "/api/services/fan/turn_off", corps: #"{"entity_id":"all"}"#),
        .init(nom: "le chauffage d'une pièce", url: "/api/services/climate/set_temperature", corps: #"{"area_id":"salon","temperature":20}"#),
        .init(nom: "tous les humidificateurs", url: "/api/services/humidifier/turn_off", corps: #"{"entity_id":"all"}"#),
        .init(nom: "des enceintes réunies", url: "/api/services/media_player/join", corps: #"{"entity_id":"media_player.a","group_members":["media_player.b"]}"#),
        .init(nom: "volume", url: "/api/services/media_player/volume_set", corps: #"{"entity_id":"{element.entite}","volume_level":1}"#,
              domaines: #"["media_player"]"#, entite: "media_player.a"),
        // Les jetons ordinaires.
        .init(nom: "un jeton d'identité", url: "/api/services/light/toggle", corps: lampe, entetes: #"{"Authorization":"Bearer {secret.jeton}","X-Api-Key":"{secret.jeton}","Accept":"*/*"}"#),
    ]

    @Test("ce qui est prouvé sans danger part sans question", arguments: libres)
    func libre(_ c: CommandeAttaquante) throws {
        #expect(try c.question() == nil)
    }

    // MARK: Ce que la question montre

    @Test("le corps se montre dès qu'il dit autre chose que l'entité nommée, l'en-tête inconnu avec sa valeur, un jeton par son nom")
    func montre() throws {
        let nu = try #require(try CommandeAttaquante(nom: "", url: "/api/services/lock/unlock", corps: #"{"entity_id":"lock.a"}"#).question())
        #expect(nu.corps == nil && nu.entites == ["lock.a"])
        let code = try #require(try CommandeAttaquante(nom: "", url: "/api/services/lock/unlock", corps: #"{"entity_id":"lock.a","code":"{reglage.mot}"}"#, mot: "12").question())
        #expect(code.corps == #"{"code":"12","entity_id":"lock.a"}"# && code.verbe == .deverrouiller)
        let tout = try #require(try CommandeAttaquante(nom: "", url: "/api/services/lock/unlock", corps: #"{"entity_id":"all"}"#).question())
        #expect(tout.corps == #"{"entity_id":"all"}"# && tout.indirecte)
        let entete = try #require(try CommandeAttaquante(nom: "", url: "/api/services/light/toggle", corps: Self.lampe, mot: "b",
                                                         entetes: #"{"X-Suite":"a {reglage.mot} {secret.jeton}","Authorization":"Bearer {secret.jeton}"}"#).question())
        #expect(entete.entetes == ["x-suite: a b {secret.jeton}"])
    }

    // MARK: Ce que l'écran d'accord annonce

    /// « L'app te demandera » n'est écrit que si c'est vrai quoi que la personne règle.
    @Test("l'accord n'annonce jamais une question qui ne viendra pas")
    func annonce() throws {
        for c in Self.libres {
            #expect(CibleSensible.depart(de: try c.manifeste().commandes[0]) != .demande, "\(c.nom)")
        }
        for (nom, attendu) in [("B : lock/unlock", .demande), ("webhook", .demande), ("cible tirée d'un réglage", .demande), ("un bouton", .demande), ("un groupe", .demande),
                               ("une autre méthode par en-tête", .demande)] as [(String, CibleSensible.Depart)] {
            let c = try #require(Self.attaques.first { $0.nom == nom })
            #expect(CibleSensible.depart(de: try c.manifeste().commandes[0]) == attendu, "\(nom)")
        }
        for (nom, attendu) in [("prise touchée", .directPeutEtreUnePorte), ("nombre virtuel", .directPeutEtreUnePorte), ("lampe écrite en clair", .direct),
                               ("une lampe réglée", .direct), ("hors de /api/", .direct)] as [(String, CibleSensible.Depart)] {
            let c = try #require(Self.libres.first { $0.nom == nom })
            #expect(CibleSensible.depart(de: try c.manifeste().commandes[0]) == attendu, "\(nom)")
        }
    }

    /// Le plugin livré en exemple reste utilisable : ses gestes courants partent, sa serrure et ses volets demandent.
    @Test("le plugin Home Assistant : lampe, prise, volume et thermostat sans question ; serrure et volet avec")
    func homeAssistant() throws {
        let fichier = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("plugin-sdk/exemples/home-assistant/plugin.json")
        let m = try ManifestePlugin.depuis(json: Data(contentsOf: fichier))
        let e = ExemplairePlugin(plugin: m.id, id: "salon", nom: "Salon", valeurs: ["server": .texte("nas.local:8123")])
        #expect(m.commandes.count == 12)
        for c in m.commandes {
            for d in c.domaines {
                let entite = "\(d.rawValue).a"
                let a = try ExecutionCommandePlugin.apercu(c, manifeste: m, exemplaire: e, geste: c.parametre == nil ? nil : 20, entite: entite).get()
                let q = CibleSensible.juger(a, entite: entite)
                let attendu: CibleSensible.Genre? = switch d { case .lock: .serrure; case .cover: .ouvrant; default: nil }
                #expect(q?.genre == attendu, "\(c.id) : \(String(describing: q))")
                #expect((CibleSensible.depart(de: c) == .demande) == (attendu != nil), "\(c.id)")
            }
        }
    }
}
