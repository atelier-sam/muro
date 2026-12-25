import AppKit
import CryptoKit
import Foundation
import Network
import SwiftUI
import XCTest
@testable import AtelierDashboard
@testable import MonitorEngine

// L'essai et la licence d'un produit vendu. Jamais le vrai service (un serveur en boucle locale), jamais le vrai trousseau (des
// supports en mémoire), jamais la vraie clé : une clé d'essai, et les vecteurs communs avec le service.

// MARK: - Le décor

enum VenteDEssai {
    static let cle = Curve25519.Signing.PrivateKey()
    static let materiel = "00000000-0000-1000-8000-0000000000A1"
    static let cleEntiere = "MURO-ABCDE-FGH1J-KMNPQ-RS7Q2"

    static func vente(_ service: String = "http://127.0.0.1:9", clePublique: Data? = nil) -> VenteProduit {
        VenteProduit(produit: "muro", service: URL(string: service)!, clePublique: clePublique ?? cle.publicKey.rawRepresentation,
                     contact: URL(string: "mailto:essai@example.com")!, schema: "muro", prix: 20)
    }

    static func licence(materiel m: String = materiel, places: String = "") -> String {
        let charge = #"{"v":1,"produit":"muro","cle":"7Q2X","id":"x","appareil":"\#(AppareilDeVente.empreinte(produit: "muro", materiel: m))","edition":"achat"\#(places),"le":1}"#
        func url(_ d: Data) -> String {
            d.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
        }
        return url(Data(charge.utf8)) + "." + url(try! cle.signature(for: Data(charge.utf8)))
    }
}

/// Un support en mémoire, qui se met en panne à volonté : muet pour tout (`enPanne`), ou refusant la lecture seule.
private final class FauxSupport: @unchecked Sendable {
    private let verrou = NSLock()
    private var _texte: String?
    private var _enPanne = false, _lectureRefusee = false, _ecritures = 0
    var texte: String? { get { verrou.withLock { _texte } } set { verrou.withLock { _texte = newValue } } }
    var enPanne: Bool { get { verrou.withLock { _enPanne } } set { verrou.withLock { _enPanne = newValue } } }
    var lectureRefusee: Bool { get { verrou.withLock { _lectureRefusee } } set { verrou.withLock { _lectureRefusee = newValue } } }
    var ecritures: Int { verrou.withLock { _ecritures } }
    var dossier: DossierVente? { texte.flatMap(DossierVente.lire) }
    var support: SupportVente {
        SupportVente(lire: { self.enPanne || self.lectureRefusee ? .refusee : self.texte.map(SupportVente.Lecture.texte) ?? .absent },
                     ecrire: { t in if !self.enPanne { self.verrou.withLock { self._texte = t; self._ecritures += 1 } } })
    }
}

/// Un moteur qui ne sonde rien : il note ce qu'on lui demande.
@MainActor final class FauxMoteur: MoteurDeSurveillance {
    private(set) var journal: [String] = []
    var tourne: Bool { journal.last == "start" }
    func start() async { journal.append("start") }
    func stop() { journal.append("stop") }

    static func surveillance(_ licence: ModeleLicence?, _ moteur: FauxMoteur) -> Surveillance {
        let rien = FileManager.default.temporaryDirectory.appending(path: "absent-\(UUID().uuidString)")
        return Surveillance(licence: licence, engine: moteur, statusStore: StateStore(stateURL: rien, metaURL: rien))
    }
}

/// Le service en boucle locale : une réponse par route, et ce qui a été demandé.
private final class FauxService: @unchecked Sendable {
    private let ecouteur: NWListener
    private let file = DispatchQueue(label: "faux-service-licence")
    private let verrou = NSLock()
    private var _reponses: [String: (Int, String)] = [:]
    private var _recues: [(route: String, corps: String)] = []
    var recues: [(route: String, corps: String)] { verrou.withLock { _recues } }
    func repondre(_ route: String, _ statut: Int, _ corps: String) { verrou.withLock { _reponses[route] = (statut, corps) } }
    /// Une route retenue garde ses réponses, déjà écrites, jusqu'à `lacher` : une réponse tardive.
    private var _retenue: String?
    private var _gardees: [@Sendable () -> Void] = []
    func retenir(_ route: String) { verrou.withLock { _retenue = route } }
    func lacher() { verrou.withLock { _retenue = nil; defer { _gardees = [] }; return _gardees }.forEach { $0() } }
    var adresse: String { "http://127.0.0.1:\(ecouteur.port!.rawValue)" }

    init() throws {
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        ecouteur = try NWListener(using: p)
        ecouteur.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            c.start(queue: file); lire(c, Data())
        }
        let pret = DispatchSemaphore(value: 0)
        ecouteur.stateUpdateHandler = { if case .ready = $0 { pret.signal() } }
        ecouteur.start(queue: file)
        XCTAssertEqual(pret.wait(timeout: .now() + 5), .success)
    }
    deinit { ecouteur.cancel() }

    private func lire(_ c: NWConnection, _ deja: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] d, _, fin, _ in
            guard let self else { return }
            let tout = deja + (d ?? Data()), texte = String(decoding: tout, as: UTF8.self)
            let morceaux = texte.components(separatedBy: "\r\n\r\n")
            let longueur = texte.lowercased().firstMatch(of: /content-length: (\d+)/).flatMap { Int($0.1) } ?? 0
            guard morceaux.count == 2, morceaux[1].utf8.count >= longueur else { if !fin { lire(c, tout) }; return }
            let route = String(texte.split(separator: " ")[1].dropFirst())
            let r = verrou.withLock { _recues.append((route, morceaux[1])); return _reponses[route] ?? (500, "") }
            let reponse = "HTTP/1.1 \(r.0) X\r\nContent-Length: \(r.1.utf8.count)\r\nConnection: close\r\n\r\n\(r.1)"
            let envoyer: @Sendable () -> Void = { c.send(content: Data(reponse.utf8), completion: .contentProcessed { _ in c.cancel() }) }
            let gardee = verrou.withLock { if _retenue == route { _gardees.append(envoyer) }; return _retenue == route }
            if !gardee { envoyer() }
        }
    }
}

// MARK: - Le compte des jours

