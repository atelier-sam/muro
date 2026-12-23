import XCTest
import Foundation
@testable import AtelierDashboard

// Le lieu de la météo devient un réglage (P3) : migration, magasin, géocodage par un DOUBLE (aucune requête réseau réelle),
// recherche (rien sous 2 caractères, une requête après la dernière frappe, échec dit en phrase), et le mur sans lieu.

/// Le double du réseau : il note chaque requête et rend ce qu'on lui a dit. Jamais une socket.
private final class ReseauFictif: @unchecked Sendable {
    private let verrou = NSLock()
    private var _requetes: [URLRequest] = []
    var requetes: [URLRequest] { verrou.lock(); defer { verrou.unlock() }; return _requetes }
    let reponse: @Sendable (URLRequest) throws -> (Data, Int)

    init(_ reponse: @escaping @Sendable (URLRequest) throws -> (Data, Int)) { self.reponse = reponse }

    private func noter(_ req: URLRequest) { verrou.withLock { _requetes.append(req) } }

    var lecteur: GeocodageMeteo.Lecteur {
        { [self] req in
            noter(req)
            let (d, statut) = try reponse(req)
            return (d, HTTPURLResponse(url: req.url!, statusCode: statut, httpVersion: nil, headerFields: nil)!)
        }
    }

    func nomCherche(_ i: Int) -> String? {
        URLComponents(url: requetes[i].url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "name" }?.value
    }
}

