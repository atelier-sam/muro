// ProtocoleBoiteTests.swift
//
// Les lignes échangées avec `dashboard-plugin-hote` : ce que l'application écrit (clés triées, une ligne, base64 pour un
// corps) et ce qu'elle tolère en lisant (un type inconnu est ignoré, une ligne incomplète est illisible, un booléen
// n'est pas un entier). Les mêmes formes sont jouées côté Rust par `protocole.rs` : une divergence rougit d'un côté.

import Foundation
import Testing
@testable import MonitorEngine

private func objet(_ d: Data) throws -> [String: Any] {
    #expect(d.last == 0x0A, "une ligne finit par un saut de ligne")
    #expect(d.dropLast().contains(0x0A) == false, "une seule ligne")
    return try #require(try JSONSerialization.jsonObject(with: d.dropLast()) as? [String: Any])
}

@Suite("Boîte : lignes vers l'hôte")
struct ProtocoleBoiteEcritureTests {

    /// La table de Paris que le Dashboard envoie autour de novembre 2026 (deux changements). La même que celle de
    /// `LIGNE_DU_DASHBOARD` dans `plugin-sdk/crates/dashboard-plugin-hote/src/protocole.rs`.
    private static let tableDuDashboard = TableFuseau(
        debutS: 1_763_000_000, finS: 1_832_000_000, decalageDebutMin: 60,
        changements: [.init(epoqueS: 1_774_746_000, decalageMin: 120), .init(epoqueS: 1_792_890_000, decalageMin: 60)])

    @Test("rendre : toutes les clés, triées, sans échapper les barres")
    func rendre() throws {
        let d = ProtocoleBoite.rendre(id: 7, module: "/tmp/i/plugin.wasm", sha256: "ab", config: #"{"x":1}"#,
                                      fuseau: Self.tableDuDashboard)
        let texte = String(decoding: d, as: UTF8.self)
        #expect(texte == #"{"config":"{\"x\":1}","fuseau":{"changements":[{"decalage_min":120,"epoque_s":1774746000},{"decalage_min":60,"epoque_s":1792890000}],"debut_s":1763000000,"decalage_debut_min":60,"fin_s":1832000000},"id":7,"module":"/tmp/i/plugin.wasm","op":"rendre","sha256":"ab"}"# + "\n")
    }

    @Test("rendre : la ligne que l'hôte lit à l'identique (littéral partagé avec protocole.rs)")
    func rendreCommeLHoteLaLit() throws {
        // Le MÊME texte, caractère pour caractère, que `LIGNE_DU_DASHBOARD` côté Rust : l'un écrit, l'autre lit. Si la
        // forme change d'un côté, un des deux tests rougit.
        let d = ProtocoleBoite.rendre(id: 7, module: "/m.wasm", sha256: "ab", config: "{}", fuseau: Self.tableDuDashboard)
        let texte = String(decoding: d, as: UTF8.self)
        #expect(texte == #"{"config":"{}","fuseau":{"changements":[{"decalage_min":120,"epoque_s":1774746000},{"decalage_min":60,"epoque_s":1792890000}],"debut_s":1763000000,"decalage_debut_min":60,"fin_s":1832000000},"id":7,"module":"/m.wasm","op":"rendre","sha256":"ab"}"# + "\n")
    }

    @Test("rendre : une zone sans changement porte une liste vide, jamais un champ absent")
    func rendreZoneConstante() throws {
        let table = TableFuseau(debutS: 10, finS: 20, decalageDebutMin: -300, changements: [])
        let o = try objet(ProtocoleBoite.rendre(id: 1, module: "/m.wasm", sha256: "ab", config: "{}", fuseau: table))
        let f = try #require(o["fuseau"] as? [String: Any])
        #expect(f["decalage_debut_min"] as? Int == -300)
        #expect((f["changements"] as? [Any])?.isEmpty == true)
        #expect(o["decalage_minutes"] == nil, "l'ancien champ unique n'existe plus")
    }

