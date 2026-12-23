import Foundation
import Observation

// MARK: - Les rendez-vous de l'app Calendrier du Mac : ce qui se décide SANS EventKit (#72, PLAN.md A5)
//
// Le Mac connaît déjà les agendas de la personne (iCloud, Google, Exchange… ajoutés dans Réglages Système › Comptes
// Internet). Les lire par l'app Calendrier évite de lui demander une adresse iCal secrète : c'est le chemin que le système
// propose (03/12). Lecture SEULE.
//
// Ce fichier est PUR : les valeurs (`CalendrierDuMac`, `EvenementDuMac`, `AccesCalendrier`), la porte (`FournisseurCalendrier`)
// et les décisions (`PlanCalendrierMac` : calendriers montrés par défaut, événements → `Appointment` comme l'iCal, fusion et
// dédoublonnage avec l'iCal). Le SEUL fichier qui importe EventKit est `SourceCalendrierMac.swift` ; aucune épreuve ne
// l'appelle (elles passent un fournisseur factice), l'invite réelle ne se prouve que sur le Mac du mur.
//
// Alternatives écartées (stack pre-flight) : CalDAV direct (comptes et mots de passe à demander, ce que le Mac a déjà) ;
// garder l'iCal seul (une adresse secrète à aller chercher dans Google Agenda, l'effort que l'accueil veut éviter).

/// Ce que le Mac permet de lire. L'accès « écriture seule » (macOS 14) ne permet pas de LIRE : il compte comme refusé.
public enum AccesCalendrier: Equatable, Sendable {
    /// Personne n'a encore répondu : le bouton « Autoriser l'accès au calendrier » ouvre l'invite du système.
    case nonDemande
    /// Refusé (ou écriture seule) : seul Réglages Système peut le rouvrir.
    case refuse
    /// Bloqué par un profil de gestion ou le contrôle parental : la personne n'y peut rien ici.
    case restreint
    case accorde
}

/// Un calendrier du Mac, tel que la page des réglages le montre.
public struct CalendrierDuMac: Equatable, Sendable, Identifiable {
    public enum Nature: Equatable, Sendable {
        case ordinaire
        /// Le calendrier des anniversaires des Contacts : exclu par défaut (un anniversaire n'est pas un rendez-vous).
        case anniversaires
        /// Un calendrier de jours fériés : exclu par défaut.
        case joursFeries
    }
    public let id: String
    public let titre: String
    /// Le compte qui le porte (« iCloud », « Google »), pour distinguer deux « Travail ».
    public let compte: String
    public let nature: Nature

    public init(id: String, titre: String, compte: String = "", nature: Nature = .ordinaire) {
        self.id = id; self.titre = titre; self.compte = compte; self.nature = nature
    }
}

/// Un événement lu, avant d'être un rendez-vous du mur. EventKit déplie déjà les récurrences : une valeur par occurrence.
public struct EvenementDuMac: Equatable, Sendable {
    public var titre: String
    public var debut: Date
    public var fin: Date
    public var journeeEntiere: Bool
    public var lieu: String
    public var annule: Bool
    public var calendrier: String

    public init(titre: String, debut: Date, fin: Date, journeeEntiere: Bool = false, lieu: String = "", annule: Bool = false,
                 calendrier: String = "") {
        self.titre = titre; self.debut = debut; self.fin = fin; self.journeeEntiere = journeeEntiere
        self.lieu = lieu; self.annule = annule; self.calendrier = calendrier
    }
}

/// La porte vers le calendrier du Mac. L'app passe `SourceCalendrierMac` (EventKit) ; les épreuves, un factice.
@MainActor
public protocol FournisseurCalendrier: AnyObject {
    /// L'état de l'autorisation, lu sans rien demander (jamais d'invite).
    var acces: AccesCalendrier { get }
    /// Ouvre l'invite du système SI personne n'a répondu ; rend l'état qui suit. Seulement sur un geste de la personne.
    func demanderAcces() async -> AccesCalendrier
    /// Les calendriers d'événements ; vide sans accès.
    func calendriers() async -> [CalendrierDuMac]
    /// Les événements de `debut` à `fin` dans `calendriers` (identifiants). Nil : la lecture n'a pas pu se faire (pas d'accès).
    func evenements(de debut: Date, a fin: Date, calendriers: Set<String>) async -> [EvenementDuMac]?
    /// Appelé quand les calendriers changent dans le système (un événement ajouté, un compte retiré). La suite RELIT au tour
    /// suivant : rien n'est lu dans ce rappel, aucune boucle possible.
    /// UN abonnement par `proprietaire` (L3, revue AVAL #72) : un second appel REMPLACE le premier, et l'abonnement d'un
    /// propriétaire disparu est oublié (référence faible) ; la porte ne retient ni le modèle ni une liste qui grossit.
    func surChangement(pour proprietaire: AnyObject, _ action: @escaping @MainActor () -> Void)
    /// Retire l'abonnement de `proprietaire` (la source n'est plus choisie, le modèle s'en va).
    func retirerAbonnement(de proprietaire: AnyObject)
}

