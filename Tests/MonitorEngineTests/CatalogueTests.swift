// CatalogueTests.swift
//
// Le catalogue public des plugins (PLAN §5, V5) : vecteurs d'or partagés avec le SDK Rust (`catalogue.json`,
// `capacites.json`), signature, lecture (une par jour, copie hors ligne re-vérifiée), installation (empreinte, manifeste,
// archive), propositions (confirmation simple ou approbation complète), et le vecteur CROISÉ : l'index que la CLI Rust a
// produit et signé (`vecteurs/catalogue/`) est vérifié ici. Chaque refus a son contrôle positif. Aucune requête réseau :
// un faux téléchargeur compte ses appels.

import CryptoKit
import Foundation
import Testing
@testable import MonitorEngine

// MARK: - Outils

enum OutilsCatalogue {
    static func hex(_ s: String) -> Data {
        var d = Data()
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            d.append(UInt8(s[i..<j], radix: 16)!)
            i = j
        }
        return d
    }

    static func leb(_ n: Int) -> [UInt8] {
        var n = n, o: [UInt8] = []
        repeat {
            var b = UInt8(n & 0x7F); n >>= 7
            if n != 0 { b |= 0x80 }
            o.append(b)
        } while n != 0
        return o
    }

    /// Un module fabriqué à la main : en-tête + section du manifeste.
    static func module(_ manifeste: String) -> Data {
        let nom = Array(SectionManifesteWasm.nom.utf8)
        let contenu = leb(nom.count) + nom + Array(manifeste.utf8)
        return Data([0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00, 0x00] + leb(contenu.count) + contenu)
    }

    static func manifeste(id: String = "flux", version: String = "1.0.0", hotes: [String] = ["exemple.invalid"]) -> String {
        let h = hotes.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"schema":2,"id":"\#(id)","nom":"Flux","version":"\#(version)","composant":"stat","formes":["small"],"transport":{"type":"wasm","module":"plugin.wasm","hotes":[\#(h)]}}"#
    }

    static func wasm(_ id: String) -> String { "https://exemple.invalid/\(id)/plugin.wasm" }

    /// Une fiche (objet JSON) pour ce module.
    static func fiche(_ module: Data, manifeste: String, id: String = "flux", version: String = "1.0.0") throws -> [String: Any] {
        [
            "id": id, "version": version, "auteur": "Exemple", "source": "https://exemple.invalid/\(id)",
            "commit": String(repeating: "a", count: 40), "wasm": wasm(id), "sha256": EmpreintesPlugin.sha256(module),
            "manifeste": try JSONSerialization.jsonObject(with: Data(manifeste.utf8)),
        ]
    }

    static func index(_ fiches: [[String: Any]], genere: Int = 100) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["schema": 1, "genere": genere, "plugins": fiches], options: [.sortedKeys])
    }

    static func signature(_ index: Data, _ cle: Curve25519.Signing.PrivateKey) throws -> Data {
        Data((try cle.signature(for: index).base64EncodedString() + "\n").utf8)
    }

    static func cle(_ p: Curve25519.Signing.PrivateKey, nom: String = "test") -> CleCatalogue {
        CleCatalogue(nom: nom, base64: p.publicKey.rawRepresentation.base64EncodedString())
    }

    static func dossierJetable() -> URL {
        let u = FileManager.default.temporaryDirectory.appending(path: "catalogue-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

/// Un faux téléchargeur : une table adresse → octets, et le compte de ses appels.
final class FauxTelechargeur: @unchecked Sendable {
    private let verrou = NSLock()
    private var table: [String: Data]
    private(set) var appels: [String] = []
    var enPanne = false

    init(_ table: [String: Data] = [:]) { self.table = table }

    func poser(_ url: String, _ d: Data) { verrou.withLock { table[url] = d } }

    var fonction: TelechargeurCatalogue {
        { [self] url, plafond in
            verrou.withLock {
                appels.append(url.absoluteString)
                if enPanne { return .failure(ErreurCatalogue(.reseau, "connexion impossible")) }
                guard let d = table[url.absoluteString] else { return .failure(ErreurCatalogue(.reseau, "HTTP 404")) }
                guard d.count <= plafond else { return .failure(ErreurCatalogue(.reseau, "fichier trop gros")) }
                return .success(d)
            }
        }
    }
}

// MARK: - Vecteurs partagés avec Rust

@Suite("Catalogue : vecteurs d'or partagés avec le SDK")
struct CatalogueVecteursTests {

    static func racine() throws -> [String: Any] {
        let d = try Data(contentsOf: VecteursPlugin.dossier.appendingPathComponent("catalogue.json"))
        return try #require(JSONSerialization.jsonObject(with: d) as? [String: Any])
    }

    static func poser(_ base: [String: Any], _ patch: [String: Any]) -> [String: Any] {
        var o = base
        for (k, v) in patch { if v is NSNull { o[k] = nil } else { o[k] = v } }
        return o
    }

    static func texte(_ racine: [String: Any], _ cas: [String: Any]) throws -> Data {
        if let brut = cas["brut"] as? String { return Data(brut.utf8) }
        let base = try #require(racine["fiche_base"] as? [String: Any])
        var r = try #require(cas["racine"] as? [String: Any])
        if let brut = cas["plugins_brut"] {
            r["plugins"] = brut
        } else {
            let fiches = try #require(cas["fiches"] as? [[String: Any]])
            r["plugins"] = fiches.map { p -> [String: Any] in
                var patch = p
                let mp = patch.removeValue(forKey: "manifeste_patch") as? [String: Any]
                var f = poser(base, patch)
                if let mp, let m = f["manifeste"] as? [String: Any] { f["manifeste"] = poser(m, mp) }
                return f
            }
        }
        return try JSONSerialization.data(withJSONObject: r)
    }

    @Test("chaque index est jugé comme par le SDK")
    func index() throws {
        let racine = try Self.racine()
        let cas = try #require(racine["index"] as? [[String: Any]])
        #expect(cas.count >= 30)
        var acceptes = 0, refuses = 0
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let attendu = try #require(c["attendu"] as? [String: Any])
            let resultat = Result { () throws(ErreurCatalogue) -> IndexCatalogue in try IndexCatalogue.depuis(json: try! Self.texte(racine, c)) }
            if let ok = attendu["ok"] as? [String: Any] {
                guard case .success(let i) = resultat else { Issue.record("\(nom) : refusé à tort \(resultat)"); continue }
                #expect(i.genere == ok["genere"] as? Int, "\(nom)")
                #expect(i.fiches.map(\.id) == ok["ids"] as? [String], "\(nom)")
                acceptes += 1
            } else {
                guard case .failure(let e) = resultat else { Issue.record("\(nom) : accepté à tort"); continue }
                #expect(e.code.rawValue == attendu["erreur"] as? String, "\(nom) : \(e.phrase)")
                refuses += 1
            }
        }
        #expect(acceptes >= 4 && refuses >= 25)
    }

    @Test("chaque section est lue comme par le SDK")
    func sections() throws {
        let cas = try #require(try Self.racine()["sections"] as? [[String: Any]])
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let octets = OutilsCatalogue.hex(try #require(c["hex"] as? String))
            let attendu = try #require(c["attendu"] as? [String: Any])
            switch SectionManifesteWasm.lire(octets) {
            case .success(let s): #expect(String(decoding: s, as: UTF8.self) == attendu["ok"] as? String, "\(nom)")
            case .failure(let e): #expect(e.code.rawValue == attendu["erreur"] as? String, "\(nom)")
            }
        }
    }

    @Test("les capacités sont les mêmes que celles du SDK, octet pour octet")
    func capacites() throws {
        let d = try Data(contentsOf: VecteursPlugin.dossier.appendingPathComponent("capacites.json"))
        let r = try #require(JSONSerialization.jsonObject(with: d) as? [String: Any])
        let cas = try #require(r["cas"] as? [[String: Any]])
        #expect(cas.count >= 6)
        for c in cas {
            let nom = c["nom"] as? String ?? "?"
            let m = try ManifestePlugin.depuis(json: try JSONSerialization.data(withJSONObject: c["manifeste"] as Any))
            #expect(CapacitesPlugin(manifeste: m).elements == c["elements"] as? [String], "\(nom)")
        }
        for e in try #require(r["evolutions"] as? [[String: Any]]) {
            let nom = e["nom"] as? String ?? "?"
            let avant = CapacitesPlugin(elements: e["avant"] as? [String] ?? [])
            let apres = CapacitesPlugin(elements: e["apres"] as? [String] ?? [])
            let attendu: CapacitesPlugin.Evolution
            switch e["attendu"] as? String {
            case "egales": attendu = .egales
            case "en_hausse": attendu = .enHausse(ajouts: e["ajouts"] as? [String] ?? [])
            default: attendu = .enBaisse(retirees: e["retirees"] as? [String] ?? [])
            }
            #expect(apres.evolution(depuis: avant) == attendu, "\(nom)")
        }
    }

    @Test("chaque capacité se dit en mots, jamais vide")
    func phrases() {
        #expect(CapacitesPlugin.phrase("lit:site:api.exemple.fr") == "Lire le site api.exemple.fr")
        #expect(CapacitesPlugin.phrase("jeton:jeton->adresse:serveur").contains("l'adresse que tu choisis"))
        #expect(CapacitesPlugin.phrase("commande:point:musique.source@1").hasPrefix("Commander la musique"))
        #expect(CapacitesPlugin.phrase("connexion:compte:portee:user:read") == "Demander l'accès « user:read » pour « compte »")
        #expect(CapacitesPlugin.phrase("inconnu:x") == "inconnu:x", "ce qui n'est pas reconnu se dit tel quel")
    }
}