/// Une réponse d'Open-Meteo, au format documenté (champs inutiles compris, comme le vrai service).
private let deuxSaintFlour = Data(#"""
{"results":[
 {"id":2980080,"name":"Saint-Flour","latitude":45.03374,"longitude":3.0933,"elevation":783.0,"feature_code":"PPL",
  "country_code":"FR","timezone":"Europe/Paris","population":6603,"country":"France","admin1":"Auvergne-Rhône-Alpes","admin2":"Cantal"},
 {"id":2980081,"name":"Saint-Flour-de-Mercoire","latitude":44.7,"longitude":3.8,"timezone":"Europe/Paris","country":"France",
  "admin1":"Occitanie"},
 {"id":1,"name":"Sans coordonnées","timezone":"Europe/Paris"}
],"generationtime_ms":0.6}
"""#.utf8)

final class LieuMeteoTests: XCTestCase {

    private let lyon = LieuMeteo(nom: "Lyon", latitude: 45.75, longitude: 4.85, fuseau: "Europe/Paris")

    // MARK: Migration

    func testUneInstallationSansLieuRecoitLeLieuDeDepartUneFois() {
        let depart = LieuMeteo(nom: "X", latitude: 1, longitude: 2, fuseau: "Europe/Paris")
        XCTAssertEqual(MigrationLieuMeteo.jouer(cleEcrite: false, donnee: nil, depart: depart),
                       .init(lieu: depart, aEcrire: depart))
    }

    func testUnLieuDejaChoisiNEstJamaisRemplace() {
        let depart = LieuMeteo(nom: "X", latitude: 1, longitude: 2, fuseau: "")
        XCTAssertEqual(MigrationLieuMeteo.jouer(cleEcrite: true, donnee: lyon.donnee(), depart: depart),
                       .init(lieu: lyon, aEcrire: nil))
        // « Aucun lieu » écrit (une donnée vide), ou une donnée illisible : aucun lieu, jamais le lieu de départ par-dessus.
        XCTAssertEqual(MigrationLieuMeteo.jouer(cleEcrite: true, donnee: Data(), depart: depart), .init(lieu: nil, aEcrire: nil))
        XCTAssertEqual(MigrationLieuMeteo.jouer(cleEcrite: true, donnee: Data("{".utf8), depart: depart),
                       .init(lieu: nil, aEcrire: nil))
    }

    func testUnProduitSansLieuDeDepartPartSansLieu() {
        // La build publique : rien n'est écrit, la météo le dira.
        XCTAssertEqual(MigrationLieuMeteo.jouer(cleEcrite: false, donnee: nil, depart: nil), .init(lieu: nil, aEcrire: nil))
    }

    func testUnLieuAbsurdeNEstJamaisLu() {
        let faux = LieuMeteo(nom: "Nulle part", latitude: 120, longitude: 0, fuseau: "")
        XCTAssertNil(LieuMeteo.lire(faux.donnee()))
        XCTAssertNil(LieuMeteo.lire(LieuMeteo(nom: " ", latitude: 0, longitude: 0, fuseau: "").donnee()))
    }

    /// Le mur existant ne change pas d'un pixel : le lieu de départ de l'exécutable est celui que le client portait en dur.
    func testLeLieuDeDepartDeLAtelierEstLesCoordonneesDAvant() throws {
        let l = try XCTUnwrap(ProduitDashboard.lieuDeDepartDuProduit)
        XCTAssertEqual(l.latitude, 44.518)
        XCTAssertEqual(l.longitude, 3.500)
        XCTAssertEqual(l.fuseau, "Europe/Paris")
        XCTAssertFalse(l.nom.isEmpty)
    }

    // MARK: Le magasin (préférences jetables)

    @MainActor
    func testLeMagasinMigreUneFoisPuisGardeLeChoix() throws {
        let suite = "lieu-meteo-\(UUID().uuidString)"
        let ud = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)

        let a = SettingsStore(dossierThemes: dossier, dossierGabarits: dossier, defaults: ud)
        XCTAssertEqual(a.lieuMeteo, ProduitDashboard.lieuDeDepartDuProduit, "première fois : le lieu de départ")
        XCTAssertNotNil(ud.data(forKey: LieuMeteo.cle), "et il est ÉCRIT (le choix appartient désormais à la personne)")

        a.lieuMeteo = lyon
        XCTAssertEqual(SettingsStore(dossierThemes: dossier, dossierGabarits: dossier, defaults: ud).lieuMeteo, lyon)

        a.lieuMeteo = nil
        XCTAssertNil(SettingsStore(dossierThemes: dossier, dossierGabarits: dossier, defaults: ud).lieuMeteo,
                     "« aucun lieu » se garde : le lancement suivant ne rejoue pas la migration")
    }

    // MARK: Géocodage (double)

    func testLaRequeteViseLeGeocodageDOpenMeteoEnFrancais() throws {
        let req = try XCTUnwrap(GeocodageMeteo.requete("Annecy"))
        let c = try XCTUnwrap(URLComponents(url: try XCTUnwrap(req.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(c.host, "geocoding-api.open-meteo.com")
        XCTAssertEqual(c.path, "/v1/search")
        let q = Dictionary(uniqueKeysWithValues: (c.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["name"], "Annecy")
        XCTAssertEqual(q["language"], "fr")
        XCTAssertEqual(q["format"], "json")
        XCTAssertNotNil(q["count"])
        XCTAssertEqual(req.timeoutInterval, GeocodageMeteo.delai)
    }

    func testLesLieuxSansCoordonneesSontEcartesEtLesHomonymesDistingues() {
        guard case .lieux(let l) = GeocodageMeteo.decoder(deuxSaintFlour, statut: 200) else { return XCTFail("des lieux") }
        XCTAssertEqual(l.map(\.lieu.nom), ["Saint-Flour", "Saint-Flour-de-Mercoire"])
        XCTAssertEqual(l[0].precision, "Cantal, France", "le département distingue deux homonymes")
        XCTAssertEqual(l[1].precision, "Occitanie, France", "la région quand le département manque")
        XCTAssertEqual(l[0].lieu.fuseau, "Europe/Paris")
    }

    func testAucunResultatNEstPasUnEchec() {
        XCTAssertEqual(GeocodageMeteo.decoder(Data(#"{"generationtime_ms":0.2}"#.utf8), statut: 200), .aucun)
    }

    func testUnRefusOuUneReponseIllisibleSeDitEnPhrase() {
        let refus = GeocodageMeteo.decoder(Data(#"{"error":true,"reason":"Parameter count must be between 1 and 100."}"#.utf8),
                                           statut: 400)
        XCTAssertEqual(refus, .echec("Le service de géocodage a refusé la recherche (code 400 : Parameter count must be between 1 and 100.)."))
        XCTAssertEqual(GeocodageMeteo.decoder(Data("<html>".utf8), statut: 200), .echec("Réponse illisible du service de géocodage."))
    }

    func testRienSousDeuxCaracteresAucuneRequete() async {
        let reseau = ReseauFictif { _ in (deuxSaintFlour, 200) }
        let g = GeocodageMeteo(lire: reseau.lecteur)
        let r = await g.chercher(" a ")
        XCTAssertEqual(r, .aucun)
        XCTAssertTrue(reseau.requetes.isEmpty)
    }

    func testUnReseauAbsentSeDitEnPhrase() async {
        let g = GeocodageMeteo(lire: { _ in throw URLError(.notConnectedToInternet) })
        let r = await g.chercher("Lyon")
        XCTAssertEqual(r, .echec("Pas de réseau : la recherche reprendra quand le Mac sera en ligne."))
        let lent = GeocodageMeteo(lire: { _ in throw URLError(.timedOut) })
        let r2 = await lent.chercher("Lyon")
        XCTAssertEqual(r2, .echec("Le service de géocodage n'a pas répondu (10 s)."))
    }

    // MARK: La recherche frappe après frappe

    @MainActor
    func testUneSeuleRequeteApresLaDerniereFrappe() async {
        let reseau = ReseauFictif { _ in (deuxSaintFlour, 200) }
        let r = RechercheLieuModele(geocodage: GeocodageMeteo(lire: reseau.lecteur), attente: .milliseconds(60))
        for t in ["S", "Sa", "Sai", "Saint-F"] { r.saisir(t) }
        XCTAssertEqual(r.etat, .enCours("Saint-F"))
        await r.attendre()
        XCTAssertEqual(reseau.requetes.count, 1, "les frappes rapides ne partent pas une à une")
        XCTAssertEqual(reseau.nomCherche(0), "Saint-F")
        XCTAssertEqual(r.lieux.map(\.lieu.nom), ["Saint-Flour", "Saint-Flour-de-Mercoire"])
        XCTAssertNil(r.phrase)
    }

    @MainActor
    func testSousDeuxCaracteresLaPhraseLeDitSansRequete() async {
        let reseau = ReseauFictif { _ in (deuxSaintFlour, 200) }
        let r = RechercheLieuModele(geocodage: GeocodageMeteo(lire: reseau.lecteur), attente: .zero)
        r.saisir("L")
        await r.attendre()
        XCTAssertEqual(r.etat, .tropCourt)
        XCTAssertEqual(r.phrase, "Encore une lettre : la recherche commence à 2 caractères.")
        r.saisir("")
        XCTAssertEqual(r.etat, .repos)
        XCTAssertTrue(reseau.requetes.isEmpty)
    }

    @MainActor
    func testLEchecEtLeVideSontDitsEnPhrase() async {
        let panne = RechercheLieuModele(geocodage: GeocodageMeteo(lire: { _ in throw URLError(.cannotFindHost) }), attente: .zero)
        panne.saisir("Lyon")
        await panne.attendre()
        XCTAssertEqual(panne.phrase, "Le service de géocodage est injoignable.")
        XCTAssertTrue(panne.phraseEstUnEchec)

        let vide = RechercheLieuModele(geocodage: GeocodageMeteo(lire: ReseauFictif { _ in (Data("{}".utf8), 200) }.lecteur),
                                       attente: .zero)
        vide.saisir("Zzzqx")
        await vide.attendre()
        XCTAssertEqual(vide.phrase, "Aucun lieu ne s'appelle « Zzzqx ».")
        XCTAssertFalse(vide.phraseEstUnEchec)
    }

    @MainActor
    func testEffacerArreteLaRecherche() async {
        let reseau = ReseauFictif { _ in (deuxSaintFlour, 200) }
        let r = RechercheLieuModele(geocodage: GeocodageMeteo(lire: reseau.lecteur), attente: .milliseconds(60))
        r.saisir("Lyon")
        r.effacer()
        await r.attendre()
        XCTAssertEqual(r.etat, .repos)
        XCTAssertEqual(r.saisie, "")
        XCTAssertTrue(reseau.requetes.isEmpty, "une recherche effacée avant la fin de la frappe ne part pas")
    }

    // MARK: Le mur

    @MainActor
    func testSansLieuLeMurLeDitEtNeLitRien() {
        let m = AppModel()
        m.lireMeteo = { _ in XCTFail("sans lieu, rien n'est lu"); return nil }
        m.choisirLieuMeteo(lyon)
        m.choisirLieuMeteo(nil)
        XCTAssertEqual(m.display.weather, .sansLieu)
        XCTAssertTrue(m.display.weather.lieuManquant)
        XCTAssertEqual(m.display.weather.temp, "—", "jamais une température inventée")
    }

    @MainActor
    func testUnAutreLieuNAfficheJamaisLaMeteoDuPrecedent() {
        let m = AppModel()
        m.choisirLieuMeteo(LieuMeteo(nom: "Ailleurs", latitude: 1, longitude: 1, fuseau: ""))
        m.publier { $0.weather = WeatherInfo(icon: "sun.max.fill", temp: "21°", place: "Ailleurs") }
        m.choisirLieuMeteo(lyon)
        XCTAssertEqual(m.display.weather.place, "Lyon")
        XCTAssertEqual(m.display.weather.temp, "—", "en attente de la lecture du nouveau lieu")
    }

    func testLEmpreinteChangeAvecLeLieu() {
        XCTAssertNotEqual(lyon.empreinte, LieuMeteo(nom: "Lyon", latitude: 45.76, longitude: 4.85, fuseau: "Europe/Paris").empreinte)
        XCTAssertEqual(lyon.empreinte, LieuMeteo(nom: "Lyon", latitude: 45.75, longitude: 4.85, fuseau: "Europe/Paris").empreinte)
    }
}
