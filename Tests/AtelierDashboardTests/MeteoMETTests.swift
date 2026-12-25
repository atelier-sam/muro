import AppKit
import Foundation
import MonitorEngine
import Testing
@testable import AtelierDashboard

// La météo de MET Norway, sur leur vraie réponse pour Paris du 24/12/2026 (`met-paris-complete.json`) et sur des réponses écrites
// à la main pour les cas qu'elle n'a pas. Aucune épreuve ne joint le réseau : le service est un double, l'heure est donnée.

private let paris = LieuMeteo(nom: "Paris", latitude: 48.8566, longitude: 2.3522, fuseau: "Europe/Paris")

private func instant(_ iso: String) -> Date { try! Date(iso, strategy: .iso8601) }

private func vraieReponse() throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Fixtures/met-paris-complete.json"))
}

/// Une réponse fabriquée : un point par entrée.
private struct PointEcrit {
    var temps: Date, t: Double
    var ciel = "cloudy", mm = 0.0, pas = 1
    var min6: Double?, max6: Double?
}

private func reponse(_ points: [PointEcrit]) -> Data {
    let series = points.map { p -> [String: Any] in
        var donnees: [String: Any] = ["instant": ["details": ["air_temperature": p.t]]]
        var details: [String: Any] = ["precipitation_amount": p.mm]
        if let m = p.min6 { details["air_temperature_min"] = m }
        if let m = p.max6 { details["air_temperature_max"] = m }
        donnees[p.pas == 1 ? "next_1_hours" : "next_6_hours"] = ["summary": ["symbol_code": p.ciel], "details": details]
        return ["time": p.temps.formatted(.iso8601), "data": donnees]
    }
    return try! JSONSerialization.data(withJSONObject: ["properties": ["timeseries": series]])
}

private func heures(de debut: String, _ n: Int, _ t: (Int) -> Double = { Double($0) }) -> [PointEcrit] {
    (0..<n).map { PointEcrit(temps: instant(debut).addingTimeInterval(Double($0) * 3600), t: t($0)) }
}

// MARK: - Ce que montre une réponse à un instant

@Suite struct PrevisionsMETTests {
    @Test func laVraieReponseDonneVingtQuatreHeuresEtSeptJours() throws {
        let p = try #require(PrevisionsMET(vraieReponse()))
        let m = p.meteo(lieu: paris, maintenant: instant("2026-12-24T12:20:00Z"), extremes: nil)
        #expect(m.temp == "10°" && m.feels == "8°" && m.place == "Paris" && m.icon == "cloud.sun.fill")
        #expect(m.hourly.count == 24 && m.hourly[0].hour == "13h" && m.hourly[23].hour == "12h")
        #expect(m.daily.count == 7 && m.daily[0].day == "auj.")
        #expect(m.daily.map(\.day).dropFirst().first == "ven.")
        #expect(m.daily[0].hi == 10 && m.daily[0].lo == 9)
        // Vendredi 25 : 13,2 au plus chaud. Dimanche 27 : 2 mm dans la nuit (de 1 h à 7 h), puis 0,5.
        #expect(m.daily[1].hi == 13)
        #expect(m.daily[3].pluie == .quantite(2.5))
    }

    @Test func lHeureEnCoursAvanceDansLaMemeReponse() throws {
        let p = try #require(PrevisionsMET(vraieReponse()))
        let premiere = p.meteo(lieu: paris, maintenant: instant("2026-12-24T12:59:59Z"), extremes: nil)
        let suivante = p.meteo(lieu: paris, maintenant: instant("2026-12-24T15:00:00Z"), extremes: nil)
        #expect(premiere.hourly[0].hour == "13h" && suivante.hourly[0].hour == "16h" && suivante.hourly.count == 24)
        #expect(suivante.icon == "cloud.sun.fill")
        let nuit = p.meteo(lieu: paris, maintenant: instant("2026-12-24T16:30:00Z"), extremes: nil)
        #expect(nuit.icon == "cloud.moon.fill" && nuit.temp == "9°")
    }

