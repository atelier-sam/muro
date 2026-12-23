// ValeursCommandeTests.swift
//
// La VALEUR d'un geste (commandes à valeur, V1.7) : « luminosité = 63 % », « consigne = 20,5 ° ». L'hôte borne et arrondit
// la valeur au pas du paramètre déclaré, que le geste soit juste, énorme ou infini ; la valeur tombe dans le corps de la
// commande à la place de `{valeur.nom}`, nombre si le gabarit est seul, texte s'il est mêlé à du texte.
//
//  - les VECTEURS D'OR `valeurs-commande.json` (bornes, pas, moitié vers le haut, décimaux exacts, déclarations
//    refusées), les mêmes que lit le SDK Rust : l'attendu a été calculé À LA MAIN ;
//  - des PROPRIÉTÉS sur des milliers de gestes : toujours dans les bornes, toujours une marche de la grille, stable
//    (borner une valeur déjà bornée ne la change pas), monotone (plus le geste monte, plus la valeur monte) ;
//  - la requête formée par `preparer` : le corps porte la valeur BORNÉE, jamais le geste brut ; une commande à valeur sans
//    geste ne part pas ; un geste infini non plus.
//
// Aucun réseau ici : `preparer` ne fait que former la requête.

import Foundation
import Testing
@testable import MonitorEngine

private func declaration(_ brut: [String: Any]) throws -> ParametrePlugin {
    let octets = try JSONSerialization.data(withJSONObject: brut, options: [])
    return try ParametrePlugin.depuis(json: try JSONLu.parser(octets, tailleMax: 4096))
}

@Suite("Valeur d'un geste : bornes, pas, corps de la commande")
struct ValeursCommandeTests {

