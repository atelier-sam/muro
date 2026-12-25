// BoiteBrancheeTests.swift
//
// Ce que l'APPLICATION fait autour de la boîte (V2 §2.3), sans hôte réel :
//  - le droit de rendre (`autoriserModule`) : deux verdicts, une copie privée du module, jamais l'original ;
//  - le jugement de chaque lecture demandée (`adresseDeBoite`) : sites déclarés, site choisi par l'exemplaire, rien d'autre ;
//  - les en-têtes NOMMÉS par le module (`entetes(nommes:)`) : déclarés ou rien, jeton lu après le jugement du site ;
//  - la lecture brute (`lireBrut`) : un statut d'erreur est une réponse, une redirection n'est pas suivie, 1 Mo au plus,
//    pas de cookie rendu au module ;
//  - l'issue d'un rendu vue comme une lecture (`octets(de:)`).
// Le serveur est de BOUCLE LOCALE (jamais le LAN : xctest y est bloqué). Les jetons sont FICTIFS, le trousseau de TEST.

import Foundation
import Testing
@testable import MonitorEngine

private let JETON = "jeton-fictif-boite-0123456789"

private var reglageServeur: [String: Any] { ["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": true] }

private func wasm(hotes: [String] = ["nas.local:8123"], entetes: [String: String]? = nil) -> [String: Any] {
    var t: [String: Any] = ["type": "wasm", "module": "plugin.wasm", "hotes": hotes]
    if let entetes { t["entetes"] = entetes }
    return t
}

// MARK: - Le droit de rendre

/// Un plugin `wasm` installé : son manifeste et un module (octets quelconques : l'APPLICATION ne lit pas le WebAssembly,
/// elle le copie et en juge l'empreinte ; l'hôte le compile).
private func installerModule(_ octets: Data = Data("\0asm-faux-module".utf8)) throws -> PluginInstalle {
    let p = try PluginInstalle(id: "maison", transport: wasm(), schema: 2)
    try octets.write(to: p.dossier.appendingPathComponent("plugin.wasm"))
    return p
}

@Suite("Boîte : le droit de rendre un module", .serialized)
struct AutoriserModuleTests {

    @Test("jamais approuvé : refusé, rien n'est copié")
    func nonApprouve() throws {
        let p = try installerModule(); defer { p.nettoyer() }
        guard case .failure(.etat(.nonApprouve)) = p.registre.autoriserModule(p.decouvert) else {
            Issue.record("attendu : non approuvé"); return
        }
        #expect(p.instantanesPresents.isEmpty)
    }

    @Test("approuvé : une COPIE privée, mêmes octets, son empreinte ; le ménage la retire")
    func approuve() throws {
        let octets = Data("\0asm-module-approuve".utf8)
        let p = try installerModule(octets); defer { p.nettoyer() }
        try p.approuver()
        let m = try p.registre.autoriserModule(p.decouvert).get()
        let original = p.dossier.appendingPathComponent("plugin.wasm").resolvingSymlinksInPath().path
        #expect(URL(fileURLWithPath: m.module).resolvingSymlinksInPath().path != original, "l'hôte doit lire la copie, jamais l'original")
        #expect(FileManager.default.contents(atPath: m.module) == octets)
        #expect(m.sha256 == EmpreintesPlugin.sha256(octets))
        #expect(m.id == "maison")
        #expect(p.instantanesPresents.count == 1)
        m.nettoyer()
        #expect(!FileManager.default.fileExists(atPath: m.module))
        #expect(p.instantanesPresents.isEmpty)
        m.nettoyer()   // deux fois : sans effet
    }

    @Test("le module change après l'approbation : suspendu, rien n'est copié")
    func moduleChange() throws {
        let p = try installerModule(); defer { p.nettoyer() }
        try p.approuver()
        try Data("\0asm-autre-module".utf8).write(to: p.dossier.appendingPathComponent("plugin.wasm"))
        guard case .failure(.etat(.suspendu)) = p.registre.autoriserModule(p.redecouvert()) else {
            Issue.record("attendu : suspendu"); return
        }
        #expect(p.instantanesPresents.isEmpty)
    }

    @Test("le module change ENTRE les deux verdicts : le second, sur la copie, refuse, et la copie est retirée")
    func entreDeuxVerdicts() throws {
        let p = try installerModule(); defer { p.nettoyer() }
        try p.approuver()
        let module = p.dossier.appendingPathComponent("plugin.wasm")
        p.registre.apresLePremierVerdict = { try? Data("\0asm-glisse".utf8).write(to: module) }
        guard case .failure(.etat(.suspendu)) = p.registre.autoriserModule(p.decouvert) else {
            Issue.record("attendu : suspendu au second verdict"); return
        }
        #expect(p.instantanesPresents.isEmpty, "une copie refusée ne reste pas")
    }

    @Test("le module disparaît : refusé avec sa raison")
    func moduleAbsent() throws {
        let p = try installerModule(); defer { p.nettoyer() }
        try p.approuver()
        try FileManager.default.removeItem(at: p.dossier.appendingPathComponent("plugin.wasm"))
        #expect((try? p.registre.autoriserModule(p.decouvert).get()) == nil)
        #expect(p.instantanesPresents.isEmpty)
    }

    @Test("un plugin exec ne se rend pas dans la boîte ; un module ne se lance pas comme un programme")
    func transportsCroises() throws {
        let exec = try PluginInstalle(); defer { exec.nettoyer() }
        try exec.approuver()
        #expect(exec.registre.autoriserModule(exec.decouvert).isFailure(.transportNonWasm))

        let p = try installerModule(); defer { p.nettoyer() }
        try p.approuver()
        #expect(p.registre.autoriser(p.decouvert, home: "/").isFailure(.transportNonExec))
    }