/// Ce que la tuile des rendez-vous sait du calendrier du Mac (pas sa liste : sa SITUATION), pour ses phrases.
public enum EtatCalendrierMur: Equatable, Sendable {
    /// La personne ne l'a pas choisi comme source : rien ne change.
    case nonChoisi
    /// Choisi et autorisé : on le lit (« Je lis ton calendrier… » tant que rien n'est revenu).
    case ouvert
    /// Choisi mais pas autorisé (pas encore demandé, refusé, restreint) : la tuile le dit, jamais « Aucun rendez-vous ».
    case aAutoriser
}

/// Les décisions, pures et testées.
public enum PlanCalendrierMac {
    /// La même fenêtre que l'iCal (`ICalParser.appointments`) : 12 h en arrière (un rendez-vous en cours), 45 jours devant.
    public static let horizon: TimeInterval = 45 * 86_400
    public static let arriere: TimeInterval = 12 * 3600
    /// Le nom de la source dans l'identité d'un rendez-vous (`Appointment.source`), jamais une décision d'affichage.
    public static let source = "Calendrier"

    /// Les mots d'un calendrier de jours fériés (Apple n'expose pas de type à part : c'est un abonnement nommé ainsi). Une
    /// heuristique, donc seulement un DÉFAUT : la personne coche ce qu'elle veut.
    static let motsFeries = ["ferie", "holiday", "feiertag", "festivi", "feriado"]

    /// La nature d'un calendrier d'après ce qu'EventKit en dit.
    static func nature(titre: String, anniversaires: Bool) -> CalendrierDuMac.Nature {
        if anniversaires { return .anniversaires }
        let plie = titre.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
        return motsFeries.contains(where: plie.contains) ? .joursFeries : .ordinaire
    }

    /// Un calendrier est-il montré ? Le choix de la personne d'abord ; sans choix, tous sauf anniversaires et jours fériés.
    static func estMontre(_ c: CalendrierDuMac, choix: [String: Bool]) -> Bool {
        choix[c.id] ?? (c.nature == .ordinaire)
    }

    static func montres(_ calendriers: [CalendrierDuMac], choix: [String: Bool]) -> Set<String> {
        Set(calendriers.filter { estMontre($0, choix: choix) }.map(\.id))
    }

    /// Les événements en rendez-vous du mur, comme l'iCal : annulés écartés, fenêtre [maintenant − 12 h, + 45 j] sur le
    /// début, libellés de jour et d'heure de `EtiquettesRdv`, journée entière sans heure et finie au minuit qui la suit.
    static func rendezVous(_ evenements: [EvenementDuMac], maintenant: Date, calendar: Calendar = .current) -> [Appointment] {
        let etiquettes = EtiquettesRdv(maintenant: maintenant, calendar: calendar)
        let fenetre = maintenant.addingTimeInterval(-arriere)...maintenant.addingTimeInterval(horizon)
        return evenements
            .filter { !$0.annule && fenetre.contains($0.debut) }
            .sorted { $0.debut < $1.debut }
            .map { e in
                // EventKit finit une journée entière à 23:59:59 ; l'iCal, au minuit suivant (DTEND exclusif). Les deux
                // reviennent au minuit qui suit le dernier jour : « terminé » se décide pareil.
                let fin = e.journeeEntiere ? finDeJournee(e.fin, debut: e.debut, calendar: calendar) : e.fin
                return Appointment(start: e.debut, end: fin, day: etiquettes.jour(e.debut),
                                   time: e.journeeEntiere ? "" : etiquettes.heure(e.debut),
                                   title: e.titre, place: e.lieu, source: source, categorie: .perso)
            }
    }

