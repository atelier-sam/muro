import MonitorEngine
import Foundation

// Parseur iCal (RFC 5545, sous-ensemble) — PUR, testable. Source RDV =
// flux iCal privé Google Calendar (cf AGENTS.md). On extrait les VEVENT.

struct ICalEvent: Sendable, Equatable {
    var summary: String
    var start: Date?
    var end: Date? = nil
    var location: String?
    var allDay: Bool
    var uid: String? = nil
    var rrule: String? = nil
    /// Toutes les lignes EXDATE, chacune pouvant porter plusieurs dates séparées par des virgules.
    var exdates: [Date] = []
    /// Exception d'un récurrent : remplace l'occurrence de même UID à cette date.
    var recurrenceId: Date? = nil
    /// `RECURRENCE-ID;RANGE=THISANDFUTURE` : l'exception vaut aussi pour toutes les occurrences
    /// SUIVANTES (décalage d'heure, titre, lieu, durée, annulation), pas seulement la sienne.
    var etSuivantes: Bool = false
    var cancelled: Bool = false
    /// DTSTART en `Z` : la récurrence suit l'UTC (RFC 5545), pas l'heure murale.
    var startIsUTC: Bool = false
}

enum ICalParser {

    /// Déplie les lignes (continuation = ligne commençant par espace/tab) puis
    /// extrait les VEVENT.
    static func parse(_ ics: String, timeZone: TimeZone = .current) -> [ICalEvent] {
        let lines = unfold(ics)
        var events: [ICalEvent] = []
        var cur: [String: (params: String, value: String)] = [:]
        // EXDATE peut apparaître plusieurs fois : `cur` n'en garderait que la dernière.
        var exdates: [Date] = []
        var inEvent = false
        for line in lines {
            if line == "BEGIN:VEVENT" { inEvent = true; cur = [:]; exdates = []; continue }
            if line == "END:VEVENT" {
                if inEvent { events.append(makeEvent(cur, exdates: exdates, timeZone: timeZone)) }
                inEvent = false; continue
            }
            guard inEvent, let (key, params, value) = splitLine(line) else { continue }
            if key == "EXDATE" {
                exdates += value.split(separator: ",").compactMap { ICalDate.parse(String($0), timeZone: timeZone) }
            } else {
                cur[key] = (params, value)
            }
        }
        return events
    }

    /// Convertit en RDV affichables, triés par début, fenêtre [now-12h, now+horizon].
    /// Chaque RDV porte un libellé de jour (Auj./Demain/"jeu. 4 juin") + l'heure.
    /// Les récurrents compris sont dépliés (une `Appointment` par occurrence) ; une règle non comprise
    /// garde la première date seule. Les exceptions (RECURRENCE-ID) remplacent leur occurrence ; un
    /// événement annulé (STATUS:CANCELLED) n'apparaît pas.
    static func appointments(from ics: String,
                             now: Date,
                             horizon: TimeInterval = 45 * 86_400,
                             calendar: Calendar = .current) -> [Appointment] {
        let etiquettes = EtiquettesRdv(maintenant: now, calendar: calendar)
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let fenetre = now.addingTimeInterval(-12 * 3600)...now.addingTimeInterval(horizon)

        let events = parse(ics, timeZone: calendar.timeZone)
        // Occurrences remplacées par une exception (déplacée ou annulée), par UID.
        var remplacees: [String: [Date]] = [:]
        for e in events { if let uid = e.uid, let r = e.recurrenceId { remplacees[uid, default: []].append(r) } }

        // RANGE=THISANDFUTURE, par UID : chaque occurrence du maître APRÈS l'instant visé prend la forme
        // de la dernière exception de ce genre qui la précède.
        var suivantes: [String: [(rid: Date, ev: ICalEvent)]] = [:]
        for e in events where e.etSuivantes {
            if let uid = e.uid, let r = e.recurrenceId { suivantes[uid, default: []].append((r, e)) }
        }

        /// Même durée que `ev` (DTEND si présent ; journée entière → un jour ; sinon 1 h).
        func rdv(_ ev: ICalEvent, _ d: Date) -> Appointment {
            let fin: Date
            if let end = ev.end, let start = ev.start { fin = d.addingTimeInterval(end.timeIntervalSince(start)) }
            else if ev.allDay { fin = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: d))! }
            else { fin = d.addingTimeInterval(3600) }
            return Appointment(start: d, end: fin, day: etiquettes.jour(d), time: ev.allDay ? "" : etiquettes.heure(d),
                               title: ev.summary, place: ev.location ?? "", source: "iCal", categorie: .perso)
        }

        var sortie: [(Date, Appointment)] = []
        for e in events where !e.cancelled {
            guard let start = e.start else { continue }
            // Occurrences retirées du maître : EXDATE + celles qu'une exception remplace (déplacée ou
            // annulée). Une exception ne s'exclut jamais elle-même.
            let exclues = e.exdates + (e.recurrenceId == nil ? (e.uid.flatMap { remplacees[$0] } ?? []) : [])
            let debuts: [Date]
            if e.recurrenceId == nil, let texte = e.rrule,
               let regle = ICalRecurrence.Regle.parse(texte, timeZone: calendar.timeZone) {
                debuts = ICalRecurrence.occurrences(debut: start, regle: regle, exdates: exclues,
                                                    fenetre: fenetre,
                                                    calendar: e.startIsUTC && !e.allDay ? utc : calendar)
            } else {
                // Règle absente ou non comprise : la date seule, sauf si une exclusion la vise (sinon
                // une exception déplacée s'afficherait DEUX fois : ici et à sa nouvelle date).
                let exclue = exclues.contains { abs($0.timeIntervalSince(start)) < 1 }
                debuts = fenetre.contains(start) && !exclue ? [start] : []
            }
            let regles = e.recurrenceId == nil ? (e.uid.flatMap { suivantes[$0] } ?? []) : []
            for d in debuts {
                if let f = regles.filter({ $0.rid < d }).max(by: { $0.rid < $1.rid }), let fStart = f.ev.start {
                    if f.ev.cancelled { continue }
                    let decale = d.addingTimeInterval(fStart.timeIntervalSince(f.rid))
                    if fenetre.contains(decale) { sortie.append((decale, rdv(f.ev, decale))) }
                } else {
                    sortie.append((d, rdv(e, d)))
                }
            }
        }
        return sortie.sorted { $0.0 < $1.0 }.map(\.1)
    }

    // --- interne ---
}