    @Test func laJourneeEstCelleDuLieu() throws {
        // 12 h en temps universel : déjà le 25 à Kiritimati (+14), encore le 24 à Honolulu (−10).
        let p = try #require(PrevisionsMET(vraieReponse()))
        let maintenant = instant("2026-12-24T12:10:00Z")
        let est = LieuMeteo(nom: "Kiritimati", latitude: 1.87, longitude: -157.4, fuseau: "Pacific/Kiritimati")
        let ouest = LieuMeteo(nom: "Honolulu", latitude: 21.31, longitude: -157.86, fuseau: "Pacific/Honolulu")
        let e = p.meteo(lieu: est, maintenant: maintenant, extremes: nil), o = p.meteo(lieu: ouest, maintenant: maintenant, extremes: nil)
        #expect(e.hourly[0].hour == "2h" && e.daily[2].day == "dim.")
        #expect(o.hourly[0].hour == "2h" && o.daily[1].day == "ven.")
    }

    @Test func leChangementDHeureNeDoubleNiNeSauteUneColonne() throws {
        // Paris, nuit du 27 au 28 mars 2027 : 2 h n'existe pas. Nuit du 24 au 25 octobre 2026 : 2 h revient.
        let printemps = try #require(PrevisionsMET(reponse(heures(de: "2027-03-27T22:00:00Z", 30))))
        let p = printemps.meteo(lieu: paris, maintenant: instant("2027-03-27T22:00:00Z"), extremes: nil).hourly
        #expect(p.prefix(5).map(\.hour) == ["23h", "0h", "1h", "3h", "4h"])
        let automne = try #require(PrevisionsMET(reponse(heures(de: "2026-10-24T22:00:00Z", 30))))
        let a = automne.meteo(lieu: paris, maintenant: instant("2026-10-24T22:00:00Z"), extremes: nil)
        #expect(a.hourly.prefix(5).map(\.hour) == ["0h", "1h", "2h", "2h", "3h"])
        for h in [p, a.hourly] { #expect(h.count == 24 && Set(h.map(\.id)).count == 24, "deux colonnes portent la même identité") }
        #expect(a.daily.first?.hi == 24, "la journée du passage à l'heure d'hiver a vingt-cinq heures")
    }

    @Test func leMinimumDUneNuitVientDesSixHeures() throws {
        // Après les points à une heure : 1 h et 7 h (Paris). Le plus froid est entre les deux.
        let six = 6.0 * 3600, minuit = instant("2026-12-25T00:00:00Z")
        let points = [PointEcrit(temps: minuit.addingTimeInterval(-3600), t: 5),
                      PointEcrit(temps: minuit, t: 4, mm: 1, pas: 6, min6: -2, max6: 4),
                      PointEcrit(temps: minuit + six, t: 3, pas: 6, min6: 3, max6: 9),
                      PointEcrit(temps: minuit + 2 * six, t: 8, pas: 6, min6: 6, max6: 11),
                      // De 19 h à 1 h : la fin de cette période est déjà demain, son froid n'est pas celui d'aujourd'hui.
                      PointEcrit(temps: minuit + 3 * six, t: 6, mm: 6, pas: 6, min6: -9, max6: 6)]
        let p = try #require(PrevisionsMET(reponse(points)))
        let m = p.meteo(lieu: paris, maintenant: instant("2026-12-24T23:30:00Z"), extremes: nil)
        #expect(m.hourly.count == 1, "seuls les points au pas d'une heure font une colonne")
        #expect(m.daily[0].lo == -2 && m.daily[0].hi == 11)
        #expect(m.daily[0].pluie == .quantite(6), "1 mm la nuit, et cinq des six heures du soir")
    }

    @Test func leSoirLeMaximumResteCeluiDeLApresMidi() throws {
        let jour = heures(de: "2026-12-24T05:00:00Z", 48) { [2, 4, 6, 8, 10, 12, 11, 9, 7, 5, 3, 1][min($0, 11)] }
        let matin = try #require(PrevisionsMET(reponse(jour)))
        let vus = try #require(matin.extremes(nil, lieu: paris, maintenant: instant("2026-12-24T11:10:00Z")))
        #expect(vus == .init(jour: "2026-12-24", minimum: 2, maximum: 12))
        // Le soir, la nouvelle réponse commence à 20 h : elle ne sait plus rien de midi.
        let soir = try #require(PrevisionsMET(reponse(heures(de: "2026-12-24T19:00:00Z", 48) { _ in 1 })))
        let maintenant = instant("2026-12-24T19:20:00Z")
        let gardes = soir.extremes(vus, lieu: paris, maintenant: maintenant)
        let m = soir.meteo(lieu: paris, maintenant: maintenant, extremes: gardes)
        #expect(m.daily[0].hi == 12 && m.daily[0].lo == 1)
        #expect(soir.extremes(gardes, lieu: paris, maintenant: instant("2026-12-24T23:10:00Z"))?.jour == "2026-12-25",
                "minuit au lieu : on repart de zéro")
    }