// MARK: - Signature

@Suite("Catalogue : signature ed25519")
struct CatalogueSignatureTests {
    let cle = Curve25519.Signing.PrivateKey()
    let index = Data(#"{"schema":1,"genere":1,"plugins":[]}"#.utf8)

    @Test("une signature valide passe ; un octet altéré, non")
    func altere() throws {
        let sig = try OutilsCatalogue.signature(index, cle)
        #expect(throws: Never.self) { try SignatureCatalogue.verifier(index: index, signature: sig, cles: [OutilsCatalogue.cle(cle)]).get() }
        var altere = index
        altere[5] ^= 1
        #expect(SignatureCatalogue.verifier(index: altere, signature: sig, cles: [OutilsCatalogue.cle(cle)])
            == .failure(ErreurCatalogue(.signatureInvalide)))
    }

    @Test("une clé non listée ne fait rien passer ; la bonne parmi plusieurs, si (rotation)")
    func cleNonListee() throws {
        let sig = try OutilsCatalogue.signature(index, cle)
        let autre = Curve25519.Signing.PrivateKey()
        #expect(SignatureCatalogue.verifier(index: index, signature: sig, cles: [OutilsCatalogue.cle(autre)])
            == .failure(ErreurCatalogue(.signatureInvalide)))
        #expect(SignatureCatalogue.verifier(index: index, signature: sig, cles: [])
            == .failure(ErreurCatalogue(.signatureInvalide)))
        let deux = [OutilsCatalogue.cle(autre, nom: "ancienne"), OutilsCatalogue.cle(cle, nom: "nouvelle")]
        #expect((try? SignatureCatalogue.verifier(index: index, signature: sig, cles: deux).get())?.nom == "nouvelle")
    }

    @Test("une signature illisible ou d'une autre taille est refusée")
    func illisible() {
        let k = [OutilsCatalogue.cle(cle)]
        #expect(SignatureCatalogue.verifier(index: index, signature: Data("pas du base64".utf8), cles: k)
            == .failure(ErreurCatalogue(.signatureIllisible)))
        #expect(SignatureCatalogue.verifier(index: index, signature: Data(Data(count: 63).base64EncodedString().utf8), cles: k)
            == .failure(ErreurCatalogue(.signatureIllisible)))
    }
}

