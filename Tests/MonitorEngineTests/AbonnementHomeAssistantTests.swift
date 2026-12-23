// AbonnementHomeAssistantTests.swift
//
// Le temps réel de la page Maison (V1.7 bis), prouvé SANS réseau : le protocole de Home Assistant (messages écrits à la main
// d'après sa documentation), le miroir des entités affichées, les deux règles de temps (reconnexion, antirebond) et la
// passerelle entière, jouée contre un serveur factice et une horloge qu'on fait avancer à la main.
//
// Ce que ces essais gardent : un jeton qui n'apparaît que dans le message d'authentification ; un abonnement filtré aux seules
// entités affichées ; un changement qui ne change rien (`last_updated`) qui ne réveille rien ; un groupe de changements qui ne
// réveille le plugin qu'UNE fois, 300 ms après le dernier ; un jeton refusé qui n'est pas retenté.

import Foundation
import Testing
@testable import MonitorEngine

// MARK: - Le protocole

@Suite("Home Assistant : le protocole WebSocket, côté client")
struct HomeAssistantProtocoleTests {

    @Test("les messages de la poignée de main et de l'abonnement se lisent")
    func poignee() {
        #expect(HomeAssistantProtocole.lire(#"{"type":"auth_required","ha_version":"2025.1.0"}"#) == .authRequise)
        #expect(HomeAssistantProtocole.lire(#"{"type":"auth_ok","ha_version":"2025.1.0"}"#) == .authOk)
        #expect(HomeAssistantProtocole.lire(#"{"type":"auth_invalid","message":"Invalid access token or password"}"#) == .authInvalide)
        #expect(HomeAssistantProtocole.lire(#"{"id":1,"type":"result","success":true,"result":null}"#) == .resultat(id: 1, succes: true))
        #expect(HomeAssistantProtocole.lire(#"{"id":1,"type":"result","success":false,"error":{"code":"x","message":"y"}}"#) == .resultat(id: 1, succes: false))
        #expect(HomeAssistantProtocole.lire(#"{"id":7,"type":"pong"}"#) == .pong(id: 7))
    }

    @Test("un message inconnu, sans type ou qui n'est pas du JSON ne casse rien")
    func inconnus() {
        #expect(HomeAssistantProtocole.lire(#"{"type":"un_type_futur","id":3}"#) == .autre)
        #expect(HomeAssistantProtocole.lire(#"{"id":3}"#) == .autre)
        #expect(HomeAssistantProtocole.lire("pas du json") == .illisible)
        #expect(HomeAssistantProtocole.lire("[1,2,3]") == .illisible)
        #expect(HomeAssistantProtocole.lire("") == .illisible)
        // Un id booléen n'est pas un id (NSNumber mêle les deux).
        #expect(HomeAssistantProtocole.lire(#"{"id":true,"type":"pong"}"#) == .autre)
    }

    @Test("un message de plus d'un mébioctet n'est pas lu")
    func tropGros() {
        let enorme = #"{"type":"auth_ok","x":""# + String(repeating: "a", count: HomeAssistantProtocole.messageMax) + #""}"#
        #expect(HomeAssistantProtocole.lire(enorme) == .illisible)
    }

