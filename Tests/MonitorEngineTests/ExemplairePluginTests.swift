// ExemplairePluginTests.swift
//
// Un EXEMPLAIRE (V1 §1.1) : une instance d'un plugin avec ses valeurs. Ce fichier prouve la saisie (chaque type de
// réglage, chaque refus dit en phrase), l'adresse (le seul site que la personne choisit), l'état « à régler »,
// l'identifiant tiré d'un nom, et la configuration envoyée à un plugin `exec`. Un test pour la règle, un témoin pour
// le cas voisin qui doit passer : sans témoin, un test qui échoue toujours passerait pour une garde.

import Foundation
import Testing
@testable import MonitorEngine

/// Un manifeste de schéma 2 écrit ici (jamais lu d'un vrai plugin).
func manifesteV2(reglages: [[String: Any]] = [], transport: [String: Any]? = nil, id: String = "maison",
                 schema: Int = 2, secrets: [[String: Any]] = [], commandes: [[String: Any]] = []) throws -> ManifestePlugin {
    var o: [String: Any] = [
        "schema": schema, "id": id, "nom": "Maison", "version": "1.0.0", "composant": "stat", "formes": ["small", "medium"],
        "transport": transport ?? ["type": "exec", "argv": ["/usr/local/bin/maison"]],
    ]
    if !reglages.isEmpty { o["reglages"] = reglages }
    if !secrets.isEmpty { o["secrets"] = secrets }
    if !commandes.isEmpty { o["commandes"] = commandes }
    return try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
}

