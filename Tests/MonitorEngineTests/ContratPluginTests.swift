// ContratPluginTests.swift
//
// Le contrat des plugins (P4) lu par les VECTEURS D'OR : les mêmes fichiers `plugin-sdk/vecteurs/*.json`
// que lisent les tests Rust du SDK (`plugin-sdk/crates/dashboard-plugin/tests/vecteurs.rs`). Une règle ne
// vit que si les deux langages la tiennent : un vecteur ajouté ici sans que Rust le satisfasse (ou
// l'inverse) fait rougir l'un des deux, et c'est le but.

import Foundation
import Testing
@testable import MonitorEngine

// MARK: - Les vecteurs

enum VecteursPlugin {
    /// `<racine>/plugin-sdk/vecteurs`, depuis `#filePath` : aucun chemin de disque écrit en dur.
    static let dossier: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("plugin-sdk/vecteurs", isDirectory: true)

    static func cas(_ fichier: String) throws -> [[String: Any]] {
        let data = try Data(contentsOf: dossier.appendingPathComponent(fichier))
        let racine = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(racine["cas"] as? [[String: Any]])
    }

    /// Les octets que le plugin aurait écrits : le texte brut s'il y en a un (pour les cas où la forme
    /// exacte compte, `60.0` ou un JSON cassé), sinon l'arbre re-sérialisé.
    static func octets(_ cas: [String: Any]) throws -> Data {
        if let hex = cas["hex"] as? String {
            return Data(stride(from: 0, to: hex.count, by: 2).map { k in
                UInt8(hex[hex.index(hex.startIndex, offsetBy: k)..<hex.index(hex.startIndex, offsetBy: k + 2)], radix: 16)!
            })
        }
        if let texte = (cas["entree_texte"] ?? cas["texte"]) as? String { return Data(texte.utf8) }
        let entree = try #require(cas["entree"])
        return try JSONSerialization.data(withJSONObject: entree, options: [.fragmentsAllowed])
    }

    /// Égalité d'arbres JSON : nombres comparés en valeur (`62` et `62.0`), textes comparés en SCALAIRES
    /// (la comparaison de `String` de Swift tient « é » précomposé et décomposé pour égaux, pas Rust).
    static func egaux(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case (is NSNull, is NSNull): return true
        case let (x as String, y as String): return x.unicodeScalars.elementsEqual(y.unicodeScalars)
        case let (x as [String: Any], y as [String: Any]):
            guard Set(x.keys) == Set(y.keys) else { return false }
            return x.allSatisfy { egaux($0.value, y[$0.key]) }
        case let (x as [Any], y as [Any]):
            return x.count == y.count && zip(x, y).allSatisfy { egaux($0, $1) }
        case let (x as NSNumber, y as NSNumber):
            let bx = CFGetTypeID(x) == CFBooleanGetTypeID(), by = CFGetTypeID(y) == CFBooleanGetTypeID()
            if bx || by { return bx && by && x.boolValue == y.boolValue }
            return x.doubleValue == y.doubleValue
        default: return false
        }
    }
}

// MARK: - Les tests

@Suite("Contrat des plugins : vecteurs d'or")
struct ContratPluginVecteursTests {

