import Foundation
import MonitorEngine

// Ce que la carte météo du mur dit d'un coup d'œil (23/12), sans vue : la phrase qui aide à décider (« pluie vers 20 h ») et
// les quelques heures qui tiennent dans une carte moyenne. Pur, testé (`ResumeMeteoTests`).

enum ResumeMeteo {
    /// Aussi loin que la phrase regarde : la journée en cours, pas demain soir.
    static let portee = 12

    /// La prochaine heure où il tombe quelque chose ; sinon le ressenti ; vide quand on ne sait rien.
    /// L'heure en cours est `hourly[0]` : s'il pleut déjà, la phrase dit quand cela s'arrête.
    static func phrase(_ w: WeatherInfo) -> String {
        guard !w.lieuManquant else { return "" }
        if !w.avis.isEmpty { return w.avis }
        let heures = Array(w.hourly.prefix(portee))
        if let premiere = heures.first, tombe(premiere) {
            guard let fin = heures.first(where: { !tombe($0) }) else { return neige(premiere) ? L("neige pour longtemps") : L("pluie pour longtemps") }
            return neige(premiere) ? L("neige jusque vers \(heure(fin))") : L("pluie jusque vers \(heure(fin))")
        }
        if let prochaine = heures.first(where: tombe) {
            return neige(prochaine) ? L("neige vers \(heure(prochaine))") : L("pluie vers \(heure(prochaine))")
        }
        return w.feels.isEmpty ? "" : L("ressenti \(w.feels)")
    }

    /// `nombre` heures à venir, une sur deux, en partant de la prochaine : cinq colonnes couvrent la demi-journée.
    static func heures(_ w: WeatherInfo, nombre: Int) -> [HourPoint] {
        Array(stride(from: 1, to: w.hourly.count, by: 2).prefix(nombre).map { w.hourly[$0] })
    }

    /// La journée en `nombre` tranches au plus, pour la courbe de la carte ouverte : au-delà, les heures se regroupent. Une
    /// tranche garde l'heure et la température de son début, la pluie et le ciel de son heure la plus arrosée : regrouper
    /// ne doit jamais cacher une averse.
    static func tranches(_ w: WeatherInfo, nombre: Int = 12) -> [HourPoint] {
        let heures = w.hourly
        guard heures.count > nombre, nombre > 0 else { return heures }
        let pas = (heures.count + nombre - 1) / nombre
        return stride(from: 0, to: heures.count, by: pas).map { debut in
            let groupe = heures[debut..<min(debut + pas, heures.count)]
            var tranche = heures[debut]
            if let mouillee = groupe.max(by: { $0.pluie.valeur < $1.pluie.valeur }), mouillee.pluie.valeur > tranche.pluie.valeur {
                tranche.pluie = mouillee.pluie
                tranche.icon = mouillee.icon
            }
            return tranche
        }
    }

    /// Ce que la carte ouverte conseille pour l'heure choisie.
    static func conseil(_ h: HourPoint) -> String {
        if tombe(h) { return neige(h) ? L("Neige probable.") : L("Parapluie conseillé.") }
        return h.pluie.gouttes ? L("Quelques gouttes possibles.") : L("Temps sec.")
    }

    /// L'heure d'un point, écrite pour la personne : « 15 h » en français, « 3 PM » ou « 15:00 » en anglais selon la région.
    static func heure(_ h: HourPoint, langue: Langue = Traduction.langue, locale: Locale = Traduction.locale) -> String {
        guard let n = Int(h.hour.prefix { $0.isNumber }), (0..<24).contains(n) else { return h.hour }
        if langue == .francais { return "\(n)\u{00A0}h" }
        var calendrier = Calendar(identifier: .gregorian)
        calendrier.timeZone = .gmt
        guard let date = calendrier.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: n)) else { return h.hour }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = .gmt
        f.setLocalizedDateFormatFromTemplate("j")
        let texte = f.string(from: date)
        // Une région à 24 heures rend « 15 » tout seul : dans une phrase, on ne sait plus que c'est une heure.
        return texte.allSatisfy(\.isNumber) ? "\(texte):00" : texte
    }

    private static func tombe(_ h: HourPoint) -> Bool { h.pluie.tombe }
    private static func neige(_ h: HourPoint) -> Bool { h.icon.contains("snow") }
}
