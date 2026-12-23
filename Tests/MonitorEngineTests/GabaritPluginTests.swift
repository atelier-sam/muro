// GabaritPluginTests.swift
//
// Les gabarits d'adresse `{reglage.cle}` d'un plugin http de schéma 2 (V1 §1.1) : ce que la personne tape ne sort
// jamais du chemin ni de la requête qu'on lui a réservés. Chaque tentative d'échappement a son test, et chaque
// règle son témoin (le cas voisin qui doit passer).

import Foundation
import Testing
@testable import MonitorEngine

private func http(_ url: String, reglages: [[String: Any]]) throws -> ManifestePlugin {
    try manifesteV2(reglages: reglages, transport: ["type": "http", "url": url])
}

private func adresse(_ m: ManifestePlugin) -> String {
    if case .http(let u) = m.transport { return u }
    return ""
}

@Suite("Gabarits d'adresse : encodage et site")
struct GabaritPluginTests {

    @Test("seuls A-Z a-z 0-9 - . _ ~ restent tels quels, le reste est pourcentage-encodé en UTF-8")
    func encodage() {
        #expect(GabaritPlugin.encoder("light.salon") == "light.salon")
        #expect(GabaritPlugin.encoder("a b") == "a%20b")
        #expect(GabaritPlugin.encoder("a/b?c=d&e#f") == "a%2Fb%3Fc%3Dd%26e%23f")
        #expect(GabaritPlugin.encoder("x@evil.com") == "x%40evil.com")
        #expect(GabaritPlugin.encoder("é") == "%C3%A9")
        #expect(GabaritPlugin.encoder("100%") == "100%25")
        #expect(GabaritPlugin.encoder("{reglage.autre}") == "%7Breglage.autre%7D", "une valeur n'est pas un gabarit : pas de seconde passe")
        #expect(GabaritPlugin.encoder("") == "")
    }

    @Test("les clés citées, dans l'ordre et sans doublon")
    func cles() {
        #expect(GabaritPlugin.cles(dans: "http://nas.local/{reglage.a}/x?e={reglage.b}&f={reglage.a}") == ["a", "b"])
        #expect(GabaritPlugin.cles(dans: "http://nas.local/api").isEmpty)
    }

