import Foundation
import MonitorEngine

// MARK: - Les cas d'exception communs du banc de captures (`--capture-banc <dossier> --cas`)
//
// Pourquoi une liste COMMUNE : chaque widget doit tenir devant les mêmes données difficiles (texte trop long, zéro, six
// chiffres, cinquante éléments, rien de branché, minuit…). Écrites une fois, elles se rejouent à chaque retouche de carte et
// à toutes les tailles d'écran. Tout est inventé : aucune de ces chaînes n'est une donnée réelle.

extension CaptureBanc {
    /// Les cas, dans l'ordre des rubriques : texte, nombre, quantité, état, moment. Clair et sombre sont donnés par le banc.
    @MainActor static var casExceptions: [(nom: String, etat: DisplayState)] {
        let mot = "Anticonstitutionnellementissimement-2042"
        let titre = "Réunion de préparation du déménagement de l'atelier avec le propriétaire, le transporteur et les voisins du dessus"
        let accents = "Été à Noël 🎄 déjà là, שלום עולם, مرحبا"
        let allemand = "Donaudampfschifffahrtsgesellschaft Besprechung"

        func rdv(_ titre: String, jour: String = L("Auj."), heure: String = "09:30", lieu: String = "") -> Appointment {
            Appointment(day: jour, time: heure, title: titre, place: lieu, source: "iCal")
        }
        /// Un rendez-vous daté, `de` minutes après l'instant figé du banc (négatif : déjà commencé).
        func date(_ titre: String, de minutes: Int, duree: Int, lieu: String = "") -> Appointment {
            let debut = Date(timeIntervalSinceReferenceDate: 800_000_000).addingTimeInterval(TimeInterval(minutes * 60))
            let heure = DateFormatter()
            heure.dateFormat = "HH:mm"
            return Appointment(start: debut, end: debut.addingTimeInterval(TimeInterval(duree * 60)), day: L("Auj."),
                               time: heure.string(from: debut), title: titre, place: lieu, source: "iCal")
        }
        func service(_ nom: String, _ statut: ServiceItem.Status = .ok, _ mesure: String = "OK") -> ServiceItem {
            ServiceItem(name: nom, status: statut, meta: mesure, log: nil)
        }
        let figee = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func panne(_ nom: String, depuis: TimeInterval, journal: String? = nil) -> ServiceItem {
            var s = ServiceItem(name: nom, status: .down, meta: "HTTP 502 Bad Gateway", log: journal)
            s.depuis = figee.addingTimeInterval(-depuis)
            return s
        }
        func cas(_ nom: String, _ modifier: (inout DisplayState) -> Void) -> (nom: String, etat: DisplayState) {
            var d = journee
            modifier(&d)
            return (nom, d)
        }
        func texte(_ nom: String, _ t: String) -> (nom: String, etat: DisplayState) {
            cas(nom) { d in
                d.now.title = t
                d.now.artist = t
                d.appointments = [rdv(t, lieu: t), rdv(t, heure: "11:00")]
                d.services = [service(t, .down, L("hors-ligne 2 min")), service(t), service(t, .warn, L("latence ↑"))]
                d.weather.place = t
            }
        }
        func nombre(_ nom: String, temperature: String, valeur: Int, mesure: String, pluie: Int) -> (nom: String, etat: DisplayState) {
            cas(nom) { d in
                d.weather.temp = temperature
                d.weather.feels = temperature
                d.weather.hourly = d.weather.hourly.map { HourPoint(hour: $0.hour, temp: valeur, icon: $0.icon, precip: pluie) }
                d.weather.daily = d.weather.daily.map { DayPoint(day: $0.day, hi: valeur, lo: valeur, icon: $0.icon, precip: pluie) }
                d.services = d.services.map { service($0.name, $0.status, mesure) }
            }
        }
        func quantite(_ n: Int) -> (nom: String, etat: DisplayState) {
            cas("quantite-\(n)") { d in
                d.appointments = (0..<n).map { rdv("Rendez-vous \($0 + 1)", heure: String(format: "%02d:%02d", 8 + $0 % 14, $0 % 60)) }
                d.services = (0..<n).map { service("Service \($0 + 1)", $0 % 7 == 3 ? .down : .ok) }
            }
        }

        return [
            texte("texte-mot", mot),
            texte("texte-long", titre),
            texte("texte-accents", accents),
            texte("texte-allemand", allemand),
            nombre("nombre-zero", temperature: "0°", valeur: 0, mesure: "0 ms", pluie: 0),
            nombre("nombre-negatif", temperature: "-12°", valeur: -12, mesure: "-1", pluie: 100),
            nombre("nombre-grand", temperature: "123456°", valeur: 123_456, mesure: "123456 requêtes/seconde", pluie: 100),
            cas("nombre-absent") { d in
                d.weather.temp = "—"
                d.weather.feels = ""
                d.weather.hourly = []
                d.weather.daily = []
                d.services = d.services.map { service($0.name, $0.status, L("non mesuré")) }
            },
            quantite(0), quantite(1), quantite(4), quantite(5), quantite(50),
            ("chargement", .empty),
            cas("panne") { d in
                d.services = d.services.map { service($0.name, .down, L("hors-ligne 2 min")) }
                d.now.sourceEnPanne = true
                d.now.title = "La source de musique ne répond pas."
                d.now.artist = ""
                d.now.artURL = ""
                d.now.isPlaying = false
            },
            ("pas-branche", etatNeuf),
            cas("droit-refuse") { d in
                d.appointments = []
                d.calendrierMac = .aAutoriser
            },
            cas("moment-minuit") { d in
                d.clock = "23:59"
                d.appointments = [rdv("Dernier train", heure: "23:59"), rdv("Arrivée", jour: L("Demain"), heure: "00:05")]
            },
            cas("moment-journee-entiere") { d in
                d.appointments = [rdv("Congés", heure: ""), rdv("Anniversaire", heure: "")]
            },
            cas("moment-meme-heure") { d in
                d.appointments = [rdv("Appel avec le fournisseur", heure: "10:00"), rdv("Livraison du matériel", heure: "10:00")]
            },
            // La carte Services : ses états à elle (dates posées contre l'instant figé du banc).
            cas("services-pannes") { d in
                d.services = [panne("Passerelle de paiement", depuis: 840, journal: "14:30:12 ECONNREFUSED :8787\n14:30:41 worker pool exhausted"),
                              panne("Sauvegarde", depuis: 7200), panne("Messagerie", depuis: 200_000)]
                    + (1...12).map { service("Service \($0)", .ok, "\(20 + $0 * 7) ms") }
            },
            cas("services-ralenti") { d in
                d.services = [service("Recherche", .warn, "1900 ms ↑"), service("Site", .ok, "120 ms"), service("Caisse"),
                              service("Notes", .ok, "45 ms")]
            },
            cas("services-perime") { d in
                var vieux = service("Sauvegarde", .warn, "non vérifié depuis 12 min")
                vieux.nonVerifie = true
                vieux.vu = figee.addingTimeInterval(-720)
                var jamais = service("Imprimante", .warn, ServiceItem.libelleNonVerifiable)
                jamais.nonVerifie = true
                d.services = [vieux, jamais, service("Site", .ok, "120 ms"), service("Caisse")]
            },
            cas("services-trois") { d in d.services = [service("Site", .ok, "120 ms"), service("Caisse"), service("Notes")] },
            cas("services-douze") { d in d.services = (1...12).map { service("Service \($0)", .ok, "\($0 * 11) ms") } },
            cas("moment-annee-suivante") { d in
                d.dayLabel = "jeudi 31 décembre"
                d.appointments = [rdv("Bilan de l'année", jour: "dim. 3 janv. 2027")]
            },
            // Avec de VRAIES dates, autour de l'instant figé du banc : « en cours » et « dans 25 min » se calculent.
            cas("moment-en-cours") { d in
                d.appointments = [date("Atelier soudure", de: -20, duree: 60), date("Appel fournisseur", de: 150, duree: 30)]
            },
            cas("moment-bientot") { d in
                d.appointments = [date("Dentiste", de: 25, duree: 45, lieu: "Cabinet du centre"), date("Courses", de: 200, duree: 30)]
            },
        ]
    }
}