final class CompteEssaiTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_798_000_000)
    private func j(_ n: Double) -> Date { t0.addingTimeInterval(n * CompteEssai.jour) }

    func testQuatorzeJoursPuisTermine() {
        var c = CompteEssai(debut: t0)
        XCTAssertEqual([c.utilises, c.restants], [1, 13])
        for n in stride(from: 0.0, through: 13.9, by: 0.1) { _ = c.voir(j(n)); XCTAssertFalse(c.termine, "jour \(n)") }
        XCTAssertEqual([c.utilises, c.restants], [14, 0])
        _ = c.voir(j(14))
        XCTAssertTrue(c.termine)
        XCTAssertEqual(c.voir(j(20)), .rien)
    }

    func testUneAbsenceNeCompteQueLesJoursVus() {
        var c = CompteEssai(debut: t0)
        _ = c.voir(j(60))
        XCTAssertEqual(c.utilises, 2)
    }

    /// Remettre chaque jour la même date ne rend pas l'essai sans fin.
    func testUneHorlogeReculeeChaqueJourFinitQuandMeme() {
        var c = CompteEssai(debut: t0)
        for _ in 0..<14 {
            _ = c.voir(j(0.9))
            XCTAssertEqual(c.voir(t0), .reculAConfirmer)
            _ = c.voir(t0, reculConfirme: true)
        }
        XCTAssertTrue(c.termine)
    }

    func testUnReculPassagerNeCoutRien() {
        var c = CompteEssai(debut: t0)
        _ = c.voir(j(2.5))
        let avant = c
        XCTAssertEqual(c.voir(Date(timeIntervalSince1970: 0)), .reculAConfirmer)
        XCTAssertEqual(c, avant)
        XCTAssertEqual(c.voir(j(2.4999)), .rien, "la synchronisation ordinaire de l'horloge")
    }

    /// Une horloge partie en 2030 puis corrigée rend le jour, même le dernier jour de l'essai.
    func testUneHorlogeAvanceePuisCorrigeeRendLeMur() {
        var c = CompteEssai(debut: t0)
        for n in 1...13 { _ = c.voir(j(Double(n) + 0.1)) }
        XCTAssertEqual(c.utilises, 14)
        _ = c.voir(j(1500))
        XCTAssertTrue(c.termine)
        XCTAssertEqual(c.voir(j(13.2)), .change)
        XCTAssertEqual(c.utilises, 14)
        _ = c.voir(j(14.1))
        XCTAssertTrue(c.termine, "le vrai quinzième jour termine l'essai")
    }

    /// Avancer puis reculer un jour sur deux ne fabrique pas de jours : le rendu n'a lieu qu'une fois.
    func testLeJourRenduNeLEstQuUneFois() {
        var c = CompteEssai(debut: t0)
        var tours = 0
        while !c.termine, tours < 60 { _ = c.voir(j(30)); _ = c.voir(t0, reculConfirme: true); tours += 1 }
        XCTAssertLessThanOrEqual(tours, 9)
    }

    /// Sans cette garde le compte passerait à 16, le dossier deviendrait illisible, et un essai neuf commencerait.
    func testReculerLHorlogeApresLaFinNeChangeRien() {
        var c = CompteEssai(debut: t0)
        for n in 1...14 { _ = c.voir(j(Double(n))) }
        XCTAssertTrue(c.termine)
        let fin = c
        XCTAssertEqual(c.voir(t0), .rien); XCTAssertEqual(c.voir(t0, reculConfirme: true), .rien)
        XCTAssertEqual(c, fin); XCTAssertTrue(c.plausible)
    }

    /// Un banc n'écrit pas ses jours : il compte ceux qui se sont écoulés, sinon le même essai y durerait toujours.
    func testUnBancCompteLesJoursEcoules() {
        var c = CompteEssai(debut: t0)
        c.rattraper(j(0.9)); XCTAssertEqual(c, CompteEssai(debut: t0))
        c.rattraper(j(3.5)); XCTAssertEqual(c.utilises, 4); XCTAssertEqual(c.ouvert, j(3))
        c.rattraper(j(4000)); XCTAssertTrue(c.termine); XCTAssertTrue(c.plausible)
    }

    func testUnCompteImpossibleNEstPasLu() {
        var futur = CompteEssai(debut: t0), saut = futur
        futur.ouvert = j(3000)
        XCTAssertFalse(futur.plausible, "une tranche ouverte dans le futur ne compterait plus jamais un jour")
        saut.saut = .init(dernier: t0, ouvert: t0)
        XCTAssertFalse(saut.plausible, "rendre un jour ferait tomber le compte à zéro")
        var vrai = CompteEssai(debut: t0)
        for n in [0.5, 1.2, 40, 41.3] { _ = vrai.voir(j(n)); XCTAssertTrue(vrai.plausible, "jour \(n)") }
    }

    /// Le compte est en temps absolu : aucun calendrier, donc aucun fuseau. Le même instant dit dans un autre fuseau ne compte rien.
    func testChangerDeFuseauNeCompteRien() {
        let ancien = NSTimeZone.default
        defer { NSTimeZone.default = ancien }
        var c = CompteEssai(debut: t0)
        NSTimeZone.default = TimeZone(identifier: "Pacific/Auckland")!
        _ = c.voir(j(0.5))
        NSTimeZone.default = TimeZone(identifier: "Pacific/Honolulu")!
        _ = c.voir(j(0.51))
        XCTAssertEqual(c.utilises, 1)
    }
}

// MARK: - La licence, la clé, le lien

final class LicenceSigneeTests: XCTestCase {
    private struct Vecteurs: Decodable {
        struct Cas: Decodable { let nom, attendu, licence: String; let places: Int? }
        let cle_publique, materiel, appareil: String
        let cas: [Cas]
    }

    func testLesVecteursCommunsAvecLeService() throws {
        let f = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures/licences-muro.json")
        let v = try JSONDecoder().decode(Vecteurs.self, from: Data(contentsOf: f))
        XCTAssertEqual(AppareilDeVente.empreinte(produit: "muro", materiel: v.materiel), v.appareil)
        let vente = VenteDEssai.vente(clePublique: try XCTUnwrap(Data(base64Encoded: v.cle_publique)))
        XCTAssertEqual(v.cas.count, 8)
        XCTAssertEqual(v.cas.compactMap(\.places), [3, 15, 3])
        for c in v.cas {
            let lue = LicenceSignee.lire(c.licence, vente: vente, appareil: v.appareil)
            XCTAssertEqual(lue != nil, c.attendu == "valide", c.nom)
            XCTAssertEqual(lue?.places, c.places, c.nom)
            if let lue { XCTAssertEqual(lue.finDeCle, "7Q2X") }
            XCTAssertNil(LicenceSignee.lire(c.licence, vente: VenteDEssai.vente(), appareil: v.appareil), "\(c.nom), une autre clé publique")
        }
    }

    func testLesPlacesSontCellesDeLaLicenceEtTroisSinon() {
        let appareil = AppareilDeVente.empreinte(produit: "muro", materiel: VenteDEssai.materiel)
        for (champ, places) in [("", 3), (#","places":5"#, 5), (#","places":1"#, 1), (#","places":0"#, 1)] {
            XCTAssertEqual(LicenceSignee.lire(VenteDEssai.licence(places: champ), vente: VenteDEssai.vente(), appareil: appareil)?.places, places)
        }
    }

    @MainActor func testLaPhraseDesPlacesSuitLeNombre() {
        XCTAssertTrue(PhrasesVente.placesDeLaCle(3).hasPrefix("Une clé marche sur trois Mac."))
        XCTAssertTrue(PhrasesVente.placesDeLaCle(15).hasPrefix("Une clé marche sur quinze Mac."))
        XCTAssertTrue(PhrasesVente.placesDeLaCle(1).hasPrefix("Cette clé marche sur un seul Mac."))
    }

    func testUneCleSeRemetAuPropreOuSeRefuse() {
        XCTAssertEqual(CleLicence.lire("  muro-abcde-fghij-kmnpq-rstvw\n"), "MURO-ABCDE-FGH1J-KMNPQ-RSTVW")
        XCTAssertEqual(CleLicence.lire("muroabcde fgh1jkmnpqrs7q2"), "MURO-ABCDE-FGH1J-KMNPQ-RS7Q2", "tirets oubliés")
        XCTAssertEqual(CleLicence.lire("MURO-OOOOO-LLLLL-00000-11111"), "MURO-00000-11111-00000-11111")
        for faux in ["", "MURO-", "MURO-ABCDE-FGH1J-KMNPQ", "MURO-ABCDE-FGH1J-KMNPQ-RSTV", "MURO-ABCDE-FGH1J-KMNPQ-RSTVU",
                     "CREA-ABCDE-FGH1J-KMNPQ-RSTVW", "MURO-ABCDE-FGH1J-KMNPQ-RSTVÉ"] { XCTAssertNil(CleLicence.lire(faux), faux) }
    }

    func testSeulLeLienDeLicenceBienFormeEstLu() {
        func lue(_ t: String) -> String? { URL(string: t).flatMap { CleLicence.duLien($0, schema: "muro") } }
        let k = VenteDEssai.cleEntiere
        XCTAssertEqual(lue("muro://licence?cle=\(k)"), k)
        XCTAssertEqual(lue("MURO://licence/?cle=\(k.lowercased())"), k)
        for faux in ["muro://licence", "muro://licence?cle=", "muro://licence?cle=MURO-1", "muro://licence?cle=\(k)&activer=1",
                     "muro://liberer?cle=\(k)", "muro://licence/activer?cle=\(k)", "https://licence?cle=\(k)", "muro://licence?cle=\(k)&cle=\(k)"] {
            XCTAssertNil(lue(faux), faux)
        }
    }

    func testLaPageDAchatNeDitQueLaLangue() {
        let v = VenteDEssai.vente("https://licence.example.com")
        XCTAssertEqual(v.pageAchat(langue: "fr").absoluteString, "https://licence.example.com/acheter?lang=fr")
        XCTAssertEqual(v.pageAchat(langue: "en").absoluteString, "https://licence.example.com/acheter?lang=en")
    }
}

// MARK: - Le modèle

@MainActor final class ModeleLicenceTests: XCTestCase {
    private var maintenant = Date(timeIntervalSince1970: 1_798_000_000)
    private let trousseau = FauxSupport(), fichier = FauxSupport()
    private var ouvertes: [URL] = []

