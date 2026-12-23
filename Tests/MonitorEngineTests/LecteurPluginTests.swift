// LecteurPluginTests.swift
//
// Les trois lectures d'un plugin (exec, http, file) et le check `json` qui en tire une alerte. Le http parle à
// un serveur de BOUCLE LOCALE (jamais le LAN : xctest y est bloqué), l'exec à un faux plugin écrit dans le test.

import Foundation
import Testing
import Yams
@testable import MonitorEngine

private let MAINTENANT = Date(timeIntervalSince1970: 1_790_000_000)
private var epoch: Int { Int(MAINTENANT.timeIntervalSince1970) }

private func reponse(statut: String = "ok", age: Int = 5, titre: String = "Tout va bien", message: String? = nil) -> Data {
    var d: [String: Any] = ["titre": titre]
    if let message { d["message"] = message }
    let o: [String: Any] = ["schema": 1, "generated_at_epoch": epoch - age, "status": statut, "donnees": d]
    // `.sortedKeys` : deux dictionnaires égaux ne s'énumèrent pas dans le même ordre (graine par instance),
    // et les tests comparent des OCTETS.
    return try! JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
}

private func texteBrut(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

@Suite("Plugins : lecture d'un fichier")
struct LecteurFichierTests {

    @Test("un fichier ordinaire est lu ; absent, dossier et vide sont dits")
    func lecture() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let f = banc.racine.appendingPathComponent("etat.json")
        try reponse().write(to: f)
        #expect((try LecteurPlugin.lire(fichier: f.path).get()) == reponse())
        #expect(LecteurPlugin.lire(fichier: banc.racine.appendingPathComponent("absent.json").path)
                == .failure(.fichierIntrouvable(banc.racine.appendingPathComponent("absent.json").path)))
        #expect(LecteurPlugin.lire(fichier: banc.racine.path) == .failure(.fichierPasOrdinaire(banc.racine.path)))
        let vide = banc.racine.appendingPathComponent("vide.json")
        try Data().write(to: vide)
        #expect(LecteurPlugin.lire(fichier: vide.path) == .failure(.sortieVide))
    }

    @Test("le plafond de 256 Ko : au plafond ça passe, un octet de plus non")
    func plafond() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let f = banc.racine.appendingPathComponent("gros.json")
        try Data(repeating: 0x20, count: ReponsePlugin.tailleMax).write(to: f)
        if case .failure(let e) = LecteurPlugin.lire(fichier: f.path) { Issue.record("au plafond exact : \(e)") }
        try Data(repeating: 0x20, count: ReponsePlugin.tailleMax + 1).write(to: f)
        #expect(LecteurPlugin.lire(fichier: f.path) == .failure(.fichierTropGros(f.path)))
    }

    @Test("un lien symbolique est suivi vers un fichier ordinaire, mais pas vers un dossier")
    func lien() throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let vrai = banc.racine.appendingPathComponent("vrai.json"), lien = banc.racine.appendingPathComponent("lien.json")
        try reponse().write(to: vrai)
        try FileManager.default.createSymbolicLink(at: lien, withDestinationURL: vrai)
        #expect((try? LecteurPlugin.lire(fichier: lien.path).get()) == reponse())
        let lienDossier = banc.racine.appendingPathComponent("lien-dossier")
        try FileManager.default.createSymbolicLink(at: lienDossier, withDestinationURL: banc.racine)
        #expect(LecteurPlugin.lire(fichier: lienDossier.path) == .failure(.fichierPasOrdinaire(lienDossier.path)))
    }
}

@Suite("Plugins : lecture http", .serialized)
struct LecteurHTTPTests {

    @Test("une réponse 200 est lue en octets ; le témoin positif des cas d'échec qui suivent")
    func lecture() async throws {
        let corps = reponse()
        let serveur = try await ServeurLoopback.demarrer(.init(corps: corps)); defer { serveur.arreter() }
        let r = await LecteurPlugin.lire(http: serveur.url, echeance: 5)
        #expect((try? r.get()) == corps)
    }