    @Test("un évènement compressé : entités ajoutées (a), changées (c, + et -), retirées (r)")
    func evenements() throws {
        let a = HomeAssistantProtocole.lire("""
        {"id":1,"type":"event","event":{"a":{"light.salon":{"s":"on","a":{"brightness":200,"rgb_color":[255,180,90],"friendly_name":"Salon"},\
        "c":"01H","lc":1731000000.5,"lu":1731000000.5}}}}
        """)
        guard case .evenement(let id, let e) = a else { Issue.record("pas un évènement"); return }
        #expect(id == 1)
        #expect(e.ajoutees["light.salon"]?.etat == "on")
        #expect(e.ajoutees["light.salon"]?.attributs["brightness"] == .entier(200))
        #expect(e.ajoutees["light.salon"]?.attributs["rgb_color"] == .liste([.entier(255), .entier(180), .entier(90)]))

        let c = HomeAssistantProtocole.lire("""
        {"id":1,"type":"event","event":{"c":{"light.salon":{"+":{"s":"off","a":{"brightness":0},"lu":1731000010.1},\
        "-":{"a":["effect"]}},"lock.porte":{"+":{"lu":1.0}}}}}
        """)
        guard case .evenement(_, let ec) = c else { Issue.record("pas un évènement"); return }
        #expect(ec.changees["light.salon"]?.etat == "off")
        #expect(ec.changees["light.salon"]?.attributsMaj["brightness"] == .entier(0))
        #expect(ec.changees["light.salon"]?.attributsRetires == ["effect"])
        #expect(ec.changees["lock.porte"]?.etat == nil)

        let r = HomeAssistantProtocole.lire(#"{"id":1,"type":"event","event":{"r":["light.cave","sensor.vieux"]}}"#)
        guard case .evenement(_, let er) = r else { Issue.record("pas un évènement"); return }
        #expect(er.retirees == ["light.cave", "sensor.vieux"])
    }

    @Test("une valeur d'attribut trop profonde ou trop longue est laissée de côté, jamais tronquée")
    func valeursBornees() {
        let long = String(repeating: "x", count: ValeurHA.texteMax + 1)
        let m = HomeAssistantProtocole.lire(#"{"id":1,"type":"event","event":{"a":{"sensor.t":{"s":"1","a":{"ok":"court","long":""# + long
                                            + #"","profond":[[[[1]]]],"vrai":true,"reel":21.5}}}}}"#)
        guard case .evenement(_, let e) = m, let attr = e.ajoutees["sensor.t"]?.attributs else { Issue.record("illisible"); return }
        #expect(attr["ok"] == .texte("court"))
        #expect(attr["long"] == nil)
        #expect(attr["profond"] == nil)
        #expect(attr["vrai"] == .booleen(true))
        #expect(attr["reel"] == .nombre(21.5))
    }

    @Test("le jeton n'apparaît que dans le message d'authentification")
    func jeton() {
        let jeton = "eyJ.SECRET.jeton"
        #expect(HomeAssistantProtocole.auth(jeton: jeton) == #"{"access_token":"eyJ.SECRET.jeton","type":"auth"}"#)
        let autres = [HomeAssistantProtocole.abonner(id: 1, entites: ["light.a"]),
                      HomeAssistantProtocole.ping(id: 2), HomeAssistantProtocole.desabonner(id: 3, abonnement: 1)]
        for m in autres { #expect(!m.contains(jeton)) }
    }

    @Test("l'abonnement ne nomme que des entités, au plus quarante-huit")
    func abonnement() {
        #expect(HomeAssistantProtocole.abonner(id: 1, entites: ["light.salon", "lock.porte"])
                == #"{"entity_ids":["light.salon","lock.porte"],"id":1,"type":"subscribe_entities"}"#)
        let beaucoup = (0..<100).map { "sensor.s\($0)" }
        let texte = HomeAssistantProtocole.abonner(id: 1, entites: beaucoup)
        #expect(texte.components(separatedBy: "sensor.s").count - 1 == HomeAssistantProtocole.entitesMax)
        #expect(HomeAssistantProtocole.desabonner(id: 4, abonnement: 1) == #"{"id":4,"subscription":1,"type":"unsubscribe_events"}"#)
        #expect(HomeAssistantProtocole.ping(id: 5) == #"{"id":5,"type":"ping"}"#)
    }

    @Test("l'adresse est celle de l'API WebSocket d'un site, jamais un chemin ni des identifiants")
    func adresse() {
        #expect(HomeAssistantProtocole.adresse(hote: "192.0.2.50:8123", securise: false)?.absoluteString == "ws://192.0.2.50:8123/api/websocket")
        #expect(HomeAssistantProtocole.adresse(hote: "ha.exemple.fr", securise: true)?.absoluteString == "wss://ha.exemple.fr/api/websocket")
        for mauvais in ["", "ha/evil", "user@ha", "ha?x=1", "ha#frag"] {
            #expect(HomeAssistantProtocole.adresse(hote: mauvais, securise: false) == nil, "« \(mauvais) »")
        }
    }
}

// MARK: - Le miroir

@Suite("Le miroir des entités affichées")
struct MiroirEntitesTests {

    private func ajout(_ id: String, _ etat: String, _ attributs: [String: ValeurHA] = [:]) -> HomeAssistantProtocole.EvenementEntites {
        .init(ajoutees: [id: .init(etat: etat, attributs: attributs)])
    }

    @Test("l'instantané remplit le miroir, avec les seuls attributs que le manifeste lit")
    func instantane() {
        var m = MiroirEntites(suivies: ["light.salon"], attributs: ["brightness"])
        let changees = m.appliquer(ajout("light.salon", "on", ["brightness": .entier(200), "friendly_name": .texte("Salon"), "effect": .texte("x")]))
        #expect(changees == ["light.salon"])
        #expect(m.entites["light.salon"] == .init(etat: "on", attributs: ["brightness": .entier(200)]))
    }

    @Test("une entité que la page n'affiche pas est ignorée")
    func nonSuivie() {
        var m = MiroirEntites(suivies: ["light.salon"], attributs: [])
        #expect(m.appliquer(ajout("light.cave", "on")).isEmpty)
        #expect(m.entites.isEmpty)
    }

    @Test("un changement qui ne touche ni l'état ni un attribut lu ne change rien : aucun réveil")
    func changementSansEffet() {
        var m = MiroirEntites(suivies: ["light.salon"], attributs: ["brightness"])
        m.appliquer(ajout("light.salon", "on", ["brightness": .entier(200)]))
        // `last_updated` seul, un attribut non lu seul, la même valeur : trois évènements, zéro changement.
        let lu = HomeAssistantProtocole.EvenementEntites(changees: ["light.salon": .init(attributsMaj: [:])])
        let autre = HomeAssistantProtocole.EvenementEntites(changees: ["light.salon": .init(attributsMaj: ["effect": .texte("e")])])
        let pareil = HomeAssistantProtocole.EvenementEntites(changees: ["light.salon": .init(etat: "on", attributsMaj: ["brightness": .entier(200)])])
        for e in [lu, autre, pareil] { #expect(m.appliquer(e).isEmpty) }
    }

    @Test("l'état et les attributs lus changent ; un attribut retiré disparaît")
    func changements() {
        var m = MiroirEntites(suivies: ["light.salon"], attributs: ["brightness", "effect"])
        m.appliquer(ajout("light.salon", "on", ["brightness": .entier(200), "effect": .texte("rainbow")]))
        let c = m.appliquer(.init(changees: ["light.salon": .init(etat: "on", attributsMaj: ["brightness": .entier(90)], attributsRetires: ["effect"])]))
        #expect(c == ["light.salon"])
        #expect(m.entites["light.salon"] == .init(etat: "on", attributs: ["brightness": .entier(90)]))
        #expect(m.appliquer(.init(changees: ["light.salon": .init(etat: "off")])) == ["light.salon"])
        #expect(m.entites["light.salon"]?.etat == "off")
    }

    @Test("un changement d'une entité inconnue qui ne dit pas son état ne crée rien")
    func changementOrphelin() {
        var m = MiroirEntites(suivies: ["light.salon"], attributs: ["brightness"])
        #expect(m.appliquer(.init(changees: ["light.salon": .init(attributsMaj: ["brightness": .entier(1)])])).isEmpty)
        #expect(m.entites.isEmpty)
    }

    @Test("une entité retirée sort du miroir et compte comme changée")
    func retiree() {
        var m = MiroirEntites(suivies: ["light.salon"], attributs: [])
        m.appliquer(ajout("light.salon", "on"))
        #expect(m.appliquer(.init(retirees: ["light.salon", "light.autre"])) == ["light.salon"])
        #expect(m.entites.isEmpty)
    }

    @Test("changer les entités suivies fait sortir celles qui ne le sont plus et dit les nouvelles")
    func suivre() {
        var m = MiroirEntites(suivies: ["a.x", "b.y"], attributs: [])
        m.appliquer(.init(ajoutees: ["a.x": .init(etat: "1"), "b.y": .init(etat: "2")]))
        let nouvelles = m.suivre(["b.y", "c.z"])
        #expect(nouvelles == ["c.z"])
        #expect(Set(m.entites.keys) == ["b.y"])
    }

    @Test("l'évènement du plugin porte le miroir entier et la liste de ce qui a changé")
    func evenementDuPlugin() throws {
        var m = MiroirEntites(suivies: ["light.salon", "lock.porte"], attributs: ["brightness"])
        m.appliquer(.init(ajoutees: ["light.salon": .init(etat: "on", attributs: ["brightness": .entier(200)]),
                                     "lock.porte": .init(etat: "locked")]))
        let d = try #require(m.evenement(changees: ["light.salon"]))
        #expect(String(decoding: d, as: UTF8.self)
                == #"{"changees":["light.salon"],"entites":{"light.salon":{"a":{"brightness":200},"s":"on"},"lock.porte":{"a":{},"s":"locked"}},"type":"homeassistant"}"#)
        #expect(d.count <= MiroirEntites.octetsMax)
    }

    @Test("un évènement trop gros pour l'entrée du plugin n'est pas fabriqué : l'hôte relit normalement")
    func evenementTropGros() {
        let ids = (0..<40).map { "sensor.s\($0)" }
        var m = MiroirEntites(suivies: Set(ids), attributs: ["a"])
        for id in ids {
            m.appliquer(.init(ajoutees: [id: .init(etat: "x", attributs: ["a": .texte(String(repeating: "z", count: 250))])]))
        }
        #expect(m.evenement(changees: Set(ids)) == nil)
    }
}

// MARK: - Les règles de temps

@Suite("Reconnexion et antirebond")
struct PolitiqueAbonnementTests {

    @Test("le retard double de 1 à 60 secondes et s'y tient")
    func retards() {
        var r = ReconnexionAbonnement()
        let suite = (0..<9).map { _ in r.echec() }
        #expect(suite == [1, 2, 4, 8, 16, 32, 60, 60, 60])
    }

    @Test("une connexion qui a tenu remet le retard à une seconde")
    func remiseAZero() {
        var r = ReconnexionAbonnement()
        _ = r.echec(); _ = r.echec(); _ = r.echec()
        r.reussite()
        #expect(r.echec() == 1)
        #expect(ReconnexionAbonnement.retard(apres: 1_000_000) == 60)
    }

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test("un changement isolé est dû tout de suite, une seule fois, sans relecture finale derrière lui")
    func isole() {
        var a = AntireboundEvenements()
        a.noter(["a"], a: t0)
        #expect(a.echeance == t0, "après un calme, le service est dû à l'instant même")
        #expect(a.prelever(a: t0) == ["a"])
        #expect(a.estVide && a.echeance == nil, "rien ne reste en attente : pas de relecture finale")
        #expect(a.prelever(a: t0.addingTimeInterval(5)) == nil, "rien à servir deux fois")
        // Après un nouveau calme (plus de 300 ms), le suivant repart au bord montant.
        a.noter(["b"], a: t0.addingTimeInterval(0.31))
        #expect(a.echeance == t0.addingTimeInterval(0.31))
        #expect(a.prelever(a: t0.addingTimeInterval(0.31)) == ["b"])
    }

    @Test("une rafale : un service immédiat, puis UN seul, 300 ms après le dernier changement")
    func rafale() {
        var a = AntireboundEvenements()
        a.noter(["l1"], a: t0)
        #expect(a.prelever(a: t0) == ["l1"], "la première lampe se lit tout de suite")
        a.noter(["l2"], a: t0.addingTimeInterval(0.04))
        a.noter(["l3"], a: t0.addingTimeInterval(0.08))
        a.noter(["l2", "l4"], a: t0.addingTimeInterval(0.12))
        #expect(a.prelever(a: t0.addingTimeInterval(0.2)) == nil, "le dernier évènement date de 0,08 s")
        #expect(a.prelever(a: t0.addingTimeInterval(0.41)) == nil, "le dernier évènement date de 0,29 s")
        #expect(a.prelever(a: t0.addingTimeInterval(0.43)) == ["l2", "l3", "l4"])
        #expect(a.estVide)
        #expect(a.prelever(a: t0.addingTimeInterval(5)) == nil, "rien à servir deux fois")
    }

    @Test("un changement moins de 300 ms après un service attend, et suit la règle de la rafale")
    func bordDuCalme() throws {
        var a = AntireboundEvenements()
        a.noter(["a"], a: t0)
        _ = a.prelever(a: t0)
        a.noter(["b"], a: t0.addingTimeInterval(0.29))
        let echeance = try #require(a.echeance)
        #expect(abs(echeance.timeIntervalSince(t0) - 0.59) < 1e-6, "300 ms après lui, pas tout de suite")
        #expect(a.prelever(a: t0.addingTimeInterval(0.4)) == nil)
        #expect(a.prelever(a: t0.addingTimeInterval(0.6)) == ["b"])
    }

    @Test("un flot continu ne retient pas la page plus d'une seconde, et deux services sont toujours séparés de 300 ms")
    func attenteMax() {
        var a = AntireboundEvenements()
        // Un changement tous les 100 ms pendant 5 s, un consommateur qui prélève dès que c'est dû (pas de 10 ms).
        var services: [TimeInterval] = []
        var premierEnAttente: TimeInterval?
        var pireAttente: TimeInterval = 0
        // 5,4 s de pas : la rafale s'arrête à 5,0 s, sa relecture finale tombe à 5,3 s et doit entrer dans la fenêtre.
        for pas in 0...540 {
            let t = Double(pas) * 0.01
            let maintenant = t0.addingTimeInterval(t)
            if pas % 10 == 0, pas <= 500 {
                if a.estVide { premierEnAttente = t }
                a.noter(["x"], a: maintenant)
            }
            if a.prelever(a: maintenant) != nil {
                services.append(t)
                pireAttente = max(pireAttente, t - (premierEnAttente ?? t))
                premierEnAttente = nil
            }
        }
        #expect(services.first == 0, "le premier changement est lu tout de suite")
        // Un pas de 10 ms de tolérance : les dates sont des flottants, l'échéance de 1 s peut tomber un pas plus tard.
        // Sans cette borne basse la règle précédente passait À VIDE : sans plafond de retard (mutation N03) rien n'était servi
        // pendant la rafale, donc aucune attente n'était mesurée. Cinq secondes de flot, un service par seconde environ : 0,
        // 1,1, 2,2, 3,3, 4,4, puis la relecture finale à 5,3.
        #expect(services.count >= 5, "le flot est servi pendant qu'il dure, pas seulement après (\(services))")
        #expect(abs((services.last ?? 0) - 5.3) < 0.011, "la relecture finale tombe 300 ms après le dernier changement (\(services.last ?? -1) s)")
        #expect(pireAttente <= 1.0 + 0.011, "aucun changement n'attend plus d'une seconde (\(pireAttente) s)")
        for (avant, apres) in zip(services, services.dropFirst()) {
            #expect(apres - avant >= 0.3 - 1e-6, "deux services à \(avant) s et \(apres) s : trop proches")
        }
        #expect(services.count < 12, "au plus un service par seconde de rafale, pas un par changement (\(services.count))")
    }

    @Test("rien de changé : aucune échéance, aucun réveil")
    func rien() {
        var a = AntireboundEvenements()
        a.noter([], a: t0)
        #expect(a.echeance == nil)
        a.noter(["a"], a: t0)
        a.vider()
        #expect(a.echeance == nil && a.estVide)
    }

    @Test("vidé (connexion tombée), le premier changement d'après repart au bord montant")
    func viderRendLeBordMontant() {
        var a = AntireboundEvenements()
        a.noter(["a"], a: t0)
        _ = a.prelever(a: t0)
        a.vider()
        a.noter(["b"], a: t0.addingTimeInterval(0.05))
        #expect(a.echeance == t0.addingTimeInterval(0.05), "la reconnexion relit tout : aucun calme à respecter")
    }
}

// MARK: - La passerelle, contre un serveur factice

/// Une horloge qu'on fait avancer à la main : `dormir` ne rend la main que quand `avancer` a passé l'heure du réveil.
final class HorlogeManuelle: @unchecked Sendable {
    private final class Dormeur: @unchecked Sendable {
        let reveil: Date
        var continuation: CheckedContinuation<Void, Error>?
        var annule = false
        init(reveil: Date) { self.reveil = reveil }
    }

    private let verrou = NSLock()
    private var heure: Date
    private var dormeurs: [Dormeur] = []

    init(depart: Date = Date(timeIntervalSince1970: 2_000_000)) { heure = depart }

    func maintenant() -> Date { verrou.lock(); defer { verrou.unlock() }; return heure }

    var nombreDeDormeurs: Int { verrou.lock(); defer { verrou.unlock() }; return dormeurs.count }

    func dormir(_ secondes: TimeInterval) async throws {
        let dormeur = verrou.withLock { Dormeur(reveil: heure.addingTimeInterval(secondes)) }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                verrou.lock()
                if dormeur.annule { verrou.unlock(); c.resume(throwing: CancellationError()); return }
                if dormeur.reveil <= heure { verrou.unlock(); c.resume(); return }
                dormeur.continuation = c
                dormeurs.append(dormeur)
                verrou.unlock()
            }
        } onCancel: {
            verrou.lock()
            dormeur.annule = true
            let c = dormeur.continuation
            dormeur.continuation = nil
            dormeurs.removeAll { $0 === dormeur }
            verrou.unlock()
            c?.resume(throwing: CancellationError())
        }
    }

    func avancer(de secondes: TimeInterval) {
        verrou.lock()
        heure = heure.addingTimeInterval(secondes)
        let dus = dormeurs.filter { $0.reveil <= heure }
        dormeurs.removeAll { d in dus.contains { $0 === d } }
        let continuations = dus.compactMap { d -> CheckedContinuation<Void, Error>? in
            let c = d.continuation
            d.continuation = nil
            return c
        }
        verrou.unlock()
        for c in continuations { c.resume() }
    }
}

/// Un serveur Home Assistant écrit à la main : on lui fait DIRE des messages, on lit ce que l'hôte lui a envoyé.
final class ServeurFactice: TransportWebSocket, @unchecked Sendable {
    private let verrou = NSLock()
    private var envoyes: [String] = []
    private var file: [String] = []
    private var attente: CheckedContinuation<String, Error>?
    private var ferme = false

    func dire(_ texte: String) {
        verrou.lock()
        if let c = attente {
            attente = nil
            verrou.unlock()
            c.resume(returning: texte)
        } else {
            file.append(texte)
            verrou.unlock()
        }
    }

    /// Le serveur coupe la connexion.
    func couper() {
        verrou.lock()
        ferme = true
        let c = attente
        attente = nil
        verrou.unlock()
        c?.resume(throwing: URLError(.networkConnectionLost))
    }

    var messagesRecus: [String] { verrou.lock(); defer { verrou.unlock() }; return envoyes }
    var estFerme: Bool { verrou.lock(); defer { verrou.unlock() }; return ferme }

    func envoyer(_ texte: String) async throws {
        verrou.withLock { envoyes.append(texte) }
    }

    func recevoir() async throws -> String {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
            verrou.lock()
            if !file.isEmpty { let t = file.removeFirst(); verrou.unlock(); c.resume(returning: t); return }
            if ferme { verrou.unlock(); c.resume(throwing: URLError(.networkConnectionLost)); return }
            attente = c
            verrou.unlock()
        }
    }

    func fermer() { couper() }
}

/// Ce que la passerelle a rapporté, dans l'ordre.
final class Rapports: @unchecked Sendable {
    private let verrou = NSLock()
    private var liste: [PasserelleAbonnement.Rapport] = []
    func ajouter(_ r: PasserelleAbonnement.Rapport) { verrou.lock(); liste.append(r); verrou.unlock() }
    var tous: [PasserelleAbonnement.Rapport] { verrou.lock(); defer { verrou.unlock() }; return liste }
}

/// Attend (en vrai, quelques millisecondes à la fois) qu'une condition devienne vraie : ces essais jouent des tâches concurrentes.
private func attendre(_ condition: @Sendable () -> Bool, delai: TimeInterval = 5) async -> Bool {
    let limite = Date().addingTimeInterval(delai)
    while Date() < limite {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@Suite("La passerelle d'abonnement, contre un Home Assistant factice")
struct PasserelleAbonnementTests {

    private let url = URL(string: "ws://ha.local:8123/api/websocket")!

    private struct Banc {
        let passerelle: PasserelleAbonnement
        let horloge: HorlogeManuelle
        let rapports: Rapports
        let serveurs: Serveurs
    }

    /// Les connexions ouvertes dans l'ordre (la première, puis chaque réouverture).
    final class Serveurs: @unchecked Sendable {
        private let verrou = NSLock()
        private(set) var liste: [ServeurFactice] = []
        func nouveau() -> ServeurFactice { verrou.lock(); defer { verrou.unlock() }; let s = ServeurFactice(); liste.append(s); return s }
        var nombre: Int { verrou.lock(); defer { verrou.unlock() }; return liste.count }
        func serveur(_ i: Int) -> ServeurFactice { verrou.lock(); defer { verrou.unlock() }; return liste[i] }
    }

    private func banc(jeton: String? = "JETON", entites: Set<String> = ["light.salon", "lock.porte"],
                      attributs: [String] = ["brightness"]) -> Banc {
        let horloge = HorlogeManuelle(), rapports = Rapports(), serveurs = Serveurs()
        let config = PasserelleAbonnement.Configuration(url: url, jeton: { jeton }, attributs: attributs, entites: entites)
        let p = PasserelleAbonnement(configuration: config, fabrique: { _ in serveurs.nouveau() },
                                     maintenant: { horloge.maintenant() }, dormir: { try await horloge.dormir($0) },
                                     rapport: { rapports.ajouter($0) })
        return Banc(passerelle: p, horloge: horloge, rapports: rapports, serveurs: serveurs)
    }

    /// Joue la poignée de main et l'abonnement jusqu'à « connectée », puis l'instantané.
    private func connecter(_ b: Banc, serveur i: Int = 0) async throws -> ServeurFactice {
        #expect(await attendre { b.serveurs.nombre > i })
        let s = b.serveurs.serveur(i)
        s.dire(#"{"type":"auth_required","ha_version":"2025.1.0"}"#)
        #expect(await attendre { s.messagesRecus.count >= 1 })
        s.dire(#"{"type":"auth_ok","ha_version":"2025.1.0"}"#)
        #expect(await attendre { s.messagesRecus.contains { $0.contains("subscribe_entities") } })
        return s
    }

    private func instantane(_ s: ServeurFactice, id: Int) {
        s.dire(#"{"id":"# + "\(id)" + #","type":"result","success":true,"result":null}"#)
        s.dire(#"{"id":"# + "\(id)" + #","type":"event","event":{"a":{"light.salon":{"s":"on","a":{"brightness":200,"friendly_name":"S"}},"#
               + #""lock.porte":{"s":"locked","a":{}}}}}"#)
    }

    @Test("la poignée de main, l'abonnement filtré, puis « connectée »")
    func connexion() async throws {
        let b = banc()
        await b.passerelle.demarrer()
        let s = try await connecter(b)
        // Le jeton part dans l'authentification, une fois ; l'abonnement ne nomme que les entités affichées, dans l'ordre.
        #expect(s.messagesRecus[0] == #"{"access_token":"JETON","type":"auth"}"#)
        #expect(s.messagesRecus[1] == #"{"entity_ids":["light.salon","lock.porte"],"id":1,"type":"subscribe_entities"}"#)
        instantane(s, id: 1)
        #expect(await attendre { b.rapports.tous.contains(.connectee) })
        await b.passerelle.arreter()
    }

    private func groupes(_ b: Banc) -> [(Set<String>, Data?)] {
        b.rapports.tous.compactMap { r -> (Set<String>, Data?)? in if case .changements(let ids, let e) = r { (ids, e) } else { nil } }
    }

    @Test("l'instantané ne réveille pas le plugin ; un changement isolé le réveille TOUT DE SUITE, une seule fois, miroir entier")
    func changementIsole() async throws {
        let b = banc()
        await b.passerelle.demarrer()
        let s = try await connecter(b)
        instantane(s, id: 1)
        #expect(await attendre { b.rapports.tous.contains(.connectee) })
        #expect(groupes(b).isEmpty, "l'instantané n'est pas un changement")

        s.dire(#"{"id":1,"type":"event","event":{"c":{"light.salon":{"+":{"s":"off","a":{"brightness":0}}}}}}"#)
        // Aucune seconde ne passe : l'horloge est à la main. C'est le bord montant, pas un minuteur.
        #expect(await attendre { groupes(b).count == 1 })
        let g = groupes(b)
        #expect(g[0].0 == ["light.salon"])
        let evenement = try #require(g[0].1)
        #expect(String(decoding: evenement, as: UTF8.self)
                == #"{"changees":["light.salon"],"entites":{"light.salon":{"a":{"brightness":0},"s":"off"},"lock.porte":{"a":{},"s":"locked"}},"type":"homeassistant"}"#)

        // Un évènement qui ne change rien d'affiché : pas de réveil ; et rien n'est resté en attente après le service.
        s.dire(#"{"id":1,"type":"event","event":{"c":{"light.salon":{"+":{"lu":1.0}}}}}"#)
        b.horloge.avancer(de: 2)
        try await Task.sleep(for: .milliseconds(100))
        #expect(groupes(b).count == 1, "pas de relecture finale derrière un changement isolé")
        await b.passerelle.arreter()
    }

    @Test("une scène : la première lampe se lit tout de suite, les autres font UNE relecture, 300 ms après la dernière")
    func scene() async throws {
        let b = banc()
        await b.passerelle.demarrer()
        let s = try await connecter(b)
        instantane(s, id: 1)
        #expect(await attendre { b.rapports.tous.contains(.connectee) })

        s.dire(#"{"id":1,"type":"event","event":{"c":{"light.salon":{"+":{"s":"off","a":{"brightness":0}}}}}}"#)
        #expect(await attendre { groupes(b).count == 1 })
        s.dire(#"{"id":1,"type":"event","event":{"c":{"lock.porte":{"+":{"s":"unlocked"}}}}}"#)
        // Un évènement qui ne change rien d'affiché : pas de réveil.
        s.dire(#"{"id":1,"type":"event","event":{"c":{"light.salon":{"+":{"lu":1.0}}}}}"#)
        #expect(await attendre { b.horloge.nombreDeDormeurs >= 2 }, "le ping de maintien et le minuteur d'antirebond dorment")

        b.horloge.avancer(de: 0.1)
        try await Task.sleep(for: .milliseconds(50))
        #expect(groupes(b).count == 1, "300 ms ne sont pas passées depuis le dernier changement")
        b.horloge.avancer(de: 0.3)
        #expect(await attendre { groupes(b).count == 2 })

        let g = groupes(b)
        #expect(g[1].0 == ["lock.porte"])
        let evenement = try #require(g[1].1)
        #expect(String(decoding: evenement, as: UTF8.self)
                == #"{"changees":["lock.porte"],"entites":{"light.salon":{"a":{"brightness":0},"s":"off"},"lock.porte":{"a":{},"s":"unlocked"}},"type":"homeassistant"}"#)
        await b.passerelle.arreter()
    }

    @Test("un jeton refusé arrête tout : une seule tentative, jamais de réessai (HA bannit les adresses)")
    func jetonRefuse() async throws {
        let b = banc()
        await b.passerelle.demarrer()
        #expect(await attendre { b.serveurs.nombre > 0 })
        let s = b.serveurs.serveur(0)
        s.dire(#"{"type":"auth_required"}"#)
        #expect(await attendre { s.messagesRecus.count >= 1 })
        s.dire(#"{"type":"auth_invalid","message":"Invalid access token or password"}"#)
        #expect(await attendre { b.rapports.tous.contains(.jetonRefuse) })
        b.horloge.avancer(de: 3600)
        try await Task.sleep(for: .milliseconds(50))
        #expect(b.serveurs.nombre == 1, "aucune réouverture")
        #expect(b.rapports.tous == [.jetonRefuse])
        await b.passerelle.arreter()
    }

    @Test("un jeton pas posé ne s'envoie pas : la connexion échoue et se rouvre plus tard")
    func jetonAbsent() async throws {
        let b = banc(jeton: nil)
        await b.passerelle.demarrer()
        #expect(await attendre { b.serveurs.nombre > 0 })
        b.serveurs.serveur(0).dire(#"{"type":"auth_required"}"#)
        #expect(await attendre { b.rapports.tous.contains(.deconnectee(phrase: "Le jeton n'est pas posé.", retard: 1)) })
        #expect(b.serveurs.serveur(0).messagesRecus.isEmpty, "rien n'est parti")
        await b.passerelle.arreter()
    }

    @Test("la connexion tombée se rouvre à 1 s, puis 2 s ; l'état d'avant est oublié")
    func reconnexion() async throws {
        let b = banc()
        await b.passerelle.demarrer()
        let s = try await connecter(b)
        instantane(s, id: 1)
        #expect(await attendre { b.rapports.tous.contains(.connectee) })
        s.couper()
        #expect(await attendre { b.rapports.tous.contains { if case .deconnectee(_, 1) = $0 { true } else { false } } })
        #expect(b.serveurs.nombre == 1)
        #expect(await attendre { b.horloge.nombreDeDormeurs >= 1 })
        b.horloge.avancer(de: 1)
        let s2 = try await connecter(b, serveur: 1)
        // Une connexion tombée avant d'avoir été confirmée n'a pas « tenu » : le retard double, 2 s.
        s2.couper()
        #expect(await attendre { b.rapports.tous.contains { if case .deconnectee(_, 2) = $0 { true } else { false } } })
        await b.passerelle.arreter()
    }

    @Test("un serveur qui ne dit rien à l'ouverture : délai dépassé, la connexion se rouvre")
    func poigneeSansReponse() async throws {
        let b = banc()
        await b.passerelle.demarrer()
        #expect(await attendre { b.serveurs.nombre > 0 && b.horloge.nombreDeDormeurs >= 1 })
        b.horloge.avancer(de: 11)
        #expect(await attendre { b.rapports.tous.contains(.deconnectee(phrase: "Le serveur n'a pas répondu à temps.", retard: 1)) })
        await b.passerelle.arreter()
    }

    @Test("le ping de maintien : une connexion qui ne répond à rien est fermée")
    func pingSansReponse() async throws {
        let b = banc()
        await b.passerelle.demarrer()
        let s = try await connecter(b)
        instantane(s, id: 1)
        #expect(await attendre { b.rapports.tous.contains(.connectee) })
        #expect(await attendre { b.horloge.nombreDeDormeurs >= 1 })
        b.horloge.avancer(de: 56)
        #expect(await attendre { s.messagesRecus.contains { $0.contains(#""type":"ping""#) } })
        #expect(await attendre { b.horloge.nombreDeDormeurs >= 1 })
        b.horloge.avancer(de: 11)
        #expect(await attendre { s.estFerme }, "pas un message depuis le ping : morte")
        await b.passerelle.arreter()
    }

    @Test("changer les entités affichées refait l'abonnement avec la nouvelle liste")
    func suivre() async throws {
        let b = banc()
        await b.passerelle.demarrer()
        let s = try await connecter(b)
        instantane(s, id: 1)
        #expect(await attendre { b.rapports.tous.contains(.connectee) })
        await b.passerelle.suivre(["light.salon", "sensor.salle"])
        #expect(await attendre { s.messagesRecus.contains { $0.contains("unsubscribe_events") } })
        #expect(await attendre { s.messagesRecus.filter { $0.contains("subscribe_entities") }.count == 2 })
        #expect(s.messagesRecus.last?.contains(#"["light.salon","sensor.salle"]"#) == true)
        // La même liste ne refait rien.
        await b.passerelle.suivre(["light.salon", "sensor.salle"])
        try await Task.sleep(for: .milliseconds(30))
        #expect(s.messagesRecus.filter { $0.contains("subscribe_entities") }.count == 2)
        await b.passerelle.arreter()
    }
}

// MARK: - Le vrai transport face à une redirection (revue de 19e6b1d : A3)

/// Le jeton part par un MESSAGE, une fois la connexion ouverte : une session qui suit la redirection de la poignée de main
/// l'enverrait à l'adresse que le serveur désigne. Ces essais jouent le VRAI `TransportURLSession` contre deux serveurs de la
/// boucle locale : le premier redirige, le second ne doit jamais être joint.
@Suite("Le transport WebSocket : une redirection de la poignée de main n'est pas suivie", .serialized)
struct RedirectionDuTransportTests {

    /// Un serveur qui redirige vers un second, et ce second (qui compte ce qu'on lui fait faire).
    private func deuxServeurs(schema: String = "ws") async throws -> (source: ServeurLoopback, ailleurs: ServeurLoopback) {
        let ailleurs = try await ServeurLoopback.demarrer()
        let source = try await ServeurLoopback.demarrer(.init(statut: 302, location: "\(schema)://127.0.0.1:\(ailleurs.port)/api/websocket"))
        return (source, ailleurs)
    }

    @Test("le transport : la redirection n'est pas suivie, et le dit par une erreur propre", arguments: ["ws", "http"])
    func transport(_ schemaCible: String) async throws {
        let (source, ailleurs) = try await deuxServeurs(schema: schemaCible)
        defer { source.arreter(); ailleurs.arreter() }
        let t = TransportURLSession(url: try #require(URL(string: "ws://127.0.0.1:\(source.port)/api/websocket")))
        defer { t.fermer() }
        do {
            _ = try await t.recevoir()
            Issue.record("un message est venu d'une connexion redirigée")
        } catch is RedirectionRefusee {
        } catch {
            Issue.record("l'échec n'est pas dit comme une redirection refusée : \(error)")
        }
        #expect(source.requetes == 1)
        #expect(ailleurs.requetes == 0, "la redirection a été suivie : le serveur désigné a reçu \(ailleurs.requetes) requête(s)")
    }

    @Test("la passerelle : le jeton n'est même pas demandé, et la phrase dit que la connexion a été déplacée")
    func passerelle() async throws {
        let (source, ailleurs) = try await deuxServeurs()
        defer { source.arreter(); ailleurs.arreter() }
        let rapports = Rapports()
        let jetonDemande = Compteur()
        let config = PasserelleAbonnement.Configuration(
            url: try #require(URL(string: "ws://127.0.0.1:\(source.port)/api/websocket")),
            jeton: { jetonDemande.incrementer(); return "jeton-fictif-ws" })
        let p = PasserelleAbonnement(configuration: config, fabrique: TransportURLSession.fabrique,
                                     dormir: { _ in try await Task.sleep(for: .seconds(3600)) }, rapport: { rapports.ajouter($0) })
        await p.demarrer()
        defer { Task { await p.arreter() } }
        #expect(await attendre({ rapports.tous.contains { if case .deconnectee = $0 { return true } else { return false } } }),
                "aucun rapport de connexion tombée : \(rapports.tous)")
        guard case .deconnectee(let phrase, _) = rapports.tous.first(where: { if case .deconnectee = $0 { return true } else { return false } }) else {
            Issue.record("pas de rapport"); return
        }
        #expect(phrase.contains("redirigé"), "\(phrase)")
        #expect(!phrase.contains("jeton-fictif-ws"))
        #expect(jetonDemande.valeur == 0, "le jeton a été lu pour une connexion redirigée")
        #expect(ailleurs.requetes == 0, "la redirection a été suivie")
    }
}

/// Un compteur de bancs, sûr entre tâches.
private final class Compteur: @unchecked Sendable {
    private let verrou = NSLock()
    private var n = 0
    func incrementer() { verrou.withLock { n += 1 } }
    var valeur: Int { verrou.withLock { n } }
}