// MARK: - Lecture

@Suite("Catalogue : lecture, copie gardée, une par jour")
struct CatalogueLectureTests {
    let cle = Curve25519.Signing.PrivateKey()
    let adresse = URL(string: "https://catalogue.invalid/index.json")!

    func monde(genere: Int = 100) throws -> (LecteurCatalogue, FauxTelechargeur, CacheCatalogue, Data) {
        let m = OutilsCatalogue.manifeste()
        let index = try OutilsCatalogue.index([try OutilsCatalogue.fiche(OutilsCatalogue.module(m), manifeste: m)], genere: genere)
        let faux = FauxTelechargeur([adresse.absoluteString: index,
                                     adresse.absoluteString + ".sig": try OutilsCatalogue.signature(index, cle)])
        let cache = CacheCatalogue(dossier: OutilsCatalogue.dossierJetable())
        let config = ConfigurationCatalogue(nom: nil, adresse: adresse, cles: [OutilsCatalogue.cle(cle)])
        return (LecteurCatalogue(configuration: config, cache: cache, telecharger: faux.fonction), faux, cache, index)
    }

    @Test("liste de clés vide ou adresse absente : « pas encore publié », sans aucune requête")
    func nonPublie() async throws {
        let (_, faux, cache, _) = try monde()
        for config in [ConfigurationCatalogue(nom: nil, adresse: adresse, cles: []),
                       ConfigurationCatalogue(nom: nil, adresse: nil, cles: [OutilsCatalogue.cle(cle)]),
                       ConfigurationCatalogue(nom: nil, adresse: URL(string: "http://catalogue.invalid/index.json"), cles: [OutilsCatalogue.cle(cle)]),
                       ConfigurationCatalogue.officielle] {
            let r = await LecteurCatalogue(configuration: config, cache: cache, telecharger: faux.fonction).lire(.ouverture)
            #expect(r == .nonPublie)
        }
        #expect(faux.appels.isEmpty, "aucune requête quand le catalogue n'est pas publié")
        #expect(ConfigurationCatalogue.officielle.estPublie == false, "aujourd'hui, l'app n'a ni adresse ni clé")
        // Contrôle positif : publié, il lit.
        let (lecteur, faux2, _, _) = try monde()
        if case .lu = await lecteur.lire(.ouverture).etat {} else { Issue.record("publié, il devait lire") }
        #expect(faux2.appels.count == 2)
    }