    @Test("HTTP 500 et redirection : refusées avec leur phrase, la redirection n'est pas suivie")
    func statuts() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(statut: 500)); defer { serveur.arreter() }
        #expect(await LecteurPlugin.lire(http: serveur.url, echeance: 5) == .failure(.httpStatut(500)))
        serveur.regler { $0.statut = 302; $0.location = "http://127.0.0.1:9/ailleurs" }
        let r = await LecteurPlugin.lire(http: serveur.url, echeance: 5)
        #expect(r == .failure(.httpStatut(302)))
        if case .failure(let e) = r { #expect(e.phrase.contains("redirection")) }
    }

    @Test("aucun cookie ne voyage : la session n'a pas d'état")
    func pasDeCookie() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(cookie: "session=abc", corps: reponse())); defer { serveur.arreter() }
        _ = await LecteurPlugin.lire(http: serveur.url, echeance: 5)
        _ = await LecteurPlugin.lire(http: serveur.url, echeance: 5)
        #expect(serveur.cookiesRecus.allSatisfy { $0 == nil }, "\(serveur.cookiesRecus)")
    }

    @Test("une taille annoncée au-delà du plafond est refusée avant d'être lue")
    func tailleAnnoncee() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: Data(repeating: 0x20, count: ReponsePlugin.tailleMax + 1)))
        defer { serveur.arreter() }
        #expect(await LecteurPlugin.lire(http: serveur.url, echeance: 5) == .failure(.httpTropGros))
        // Témoin : au plafond exact, la lecture passe.
        serveur.regler { $0.corps = Data(repeating: 0x20, count: ReponsePlugin.tailleMax) }
        if case .failure(let e) = await LecteurPlugin.lire(http: serveur.url, echeance: 5) { Issue.record("au plafond : \(e)") }
    }

    @Test("une réponse qui goutte à goutte tombe à l'ÉCHÉANCE TOTALE, pas au délai d'inactivité")
    func echeanceTotale() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(goutteAGoutte: true)); defer { serveur.arreter() }
        let debut = Date()
        let r = await LecteurPlugin.lire(http: serveur.url, echeance: 1)
        #expect(r == .failure(.httpDelaiDepasse))
        #expect(Date().timeIntervalSince(debut) < 4)
    }

    @Test("une adresse illisible ou hors contrat n'est jamais interrogée")
    func adresseRefusee() async {
        for a in ["pas une url", "file:///etc/passwd", "http://user@127.0.0.1/", "ftp://127.0.0.1/"] {
            let r = await LecteurPlugin.lire(http: a, echeance: 1)
            if case .failure(.httpReseau) = r {} else { Issue.record("\(a) : \(r)") }
        }
    }

    @Test("borner() s'arrête au plafond : une suite sans fin ne remplit pas la mémoire")
    func bornerStoppe() async {
        struct SansFin: AsyncSequence {
            typealias Element = UInt8
            let compteur: Counter
            final class Counter: @unchecked Sendable { var n = 0 }
            struct It: AsyncIteratorProtocol {
                let compteur: Counter
                mutating func next() async -> UInt8? { compteur.n += 1; return 0x20 }
            }
            func makeAsyncIterator() -> It { It(compteur: compteur) }
        }
        let c = SansFin.Counter()
        let r = await LecteurPlugin.borner(SansFin(compteur: c), tailleMax: 1000)
        #expect(r == .failure(.httpTropGros))
        #expect(c.n == 1001, "lu \(c.n) octets au lieu de s'arrêter à 1001")
    }

    @Test("les erreurs réseau sont dites en français, l'ATS avec son conseil")
    func erreurs() {
        #expect(LecteurPlugin.echec(reseau: URLError(.timedOut)) == .httpDelaiDepasse)
        #expect(LecteurPlugin.echec(reseau: URLError(.cannotConnectToHost)) == .httpReseau("connexion impossible"))
        #expect(LecteurPlugin.echec(reseau: URLError(.secureConnectionFailed)) == .httpReseau("certificat refusé"))
        #expect(LecteurPlugin.echec(reseau: CancellationError()) == .annule)
        if case .httpReseau(let p) = LecteurPlugin.echec(reseau: URLError(.appTransportSecurityRequiresSecureConnection)) {
            #expect(p.contains("https"))
        } else { Issue.record("ATS non reconnu") }
        // ENOMEM au transport : un défaut du Mac, jamais la faute du plugin.
        let enomem = NSError(domain: NSPOSIXErrorDomain, code: 12)
        #expect(LecteurPlugin.echec(reseau: enomem) == .defautDeSonde(12))
    }
}

@Suite("Plugins : lecture d'un processus")
struct LecteurProcessusTests {

    private func resultat(_ fin: FinProcessusPlugin, out: String = "", err: String = "") -> ResultatProcessusPlugin {
        ResultatProcessusPlugin(fin: fin, stdout: Data(out.utf8), stderr: Data(err.utf8), stderrTronque: false, duree: 0, pid: nil)
    }