    @Test("JSON strict : grammaire, nombres, chaînes, UTF-8, clés dupliquées")
    func jsonStrict() throws {
        let cas = try VecteursPlugin.cas("json.json")
        #expect(cas.count >= 80)
        func genre(_ v: Any) -> String {
            switch v {
            case is NSNull: "nul"
            case is Bool: "booleen"
            case is Int: "entier"
            case is Double: "flottant"
            case is String: "texte"
            case is [Any]: "tableau"
            default: "objet"
            }
        }
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let attendu = try #require(c["attendu"] as? [String: Any])
            do {
                let v = JSONLu.pourFoundation(try LecteurJSON.lire(try VecteursPlugin.octets(c), profondeurMax: JSONLu.profondeurMax))
                let ok = try #require(attendu["ok"] as? [String: Any], "\(nom) : accepté, devait être refusé")
                #expect(genre(v) == ok["genre"] as? String, "\(nom) : genre \(genre(v))")
                if let t = ok["valeur"] as? String, let lu = v as? String {
                    #expect(lu.unicodeScalars.elementsEqual(t.unicodeScalars), "\(nom) : valeur")
                }
            } catch let e as ErreurContrat {
                #expect(attendu["erreur"] as? String == e.code.rawValue, "\(nom) : \(e.code.rawValue) \(e.detail ?? "")")
            }
        }
    }

    @Test("adresses : l'analyse stricte tient les 48 cas")
    func adresses() throws {
        let cas = try VecteursPlugin.cas("adresses.json")
        #expect(cas.count >= 45, "le fichier de vecteurs a perdu des cas")
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let entree = try #require(c["entree"] as? String)
            let lu = AdressePlugin.analyser(entree)
            if let attendu = c["attendu"] as? [String: Any] {
                #expect(lu?.schema == attendu["schema"] as? String, "\(nom) : schéma")
                #expect(lu?.hote == attendu["hote"] as? String, "\(nom) : site")
                #expect(lu?.port == (attendu["port"] as? NSNumber)?.intValue, "\(nom) : port")
            } else {
                #expect(lu == nil, "\(nom) : devait être refusée")
            }
        }
    }

    @Test("adresses saisies : site, protocole écrit et origine, les mêmes que le SDK Rust")
    func adressesReglees() throws {
        let cas = try VecteursPlugin.cas("adresses-reglage.json")
        #expect(cas.count >= 40, "le fichier de vecteurs a perdu des cas")
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let lue = try? AdresseReglee.lire(try #require(c["saisie"] as? String)).get()
            guard let attendu = c["attendu"] as? [String: Any] else {
                #expect(lue == nil, "\(nom) : devait être refusée")
                continue
            }
            #expect(lue?.site.ecriture == attendu["site"] as? String, "\(nom) : site")
            #expect(lue?.ecrit?.rawValue == attendu["ecrit"] as? String, "\(nom) : protocole écrit")
            #expect(lue?.origine == attendu["origine"] as? String, "\(nom) : origine")
        }
    }

    @Test("l'entité d'un élément : ce qui entre dans une commande qui déclare ces familles")
    func entitesDUneCommande() throws {
        let data = try Data(contentsOf: VecteursPlugin.dossier.appendingPathComponent("entites-commande.json"))
        let racine = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(racine["domaines"] as? [String] == DomaineCommande.allCases.map(\.rawValue), "la liste fermée n'est pas la même")
        let cas = try VecteursPlugin.cas("entites-commande.json")
        #expect(cas.count >= 20, "le fichier de vecteurs a perdu des cas")
        for c in cas {
            let domaines = try DomaineCommande.lire(c["domaines"]).get()
            let commande = CommandePlugin(id: "basculer", libelle: "Bouton", methode: .post, url: "https://exemple.fr/", domaines: domaines)
            let entite = try #require(c["entite"] as? String)
            #expect(commande.pilote(entite) == c["attendu"] as? Bool, "\(c["nom"] ?? "?") : « \(entite) »")
        }
    }

    /// Par un vrai manifeste : c'est le corps d'une LECTURE qui doit s'écrire pareil, pas une fonction isolée.
    @Test("le corps d'une lecture déclarée : la même forme canonique que le SDK Rust, octet pour octet")
    func jsonCanonique() throws {
        let cas = try VecteursPlugin.cas("json-canonique.json")
        #expect(cas.count >= 10, "le fichier de vecteurs a perdu des cas")
        for c in cas {
            let corps = try #require(c["entree_texte"] as? String)
            let m = try ManifestePlugin.depuis(json: Data("""
            {"schema": 2, "id": "maison", "nom": "M", "version": "1.0.0", "composant": "stat", "formes": ["small"],
             "transport": {"type": "wasm", "module": "m.wasm", "hotes": ["exemple.fr"]},
             "lectures": [{"id": "a", "methode": "POST", "url": "https://exemple.fr/", "corps": \(corps)}]}
            """.utf8))
            let envoye = try #require(m.lectures.first?.corpsEnvoye), attendu = try #require(c["attendu"] as? String)
            #expect(Array(envoye.utf8) == Array(attendu.utf8), "\(c["nom"] ?? "?") : \(envoye)")
        }
    }

    @Test("textes : assainissement et bornes")
    func textes() throws {
        let cas = try VecteursPlugin.cas("textes.json")
        #expect(cas.count >= 25)
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let sortie = TextePlugin.assainir(try #require(c["entree"] as? String),
                                              max: try #require(c["max"] as? Int),
                                              multiligne: c["multiligne"] as? Bool ?? false)
            let attendu = try #require(c["attendu"] as? String)
            #expect(sortie.unicodeScalars.elementsEqual(attendu.unicodeScalars), "\(nom) : « \(sortie) »")
        }
    }

    @Test("manifestes : lecture, défauts et refus")
    func manifestes() throws {
        let cas = try VecteursPlugin.cas("manifestes.json")
        #expect(cas.count >= 100)
        // Le contrat v2 (V1 §1.1) a son fichier : les mêmes cas que lit le SDK Rust (`manifestes-v2.json`).
        let v2 = try VecteursPlugin.cas("manifestes-v2.json")
        #expect(v2.count >= 160, "le fichier de vecteurs v2 a perdu des cas")
        for c in cas + v2 {
            let nom = c["nom"] as? String ?? "?"
            let attendu = try #require(c["attendu"] as? [String: Any])
            do {
                let m = try ManifestePlugin.depuis(json: try VecteursPlugin.octets(c))
                #expect(attendu["ok"] != nil, "\(nom) : accepté, devait être refusé (\(attendu["erreur"] ?? "?"))")
                #expect(VecteursPlugin.egaux(m.normalise, attendu["ok"]), "\(nom) : arbre différent : \(m.normalise)")
            } catch let e as ErreurContrat {
                #expect(attendu["erreur"] as? String == e.code.rawValue, "\(nom) : code \(e.code.rawValue) (\(e.detail ?? "-"))")
            }
        }
    }

    /// Le contrat accepte une déclaration OAuth 2 que l'application doit pouvoir MENER : `ConfigOAuth` (celle qui
    /// construit l'adresse d'autorisation) ne refuse rien de ce que le contrat laisse passer. Sinon le bouton
    /// « Se connecter » d'un plugin approuvé ne ferait rien.
    @Test("OAuth 2 : toute déclaration acceptée se mène (parité avec ConfigOAuth)")
    func oauth2SeMene() throws {
        var vus = 0
        for c in try VecteursPlugin.cas("manifestes-v2.json") {
            guard let m = try? ManifestePlugin.depuis(json: try VecteursPlugin.octets(c)) else { continue }
            for s in m.secrets {
                guard let o = s.oauth2 else { continue }
                vus += 1
                #expect(o.config != nil, "\(c["nom"] as? String ?? "?") : \(s.nom) acceptée, ConfigOAuth la refuse")
            }
        }
        #expect(vus >= 2, "plus aucun vecteur OAuth 2 accepté")
    }

    @Test("réponses : lecture, champs d'hier ignorés, éléments écartés")
    func reponses() throws {
        let cas = try VecteursPlugin.cas("reponses.json")
        #expect(cas.count >= 77)
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let nomComposant = try #require(c["composant"] as? String)
            let composant = try #require(ComposantPlugin(rawValue: nomComposant))
            let attendu = try #require(c["attendu"] as? [String: Any])
            do {
                let r = try ReponsePlugin.depuis(json: try VecteursPlugin.octets(c), composant: composant)
                #expect(attendu["ok"] != nil, "\(nom) : acceptée, devait être refusée (\(attendu["erreur"] ?? "?"))")
                #expect(VecteursPlugin.egaux(r.normalise, attendu["ok"]), "\(nom) : arbre différent : \(r.normalise)")
            } catch let e as ErreurContrat {
                #expect(attendu["erreur"] as? String == e.code.rawValue, "\(nom) : code \(e.code.rawValue) (\(e.detail ?? "-"))")
            }
        }
    }

    /// Un code du contrat sans vecteur est une règle que personne ne vérifie des deux côtés.
    @Test("chaque code d'erreur du contrat a au moins un vecteur")
    func chaqueCodeEstCouvert() throws {
        var vus = Set<String>()
        for fichier in ["manifestes.json", "manifestes-v2.json", "reponses.json", "json.json", "equivalences.json"] {
            for c in try VecteursPlugin.cas(fichier) {
                if let code = (c["attendu"] as? [String: Any])?["erreur"] as? String { vus.insert(code) }
            }
        }
        // Sans vecteur par construction : un fichier de plus de 64 ou 256 Ko ne se range pas dans le dépôt
        // (testé à part, ici et dans le SDK).
        let exceptions: Set<String> = ["taille_excessive"]
        let tous = Set(CodeErreurContrat.allCases.map(\.rawValue))
        #expect(vus.subtracting(tous).isEmpty, "code inconnu dans les vecteurs : \(vus.subtracting(tous))")
        #expect(tous.subtracting(vus).subtracting(exceptions).isEmpty,
                "codes sans vecteur : \(tous.subtracting(vus).subtracting(exceptions).sorted())")
    }
}