    @Test("la copie porte le manifeste RELU au verdict (les lectures sont jugées sur lui)")
    func manifesteRelu() throws {
        let p = try installerModule(); defer { p.nettoyer() }
        try p.approuver()
        let m = try p.registre.autoriserModule(p.decouvert).get(); defer { m.nettoyer() }
        guard case .wasm(let module, let hotes) = m.manifeste.transport else { Issue.record("transport wasm attendu"); return }
        #expect(module == "plugin.wasm")
        #expect(hotes == ["nas.local:8123"])
    }
}

// MARK: - Les sites qu'un module peut lire

@Suite("Boîte : les sites d'un module")
struct SitesDeBoiteTests {

    @Test("les sites déclarés, plus celui que l'exemplaire choisit ; un autre exemplaire n'en hérite pas")
    func sites() throws {
        let m = try manifesteV2(reglages: [reglageServeur], transport: wasm(hotes: ["api.open-meteo.com", "nas.local:8123"]))
        var salon = ExemplairePlugin(plugin: "maison", id: "salon"); salon.valeurs["serveur"] = .texte("ha.local:8123")
        let cave = ExemplairePlugin(plugin: "maison", id: "cave")
        #expect(salon.hotesAutorises(manifeste: m) == [HoteAutorise(hote: "api.open-meteo.com", port: nil),
                                                        HoteAutorise(hote: "nas.local", port: 8123),
                                                        HoteAutorise(hote: "ha.local", port: 8123)])
        #expect(cave.hotesAutorises(manifeste: m) == [HoteAutorise(hote: "api.open-meteo.com", port: nil),
                                                       HoteAutorise(hote: "nas.local", port: 8123)])
    }

    @Test("une adresse d'un site déclaré passe telle quelle, http ou https")
    func declaree() throws {
        let m = try manifesteV2(transport: wasm())
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        #expect(try e.adresseDeBoite(manifeste: m, url: "http://nas.local:8123/api/states?x=1").get() == "http://nas.local:8123/api/states?x=1")
        #expect(throws: Never.self) { _ = try e.adresseDeBoite(manifeste: m, url: "https://nas.local:8123/").get() }
    }

    @Test("tout autre site est refusé, même voisin : autre port, sous-domaine, suffixe, sans port")
    func horsListe() throws {
        let m = try manifesteV2(transport: wasm())
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        for autre in ["http://nas.local/api", "http://nas.local:9999/api", "http://sub.nas.local:8123/",
                      "https://nas.local:8123.evil.example/", "http://evil.example/?nas.local:8123",
                      "http://nas.local:8123@evil.example/"] {
            guard case .failure(let echec) = e.adresseDeBoite(manifeste: m, url: autre) else {
                Issue.record("\(autre) aurait dû être refusé"); continue
            }
            switch echec {
            case .hoteNonAutorise, .adresseRefusee: break
            default: Issue.record("\(autre) : \(echec)")
            }
        }
    }

    @Test("un autre schéma qu'http(s) est refusé")
    func schema() throws {
        let m = try manifesteV2(transport: wasm())
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        for autre in ["file:///etc/passwd", "ftp://nas.local:8123/", "ws://nas.local:8123/", "nas.local:8123/api"] {
            #expect((try? e.adresseDeBoite(manifeste: m, url: autre).get()) == nil, "\(autre)")
        }
    }

    @Test("un module sans site ne lit rien")
    func sansSite() throws {
        let m = try manifesteV2(transport: ["type": "wasm", "module": "plugin.wasm"])
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        #expect(e.hotesAutorises(manifeste: m).isEmpty)
        #expect((try? e.adresseDeBoite(manifeste: m, url: "https://exemple.fr/").get()) == nil)
    }
}

// MARK: - Les en-têtes nommés

/// Un trousseau d'essai : service propre à l'essai, jamais celui de production.
private func trousseauDeTest() -> JetonsPlugin {
    JetonsPlugin(racine: "fr.exemple.dashboard.test.boite-\(UUID().uuidString).")
}

@Suite("Boîte : les en-têtes nommés par le module", .serialized)
struct EntetesNommesTests {

    private func manifeste() throws -> ManifestePlugin {
        try manifesteV2(transport: wasm(entetes: ["Authorization": "Bearer {secret.jeton}", "Accept-Language": "fr"]),
                        secrets: [["nom": "jeton", "libelle": "Jeton", "hotes": ["nas.local:8123"]]])
    }