    @Test("http : une réponse porte statut, en-têtes en paires et corps en base64")
    func reponse() throws {
        let d = ProtocoleBoite.http(id: 3, lecture: 1, .reponse(statut: 404, entetes: [("content-type", "text/plain")],
                                                                corps: Data("absent".utf8)))
        let o = try objet(d)
        #expect(o["op"] as? String == "http")
        #expect(o["id"] as? Int == 3)
        #expect(o["lecture"] as? Int == 1)
        let r = try #require(o["resultat"] as? [String: Any])
        #expect(r["type"] as? String == "reponse")
        #expect(r["statut"] as? Int == 404)
        #expect((r["entetes"] as? [[String]]) == [["content-type", "text/plain"]])
        #expect(r["corps_b64"] as? String == Data("absent".utf8).base64EncodedString())
    }

    @Test("http : chaque issue sans réponse a son type")
    func issues() throws {
        let cas: [(ResultatHttpBoite, String)] = [
            (.refusee("site non déclaré"), "refusee"), (.injoignable("hôte inconnu"), "injoignable"),
            (.delaiDepasse, "delai-depasse"), (.tropGrosse, "trop-grosse"), (.redirection(302), "redirection"),
        ]
        for (resultat, type) in cas {
            let r = try #require(try objet(ProtocoleBoite.http(id: 1, lecture: 0, resultat))["resultat"] as? [String: Any])
            #expect(r["type"] as? String == type)
        }
        let refus = try #require(try objet(ProtocoleBoite.http(id: 1, lecture: 0, .refusee("non")))["resultat"] as? [String: Any])
        #expect(refus["raison"] as? String == "non")
        let redir = try #require(try objet(ProtocoleBoite.http(id: 1, lecture: 0, .redirection(301)))["resultat"] as? [String: Any])
        #expect(redir["statut"] as? Int == 301)
    }

    @Test("annuler et quitter")
    func annulerQuitter() throws {
        #expect(String(decoding: ProtocoleBoite.annuler(id: 9), as: UTF8.self) == #"{"id":9,"op":"annuler"}"# + "\n")
        #expect(String(decoding: ProtocoleBoite.quitter, as: UTF8.self) == #"{"op":"quitter"}"# + "\n")
    }

    @Test("un corps de 1 Mo tient dans une ligne de 2 Mo (la borne d'entrée de l'hôte)")
    func corpsMax() {
        let d = ProtocoleBoite.http(id: 1, lecture: 0, .reponse(statut: 200, entetes: [], corps: Data(repeating: 0xFF, count: ContratBoite.corpsMax)))
        #expect(d.count < 2 << 20)
    }
}

@Suite("Boîte : lignes de l'hôte")
struct ProtocoleBoiteLectureTests {

    private func lire(_ s: String) -> SortieBoite { ProtocoleBoite.decoder(Data(s.utf8)) }

