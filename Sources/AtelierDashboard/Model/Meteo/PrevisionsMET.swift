import Foundation
import MonitorEngine

// Une réponse de MET Norway (`locationforecast/2.0/complete`), et ce que le mur en montre à un instant donné. Pur : ni réseau, ni
// horloge. La même réponse sert plusieurs heures : on la relit à chaque minute avec l'heure qu'il est, et le mur avance seul.
//
// La forme de la réponse : un point par heure pendant deux jours et demi, puis un toutes les six heures, jusqu'à neuf jours.
// Les heures sont en temps universel ; les journées, elles, se comptent dans le fuseau du LIEU.

struct PrevisionsMET: Sendable {
    /// Ce qui se passe entre un point et la fin de sa période.
    struct Periode: Sendable {
        let symbole: String?
        let millimetres: Double
        let minimum: Double?
        let maximum: Double?
    }

    struct Point: Sendable {
        let instant: Date
        let temperature: Double
        let ressenti: Double?
        let uneHeure: Periode?
        let sixHeures: Periode?
        /// Le ciel des douze heures qui suivent : celui du matin résume la journée.
        let symboleDouzeHeures: String?

        /// La période que ce point couvre seul, et sa durée : une heure tant qu'il y en a, six ensuite.
        var couverte: (duree: TimeInterval, periode: Periode)? {
            if let uneHeure { return (3600, uneHeure) }
            if let sixHeures { return (6 * 3600, sixHeures) }
            return nil
        }
    }

    /// Le plus froid et le plus chaud d'une journée du lieu, déjà passés. Sans eux, le « max » du soir serait la température du soir.
    struct Extremes: Codable, Equatable, Sendable {
        let jour: String
        var minimum: Double
        var maximum: Double
    }

    /// Dans l'ordre du temps, jamais vide.
    let points: [Point]

    // MARK: Lecture

    private struct Corps: Decodable {
        struct Proprietes: Decodable { let timeseries: [Serie] }
        struct Serie: Decodable { let time: Date; let data: Donnees }
        struct Donnees: Decodable {
            let instant: Instant
            let next_1_hours: Suite?
            let next_6_hours: Suite?
            let next_12_hours: Suite?
        }
        struct Instant: Decodable { let details: Details }
        struct Suite: Decodable { let summary: Resume?; let details: Details? }
        struct Resume: Decodable { let symbol_code: String? }
        struct Details: Decodable {
            let air_temperature: Double?
            let apparent_air_temperature: Double?
            let air_temperature_min: Double?
            let air_temperature_max: Double?
            let precipitation_amount: Double?
        }
        let properties: Proprietes
    }

    /// nil : une réponse coupée, illisible ou sans aucune température.
    init?(_ donnees: Data) {
        let decodeur = JSONDecoder()
        decodeur.dateDecodingStrategy = .iso8601
        guard let corps = try? decodeur.decode(Corps.self, from: donnees) else { return nil }
        func periode(_ s: Corps.Suite?) -> Periode? {
            s.map { Periode(symbole: $0.summary?.symbol_code, millimetres: $0.details?.precipitation_amount ?? 0,
                            minimum: $0.details?.air_temperature_min, maximum: $0.details?.air_temperature_max) }
        }
        points = corps.properties.timeseries.compactMap { s in
            let d = s.data.instant.details
            guard let t = d.air_temperature else { return nil }
            return Point(instant: s.time, temperature: t, ressenti: d.apparent_air_temperature, uneHeure: periode(s.data.next_1_hours),
                         sixHeures: periode(s.data.next_6_hours), symboleDouzeHeures: s.data.next_12_hours?.summary?.symbol_code)
        }.sorted { $0.instant < $1.instant }
        if points.isEmpty { return nil }
    }

    // MARK: À un instant

