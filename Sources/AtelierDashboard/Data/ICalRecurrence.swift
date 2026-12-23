import Foundation

// Récurrences iCal (RFC 5545 §3.3.10, sous-ensemble) — PUR, testable.
//
// Pourquoi : le flux Google de la personne porte des événements récurrents (anniversaires YEARLY, cours
// WEEKLY…). Sans dépliage, un récurrent n'apparaissait qu'à sa PREMIÈRE date, des années en arrière,
// donc jamais au mur.
//
// Règle d'or : on ne déplie que ce qu'on comprend entièrement. Une partie inconnue (BYSETPOS,
// BYMONTHDAY, BYDAY numéroté « 2MO », BYDAY hors WEEKLY…) rend `nil` et l'appelant garde la seule
// première date : jamais une occurrence inventée.
enum ICalRecurrence {

    /// Garde-fou anti-boucle APRÈS l'avance rapide jusqu'à la fenêtre (cf `occurrences`).
    static let plafond = 3_000
    /// Borne dure quand COUNT empêche l'avance rapide (cf `limite(pour:)`).
    static let plafondCount = 400_000

    /// Itérations permises. Sans COUNT, l'avance rapide amène près de la fenêtre et `plafond` suffit.
    /// Avec COUNT, il faut repartir de DTSTART (le compte inclut les dates d'avant la fenêtre) : une
    /// règle « DAILY;COUNT=5000 » posée en 2015 a encore des occurrences en 2026, que `plafond` seul
    /// couperait. ×4 couvre les itérations sautées (29 février : 1 année sur 4).
    static func limite(pour regle: Regle) -> Int {
        guard let c = regle.nombre else { return plafond }
        return min(max(plafond, c * 4 + 8), plafondCount)
    }

    struct Regle: Equatable, Sendable {
        enum Frequence: String, Sendable { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }

        var frequence: Frequence
        var intervalle: Int = 1
        var nombre: Int? = nil          // COUNT
        var jusqua: Date? = nil         // UNTIL (inclus)
        /// BYDAY en WEEKLY : jours de semaine au sens `Calendar` (1 = dimanche … 7 = samedi).
        var jours: [Int] = []
        /// WKST : premier jour de la semaine au sens `Calendar` (2 = lundi, défaut RFC).
        var debutSemaine: Int = 2

        private static let codesJours = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]