/// Les libellés d'un rendez-vous (« Auj. », « Demain », « Jeu. 4 Juin » ; « 07:00 »), UNE règle pour l'iCal et le calendrier
/// du Mac (#72, A5) : un même rendez-vous arrivé par les deux se lit pareil.
struct EtiquettesRdv {
    private let calendar: Calendar
    private let aujourdhui: Date
    private let heures: DateFormatter
    private let jours: DateFormatter

    init(maintenant: Date, calendar: Calendar) {
        self.calendar = calendar
        aujourdhui = calendar.startOfDay(for: maintenant)
        heures = DateFormatter(); heures.calendar = calendar; heures.timeZone = calendar.timeZone
        heures.locale = Traduction.locale; heures.dateFormat = "HH:mm"
        jours = DateFormatter(); jours.calendar = calendar; jours.timeZone = calendar.timeZone
        Traduction.regler(jours, motif: "EEE d MMM")
    }

    func jour(_ d: Date) -> String {
        let n = calendar.dateComponents([.day], from: aujourdhui, to: calendar.startOfDay(for: d)).day ?? 0
        switch n { case 0: return L("Auj."); case 1: return L("Demain"); default: return jours.string(from: d).capitalized }
    }

    func heure(_ d: Date) -> String { heures.string(from: d) }
}

extension ICalParser {

    private static func unfold(_ ics: String) -> [String] {
        var out: [String] = []
        for raw in ics.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if let first = raw.first, first == " " || first == "\t" {
                if !out.isEmpty { out[out.count - 1] += String(raw.dropFirst()) }
            } else {
                out.append(raw)
            }
        }
        return out
    }

    /// "KEY;PARAMS:VALUE" → (key, params, value)
    private static func splitLine(_ line: String) -> (String, String, String)? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let lhs = String(line[..<colon])
        let value = String(line[line.index(after: colon)...])
        if let semi = lhs.firstIndex(of: ";") {
            return (String(lhs[..<semi]), String(lhs[lhs.index(after: semi)...]), value)
        }
        return (lhs, "", value)
    }

    private static func makeEvent(_ f: [String: (params: String, value: String)],
                                  exdates: [Date], timeZone: TimeZone) -> ICalEvent {
        let summary = unescape(f["SUMMARY"]?.value ?? L("(sans titre)"))
        let location = f["LOCATION"].map { unescape($0.value) }
        let dt = f["DTSTART"]
        let allDay = (dt?.params.contains("VALUE=DATE") ?? false) || (dt?.value.count == 8)
        return ICalEvent(summary: summary, start: dt.flatMap { ICalDate.parse($0.value, timeZone: timeZone) },
                         end: f["DTEND"].flatMap { ICalDate.parse($0.value, timeZone: timeZone) },
                         location: location, allDay: allDay,
                         uid: f["UID"]?.value,
                         rrule: f["RRULE"]?.value,
                         exdates: exdates,
                         recurrenceId: f["RECURRENCE-ID"].flatMap { ICalDate.parse($0.value, timeZone: timeZone) },
                         etSuivantes: f["RECURRENCE-ID"]?.params.uppercased().contains("RANGE=THISANDFUTURE") ?? false,
                         cancelled: f["STATUS"]?.value.uppercased() == "CANCELLED",
                         startIsUTC: dt.map { ICalDate.estUTC($0.value) } ?? false)
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\,", with: ",")
         .replacingOccurrences(of: "\\;", with: ";")
         .replacingOccurrences(of: "\\n", with: " ")
         .replacingOccurrences(of: "\\\\", with: "\\")
    }
}
