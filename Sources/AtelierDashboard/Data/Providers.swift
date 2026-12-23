import MonitorEngine
import Foundation

// Couche données : un provider par source, isolé, avec dégradation gracieuse.
// Secrets lus via la source de secrets à l'exécution (jamais en clair). Cf AGENTS.md.

public protocol DashboardSource: Sendable {
    associatedtype Output: Sendable
    /// Rafraîchit ; renvoie nil si échec (le dernier snapshot + badge stale gérés en amont).
    func fetch() async -> Output?
}

// --- Météo via Open-Meteo (no-key) ---

/// Les prévisions d'UN lieu, celui des réglages (P3 : plus aucune ville en dur ; sans lieu, `AppModel` ne lit rien et la
/// météo le dit, cf `LieuMeteo`).
struct WeatherClient: DashboardSource {
    let lieu: LieuMeteo

    struct Response: Decodable, Sendable {
        struct Current: Decodable, Sendable {
            let temperature_2m: Double; let apparent_temperature: Double?; let weather_code: Int
        }
        struct Hourly: Decodable, Sendable {
            let time: [String]; let temperature_2m: [Double]
            let weather_code: [Int]; let precipitation_probability: [Int]?
        }
        struct Daily: Decodable, Sendable {
            let time: [String]; let weather_code: [Int]
            let temperature_2m_max: [Double]; let temperature_2m_min: [Double]
            let precipitation_probability_max: [Int]?
        }
        let current: Current; let hourly: Hourly?; let daily: Daily?
    }

    func fetch() async -> WeatherInfo? {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(lieu.latitude)),
            .init(name: "longitude", value: String(lieu.longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            // Le fuseau du lieu (celui que le géocodage a rendu) ; inconnu, le fournisseur le déduit des coordonnées.
            .init(name: "timezone", value: lieu.fuseau.isEmpty ? "auto" : lieu.fuseau),
            .init(name: "forecast_days", value: "7"),
        ]
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url); req.timeoutInterval = 10
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let r = try? JSONDecoder().decode(Response.self, from: data) else { return nil }

        // 24 h à partir de l'heure courante DU LIEU (Open-Meteo renvoie l'heure pleine dans son fuseau) : un lieu choisi
        // dans un autre fuseau que le Mac ne commence pas sa bande à l'heure du Mac.
        var hours: [HourPoint] = []
        if let h = r.hourly {
            var cal = Calendar.current
            if let tz = lieu.fuseauHoraire { cal.timeZone = tz }
            let nowH = cal.component(.hour, from: Date())
            let startIdx = h.time.firstIndex { Self.hour(of: $0) == nowH } ?? 0
            for i in startIdx..<min(startIdx + 24, h.time.count) {
                hours.append(HourPoint(hour: "\(Self.hour(of: h.time[i]))h",
                                       temp: Int(h.temperature_2m[i].rounded()),
                                       icon: Self.symbol(h.weather_code[i]),
                                       precip: h.precipitation_probability?[safe: i] ?? 0))
            }
        }
        var days: [DayPoint] = []
        if let dd = r.daily {
            for i in dd.time.indices {
                days.append(DayPoint(day: i == 0 ? "auj." : Self.weekday(dd.time[i]),
                                     hi: Int(dd.temperature_2m_max[i].rounded()),
                                     lo: Int(dd.temperature_2m_min[i].rounded()),
                                     icon: Self.symbol(dd.weather_code[i]),
                                     precip: dd.precipitation_probability_max?[safe: i] ?? 0))
            }
        }
        return WeatherInfo(icon: Self.symbol(r.current.weather_code),
                           temp: "\(Int(r.current.temperature_2m.rounded()))°",
                           place: lieu.nom,
                           feels: r.current.apparent_temperature.map { "\(Int($0.rounded()))°" } ?? "",
                           hourly: hours, daily: days)
    }

    /// "2026-06-01T14:00" → 14
    private static func hour(of iso: String) -> Int {
        Int(iso.suffix(5).prefix(2)) ?? 0
    }

    /// "2026-06-01" → "lun." (jour court FR).
    private static func weekday(_ iso: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: iso) else { return "" }
        let out = DateFormatter(); out.locale = Traduction.locale; out.dateFormat = "EEE"
        return out.string(from: d)
    }

    /// Codes WMO → SF Symbols.
    static func symbol(_ code: Int) -> String {
        switch code {
        case 0: return "sun.max.fill"
        case 1, 2: return "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

// --- RDV via flux iCal Google (URL secrète → gestionnaire de secrets) ---

struct CalendarClient: DashboardSource {
    var icalURL: URL?   // URL injectée depuis la source de secrets (`gcal`) au runtime

    func fetch() async -> [Appointment]? {
        // Délai explicite de 20 s (60 s par défaut chez URLSession) : une lecture qui traîne retient
        // sa source, pas le tick.
        guard let icalURL else { return nil }
        var req = URLRequest(url: icalURL); req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let text = String(data: data, encoding: .utf8),
              Self.estUnFluxComplet(text) else { return nil }
        return ICalParser.appointments(from: text, now: Date())
    }

    /// Un 200 qui n'est pas un agenda ENTIER (portail captif, page d'erreur, corps tronqué) est un
    /// échec, pas « aucun RDV » : sinon la liste vide serait gardée 5 min (revue du 06/11).
    static func estUnFluxComplet(_ texte: String) -> Bool {
        texte.contains("BEGIN:VCALENDAR") && texte.contains("END:VCALENDAR")
    }
}