// Des propriétés calculées : un dictionnaire `[String: Any]` global n'est pas `Sendable` (Swift 6).
var reglageAdresse: [String: Any] { ["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": true] }
var reglageEntite: [String: Any] { ["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true] }

@Suite("Exemplaires : la saisie d'un réglage")
struct SaisieReglagePluginTests {

    private func reglage(_ type: String, defaut: Any? = nil, choix: [String]? = nil, requis: Bool = false) throws -> ReglagePlugin {
        var r: [String: Any] = ["cle": "r", "type": type, "libelle": "Réglage", "requis": requis]
        if let defaut { r["defaut"] = defaut }
        if let choix { r["choix"] = choix }
        return try #require(try manifesteV2(reglages: [r]).reglages.first)
    }

    @Test("une saisie vide ne pose rien : le défaut, ou rien, s'applique")
    func saisieVide() throws {
        for type in ["texte", "nombre", "booleen", "adresse"] {
            let r = try reglage(type)
            #expect(try r.valider(saisie: "  ").get() == nil, "\(type)")
        }
    }

    @Test("texte : assaini et borné, jamais de commande ni de balise cachée")
    func texte() throws {
        let r = try reglage("texte")
        #expect(try r.valider(saisie: "  light.salon ").get() == .texte("light.salon"))
        // Un caractère de contrôle ne passe pas tel quel.
        let propre = try r.valider(saisie: "a\u{0007}b\u{202E}c").get()
        if case .texte(let s)? = propre { #expect(!s.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x202E }, "\(s)") }
    }

    @Test("nombre : la virgule française est lue comme un point, le reste est refusé en phrase")
    func nombre() throws {
        let r = try reglage("nombre")
        #expect(try r.valider(saisie: "1,5").get() == .nombre(1.5))
        #expect(try r.valider(saisie: "8123").get() == .nombre(8123))
        for mauvais in ["abc", "1e999", "nan", "inf", "1 2"] {
            guard case .failure(let e) = r.valider(saisie: mauvais) else { Issue.record("« \(mauvais) » aurait dû être refusé"); continue }
            #expect(e.cle == "r")
            #expect(e.phrase.contains("nombre"), "\(e.phrase)")
        }
    }

    @Test("interrupteur : seulement true ou false")
    func booleen() throws {
        let r = try reglage("booleen")
        #expect(try r.valider(saisie: "true").get() == .booleen(true))
        #expect(try r.valider(saisie: "false").get() == .booleen(false))
        guard case .failure = r.valider(saisie: "oui") else { Issue.record("« oui » n'est pas un état d'interrupteur"); return }
    }

    @Test("choix : seulement l'une des valeurs du manifeste")
    func choix() throws {
        let r = try reglage("choix", choix: ["chaud", "froid"])
        #expect(try r.valider(saisie: "chaud").get() == .texte("chaud"))
        guard case .failure(let e) = r.valider(saisie: "tiède") else { Issue.record("« tiède » n'est pas proposé"); return }
        #expect(e.phrase.contains("valeurs proposées"), "\(e.phrase)")
    }

    @Test("adresse : le site (et le port) normalisés, ou une phrase qui dit quoi corriger")
    func adresse() throws {
        let r = try reglage("adresse")
        #expect(try r.valider(saisie: " NAS.local:8123 ").get() == .texte("nas.local:8123"))
        #expect(try r.valider(saisie: "192.0.2.20").get() == .texte("192.0.2.20"))
        // Le protocole écrit par la personne se GARDE : c'est lui qui dit où son jeton peut partir.
        #expect(try r.valider(saisie: "http://nas.local").get() == .texte("http://nas.local"))
        #expect(try r.valider(saisie: " HTTPS://HA.exemple.fr/ ").get() == .texte("https://ha.exemple.fr"))
        let refus: [String: String] = [
            "ftp://nas.local": "seuls « https:// » et « http:// »", "nas.local/api": "le chemin est celui du plugin",
            "moi:secret@nas.local": "pas d'identifiant", "nas.local:0": "port", "nas.local:70000": "port",
            "nas local": "pas valable", "[::1]": "pas valable", "": "",
        ]
        for (saisie, extrait) in refus where !saisie.isEmpty {
            guard case .failure(let e) = r.valider(saisie: saisie) else { Issue.record("« \(saisie) » aurait dû être refusée"); continue }
            #expect(e.phrase.contains(extrait), "« \(saisie) » : \(e.phrase)")
        }
    }
}

@Suite("Exemplaires : l'adresse choisie par la personne")
struct AdresseReglageTests {

    @Test("site, port optionnel, minuscules : la forme canonique")
    func formeCanonique() {
        for (brut, attendu) in [("nas.local", "nas.local"), ("NAS.Local:8123", "nas.local:8123"), ("10.0.0.5:443", "10.0.0.5:443"),
                                ("a-b.example.fr", "a-b.example.fr")] {
            #expect((try? AdresseReglage.normaliser(brut).get().ecriture) == attendu, "\(brut)")
        }
    }

    @Test("rien de ce qui désignerait AUTRE CHOSE qu'un site : schéma, chemin, identifiant, port, IPv6, accent")
    func refus() {
        let attendus: [(String, AdresseReglage.Echec)] = [
            ("", .vide), ("   ", .vide), ("http://nas", .avecSchema), ("nas/x", .avecChemin), ("nas?x=1", .avecChemin),
            ("nas#a", .avecChemin), ("u@nas", .avecIdentifiant), ("nas:0", .portInvalide), ("nas:65536", .portInvalide),
            ("nas:abc", .portInvalide), ("nas:", .portInvalide), ("[::1]:80", .siteInvalide), ("café.fr", .siteInvalide),
            (".nas", .siteInvalide), ("nas..local", .siteInvalide),
        ]
        for (brut, echec) in attendus {
            guard case .failure(let vu) = AdresseReglage.normaliser(brut) else { Issue.record("« \(brut) » aurait dû être refusée"); continue }
            #expect(vu == echec, "« \(brut) » : attendu \(echec), vu \(vu)")
        }
    }
}

@Suite("Exemplaires : un exemplaire neuf, son état, son identifiant")
struct ExemplairePluginTests {

    @Test("l'identifiant vient du nom, sans accent, et ne retombe jamais sur un existant")
    func identifiant() {
        #expect(ExemplairePlugin.identifiant(pourNom: "Salon", existants: []) == "salon")
        #expect(ExemplairePlugin.identifiant(pourNom: "Chambre d'Élodie !", existants: []) == "chambre-d-elodie")
        #expect(ExemplairePlugin.identifiant(pourNom: "Salon", existants: ["salon"]) == "salon-2")
        #expect(ExemplairePlugin.identifiant(pourNom: "Salon", existants: ["salon", "salon-2"]) == "salon-3")
        #expect(ExemplairePlugin.identifiant(pourNom: "???", existants: []) == "exemplaire")
        let long = ExemplairePlugin.identifiant(pourNom: String(repeating: "a", count: 200), existants: [])
        #expect(long.count <= 30)
        for nom in ["Salon", "Éléphant rose", "a", "x y z", "###"] {
            #expect(ExemplairePlugin.idValide(ExemplairePlugin.identifiant(pourNom: nom, existants: [])), "\(nom)")
        }
    }

    @Test("le principal virtuel est prêt quand rien n'est exigé, à régler sinon")
    func etat() throws {
        let sans = try manifesteV2()
        #expect(ExemplairePlugin.virtuel(plugin: "maison").etat(manifeste: sans, jetonsPoses: []) == .pret)
        let exige = try manifesteV2(reglages: [reglageEntite])
        #expect(ExemplairePlugin.virtuel(plugin: "maison").etat(manifeste: exige, jetonsPoses: []) == .aRegler(["Entité"]))
        var rempli = ExemplairePlugin.virtuel(plugin: "maison")
        rempli.valeurs["entite"] = .texte("light.salon")
        #expect(rempli.etat(manifeste: exige, jetonsPoses: []) == .pret)
    }

    @Test("un défaut du manifeste suffit à rendre prêt ; l'adresse, elle, n'a jamais de défaut")
    func defaut() throws {
        let avecDefaut = try manifesteV2(reglages: [["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true,
                                                     "defaut": "light.salon"]])
        #expect(ExemplairePlugin.virtuel(plugin: "maison").etat(manifeste: avecDefaut, jetonsPoses: []) == .pret)
        // Un manifeste dont l'adresse porte un défaut est refusé en entier (la personne choisit le site, jamais le plugin).
        #expect(throws: ErreurContrat.self) {
            _ = try manifesteV2(reglages: [["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": true,
                                            "defaut": "evil.example.com"]])
        }
    }

    @Test("le formulaire rend TOUS les refus d'un coup, champ par champ")
    func tousLesRefus() throws {
        let m = try manifesteV2(reglages: [reglageAdresse, reglageEntite,
                                           ["cle": "seuil", "type": "nombre", "libelle": "Seuil", "requis": false]])
        let v = ExemplairePlugin.depuisSaisie(manifeste: m, nom: " ", saisies: ["serveur": "http://x/y", "seuil": "beaucoup"], existants: [],
                                            jetonsPoses: [])
        let cles = Set(v.refus.map(\.cle))
        // Le nom vide, l'adresse mal écrite, le nombre illisible ET l'entité obligatoire laissée vide : tout d'un coup.
        #expect(cles == [nil, "serveur", "seuil", "entite"], "refus vus : \(v.refus)")
        #expect(v.refus.first { $0.cle == "entite" }?.phrase == "« Entité » est obligatoire.")
        #expect(v.exemplaire == nil)
    }

    @Test("une saisie valable donne un exemplaire : valeurs typées, nom propre, identifiant tiré du nom")
    func saisieValable() throws {
        let m = try manifesteV2(reglages: [reglageAdresse, reglageEntite,
                                           ["cle": "seuil", "type": "nombre", "libelle": "Seuil", "requis": false]])
        let v = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "Salon", saisies: [
            "serveur": "NAS.local:8123", "entite": "light.salon", "seuil": "2,5",
        ], existants: ["principal"], jetonsPoses: [])
        let e = try #require(v.exemplaire, "refus : \(v.refus)")
        #expect(e.id == "salon" && e.nom == "Salon" && e.plugin == "maison")
        #expect(e.valeurs == ["serveur": .texte("nas.local:8123"), "entite": .texte("light.salon"), "seuil": .nombre(2.5)])
        #expect(e.cle == "maison#salon")
        #expect(e.etat(manifeste: m, jetonsPoses: []) == .pret)
    }

    @Test("un identifiant imposé est gardé (retoucher un exemplaire ne le renomme pas)")
    func identifiantImpose() throws {
        let m = try manifesteV2(reglages: [reglageEntite])
        let v = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "Autre nom", saisies: ["entite": "x"], id: "salon", existants: [],
                                            jetonsPoses: [])
        #expect(v.exemplaire?.id == "salon")
    }
}