        /// `nil` = règle non comprise (l'appelant garde la première date seule).
        static func parse(_ texte: String, timeZone: TimeZone = .current) -> Regle? {
            var freq: Frequence?
            var r = Regle(frequence: .daily)
            for partie in texte.split(separator: ";") where !partie.isEmpty {
                let kv = partie.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { return nil }
                let (cle, valeur) = (kv[0].uppercased(), kv[1].uppercased())
                switch cle {
                case "FREQ":
                    guard let f = Frequence(rawValue: valeur) else { return nil }
                    freq = f
                case "INTERVAL":
                    guard let n = Int(valeur), n >= 1 else { return nil }
                    r.intervalle = n
                case "COUNT":
                    guard let n = Int(valeur), n >= 1 else { return nil }
                    r.nombre = n
                case "UNTIL":
                    guard let d = ICalDate.parse(valeur, timeZone: timeZone) else { return nil }
                    r.jusqua = d
                case "BYDAY":
                    var js: [Int] = []
                    for code in valeur.split(separator: ",") {
                        // « 2MO », « -1FR » : numérotés, hors sous-ensemble.
                        guard let j = codesJours[String(code)] else { return nil }
                        js.append(j)
                    }
                    guard !js.isEmpty else { return nil }
                    r.jours = js
                case "WKST":
                    guard let j = codesJours[valeur] else { return nil }
                    r.debutSemaine = j
                default:
                    return nil
                }
            }
            guard let f = freq else { return nil }
            r.frequence = f
            // COUNT et UNTIL ensemble : interdit par la RFC → on ne devine pas lequel croire.
            if r.nombre != nil && r.jusqua != nil { return nil }
            // BYDAY n'a un sens simple qu'en WEEKLY.
            if !r.jours.isEmpty && f != .weekly { return nil }
            return r
        }
    }

    /// Occurrences (débuts) de la règle tombant dans `fenetre`, EXDATE retirées, triées.
    ///
    /// - COUNT compte depuis DTSTART (pas depuis la fenêtre) et inclut les dates retirées par EXDATE
    ///   (RFC : EXDATE s'applique APRÈS l'ensemble de récurrence).
    /// - Un 31 ou un 29 février absent d'un mois/d'une année est SAUTÉ et ne compte pas. Idem d'une
    ///   heure qui n'existe pas (02:30 le jour du passage à l'heure d'été) : Foundation la normalise
    ///   en 03:30, la RFC (§3.3.10) l'ignore sans la compter.
    /// - `calendar` porte le fuseau de l'itération : heure murale locale pour TZID/flottant (10:00 reste
    ///   10:00 au changement d'heure), UTC pour un DTSTART en `Z`.
    static func occurrences(debut: Date,
                            regle: Regle,
                            exdates: [Date],
                            fenetre: ClosedRange<Date>,
                            calendar cal0: Calendar) -> [Date] {
        var cal = cal0
        cal.firstWeekday = regle.debutSemaine
        let pas = regle.intervalle

        // Avance rapide sans COUNT : on saute les périodes entièrement avant la fenêtre. Sans ça, une
        // règle DAILY de 2015 dépasse le plafond avant d'atteindre aujourd'hui et disparaît.
        var n0 = 0
        if regle.nombre == nil, fenetre.lowerBound > debut {
            let unite: Calendar.Component
            switch regle.frequence {
            case .daily: unite = .day
            case .weekly: unite = .weekOfYear
            case .monthly: unite = .month
            case .yearly: unite = .year
            }
            let ecart = cal.dateComponents([unite], from: debut, to: fenetre.lowerBound).value(for: unite) ?? 0
            n0 = max(0, ecart / pas - 1)
        }

        let comps = cal.dateComponents([.month, .day, .hour, .minute, .second], from: debut)
        var sortie: [Date] = []
        var produites = 0          // occurrences valides depuis DTSTART (pour COUNT)
        var iterations = 0
        let limite = limite(pour: regle)

        /// L'heure murale de DTSTART existe-t-elle ce jour-là ? (cf doc : heure normalisée = sautée)
        func heureTenue(_ d: Date) -> Bool {
            let h = cal.dateComponents([.hour, .minute, .second], from: d)
            return h.hour == comps.hour && h.minute == comps.minute && h.second == comps.second
        }

        /// Vrai = arrêter (fin de règle ou de fenêtre).
        func accueillir(_ d: Date) -> Bool {
            if let u = regle.jusqua, d > u { return true }
            if d > fenetre.upperBound { return true }
            produites += 1
            if fenetre.contains(d), !exdates.contains(where: { abs($0.timeIntervalSince(d)) < 1 }) {
                sortie.append(d)
            }
            if let c = regle.nombre, produites >= c { return true }
            return false
        }

        var n = n0
        boucle: while iterations < limite {
            iterations += 1
            switch regle.frequence {
            case .weekly where !regle.jours.isEmpty:
                // Semaine n (au pas), jours BYDAY dans l'ordre de la semaine, heure de DTSTART.
                guard let semaine0 = cal.dateInterval(of: .weekOfYear, for: debut)?.start,
                      let semaine = cal.date(byAdding: .weekOfYear, value: n * pas, to: semaine0) else { break boucle }
                let decalages = regle.jours
                    .map { ($0 - regle.debutSemaine + 7) % 7 }
                    .sorted()
                for dec in decalages {
                    guard let jour = cal.date(byAdding: .day, value: dec, to: semaine),
                          let d = cal.date(bySettingHour: comps.hour ?? 0, minute: comps.minute ?? 0,
                                           second: comps.second ?? 0, of: jour) else { continue }
                    if d < debut || !heureTenue(d) { continue }
                    if accueillir(d) { break boucle }
                }
            default:
                let unite: Calendar.Component
                switch regle.frequence {
                case .daily: unite = .day
                case .weekly: unite = .weekOfYear
                case .monthly: unite = .month
                case .yearly: unite = .year
                }
                // Toujours depuis DTSTART (jamais cumulatif) : pas de dérive du 31 vers le 30.
                if let d = cal.date(byAdding: unite, value: n * pas, to: debut) {
                    let c = cal.dateComponents([.month, .day], from: d)
                    let valide: Bool
                    switch regle.frequence {
                    case .monthly: valide = c.day == comps.day
                    case .yearly: valide = c.day == comps.day && c.month == comps.month
                    default: valide = true
                    }
                    if valide, heureTenue(d), accueillir(d) { break boucle }
                }
            }
            n += 1
        }
        return sortie.sorted()
    }
}

/// Dates iCal : `20260601T093000Z` (UTC), `20260601T093000` (heure locale/TZID), `20260601` (date).
/// Le TZID n'est pas résolu : le flux de la personne est en Europe/Paris, comme le Mac.
enum ICalDate {
    static func parse(_ v: String, timeZone: TimeZone) -> Date? {
        // Le format se CHOISIT d'après la forme : essayés dans l'ordre, le format `…'Z'` acceptait une
        // heure locale sans `Z` et la lisait en UTC (une heure de décalage l'hiver, deux l'été).
        let df: DateFormatter
        switch v.count {
        case 16 where v.hasSuffix("Z"):
            df = Formatteurs.partage.pour("yyyyMMdd'T'HHmmss'Z'", TimeZone(identifier: "UTC")!)
        case 15:
            df = Formatteurs.partage.pour("yyyyMMdd'T'HHmmss", timeZone)
        case 8:
            df = Formatteurs.partage.pour("yyyyMMdd", timeZone)
        default:
            return nil
        }
        return df.date(from: v)
    }

    static func estUTC(_ v: String) -> Bool { v.hasSuffix("Z") }

    /// Formatteurs RÉUTILISÉS, un par (format, fuseau). Pourquoi : un flux iCal porte des milliers de
    /// dates, et un `DateFormatter` neuf par date coûtait ~1,6 s d'ICU par relecture (`sample` du
    /// 06/11). Un formatteur n'est jamais modifié après sa création : la lecture concurrente
    /// (`date(from:)`) est sûre depuis macOS 10.9, seul le dictionnaire est sous verrou.
    final class Formatteurs: @unchecked Sendable {
        static let partage = Formatteurs()

        private let verrou = NSLock()
        private var parCle: [String: DateFormatter] = [:]

        func pour(_ format: String, _ fuseau: TimeZone) -> DateFormatter {
            let cle = format + "|" + fuseau.identifier
            verrou.lock(); defer { verrou.unlock() }
            if let df = parCle[cle] { return df }
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.isLenient = false
            df.dateFormat = format
            df.timeZone = fuseau
            parCle[cle] = df
            return df
        }

        /// Nombre de formatteurs créés (pour les tests : la réutilisation se prouve).
        var nombre: Int { verrou.lock(); defer { verrou.unlock() }; return parCle.count }
    }
}