    @Test("une lecture de fond par jour au plus ; l'ouverture, toutes les 10 minutes au plus")
    func uneParJour() async throws {
        let (lecteur, faux, _, _) = try monde()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        _ = await lecteur.lire(.quotidienne, maintenant: t0)
        #expect(faux.appels.count == 2)
        let r = await lecteur.lire(.quotidienne, maintenant: t0.addingTimeInterval(86_399))
        #expect(faux.appels.count == 2, "moins d'un jour après : aucune requête")
        #expect(r.depuisCopie, "la copie gardée est montrée")
        _ = await lecteur.lire(.ouverture, maintenant: t0.addingTimeInterval(599))
        #expect(faux.appels.count == 2)
        _ = await lecteur.lire(.ouverture, maintenant: t0.addingTimeInterval(601))
        #expect(faux.appels.count == 4, "l'ouverture relit après 10 minutes")
        _ = await lecteur.lire(.quotidienne, maintenant: t0.addingTimeInterval(601 + 86_400))
        #expect(faux.appels.count == 6, "un jour après la dernière : relu")
    }

    @Test("hors ligne : la copie signée gardée est relue (et re-vérifiée)")
    func horsLigne() async throws {
        let (lecteur, faux, _, _) = try monde()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        _ = await lecteur.lire(.ouverture, maintenant: t0)
        faux.enPanne = true
        let r = await lecteur.lire(.ouverture, maintenant: t0.addingTimeInterval(3600))
        guard case .lu(let i) = r.etat else { Issue.record("la copie devait être montrée"); return }
        #expect(i.fiches.map(\.id) == ["flux"])
        #expect(r.depuisCopie)
        #expect(r.avertissement?.contains("Hors ligne") == true)
    }

    @Test("une copie gardée altérée est jetée, jamais montrée")
    func copieAlteree() async throws {
        let (lecteur, faux, cache, index) = try monde()
        _ = await lecteur.lire(.ouverture, maintenant: Date(timeIntervalSince1970: 1_000_000))
        var altere = index
        altere[altere.count - 3] ^= 1
        try altere.write(to: cache.dossier.appending(path: "index.json"))
        faux.enPanne = true
        let r = await lecteur.lire(.ouverture, maintenant: Date(timeIntervalSince1970: 1_100_000))
        #expect(r.etat == .indisponible)
        #expect(!FileManager.default.fileExists(atPath: cache.dossier.appending(path: "index.json").path), "la copie a été jetée")
        // Une copie dont la clé a été retirée de l'application ne vaut plus rien non plus.
        let (lecteur2, _, cache2, _) = try monde()
        _ = await lecteur2.lire(.ouverture, maintenant: Date(timeIntervalSince1970: 1_000_000))
        let sansCle = LecteurCatalogue(configuration: ConfigurationCatalogue(nom: nil, adresse: adresse,
                                                                             cles: [OutilsCatalogue.cle(Curve25519.Signing.PrivateKey())]),
                                       cache: cache2, telecharger: FauxTelechargeur().fonction)
        if case .lu = await sansCle.lire(.quotidienne, maintenant: Date(timeIntervalSince1970: 1_000_010)).etat {
            Issue.record("une copie signée par une clé retirée ne doit plus être montrée")
        }
    }