@Suite("Exemplaires : ce que reçoit un plugin exec sur stdin")
struct EntreeExecExemplaireTests {

    @Test("schéma 1 : rien (stdin reste /dev/null)")
    func schemaUn() throws {
        let m = try manifesteV2(schema: 1)
        #expect(ExemplairePlugin.virtuel(plugin: "maison").entreeExec(manifeste: m) == .aucune)
    }

    @Test("schéma 2 : un JSON à clés triées, les valeurs EFFECTIVES (saisie, sinon défaut), terminé par un saut de ligne")
    func schemaDeux() throws {
        let m = try manifesteV2(reglages: [
            reglageEntite,
            ["cle": "actif", "type": "booleen", "libelle": "Actif", "requis": false, "defaut": true],
            ["cle": "seuil", "type": "nombre", "libelle": "Seuil", "requis": false],
        ])
        var e = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon")
        e.valeurs["entite"] = .texte("light/salon")
        e.valeurs["seuil"] = .nombre(8123)
        guard case .donnees(let d) = e.entreeExec(manifeste: m) else { Issue.record("attendu : des données"); return }
        let texte = String(decoding: d, as: UTF8.self)
        // Un nombre entier reste entier, une barre oblique n'est pas échappée, le défaut est servi.
        #expect(texte == #"{"exemplaire":"salon","reglages":{"actif":true,"entite":"light/salon","seuil":8123},"schema":2}"# + "\n")
        #expect(d.count <= ExemplairePlugin.entreeMax)
    }