    @Test("un nom déclaré (casse libre) est formé ; le jeton y est, vers SON site")
    func declare() throws {
        let j = trousseauDeTest()
        let m = try manifeste()
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        defer { j.effacerTout(de: e, manifeste: m) }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "salon", nom: "jeton"))
        let t = try j.entetes(nommes: ["authorization"], manifeste: m, exemplaire: e, adresse: "https://nas.local:8123/api").get()
        #expect(t == ["Authorization": "Bearer \(JETON)"])
        #expect(try j.entetes(nommes: [], manifeste: m, exemplaire: e, adresse: "https://nas.local:8123/api").get().isEmpty,
                "rien de nommé, rien d'envoyé")
    }

    @Test("un nom non déclaré refuse la requête entière, sans valeur dans la phrase")
    func nonDeclare() throws {
        let j = trousseauDeTest()
        let m = try manifeste()
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        defer { j.effacerTout(de: e, manifeste: m) }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "salon", nom: "jeton"))
        guard case .failure(let echec) = j.entetes(nommes: ["authorization", "cookie"], manifeste: m, exemplaire: e,
                                                   adresse: "https://nas.local:8123/api") else {
            Issue.record("attendu : refus"); return
        }
        #expect(echec == .enteteNonDeclare("cookie"))
        #expect(echec.phrase.contains("« cookie »"))
        #expect(!echec.phrase.contains(JETON))
    }

    @Test("le jeton ne part pas vers un site qui n'est pas le sien")
    func autreSite() throws {
        let j = trousseauDeTest()
        let m = try manifesteV2(transport: wasm(hotes: ["nas.local:8123", "api.exemple.fr"],
                                                entetes: ["Authorization": "Bearer {secret.jeton}"]),
                                secrets: [["nom": "jeton", "libelle": "Jeton", "hotes": ["nas.local:8123"]]])
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        defer { j.effacerTout(de: e, manifeste: m) }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "salon", nom: "jeton"))
        let r = j.entetes(nommes: ["Authorization"], manifeste: m, exemplaire: e, adresse: "https://api.exemple.fr/v1")
        #expect((try? r.get())?.values.contains { $0.contains(JETON) } != true)
    }

    @Test("une lecture refusée ne touche pas le réseau : la phrase revient au module")
    func lectureRefusee() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try manifeste()
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        let r = await LecteurPlugin.lectureDeBoite(url: serveur.url, noms: [], manifeste: m, exemplaire: e,
                                                   jetons: trousseauDeTest(), echeance: 5, session: nil)
        guard case .refusee(let phrase) = r else { Issue.record("attendu : refusée, reçu \(r)"); return }
        #expect(phrase.contains("127.0.0.1"))
        #expect(serveur.connexions == 0, "une requête est partie vers un site non déclaré")
    }

    @Test("un en-tête non déclaré refuse la lecture avant le réseau")
    func enteteRefuse() async throws {
        let serveur = try await ServeurLoopback.demarrer(); defer { serveur.arreter() }
        let m = try manifesteV2(transport: wasm(hotes: ["127.0.0.1:\(serveur.port)"]))
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        let r = await LecteurPlugin.lectureDeBoite(url: serveur.url, noms: ["x-cle"], manifeste: m, exemplaire: e,
                                                   jetons: trousseauDeTest(), echeance: 5, session: nil)
        guard case .refusee = r else { Issue.record("attendu : refusée, reçu \(r)"); return }
        #expect(serveur.connexions == 0)
    }

    @Test("une lecture jugée part, avec ses en-têtes formés, et revient telle quelle")
    func lectureJugee() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(#"{"etat":"on"}"#.utf8))); defer { serveur.arreter() }
        let m = try manifesteV2(transport: wasm(hotes: ["127.0.0.1:\(serveur.port)"], entetes: ["Accept-Language": "fr"]))
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        let r = await LecteurPlugin.lectureDeBoite(url: serveur.url, noms: ["accept-language"], manifeste: m, exemplaire: e,
                                                   jetons: trousseauDeTest(), echeance: 5, session: nil)
        guard case .reponse(200, _, let corps) = r else { Issue.record("attendu : 200, reçu \(r)"); return }
        #expect(corps == Data(#"{"etat":"on"}"#.utf8))
        #expect(serveur.entetesRecus.first?["accept-language"] == "fr")
    }
}

// MARK: - La lecture brute

@Suite("Boîte : la lecture brute rendue au module", .serialized)
struct LectureBruteTests {

    @Test("un statut d'erreur est une réponse : le module en juge")
    func statutErreur() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(statut: 404, corps: Data("absent".utf8))); defer { serveur.arreter() }
        let r = await LecteurPlugin.lireBrut(http: serveur.url, echeance: 5)
        guard case .reponse(404, let entetes, let corps) = r else { Issue.record("attendu : 404, reçu \(r)"); return }
        #expect(corps == Data("absent".utf8))
        #expect(entetes.contains { $0.0 == "content-type" }, "noms en minuscules")
    }

    @Test("une redirection n'est pas suivie : son statut revient, rien d'autre")
    func redirection() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(statut: 302)); defer { serveur.arreter() }
        serveur.regler { $0.location = "http://127.0.0.1:9/ailleurs" }
        #expect(await LecteurPlugin.lireBrut(http: serveur.url, echeance: 5) == .redirection(302))
        #expect(serveur.requetes == 1)
    }

    @Test("un cookie posé par le service n'arrive jamais au module")
    func sansCookie() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(cookie: "session=abc", corps: Data("{}".utf8))); defer { serveur.arreter() }
        guard case .reponse(_, let entetes, _) = await LecteurPlugin.lireBrut(http: serveur.url, echeance: 5) else {
            Issue.record("attendu : une réponse"); return
        }
        #expect(!entetes.contains { $0.0 == "set-cookie" })
        _ = await LecteurPlugin.lireBrut(http: serveur.url, echeance: 5)
        #expect(serveur.cookiesRecus.allSatisfy { $0 == nil }, "\(serveur.cookiesRecus)")
    }

    @Test("un corps plus gros que la borne : trop gros, rien de lu ; à la borne, lu")
    func borne() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(repeating: 0x61, count: 2048))); defer { serveur.arreter() }
        #expect(await LecteurPlugin.lireBrut(http: serveur.url, echeance: 5, corpsMax: 2047) == .tropGrosse)
        guard case .reponse(200, _, let corps) = await LecteurPlugin.lireBrut(http: serveur.url, echeance: 5, corpsMax: 2048) else {
            Issue.record("attendu : lu à la borne"); return
        }
        #expect(corps.count == 2048)
    }

    @Test("un service lent : délai dépassé")
    func lent() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(delaiReponse: 3, corps: Data("{}".utf8))); defer { serveur.arreter() }
        #expect(await LecteurPlugin.lireBrut(http: serveur.url, echeance: 0.5) == .delaiDepasse)
    }

    @Test("personne n'écoute : injoignable, avec sa raison")
    func injoignable() async {
        guard case .injoignable(let raison) = await LecteurPlugin.lireBrut(http: "http://127.0.0.1:9/x", echeance: 5) else {
            Issue.record("attendu : injoignable"); return
        }
        #expect(!raison.isEmpty)
    }

    @Test("une adresse illisible n'est pas lue")
    func illisible() async {
        guard case .refusee = await LecteurPlugin.lireBrut(http: "pas une adresse", echeance: 5) else {
            Issue.record("attendu : refusée"); return
        }
    }
}

// MARK: - L'issue d'un rendu

@Suite("Boîte : l'issue d'un rendu vue comme une lecture")
struct IssueBoiteLectureTests {

    private let mesures = MesuresBoite(calculMs: 1, dureeMs: 2, lectures: 0, journal: nil)