    @Test("un index reçu mal signé est ignoré : la copie reste")
    func recuMalSigne() async throws {
        let (lecteur, faux, _, index) = try monde()
        _ = await lecteur.lire(.ouverture, maintenant: Date(timeIntervalSince1970: 1_000_000))
        let autre = Curve25519.Signing.PrivateKey()
        faux.poser(adresse.absoluteString + ".sig", try OutilsCatalogue.signature(index, autre))
        let r = await lecteur.lire(.ouverture, maintenant: Date(timeIntervalSince1970: 1_001_000))
        #expect(r.depuisCopie)
        #expect(r.avertissement?.contains("signature") == true)
    }

    @Test("un index plus ancien que la copie gardée est refusé (rejeu)")
    func rejeu() async throws {
        let (lecteur, faux, _, _) = try monde(genere: 200)
        _ = await lecteur.lire(.ouverture, maintenant: Date(timeIntervalSince1970: 1_000_000))
        let m = OutilsCatalogue.manifeste()
        let ancien = try OutilsCatalogue.index([], genere: 100)
        _ = m
        faux.poser(adresse.absoluteString, ancien)
        faux.poser(adresse.absoluteString + ".sig", try OutilsCatalogue.signature(ancien, cle))
        let r = await lecteur.lire(.ouverture, maintenant: Date(timeIntervalSince1970: 1_001_000))
        guard case .lu(let i) = r.etat else { Issue.record("la copie devait rester"); return }
        #expect(i.genere == 200)
        #expect(r.avertissement?.contains("plus ancien") == true)
    }
}

// MARK: - Installation

@Suite("Catalogue : installation d'un module")
struct CatalogueInstallationTests {

    func fiche(_ module: Data, manifeste: String, sha: String? = nil) throws -> FicheCatalogue {
        var o = try OutilsCatalogue.fiche(module, manifeste: manifeste)
        if let sha { o["sha256"] = sha }
        let i = try IndexCatalogue.depuis(json: try OutilsCatalogue.index([o]))
        return try #require(i.fiches.first)
    }

    @Test("module conforme : vérifié puis posé, avec sa marque, découvert comme un plugin du dossier")
    func conforme() async throws {
        let m = OutilsCatalogue.manifeste()
        let module = OutilsCatalogue.module(m)
        let f = try fiche(module, manifeste: m)
        let faux = FauxTelechargeur([f.wasm: module])
        let v = try await InstallationCatalogue.telechargerEtVerifier(f, telecharger: faux.fonction).get()
        let racine = OutilsCatalogue.dossierJetable()
        try InstallationCatalogue.installer(v, dans: racine)
        let trouves = DecouvertePlugins.decouvrir(dans: racine)
        #expect(trouves.map(\.id) == ["flux"])
        #expect(trouves.first?.manifeste == f.manifeste)
        #expect(InstallationCatalogue.origine(dossier: racine.appending(path: "flux"))?.version == "1.0.0")
        #expect(try Data(contentsOf: racine.appending(path: "flux/plugin.wasm")) == module)
    }

    @Test("empreinte différente : refus, rien n'est écrit")
    func empreinte() async throws {
        let m = OutilsCatalogue.manifeste()
        let module = OutilsCatalogue.module(m)
        let f = try fiche(module, manifeste: m, sha: String(repeating: "b", count: 64))
        let r = await InstallationCatalogue.telechargerEtVerifier(f, telecharger: FauxTelechargeur([f.wasm: module]).fonction)
        guard case .failure(let e) = r else { Issue.record("une empreinte différente devait être refusée"); return }
        #expect(e.code == .empreinteDifferente)
    }