    @Test("sortie 0 avec du contenu : lue ; le reste est un échec avec sa phrase")
    func octets() {
        #expect((try? LecteurPlugin.octets(de: resultat(.sortie(0), out: "{}")).get()) == Data("{}".utf8))
        #expect(LecteurPlugin.octets(de: resultat(.sortie(0))) == .failure(.sortieVide))
        #expect(LecteurPlugin.octets(de: resultat(.annule)) == .failure(.annule))
        let e = LecteurPlugin.octets(de: resultat(.sortie(3), out: "{}", err: "boum\nla vraie raison"))
        #expect(e == .failure(.processus(.sortie(3), stderr: "la vraie raison")))
        if case .failure(let f) = e { #expect(f.phrase.contains("code 3") && f.phrase.contains("la vraie raison")) }
        // Un plugin qui sort en erreur ne voit JAMAIS son stdout lu, même rempli.
        if case .success = LecteurPlugin.octets(de: resultat(.sortie(1), out: "{\"x\":1}")) { Issue.record("stdout lu après un échec") }
    }

    @Test("stderr est assaini et borné avant de figurer dans une phrase")
    func stderrAssaini() {
        let sale = "\u{1B}[31mrouge\u{202E}gnirts " + String(repeating: "x", count: 500)
        let ligne = LecteurPlugin.ligneErreur(Data(sale.utf8))
        #expect(ligne.unicodeScalars.count <= 120)
        #expect(!ligne.contains("\u{1B}") && !ligne.contains("\u{202E}"))
        #expect(LecteurPlugin.ligneErreur(Data()) == "")
    }

    @Test("de bout en bout : un faux plugin approuvé répond, un plugin qui plante est dit")
    func deBoutEnBout() async throws {
        let corps = String(decoding: reponse(), as: UTF8.self)
        let ok = try PluginInstalle(id: "bon", script: "printf '%s' '\(corps)'"); defer { ok.nettoyer() }
        try ok.approuver()
        let r = await LecteurPlugin.lire(exec: ok.decouvert, approbations: ok.registre, home: ok.banc.racine.path,
                                         limiteur: LimiteurExecutions(maximum: 1))
        #expect(String(decoding: (try? r.get()) ?? Data(), as: UTF8.self) == corps)

        let ko = try PluginInstalle(id: "casse", script: "echo 'panne de disque' >&2; exit 7"); defer { ko.nettoyer() }
        try ko.approuver()
        let r2 = await LecteurPlugin.lire(exec: ko.decouvert, approbations: ko.registre, home: ko.banc.racine.path,
                                          limiteur: LimiteurExecutions(maximum: 1))
        #expect(r2 == .failure(.processus(.sortie(7), stderr: "panne de disque")))
    }
}

@Suite("Check json : alerte, ambre ou silence d'un plugin")
struct CheckJSONTests {

    private func verdict(_ lecture: Result<Data, EchecLecturePlugin>, maxAge: TimeInterval = 900) -> HealthOutcome {
        VerdictJSON.evaluer(lecture: lecture, maxAge: maxAge, maintenant: MAINTENANT)
    }

    @Test("table des verdicts : ok vert, warn et unknown ambre sans alerte, fail alerte")
    func table() {
        let ok = verdict(.success(reponse(statut: "ok")))
        #expect(ok.ok && !ok.rawStatus.hasPrefix(HealthOutcome.prefixeAmbre) && ok.error == nil)
        for s in ["warn", "unknown"] {
            let v = verdict(.success(reponse(statut: s, message: "disque à 91 %")))
            #expect(v.ok && v.rawStatus.hasPrefix(HealthOutcome.prefixeAmbre) && v.error == nil, "\(s)")
        }
        #expect(verdict(.success(reponse(statut: "warn", message: "disque à 91 %"))).rawStatus == "warn: disque à 91 %")
        let fail = verdict(.success(reponse(statut: "fail", message: "sauvegarde échouée")))
        #expect(!fail.ok && fail.error == "sauvegarde échouée")
        #expect(!verdict(.success(reponse(statut: "fail"))).ok)
    }

    @Test("une réponse muette n'est jamais verte, quel que soit son statut ; le témoin est frais")
    func muet() {
        for s in ["ok", "warn", "unknown", "fail"] {
            let v = verdict(.success(reponse(statut: s, age: 901)))
            #expect(!v.ok && v.error?.hasPrefix("Muet depuis") == true, "\(s) : \(v)")
        }
        #expect(verdict(.success(reponse(statut: "ok", age: 900))).ok)         // au seuil exact : frais
        #expect(!verdict(.success(reponse(statut: "ok", age: 901))).ok)         // une seconde de plus : muet
        let futur = verdict(.success(reponse(statut: "ok", age: -4000)))
        #expect(!futur.ok && futur.error?.contains("horloge") == true)
    }