    @Test func unePrevisionJamaisVueNeDevientPasUnMaximum() throws {
        let p = try #require(PrevisionsMET(reponse(heures(de: "2026-12-24T08:00:00Z", 12) { Double($0 * 3) })))
        #expect(p.extremes(nil, lieu: paris, maintenant: instant("2026-12-24T09:05:00Z"))?.maximum == 3)
    }

    @Test func uneReponseCoupeeOuVideNEstPasUneMeteo() throws {
        let entiere = try vraieReponse()
        #expect(PrevisionsMET(entiere.prefix(entiere.count / 2)) == nil)
        #expect(PrevisionsMET(Data(#"{"properties":{"timeseries":[]}}"#.utf8)) == nil)
        #expect(PrevisionsMET(Data("<html>".utf8)) == nil)
    }
}

@Suite struct SymboleMETTests {
    @Test func chaqueCielDeLeurLegendeAUnDessinQuiExiste() {
        let averses = ["rainshowers", "sleetshowers", "snowshowers"], continus = ["rain", "sleet", "snow"]
        var codes = ["clearsky", "fair", "partlycloudy", "cloudy", "fog", "lightssleetshowersandthunder", "lightssnowshowersandthunder"]
        for b in averses + continus { for f in ["light", "", "heavy"] { for o in ["", "andthunder"] { codes.append(f + b + o) } } }
        for code in codes {
            for v in ["", "_day", "_night", "_polartwilight"] {
                let dessin = SymboleMET.icone(code + v)
                #expect(NSImage(systemSymbolName: dessin, accessibilityDescription: nil) != nil, "\(code + v) : \(dessin)")
                if code != "cloudy" { #expect(dessin != SymboleMET.inconnu, "\(code + v) n'est pas dessiné") }
            }
        }
    }

    @Test func unCodeInconnuDonneUnNuage() {
        #expect(SymboleMET.icone("pluiedegrenouilles_day") == "cloud.fill" && SymboleMET.icone(nil) == "cloud.fill"
                && SymboleMET.icone("") == "cloud.fill")
    }

    @Test func leJourSeDessineDeJour() {
        #expect(SymboleMET.icone("clearsky_night") == "moon.stars.fill" && SymboleMET.icone("clearsky_night", deJour: true) == "sun.max.fill")
    }
}

// MARK: - La pluie

@Suite struct PluieTests {
    @Test func lesMillimetresOntLeursSeuils() {
        func h(_ mm: Double, _ i: Int = 0) -> HourPoint { HourPoint(hour: "\(14 + i)h", temp: 9, icon: "cloud.rain.fill", pluie: .quantite(mm)) }
        #expect(ResumeMeteo.conseil(h(0.2)) == "Parapluie conseillé." && ResumeMeteo.conseil(h(0.19)) == "Quelques gouttes possibles.")
        #expect(ResumeMeteo.conseil(h(0.05)) == "Quelques gouttes possibles." && ResumeMeteo.conseil(h(0.04)) == "Temps sec.")
        let m = WeatherInfo(icon: "cloud.fill", temp: "9°", place: "Lyon", hourly: [h(0), h(0.1, 1), h(0.2, 2)])
        #expect(ResumeMeteo.phrase(m) == "pluie vers 16\u{00A0}h")
        #expect(!Pluie.quantite(0.04).seVoit && Pluie.quantite(0.05).seVoit)
        #expect(Pluie.quantite(4).hauteurDeBarre == 45 && Pluie.quantite(30).hauteurDeBarre == 45 && Pluie.quantite(2).hauteurDeBarre == 22.5)
    }

    @Test func lesMillimetresSEcriventDansLaLangue() {
        #expect(Pluie.quantite(1.2).texte(langue: .francais) == "1,2\u{00A0}mm" && Pluie.quantite(1.2).texte(langue: .anglais) == "1.2\u{00A0}mm")
        #expect(Pluie.quantite(0.05).texte(langue: .francais) == "0,1\u{00A0}mm" && Pluie.quantite(12.4).texte(langue: .francais) == "12\u{00A0}mm")
    }