@Suite("Contrat des plugins : bornes et phrases")
struct ContratPluginBornesTests {

    @Test("chaque code a une phrase française non vide, sans emoji")
    func phrases() {
        for code in CodeErreurContrat.allCases {
            let phrase = ErreurContrat(code).phrase
            #expect(phrase.count > 10, "\(code.rawValue)")
            #expect(!phrase.unicodeScalars.contains { $0.properties.isEmojiPresentation }, "\(code.rawValue)")
        }
    }

    @Test("un manifeste de plus de 64 Ko est refusé avant d'être lu")
    func manifesteTropGros() throws {
        let gros = Data(repeating: 0x20, count: ManifestePlugin.tailleMax + 1)
        let e = #expect(throws: ErreurContrat.self) { try ManifestePlugin.depuis(json: gros) }
        #expect(e?.code == .tailleExcessive)
        // Témoin positif : à la limite exacte, c'est le JSON qui est jugé (ici : vide, donc illisible).
        let limite = Data(repeating: 0x20, count: ManifestePlugin.tailleMax)
        let e2 = #expect(throws: ErreurContrat.self) { try ManifestePlugin.depuis(json: limite) }
        #expect(e2?.code == .jsonIllisible)
    }

    @Test("une réponse de plus de 256 Ko est refusée avant d'être lue")
    func reponseTropGrosse() throws {
        let gros = Data(repeating: 0x20, count: ReponsePlugin.tailleMax + 1)
        let e = #expect(throws: ErreurContrat.self) {
            try ReponsePlugin.depuis(json: gros, composant: .stat)
        }
        #expect(e?.code == .tailleExcessive)
    }

    @Test("une borne de texte ne coupe jamais un scalaire en deux")
    func borneEnScalaires() {
        // Les émojis hors du plan de base comptent pour UN scalaire, comme en Rust.
        let t = TextePlugin.assainir(String(repeating: "\u{1F600}", count: 10), max: 4)
        #expect(t.unicodeScalars.count == 4)
        #expect(t.unicodeScalars.last == "…")
    }

    @Test("la fraction d'une jauge reste finie et entre 0 et 1, même avec des bornes extrêmes")
    func fractionDeJauge() {
        func jauge(_ v: Double, _ mn: Double, _ mx: Double) -> DonneesJauge {
            DonneesJauge(valeur: v, min: mn, max: mx, libelle: nil, unite: nil, texte: nil)
        }
        // Témoins : le calcul ordinaire.
        #expect(jauge(50, 0, 100).fraction == 0.5)
        #expect(jauge(-5, 0, 100).fraction == 0)
        #expect(jauge(500, 0, 100).fraction == 1)
        // Dépassements : inf / inf donnait NaN, et une vue qui reçoit NaN comme dimension plante.
        let extremes: [(Double, Double, Double)] = [
            (1e308, -1e308, 1e308), (0, -1e308, 1e308), (-1e308, -1e308, 1e308), (5, 5, 5), (5, 10, 1),
            (.greatestFiniteMagnitude, -.greatestFiniteMagnitude, .greatestFiniteMagnitude),
            (.leastNonzeroMagnitude, 0, .leastNonzeroMagnitude),
        ]
        for (v, mn, mx) in extremes {
            let f = jauge(v, mn, mx).fraction
            #expect(f.isFinite && (0...1).contains(f), "\(v) \(mn) \(mx) -> \(f)")
        }
    }

    @Test("le minuscule ASCII laisse le signe Kelvin intact")
    func minusculeAscii() {
        #expect(AdressePlugin.minusculesASCII("ABC.Exemple") == "abc.exemple")
        #expect(AdressePlugin.minusculesASCII("\u{212A}").unicodeScalars.first?.value == 0x212A)
    }

    @Test("les formes supportées par composant sont celles de la table du contrat")
    func tableComposantForme() {
        #expect(ComposantPlugin.stat.formesSupportees == FormePlugin.allCases)
        #expect(ComposantPlugin.list.formesSupportees == [.medium, .wide, .tall, .large, .full])
        #expect(ComposantPlugin.text.formesSupportees == [.medium, .wide, .tall, .large, .full])
        // Les raccourcis ne sont plus un composant de plugin (R1) : ce sont les boutons de l'en-tête.
        #expect(ComposantPlugin(rawValue: "shortcuts") == nil)
        #expect(ComposantPlugin.allCases.count == 5)
        // Chaque forme de chaque composant est nommée par le manifeste.
        for c in ComposantPlugin.allCases { #expect(!c.formesSupportees.isEmpty) }
    }
}