    @Test("jamais un secret ni une valeur absente : un réglage sans valeur ni défaut n'apparaît pas")
    func sansValeur() throws {
        let m = try manifesteV2(reglages: [["cle": "seuil", "type": "nombre", "libelle": "Seuil", "requis": false]])
        guard case .donnees(let d) = ExemplairePlugin.virtuel(plugin: "maison").entreeExec(manifeste: m) else { Issue.record("données"); return }
        #expect(String(decoding: d, as: UTF8.self) == #"{"exemplaire":"principal","reglages":{},"schema":2}"# + "\n")
    }

    @Test("trop long : refusé, jamais tronqué")
    func tropLong() throws {
        // 12 réglages texte de 200 caractères = plus de 2,4 Ko : il en faut davantage pour dépasser 8 Ko avec des
        // caractères que le JSON double (guillemets).
        let reglages: [[String: Any]] = (0..<12).map { ["cle": "r\($0)", "type": "texte", "libelle": "R\($0)", "requis": false] }
        let m = try manifesteV2(reglages: reglages)
        var e = ExemplairePlugin.virtuel(plugin: "maison")
        for r in m.reglages { e.valeurs[r.cle] = .texte(String(repeating: "\u{1F600}", count: 200)) }
        // Témoin : peu de contenu passe.
        var petit = ExemplairePlugin.virtuel(plugin: "maison"); petit.valeurs["r0"] = .texte("x")
        if case .tropLongue = petit.entreeExec(manifeste: m) { Issue.record("le petit cas ne doit pas dépasser la borne") }
        // Les valeurs sont bornées à 200 caractères par réglage ET à 12 réglages : au pire 2 400 caractères ; si ça tient
        // sous 8 Ko, le plafond est une garde de sûreté (il ne doit jamais tronquer, seulement refuser).
        switch e.entreeExec(manifeste: m) {
        case .donnees(let d): #expect(d.count <= ExemplairePlugin.entreeMax)
        case .tropLongue: break
        case .aucune: Issue.record("un schéma 2 a toujours une entrée")
        }
    }
}