    private func modele(_ service: String = "http://127.0.0.1:9", materiel: String? = VenteDEssai.materiel,
                        banc: Bool = false, developpement: Bool = false) -> ModeleLicence {
        ModeleLicence(vente: VenteDEssai.vente(service), supports: [fichier.support, trousseau.support], horloge: { self.maintenant },
                      materiel: materiel, nomDuMac: { "Mac d'essai" }, ouvrir: { self.ouvertes.append($0) },
                      lectureSeule: banc, ouvertSansDossier: !banc || developpement)
    }
    /// Un modèle déjà activé par ce faux service.
    private func active(_ s: FauxService) async -> ModeleLicence {
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence())"}"#)
        let m = modele(s.adresse); await m.demarrer(); m.cle = VenteDEssai.cleEntiere; await m.activer(); await ecrit(m)
        if case .active = m.etat {} else { XCTFail("\(m.etat)") }
        return m
    }
    private func demandes(_ s: FauxService, _ route: String) -> Int { s.recues.filter { $0.route == route }.count }
    private func attendre(_ quoi: String, _ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), quoi)
    }
    private func avancer(_ jours: Double) { maintenant.addTimeInterval(jours * CompteEssai.jour) }
    private func ecrit(_ m: ModeleLicence) async { await m.derniereEcriture?.value }
    /// Compte `n` jours de plus, un battement par jour.
    private func vivre(_ m: ModeleLicence, _ n: Int) async { for _ in 0..<n { avancer(1); await m.battre() }; await ecrit(m) }

    func testPremiereInstallation() async {
        let m = modele()
        XCTAssertEqual(m.etat, .inconnu); XCTAssertFalse(m.murArrete)
        await m.demarrer(); await ecrit(m)
        XCTAssertEqual(m.etat, .essai(restants: 13))
        XCTAssertEqual(trousseau.dossier, fichier.dossier); XCTAssertNotNil(fichier.dossier)
    }

    func testLaPastilleDuOnziemeAuQuatorziemeJourPuisLaFin() async {
        let m = modele()
        await m.demarrer()
        await vivre(m, 9); XCTAssertNil(m.pastille, "jour 10")
        await vivre(m, 1); XCTAssertEqual(m.pastille, 3, "jour 11")
        await vivre(m, 3); XCTAssertEqual(m.pastille, 0, "jour 14"); XCTAssertFalse(m.murArrete)
        await vivre(m, 1); XCTAssertNil(m.pastille); XCTAssertTrue(m.murArrete)
        let relance = modele()
        await relance.demarrer()
        XCTAssertEqual(relance.etat, .termine)
    }

    func testUnSeulExemplaireSuffitEtLAutreEstRefait() async {
        for efface in [trousseau, fichier] {
            trousseau.texte = nil; fichier.texte = nil
            let m = modele(); await m.demarrer(); await vivre(m, 5)
            efface.texte = nil
            let relance = modele(); await relance.demarrer(); await ecrit(relance)
            XCTAssertEqual(relance.etat, .essai(restants: 8))
            XCTAssertEqual(efface.dossier?.essai.utilises, 6)
        }
    }

    /// La licence vient de l'exemplaire le plus récent, le compte de celui qui a le plus de jours, avec ses dates.
    func testLeCompteLePlusAvanceFaitFoi() throws {
        var recent = DossierVente(essai: CompteEssai(debut: Date(timeIntervalSince1970: 2_000)))
        recent.revision = 9; recent.licence = "neuve"
        var avance = DossierVente(essai: CompteEssai(debut: Date(timeIntervalSince1970: 1_000)))
        avance.revision = 3; avance.licence = "ancienne"
        avance.essai.utilises = 7; avance.essai.sautRendu = true
        avance.essai.ouvert = Date(timeIntervalSince1970: 500_000); avance.essai.dernier = Date(timeIntervalSince1970: 510_000)
        for ordre in [[recent, avance], [avance, recent]] {
            let f = try XCTUnwrap(DossierVente.fusionner(ordre))
            XCTAssertEqual(f.essai, avance.essai); XCTAssertEqual(f.licence, "neuve"); XCTAssertEqual(f.revision, 9)
        }
    }

    /// La clé entrée pendant que le trousseau refusait la lecture, fichier effacé : elle n'est que dans un fichier neuf, de petite
    /// révision. Le trousseau, relu ensuite avec la sienne, bien plus haute et sans licence, ne la fait pas perdre.
    func testUneLicenceActiveeSansLeTrousseauTientAuLancementSuivant() async throws {
        let s = try FauxService()
        let avant = modele(); await avant.demarrer(); await vivre(avant, 10)
        fichier.texte = nil; trousseau.lectureRefusee = true
        _ = await active(s)
        trousseau.lectureRefusee = false
        XCTAssertGreaterThan(try XCTUnwrap(trousseau.dossier?.revision), try XCTUnwrap(fichier.dossier?.revision))
        for lancement in 1...2 {
            let relance = modele(); await relance.demarrer(); await ecrit(relance)
            if case .active = relance.etat {} else { XCTFail("licence payée perdue au lancement \(lancement) : \(relance.etat)") }
            XCTAssertNotNil(trousseau.dossier?.licence, "les deux exemplaires la portent")
        }
    }

    func testLActivationOuLeRetraitLePlusRecentGagne() throws {
        let t = Date(timeIntervalSince1970: 1_000)
        var ancien = DossierVente(essai: CompteEssai(debut: t)), recent = ancien
        ancien.changerLicence("a", le: t); ancien.revision = 900
        recent.changerLicence("a", le: t); recent.changerLicence(nil, le: t.addingTimeInterval(60)); recent.retiree = true; recent.revision = 3
        for ordre in [[ancien, recent], [recent, ancien]] {
            let f = try XCTUnwrap(DossierVente.fusionner(ordre))
            XCTAssertNil(f.licence, "une licence retirée ne revient pas"); XCTAssertEqual(f.retiree, true)
            XCTAssertEqual(f.revision, 900, "l'écriture suivante doit dépasser les deux")
        }
        recent.changerLicence("b", le: t.addingTimeInterval(-9_000))
        XCTAssertEqual(DossierVente.fusionner([ancien, recent])?.licence, "b", "une horloge corrigée entre-temps ne change pas l'ordre")
    }

    /// Le texte exact d'une version qui ne datait pas la licence.
    func testUnDossierSansDateSeLitToujours() throws {
        let texte = #"{"activeeLe":100,"essai":{"debut":0,"dernier":100,"ouvert":0,"sautRendu":false,"utilises":2},"licence":"ancienne","revision":7,"verifieeLe":100}"#
        let lu = try XCTUnwrap(DossierVente.lire(texte))
        XCTAssertEqual(lu.licence, "ancienne"); XCTAssertNil(lu.licenceChangeeLe)
        var neuf = DossierVente(essai: lu.essai); neuf.revision = 2
        XCTAssertEqual(DossierVente.fusionner([neuf, lu])?.licence, "ancienne", "sans date des deux côtés, la révision décide")
        neuf.changerLicence("neuve", le: maintenant)
        XCTAssertEqual(DossierVente.fusionner([neuf, lu])?.licence, "neuve")
    }

    /// Un seul exemplaire modifié à la main, même avec la plus grande révision possible, ne rend pas un jour.
    func testModifierUnSeulExemplaireNeRedonnePasDEssai() async throws {
        let m = modele(); await m.demarrer(); await vivre(m, 14); XCTAssertTrue(m.murArrete)
        let fin = try XCTUnwrap(fichier.texte)
        for (modifie, autre) in [(fichier, trousseau), (trousseau, fichier)] {
            for revision in [500, DossierVente.revisionMax] {
                var faux = try XCTUnwrap(DossierVente.lire(fin))
                faux.essai = CompteEssai(debut: maintenant); faux.revision = revision
                modifie.texte = faux.texte; autre.texte = fin
                for tour in 1...2 {
                    let relance = modele(); await relance.demarrer(); await ecrit(relance)
                    XCTAssertEqual(relance.etat, .termine, "révision \(revision), lancement \(tour)")
                    XCTAssertEqual(modifie.dossier?.essai.utilises, 15); XCTAssertEqual(autre.dossier?.essai.utilises, 15)
                }
            }
        }
    }

    func testReculerLHorlogeApresLaFinNeRedonnePasDEssai() async {
        let m = modele(); await m.demarrer(); await vivre(m, 14); XCTAssertTrue(m.murArrete)
        avancer(-30)
        for _ in 0..<3 { await m.battre() }
        await ecrit(m); XCTAssertTrue(m.murArrete)
        let relance = modele(); await relance.demarrer(); await relance.battre()
        XCTAssertEqual(relance.etat, .termine)
    }

    /// Fichier effacé ET trousseau refusé : l'app marche, et la licence restée au trousseau n'est pas écrasée.
    func testUneLectureRefuseeNEstPasReecrite() async throws {
        let s = try FauxService()
        _ = await active(s)
        let gardee = try XCTUnwrap(trousseau.texte)
        fichier.texte = nil; trousseau.lectureRefusee = true
        let m = modele(); await m.demarrer(); await ecrit(m)
        XCTAssertEqual(m.etat, .essai(restants: 13)); XCTAssertNotNil(fichier.dossier, "l'exemplaire absent, lui, est refait")
        XCTAssertEqual(trousseau.texte, gardee)
        trousseau.lectureRefusee = false
        let relance = modele(); await relance.demarrer()
        if case .active = relance.etat {} else { XCTFail("licence perdue : \(relance.etat)") }
    }

    func testAbsentEtRefuseSontDeuxReponses() throws {
        let f = FileManager.default.temporaryDirectory.appending(path: "vente-\(UUID().uuidString)/essai.json")
        defer { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) }
        let support = SupportVente.fichier(f)
        XCTAssertEqual(support.lire(), .absent)
        support.ecrire("bonjour"); XCTAssertEqual(support.lire(), .texte("bonjour"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: f.path)
        XCTAssertEqual(support.lire(), .refusee)
        XCTAssertEqual(TrousseauDuProduit.lecture(statut: errSecItemNotFound, donnees: nil), .absent)
        XCTAssertEqual(TrousseauDuProduit.lecture(statut: errSecSuccess, donnees: Data("a".utf8)), .texte("a"))
        for statut in [errSecAuthFailed, errSecInteractionNotAllowed, errSecUserCanceled] {
            XCTAssertEqual(TrousseauDuProduit.lecture(statut: statut, donnees: nil), .refusee)
        }
    }

    func testUneEcritureAncienneNePassePasApresUneRecente() async {
        let exemplaire = ExemplaireVente(fichier.support)
        var d = DossierVente(essai: CompteEssai(debut: maintenant))
        d.revision = 5; await exemplaire.ecrire(d)
        d.revision = 4; await exemplaire.ecrire(d)
        XCTAssertEqual(fichier.dossier?.revision, 5)
    }

    // MARK: Le banc

    /// L'option de lancement du banc est dans l'app publiée : elle ne doit ni ouvrir le mur, ni toucher à ce qui est gardé.
    func testUnBancLitSansEcrireEtRespecteLaFin() async throws {
        let m = modele(); await m.demarrer(); await vivre(m, 5)
        let garde = fichier.texte, ecritures = fichier.ecritures
        avancer(0.5)
        let enCours = modele(banc: true); await enCours.demarrer(); await enCours.battre(); await ecrit(enCours)
        XCTAssertEqual(enCours.etat, .essai(restants: 8)); XCTAssertFalse(enCours.murArrete)
        avancer(9)
        let fini = modele(banc: true)
        var dits = 0
        fini.canaux = [CanalDAlerte(id: "mac") { dits += 1; return true }]
        await fini.demarrer(); await fini.battre(); await ecrit(fini)
        XCTAssertTrue(fini.murArrete, "neuf jours de plus, jamais écrits, comptent quand même"); XCTAssertEqual(dits, 0)
        XCTAssertEqual(fichier.texte, garde); XCTAssertEqual(fichier.ecritures, ecritures)
    }

    func testUnBancSansDossierNOuvreQuEnDeveloppement() async {
        for refuse in [false, true] {
            trousseau.lectureRefusee = refuse; fichier.lectureRefusee = refuse
            let publie = modele(banc: true)
            XCTAssertTrue(publie.murArrete, "avant la lecture aussi : une invite du trousseau laissée ouverte n'ouvre rien")
            await publie.demarrer(); await publie.battre(); XCTAssertTrue(publie.murArrete)
            let dev = modele(banc: true, developpement: true)
            await dev.demarrer(); await dev.battre(); XCTAssertFalse(dev.murArrete)
        }
        XCTAssertEqual(trousseau.ecritures + fichier.ecritures, 0)
        XCTAssertTrue(ModeBanc.developpement, "les épreuves sont construites pour le développement")
    }

    func testUnBancNeDemandeRienAuService() async throws {
        let s = try FauxService()
        _ = await active(s)
        avancer(40)
        let banc = modele(s.adresse, banc: true); await banc.demarrer(); await banc.battre()
        XCTAssertFalse(banc.murArrete)
        banc.cle = VenteDEssai.cleEntiere; await banc.activer(); await banc.liberer()
        XCTAssertEqual(s.recues.count, 1, "la seule demande est l'activation d'avant le banc")
    }

    // MARK: La surveillance

    /// Aucune fenêtre dans cette épreuve : mur fermé, le moteur s'arrête à la fin de l'essai et repart à l'achat.
    func testLeMoteurSuitLaLicenceSansFenetre() async throws {
        let s = try FauxService()
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence())"}"#)
        let m = modele(s.adresse), moteur = FauxMoteur(), surveillance = FauxMoteur.surveillance(m, moteur)
        defer { surveillance.statusStore.stop() }
        let tache = surveillance.suivreLaLicence(canaux: [])
        defer { tache?.cancel() }
        await attendre("l'essai se compte sans fenêtre") { m.etat == .essai(restants: 13) }
        XCTAssertEqual(moteur.journal, ["start"])
        await vivre(m, 13); XCTAssertEqual(moteur.journal, ["start"])
        await vivre(m, 1); await attendre("arrêté à la fin") { moteur.journal == ["start", "stop"] }
        m.cle = VenteDEssai.cleEntiere; await m.activer()
        await attendre("reparti à l'achat") { moteur.journal == ["start", "stop", "start"] }
        s.repondre("verifier", 200, #"{"valide":false}"#); avancer(30); await m.battre()
        await attendre("arrêté quand la licence est retirée") { moteur.journal.count == 4 && !moteur.tourne }
    }

    /// Une invite du trousseau que personne ne voit ne coupe pas les alertes ; l'essai terminé arrête le moteur dès qu'il est lu.
    func testLeMoteurDemarreSansAttendreLeTrousseau() async throws {
        let fini = modele(); await fini.demarrer(); await vivre(fini, 14)
        let texte = try XCTUnwrap(fichier.texte), invite = DispatchSemaphore(value: 0)
        let lent = SupportVente(lire: { invite.wait(); return .texte(texte) }, ecrire: { _ in })
        let m = ModeleLicence(vente: VenteDEssai.vente(), supports: [lent], horloge: { self.maintenant }, materiel: VenteDEssai.materiel)
        let moteur = FauxMoteur(), surveillance = FauxMoteur.surveillance(m, moteur)
        defer { surveillance.statusStore.stop() }
        let tache = surveillance.suivreLaLicence(canaux: [])
        defer { tache?.cancel() }
        await attendre("démarré pendant l'invite") { moteur.tourne }
        XCTAssertEqual(m.etat, .inconnu)
        invite.signal()
        await attendre("arrêté une fois l'essai lu") { m.murArrete && !moteur.tourne }
        XCTAssertEqual(moteur.journal, ["start", "stop"])
    }

    /// L'invite du trousseau reste sans réponse : le fichier dit l'essai fini, le mur s'arrête. Une clé entrée pendant ce temps se
    /// garde dans le fichier, sans toucher au trousseau qu'on n'a pas lu, et l'ancien contenu du trousseau ne l'efface pas ensuite.
    func testLeFichierDecideSansAttendreLeTrousseau() async throws {
        let s = try FauxService()
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence())"}"#)
        let fini = modele(); await fini.demarrer(); await vivre(fini, 14)
        let garde = try XCTUnwrap(trousseau.texte), invite = DispatchSemaphore(value: 0)
        let lent = SupportVente(lire: { invite.wait(); return .texte(garde) }, ecrire: trousseau.support.ecrire)
        let m = ModeleLicence(vente: VenteDEssai.vente(s.adresse), supports: [fichier.support, lent], horloge: { self.maintenant },
                              materiel: VenteDEssai.materiel, nomDuMac: { "Mac d'essai" })
        let demarrage = Task { await m.demarrer() }
        await attendre("arrêté dès la lecture du fichier") { m.murArrete }
        guard m.murArrete else { invite.signal(); return }
        m.cle = VenteDEssai.cleEntiere; await m.activer(); await ecrit(m)
        XCTAssertFalse(m.murArrete); XCTAssertNotNil(fichier.dossier?.licence)
        XCTAssertEqual(trousseau.texte, garde, "jamais écrit avant d'être lu")
        invite.signal(); await demarrage.value; await ecrit(m)
        if case .active = m.etat {} else { XCTFail("l'ancien contenu du trousseau a effacé la licence : \(m.etat)") }
        XCTAssertNotNil(trousseau.dossier?.licence)
    }

    /// Sans fichier lisible, rien ne se décide avant la réponse du trousseau.
    func testSansFichierLEtatAttendLeTrousseau() async throws {
        let fini = modele(); await fini.demarrer(); await vivre(fini, 14)
        let garde = try XCTUnwrap(trousseau.texte)
        for refuse in [false, true] {
            fichier.texte = nil; fichier.lectureRefusee = refuse
            let invite = DispatchSemaphore(value: 0), demande = DispatchSemaphore(value: 0)
            let lent = SupportVente(lire: { demande.signal(); invite.wait(); return .texte(garde) }, ecrire: { _ in })
            let m = ModeleLicence(vente: VenteDEssai.vente(), supports: [fichier.support, lent], horloge: { self.maintenant },
                                  materiel: VenteDEssai.materiel)
            let demarrage = Task { await m.demarrer() }
            await attendre("le trousseau est interrogé") {
                guard demande.wait(timeout: .now()) == .success else { return false }
                demande.signal()   // la condition se relit : le signal reste
                return true
            }
            XCTAssertEqual(m.etat, .inconnu); XCTAssertFalse(m.murArrete)
            invite.signal(); await demarrage.value
            XCTAssertTrue(m.murArrete)
        }
    }

    func testTrousseauIllisibleOuTextesAbimesLAppMarche() async {
        trousseau.enPanne = true
        let m = modele(); await m.demarrer(); await vivre(m, 2)
        XCTAssertEqual(m.etat, .essai(restants: 11))
        fichier.enPanne = true
        let sansRien = modele(); await sansRien.demarrer()
        XCTAssertEqual(sansRien.etat, .essai(restants: 13), "les deux en panne : l'app marche")
        trousseau.enPanne = false; fichier.enPanne = false
        trousseau.texte = "pas du JSON"; fichier.texte = #"{"revision":-1}"#
        let abime = modele(); await abime.demarrer()
        XCTAssertEqual(abime.etat, .essai(restants: 13))
    }

    func testActiverRendLeMurEtTientSansReseau() async throws {
        let s = try FauxService()
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence())"}"#)
        let m = modele(s.adresse); await m.demarrer(); await vivre(m, 14)
        XCTAssertTrue(m.murArrete)
        let essai = fichier.dossier?.essai
        m.cle = VenteDEssai.cleEntiere.lowercased()
        await m.activer(); await ecrit(m)
        XCTAssertEqual(m.etat, .active(finDeCle: "7Q2X", le: maintenant)); XCTAssertFalse(m.murArrete)
        XCTAssertEqual(fichier.dossier?.essai, essai, "activer n'efface rien")
        let envoye = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(s.recues[0].corps.utf8)) as? [String: String])
        XCTAssertEqual(envoye, ["cle": VenteDEssai.cleEntiere, "nom": "Mac d'essai",
                                "appareil": AppareilDeVente.empreinte(produit: "muro", materiel: VenteDEssai.materiel)])
        XCTAssertFalse(s.recues[0].corps.contains(VenteDEssai.materiel), "le vrai identifiant ne part jamais")
        XCTAssertFalse(try XCTUnwrap(fichier.texte).contains(VenteDEssai.cleEntiere), "la clé entière n'est pas gardée")
        avancer(4000)
        let horsLigne = modele(); await horsLigne.demarrer()
        XCTAssertFalse(horsLigne.murArrete); if case .active = horsLigne.etat {} else { XCTFail("\(horsLigne.etat)") }
        let autreMac = modele(materiel: "un-autre-Mac"); await autreMac.demarrer()
        XCTAssertEqual(autreMac.etat, .termine, "copiée sur un autre Mac, la licence ne vaut rien")
        XCTAssertTrue(autreMac.dUnAutreMac, "et la page le dit"); XCTAssertFalse(horsLigne.dUnAutreMac)
    }

    func testEntrerSaCleSurLAutreMacEffaceLaPhrase() async throws {
        let s = try FauxService()
        _ = await active(s)
        let m = modele(s.adresse, materiel: "un-autre-Mac"); await m.demarrer(); XCTAssertTrue(m.dUnAutreMac)
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence(materiel: "un-autre-Mac"))"}"#)
        m.cle = VenteDEssai.cleEntiere; await m.activer()
        XCTAssertFalse(m.dUnAutreMac); XCTAssertFalse(m.murArrete)
        await ecrit(m)   // sinon son écriture peut passer après la nôtre
        var abimee = try XCTUnwrap(fichier.dossier); abimee.licence = "pas.signée"
        fichier.texte = abimee.texte; trousseau.texte = abimee.texte
        let fausse = modele(); await fausse.demarrer()
        XCTAssertFalse(fausse.dUnAutreMac, "une licence mal signée n'est celle de personne")
    }

    func testDeuxTouchersNeFontQuUneDemande() async throws {
        let s = try FauxService()
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence())"}"#)
        let m = modele(s.adresse); await m.demarrer(); m.cle = VenteDEssai.cleEntiere
        async let un: Void = m.activer()
        async let deux: Void = m.activer()
        _ = await (un, deux)
        XCTAssertEqual(demandes(s, "activer"), 1)
    }

    /// La question porte sur une licence libérée depuis, puis remplacée : son « non » ne touche pas la neuve.
    func testUneReponseTardiveNeRetirePasLaLicenceNeuve() async throws {
        let s = try FauxService()
        let m = await active(s)
        s.repondre("verifier", 200, #"{"valide":false}"#); s.retenir("verifier"); avancer(30)
        let question = Task { await m.battre() }
        await attendre("la question est partie") { demandes(s, "verifier") == 1 }
        s.repondre("liberer", 200, "{}"); await m.liberer()
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence(places: #","places":5"#))"}"#)
        m.cle = VenteDEssai.cleEntiere; await m.activer()
        s.lacher(); await question.value
        XCTAssertEqual(m.etat, .active(finDeCle: "7Q2X", le: maintenant, places: 5)); XCTAssertFalse(m.retiree)
    }

    /// Activée avec une horloge en avance d'un an, corrigée ensuite : la vérification n'attend pas un an.
    func testUneVerificationDateeDuFuturNeLaRepoussePas() async throws {
        let s = try FauxService()
        avancer(365)
        let m = await active(s)
        avancer(-365); s.repondre("verifier", 200, #"{"valide":true}"#)
        await m.battre(); XCTAssertEqual(demandes(s, "verifier"), 1)
        await m.battre(); XCTAssertEqual(demandes(s, "verifier"), 1)
    }

    func testChaqueRefusDuServiceSeDit() async throws {
        let s = try FauxService()
        let m = modele(s.adresse); await m.demarrer()
        m.cle = "MURO-12"; await m.activer()
        XCTAssertEqual(m.avis, .cleMalFormee); XCTAssertTrue(s.recues.isEmpty)
        m.cle = VenteDEssai.cleEntiere
        for (statut, avis) in [(402, ModeleLicence.Avis.inconnue), (403, .coupee), (503, .injoignable), (429, .injoignable), (500, .injoignable)] {
            s.repondre("activer", statut, "{}"); await m.activer()
            XCTAssertEqual(m.avis, avis, "\(statut)"); XCTAssertEqual(m.etat, .essai(restants: 13))
            XCTAssertEqual(m.doitEcrire, avis == .coupee, "\(statut)")
        }
        for (erreur, avis) in [("trop_d_activations", ModeleLicence.Avis.trop), ("trop_de_demandes", .injoignable)] {
            s.repondre("activer", 429, #"{"erreur":"\#(erreur)"}"#); await m.activer()
            XCTAssertEqual(m.avis, avis, erreur); XCTAssertEqual(m.etat, .essai(restants: 13))
        }
        XCTAssertEqual(ReglagesLicenceVue.phrase(.trop), "Cette clé a été activée sur trop de Mac ce mois-ci. Écris-moi.")
        XCTAssertEqual(ReglagesLicenceVue.phrase(.inconnue), "Cette clé n'existe pas. Vérifie-la sur ta facture.")
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence(materiel: "autre"))"}"#); await m.activer()
        XCTAssertEqual(m.etat, .essai(restants: 13), "une licence d'un autre Mac n'est pas prise")
        s.repondre("activer", 409, #"{"erreur":"trois_mac","appareils":[{"nom":"Mac mini","le":1000},{"nom":"iMac"}]}"#); await m.activer()
        let macs = [MacActif(nom: "Mac mini", le: Date(timeIntervalSince1970: 1000)), MacActif(nom: "iMac", le: nil)]
        XCTAssertEqual(m.complete, ClePleine(places: 2, macs: macs), "sans `places`, une clé pleine a autant de places que de Mac")
        s.repondre("activer", 409, #"{"erreur":"trois_mac","places":5,"appareils":[]}"#); await m.activer()
        XCTAssertEqual(m.complete?.places, 5)
        XCTAssertEqual(PhrasesVente.titrePlein(places: 5), "Cette clé est déjà sur cinq Mac")
        XCTAssertEqual(PhrasesVente.titrePlein(places: 3), "Cette clé est déjà sur trois Mac")
        XCTAssertEqual(PhrasesVente.titrePlein(places: 1), "Cette clé est déjà sur un Mac")
    }

    /// Une page web qui ouvre `muro://…` remplit le champ, et rien de plus.
    func testUnLienNActiveNeLibereNiNeRemplaceRien() async throws {
        let s = try FauxService()
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence())"}"#)
        let lien = try XCTUnwrap(URL(string: "muro://licence?cle=\(VenteDEssai.cleEntiere)"))
        let m = modele(s.adresse); await m.demarrer()
        XCTAssertFalse(m.recevoir(try XCTUnwrap(URL(string: "muro://licence?cle=zut")))); XCTAssertEqual(m.cle, "MURO-")
        XCTAssertNil(AiguillageLiens.licence("muro://plugin/meteo", modele: m), "le lien d'un plugin n'est pas pour la licence")
        XCTAssertNil(AiguillageLiens.licence(lien.absoluteString, modele: nil), "un produit qui ne se vend pas n'ouvre rien")
        XCTAssertEqual(AiguillageLiens.licence(lien.absoluteString, modele: m), CibleReglages(.licence))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(m.cle, VenteDEssai.cleEntiere); XCTAssertTrue(s.recues.isEmpty); XCTAssertEqual(m.etat, .essai(restants: 13))
        // Une clé complète, même tapée autrement, n'est pas remplacée ; un champ vide ou une clé à moitié tapée, si.
        let tapee = "muro 99999 99999 99999 99999"
        m.cle = tapee
        XCTAssertTrue(m.recevoir(lien), "la page s'ouvre quand même")
        XCTAssertEqual(m.cle, tapee)
        for reste in ["", "MURO-", "MURO-99999-999"] {
            m.cle = reste
            XCTAssertTrue(m.recevoir(lien)); XCTAssertEqual(m.cle, VenteDEssai.cleEntiere, reste)
        }
        await m.activer()
        let active = m.etat
        XCTAssertTrue(m.recevoir(lien))
        XCTAssertEqual(m.etat, active); XCTAssertEqual(m.cle, "MURO-", "une licence active ne se remplace pas par un lien")
        XCTAssertEqual(s.recues.count, 1)
    }

    func testLibererDemandeLAccordDuService() async throws {
        let s = try FauxService()
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence())"}"#)
        let m = modele(s.adresse); await m.demarrer(); m.cle = VenteDEssai.cleEntiere; await m.activer()
        s.repondre("liberer", 503, ""); await m.liberer()
        XCTAssertEqual(m.avis, .liberationImpossible); if case .active = m.etat {} else { XCTFail() }
        trousseau.enPanne = true   // l'exemplaire du trousseau garde la licence : il ne doit pas la faire revenir
        s.repondre("liberer", 200, #"{"libere":true}"#); await m.liberer(); await ecrit(m)
        trousseau.enPanne = false
        XCTAssertEqual(m.etat, .essai(restants: 13))
        let relance = modele(s.adresse); await relance.demarrer()
        XCTAssertEqual(relance.etat, .essai(restants: 13))
    }

    /// Le service a rendu la place mais sa réponse s'est perdue : l'app redemande à chaque battement, réseau coupé et relance
    /// compris. Le « non » dit que la place est libérée, pas que la licence est retirée.
    func testUneLiberationSansReponseSeRedemandeAChaqueBattement() async throws {
        let s = try FauxService()
        let m = await active(s)
        await m.battre(); XCTAssertEqual(demandes(s, "verifier"), 0)
        s.repondre("liberer", 503, ""); await m.liberer()
        XCTAssertEqual(m.avis, .liberationImpossible)
        for n in 1...3 {
            await m.battre()   // sans réponse prévue, le faux service rend 500
            XCTAssertEqual(demandes(s, "verifier"), n); if case .active = m.etat {} else { XCTFail("\(m.etat)") }
        }
        await ecrit(m)
        let relance = modele(s.adresse); await relance.demarrer()
        XCTAssertEqual(demandes(s, "verifier"), 4, "noté dans le dossier")
        s.repondre("verifier", 200, #"{"valide":false}"#)
        for licence in [m, relance] {
            await licence.battre(); await ecrit(licence)
            XCTAssertEqual(licence.etat, .essai(restants: 13)); XCTAssertNil(licence.avis)
            XCTAssertFalse(licence.retiree, "libérée par la personne, pas retirée"); XCTAssertFalse(licence.doitEcrire)
        }
    }

    /// Le service dit que la licence vaut : la libération ne lui est jamais arrivée. On ne demande plus, et un « non » d'un mois
    /// plus tard est un vrai retrait.
    func testUneLiberationJamaisArriveeNeSeRedemandePlus() async throws {
        let s = try FauxService()
        let m = await active(s)
        s.repondre("liberer", 503, ""); await m.liberer()
        s.repondre("verifier", 200, #"{"valide":true}"#)
        await m.battre(); await m.battre(); XCTAssertEqual(demandes(s, "verifier"), 1)
        s.repondre("verifier", 200, #"{"valide":false}"#); avancer(30); await m.battre()
        XCTAssertTrue(m.retiree)
    }

    /// Base restaurée : le service ne connaît plus cette licence, aucune place n'est tenue. Un autre 404 reste une panne.
    func testLibererUneLicenceInconnueDuServiceLaLibere() async throws {
        let s = try FauxService()
        let m = await active(s)
        for corps in ["", "<html>", #"{"erreur":"route_inconnue"}"#] {
            s.repondre("liberer", 404, corps); await m.liberer()
            XCTAssertEqual(m.avis, .liberationImpossible, corps); if case .active = m.etat {} else { XCTFail(corps) }
        }
        s.repondre("liberer", 404, #"{"erreur":"licence_inconnue"}"#); await m.liberer()
        XCTAssertNil(m.avis); XCTAssertEqual(m.etat, .essai(restants: 13))
    }

    func testLaVerificationMensuelleNeRetireQueSurUnNonExplicite() async throws {
        let s = try FauxService()
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence())"}"#)
        let m = modele(s.adresse); await m.demarrer(); m.cle = VenteDEssai.cleEntiere; await m.activer()
        func verifications() -> Int { s.recues.filter { $0.route == "verifier" }.count }
        avancer(29); await m.battre(); XCTAssertEqual(verifications(), 0)
        for (i, r) in [(500, ""), (200, "<html>"), (200, "{}"), (404, #"{"valide":false}"#), (400, #"{"erreur":"licence_illisible"}"#), (404, #"{"erreur":"licence_inconnue"}"#), (503, "{}"), (200, #"{"valide":true}"#)].enumerated() {
            s.repondre("verifier", r.0, r.1); avancer(30); await m.battre(); await m.battre()
            XCTAssertEqual(verifications(), i + 1, "une question par mois, même sans réponse")
            if case .active = m.etat {} else { XCTFail("\(r) a retiré la licence") }
        }
        s.repondre("verifier", 200, #"{"valide":false}"#); avancer(30); await m.battre()
        XCTAssertTrue(m.retiree); XCTAssertTrue(m.doitEcrire); if case .active = m.etat { XCTFail("coupée par le service") }
    }

    /// Les alertes s'arrêtent avec l'essai : chaque canal le dit une fois, réessaie s'il est injoignable, et le redira après une
    /// nouvelle licence retirée.
    func testLaPauseDesAlertesSeDitUneFoisParCanal() async throws {
        let s = try FauxService()
        s.repondre("activer", 200, #"{"licence":"\#(VenteDEssai.licence())"}"#)
        var mac = 0, telegram = 0, joignable = false
        let canaux = [CanalDAlerte(id: "mac") { mac += 1; return true }, CanalDAlerte(id: "telegram") { telegram += 1; return joignable }]
        let m = modele(s.adresse); m.canaux = canaux
        await m.demarrer(); await vivre(m, 13)
        XCTAssertEqual([mac, telegram], [0, 0], "rien avant la fin")
        await vivre(m, 1); XCTAssertEqual([mac, telegram], [1, 1])
        await m.battre(); XCTAssertEqual([mac, telegram], [1, 2], "Telegram était injoignable")
        joignable = true
        await m.battre(); await m.battre(); await ecrit(m); XCTAssertEqual([mac, telegram], [1, 3])
        let relance = modele(s.adresse); relance.canaux = canaux
        await relance.demarrer(); XCTAssertEqual([mac, telegram], [1, 3], "un redémarrage ne redit rien")
        relance.cle = VenteDEssai.cleEntiere; await relance.activer()
        s.repondre("verifier", 200, #"{"valide":false}"#); avancer(30); await relance.battre()
        XCTAssertTrue(relance.murArrete); XCTAssertEqual([mac, telegram], [2, 4])
    }

    func testAcheterOuvreLaPage() {
        let m = modele("https://licence.example.com")
        m.acheter()
        XCTAssertEqual(ouvertes.map(\.absoluteString), ["https://licence.example.com/acheter?lang=fr"])
    }
}

// MARK: - La carte de fin

@MainActor final class FinEssaiTests: XCTestCase {
    @Observable final class Boite { var arrete = true }
    private struct Hote: View {
        let boite: Boite
        var body: some View {
            MurOuFin(arrete: boite.arrete) { Color.red } mur: { Color.blue }.mouvementSysteme()
        }
    }

    /// Une licence s'active : UN ressort rend le mur, et la vue finale est le mur seul. (Sans écran allumé ; la vraie vue est
    /// prouvée par `SurfacesAnimeesTests`.)
    func testLeMurRevientParUnSeulRessort() throws {
        let boite = Boite()
        let hote = NSHostingView(rootView: Hote(boite: boite).frame(width: 100, height: 100))
        hote.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        let fenetre = Fenetres.creerPourDessiner(hote)
        func couleur() throws -> NSColor {
            hote.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(hote.bitmapImageRepForCachingDisplay(in: hote.bounds))
            hote.cacheDisplay(in: hote.bounds, to: rep)
            return try XCTUnwrap(rep.colorAt(x: 50, y: 50)?.usingColorSpace(.sRGB))
        }
        try withExtendedLifetime(fenetre) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            XCTAssertGreaterThan(try couleur().redComponent, 0.8)
            Mouvement.viderJournal()
            boite.arrete = false
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            XCTAssertGreaterThan(try couleur().blueComponent, 0.8)
            XCTAssertLessThan(try couleur().redComponent, 0.4)
            XCTAssertEqual(Mouvement.journal, [.porte(.finEssai, .carte)])
        }
    }

    /// Le câblage, avec un modèle injecté : la fin de l'essai retire le mur et réduit le menu, l'achat les rend.
    func testLeMurEtLeMenuSuiventLeModele() throws {
        let page = AffichageMur.Page(placements: [], grille: .mur), vente = VenteDEssai.vente()
        func bleu(_ vue: some View, _ taille: CGSize) throws -> Bool {
            let png = try XCTUnwrap(CaptureBanc.dessiner(AnyView(vue.environment(\.colorScheme, .light)), taille: taille, sombre: false))
            let c = try XCTUnwrap(NSBitmapImageRep(data: png)?.colorAt(x: 3, y: 3)?.usingColorSpace(.sRGB))
            return c.blueComponent > 0.8 && c.redComponent < 0.4
        }
        let etats: [(ModeleLicence?, Bool)] = [(nil, true), (.fige(.inconnu, vente: vente), true), (.fige(.essai(restants: 0), vente: vente), true),
                                               (.fige(.termine, vente: vente), false), (.fige(.active(finDeCle: "7Q2X", le: nil), vente: vente), true)]
        for (licence, ouvert) in etats {
            let nom = "\(String(describing: licence?.etat))"
            XCTAssertEqual(try bleu(MurSelonLicence(p: .day, licence: licence, page: { page }) { Color.blue }, CGSize(width: 960, height: 540)),
                           ouvert, "mur, \(nom)")
            XCTAssertEqual(try bleu(MenuSelonLicence(licence: licence, reglages: { _ in }) { Color.blue }, CGSize(width: 240, height: 150)),
                           ouvert, "menu, \(nom)")
        }
    }

    /// Qui a payé ne lit nulle part que son essai est fini, ni que son Mac réparé en est un autre.
    func testChaqueArretDitSaRaison() {
        let vente = VenteDEssai.vente(), page = AffichageMur.Page(placements: [], grille: .mur), nom = IdentiteProduit.courante.nomAffiche
        func carte(_ licence: ModeleLicence) -> FinEssaiVue { FinEssaiVue(p: .day, licence: licence, page: page, aUneCle: {}) }
        let retiree = carte(.fige(.termine, vente: vente, retiree: true)), autre = carte(.fige(.termine, vente: vente, dUnAutreMac: true))
        XCTAssertEqual(retiree.paragraphe,
                       "La licence de ce Mac n'est plus valable. Si c'est une erreur, écris-moi. Tes cartes et tes réglages sont gardés.")
        XCTAssertEqual(autre.titre, "Ta licence ne reconnaît pas ce Mac")
        XCTAssertEqual(autre.paragraphe, "Entre ta clé pour ouvrir \(nom) ici. Tes cartes et tes réglages sont gardés.")
        XCTAssertEqual(AtelierDashboardApp.phraseDePause, "\(nom) est en pause, les alertes aussi.")
    }

    /// Les vues et la surveillance éprouvées ici sont celles de l'app, branchées sur SON modèle.
    func testLAppBrancheSonModelePartout() throws {
        let sources = Dictionary(uniqueKeysWithValues: try SourceNettoyee.sources().map { ($0.relatif, SourceNettoyee.nettoyer($0.contenu)) })
        for (fichier, appel) in [("UI/RootView.swift", "MurSelonLicence(p: p, licence: .partage,"),
                                 ("AtelierDashboardApp.swift", "MenuSelonLicence(licence: .partage,"),
                                 ("AtelierDashboardApp.swift", "Surveillance(licence: .partage,"),
                                 ("AtelierDashboardApp.swift", "Surveillance.partage.suivreLaLicence("),
                                 ("AtelierDashboardApp.swift", "let phrase = phraseDePause"),
                                 ("UI/Vente/FinEssaiVue.swift", "{ licence.ecrire() }"),
                                 ("UI/Partage/FenetrePartage.swift", "permise(.partage)"),
                                 ("UI/Partage/FenetrePartage.swift", "partage.rouvrir()"),
                                 ("Model/Vente/ModeleLicence.swift", "supports: [.fichier("),
                                 ("Model/Vente/ModeleLicence.swift",
                                  "lectureSeule: ModeBanc.actif, ouvertSansDossier: !ModeBanc.actif || ModeBanc.developpement")] {
            XCTAssertTrue(try XCTUnwrap(sources["Sources/AtelierDashboard/\(fichier)"]).contains(appel), "\(fichier) : \(appel)")
        }
    }

    /// Le paragraphe tient 4,5:1 sur chaque pixel du fond, que la pochette soit noire, blanche ou très saturée.
    func testLeParagrapheSeLitSurToutePochette() throws {
        let musique = Placement(ref: .natif(.spotify), forme: .full, colonne: 0, ligne: 0)
        let page = AffichageMur.Page(placements: [musique], grille: .mur)
        for (mode, p) in [("clair", Palette.day), ("sombre", .night)] {
            for (nom, image) in [("noire", Color.black), ("blanche", .white), ("rouge", Color(hex: "FF0000")), ("bleue", Color(hex: "0000FF"))] {
                let taille = CGSize(width: 960, height: 540)
                let vue = FondFinEssai(p: p, page: page, pochette: AnyShapeStyle(image)).frame(width: 960, height: 540)
                let png = try XCTUnwrap(CaptureBanc.dessiner(AnyView(vue), taille: taille, sombre: mode == "sombre"))
                let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
                var pire = 99.0
                for y in stride(from: 5, to: rep.pixelsHigh, by: 31) {
                    for x in stride(from: 5, to: rep.pixelsWide, by: 31) {
                        let c = Color(nsColor: try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)))
                        pire = min(pire, JetonsReglages.contraste(FondFinEssai.paragraphe(p), c))
                    }
                }
                print("contraste \(mode), pochette \(nom) : \(pire)")
                XCTAssertGreaterThanOrEqual(pire, 4.5, "\(mode), pochette \(nom)")
            }
        }
    }
}