    @Test("pret")
    func pret() {
        #expect(lire(#"{"type":"pret","version":"0.2.0","wit":"dashboard:plugin@2.0.0","moteur":"pulley"}"#)
                == .pret(version: "0.2.0", wit: "dashboard:plugin@2.0.0", moteur: "pulley"))
        #expect(lire(#"{"type":"pret","version":"0.2.0"}"#) == .illisible("« pret » incomplet"))
    }

    @Test("http")
    func http() {
        #expect(lire(#"{"type":"http","id":4,"lecture":2,"url":"https://nas.local/a","entetes":["authorization"]}"#)
                == .http(id: 4, lecture: 2, url: "https://nas.local/a", entetes: ["authorization"]))
        #expect(lire(#"{"type":"http","id":4,"lecture":2,"url":"https://nas.local/a"}"#) == .illisible("« http » incomplet"))
    }

    @Test("un booléen, un réel ou un négatif n'est pas un identifiant")
    func entiers() {
        for id in ["true", "1.5", "-1"] {
            #expect(lire(#"{"type":"journal","id":"# + id + #","message":"x"}"#) == .illisible("« journal » incomplet"), "id \(id)")
        }
        #expect(lire(#"{"type":"journal","id":1.0,"message":"x"}"#) == .journal(id: 1, message: "x"))
    }

    @Test("fin : réponse, erreur, échec, mesures et journal")
    func fin() {
        #expect(lire(#"{"type":"fin","id":1,"resultat":{"type":"reponse","texte":"{}"},"calcul_ms":3,"duree_ms":9,"lectures":2,"journal":"a"}"#)
                == .fin(id: 1, .reponse("{}"), calculMs: 3, dureeMs: 9, lectures: 2, journal: "a"))
        #expect(lire(#"{"type":"fin","id":1,"resultat":{"type":"erreur","cote":"service","message":"dort"}}"#)
                == .fin(id: 1, .erreur(cote: "service", message: "dort"), calculMs: 0, dureeMs: 0, lectures: 0, journal: nil))
        #expect(lire(#"{"type":"fin","id":1,"resultat":{"type":"echec","cause":"memoire","detail":"32 Mo"}}"#)
                == .fin(id: 1, .echec(cause: "memoire", detail: "32 Mo"), calculMs: 0, dureeMs: 0, lectures: 0, journal: nil))
    }

    @Test("fin : un type inconnu reste une fin (jamais une attente pour rien)")
    func finInconnue() {
        #expect(lire(#"{"type":"fin","id":2,"resultat":{"type":"nouveau"}}"#)
                == .fin(id: 2, .echec(cause: "nouveau", detail: nil), calculMs: 0, dureeMs: 0, lectures: 0, journal: nil))
    }

    @Test("fin incomplète : illisible")
    func finIncomplete() {
        #expect(lire(#"{"type":"fin","id":2}"#) == .illisible("« fin » incomplet"))
        #expect(lire(#"{"type":"fin","id":2,"resultat":{"type":"reponse"}}"#) == .illisible("« fin » sans texte"))
        #expect(lire(#"{"type":"fin","id":2,"resultat":{"type":"erreur","cote":"service"}}"#) == .illisible("« fin » d'erreur incomplète"))
        #expect(lire(#"{"type":"fin","id":2,"resultat":{"type":"echec"}}"#) == .illisible("« fin » d'échec sans cause"))
    }

    @Test("protocole, type inconnu, ligne qui n'est pas un objet")
    func autres() {
        #expect(lire(#"{"type":"protocole","detail":"op inconnue"}"#) == .protocole("op inconnue"))
        #expect(lire(#"{"type":"statistiques"}"#) == .autre("statistiques"))
        #expect(lire("ceci n'est pas du json") == .illisible("ligne qui n'est pas un objet JSON"))
        #expect(lire("[1,2]") == .illisible("ligne qui n'est pas un objet JSON"))
        #expect(lire(#"{"version":"1"}"#) == .illisible("ligne sans « type »"))
    }
}

@Suite("Boîte : phrases")
struct EchecBoitePhraseTests {

    @Test("chaque cause connue a sa phrase, une inconnue est nommée (bornée)")
    func phrases() {
        #expect(EchecBoite.echec(cause: "memoire", detail: nil).phrase.contains("32 Mo"))
        #expect(EchecBoite.echec(cause: "empreinte", detail: nil).phrase.contains("changé depuis son approbation"))
        #expect(EchecBoite.echec(cause: "piege", detail: "division par zéro").phrase.contains("(division par zéro)"))
        let inconnue = EchecBoite.echec(cause: String(repeating: "z", count: 300), detail: nil).phrase
        #expect(inconnue.count < 120)
    }

    @Test("le message du plugin est assaini et borné")
    func messagePlugin() {
        let p = EchecBoite.erreurPlugin(cote: "configuration", message: "a\u{202E}b" + String(repeating: "m", count: 500)).phrase
        #expect(p.hasPrefix("Le plugin dit que ses réglages ne vont pas"))
        #expect(!p.unicodeScalars.contains("\u{202E}"))
        #expect(p.count < 300)
    }
}