    /// `rendezVous`, joué HORS du fil principal (L4, revue AVAL #72) : filtre, tri et libellés de centaines d'occurrences ne
    /// figent pas le mur ; seul le résultat revient à l'appelant. Nil (lecture impossible) reste nil.
    static func rendezVousHorsDuFilPrincipal(_ evenements: [EvenementDuMac]?, maintenant: Date) async -> [Appointment]? {
        guard let evenements else { return nil }
        return await Task.detached(priority: .utility) { rendezVous(evenements, maintenant: maintenant) }.value
    }

    /// Le minuit qui suit le dernier jour d'une journée entière (au moins le lendemain de son début).
    static func finDeJournee(_ fin: Date, debut: Date, calendar: Calendar) -> Date {
        let dernierJour = calendar.startOfDay(for: max(fin.addingTimeInterval(-1), debut))
        return calendar.date(byAdding: .day, value: 1, to: dernierJour) ?? fin
    }

    /// L'agenda perso du mur : l'iCal et le calendrier du Mac, quand les deux sont actifs, SANS doublon (le même agenda
    /// Google peut arriver par les deux). `Appointment` n'a pas d'UID : même titre (sans casse ni espaces autour) et même
    /// début à la minute = le même rendez-vous ; celui de l'iCal reste. Nil des deux côtés : rien de connu (la liste
    /// affichée est gardée, `AssemblageRdv`).
    static func fusionner(ical: [Appointment]?, mac: [Appointment]?) -> [Appointment]? {
        guard ical != nil || mac != nil else { return nil }
        let premiers = ical ?? []
        let vus = Set(premiers.map(cleDoublon))
        return premiers + (mac ?? []).filter { !vus.contains(cleDoublon($0)) }
    }

    struct CleDoublon: Hashable { let titre: String; let minute: Int }

    static func cleDoublon(_ a: Appointment) -> CleDoublon {
        CleDoublon(titre: a.title.trimmingCharacters(in: .whitespacesAndNewlines)
                     .folding(options: [.caseInsensitive], locale: Locale(identifier: "fr_FR")),
                   minute: Int((a.start.timeIntervalSince1970 / 60).rounded(.down)))
    }

    /// La situation que la tuile dit.
    static func etatMur(choisi: Bool, acces: AccesCalendrier) -> EtatCalendrierMur {
        guard choisi else { return .nonChoisi }
        return acces == .accorde ? .ouvert : .aAutoriser
    }

    /// L'adresse qui ouvre Réglages Système › Confidentialité et sécurité › Calendriers.
    static let adresseConfidentialite = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!
}

/// Le choix de la personne : le calendrier du Mac est-il une source, et quels calendriers sont montrés. Rangé dans les
/// préférences de l'app (`agenda.calendrierMac`, `agenda.calendriers`) : un identifiant de calendrier et un booléen, jamais
/// un événement. Défaut : NON choisi (le mur existant, qui lit l'iCal, ne change pas).
@MainActor
@Observable
public final class ChoixCalendrierMac {
    static let cleActif = "agenda.calendrierMac"
    static let cleCalendriers = "agenda.calendriers"

    /// Celui de l'app. Une épreuve construit le sien sur une suite jetable.
    public static let partage = ChoixCalendrierMac(defaults: .standard)

    @ObservationIgnored private let ud: UserDefaults

    public var actif: Bool { didSet { ud.set(actif, forKey: Self.cleActif) } }
    /// Les cases que la personne a TOUCHÉES (identifiant → montré). Un calendrier absent suit le défaut (`estMontre`).
    public var choix: [String: Bool] { didSet { ud.set(choix, forKey: Self.cleCalendriers) } }

    public init(defaults: UserDefaults) {
        ud = defaults
        actif = defaults.object(forKey: Self.cleActif) as? Bool ?? false
        choix = defaults.dictionary(forKey: Self.cleCalendriers) as? [String: Bool] ?? [:]
    }

    func montrer(_ id: String, _ montre: Bool) { choix[id] = montre }

    /// Ce qui désigne la lecture : un autre choix relit aussitôt (`Relecture`).
    var empreinte: String { choix.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",") }
}