    @Test("une valeur dans le chemin ou la requête est encodée : elle ne change ni le site, ni le chemin, ni la requête")
    func valeurEncodee() throws {
        let m = try http("http://nas.local:8123/api/states/{reglage.entite}?room={reglage.piece}", reglages: [
            ["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true],
            ["cle": "piece", "type": "texte", "libelle": "Pièce", "requis": true],
        ])
        var e = ExemplairePlugin(plugin: "maison", id: "salon")
        e.valeurs = ["entite": .texte("light.salon"), "piece": .texte("a&b=c d")]
        let lue = try e.adresseDeLecture(manifeste: m, url: adresse(m)).get()
        #expect(lue == "http://nas.local:8123/api/states/light.salon?room=a%26b%3Dc%20d")
    }

    @Test("des valeurs hostiles ne déplacent jamais le site")
    func valeursHostiles() throws {
        let m = try http("http://nas.local/api/{reglage.x}", reglages: [["cle": "x", "type": "texte", "libelle": "X", "requis": true]])
        // « ..//evil.example » en faisait partie : il porte un morceau « .. », refusé depuis la re-revue du 26/11/2026
        // (`remonteesNoyeesDansLeChemin`) ; il n'atteignait déjà pas le site, il n'atteint plus rien.
        for hostile in ["@evil.example", "evil.example/", "x\r\nHost: evil.example", "x#@evil.example",
                        "\\\\evil.example", "http://evil.example", "x?@evil.example", "%2F%2Fevil.example"] {
            var e = ExemplairePlugin(plugin: "maison", id: "salon")
            e.valeurs["x"] = .texte(hostile)
            let lue = try e.adresseDeLecture(manifeste: m, url: adresse(m)).get()
            #expect(URL(string: lue)?.host == "nas.local", "« \(hostile) » → \(lue)")
            #expect(lue.hasPrefix("http://nas.local/api/"), "« \(hostile) » → \(lue)")
        }
    }

    @Test("« . » et « .. » ne remontent pas le chemin : refusés ; leurs voisins passent")
    func pointsRefuses() throws {
        let m = try http("http://nas.local/api/{reglage.x}/etat", reglages: [["cle": "x", "type": "texte", "libelle": "Dossier", "requis": true]])
        for valeur in [".", ".."] {
            var e = ExemplairePlugin(plugin: "maison", id: "salon")
            e.valeurs["x"] = .texte(valeur)
            #expect(e.adresseDeLecture(manifeste: m, url: adresse(m)) == .failure(.valeurIllisible("Dossier")), "« \(valeur) »")
        }
        for voisin in ["...", ".a", "a.", "v1.2"] {
            var e = ExemplairePlugin(plugin: "maison", id: "salon")
            e.valeurs["x"] = .texte(voisin)
            #expect(try e.adresseDeLecture(manifeste: m, url: adresse(m)).get() == "http://nas.local/api/\(voisin)/etat")
        }
    }

    @Test("dans le chemin, un morceau « . » ou « .. » est refusé même noyé dans une valeur (`../autre`, `a\\..\\b`) ; les voisins passent")
    func remonteesNoyeesDansLeChemin() throws {
        let m = try http("http://nas.local/api/{reglage.x}/etat", reglages: [["cle": "x", "type": "texte", "libelle": "Dossier", "requis": true]])
        // `../autre` s'encode `..%2Fautre` : un serveur qui décode `%2F` AVANT de normaliser lirait « .. » puis « autre ».
        for valeur in ["../autre", "autre/..", "a/../b", "a/./b", "./x", "x/.", "a\\..\\b", "..\\autre", ".\\x", "a/b/../../c", "..//evil.example"] {
            var e = ExemplairePlugin(plugin: "maison", id: "salon")
            e.valeurs["x"] = .texte(valeur)
            #expect(e.adresseDeLecture(manifeste: m, url: adresse(m)) == .failure(.valeurIllisible("Dossier")), "« \(valeur) »")
        }
        // Témoins : un séparateur seul, des points collés à d'autres signes, des morceaux vides ne remontent rien.
        let attendus = ["a/b": "a%2Fb", "a//b": "a%2F%2Fb", "x/": "x%2F", "/x": "%2Fx", "a\\b": "a%5Cb", "..a/b": "..a%2Fb",
                        "a/.b": "a%2F.b", "a./b": "a.%2Fb", ".../x": "...%2Fx", "v1.2/x": "v1.2%2Fx", "...": "...", ".a": ".a", "a.": "a.", "v1.2": "v1.2"]
        for (valeur, encodee) in attendus {
            var e = ExemplairePlugin(plugin: "maison", id: "salon")
            e.valeurs["x"] = .texte(valeur)
            #expect(try e.adresseDeLecture(manifeste: m, url: adresse(m)).get() == "http://nas.local/api/\(encodee)/etat", "« \(valeur) »")
        }
    }

    @Test("dans la requête et le fragment fixe, « . » n'est qu'un texte : l'encodage habituel suffit, rien n'est refusé")
    func pointsAdmisDansLaRequete() throws {
        let reglages: [[String: Any]] = [["cle": "x", "type": "texte", "libelle": "Suffixe", "requis": true],
                                         ["cle": "y", "type": "texte", "libelle": "Dossier", "requis": true]]
        // Requête seule : `?suffixe={reglage.x}` avec « . » marchait avant la correction de 19e6b1d.
        let requete = try http("http://nas.local/api?suffixe={reglage.x}", reglages: reglages)
        for (valeur, encodee) in [".": ".", "..": "..", "../autre": "..%2Fautre", "a/../b": "a%2F..%2Fb", "a\\..\\b": "a%5C..%5Cb"] {
            var e = ExemplairePlugin(plugin: "maison", id: "salon")
            e.valeurs["x"] = .texte(valeur)
            #expect(try e.adresseDeLecture(manifeste: requete, url: adresse(requete)).get() == "http://nas.local/api?suffixe=\(encodee)", "« \(valeur) »")
        }
        // Une barre écrite DANS la requête ne la fait pas redevenir un chemin.
        let barre = try http("http://nas.local/api?p=/{reglage.x}", reglages: reglages)
        var e = ExemplairePlugin(plugin: "maison", id: "salon")
        e.valeurs["x"] = .texte("..")
        #expect(try e.adresseDeLecture(manifeste: barre, url: adresse(barre)).get() == "http://nas.local/api?p=/..")
        // Un fragment fixe derrière la requête non plus.
        let fragment = try http("http://nas.local/api?suffixe={reglage.x}#haut", reglages: reglages)
        #expect(try e.adresseDeLecture(manifeste: fragment, url: adresse(fragment)).get() == "http://nas.local/api?suffixe=..#haut")

        // Chemin ET requête : seule la valeur du CHEMIN est jugée comme un chemin.
        let deux = try http("http://nas.local/api/{reglage.y}/etat?suffixe={reglage.x}", reglages: reglages)
        var dans = ExemplairePlugin(plugin: "maison", id: "salon")
        dans.valeurs = ["x": .texte("."), "y": .texte("salon")]
        #expect(try dans.adresseDeLecture(manifeste: deux, url: adresse(deux)).get() == "http://nas.local/api/salon/etat?suffixe=.")
        dans.valeurs = ["x": .texte("salon"), "y": .texte("../autre")]
        #expect(dans.adresseDeLecture(manifeste: deux, url: adresse(deux)) == .failure(.valeurIllisible("Dossier")))
    }

    @Test("un réglage dans le fragment (#…) est refusé dès le manifeste : il ne partirait jamais au serveur")
    func fragmentRefuse() throws {
        let reglage: [String: Any] = ["cle": "mode", "type": "texte", "libelle": "Mode", "requis": true]
        #expect(throws: ErreurContrat.self) { _ = try http("http://nas.local/etat#{reglage.mode}", reglages: [reglage]) }
        #expect(throws: ErreurContrat.self) { _ = try http("http://nas.local/etat?a=1#x-{reglage.mode}", reglages: [reglage]) }
        // Témoin : le même réglage dans la requête, devant un fragment fixe, est permis.
        _ = try http("http://nas.local/etat?mode={reglage.mode}#haut", reglages: [reglage])
    }

    @Test("un réglage manquant : une phrase, jamais une adresse à moitié formée")
    func reglageManquant() throws {
        let m = try http("http://nas.local/api/{reglage.x}", reglages: [["cle": "x", "type": "texte", "libelle": "Entité", "requis": true]])
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        guard case .failure(let echec) = e.adresseDeLecture(manifeste: m, url: adresse(m)) else { Issue.record("attendu : un échec"); return }
        #expect(echec == .reglageManquant("Entité"))
        #expect(echec.phrase.contains("Entité"))
    }

    @Test("le site peut être TOUT entier un réglage d'adresse : c'est la personne qui le choisit")
    func siteChoisi() throws {
        let m = try http("http://{reglage.serveur}/api/states", reglages: [reglageAdresse])
        var e = ExemplairePlugin(plugin: "maison", id: "salon")
        e.valeurs["serveur"] = .texte("nas.local:8123")
        #expect(try e.adresseDeLecture(manifeste: m, url: adresse(m)).get() == "http://nas.local:8123/api/states")
        #expect(e.hotesAutorises(manifeste: m) == [HoteAutorise(hote: "nas.local", port: 8123)])
        // Le jeton au milieu d'un site (« http://api.{reglage.x}.fr ») est refusé dès le manifeste.
        #expect(throws: ErreurContrat.self) {
            _ = try http("http://api.{reglage.serveur}/x", reglages: [reglageAdresse])
        }
        // Un site cité par un réglage qui n'est PAS une adresse : refusé aussi.
        #expect(throws: ErreurContrat.self) {
            _ = try http("http://{reglage.entite}/x", reglages: [reglageEntite])
        }
    }

    @Test("l'adresse du manifeste ne désigne jamais seule un autre site : tout hôte hors liste est refusé")
    func hoteHorsListe() throws {
        let m = try http("http://nas.local/api/{reglage.x}", reglages: [["cle": "x", "type": "texte", "libelle": "X", "requis": true]])
        var e = ExemplairePlugin(plugin: "maison", id: "salon")
        e.valeurs["x"] = .texte("a")
        // Témoin : l'adresse du manifeste passe.
        #expect(throws: Never.self) { _ = try e.adresseDeLecture(manifeste: m, url: "http://nas.local/api/a").get() }
        // Un autre site, même sur le même domaine ou un autre port : refusé, dit en phrase.
        for autre in ["http://evil.example/api/a", "http://nas.local:9999/api/a", "http://sub.nas.local/api/a", "https://nas.local.evil.example/a"] {
            guard case .failure(let echec) = e.adresseDeLecture(manifeste: m, url: autre) else { Issue.record("\(autre) aurait dû être refusé"); continue }
            guard case .hoteNonAutorise = echec else { Issue.record("\(autre) : \(echec)"); continue }
            #expect(echec.phrase.contains("n'est pas l'un de ceux"))
        }
    }

    @Test("les sites choisis par la personne s'ajoutent à ceux du manifeste, pour CET exemplaire seulement")
    func sitesParExemplaire() throws {
        let m = try http("https://api.exemple.fr/v1/{reglage.x}", reglages: [
            ["cle": "x", "type": "texte", "libelle": "X", "requis": true], reglageAdresse,
        ])
        var salon = ExemplairePlugin(plugin: "maison", id: "salon"); salon.valeurs["serveur"] = .texte("nas.local:8123")
        let cave = ExemplairePlugin(plugin: "maison", id: "cave")
        #expect(salon.hotesAutorises(manifeste: m) == [HoteAutorise(hote: "api.exemple.fr", port: nil), HoteAutorise(hote: "nas.local", port: 8123)])
        #expect(cave.hotesAutorises(manifeste: m) == [HoteAutorise(hote: "api.exemple.fr", port: nil)], "la cave n'hérite pas du site du salon")
    }

    @Test("une adresse remplie plus longue que la borne est refusée")
    func tropLong() throws {
        let m = try http("http://nas.local/{reglage.x}", reglages: [["cle": "x", "type": "texte", "libelle": "X", "requis": true]])
        var e = ExemplairePlugin(plugin: "maison", id: "salon")
        // 400 « é » (le formulaire en borne 200, mais un fichier édité à la main n'est pas borné) = 2 400 caractères
        // après encodage « %C3%A9 » : plus que la borne de 2 048 d'une adresse.
        e.valeurs["x"] = .texte(String(repeating: "é", count: 400))
        // Témoin : 200 « é » tiennent (1 200 caractères).
        var court = ExemplairePlugin(plugin: "maison", id: "salon"); court.valeurs["x"] = .texte(String(repeating: "é", count: 200))
        #expect(throws: Never.self) { _ = try court.adresseDeLecture(manifeste: m, url: adresse(m)).get() }
        guard case .failure(let echec) = e.adresseDeLecture(manifeste: m, url: adresse(m)) else { Issue.record("attendu : trop long"); return }
        #expect(echec == .tropLong)
    }

    @Test("schéma 1 : l'adresse est lue telle quelle, accolades comprises, comme avant")
    func schemaUn() throws {
        let m = try manifesteV2(transport: ["type": "http", "url": "http://nas.local/api/{reglage.entite}"], schema: 1)
        let e = ExemplairePlugin.virtuel(plugin: "maison")
        #expect(try e.adresseDeLecture(manifeste: m, url: adresse(m)).get() == "http://nas.local/api/{reglage.entite}")
    }
}
