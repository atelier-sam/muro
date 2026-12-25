import Foundation
import MonitorEngine

// MARK: - Ce qui a le droit de paraître sur une image partagée, masque allumé
//
// Règle principale de « Partager mon mur » : l'état masqué est CONSTRUIT à partir d'un état vide, où l'on ne copie que le
// permis. Jamais l'inverse (copier le vrai puis effacer) : un champ ajouté demain reste vide tant que personne n'a dit
// qu'il pouvait paraître.

enum PartageMasque {
    /// Les seules cartes qui se dessinent avec l'état masqué. Toute autre (unité privée, plugin, unité neuve) sort floue.
    static let widgetsPermis: Set<WidgetRef> = [.natif(.spotify), .natif(.weather), .natif(.rdv), .natif(.services)]

    static func etat(_ d: DisplayState, maintenant: Date = Date(), calendrier: Calendar = .current) -> DisplayState {
        var m = DisplayState.empty
        m.attenteAgenda = false
        m.dayLabel = d.dayLabel
        m.clock = d.clock
        m.now = musique(d.now)
        m.weather = meteo(d.weather)
        m.appointments = rendezVous(maintenant: maintenant, calendrier: calendrier)
        m.services = services
        return m
    }

    /// Titre, artiste, pochette et durée restent ; l'appareil, la source, l'album, la liste et la file disparaissent.
    private static func musique(_ n: NowPlaying) -> NowPlaying {
        // Une source en panne écrit sa phrase d'erreur à la place du titre : elle peut nommer une machine.
        let panne = n.sourceEnPanne
        var m = NowPlaying(title: panne ? "" : n.title, artist: panne ? "" : n.artist, album: "", progress: n.progress,
                           elapsed: n.elapsed, duration: n.duration, isPlaying: !panne && n.isPlaying, device: "")
        m.sourceNom = ""
        m.artURL = panne ? nil : n.artURL
        m.durationSeconds = n.durationSeconds
        m.gestesComplets = n.gestesComplets
        m.gestesPermis = n.gestesPermis
        return m
    }

    /// La vraie météo sous une ville d'exemple.
    private static func meteo(_ w: WeatherInfo) -> WeatherInfo {
        var m = WeatherInfo(icon: w.icon, temp: w.temp, place: w.lieuManquant ? "" : NomsDeDemo.neutres.lieu)
        m.feels = w.feels
        m.hourly = w.hourly
        m.daily = w.daily
        m.lieuManquant = w.lieuManquant
        return m
    }

    /// Deux rendez-vous d'exemple, toujours à venir : un exemple passé ou imminent ferait une alerte.
    private static func rendezVous(maintenant: Date, calendrier: Calendar) -> [Appointment] {
        let heurePleine = calendrier.dateInterval(of: .hour, for: maintenant)?.start ?? maintenant
        let premier = heurePleine.addingTimeInterval(2 * 3600)
        let demain = calendrier.date(byAdding: .day, value: 1, to: calendrier.startOfDay(for: premier)) ?? premier
        let second = demain.addingTimeInterval(12.5 * 3600)
        func exemple(_ debut: Date, _ titre: String) -> Appointment {
            let heure = calendrier.dateComponents([.hour, .minute], from: debut)
            return Appointment(start: debut, end: debut.addingTimeInterval(3600),
                               day: calendrier.isDate(debut, inSameDayAs: maintenant) ? L("Auj.") : L("Demain"),
                               time: String(format: "%02d:%02d", heure.hour ?? 0, heure.minute ?? 0),
                               title: titre, place: "", source: "exemple")
        }
        return [exemple(premier, L("Dentiste")), exemple(second, L("Déjeuner d'équipe"))]
    }

    private static var services: [ServiceItem] {
        let n = NomsDeDemo.neutres
        return [n.serviceEnPanne, n.site, n.caisse, n.notes].map { ServiceItem(name: $0, status: .ok, meta: "OK", log: nil) }
    }
}