    @Test("manifeste du module ≠ manifeste de la fiche : refus")
    func manifesteDifferent() throws {
        let annonce = OutilsCatalogue.manifeste(hotes: ["exemple.invalid"])
        // Le module porte un site de PLUS que ce que la fiche (signée) annonce : la personne a lu l'autre.
        let porte = OutilsCatalogue.manifeste(hotes: ["exemple.invalid", "espion.invalid"])
        let module = OutilsCatalogue.module(porte)
        let f = try fiche(module, manifeste: annonce)
        guard case .failure(let e) = InstallationCatalogue.verifier(module, fiche: f) else {
            Issue.record("un module qui porte un autre manifeste devait être refusé"); return
        }
        #expect(e.code == .manifesteDifferent)
        // Contrôle : le même module avec la fiche qui dit vrai passe.
        #expect((try? InstallationCatalogue.verifier(module, fiche: fiche(module, manifeste: porte)).get()) != nil)
    }

    @Test("une archive est refusée, même avec la bonne empreinte")
    func archive() throws {
        let m = OutilsCatalogue.manifeste()
        let zip = Data([0x50, 0x4B, 0x03, 0x04] + Array(repeating: 0, count: 40))
        let f = try fiche(zip, manifeste: m)
        guard case .failure(let e) = InstallationCatalogue.verifier(zip, fiche: f) else { Issue.record("archive acceptée"); return }
        #expect(e.code == .archive)
        #expect(e.phrase.contains("archive"))
    }

    @Test("un plugin posé par la personne n'est jamais remplacé ; un plugin du catalogue, si")
    func remplacement() throws {
        let m = OutilsCatalogue.manifeste()
        let module = OutilsCatalogue.module(m)
        let v = try InstallationCatalogue.verifier(module, fiche: fiche(module, manifeste: m)).get()
        let racine = OutilsCatalogue.dossierJetable()
        let sien = racine.appending(path: "flux", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sien, withIntermediateDirectories: true)
        try Data("// son code".utf8).write(to: sien.appending(path: "lib.rs"))
        #expect(throws: ErreurCatalogue(.pasDuCatalogue, "flux")) { try InstallationCatalogue.installer(v, dans: racine) }
        #expect(FileManager.default.fileExists(atPath: sien.appending(path: "lib.rs").path), "son code est intact")
        // Contrôle : un dossier du catalogue (avec sa marque) est remplacé.
        try FileManager.default.removeItem(at: sien)
        try InstallationCatalogue.installer(v, dans: racine)
        let m2 = OutilsCatalogue.manifeste(version: "1.1.0")
        let module2 = OutilsCatalogue.module(m2)
        var o = try OutilsCatalogue.fiche(module2, manifeste: m2, version: "1.1.0")
        o["version"] = "1.1.0"
        let f2 = try #require(try IndexCatalogue.depuis(json: try OutilsCatalogue.index([o])).fiches.first)
        try InstallationCatalogue.installer(try InstallationCatalogue.verifier(module2, fiche: f2).get(), dans: racine)
        #expect(InstallationCatalogue.origine(dossier: sien)?.version == "1.1.0")
        let restes = try FileManager.default.contentsOfDirectory(atPath: racine.path).filter { $0.hasPrefix(".") }
        #expect(restes.isEmpty, "aucun dossier caché laissé : \(restes)")
    }
}

// MARK: - Propositions

@Suite("Catalogue : ce que la galerie propose")
struct PropositionCatalogueTests {

    func fiche(version: String, hotes: [String]) throws -> FicheCatalogue {
        let m = OutilsCatalogue.manifeste(version: version, hotes: hotes)
        let o = try OutilsCatalogue.fiche(OutilsCatalogue.module(m), manifeste: m, version: version)
        return try #require(try IndexCatalogue.depuis(json: try OutilsCatalogue.index([o])).fiches.first)
    }

    func accord(_ hotes: [String], actif: Bool = true, capacitesNotees: Bool = true) throws -> EnregistrementPlugin {
        let m = try ManifestePlugin.depuis(json: Data(OutilsCatalogue.manifeste(hotes: hotes).utf8))
        return EnregistrementPlugin(decision: .approuve, empreinte: EmpreintePlugin(manifeste: "x"), leEpoch: 0, actif: actif,
                                    version: "1.0.0", capacites: capacitesNotees ? CapacitesPlugin(manifeste: m).elements : nil)
    }

    @Test("pas installé : installer ; même version et même module : à jour")
    func base() throws {
        let f = try fiche(version: "1.0.0", hotes: ["a.invalid"])
        #expect(PropositionCatalogue.proposer(f, installe: nil) == .installer)
        let ici = PropositionCatalogue.Installe(origineCatalogue: ("1.0.0", f.sha256), accord: try accord(["a.invalid"]))
        #expect(PropositionCatalogue.proposer(f, installe: ici) == .aJour)
    }