    @Test("une réponse devient les octets à décoder ; vide, c'est une sortie vide")
    func reponse() {
        #expect(LecteurPlugin.octets(de: .fini(.reponse(#"{"x":1}"#), mesures)) == .success(Data(#"{"x":1}"#.utf8)))
        #expect(LecteurPlugin.octets(de: .fini(.reponse(""), mesures)) == .failure(.sortieVide))
    }

    @Test("erreur du plugin, échec de la boîte, boîte absente : chacun sa phrase")
    func echecs() {
        #expect(LecteurPlugin.octets(de: .fini(.erreur(cote: "service", message: "dort"), mesures))
                == .failure(.boite(.erreurPlugin(cote: "service", message: "dort"))))
        #expect(LecteurPlugin.octets(de: .fini(.echec(cause: "memoire", detail: nil), mesures))
                == .failure(.boite(.echec(cause: "memoire", detail: nil))))
        #expect(LecteurPlugin.octets(de: .indisponible("l'hôte manque")) == .failure(.boite(.indisponible("l'hôte manque"))))
        #expect(EchecLecturePlugin.boite(.echec(cause: "memoire", detail: nil)).phrase.contains("32 Mo"))
    }

    @Test("annulé, par l'application ou par l'hôte : annulé")
    func annule() {
        #expect(LecteurPlugin.octets(de: .annule) == .failure(.annule))
        #expect(LecteurPlugin.octets(de: .fini(.echec(cause: "annule", detail: nil), mesures)) == .failure(.annule))
    }
}

// MARK: - Les jetons posés dans une lecture, masqués dans ce que le module rend (re-revue Codex de 19e6b1d, A4)

/// Un faux hôte qui lit UNE fois (le site et l'en-tête `authorization`), puis rend le CORPS reçu dans une erreur : un
/// service qui répète le jeton qu'on lui a envoyé, tel qu'un module le recopierait. Un second argument (facultatif) est
/// un fichier où il écrit la ligne `http` TELLE QUE L'APPLICATION LUI A REMISE (statut, en-têtes, corps en base64) : tout
/// ce que son module lirait de la réponse (C2).
private let hoteQuiRecopie = #"""
#!/bin/sh
url="$1"
echo '{"type":"pret","version":"0.1.0-faux","wit":"dashboard:plugin@2.0.0","moteur":"faux"}'
while IFS= read -r ligne; do
  id=$(printf '%s' "$ligne" | sed -E 's/.*"id":([0-9]+).*/\1/')
  case "$ligne" in
    *'"op":"quitter"'*) exit 0 ;;
    *'"op":"rendre"'*)
      echo "{\"type\":\"http\",\"id\":$id,\"lecture\":0,\"url\":\"$url\",\"entetes\":[\"authorization\"]}" ;;
    *'"op":"http"'*)
      corps=$(printf '%s' "$ligne" | sed -nE 's/.*"corps_b64":"([^"]*)".*/\1/p' | base64 -d)
      if [ -n "$2" ]; then printf '%s' "$ligne" > "$2"; fi
      echo "{\"type\":\"fin\",\"id\":$id,\"resultat\":{\"type\":\"erreur\",\"cote\":\"service\",\"message\":\"$corps\"}}" ;;
  esac
