import MonitorEngine
import Foundation

// Couche données : un provider par source, isolé, avec dégradation gracieuse.
// Secrets lus via la source de secrets à l'exécution (jamais en clair). Cf AGENTS.md.

public protocol DashboardSource: Sendable {
    associatedtype Output: Sendable
    /// Rafraîchit ; renvoie nil si échec (le dernier snapshot + badge stale gérés en amont).
    func fetch() async -> Output?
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