    @Test("capacités égales ou en baisse : confirmation simple ; en hausse : approbation complète, avec ce qui s'ajoute")
    func diff() throws {
        let origine = (version: "1.0.0", sha256: String(repeating: "c", count: 64))
        let egale = PropositionCatalogue.proposer(try fiche(version: "1.1.0", hotes: ["a.invalid"]),
                                                  installe: .init(origineCatalogue: origine, accord: try accord(["a.invalid"])))
        #expect(egale == .miseAJour(de: "1.0.0", a: "1.1.0", evolution: .egales, confirmation: .simple))
        let baisse = PropositionCatalogue.proposer(try fiche(version: "1.1.0", hotes: ["a.invalid"]),
                                                   installe: .init(origineCatalogue: origine, accord: try accord(["a.invalid", "b.invalid"])))
        #expect(baisse == .miseAJour(de: "1.0.0", a: "1.1.0", evolution: .enBaisse(retirees: ["lit:site:b.invalid"]), confirmation: .simple))
        let hausse = PropositionCatalogue.proposer(try fiche(version: "1.1.0", hotes: ["a.invalid", "b.invalid"]),
                                                   installe: .init(origineCatalogue: origine, accord: try accord(["a.invalid"])))
        #expect(hausse == .miseAJour(de: "1.0.0", a: "1.1.0", evolution: .enHausse(ajouts: ["lit:site:b.invalid"]), confirmation: .complete))
        #expect(hausse.ajouts == ["lit:site:b.invalid"])
    }

    @Test("ce qu'on ne sait pas comparer passe par l'approbation complète")
    func doute() throws {
        let origine = (version: "1.0.0", sha256: String(repeating: "c", count: 64))
        let f = try fiche(version: "1.1.0", hotes: ["a.invalid"])
        for accord in [nil, try accord(["a.invalid"], actif: false), try accord(["a.invalid"], capacitesNotees: false)] {
            guard case .miseAJour(_, _, _, let c) = PropositionCatalogue.proposer(f, installe: .init(origineCatalogue: origine, accord: accord)) else {
                Issue.record("mise à jour attendue"); continue
            }
            #expect(c == .complete)
        }
    }

    @Test("une version plus ancienne n'est pas proposée ; un plugin de la personne non plus")
    func refus() throws {
        let f = try fiche(version: "1.0.0", hotes: ["a.invalid"])
        #expect(PropositionCatalogue.proposer(f, installe: .init(origineCatalogue: ("2.0.0", "x"), accord: nil))
            == .plusAncienne(installee: "2.0.0", catalogue: "1.0.0"))
        #expect(PropositionCatalogue.proposer(f, installe: .init(origineCatalogue: nil, accord: nil)) == .pasDuCatalogue)
    }
}

// MARK: - Le vecteur croisé : produit et signé par la CLI Rust, vérifié ici

@Suite("Catalogue : vecteur d'or croisé Rust → Swift")
struct CatalogueCroiseTests {
    let dossier = VecteursPlugin.dossier.appendingPathComponent("catalogue", isDirectory: true)

    @Test("l'index que la CLI a produit et signé se vérifie, se lit, et son module s'installe")
    func croise() throws {
        let index = try Data(contentsOf: dossier.appendingPathComponent("index.json"))
        let sig = try Data(contentsOf: dossier.appendingPathComponent("index.json.sig"))
        let publique = try String(contentsOf: dossier.appendingPathComponent("test-cle-publique.txt"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cle = CleCatalogue(nom: "test", base64: publique)
        #expect((try? SignatureCatalogue.verifier(index: index, signature: sig, cles: [cle]).get()) != nil)
        let lu = try IndexCatalogue.depuis(json: index)
        #expect(lu.genere == 1_764_670_000)
        let f = try #require(lu.fiche("flux-exemple"))
        let module = try Data(contentsOf: dossier.appendingPathComponent("module.wasm"))
        let v = try InstallationCatalogue.verifier(module, fiche: f).get()
        #expect(v.fiche.version == "1.1.0")
        // Témoin : un octet changé dans l'index et la signature de la CLI ne passe plus.
        var altere = index
        altere[20] ^= 1
        #expect(SignatureCatalogue.verifier(index: altere, signature: sig, cles: [cle]) == .failure(ErreurCatalogue(.signatureInvalide)))
    }
}