    @Test("lecture impossible et contrat illisible alertent, avec la phrase")
    func echecs() {
        let introuvable = verdict(.failure(.fichierIntrouvable("/x/etat.json")))
        #expect(!introuvable.ok && introuvable.error?.contains("etat.json") == true)
        let illisible = verdict(.success(Data("pas du json".utf8)))
        #expect(!illisible.ok && illisible.error?.contains("JSON") == true)
        let sansDate = verdict(.success(Data(#"{"schema":1,"status":"ok","donnees":{}}"#.utf8)))
        #expect(!sansDate.ok && sansDate.error?.contains("generated_at_epoch") == true)
    }

    @Test("le message du plugin est assaini : pas de retour à la ligne, pas d'inversion de texte, borné")
    func messageAssaini() {
        let v = verdict(.success(reponse(statut: "fail", message: "ligne1\nligne2\u{202E}" + String(repeating: "x", count: 300))))
        #expect(!v.rawStatus.contains("\n") && !v.rawStatus.contains("\u{202E}"))
        #expect(v.rawStatus.unicodeScalars.count <= TextePlugin.Borne.message)
    }

    @Test("l'en-tête et la réponse complète s'accordent sur toutes les réponses des vecteurs d'or")
    func enteteEtReponseS_accordent() throws {
        var verifiees = 0
        for c in try VecteursPlugin.cas("reponses.json") {
            guard let attendu = c["attendu"] as? [String: Any], attendu["ok"] != nil,
                  let composant = (c["composant"] as? String).flatMap(ComposantPlugin.init(rawValue:)) else { continue }
            let octets = try VecteursPlugin.octets(c)
            let complete = try ReponsePlugin.depuis(json: octets, composant: composant)
            let entete = try EnteteReponsePlugin.depuis(json: octets)
            #expect(entete.generatedAtEpoch == complete.generatedAtEpoch && entete.statut == complete.statut, "\(c["nom"] ?? "?")")
            verifiees += 1
        }
        #expect(verifiees >= 30)
    }

    @Test("de bout en bout, par fichier : alerte quand le plugin dit fail, rien quand ok")
    func parFichier() async throws {
        let banc = try BancPlugin(); defer { banc.nettoyer() }
        let f = banc.racine.appendingPathComponent("etat.json")
        try reponse(statut: "ok", age: 0).write(to: f)
        let ok = await Checks.checkJSON(url: nil, path: f.path, maxAge: 900, timeoutSeconds: 5, maintenant: MAINTENANT)
        #expect(ok.ok && ok.error == nil && !ok.probeFault)
        try reponse(statut: "fail", age: 0, message: "arrêt d'urgence").write(to: f)
        let ko = await Checks.checkJSON(url: nil, path: f.path, maxAge: 900, timeoutSeconds: 5, maintenant: MAINTENANT)
        #expect(!ko.ok && ko.error == "arrêt d'urgence")
        let relatif = await Checks.checkJSON(url: nil, path: "etat.json", maxAge: 900, timeoutSeconds: 5, maintenant: MAINTENANT)
        #expect(!relatif.ok && relatif.rawStatus == "config error")
        let rien = await Checks.checkJSON(url: nil, path: nil, maxAge: 900, timeoutSeconds: 5)
        #expect(!rien.ok && rien.rawStatus == "config error")
    }

    @Test("de bout en bout, par http : la réponse du serveur de boucle locale juge le service")
    func parHTTP() async throws {
        let serveur = try await ServeurLoopback.demarrer(.init(corps: reponse(statut: "warn", age: 0, message: "lent")))
        defer { serveur.arreter() }
        let r = await Checks.checkJSON(url: serveur.url, path: nil, maxAge: 900, timeoutSeconds: 5, maintenant: MAINTENANT)
        #expect(r.ok && r.rawStatus == "warn: lent")
        serveur.regler { $0.statut = 500 }
        let ko = await Checks.checkJSON(url: serveur.url, path: nil, maxAge: 900, timeoutSeconds: 5, maintenant: MAINTENANT)
        #expect(!ko.ok && ko.error?.contains("500") == true)
    }

    @Test("le type json se décode depuis le YAML et ne compte pas dans le défaut total des sondes réseau")
    func configuration() throws {
        let yaml = """
        services:
          - id: plugin-sauvegarde
            name: Sauvegarde (plugin)
            type: json
            path: /tmp/etat.json
            max_age_seconds: 600
            timeout_seconds: 5
            monitored_by: [mac]
        """
        let cfg = try YAMLDecoder().decode(WatchdogConfig.self, from: yaml)
        let svc = try #require(cfg.services.first)
        #expect(svc.type == .json && svc.path == "/tmp/etat.json" && svc.maxAgeSeconds == 600)
        #expect(!ServiceConfig.ServiceType.json.utiliseUneSessionReseau)
        #expect(ServiceMeta.ServiceType.json.label == "Plugin")
    }
}