    @Test("vecteurs d'or : la valeur que l'hôte tire d'un geste, et les déclarations refusées")
    func vecteursDOr() throws {
        let tous = try VecteursPlugin.cas("valeurs-commande.json")
        #expect(tous.count >= 45, "le fichier de vecteurs a perdu des cas")
        var bornes = 0
        for c in tous {
            let nom = c["nom"] as? String ?? "?"
            let octets: Data
            if let t = c["parametre_texte"] as? String {
                octets = Data(t.utf8)
            } else {
                octets = try JSONSerialization.data(withJSONObject: try #require(c["parametre"]), options: [.fragmentsAllowed])
            }
            let attendu = try #require(c["attendu"] as? [String: Any])
            let lue: Result<ParametrePlugin, ErreurContrat>
            do { lue = .success(try ParametrePlugin.depuis(json: try JSONLu.parser(octets, tailleMax: 4096))) }
            catch { lue = .failure(error) }

            if let code = attendu["erreur"] as? String {
                guard case .failure(let e) = lue else { Issue.record("\(nom) : déclaration acceptée, devait être refusée"); continue }
                #expect(e.code.rawValue == code, "\(nom) : \(e.code.rawValue) (\(e.detail ?? "-"))")
                continue
            }
            guard case .success(let p) = lue else {
                Issue.record("\(nom) : déclaration refusée : \(lue)")
                continue
            }
            let geste: Double
            switch c["geste_texte"] as? String {
            case "nan": geste = .nan
            case "inf": geste = .infinity
            case "-inf": geste = -.infinity
            case .some(let autre): Issue.record("\(nom) : geste_texte inconnu \(autre)"); continue
            case nil: geste = try #require((c["geste"] as? NSNumber)?.doubleValue, "\(nom) : pas de geste")
            }
            let valeur = p.borner(geste)
            if attendu["refus"] != nil {
                #expect(valeur == nil, "\(nom) : un geste non fini ne se borne pas")
                continue
            }
            let v = try #require(valeur, "\(nom) : geste refusé")
            #expect(VecteursPlugin.egaux(v.json, attendu["valeur"]), "\(nom) : \(v.json) au lieu de \(attendu["valeur"] ?? "?")")
            #expect(v.enTexte == attendu["texte"] as? String, "\(nom) : texte « \(v.enTexte) »")
            bornes += 1
        }
        #expect(bornes >= 30, "trop peu de gestes bornés : \(bornes)")
    }

    // MARK: Propriétés

    // Une propriété calculée : un `static let` de `[String: Any]` n'est pas `Sendable` (Swift 6).
    private static var declarationsDeReference: [[String: Any]] { [
        ["type": "entier", "min": 0, "max": 100, "pas": 1],
        ["type": "entier", "min": 0, "max": 100, "pas": 7],
        ["type": "entier", "min": -50, "max": 50, "pas": 10],
        ["type": "decimal", "min": 7, "max": 28, "pas": 0.5],
        ["type": "decimal", "min": -1, "max": 1, "pas": 0.25],
        ["type": "decimal", "min": 0, "max": 1, "pas": 0.001],
    ] }

    @Test("toujours dans les bornes, toujours une marche de la grille, et stable")
    func resultatToujoursSurLaGrille() throws {
        // Un générateur congruentiel : déterministe, sans dépendance, les mêmes gestes à chaque passe.
        var graine: UInt64 = 0x9E37_79B9_7F4A_7C15
        for d in Self.declarationsDeReference {
            let p = try declaration(d)
            for _ in 0..<2000 {
                graine = graine &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                // Un geste qui déborde des deux côtés (de -50 % à +150 % de la largeur de la plage).
                let part = Double(graine >> 11) / Double(UInt64(1) << 53)
                let geste = p.minimum + (part * 2 - 0.5) * (p.maximum - p.minimum)
                let b = try #require(p.borner(geste))
                let x = b.enDouble
                #expect(x >= p.minimum && x <= p.maximum, "\(x) hors de [\(p.minimum), \(p.maximum)] pour le geste \(geste)")
                let marche = (x - p.minimum) / p.pas
                #expect(Swift.abs(marche - marche.rounded()) < 1e-9, "\(x) n'est pas une marche de \(d)")
                #expect(p.borner(x) == b, "borner une valeur déjà bornée la change : \(x)")
            }
        }
    }

    @Test("plus le geste monte, plus la valeur monte, et rien ne passe le maximum")
    func monotone() throws {
        for d in Self.declarationsDeReference {
            let p = try declaration(d)
            var geste = p.minimum - 5 * p.pas
            var avant = -Double.infinity
            while geste < p.maximum + 5 * p.pas {
                let x = try #require(p.borner(geste)).enDouble
                #expect(x >= avant, "\(d) : la valeur a reculé à \(geste) (\(avant) puis \(x))")
                avant = x
                geste += p.pas / 7
            }
            #expect(p.borner(p.maximum + 5 * p.pas) == p.borner(p.maximum), "\(d) : au-delà du maximum")
            #expect(avant <= p.maximum)
        }
    }

    @Test("un geste infini ou pas un nombre ne se borne jamais (jamais le maximum par défaut)")
    func gesteNonFini() throws {
        let p = try declaration(["type": "entier", "min": 0, "max": 100, "pas": 1])
        #expect(p.borner(.nan) == nil)
        #expect(p.borner(.infinity) == nil)
        #expect(p.borner(-.infinity) == nil)
        #expect(p.borner(.greatestFiniteMagnitude)?.enTexte == "100", "un fini énorme est borné, lui")
        #expect(p.borner(-.greatestFiniteMagnitude)?.enTexte == "0")
    }

    // MARK: Le corps de la commande

    private func manifesteAvecValeur(corps: Any, parametre: [String: Any]) throws -> ManifestePlugin {
        try manifesteV2(reglages: [reglageAdresse, reglageEntite],
                        transport: ["type": "http", "url": "http://{reglage.serveur}/lecture"],
                        commandes: [["id": "regler", "libelle": "Régler", "methode": "POST",
                                     "url": "http://{reglage.serveur}/api/regler", "corps": corps,
                                     "parametres": ["niveau": parametre]]])
    }

    private func exemplaire(port: UInt16 = 1) -> ExemplairePlugin {
        ExemplairePlugin(plugin: "maison", id: "salon", nom: "salon",
                         valeurs: ["serveur": .texte("127.0.0.1:\(port)"), "entite": .texte("light.salon")])
    }

    private func corpsPrepare(_ m: ManifestePlugin, geste: Double?) throws -> Result<Any, EchecCommande> {
        let c = try #require(m.commandes.first)
        let j = JetonsPlugin(racine: "fr.exemple.dashboard.test.valeurs-\(UUID().uuidString).")
        switch ExecutionCommandePlugin.preparer(c, manifeste: m, exemplaire: exemplaire(), jetons: j, geste: geste) {
        case .failure(let f): return .failure(f)
        case .success(let r):
            let octets = try #require(r.corps)
            return .success(try JSONSerialization.jsonObject(with: octets))
        }
    }

    @Test("le corps reçoit la valeur BORNÉE, en nombre quand le gabarit est seul")
    func corpsRecoitLaValeurBornee() throws {
        let m = try manifesteAvecValeur(corps: ["entity_id": "{reglage.entite}", "brightness_pct": "{valeur.niveau}"],
                                        parametre: ["type": "entier", "min": 0, "max": 100, "pas": 5])
        guard case .success(let arbre) = try corpsPrepare(m, geste: 63.4), let o = arbre as? [String: Any] else {
            Issue.record("la requête ne s'est pas formée"); return
        }
        #expect(o["brightness_pct"] as? Int == 65, "63,4 se pose sur 65, en NOMBRE : \(o)")
        #expect(o["entity_id"] as? String == "light.salon")
        // Un geste absurde ne sort jamais du maximum : c'est l'hôte qui borne, pas le geste.
        guard case .success(let arbre2) = try corpsPrepare(m, geste: 9e99), let o2 = arbre2 as? [String: Any] else {
            Issue.record("la requête ne s'est pas formée"); return
        }
        #expect(o2["brightness_pct"] as? Int == 100)
    }

    @Test("un décimal s'écrit exact, en nombre seul ou dans un texte")
    func decimalExact() throws {
        let m = try manifesteAvecValeur(corps: ["temperature": "{valeur.niveau}", "texte": "cible {valeur.niveau} degrés"],
                                        parametre: ["type": "decimal", "min": 7, "max": 28, "pas": 0.5])
        guard case .success(let arbre) = try corpsPrepare(m, geste: 20.26), let o = arbre as? [String: Any] else {
            Issue.record("la requête ne s'est pas formée"); return
        }
        #expect(o["temperature"] as? Double == 20.5, "\(o)")
        #expect(o["texte"] as? String == "cible 20.5 degrés", "\(o)")
    }

    @Test("une commande à valeur sans geste ne part pas ; un geste infini non plus")
    func sansGesteRienNePart() throws {
        let m = try manifesteAvecValeur(corps: ["a": "{valeur.niveau}"], parametre: ["type": "entier", "min": 0, "max": 100, "pas": 1])
        guard case .failure(let f) = try corpsPrepare(m, geste: nil) else { Issue.record("elle est partie sans valeur"); return }
        #expect(f == .valeurManquante)
        guard case .failure(let g) = try corpsPrepare(m, geste: .infinity) else { Issue.record("elle est partie avec l'infini"); return }
        #expect(g == .valeurIllisible)
        #expect(f.phrase.contains("Rien n'est envoyé") || f.phrase.contains("rien n'est envoyé"))
        #expect(g.phrase.contains("rien n'est envoyé"))
    }

    @Test("un bouton ordinaire ignore un geste qu'on lui donne")
    func boutonIgnoreLeGeste() throws {
        let m = try manifesteV2(reglages: [reglageAdresse, reglageEntite],
                                transport: ["type": "http", "url": "http://{reglage.serveur}/lecture"],
                                commandes: [["id": "basculer", "libelle": "Basculer", "methode": "POST",
                                             "url": "http://{reglage.serveur}/api/toggle", "corps": ["entity_id": "{reglage.entite}"]]])
        guard case .success(let arbre) = try corpsPrepare(m, geste: 42), let o = arbre as? [String: Any] else {
            Issue.record("la requête ne s'est pas formée"); return
        }
        #expect(o["entity_id"] as? String == "light.salon")
        #expect(o.count == 1, "le geste ne s'est pas glissé dans le corps : \(o)")
    }
}