    static func calendrier(_ lieu: LieuMeteo) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        if let f = lieu.fuseauHoraire { c.timeZone = f }
        return c
    }

    static func jour(_ d: Date, _ c: Calendar) -> String {
        let p = c.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    /// Le rang du point de l'heure en cours : le dernier déjà commencé, ou le premier si la réponse commence plus tard.
    private func rang(_ maintenant: Date) -> Int {
        max(0, (points.firstIndex { $0.instant > maintenant } ?? points.count) - 1)
    }

    /// Les extrêmes d'aujourd'hui déjà passés, ajoutés à ceux qu'on avait. Seulement le passé : une prévision que la réponse
    /// suivante corrige ne doit pas rester comme un maximum que personne n'a vu.
    func extremes(_ avant: Extremes?, lieu: LieuMeteo, maintenant: Date) -> Extremes? {
        let c = Self.calendrier(lieu), jour = Self.jour(maintenant, c)
        let vus = points.prefix(rang(maintenant) + 1).filter { $0.instant <= maintenant && Self.jour($0.instant, c) == jour }.map(\.temperature)
        var e = avant?.jour == jour ? avant : nil
        for t in vus {
            e = Extremes(jour: jour, minimum: min(e?.minimum ?? t, t), maximum: max(e?.maximum ?? t, t))
        }
        return e
    }

    func meteo(lieu: LieuMeteo, maintenant: Date, extremes: Extremes?) -> WeatherInfo {
        let actuel = points[rang(maintenant)]
        let c = Self.calendrier(lieu)
        let ciel = actuel.couverte?.periode.symbole
        return WeatherInfo(icon: SymboleMET.icone(ciel), temp: Self.degres(actuel.temperature), place: lieu.nom,
                           feels: actuel.ressenti.map(Self.degres) ?? "",
                           hourly: heures(c, maintenant), daily: jours(c, maintenant, extremes))
    }

    private static func degres(_ t: Double) -> String { "\(Int(t.rounded()))°" }

    /// Vingt-quatre heures à partir de l'heure en cours, tant que les points sont au pas d'une heure.
    private func heures(_ c: Calendar, _ maintenant: Date) -> [HourPoint] {
        points[rang(maintenant)...].prefix { $0.uneHeure != nil }.prefix(24).map { p in
            HourPoint(hour: "\(c.component(.hour, from: p.instant))h", temp: Int(p.temperature.rounded()),
                      icon: SymboleMET.icone(p.uneHeure?.symbole), pluie: .quantite(p.uneHeure?.millimetres ?? 0), instant: p.instant)
        }
    }

    /// Sept jours, celui d'aujourd'hui compris.
    private func jours(_ c: Calendar, _ maintenant: Date, _ extremes: Extremes?) -> [DayPoint] {
        let aujourdhui = c.startOfDay(for: maintenant)
        let format = DateFormatter()
        format.locale = Traduction.locale
        format.timeZone = c.timeZone
        format.dateFormat = "EEE"
        return (0..<7).compactMap { n in
            guard let debut = c.date(byAdding: .day, value: n, to: aujourdhui), let fin = c.date(byAdding: .day, value: 1, to: debut)
            else { return nil }
            let duJour = points.filter { $0.instant >= debut && $0.instant < fin }
            var temperatures = duJour.map(\.temperature)
            // Le minimum de la nuit tombe entre deux points espacés de six heures : la période le donne. Seulement si elle tient
            // dans la journée, sinon ce serait le froid du lendemain.
            for p in duJour where p.instant.addingTimeInterval(6 * 3600) <= fin {
                temperatures += [p.sixHeures?.minimum, p.sixHeures?.maximum].compactMap { $0 }
            }
            if n == 0, let extremes, extremes.jour == Self.jour(maintenant, c) { temperatures += [extremes.minimum, extremes.maximum] }
            guard let bas = temperatures.min(), let haut = temperatures.max() else { return nil }
            // Aujourd'hui, la pluie déjà tombée n'aide plus à décider : on compte à partir de l'heure en cours.
            let depuis = n == 0 ? max(debut, points[rang(maintenant)].instant) : debut
            return DayPoint(day: n == 0 ? L("auj.") : format.string(from: debut), hi: Int(haut.rounded()), lo: Int(bas.rounded()),
                            icon: ciel(duJour.filter { $0.instant >= depuis }, c), pluie: .quantite(pluie(de: depuis, a: fin)))
        }
    }

    /// Ce qui tombe entre deux instants. Une période de six heures à cheval sur minuit se partage au prorata.
    private func pluie(de debut: Date, a fin: Date) -> Double {
        points.reduce(0) { total, p in
            guard let (duree, periode) = p.couverte else { return total }
            let commun = min(fin, p.instant.addingTimeInterval(duree)).timeIntervalSince(max(debut, p.instant))
            return commun > 0 ? total + periode.millimetres * commun / duree : total
        }
    }

    /// Le ciel d'une journée : les douze heures qui suivent le matin. Journée entamée, ce qu'il en reste. Toujours dessiné de jour.
    private func ciel(_ points: [Point], _ c: Calendar) -> String {
        let matin = points.filter { $0.symboleDouzeHeures != nil && (4...10).contains(c.component(.hour, from: $0.instant)) }
            .min { abs(c.component(.hour, from: $0.instant) - 7) < abs(c.component(.hour, from: $1.instant) - 7) }
        let symbole = matin?.symboleDouzeHeures ?? points.lazy.compactMap { $0.sixHeures?.symbole ?? $0.uneHeure?.symbole }.first
        return SymboleMET.icone(symbole, deJour: true)
    }
}

