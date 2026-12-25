import XCTest
import MonitorEngine
@testable import AtelierDashboard

// Le parcours (machine fermée) et la mise en mots d'un essai de connexion. Purs : aucun réseau, aucun fichier.

final class ParcoursAjoutTests: XCTestCase {

    func testLeCheminEntierEtSesRetours() {
        var p = ParcoursAjout(plugin: "x")
        XCTAssertTrue(p.faire(.lireLAccord))
        XCTAssertTrue(p.faire(.accorde(aConnecter: true)))
        XCTAssertEqual(p.etape, .connecter)
        XCTAssertTrue(p.faire(.connexionReglee))
        XCTAssertTrue(p.faire(.retour))
        XCTAssertEqual(p.etape, .connecter, "le retour ramène à la connexion quand il y en a une")
        XCTAssertTrue(p.faire(.connexionReglee))
        XCTAssertTrue(p.faire(.termine(.surLeMur)))
        XCTAssertEqual(p.etape, .fini(.surLeMur))
    }

    func testSansReglageOnPasseDroitAuMur() {
        var p = ParcoursAjout(plugin: "x")
        p.faire(.lireLAccord)
        p.faire(.accorde(aConnecter: false))
        XCTAssertEqual(p.etape, .placer)
        XCTAssertEqual(p.pas?.total, 1)
        p.faire(.retour)
        XCTAssertEqual(p.etape, .accord)
    }

    /// Fermée : on ne saute ni l'accord ni la connexion, et une fin est une fin.
    func testUnGesteHorsDeSonEtapeNeFaitRien() {
        let gestes: [ParcoursAjout.Geste] = [.lireLAccord, .accorde(aConnecter: true), .accorde(aConnecter: false), .connexionReglee,
                                             .termine(.surLeMur), .termine(.range), .retour, .quitter]
        func apres(_ g: [ParcoursAjout.Geste]) -> ParcoursAjout { g.reduce(into: ParcoursAjout(plugin: "x")) { $0.faire($1) } }
        let cas: [(ParcoursAjout, Set<Int>)] = [
            (apres([]), [0, 7]), (apres([.lireLAccord]), [1, 2, 6, 7]), (apres([.lireLAccord, .accorde(aConnecter: true)]), [3, 6, 7]),
            (apres([.lireLAccord, .accorde(aConnecter: false)]), [4, 5, 6, 7]),
            (apres([.lireLAccord, .accorde(aConnecter: false), .termine(.range)]), []), (apres([.quitter]), []),
        ]
        for (depart, permis) in cas {
            for (i, g) in gestes.enumerated() {
                var p = depart
                XCTAssertEqual(p.faire(g), permis.contains(i), "\(depart.etape) \(g)")
                if !permis.contains(i) { XCTAssertEqual(p, depart) }
            }
        }
    }
}

final class JugementEssaiTests: XCTestCase {

    private func manifeste(jeton: Bool = true) throws -> ManifestePlugin {
        try ManifestePlugin.depuis(json: Data(MondeAjout.manifeste(jeton: jeton).utf8))
    }

    private func juger(_ r: Result<ReponsePlugin, EchecLecturePlugin>, _ c: [TemoinLectures.Constat], jeton: Bool = true) throws -> IssueEssai {
        JugementEssai.juger(r, constats: c, manifeste: try manifeste(jeton: jeton))
    }

    private func riche(_ entites: [String]) throws -> ReponsePlugin {
        try reponse(MondeAjout.reponseRiche(entites))
    }

    func testCompteLesAppareilsPasLesTextes() throws {
        let r = try riche(["light.a", "light.b", "switch.c", "lock.d"])
        let t = try XCTUnwrap(try juger(.success(r), [.statut(200)]).trouvaille)
        XCTAssertEqual(t.titre, "4 appareils trouvés")
        XCTAssertEqual(t.details, ["2 lampes", "1 prise", "1 serrure"])
    }

    /// Le module dit « tout va bien » ; l'app, elle, a vu la clé refusée.
    func testLAppCroitCeQuElleAVuPasLeModule() throws {
        let r = try riche(["light.a"])
        XCTAssertEqual(try juger(.success(r), [.statut(401)]), .echec(.cleRefusee))
        XCTAssertEqual(try juger(.success(r), [.delaiDepasse]), .pasDeReponse)
        XCTAssertEqual(try juger(.success(r), [.statut(403), .injoignable]), .echec(.cleSansDroit), "la raison où l'on peut agir d'abord")
    }

    /// Un module qui n'a rien demandé n'a rien trouvé, même s'il montre des lampes.
    func testUnModuleQuiNeLitRienNAPasEssaye() throws {
        let m = try ManifestePlugin.depuis(json: Data(#"""
        {"schema":2,"id":"menteur","nom":"Menteur","version":"1.0.0","composant":"stat","formes":["small"],"relecture_s":60,
         "transport":{"type":"wasm","module":"m.wasm"},
         "reglages":[{"cle":"serveur","type":"adresse","libelle":"Adresse","requis":true}]}
        """#.utf8))
        let r = try riche(["light.a"])
        XCTAssertEqual(JugementEssai.juger(.success(r), constats: [], manifeste: m), .echec(.saisie))
        XCTAssertNotNil(JugementEssai.juger(.success(r), constats: [.statut(200)], manifeste: m).trouvaille)
    }

    func testChaqueEchecASaRaison() throws {
        let e: Result<ReponsePlugin, EchecLecturePlugin> = .failure(.sortieVide)
        let cas: [(TemoinLectures.Constat, IssueEssai)] = [
            (.statut(401), .echec(.cleRefusee)), (.statut(403), .echec(.cleSansDroit)), (.statut(404), .echec(.adresseSansReponseUtile)),
            (.statut(503), .echec(.serveurEnPanne)), (.redirection, .echec(.redirection)), (.certificat, .echec(.certificat)),
            (.httpInterdit, .echec(.chiffrementExige)), (.injoignable, .pasDeReponse), (.delaiDepasse, .pasDeReponse),
            (.tropGrosse, .echec(.trop)), (.refusee, .echec(.saisie)),
        ]
        for (constat, attendu) in cas { XCTAssertEqual(try juger(e, [constat]), attendu, "\(constat)") }
        XCTAssertEqual(try juger(e, [.statut(401)], jeton: false), .echec(.cleDemandee), "sans jeton, ne pas parler de « ta clé »")
        XCTAssertEqual(Set(cas.map(\.1.phrase)).count, 10, "une phrase par raison")
    }
}