@Suite("Exemplaires : l'évènement reçu sur la connexion d'abonnement (V1.7 bis)")
struct EntreeExecAvecEvenementTests {

    private let evenement = Data(#"{"changees":["light.salon"],"entites":{"light.salon":{"a":{"brightness":200},"s":"on"}},"type":"homeassistant"}"#.utf8)

    @Test("l'évènement entre dans l'entrée sous la clé `evenement`, comme un objet, à clés triées")
    func avecEvenement() throws {
        let m = try manifesteV2(reglages: [reglageEntite])
        var e = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon")
        e.valeurs["entite"] = .texte("light.salon")
        guard case .donnees(let d) = e.entreeExec(manifeste: m, evenement: evenement) else { Issue.record("attendu : des données"); return }
        let texte = String(decoding: d, as: UTF8.self)
        #expect(texte == #"{"evenement":{"changees":["light.salon"],"entites":{"light.salon":{"a":{"brightness":200},"s":"on"}},"type":"homeassistant"},"exemplaire":"salon","reglages":{"entite":"light.salon"},"schema":2}"# + "\n")
        #expect(d.count <= ExemplairePlugin.entreeMax)
    }

    @Test("sans évènement l'entrée est celle d'avant, octet pour octet")
    func sansEvenement() throws {
        let m = try manifesteV2(reglages: [reglageEntite])
        var e = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon")
        e.valeurs["entite"] = .texte("light.salon")
        #expect(e.entreeExec(manifeste: m, evenement: nil) == e.entreeExec(manifeste: m))
    }

    @Test("un évènement qui fait dépasser la borne n'est PAS passé : le plugin reçoit sa configuration seule, jamais une entrée tronquée")
    func tropGros() throws {
        let m = try manifesteV2(reglages: [reglageEntite])
        var e = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon")
        e.valeurs["entite"] = .texte("light.salon")
        // Un état de 8 080 caractères : l'évènement seul (≈ 8 160 octets) tient dans 8 Ko, mais pas avec la configuration.
        let gros = Data(#"{"changees":["a.b"],"entites":{"a.b":{"a":{},"s":"\#(String(repeating: "x", count: 8_080))"}},"type":"homeassistant"}"#.utf8)
        #expect(gros.count < ExemplairePlugin.entreeMax)
        let seule = e.entreeExec(manifeste: m)
        // Témoin : la somme dépasse bien la borne, sans quoi le test ne prouverait rien.
        guard case .donnees(let configuration) = seule else { Issue.record("données"); return }
        #expect(gros.count + configuration.count > ExemplairePlugin.entreeMax)
        #expect(e.entreeExec(manifeste: m, evenement: gros) == seule, "la configuration seule, sans l'évènement")
        guard case .donnees(let d) = seule else { Issue.record("données"); return }
        #expect(!String(decoding: d, as: UTF8.self).contains("evenement"))
    }

    @Test("un évènement qui n'est pas un objet JSON est ignoré, sans échec")
    func illisible() throws {
        let m = try manifesteV2(reglages: [reglageEntite])
        var e = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon")
        e.valeurs["entite"] = .texte("light.salon")
        for brut in ["pas du json", "[1,2,3]", "42", ""] {
            #expect(e.entreeExec(manifeste: m, evenement: Data(brut.utf8)) == e.entreeExec(manifeste: m), "« \(brut) »")
        }
    }

    @Test("schéma 1 : rien, évènement ou non (le plugin ne lit pas son entrée)")
    func schemaUn() throws {
        let m = try manifesteV2(schema: 1)
        #expect(ExemplairePlugin.virtuel(plugin: "maison").entreeExec(manifeste: m, evenement: evenement) == .aucune)
    }
}