    @Test func lesPourcentagesNeBougentPas() {
        #expect(Pluie.probabilite(60).texte(colle: true) == "60%" && Pluie.probabilite(60).texte() == "60 %")
        #expect(!Pluie.probabilite(5).seVoit && Pluie.probabilite(6).seVoit && Pluie.probabilite(50).tombe && !Pluie.probabilite(49).tombe)
        #expect(Pluie.probabilite(60).hauteurDeBarre == 27)
    }
}

// MARK: - Quand demander

/// Le service, l'heure et le disque d'une épreuve.
private final class BancMET: @unchecked Sendable {
    private let verrou = NSLock()
    private var _maintenant: Date
    private var _reponses: [(Int, Data, [String: String])] = []
    private var _erreur: Error?
    private var _requetes: [URLRequest] = []
    let dossier = FileManager.default.temporaryDirectory.appending(path: "met-\(UUID().uuidString)")

    init(_ debut: String) { _maintenant = instant(debut) }
    deinit { try? FileManager.default.removeItem(at: dossier) }

    var maintenant: Date { verrou.withLock { _maintenant } }
    func avancer(_ minutes: Double) { verrou.withLock { _maintenant += minutes * 60 } }
    func repondre(_ statut: Int, _ corps: Data = Data(), _ entetes: [String: String] = [:]) {
        verrou.withLock { _reponses = [(statut, corps, entetes)]; _erreur = nil }
    }
    func couper(_ e: Error) { verrou.withLock { _erreur = e } }
    var requetes: [URLRequest] { verrou.withLock { _requetes } }

    /// `retard` nul : les dates se comparent à la minute.
    func lecteur(retard: TimeInterval = 0) -> LecteurMET {
        LecteurMET(agent: "essai contact@exemple.fr", dossier: dossier, reseau: { [self] r in
            try verrou.withLock {
                _requetes.append(r)
                if let _erreur { throw _erreur }
                let (statut, corps, entetes) = _reponses[0]
                return (corps, HTTPURLResponse(url: r.url!, statusCode: statut, httpVersion: nil, headerFields: entetes)!)
            }
        }, maintenant: { [self] in maintenant }, retard: { retard })
    }
}

@Suite struct LecteurMETTests {
    private func banc() throws -> BancMET {
        let b = BancMET("2026-12-24T12:05:00Z")
        b.repondre(200, try vraieReponse(), ["Expires": "Thu, 24 Dec 2026 12:36:00 GMT", "Last-Modified": "Thu, 24 Dec 2026 11:32:48 GMT"])
        return b
    }

    @Test func laRequeteNePorteQueLeLieuArrondiEtLeNomDeLApp() async throws {
        let b = try banc()
        _ = await b.lecteur().lire(paris)
        let r = try #require(b.requetes.first)
        #expect(r.url?.absoluteString == "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=48.86&lon=2.35")
        #expect(r.allHTTPHeaderFields == ["User-Agent": "essai contact@exemple.fr", "Accept-Language": "*"])
        #expect(!r.httpShouldHandleCookies)
    }

    @Test func troisHeuresSansReseauEtLeMurAvanceQuandMeme() async throws {
        let b = try banc(), l = b.lecteur()
        #expect(await l.lire(paris).hourly[0].hour == "13h")
        b.avancer(179)
        #expect(await l.lire(paris).hourly[0].hour == "16h")
        #expect(b.requetes.count == 1, "`Expires` est passé, mais trois heures ne le sont pas")
        b.avancer(1)
        _ = await l.lire(paris)
        #expect(b.requetes.count == 2)
        #expect(b.requetes[1].value(forHTTPHeaderField: "If-Modified-Since") == "Thu, 24 Dec 2026 11:32:48 GMT")
    }

    @Test func unExpiresPlusTardifEtLeRetardSontRespectes() async throws {
        let b = try banc()
        b.repondre(200, try vraieReponse(), ["Expires": "Thu, 24 Dec 2026 17:05:00 GMT"])
        let l = b.lecteur(retard: 240)
        _ = await l.lire(paris)
        b.avancer(303.9)
        _ = await l.lire(paris)
        #expect(b.requetes.count == 1)
        b.avancer(0.2)
        _ = await l.lire(paris)
        #expect(b.requetes.count == 2)
    }

    @Test func lesPaysNordiquesSeRelisentALaDemiHeure() {
        func i(_ lat: Double, _ lon: Double) -> TimeInterval { LecteurMET.intervalle(LieuMeteo(nom: "x", latitude: lat, longitude: lon, fuseau: "")) }
        #expect(i(59.91, 10.75) == 1800 && i(54, 4) == 1800 && i(72, 32) == 1800)
        #expect(i(48.85, 2.35) == 10800 && i(53.99, 10) == 10800 && i(60, 33) == 10800)
    }