/// Le dessin de chaque ciel de MET Norway (leur légende compte 41 codes, certains avec une version de jour, de nuit et de
/// crépuscule polaire).
enum SymboleMET {
    /// Un code inconnu donne un nuage : jamais une carte sans dessin.
    static let inconnu = "cloud.fill"

    /// Le ciel qui change avec l'heure : jour, nuit, crépuscule polaire (le soleil reste sous l'horizon).
    private static let selonLHeure: [String: (jour: String, nuit: String, crepuscule: String)] = {
        var t: [String: (String, String, String)] = [
            "clearsky": ("sun.max.fill", "moon.stars.fill", "sun.horizon.fill"),
            "fair": ("cloud.sun.fill", "cloud.moon.fill", "cloud.sun.fill"),
            "partlycloudy": ("cloud.sun.fill", "cloud.moon.fill", "cloud.sun.fill"),
        ]
        for force in ["light", "", "heavy"] {
            t[force + "rainshowers"] = ("cloud.sun.rain.fill", "cloud.moon.rain.fill", "cloud.sun.rain.fill")
        }
        return t
    }()

    private static let fixes: [String: String] = {
        var t = ["cloudy": "cloud.fill", "fog": "cloud.fog.fill", "lightrain": "cloud.drizzle.fill", "rain": "cloud.rain.fill",
                 "heavyrain": "cloud.heavyrain.fill",
                 // Deux codes de leur légende portent une faute de frappe, qu'ils gardent exprès.
                 "lightssleetshowersandthunder": "cloud.bolt.rain.fill", "lightssnowshowersandthunder": "cloud.snow.fill"]
        for force in ["light", "", "heavy"] {
            for averses in ["", "showers"] {
                t[force + "sleet" + averses] = "cloud.sleet.fill"
                t[force + "snow" + averses] = "cloud.snow.fill"
                t[force + "rain" + averses + "andthunder"] = "cloud.bolt.rain.fill"
                t[force + "sleet" + averses + "andthunder"] = "cloud.bolt.rain.fill"
                // La neige d'orage se dessine en neige : c'est elle qui change la journée, et la phrase du mur la lit au dessin.
                t[force + "snow" + averses + "andthunder"] = "cloud.snow.fill"
            }
        }
        return t
    }()

    static func icone(_ code: String?, deJour: Bool = false) -> String {
        guard let code else { return inconnu }
        let morceaux = code.split(separator: "_", maxSplits: 1).map(String.init)
        let base = morceaux.first ?? ""
        if let fixe = fixes[base] { return fixe }
        guard let t = selonLHeure[base] else { return inconnu }
        switch deJour ? "day" : morceaux.last {
        case "night": return t.nuit
        case "polartwilight": return t.crepuscule
        default: return t.jour
        }
    }
}