done
exit 0
"""#

@Suite("Boîte : les jetons d'une lecture, masqués dans ce que le module rend", .serialized)
struct MasqueDesJetonsTests {

    private let mesures = MesuresBoite(calculMs: 1, dureeMs: 2, lectures: 1, journal: nil)

    // La collecte et son masque.

    @Test("une valeur de 8 caractères et plus devient « ••• », où qu'elle soit ; le reste du texte est intact")
    func masqueLesLongues() {
        let c = CollecteSecrets()
        c.ajouter(JETON)
        let texte = "jeton invalide : \(JETON) (reçu \(JETON), refusé)"
        #expect(c.masquer(texte) == "jeton invalide : ••• (reçu •••, refusé)")
        #expect(c.masquer("rien à cacher ici") == "rien à cacher ici", "voisin positif : un texte sans jeton ne bouge pas")
    }

    @Test("au-dessous de 8 caractères, rien n'est noté ni masqué : un fragment court se trouve par hasard partout")
    func ignoreLesCourtes() {
        let c = CollecteSecrets()
        c.ajouter("abcdefg")          // 7
        c.ajouter("")
        #expect(c.estVide)
        #expect(c.masquer("abcdefg et abcdefg") == "abcdefg et abcdefg")
        c.ajouter("abcdefgh")         // 8 : la limite est incluse
        #expect(!c.estVide)
        #expect(c.masquer("abcdefg abcdefgh") == "abcdefg •••")
    }

    @Test("la valeur est masquée aussi sous son écriture JSON (guillemet, barre oblique inverse, barre)")
    func ecritureJSON() {
        let c = CollecteSecrets()
        c.ajouter(#"ab"cd\ef/gh"#)
        // Dans un texte JSON, la valeur s'écrit `ab\"cd\\ef\/gh` ; nue, elle reste `ab"cd\ef/gh`.
        #expect(c.masquer(#"{"x":"ab\"cd\\ef\/gh"}"#) == #"{"x":"•••"}"#)
        #expect(c.masquer(#"nu : ab"cd\ef/gh"#) == "nu : •••")
    }

    @Test("une valeur contenue dans une autre ne laisse pas de reste : la plus longue d'abord")
    func laPlusLongueDAbord() {
        let c = CollecteSecrets()
        c.ajouter("abcdefgh")
        c.ajouter("abcdefghijkl")
        #expect(c.masquer("x abcdefghijkl y") == "x ••• y")
    }

    // C2 : le masque travaille sur les OCTETS, sous toutes les écritures d'une valeur.

    @Test("C2 : un corps qui n'est pas de l'UTF-8 est masqué à l'octet, le reste intact")
    func corpsNonUTF8() {
        let c = CollecteSecrets(); c.ajouter(JETON)
        let tete: [UInt8] = [0xFF, 0xFE, 0x00, 0xC3], queue: [UInt8] = [0x80, 0xE2, 0x82]
        let corps = Data(tete + Array("jeton=\(JETON);".utf8) + queue)
        let attendu = Data(tete + Array("jeton=•••;".utf8) + queue)
        #expect(c.masquer(corps) == attendu, "octets rendus : \([UInt8](c.masquer(corps)))")
        // La version texte appelle la même fonction : même résultat sur un texte valide.
        #expect(c.masquer("a \(JETON) b") == "a ••• b")
    }

    @Test("C2 : une valeur à « + / = » encodée pour cent est masquée, en minuscules comme en majuscules, même à moitié encodée")
    func pourCent() {
        let c = CollecteSecrets(); c.ajouter(JETON_A_SYMBOLES)
        for ecrit in ["ab%2Bcd%2Fef%3Dgh-0123456789",      // majuscules
                      "ab%2bcd%2fef%3dgh-0123456789",      // minuscules
                      "ab%2Bcd/ef%3Dgh-0123456789",        // la barre laissée nue (`quote` de Python)
                      "%61b%2bcd%2fef%3dgh%2D0123456789",  // même un caractère non réservé encodé
                      "ab+cd/ef=gh-0123456789"] {          // telle quelle
            #expect(c.masquer(Data("?token=\(ecrit)&p=2".utf8)) == Data("?token=•••&p=2".utf8), "non masquée : \(ecrit)")
        }
        // Dans un texte JSON : la barre écrite `\/`, le plus écrit `+`.
        #expect(c.masquer(#"{"x":"ab+cd\/ef=gh-0123456789"}"#) == #"{"x":"•••"}"#)
    }

    @Test("C2, voisin positif : un corps sans la valeur est rendu À L'OCTET près ; un début d'écriture n'est pas la valeur")
    func corpsSansValeur() {
        let c = CollecteSecrets(); c.ajouter(JETON_A_SYMBOLES)
        let corps = Data([0x00, 0xFF, 0x25, 0x32] + Array("%2B ab%2Bcd ab+cd/ef jeton=ab%2Bcd%2Fef%3Dgh-012345678 \\u002b".utf8) + [0x80])
        #expect(c.masquer(corps) == corps, "un corps sans la valeur a changé")
        #expect(CollecteSecrets().masquer(Data(JETON_A_SYMBOLES.utf8)) == Data(JETON_A_SYMBOLES.utf8), "sans valeur notée, rien ne bouge")
        #expect(c.masquer(Data()) == Data())
    }

    @Test("C2 : une valeur de 7 caractères n'est ni notée ni masquée, sous aucune de ses écritures")
    func septCaracteresSurLesOctets() {
        let c = CollecteSecrets(); c.ajouter("abc+def")   // 7
        #expect(c.estVide)
        let corps = Data("abc+def abc%2Bdef \"abc+def\"".utf8)
        #expect(c.masquer(corps) == corps)
        c.ajouter("abc+defg")                              // 8
        #expect(c.masquer(Data("abc%2Bdefg".utf8)) == Data("•••".utf8))
    }

    @Test("C2 : deux valeurs qui se recouvrent donnent UN masque, sans reste de l'une ni de l'autre")
    func valeursQuiSeRecouvrent() {
        let c = CollecteSecrets()
        c.ajouter("abcdefgh"); c.ajouter("defghijk")
        #expect(c.masquer(Data("x abcdefghijk y".utf8)) == Data("x ••• y".utf8))
    }

    @Test("C2 : une valeur faite d'un même caractère répété ne laisse pas de reste visible")
    func memeOctetRepete() {
        let c = CollecteSecrets(); c.ajouter("aaaaaaaa")
        #expect(c.masquer(Data("aaaaaaaaaaaa".utf8)) == Data("•••".utf8), "il reste des « a » du jeton")
    }

    @Test("C2 : l'adresse qui porte une valeur notée, telle quelle ou décodée, est reconnue ; une autre non")
    func reconnaitreUneAdresse() {
        let c = CollecteSecrets()
        #expect(!c.adresseContientUneValeur("http://h/?t=\(JETON_A_SYMBOLES)"), "rien n'est noté : rien à reconnaître")
        c.ajouter(JETON_A_SYMBOLES)
        #expect(c.adresseContientUneValeur("http://h/?t=\(JETON_A_SYMBOLES)"))
        #expect(c.adresseContientUneValeur("http://h/?t=ab%2Bcd%2Fef%3Dgh-0123456789"))
        #expect(c.adresseContientUneValeur("http://h/?t=ab%2bcd%2fef%3dgh-0123456789"))
        #expect(!c.adresseContientUneValeur("http://h/?t=ab%2Bcd&u=ef%3Dgh-0123456789"), "des morceaux séparés ne sont pas la valeur")
        #expect(!c.adresseContientUneValeur("http://h/api/etat?page=2"))
    }

    // L'issue d'un rendu.

    @Test("le message d'erreur, le texte du rendu et le détail d'un échec sont masqués ; le code reste")
    func issueMasquee() {
        let c = CollecteSecrets(); c.ajouter(JETON)
        #expect(LecteurPlugin.octets(de: .fini(.erreur(cote: "service", message: "401 : \(JETON)"), mesures), masquer: c)
                == .failure(.boite(.erreurPlugin(cote: "service", message: "401 : •••"))))
        #expect(LecteurPlugin.octets(de: .fini(.reponse(#"{"x":"\#(JETON)"}"#), mesures), masquer: c)
                == .success(Data(#"{"x":"•••"}"#.utf8)))
        #expect(LecteurPlugin.octets(de: .fini(.echec(cause: "piege", detail: "panique : \(JETON)"), mesures), masquer: c)
                == .failure(.boite(.echec(cause: "piege", detail: "panique : •••"))))
        #expect(LecteurPlugin.octets(de: .indisponible("hôte : \(JETON)"), masquer: c)
                == .failure(.boite(.indisponible("hôte : •••"))))
    }

    @Test("le masque passe AVANT la troncature : la phrase affichée ne montre pas un morceau du jeton")
    func avantLaTroncature() {
        let c = CollecteSecrets(); c.ajouter(JETON)
        // Le jeton commence juste avant la borne de 200 caractères de la phrase : tronqué d'abord, il en resterait la tête.
        let message = String(repeating: "x", count: 190) + JETON
        guard case .failure(let e) = LecteurPlugin.octets(de: .fini(.erreur(cote: "service", message: message), mesures), masquer: c)
        else { Issue.record("attendu : échec"); return }
        #expect(!e.phrase.contains("jeton-fic"), "un morceau du jeton est à l'écran : \(e.phrase)")
    }

    @Test("sans collecte, ou sans jeton noté, le texte du module passe tel quel")
    func voisinSansMasque() {
        let vide = CollecteSecrets()
        let attendu: Result<Data, EchecLecturePlugin> = .failure(.boite(.erreurPlugin(cote: "service", message: "dort : \(JETON)")))
        #expect(LecteurPlugin.octets(de: .fini(.erreur(cote: "service", message: "dort : \(JETON)"), mesures)) == attendu)
        #expect(LecteurPlugin.octets(de: .fini(.erreur(cote: "service", message: "dort : \(JETON)"), mesures), masquer: vide) == attendu)
    }

    // Ce que la lecture note.

    @Test("les en-têtes formés notent la valeur du jeton posé, et seulement celle des en-têtes demandés")
    func lectureNoteLeJeton() throws {
        let j = trousseauDeTest()
        let m = try manifesteV2(transport: wasm(entetes: ["Authorization": "Bearer {secret.jeton}", "Accept-Language": "fr"]),
                                secrets: [["nom": "jeton", "libelle": "Jeton", "hotes": ["nas.local:8123"]]])
        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        defer { j.effacerTout(de: e, manifeste: m) }
        #expect(j.poser(JETON, plugin: "maison", exemplaire: "salon", nom: "jeton"))

        let sansJeton = CollecteSecrets()
        _ = try j.entetes(nommes: ["accept-language"], manifeste: m, exemplaire: e, adresse: "https://nas.local:8123/api",
                          collecte: sansJeton).get()
        #expect(sansJeton.estVide, "aucun jeton n'a été posé dans cette lecture : rien à masquer")

        let avecJeton = CollecteSecrets()
        _ = try j.entetes(nommes: ["authorization"], manifeste: m, exemplaire: e, adresse: "https://nas.local:8123/api",
                          collecte: avecJeton).get()
        #expect(avecJeton.notees == [JETON])
    }

    // De bout en bout : app → faux hôte → service qui répète le jeton → ce que l'app rend.

    /// `trace` : un fichier où le faux hôte écrit la ligne `http` que l'application lui a remise (cf `hoteQuiRecopie`).
    /// `essai` : le jeton n'est PAS posé, il est seulement tapé (`JetonsPlugin.pourUnEssai`), et le témoin note ce que l'app a obtenu.
    private func rendre(corpsDuService: String, secretPose: String = JETON, trace: URL? = nil,
                        statut: Int = 200, essai: (TemoinLectures, JetonsPlugin)? = nil) async throws -> Result<Data, EchecLecturePlugin> {
        let serveur = try await ServeurLoopback.demarrer(.init(statut: statut, corps: Data(corpsDuService.utf8))); defer { serveur.arreter() }
        let site = "127.0.0.1:\(serveur.port)"
        let p = try PluginInstalle(id: "maison", transport: wasm(hotes: [site], entetes: ["Authorization": "Bearer {secret.jeton}"]),
                                   schema: 2, secrets: [["nom": "jeton", "libelle": "Jeton", "hotes": [site]]])
        defer { p.nettoyer() }
        try Data("\0asm-faux-module".utf8).write(to: p.dossier.appendingPathComponent("plugin.wasm"))
        let decouvert = p.redecouvert()
        try p.approuver(decouvert)

        let faux = p.banc.racine.appendingPathComponent("dashboard-plugin-hote")
        try Data(hoteQuiRecopie.utf8).write(to: faux)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: faux.path)
        let hote = HoteBoite(executable: faux, arguments: [serveur.url] + (trace.map { [$0.path] } ?? []))

        let e = ExemplairePlugin(plugin: "maison", id: "salon")
        let j = try essai?.1.pourUnEssai(["jeton": secretPose], de: e, manifeste: #require(decouvert.manifeste)) ?? trousseauDeTest()
        defer { j.effacerTout(de: e, manifeste: decouvert.manifeste!) }
        if essai == nil { try #require(j.poser(secretPose, plugin: "maison", exemplaire: "salon", nom: "jeton"), "trousseau d'essai") }

        let r = await LecteurPlugin.lire(boite: decouvert, exemplaire: e, config: "{}", approbations: p.registre,
                                         limiteur: LimiteurExecutions(maximum: 2), hote: hote, echeanceHttp: 5,
                                         session: nil, jetons: j, temoin: essai?.0)
        await hote.arreter()
        return r
    }

    /// Une lecture sans jeton ne part pas (constat `.refusee`) : un statut prouve que le jeton TAPÉ est bien parti.
    @Test("l'essai d'une clé lit avec elle, note ce que le serveur a répondu, et n'écrit rien au trousseau", arguments: [200, 401])
    func essaiDUneCleTapee(statut: Int) async throws {
        let memoire = TrousseauMemoire(), temoin = TemoinLectures()
        _ = try await rendre(corpsDuService: "le service dort", statut: statut, essai: (temoin, memoire.jetons))
        #expect(temoin.constats == [.statut(statut)])
        #expect(!memoire.jetons.estPose(plugin: "maison", exemplaire: "salon", nom: "jeton"))
        #expect(try !memoire.jetons.pourUnEssai([:], de: ExemplairePlugin(plugin: "maison", id: "salon"), manifeste: manifesteV2()).poser("x-0123456789", plugin: "maison", exemplaire: "salon", nom: "jeton"))
    }

    @Test("un service qui répète le jeton : l'erreur que le module en tire arrive masquée à l'écran")
    func deBoutEnBout() async throws {
        let r = try await rendre(corpsDuService: "jeton invalide : \(JETON)")
        guard case .failure(.boite(.erreurPlugin(_, let message))) = r else { Issue.record("attendu : erreur du plugin, reçu \(r)"); return }
        #expect(message == "jeton invalide : •••", "le jeton est resté dans l'erreur : \(message)")
        if case .failure(let e) = r { #expect(!e.phrase.contains(JETON)) }
    }

    @Test("voisin positif : un service qui ne répète rien rend son message tel quel")
    func deBoutEnBoutSansEcho() async throws {
        let r = try await rendre(corpsDuService: "le service dort")
        guard case .failure(.boite(.erreurPlugin(_, let message))) = r else { Issue.record("attendu : erreur du plugin, reçu \(r)"); return }
        #expect(message == "le service dort")
    }

    @Test("voisin positif : un jeton de moins de 8 caractères n'est pas masqué")
    func deBoutEnBoutJetonCourt() async throws {
        let r = try await rendre(corpsDuService: "reçu abc123", secretPose: "abc123")
        guard case .failure(.boite(.erreurPlugin(_, let message))) = r else { Issue.record("attendu : erreur du plugin, reçu \(r)"); return }
        #expect(message == "reçu abc123")
    }

    @Test("C2 : le MODULE ne lit pas le jeton que son service lui renvoie : la ligne remise à l'hôte porte « ••• »")
    func leModuleNeLitPasLeJeton() async throws {
        let trace = FileManager.default.temporaryDirectory.appendingPathComponent("trace-http-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: trace) }
        _ = try await rendre(corpsDuService: "jeton invalide : \(JETON)", trace: trace)
        let ligne = try JSONSerialization.jsonObject(with: try Data(contentsOf: trace)) as? [String: Any]
        let resultat = try #require(ligne?["resultat"] as? [String: Any], "l'hôte n'a reçu aucune réponse")
        let base64 = try #require(resultat["corps_b64"] as? String)
        let corps = try #require(Data(base64Encoded: base64))
        #expect(String(decoding: corps, as: UTF8.self) == "jeton invalide : •••", "le module lirait le jeton")
        #expect(!String(decoding: try Data(contentsOf: trace), as: UTF8.self).contains(JETON), "le jeton figure dans la ligne remise à l'hôte")
    }

    @Test("C2, voisin positif : la ligne remise à l'hôte pour un service qui ne répète rien est son corps tel quel")
    func leModuleLitUnServiceSobre() async throws {
        let trace = FileManager.default.temporaryDirectory.appendingPathComponent("trace-http-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: trace) }
        _ = try await rendre(corpsDuService: "le service dort", trace: trace)
        let ligne = try JSONSerialization.jsonObject(with: try Data(contentsOf: trace)) as? [String: Any]
        let resultat = try #require(ligne?["resultat"] as? [String: Any])
        let base64 = try #require(resultat["corps_b64"] as? String)
        let corps = try #require(Data(base64Encoded: base64))
        #expect(String(decoding: corps, as: UTF8.self) == "le service dort")
    }
}

// MARK: - C2 : un jeton que son service renvoie n'arrive plus au module

/// Une valeur à `+`, `/` et `=` : l'encodage pour cent en change trois caractères (`%2B`, `%2F`, `%3D`).
private let JETON_A_SYMBOLES = "ab+cd/ef=gh-0123456789"

@Suite("Boîte : un jeton renvoyé par son service n'arrive plus au module (C2)", .serialized)
struct EchoDuJetonTests {

    /// Un faux service, un manifeste qui lui envoie un jeton dans `Authorization`, un trousseau d'essai.
    private struct Banc {
        let serveur: ServeurLoopback
        let manifeste: ManifestePlugin
        let exemplaire = ExemplairePlugin(plugin: "maison", id: "salon")
        let jetons = trousseauDeTest()

        /// `secret` : la valeur rangée au trousseau (nil : rien n'y est rangé).
        init(_ reglage: ServeurLoopback.Reglage = .init(), secret: String? = JETON_A_SYMBOLES) async throws {
            serveur = try await ServeurLoopback.demarrer(reglage)
            let site = "127.0.0.1:\(serveur.port)"
            manifeste = try manifesteV2(transport: wasm(hotes: [site], entetes: ["Authorization": "Bearer {secret.jeton}"]),
                                        secrets: [["nom": "jeton", "libelle": "Jeton", "hotes": [site]]])
            if let secret { try #require(jetons.poser(secret, plugin: "maison", exemplaire: "salon", nom: "jeton"), "trousseau d'essai") }
        }

        func nettoyer() { serveur.arreter(); jetons.effacerTout(de: exemplaire, manifeste: manifeste) }

        func lire(_ url: String, noms: [String] = ["authorization"], _ collecte: CollecteSecrets?) async -> ResultatHttpBoite {
            await LecteurPlugin.lectureDeBoite(url: url, noms: noms, manifeste: manifeste, exemplaire: exemplaire,
                                               jetons: jetons, echeance: 5, session: nil, collecte: collecte)
        }
    }

    private func enteteDe(_ nom: String, _ entetes: [(String, String)]) -> String? { entetes.first { $0.0 == nom }?.1 }

    // E2 : la réponse est masquée avant d'être remise à l'hôte.

    @Test("un service qui renvoie l'en-tête reçu dans son corps ET dans un en-tête : le module ne reçoit que « ••• »")
    func reponseMasquee() async throws {
        let b = try await Banc(.init(echoDeLEntete: "authorization")); defer { b.nettoyer() }
        let r = await b.lire(b.serveur.url, CollecteSecrets())
        guard case .reponse(200, let entetes, let corps) = r else { Issue.record("attendu : 200, reçu \(r)"); return }
        // Le jeton est bien PARTI (sinon le témoin ne prouverait rien) ; il n'est pas revenu.
        #expect(b.serveur.entetesRecus.first?["authorization"] == "Bearer \(JETON_A_SYMBOLES)")
        #expect(String(decoding: corps, as: UTF8.self) == "echo : Bearer •••", "corps : \(String(decoding: corps, as: UTF8.self))")
        #expect(enteteDe("x-echo", entetes) == "Bearer •••", "en-tête : \(String(describing: enteteDe("x-echo", entetes)))")
        #expect(enteteDe("content-type", entetes) == "text/plain", "un en-tête sans jeton reste tel quel")
    }

    @Test("le service renvoie le jeton ENCODÉ pour cent (minuscules) dans un lien : le module reçoit « ••• »")
    func lienQuiPorteLeJeton() async throws {
        let lien = #"{"next":"http://127.0.0.1/api?token=ab%2bcd%2fef%3dgh-0123456789&page=2"}"#
        let b = try await Banc(.init(corps: Data(lien.utf8))); defer { b.nettoyer() }
        let r = await b.lire(b.serveur.url, CollecteSecrets())
        guard case .reponse(200, _, let corps) = r else { Issue.record("attendu : 200, reçu \(r)"); return }
        #expect(String(decoding: corps, as: UTF8.self) == #"{"next":"http://127.0.0.1/api?token=•••&page=2"}"#)
    }

    @Test("voisin positif : un service qui ne répète rien du jeton rend son corps et ses en-têtes À L'OCTET près")
    func reponseSansEcho() async throws {
        let corps = Data([0xFF, 0x00] + Array(#"{"etat":"on","jeton":"autre-chose"} ab+cd"#.utf8) + [0x80])
        let b = try await Banc(.init(corps: corps)); defer { b.nettoyer() }
        let masquee = await b.lire(b.serveur.url, CollecteSecrets())
        // Le même service lu SANS collecte (rien n'est masqué) : la référence de ce que le service a dit.
        let brute = await b.lire(b.serveur.url, noms: ["authorization"], nil)
        #expect(masquee == brute, "un corps sans jeton a changé")
        guard case .reponse(200, _, let recu) = masquee else { Issue.record("attendu : 200, reçu \(masquee)"); return }
        #expect(recu == corps)
    }

    // E3 : une adresse qui recopie un jeton n'est pas envoyée.

    @Test("une adresse qui porte le jeton, tel quel ou encodé pour cent, est refusée : aucune requête ne part")
    func adresseRefusee() async throws {
        let b = try await Banc(); defer { b.nettoyer() }
        let c = CollecteSecrets()
        // La première lecture, légitime, pose le jeton dans son en-tête : la collecte le connaît.
        guard case .reponse(200, _, _) = await b.lire(b.serveur.url, c) else { Issue.record("la lecture légitime devait partir"); return }
        #expect(c.notees == [JETON_A_SYMBOLES])
        #expect(b.serveur.requetes == 1)

        for adresse in ["\(b.serveur.url)?t=\(JETON_A_SYMBOLES)",                      // telle quelle
                        "\(b.serveur.url)?t=ab%2Bcd%2Fef%3Dgh-0123456789",           // pour cent, majuscules
                        "\(b.serveur.url)?t=ab%2bcd%2fef%3dgh-0123456789",           // pour cent, minuscules
                        "\(b.serveur.url)?t=ab%2Bcd/ef%3Dgh-0123456789",             // encodage partiel
                        "http://127.0.0.1:\(b.serveur.port)/\(JETON_A_SYMBOLES)/x"] { // dans le chemin
            let r = await b.lire(adresse, noms: [], c)
            #expect(r == .refusee(LecteurPlugin.phraseAdresseRecopiee), "partie ou refusée autrement : \(adresse) → \(r)")
        }
        #expect(b.serveur.requetes == 1, "une lecture qui recopie le jeton est partie")

        // Voisin positif : une lecture légitime du MÊME rendu part, avec une valeur qui n'est pas le jeton.
        guard case .reponse(200, _, _) = await b.lire("\(b.serveur.url)?t=ab%2Bcd", noms: [], c) else {
            Issue.record("la seconde lecture légitime devait partir"); return
        }
        #expect(b.serveur.requetes == 2)
    }

    @Test("la lecture qui pose le jeton ne le recopie pas non plus dans sa propre adresse")
    func adresseDeLaMemeLecture() async throws {
        let b = try await Banc(); defer { b.nettoyer() }
        // Collecte vierge : la valeur n'est connue qu'APRÈS la formation des en-têtes de cette lecture.
        let r = await b.lire("\(b.serveur.url)?t=\(JETON_A_SYMBOLES)", CollecteSecrets())
        #expect(r == .refusee(LecteurPlugin.phraseAdresseRecopiee), "\(r)")
        #expect(b.serveur.requetes == 0, "la lecture est partie avec le jeton dans son adresse")
    }

    @Test("une valeur déjà notée refuse la lecture AVANT que le trousseau ne soit lu")
    func adresseAvantLeTrousseau() async throws {
        let b = try await Banc(secret: nil); defer { b.nettoyer() }
        let c = CollecteSecrets(); c.ajouter(JETON_A_SYMBOLES)
        // Le trousseau est vide : un en-tête demandé échouerait sur « jeton à poser ». La phrase est celle de l'adresse.
        let r = await b.lire("\(b.serveur.url)?t=\(JETON_A_SYMBOLES)", c)
        #expect(r == .refusee(LecteurPlugin.phraseAdresseRecopiee), "\(r)")
        // Voisin positif : sans la valeur dans l'adresse, c'est bien le trousseau vide qui refuse, avec sa propre phrase.
        let autre = await b.lire(b.serveur.url, c)
        if case .refusee(let phrase) = autre { #expect(phrase != LecteurPlugin.phraseAdresseRecopiee, "\(phrase)") }
        else { Issue.record("attendu : refusée (jeton à poser), reçu \(autre)") }
        #expect(b.serveur.requetes == 0)
    }
}