    @Test func rienDeNeufGardeLaReponseEtRepartPourTroisHeures() async throws {
        let b = try banc(), l = b.lecteur()
        _ = await l.lire(paris)
        b.avancer(180)
        b.repondre(304, Data(), ["Expires": "Thu, 24 Dec 2026 15:40:00 GMT"])
        let m = await l.lire(paris)
        #expect(m.hourly[0].hour == "16h" && m.avis.isEmpty)
        b.avancer(179)
        _ = await l.lire(paris)
        #expect(b.requetes.count == 2)
    }

    @Test(arguments: [429, 403, 500, 503, 200])
    func unRefusOuUneReponseCoupeeGardeLaDerniereEtRalentit(_ statut: Int) async throws {
        let b = try banc(), l = b.lecteur()
        _ = await l.lire(paris)
        b.avancer(180)
        b.repondre(statut, try vraieReponse().prefix(3000))
        for (n, attente) in [15.0, 30, 60, 120, 180, 180].enumerated() {
            let m = await l.lire(paris)
            #expect(m.temp != "—" && b.requetes.count == n + 2, "échec \(n + 1)")
            b.avancer(attente - 1)
            _ = await l.lire(paris)
            #expect(b.requetes.count == n + 2, "trop tôt après l'échec \(n + 1)")
            b.avancer(1)
        }
        // La reprise remet l'attente à zéro.
        b.repondre(200, try vraieReponse())
        #expect(await l.lire(paris).avis.isEmpty)
    }

    @Test func horsLigneOnRessaieChaqueMinuteSansCompterUnEchec() async throws {
        let b = try banc(), l = b.lecteur()
        b.couper(URLError(.notConnectedToInternet))
        let vide = await l.lire(paris)
        #expect(vide.avis == "Pas de réponse" && vide.temp == "—" && vide.hourly.isEmpty && !vide.lieuManquant)
        b.avancer(1)
        b.repondre(200, try vraieReponse())
        #expect(await l.lire(paris).temp == "10°")
    }

    @Test func relancerLAppNeRedemandeRien() async throws {
        let b = try banc()
        _ = await b.lecteur().lire(paris)
        b.avancer(60)
        let m = await b.lecteur().lire(paris)
        #expect(m.hourly[0].hour == "14h" && b.requetes.count == 1)
    }

    @Test func lesExtremesDuJourSurviventAUneNouvelleReponseEtAUnRelancement() async throws {
        let b = BancMET("2026-12-24T11:05:00Z")
        b.repondre(200, reponse(heures(de: "2026-12-24T11:00:00Z", 48) { $0 < 3 ? 14 : 6 }))
        _ = await b.lecteur().lire(paris)
        b.avancer(9 * 60)
        b.repondre(200, reponse(heures(de: "2026-12-24T20:00:00Z", 48) { _ in 5 }))
        let m = await b.lecteur().lire(paris)
        #expect(m.temp == "5°" && m.daily[0].hi == 14 && m.daily[0].lo == 5)
    }

    @Test func uneMeteoQuiDateLeDitPuisSeTait() async throws {
        let b = try banc(), l = b.lecteur()
        _ = await l.lire(paris)
        b.repondre(503)
        b.avancer(12 * 60 - 1)
        #expect(await l.lire(paris).avis.isEmpty)
        b.avancer(1)
        let vieille = await l.lire(paris)
        #expect(vieille.avis.hasPrefix("Météo ") && vieille.temp != "—" && ResumeMeteo.phrase(vieille) == vieille.avis)
        b.avancer(12 * 60)
        let perdue = await l.lire(paris)
        #expect(perdue.avis == "Pas de réponse" && perdue.temp == "—" && perdue.daily.isEmpty)
    }

    @Test func lAvisDitQuand() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        func avis(_ releve: String, _ maintenant: String) -> String { LecteurMET.avis(instant(releve), maintenant: instant(maintenant), calendrier: c) }
        #expect(avis("2026-12-24T06:12:00Z", "2026-12-24T19:00:00Z") == "Météo de ce matin, 07:12")
        #expect(avis("2026-12-24T18:40:00Z", "2026-12-25T08:00:00Z") == "Météo d'hier, 19:40")
    }
}
