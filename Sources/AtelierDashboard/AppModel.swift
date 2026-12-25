import SwiftUI
import MonitorEngine

// MARK: - Données de présentation (mockées pour l'instant ; remplacées par les
// providers : WatchdogCore / echo / iCal Google + Square / météo).

struct NowPlaying: Sendable, Equatable {
    var title: String; var artist: String; var album: String
    var progress: Double; var elapsed: String; var duration: String
    var isPlaying: Bool
    /// L'appareil qui joue (« Salon »), quand la source le dit : Spotify le donne par l'API Web (`SpotifyWeb.enrich`), les
    /// autres sources non. Vide = inconnu : le libellé nomme alors la source (`LibelleLecture`), jamais un point suivi de rien.
    var device: String
    /// Le nom de la source en service (« Spotify », « Le Mac », le nom du plugin) : le repli du libellé quand `device` est vide.
    var sourceNom = "Spotify"
    var artURL: String? = nil
    var playlist: String? = nil   // contexte joué (API Web)
    var upNext: [String] = []     // file d'attente (API Web)
    var volume: Int = 100         // 0–100 (sound volume Spotify) → slider
    var durationSeconds: Double = 0  // durée brute (s) → seek absolu
    var shuffling = false         // aléatoire actif
    var repeating = false         // répétition active
    var sourceEnPanne = false     // la source choisie ne répond pas : `title` et `artist` portent la phrase (V1 §1.5)
    /// La source choisie passe-t-elle tous les gestes (volume, position, aléatoire, répétition) ? Faux ailleurs que sur
    /// Spotify : le mur ne dessine alors que les quatre gestes communs, jamais un curseur qui ne règle rien. Vrai par
    /// défaut = l'écran d'avant les sources (Spotify) ; `AppModel` le pose à chaque lecture et à chaque changement de source.
    var gestesComplets = true
    /// Les gestes communs que la source prend (V2 §2.4d) : les quatre pour Spotify et « ce qui joue sur le Mac », ceux que
    /// son manifeste déclare pour un plugin. Le mur ne dessine pas un bouton qui ne partirait pas.
    var gestesPermis: Set<CommandeMusique> = Set(CommandeMusique.allCases)

    /// Ce geste partira-t-il ? Lu par chaque bouton de lecture du mur.
    func peut(_ geste: CommandeMusique) -> Bool { gestesComplets || gestesPermis.contains(geste) }
    /// Le bouton lecture/pause de l'instant (pause si ça joue) : dessiné seulement s'il partira.
    var peutBasculer: Bool { peut(isPlaying ? .pause : .lecture) }
    /// Le titre tel qu'il s'écrit sur plusieurs lignes : le tiret de « Conditions - Edit » reste avec le mot qui précède.
    var titreAffiche: String {
        title.replacingOccurrences(of: " - ", with: "\u{00A0}- ").replacingOccurrences(of: " – ", with: "\u{00A0}– ")
    }
}

struct ServiceItem: Sendable, Equatable, Identifiable {
    enum Status: Sendable { case ok, warn, down }
    var id: String { name }
    var name: String; var status: Status; var meta: String; var log: String?
    var critical: Bool = true   // défaut prudent : un service inconnu est traité comme critique
    var container: String? = nil  // nom du conteneur sur le serveur (logs/restart)
    var webURL: String? = nil     // URL à ouvrir
    var depuis: Date? = nil       // début de l'état en cours (panne, lenteur), quand le moteur le dit
    var vu: Date? = nil           // dernière mesure d'un service qui n'est plus vérifié
    var nonVerifie: Bool = false  // mesure trop vieille ou sonde non lancée : jamais un vert
}

/// `package` depuis P2c : une unité d'un module séparé (les rendez-vous de l'atelier) apporte les siens à l'agenda du mur
/// (`SourceRendezVous`).
public struct Appointment: Sendable, Equatable, Identifiable {
    // `start` dans l'identité : deux RDV identiques le même jour ne se confondent pas dans un ForEach.
    public var id: String { "\(source)|\(start.timeIntervalSince1970)|\(title)" }
    var start: Date = .distantPast   // clé de tri (fusion des sources), non affichée
    var end: Date = .distantFuture   // fin du RDV → savoir s'il est « en cours »
    var day: String     // "Auj.", "Demain", "jeu. 4 juin"…
    var time: String     // "07:00" ou "" si journée entière
    var title: String; var place: String
    /// Le nom de la source (« iCal », celui qu'une unité donne aux siens) : il n'entre que dans l'IDENTITÉ (`id`), jamais
    /// dans une décision d'affichage (P3 : plus aucune comparaison de chaîne).
    var source: String
    /// Ce que l'affichage lit (pastille, mot de la carte). APPORTÉE par la source : la fusion (`AppModel.assemblerRdv`)
    /// pose celle de chaque source sur ses rendez-vous.
    var categorie: CategorieRdv

    /// Même signature que l'initialiseur membre à membre qu'il remplace, plus la catégorie (perso par défaut).
    public init(start: Date = .distantPast, end: Date = .distantFuture, day: String, time: String, title: String,
                 place: String, source: String, categorie: CategorieRdv = .perso) {
        self.start = start; self.end = end; self.day = day; self.time = time
        self.title = title; self.place = place; self.source = source; self.categorie = categorie
    }

    /// Le même rendez-vous, rangé dans `c` (la fusion le fait pour chaque source).
    func range(dans c: CategorieRdv) -> Appointment { var a = self; a.categorie = c; return a }

    /// En cours à l'instant `now` (a commencé, pas encore terminé). Un rendez-vous sans heure de début connue (les valeurs
    /// par défaut : un passé et un avenir infinis) n'est JAMAIS « en cours » : sinon chaque rendez-vous sans date le serait.
    func inProgress(_ now: Date) -> Bool { start > .distantPast && start <= now && now < end }
    func ended(_ now: Date) -> Bool { now >= end }
}

/// La catégorie d'un rendez-vous, telle que sa SOURCE la déclare (P3). Avant, l'affichage comparait le nom de la source à
/// « iCal » : tout ce qui n'était pas l'agenda perso était peint « atelier ». Une source dit maintenant ce qu'elle apporte ;
/// le type est ouvert (une unité peut déclarer la sienne, avec son mot et sa couleur).
public struct CategorieRdv: Hashable, Sendable {
    public let id: String
    /// Le mot de la carte plein écran (« atelier », « perso »).
    public let mot: String
    /// Pastille d'accent (terracotta) ; sinon la mousse de l'agenda perso.
    public let accent: Bool

    public init(id: String, mot: String, accent: Bool) { self.id = id; self.mot = mot; self.accent = accent }

    /// L'agenda perso que le cœur lit lui-même (flux iCal).
    public static var perso: CategorieRdv { CategorieRdv(id: "perso", mot: L("perso"), accent: false) }
    /// Le travail : les rendez-vous qu'une unité de l'atelier apporte (les réservations de la boutique).
    public static var atelier: CategorieRdv { CategorieRdv(id: "atelier", mot: L("atelier"), accent: true) }
}

public struct WeatherInfo: Sendable, Equatable {
    var icon: String; var temp: String; var place: String
    var feels: String                   // ressenti ("apparent_temperature")
    var hourly: [HourPoint]             // ~24 h à venir
    var daily: [DayPoint]               // 7 jours
    /// Aucun lieu n'est choisi (P3) : la pastille, la tuile et la carte le DISENT, jamais une météo inventée.
    var lieuManquant: Bool
    /// Ce relevé date (« Météo de ce matin, 07:12 ») ou manque (« Pas de réponse ») : dit à la place de la phrase du jour.
    var avis: String

    public init(icon: String, temp: String, place: String, feels: String = "", hourly: [HourPoint] = [], daily: [DayPoint] = [],
                lieuManquant: Bool = false, avis: String = "") {
        self.icon = icon; self.temp = temp; self.place = place; self.feels = feels; self.hourly = hourly; self.daily = daily
        self.lieuManquant = lieuManquant; self.avis = avis
    }

    /// La météo d'une installation sans lieu (une build publique au premier lancement).
    static let sansLieu = WeatherInfo(icon: "mappin.slash", temp: "—", place: "", lieuManquant: true)
    /// Ce que disent la tuile et la carte quand aucun lieu n'est choisi.
    static let phraseSansLieu = L("Choisis un lieu dans les Réglages.")
}

public struct HourPoint: Sendable, Equatable, Identifiable {
    /// L'instant quand il est connu : au changement d'heure, deux colonnes de la même journée s'appellent « 2h ».
    public var id: String { instant.map { String($0.timeIntervalSince1970) } ?? hour }
    var hour: String        // "14h"
    var temp: Int
    var icon: String
    var pluie: Pluie
    var instant: Date?

    public init(hour: String, temp: Int, icon: String, pluie: Pluie, instant: Date? = nil) {
        self.hour = hour; self.temp = temp; self.icon = icon; self.pluie = pluie; self.instant = instant
    }
    /// `precip` : une probabilité, en %.
    public init(hour: String, temp: Int, icon: String, precip: Int) {
        self.init(hour: hour, temp: temp, icon: icon, pluie: .probabilite(precip))
    }
}

public struct DayPoint: Sendable, Equatable, Identifiable {
    public var id: String { day }
    var day: String         // "lun."
    var hi: Int; var lo: Int
    var icon: String
    var pluie: Pluie

    public init(day: String, hi: Int, lo: Int, icon: String, pluie: Pluie) {
        self.day = day; self.hi = hi; self.lo = lo; self.icon = icon; self.pluie = pluie
    }
    /// `precip` : une probabilité, en %.
    public init(day: String, hi: Int, lo: Int, icon: String, precip: Int) {
        self.init(day: day, hi: hi, lo: lo, icon: icon, pluie: .probabilite(precip))
    }
}

public struct DisplayState: Sendable, Equatable {
    var now: NowPlaying
    var services: [ServiceItem]
    var appointments: [Appointment]
    var weather: WeatherInfo
    var dayLabel: String
    var clock: String
    /// Les instantanés des unités, rangés par TYPE (P1c) : chacune déclare le sien et son accesseur dans ses fichiers
    /// (`DisplayState.sales`, `.agents`, l'accesseur du serveur), jamais un champ du cœur.
    public var unites = EtatsDesUnites()
    /// L'agenda n'a pas encore été lu (aucune source configurée tentée) : `appointments.isEmpty` ne dit pas « pas encore
    /// lu », il dit aussi « relevé raté » ou « vraiment vide ». Posé par `AppModel.assemblerRdv`, lu par la tuile et la carte
    /// pour dire « Chargement… ». Faux par défaut : seul `.empty` (le lancement) commence en attente, un état construit à la
    /// main (aperçu, banc) est déjà relevé. (L'attente de la caisse est dans SON instantané depuis P1d.)
    var attenteAgenda = false
    /// Le connecteur RETIRÉ dont les rendez-vous ont besoin (l'agenda perso, ou celui qu'une unité déclare) : dit à la place
    /// de « Aucun rendez-vous ». `nil` = rien de retiré.
    var retraitAgenda: IdConnecteur? = nil
    /// AUCUNE source de rendez-vous configurée (ni l'agenda perso, ni une unité qui en apporte : `EtatAgenda.absent`). La
    /// tuile dit alors comment brancher un agenda, plutôt que « Aucun rendez-vous à venir. » qui laisserait croire à un
    /// agenda vide (P4b : une installation neuve du produit public n'a aucun agenda). Faux par défaut : un état construit à la
    /// main (aperçu, banc) a son agenda.
    var sansAgenda = false
    /// La tuile dit « Aucun agenda branché. » et comment le brancher : sans source, et sans connecteur RETIRÉ (celui-là a sa
    /// propre phrase, « … · Reconnecter »). Une règle, lue par la tuile ET par la hauteur que la grille lui laisse.
    var agendaABrancher: Bool { sansAgenda && retraitAgenda == nil }
    /// Le calendrier du Mac comme source (#72, A5) : non choisi (rien ne change), lu, ou à autoriser. La tuile en tire ses
    /// phrases (« Je lis ton calendrier… », « Calendrier du Mac non autorisé. »), jamais « Aucun rendez-vous » à sa place.
    var calendrierMac: EtatCalendrierMur = .nonChoisi
    /// Les sources RETIRÉES par la personne (R2, re-revue Codex #72) : widget → nombre de retraits. Le mur lève aussitôt une alerte
    /// tenue de ce widget quand ce nombre change (`ModeleDispositionMur.battre`) ; la tenue de 60 s ne vaut que pour une donnée
    /// qui disparaît d'elle-même (un rendez-vous passé, un service revenu).
    var retraitsDeSource: [WidgetRef: Int] = [:]
    /// AUCUN service à surveiller : le `services.yaml` du produit est absent ou n'en déclare aucun, et le moteur n'en rapporte
    /// aucun. La tuile dit alors comment en ajouter, plutôt qu'un « Connexion aux services… » qui ne finirait jamais (P4b).
    /// Posé par `AppModel` (`ServicesAConfigurer`). Faux par défaut.
    var servicesAConfigurer = false
    /// AUCUN compte Spotify branché (ni la connexion de l'application, ni un jeton de rafraîchissement, ou le connecteur
    /// retiré) alors que la source montrée est Spotify. Connu dès le premier relevé (`AppModel.refresh`), sans réseau. Faux par
    /// défaut : un état construit à la main (aperçu, banc, captures de l'atelier) a son compte.
    var sansCompteMusique = false
    /// La tuile musique dit « Spotify n'est pas branché. » et comment le brancher, sans lecteur ni boutons (P4b) : sans compte
    /// ET rien à montrer. Une lecture réelle (le Mac qui joue, l'application Spotify ouverte) reste montrée : c'est une donnée.
    var musiqueABrancher: Bool { sansCompteMusique && !EtatLecture(now).titre && !now.isPlaying && !now.sourceEnPanne }

    var servicesOK: Int { services.filter { $0.status == .ok || $0.status == .warn }.count }
    var servicesTotal: Int { services.count }
    var warnCount: Int { services.filter { $0.status == .warn }.count }
    var hasWarn: Bool { warnCount > 0 }
    var incident: ServiceItem? { services.first { $0.status == .down } }
    /// Incident CRITIQUE uniquement (un conteneur non-critique down ne doit pas
    /// bloquer le mode Ambient ni forcer le Dashboard).
    var criticalIncident: ServiceItem? { services.first { $0.status == .down && $0.critical } }

    /// Le mur de démonstration (aperçus, captures, scénarios des Réglages). Ses noms de services et son lieu sont ceux du
    /// PRODUIT (`DemoDuProduit`, P4) : l'atelier garde les siens (ses captures ne changent pas d'un pixel), le produit public
    /// montre des noms neutres.
    static let mock = demo(ProduitDashboard.nomsDeDemoDuProduit ?? .neutres)

    static func demo(_ noms: NomsDeDemo) -> DisplayState {
        DisplayState(
            now: .init(title: "Midnight City", artist: "M83", album: "Hurry Up, We're Dreaming",
                       progress: 0.44, elapsed: "1:48", duration: "4:03", isPlaying: true, device: "MacBook"),
            services: [
                .init(name: noms.serviceEnPanne, status: .down, meta: L("hors-ligne 2 min"),
                      log: "14:30:12 ECONNREFUSED :8787\n14:30:41 worker pool exhausted"),
                .init(name: noms.site, status: .ok, meta: "120 ms", log: nil),
                .init(name: noms.caisse, status: .ok, meta: "OK", log: nil),
                .init(name: noms.notes, status: .warn, meta: L("latence ↑"), log: nil),
            ],
            appointments: noms.rendezVous.map {
                Appointment(day: $0.jour, time: $0.heure, title: $0.titre, place: $0.lieu, source: "iCal")
            },
            weather: .init(icon: "sun.max.fill", temp: "14°", place: noms.lieu),
            // Un mercredi : les prévisions de démonstration commencent le jeudi.
            dayLabel: L("mercredi 3 juin"),
            clock: "14:32")
    }

    /// État NEUTRE au démarrage (aucune fausse info) → l'UI affiche des placeholders
    /// jusqu'au 1er chargement réel. Le mock est réservé aux previews/snapshots.
    static let empty = DisplayState(
        now: .init(title: "", artist: "", album: "", progress: 0, elapsed: "0:00", duration: "0:00",
                   isPlaying: false, device: ""),
        services: [], appointments: [],
        weather: .init(icon: "ellipsis", temp: "—", place: ""),
        dayLabel: "", clock: "",
        attenteAgenda: true)
}

// MARK: - Les noms du mur de démonstration, propres au produit (P4)

/// Les noms que le mur de démonstration montre : quatre services, un lieu et les rendez-vous. Le PRODUIT les choisit
/// (`DemoDuProduit`) ; sans déclaration, `neutres`. Le reste de la démo (morceau, heure) est commun.
///
/// Les rendez-vous de démonstration sont au produit depuis P4b (01/12) : ceux de l'atelier (un client, une réparation, « à
/// l'atelier ») étaient écrits dans le cœur, donc dans le binaire public et sur sa capture. Le produit public en a deux,
/// inventés et traduits (23/12 : un agenda vide ne montrait rien de la carte), et la garde des fuites (`demo-atelier`)
/// rougit si un libellé de l'atelier revient dans le cœur.
public struct NomsDeDemo: Sendable, Equatable {
    public let serviceEnPanne: String
    public let site: String
    public let caisse: String
    public let notes: String
    public let lieu: String
    /// Les rendez-vous du mur de démonstration, dans l'ordre de la tuile.
    public let rendezVous: [RdvDeDemo]
    /// Le rendez-vous « dans 18 minutes » du scénario `rdv-imminent` ; nil = le produit n'a pas ce scénario (l'aperçu des
    /// Réglages ne le propose pas : un titre « Rendez-vous dans 18 minutes » sur un mur sans rendez-vous mentirait).
    public let rendezVousImminent: RdvDeDemo?

    public init(serviceEnPanne: String, site: String, caisse: String, notes: String, lieu: String,
                 rendezVous: [RdvDeDemo] = [], rendezVousImminent: RdvDeDemo? = nil) {
        self.serviceEnPanne = serviceEnPanne; self.site = site; self.caisse = caisse; self.notes = notes; self.lieu = lieu
        self.rendezVous = rendezVous; self.rendezVousImminent = rendezVousImminent
    }

    /// La démo d'un produit qui n'a rien déclaré (le produit public) : des noms qui ne sont à personne, dans la langue de l'app.
    public static var neutres: NomsDeDemo {
        NomsDeDemo(serviceEnPanne: "api", site: "example.com", caisse: "Blog", notes: "Notes", lieu: "Lyon",
                   rendezVous: [RdvDeDemo(jour: L("Auj."), heure: "16:00", titre: L("Dentiste"), lieu: ""),
                                RdvDeDemo(jour: L("Demain"), heure: "12:30", titre: L("Déjeuner d'équipe"), lieu: "")])
    }
}

/// Un rendez-vous du mur de démonstration : ce que la tuile en montre.
public struct RdvDeDemo: Sendable, Equatable {
    public let jour: String
    public let heure: String
    public let titre: String
    public let lieu: String

    public init(jour: String, heure: String, titre: String, lieu: String) {
        self.jour = jour; self.heure = heure; self.titre = titre; self.lieu = lieu
    }
}

/// Ce qu'un produit déclare pour son mur de démonstration. Même branchement que `ListeDesUnites`.
public protocol DemoDuProduit {
    static var nomsDeDemo: NomsDeDemo { get }
}

extension ProduitDashboard {
    /// Les noms de démo du produit, nil = aucun (un autre nom que l'exigence du protocole, déclarée sur ce même type).
    static var nomsDeDemoDuProduit: NomsDeDemo? {
        ((ProduitDashboard.self as Any.Type) as? any DemoDuProduit.Type)?.nomsDeDemo
    }
}

// MARK: - Modèle d'app (état observable, MainActor)

@MainActor
@Observable
final class AppModel {
    var mode: DashboardMode = .briefing
    var theme: Theme = .day
    var display: DisplayState = .empty
    /// false jusqu'au 1er chargement réel → les widgets montrent un placeholder.
    var loaded = false
    /// Santé du FLUX de surveillance (≠ santé des services). Sert à DIRE la vérité au
    /// lieu de peindre du vert périmé, et à NE PAS spammer pendant une perte réseau.
    var feedStale = false       // state.json plus écrit → watchdog hors-ligne
    var feedAgeSeconds: TimeInterval = 0
    /// État de la DERNIÈRE lecture de l'agenda (iCal + Square). Le résumé du réveil s'y fie, pas à
    /// `loaded` : celui-ci attend aussi le serveur, le SSH et les ventes (jusqu'à 24 s sur un serveur
    /// lent), et un agenda illisible ne doit jamais devenir « Aucun rendez-vous aujourd'hui. ».
    var agenda: EtatAgenda = .attente
    /// La réconciliation des services avec le serveur a eu lieu au moins une fois (joint OU injoignable).
    /// Avant, `display.services` est le verdict BRUT du watchdog, avec ses faux « docker missing ».
    var servicesConfirmes = false
    /// La météo a été tentée une fois (réussie ou non) : le résumé du réveil coche sa ligne d'attente.
    var meteoTentee = false
    /// Pour le résumé du réveil : nil = pas encore tentée, true = lue, false = ratée.
    var meteoLue: Bool? { meteoTentee ? (display.weather.temp != "—" && !display.weather.temp.isEmpty) : nil }
    var monitorBlind = false    // réseau du Mac coupé → « surveillance en pause » (1 message, pas 50)
    var macAsleep = false
    var probeFault = false      // le Mac n'a pas pu lancer des sondes (flux réseau épuisés)
    var probesSuspect = false   // presque tout échoue mais le serveur tourne
    var probeFaultRelaunch: RaisonDeRelance? = nil   // écrit par le moteur ; nil = aucune promesse de relance
    // La carte plein cadre n'est plus ici : `Presentation` (Model/Presentation/) porte l'intention, ce qui est monté et
    // la phase de la transition. Ce modèle change dix fois par seconde ; la carte ne doit pas en dépendre.

    /// Aucun incident CRITIQUE → l'ambient est légitime (un conteneur mineur down
    /// n'empêche plus de voir Ambient quand la musique joue ; une erreur critique
    /// force le Dashboard et n'est donc jamais masquée).
    // « Tout va bien » n'est légitime QUE si la surveillance est fiable : pas d'incident
    // critique ET le watchdog écrit ET il n'est pas aveugle (réseau coupé). Sinon on ne
    // prétend pas que tout va bien (on bascule sur le Dashboard + bannière, pas l'Ambient).
    var allClear: Bool { display.criticalIncident == nil && !feedStale && !monitorBlind && !fluxNonFiable }

    /// Les verdicts du flux ne sont pas fiables (défaut de sonde ou sondes suspectes) : « tout va bien »
    /// serait aussi faux que « tout est en panne » — on ne peint ni l'un ni l'autre.
    var fluxNonFiable: Bool { probeFault || probesSuspect }

    /// Pourquoi les états des services ne sont pas fiables (nil = flux sain) : la table `BandeauFlux`, posée sur les champs de
    /// ce modèle. La carte Services en tire sa phrase (la pastille de l'en-tête du Dashboard, elle, la tire des mêmes champs
    /// que lui passe `PagedDashboard`) : même table, mêmes entrées, jamais deux lectures.
    var bandeauFlux: BandeauFlux? {
        BandeauFlux.pour(aveugle: monitorBlind, defautDeSonde: probeFault, sondesSuspectes: probesSuspect,
                         perime: feedStale, ageSeconds: feedAgeSeconds, relance: probeFaultRelaunch)
    }

    /// Un incident peut-il être NOTIFIÉ ? Non quand le watchdog est aveugle, hors-ligne, ou que ses sondes
    /// sont suspectes : toute la flotte « tombe » alors, ce n'est pas un incident par service.
    ///
    /// Un DÉFAUT de sonde ne coupe PAS les notifications : il ne touche que les services dont la sonde n'a
    /// pas pu être lancée (le moteur les nomme, ils sont déjà ambre « non vérifiable » et ne font donc pas
    /// d'incident). Un vrai « en panne » d'un autre service reste un incident, notifié. Couper tout dès
    /// qu'UNE sonde était en défaut masquait un vrai 503 (revue Codex, 04/11).
    var incidentsNotifiables: Bool { !monitorBlind && !feedStale && !probesSuspect }

    /// Couleurs dominantes de la pochette (fond dynamique ambient) + pochette SOMBRE ?
    /// (→ fond sombre + encre claire ; claire → fond clair + encre sombre).
    var coverColors: [Color] = []
    var coverDark: Bool = true
    @ObservationIgnored private var lastColorURL: String?

    // MARK: - Providers live (repli sur le mock si indisponible)

    /// Capture audio du process Spotify → niveaux temps réel pour le glow réactif.
    @ObservationIgnored let audioTap = AudioTap()

    // Le serveur domestique (stats, historique CPU, cache des conteneurs) est l'état de SON unité (`ModeleDUnite`, P1c) :
    // `refresh` relève les modèles enregistrés, la réconciliation lit ce qu'ils connaissent (`conteneursConnus`).
    /// Services BRUTS du watchdog (avant réconciliation) → on réconcilie toujours
    /// depuis le brut avec le cache courant, sans jamais afficher le brut.
    @ObservationIgnored private var rawServices: [ServiceItem] = []

    /// Ce que l'écran affiche : les services bruts réconciliés avec le serveur, PUIS marqués « non vérifiables »
    /// si les sondes sont suspectes. Dans cet ordre : le cache du serveur ne doit pas ressusciter en vert un
    /// service que le flux dit invérifiable, et la marque ne doit pas être défaite par lui.
    ///
    /// Les services en DÉFAUT de sonde sont déjà marqués à la lecture (`ServicesParser.parse`, d'après
    /// `probe_fault_ids`) : ils sont ambre, donc la réconciliation avec le serveur (qui ne regarde que les `.down`)
    /// n'y touche pas.
    private func reconciled(_ services: [ServiceItem]) -> [ServiceItem] {
        Self.marquerNonVerifiables(reconciliationServeur(services), sondesSuspectes: probesSuspect)
    }

    /// Modifie `display` SANS la republier quand rien n'a changé. `@Observable` notifie à CHAQUE écriture en place
    /// (`display.clock = …` passe par `_modify`, qui n'a aucun garde d'égalité), même d'une valeur identique : chaque
    /// tick de 3 s ou de 10 s réveillait alors tout le mur (≈ 900 mises à jour de SwiftUI, ~100 ms de processeur) pour
    /// rien. Ici la modification se joue sur une copie et ne s'écrit que si la copie diffère (`DisplayState` est
    /// `Equatable`). Toute écriture périodique de `display` passe par là, jamais en place.
    func publier(_ modification: (inout DisplayState) -> Void) {
        var copie = display
        modification(&copie)
        if copie != display { display = copie }
    }

    /// Note ce qui ne marche pas, pour le rapport de Réglages › Aide.
    func noterPannes() {
        let pannes = ReleveDesPannes.relever(
            musique: etatMusique.sante(de: sourceMusique),
            meteoRatee: lieuMeteo != nil && relectureMeteo.derniereTentative != nil && !relectureMeteo.derniereReussie,
            calendrier: etatCalendrier, agenda: agenda)
        if pannesDuMur.liste != pannes { pannesDuMur.liste = pannes }
    }

    /// Republie les services réconciliés avec ce que le flux et le cache du serveur disent maintenant.
    private func publierServices() {
        let reconcilies = reconciled(rawServices)
        publier { $0.services = reconcilies }
    }

    /// Adopte une lecture du flux : drapeaux, raison de relance, services bruts, puis affichage réconcilié.
    /// Isolée de `refresh()` (qui fait du réseau) pour que le passage « fichier → écran » se teste.
    func adopter(_ feed: FeedHealth) {
        rawServices = feed.items
        feedStale = feed.stale
        feedAgeSeconds = feed.ageSeconds
        monitorBlind = feed.monitorBlind
        macAsleep = feed.macAsleep
        probeFault = feed.probeFault
        probesSuspect = feed.probesSuspect
        probeFaultRelaunch = feed.probeFaultRelaunch
        publierServices()
    }

    /// Libellé d'un service dont le verdict « en panne » ne peut pas être cru.
    static var libelleNonVerifiable: String { ServiceItem.libelleNonVerifiable }

    /// Quand les sondes sont SUSPECTES (presque tout échoue alors que le serveur tourne : gel corrélé, panne
    /// massive étouffée), un service « en panne » n'est PAS en panne démontrée. Il passe en ambre « non
    /// vérifiable » — ni rouge (fausse panne), ni vert (faux « tout va bien »). Le dernier verdict reste
    /// lisible dans le détail. Pur : testé.
    ///
    /// Ce remappage est GLOBAL, donc réservé au cas où l'on ne sait pas lesquelles des sondes sont en cause.
    /// Un défaut de sonde, lui, désigne ses services (`probe_fault_ids`) et ne passe PAS par ici : un vrai
    /// « en panne » à côté reste rouge.
    static func marquerNonVerifiables(_ services: [ServiceItem], sondesSuspectes: Bool) -> [ServiceItem] {
        guard sondesSuspectes else { return services }
        return services.map { $0.status == .down ? $0.marqueNonVerifiable() : $0 }
    }

    /// Sources lentes relues à LEUR rythme (cf `Relecture`), pas à chaque tick de 10 s : la dernière
    /// valeur lue est gardée, le tri et le retrait des RDV terminés se refont à chaque tick.
    /// Interne (pas `private`) depuis A5 : l'épreuve du doublon iCal / calendrier du Mac y pose une liste iCal sans réseau.
    @ObservationIgnored var rdvAgenda: [Appointment] = []
    // Internes (pas `private`) : le test de l'état « pas encore lu » joue ces relevés sans réseau.
    @ObservationIgnored var relectureAgenda = Relecture.agenda
    /// L'agenda perso a son secret (posé à chaque tick, lu par `assemblerRdv`).
    @ObservationIgnored var agendaConfigure = false
    // Le calendrier du Mac (#72, A5), une seconde source de l'agenda perso, fusionnée avec l'iCal sans doublon.
    /// Le choix de la personne (source oui / non, calendriers montrés) ; une épreuve y met le sien.
    @ObservationIgnored var choixCalendrier: ChoixCalendrierMac = .partage
    /// La porte vers EventKit ; nil = `SourceCalendrierMac.partage`, branchée seulement quand la source est choisie. Une
    /// épreuve y met un factice (jamais EventKit dans un test).
    @ObservationIgnored var fournisseurCalendrier: (any FournisseurCalendrier)?
    @ObservationIgnored private var rdvCalendrier: [Appointment] = []
    @ObservationIgnored var relectureCalendrier = Relecture.agenda
    /// La situation du calendrier (posée à chaque tick) : choisi ⇒ il compte parmi les sources de `EtatAgenda`.
    @ObservationIgnored var etatCalendrier: EtatCalendrierMur = .nonChoisi
    /// Compte les changements signalés par le système (`EKEventStoreChanged`) : il entre dans la clé de relecture, la
    /// liste est relue au tour suivant.
    @ObservationIgnored private var changementsCalendrier = 0
    /// La porte à laquelle CE modèle est abonné (L3) : une seule, retirée quand la source n'est plus choisie.
    @ObservationIgnored private var ecouteCalendrier: (any FournisseurCalendrier)?
    /// L'interrupteur « Calendrier du Mac » est suivi (H2) : décoché, ses rendez-vous partent sans attendre le relevé.
    @ObservationIgnored private var choixCalendrierSuivi: ChoixCalendrierMac?
    @ObservationIgnored private var relectureMeteo = Relecture.meteo(periode: ProduitDashboard.meteo.periode)
    /// Où le relevé des pannes est posé ; une épreuve y met le sien.
    @ObservationIgnored var pannesDuMur: PannesDuMur = .partage
    /// Sources lentes dont une lecture est en vol (jamais deux lectures d'une même source).
    @ObservationIgnored private var sourcesEnCours: Set<SourceLente> = []
    private enum SourceLente: Hashable { case meteo, agenda, calendrier }
    /// Les modèles des unités que la boucle relève (P1c/P1d) : ceux du registre ; une épreuve y met les siens (un modèle de
    /// rendez-vous sans réseau). Le cœur ne sait pas de quoi ils sont faits.
    @ObservationIgnored var modelesDesUnites: [any ModeleDUnite] = RegistreUnites.modeles

    /// Réconcilie les faux « docker missing » du watchdog avec l'état réel du serveur
    /// (cache conteneurs). Le serveur fait foi pour les checks DOCKER ; les checks
    /// http/tcp (services Mac-side) ne sont PAS touchés ; un conteneur réellement
    /// arrêté reste un incident. Synchrone (pas d'await) → utilisable avant réseau.
    private func reconciliationServeur(_ services: [ServiceItem]) -> [ServiceItem] {
        // On ne « corrige » un down via le cache conteneurs QUE si le serveur est joignable
        // CE cycle (vérité fraîche). Sinon (serveur down ou saturé à 100% CPU), le cache
        // est PÉRIMÉ — il dirait « RUNNING » alors que tout est mort → il masquerait la
        // panne (« tout va bien » faux). Dans ce cas on laisse le verdict BRUT du watchdog. C'est l'unité qui le sait
        // (`ModeleDUnite.conteneursConnus` : nil quand elle n'est pas joignable ou n'a rien en cache).
        guard let lastContainers = RegistreUnites.conteneursConnus else { return services }
        let introuvable = RegistreUnites.phraseConteneurIntrouvable
        return services.map { s in
            guard s.status == .down else { return s }
            let dockerCheck = s.meta.localizedCaseInsensitiveContains("docker")
                || s.meta.localizedCaseInsensitiveContains("missing")
                || (s.log?.localizedCaseInsensitiveContains("docker") ?? false)
            guard dockerCheck else { return s }
            var x = s
            if let state = lastContainers[s.name] {
                if state == "RUNNING" { x.status = .ok; x.meta = "OK"; x.log = nil }
                else { x.meta = L("conteneur \(state.lowercased())") }   // EXITED… → reste down, dit l'état
            } else {
                // Clé ABSENTE du cache du serveur : on ne BLANCHIT JAMAIS (ça masquerait un
                // vrai down dont le conteneur a disparu). On garde le down brut + on dit
                // pourquoi c'est incertain (nom non matché par l'unité qui connaît les conteneurs : sa phrase).
                x.meta = s.meta.isEmpty ? introuvable : s.meta
            }
            return x
        }
    }

    /// Paroles synchronisées du morceau courant + ancre de position pour la synchro.
    var lyrics: Lyrics? = nil
    /// Vrai pendant la recherche des paroles d'un nouveau morceau quand l'ANCIEN en avait : l'ambient garde alors la
    /// disposition des paroles au lieu de repasser au lecteur pour revenir une seconde plus tard (24/11 : « entre le
    /// titre avec des paroles et le poster de l'image, ça saute »). Borné à `attenteParolesMax` : une recherche qui traîne
    /// rend la main au lecteur, elle ne fige pas l'écran sur une colonne vide.
    var parolesEnAttente = false
    static let attenteParolesMax: Duration = .seconds(3)
    /// La recherche de paroles : `LyricsClient`, inchangé, branché sur la source en service. Une porte pour les tests,
    /// qui n'ont pas à joindre GitHub ni lrclib et vérifient ce qu'on lui passe (l'id Spotify, vide hors Spotify).
    @ObservationIgnored var chercherParoles: @Sendable (_ idSpotify: String, _ artiste: String, _ titre: String,
                                                         _ album: String, _ duree: Double) async -> Lyrics? = {
        await AppModel.clientParoles.fetch(trackID: $0, artist: $1, title: $2, album: $3, duration: $4)
    }
    /// La personne vient de dire oui aux paroles : on les cherche sans attendre le prochain relevé, et leur place reste ouverte le
    /// temps de la recherche, sinon la page passerait au lecteur puis reviendrait.
    func chercherLesParolesMaintenant() {
        parolesToutJusteVoulues = true
        parolesEnAttente = true
        Task {
            await refreshNowPlaying()
            try? await Task.sleep(for: Self.attenteParolesMax)
            if lyrics == nil { parolesEnAttente = false }
        }
    }
    @ObservationIgnored private var parolesToutJusteVoulues = false
    private static let clientParoles = LyricsClient()
    /// Le réglage « Chercher les paroles », relu à chaque lecture ; le couper efface aussitôt celles du morceau en cours.
    @ObservationIgnored var parolesPermises: () -> Bool = { SettingsStore.parolesPermises() }
    @ObservationIgnored private var parolesPermisesAvant = true
    /// Le geste Spotify complet (volume, position, aléatoire…) : une porte pour les tests, qui ne lancent jamais osascript.
    @ObservationIgnored var commandeSpotify: @Sendable (SpotifyAction) async -> Bool = { await LocalSpotify.command($0) }
    @ObservationIgnored private var lyricsTrackID = ""
    /// Ce que « Depuis · À suivre » montre, avec la clé du morceau POUR LEQUEL c'est lu (`PlanAVenir`).
    @ObservationIgnored private var aVenirLu: PlanAVenir.Affiche?
    /// La clé du morceau dont la relecture est en vol : une seconde demande pour le même morceau ne la double pas.
    @ObservationIgnored private var relectureAVenirPour: String?
    /// La relecture de la playlist, de la file et de l'appareil, dans un produit qui parle à la plateforme de Spotify. Une porte
    /// pour les tests : ils ne joignent ni le réseau ni le gestionnaire de secrets, et rendent ce qu'ils posent.
    @ObservationIgnored var lireAVenir: @Sendable () async -> PlanAVenir.Lecture? = { await ProduitDashboard.spotify?.lireAVenir() }
    /// Le nom du plugin en service, lu de son manifeste à chaque relevé : le repli du libellé quand il n'a pas d'appareil.
    @ObservationIgnored private var nomPluginConnu: String?
    @ObservationIgnored private var anchorPos = 0.0
    @ObservationIgnored private var anchorAt = Date.distantPast

    /// Position de lecture extrapolée (s) — lue à 30 fps par la vue paroles.
    func livePosition() -> Double {
        display.now.isPlaying ? anchorPos + Date().timeIntervalSince(anchorAt) : anchorPos
    }

    /// Le lieu de la météo (Réglages › Plugins › Météo › Lieu), posé par la boucle du mur depuis les réglages
    /// (`choisirLieuMeteo`). nil = aucun lieu : rien n'est lu.
    @ObservationIgnored private(set) var lieuMeteo: LieuMeteo?
    /// La lecture des prévisions d'un lieu : une porte pour les épreuves, qui ne joignent jamais le service du produit.
    @ObservationIgnored var lireMeteo: @Sendable (LieuMeteo) async -> WeatherInfo? = ProduitDashboard.meteo.lire

    /// Pose le lieu des réglages (relu à chaque tour de la boucle du mur). Un AUTRE lieu que celui affiché : la météo
    /// affichée n'est plus la sienne, elle passe en attente (son nom, pas de chiffre) jusqu'à la lecture, qui part aussitôt
    /// (l'empreinte du lieu est la clé de `relectureMeteo`).
    func choisirLieuMeteo(_ lieu: LieuMeteo?) {
        guard lieu != lieuMeteo else { return }
        let ancien = lieuMeteo
        lieuMeteo = lieu
        if let lieu {
            if ancien != nil || display.weather.lieuManquant {
                publier { $0.weather = WeatherInfo(icon: "ellipsis", temp: "—", place: lieu.nom) }
            }
        } else {
            publier { $0.weather = .sansLieu }
        }
    }
    @ObservationIgnored private let servicesClient = ServicesFileClient()

    // MARK: Source de musique (V1 §1.5, M3 « ce qui joue gagne »)

    /// Le réglage Musique : Automatique (le mur montre ce qui joue, `ArbitreMusique`) ou une source forcée. Posé par la
    /// boucle de lecture depuis les Réglages (`choisirReglage`).
    private(set) var reglageMusique: ChoixSourceMusique = .automatique
    /// La source que le mur MONTRE, et à laquelle partent ses commandes : celle que l'arbitre a retenue à la dernière
    /// lecture (Automatique), ou la source forcée. Jamais lue ailleurs que dans ce modèle.
    private(set) var sourceMusique: IdentifiantSource = .spotify
    /// Le libellé que l'arbitre donne à la source montrée quand elle n'est pas Spotify (« Safari », « Spotify ne répond
    /// pas ») ; nil = le nom de la source (`LibelleLecture.nomDeSource`).
    @ObservationIgnored private var libelleArbitre: String?
    /// La santé de chaque source, lue par Réglages › Musique. Mise à jour à chaque lecture de la source en service.
    @ObservationIgnored var etatMusique: EtatMusique = .partage
    /// Les sources qu'on sait lire. « Ce qui joue sur le Mac » est l'adaptateur embarqué (`Resources/mediaremote-adapter`) ;
    /// absent de l'application (un build sans lui, les tests), la source se dit `adaptateurAbsent`, honnêtement.
    @ObservationIgnored var sources: [IdentifiantSource: any SourceMusique] = [
        .spotify: SourceSpotifyLocale(),
        .macSysteme: SourceMediaRemote.livree(),
    ]
    /// V2 §2.4d : la source d'un exemplaire de plugin, fabriquée au premier choix puis gardée dans `sources`. Par défaut
    /// branchée sur le modèle des plugins du processus ; les tests y mettent la leur.
    @ObservationIgnored var fabriqueSourcePlugin: (String) -> any SourceMusique = { ModelePlugins.partage.sourceMusique($0) }

    /// La source de cet identifiant : intégrée, ou celle du plugin (fabriquée une fois).
    private func source(_ id: IdentifiantSource) -> (any SourceMusique)? {
        if let s = sources[id] { return s }
        guard let cle = id.clePlugin else { return nil }
        let s = fabriqueSourcePlugin(cle)
        sources[id] = s
        return s
    }

    /// Pose le réglage Musique (relu à chaque tour de la boucle de lecture). Une source FORCÉE s'affiche tout de suite ;
    /// en Automatique, la source montrée reste celle d'avant jusqu'à la prochaine lecture, qui la décide.
    func choisirReglage(_ r: ChoixSourceMusique) {
        guard r != reglageMusique else { return }
        let lisaitLeMac = Self.litLeMac(reglageMusique)
        reglageMusique = r
        if let id = r.forcee { basculerAffichage(vers: id) }
        // Le Mac n'est plus lu : son flux (un processus perl) se relâche. Jamais un processus qui tourne « pour voir ».
        if lisaitLeMac, !Self.litLeMac(r), let mac = sources[.macSysteme] {
            Task { await mac.mettreAuRepos() }
        }
    }

    /// Un compte Spotify est-il branché ? Jamais dans un produit qui n'en propose pas.
    static func compteSpotifyBranche() async -> Bool { await ProduitDashboard.spotify?.compteBranche() ?? false }

    /// Force une source (le réglage « Spotify seulement », « Le Mac seulement », un plugin).
    func choisirSource(_ id: IdentifiantSource) { choisirReglage(.forcee(id)) }

    private static func litLeMac(_ r: ChoixSourceMusique) -> Bool { r == .automatique || r == .macSysteme }

    /// Arrête le flux de l'adaptateur du Mac SANS attendre : à la fermeture de l'app (`willTerminate`).
    func arreterSourcesSansAttendre() {
        (sources[.macSysteme] as? SourceMediaRemote)?.arreterSansAttendre()
    }

    /// Change la source MONTRÉE. Ce que montrait l'autre (titre, pochette, paroles, playlist) n'est pas ce que joue
    /// celle-ci : on repart d'un mur sans musique plutôt que de laisser un morceau d'ailleurs jusqu'à la prochaine lecture.
    private func basculerAffichage(vers id: IdentifiantSource) {
        guard id != sourceMusique else { return }
        etatMusique.oublier(sourceMusique)
        sourceMusique = id
        libelleArbitre = nil
        lyrics = nil; lyricsTrackID = ""; parolesEnAttente = false
        aVenirLu = nil; relectureAVenirPour = nil; nomPluginConnu = nil
        publier {
            // L'appareil est celui de l'AUTRE source (le « Salon » de Spotify) : il ne suit pas le changement. Le libellé
            // nomme la nouvelle source jusqu'à ce que celle-ci dise le sien.
            $0.now = NowPlaying(title: "", artist: "", album: "", progress: 0, elapsed: "0:00", duration: "0:00",
                                isPlaying: false, device: "", sourceNom: LibelleLecture.nomDeSource(id))
            $0.now.gestesComplets = id.accepteTousLesGestes   // dès le changement, avant la première lecture de la nouvelle
            // Un plugin n'a aucun bouton tant que sa première lecture n'a pas dit ce qu'il déclare.
            $0.now.gestesPermis = id.clePlugin == nil ? Set(CommandeMusique.allCases) : []
        }
        coverColors = []; lastColorURL = nil
    }

    /// La source choisie prend-elle ce geste MAINTENANT ? Spotify, tous ; une autre source, les gestes communs qu'elle dit
    /// prendre (`NowPlaying.gestesPermis`). UNE règle, lue par les boutons du mur (`control`) et par le geste d'une carte de
    /// plugin (`commanderDepuisPlugin`) : ce que l'écran ne dessine pas ne part pas non plus d'ailleurs.
    func accepte(_ action: SpotifyAction) -> Bool {
        sourceMusique.accepteTousLesGestes || action.commandeCommune.map({ display.now.peut($0) }) == true
    }

    /// V2 §2.4e : le geste demandé par la carte d'un plugin qui COMMANDE `musique.source@1` (le filtre d'actions l'a déjà
    /// accordé au toucher). Il passe par `control`, le chemin d'un bouton du mur. `false` : la source ne le prend pas, rien
    /// n'est parti (la carte le dit). `true` : parti, sans attendre la réponse de la source (comme un bouton du mur).
    func commanderDepuisPlugin(_ geste: CommandeMusique) -> Bool {
        let action = SpotifyAction(geste)
        guard accepte(action) else { return false }
        control(action)
        return true
    }

    /// V2 §2.4e : publie ce que joue le mur vers les plugins qui LISENT `musique.source@1` (la lecture, la clé du morceau).
    /// Branché par `RootView` sur `ModelePlugins.poserMusique` ; nil en essai, où rien ne quitte ce modèle.
    @ObservationIgnored var publierMusique: (@MainActor (LectureTransmise?, String?) -> Void)?

    /// Commande (UI optimiste + appel réel) puis maj immédiate. Sur Spotify, tous les gestes ; sur une autre source,
    /// seulement les gestes communs qu'elle prend : un curseur de volume ou un « suivant » qui ne fait rien serait un
    /// mensonge, on ne bouge rien.
    func control(_ action: SpotifyAction) {
        let source = sourceMusique
        guard accepte(action) else { return }
        afficherOptimiste(action)   // l'écriture de `display` passe par `publier` (une seule, qui ne réveille que si ça change)
        Task {
            if source == .spotify {
                _ = await commandeSpotify(action)   // tous les gestes, comme avant les sources
            } else if let commune = action.commandeCommune, let s = self.source(source) {
                _ = await s.commander(commune)
            }
            try? await Task.sleep(for: .milliseconds(300))
            await refreshNowPlaying()   // reflète le vrai état tout de suite
        }
    }

    /// UI optimiste immédiate (avant le retour de l'AppleScript) → zéro latence perçue. Séparée de `control` : elle se
    /// teste sans lancer un `osascript` vers le vrai Spotify de la machine.
    func afficherOptimiste(_ action: SpotifyAction) {
        switch action {
        case .play: publier { $0.now.isPlaying = true }
        case .pause: publier { $0.now.isPlaying = false }
        case .setVolume(let v): publier { $0.now.volume = min(100, max(0, v)) }
        case .seek(let s) where display.now.durationSeconds > 0:
            publier { $0.now.progress = min(1, max(0, s / $0.now.durationSeconds)) }
        case .toggleShuffle: publier { $0.now.shuffling.toggle() }
        case .toggleRepeat: publier { $0.now.repeating.toggle() }
        default: break
        }
    }

    /// Pose une lecture de la source en service sur l'affichage. Une lecture IDENTIQUE à la précédente (Spotify en pause,
    /// ou même seconde) ne réveille rien : c'est le cas de neuf ticks de 3 s sur dix, et chaque réveil refaisait tout le
    /// mur. L'appelant a vérifié que la source n'a pas changé pendant l'attente (`refreshNowPlaying`).
    func afficher(lecture l: LectureEnCours) {
        let gestesComplets = sourceMusique.accepteTousLesGestes   // lu par l'écran : il ne dessine que ce qui partira
        let nomSource = libelleArbitre ?? LibelleLecture.nomDeSource(sourceMusique, nomPlugin: nomPluginConnu)
        publier {
            $0.now.gestesComplets = gestesComplets
            $0.now.sourceNom = nomSource
            $0.now.sourceEnPanne = false
            $0.now.title = l.titre; $0.now.artist = l.artiste; $0.now.album = l.album
            $0.now.progress = l.progression; $0.now.elapsed = l.positionTexte; $0.now.duration = l.dureeTexte
            $0.now.isPlaying = l.enLecture; $0.now.artURL = l.urlPochette
            // Une source qui ne dit pas le volume laisse le curseur où il est (il ne règle rien pour elle).
            if let volume = l.volume { $0.now.volume = volume }
            $0.now.durationSeconds = l.dureeSecondes
            $0.now.shuffling = l.aleatoire; $0.now.repeating = l.repetition
        }
    }

    /// Ce qu'une lecture a retenu : la source montrée, sa lecture, ses gestes.
    private struct LectureRetenue {
        let choisie: IdentifiantSource
        let source: any SourceMusique
        let lecture: LectureEnCours?
        let gestes: Set<CommandeMusique>
    }

    /// Automatique : les DEUX sources lues en même temps, puis l'arbitre (`ArbitreMusique`) dit laquelle le mur montre.
    /// Le Mac lu ici ne coûte rien : son flux tient la lecture en mémoire (`SourceMediaRemote`).
    private func lireEnAutomatique() async -> LectureRetenue? {
        guard let spotify = source(.spotify) else { return nil }
        // Sans source du Mac (un banc qui ne pose que Spotify), Automatique est Spotify seul, comme un adaptateur absent :
        // jamais un mur muet parce que la seconde source manque.
        let mac = source(.macSysteme)
        async let lueSpotify = spotify.lecture()
        async let lueMac = mac?.lecture()
        let (ls, lm) = await (lueSpotify, lueMac)
        let santeSpotify = await spotify.sante()
        let santeMac = await mac?.sante() ?? .indisponible(.adaptateurAbsent)
        guard reglageMusique == .automatique else { return nil }
        var d = ArbitreMusique.decider(reglage: .automatique, spotify: .init(lecture: ls, sante: santeSpotify),
                                       mac: .init(lecture: lm, sante: santeMac), precedente: sourceMusique)
        if mac == nil { d = .spotify }   // l'arbitre ne prend pas un Mac sans lecture ; la garde le dit au compilateur
        basculerAffichage(vers: d.source)
        libelleArbitre = d.source == .spotify ? nil : d.libelle
        // Les deux santés, pour Réglages › Musique : le Mac qui ne marche pas s'y dit même quand le mur montre Spotify.
        etatMusique.noter(santeMac, de: .macSysteme)
        if d.source == .macSysteme { etatMusique.noter(santeSpotify, de: .spotify) }
        let montree: any SourceMusique = d.source == .macSysteme ? (mac ?? spotify) : spotify
        return LectureRetenue(choisie: d.source, source: montree, lecture: d.source == .spotify ? ls : lm,
                              gestes: await montree.gestes())
    }

    /// Une source forcée : elle seule est lue, comme avant M3.
    private func lireSourceForcee() async -> LectureRetenue? {
        let choisie = sourceMusique
        guard let source = source(choisie) else { return nil }
        let lecture = await source.lecture()
        let gestes = await source.gestes()
        if choisie == .macSysteme { libelleArbitre = ArbitreMusique.libelleMac(lecture) }
        return LectureRetenue(choisie: choisie, source: source, lecture: lecture, gestes: gestes)
    }

    /// Maj rapide du lecteur : Spotify en local (AppleScript, instantané), « ce qui joue sur le Mac », ou les deux et
    /// l'arbitre (Automatique). Une source qui ne répond pas le DIT, jamais un bloc muet qui ressemble à un silence.
    /// La règle qui permet de lire le lecteur (R5, re-revue Codex #72) : posée par la fenêtre du mur
    /// (`PlanAccueil.lireLeLecteur`, mur composé ET musique sur le mur). Fermée, AUCUNE lecture (ni Apple Events vers Spotify,
    /// ni adaptateur), et ce qui jouait est dit arrêté : l'Ambient ne vit pas d'une lecture d'avant. Ouverte par défaut (les
    /// épreuves, la barre des menus seule).
    @ObservationIgnored var lecteurPermis: @MainActor () -> Bool = { true }

    func refreshNowPlaying() async {
        guard lecteurPermis() else {
            if display.now.isPlaying { publier { $0.now.isPlaying = false } }
            return
        }
        let t0 = Date()   // pour situer l'instant RÉEL d'échantillonnage de la position
        let reglage = reglageMusique
        guard let retenue = reglage == .automatique ? await lireEnAutomatique() : await lireSourceForcee() else { return }
        let choisie = retenue.choisie, source = retenue.source, lecture = retenue.lecture, gestes = retenue.gestes
        // Le réglage a pu changer pendant l'attente : une lecture de l'ancienne source ne s'écrit pas sur la nouvelle.
        guard reglage == reglageMusique, choisie == sourceMusique else { return }
        // Les plugins qui lisent la musique voient ce que voit le mur (rien quand la source se tait), relevé au point-milieu
        // de l'appel, comme l'ancre des paroles.
        publierMusique?(lecture.map { LectureTransmise($0, releveeA: Date(timeIntervalSinceNow: -Date().timeIntervalSince(t0) / 2)) },
                        lecture?.cle)
        // Les gestes que la source prend (les boutons que l'écran dessine) : `gestesComplets` est posé plus bas, par
        // `afficher(lecture:)` ou par la branche « rien en lecture ». `publier` n'écrit que si la valeur change.
        publier { $0.now.gestesPermis = gestes }
        if let l = lecture {
            // Un plugin dit son nom par son manifeste ; les autres sources ont le leur (`LibelleLecture.nomDeSource`).
            if choisie.clePlugin != nil {
                nomPluginConnu = await source.nom()
                guard choisie == sourceMusique else { return }
            }
            etatMusique.noter(.saine, de: choisie)
            afficher(lecture: l)
            // Ancre de synchro paroles : on situe l'échantillon au POINT-MILIEU de
            // l'appel osascript (sa latence varie) → décalage bien plus stable.
            anchorPos = l.positionSecondes
            anchorAt = Date(timeIntervalSinceNow: -Date().timeIntervalSince(t0) / 2)
            // Nouveau morceau → (re)charger les paroles (AMLL mot-par-mot → LRCLIB). La clé détecte le changement ;
            // l'id Spotify, lui, n'existe que pour Spotify (vide ailleurs : `LyricsClient` saute alors AMLL, dont
            // l'URL se bâtit sur cet id, et cherche par artiste et titre).
            let permises = parolesPermises()
            if l.cle != lyricsTrackID || permises != parolesPermisesAvant {
                parolesPermisesAvant = permises
                // Avant d'effacer : l'ancien morceau avait-il des paroles ? Si oui, la disposition des paroles tient le temps
                // de la recherche (cf `parolesEnAttente`).
                // Le repli du Mac n'a de paroles que pour un lecteur de musique (Apple Music, Spotify vu par le Mac) : une
                // vidéo YouTube cherchée par « artiste et titre » ramènerait des paroles d'un autre morceau (décision M3,
                // levée le 02/12 pour les seuls lecteurs, cf `LectureEnCours.parolesCherchables`). Sinon il n'attend rien.
                let avecParoles = permises && (choisie != .macSysteme || l.parolesCherchables)
                parolesEnAttente = avecParoles && (lyrics != nil || parolesToutJusteVoulues)
                parolesToutJusteVoulues = false
                lyricsTrackID = l.cle; lyrics = nil
                // « À suivre » : la file de l'ancien morceau est retirée AU CHANGEMENT, sans attendre la relecture périodique
                // (10 s) ; la relecture du nouveau morceau part aussitôt (`PlanAVenir`).
                aVenirLu = PlanAVenir.auChangementDeMorceau(affiche: aVenirLu, cle: l.cle)
                publier { $0.now.upNext = [] }
                if sourceMusique == .spotify { Task { await self.relireAVenir() } }
                let cle = l.cle, id = l.identifiantSpotify, ar = l.artiste, ti = l.titre, al = l.album, du = l.dureeSecondes
                if avecParoles { Task {
                    let ly = await chercherParoles(id, ar, ti, al, du)
                    // Paroles et fin d'attente dans la MÊME transaction : un seul rendu, jamais lecteur puis paroles.
                    if self.lyricsTrackID == cle, self.parolesPermises() { self.lyrics = ly; self.parolesEnAttente = false }
                } }
                if parolesEnAttente {
                    Task {
                        try? await Task.sleep(for: Self.attenteParolesMax)
                        if self.lyricsTrackID == cle { self.parolesEnAttente = false }
                    }
                }
            }
        } else {
            let gestesComplets = choisie.accepteTousLesGestes   // lu par l'écran : il ne dessine que ce qui partira
            publier { $0.now.isPlaying = false; $0.now.gestesComplets = gestesComplets }
            let sante = await source.sante()
            let nom = await source.nom()
            guard choisie == sourceMusique else { return }
            etatMusique.noter(sante, de: choisie)
            if let phrase = PhraseSourceMusique.phrase(source: choisie, sante: sante, macOS: PhraseSourceMusique.versionDeCeMac(),
                                                       nom: nom) {
                publier {
                    $0.now.sourceEnPanne = true
                    $0.now.title = L("Source indisponible"); $0.now.artist = phrase; $0.now.album = ""
                }
            } else {
                publier {
                    if $0.now.sourceEnPanne { $0.now.title = ""; $0.now.artist = ""; $0.now.sourceEnPanne = false }
                    if $0.now.title.isEmpty { $0.now.title = NowPlaying.rienEnLecture }
                }
            }
        }
        // Fond dynamique : (ré)extrait les couleurs quand la pochette change. Gardées EN PAUSE (tâche #73) : le halo et
        // l'onde s'y assoupissent (décolorés, ralentis) au lieu de disparaître ; seul l'arrêt (plus de morceau) les vide.
        let morceau = EtatLecture(display.now).titre
        if morceau, let art = display.now.artURL, art != lastColorURL, let url = URL(string: art) {
            lastColorURL = art
            if let pal = await CoverColors.extract(url), !pal.colors.isEmpty {
                coverColors = pal.colors; coverDark = pal.dark
            }
        } else if !morceau {
            // Rien en lecture : on ne réécrit pas `coverColors` à CHAQUE tick de 3 s (une écriture identique
            // réveille quand même tout ce qui le lit), seulement quand il y a quelque chose à vider.
            if !coverColors.isEmpty { coverColors = [] }
            lastColorURL = nil
        }
    }

    // Formatteurs de l'horloge : créés une fois (un `DateFormatter` neuf par tick coûtait de l'ICU).
    // Fuseau `autoupdatingCurrent` : un formatteur gardé suit un changement de fuseau du Mac.
    private static let formatHeure: DateFormatter = {
        let f = DateFormatter(); f.timeZone = .autoupdatingCurrent; f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "HH:mm"; return f
    }()
    private static let formatJour: DateFormatter = {
        let f = DateFormatter(); f.timeZone = .autoupdatingCurrent; Traduction.regler(f, motif: "EEEE d MMMM"); return f
    }()

    static func heureEtJour(_ date: Date) -> (String, String) { (formatHeure.string(from: date), formatJour.string(from: date)) }

    /// Lit une source lente. Au PREMIER tick (`!loaded`) on attend sa lecture, pour que le premier
    /// affichage soit complet ; ensuite elle tourne à côté et le tick (horloge, services, serveur) ne
    /// l'attend jamais : un agenda qui traîne ne fige plus le reste.
    private func relire(_ source: SourceLente, _ travail: @escaping @MainActor () async -> Void) async {
        guard !sourcesEnCours.contains(source) else { return }
        sourcesEnCours.insert(source)
        if !loaded {
            await travail()
            sourcesEnCours.remove(source)
        } else {
            Task { [weak self] in
                await travail()
                self?.sourcesEnCours.remove(source)
            }
        }
    }

    /// Recompose les RDV affichés depuis les listes gardées (cf `AssemblageRdv`) : l'agenda perso, puis ce que les unités
    /// apportent (`ModeleDUnite.sourceRendezVous`), dans l'ordre du registre.
    /// - `retraitCalendrier` (H2, revue AVAL #72) : le calendrier du Mac vient de cesser d'être lu (décoché, accès retiré). Il
    ///   compte UNE fois comme une source CONNUE et vide : sans cela, seule source, il ne disait plus rien et `AssemblageRdv`
    ///   gardait la liste affichée, ses rendez-vous restaient au mur (et leurs alertes) jusqu'au relancement.
    func assemblerRdv(retraitCalendrier: Bool = false) {
        let now = Date()
        let desUnites = modelesDesUnites.compactMap { $0.sourceRendezVous(maintenant: now) }
        // Chaque source pose SA catégorie sur ses rendez-vous (l'agenda perso : `.perso`) : l'affichage ne lit plus qu'elle.
        // L'agenda perso = l'iCal + le calendrier du Mac quand il est choisi, sans doublon (A5).
        let ical = relectureAgenda.estPerimee(maintenant: now) ? nil : rdvAgenda
        let mac = retraitCalendrier ? []
            : etatCalendrier == .nonChoisi || relectureCalendrier.estPerimee(maintenant: now) ? nil : rdvCalendrier
        let perso = PlanCalendrierMac.fusionner(ical: ical, mac: mac)?.map { $0.range(dans: .perso) }
        let rdv = AssemblageRdv.assembler(
            sources: [perso] + desUnites.map { s in s.liste.map { $0.map { $0.range(dans: s.categorie) } } },
            actuel: display.appointments, maintenant: now)
        publier {
            $0.appointments = rdv
            // Une source retirée par la personne : son alerte RDV tenue se lève aussitôt (R2), au battement suivant du mur.
            if retraitCalendrier { $0.retraitsDeSource[.natif(.rdv), default: 0] += 1 }
        }
        // Une lecture SAUTÉE par la cadence n'est pas une lecture ratée : l'état se déduit de
        // l'historique de chaque source configurée, pas du tick courant.
        var lectures: [Bool?] = []
        if agendaConfigure { lectures.append(relectureAgenda.lectureConnue(maintenant: now)) }
        // Le calendrier choisi compte comme une source : jamais « brancher un agenda » quand il l'est. Pas autorisé, il ne peut
        // pas être lu : une lecture ratée (false), jamais une attente sans fin.
        switch etatCalendrier {
        case .nonChoisi: break
        case .ouvert: lectures.append(relectureCalendrier.lectureConnue(maintenant: now))
        case .aAutoriser: lectures.append(false)
        }
        lectures += desUnites.filter(\.configuree).map(\.lecture)
        let etat = EtatAgenda.depuis(lectures)
        if etat != agenda { agenda = etat }
        // « Pas encore lu » = aucune source configurée n'a été tentée. Après une tentative (réussie, ratée) ou sans
        // source configurée, la phrase du vide dit la vérité : elle ne se retire plus.
        let attente = etat == .attente
        // Aucune source configurée : la tuile dit comment brancher un agenda (P4b), jamais « Aucun rendez-vous à venir. ».
        let sansAgenda = etat == .absent
        let calendrier = etatCalendrier
        publier { $0.attenteAgenda = attente; $0.sansAgenda = sansAgenda; $0.calendrierMac = calendrier }
    }

    /// Relève le calendrier du Mac s'il est choisi (A5). Non choisi : rien n'est créé ni lu (ni magasin EventKit, ni écoute) :
    /// le mur de qui lit l'iCal seul ne change pas. Choisi sans accès : la situation est dite, rien n'est demandé (seul le
    /// bouton des Réglages ouvre l'invite).
    func releverCalendrier(maintenant now: Date) async {
        suivreLeChoixDuCalendrier()
        guard choixCalendrier.actif else {
            retirerLeCalendrier()
            return
        }
        let f = fournisseurCalendrier ?? SourceCalendrierMac.partage
        // UN abonnement par modèle (L3), pris une fois sur la porte d'aujourd'hui.
        if ecouteCalendrier !== f {
            ecouteCalendrier?.retirerAbonnement(de: self)
            ecouteCalendrier = f
            f.surChangement(pour: self) { [weak self] in self?.changementsCalendrier += 1 }
        }
        etatCalendrier = PlanCalendrierMac.etatMur(choisi: true, acces: f.acces)
        guard etatCalendrier == .ouvert else {
            // Choisi mais plus autorisé : ses rendez-vous quittent la liste tout de suite (H2), la tuile dit pourquoi.
            if !rdvCalendrier.isEmpty {
                rdvCalendrier = []
                relectureCalendrier = Relecture.agenda
                assemblerRdv(retraitCalendrier: true)
            }
            return
        }
        let choix = choixCalendrier.choix
        let cle = Relecture.empreinte(choixCalendrier.empreinte, String(changementsCalendrier))
        guard relectureCalendrier.doitRelire(maintenant: now, cle: cle) else { return }
        await relire(.calendrier) { [self] in
            let debut = Date()
            let tous = await f.calendriers()
            let evenements = await f.evenements(de: debut.addingTimeInterval(-PlanCalendrierMac.arriere),
                                                a: debut.addingTimeInterval(PlanCalendrierMac.horizon),
                                                calendriers: PlanCalendrierMac.montres(tous, choix: choix))
            // Filtre, tri et libellés HORS du fil principal (L4) : un gros agenda (des centaines d'occurrences) ne fige pas le
            // mur ; seul le résultat revient ici.
            let lus = await PlanCalendrierMac.rendezVousHorsDuFilPrincipal(evenements, maintenant: debut)
            // Décoché pendant la lecture (H2) : la liste lue ne revient pas au mur.
            guard choixCalendrier.actif else { return }
            if let lus { rdvCalendrier = lus }
            relectureCalendrier.noter(succes: lus != nil, maintenant: Date(), cle: cle)
            assemblerRdv()
        }
    }

    /// Le calendrier du Mac n'est plus choisi (H2) : son abonnement est rendu (L3), sa liste et son historique oubliés, et ses
    /// rendez-vous quittent AUSSITÔT la liste assemblée (donc toute alerte RDV, qui la lit au battement suivant). Sans effet
    /// quand il n'était pas lu.
    func retirerLeCalendrier() {
        let lisait = etatCalendrier != .nonChoisi || !rdvCalendrier.isEmpty
        etatCalendrier = .nonChoisi
        ecouteCalendrier?.retirerAbonnement(de: self)
        ecouteCalendrier = nil
        guard lisait else { return }
        rdvCalendrier = []
        relectureCalendrier = Relecture.agenda
        assemblerRdv(retraitCalendrier: true)
    }

    /// Suit l'interrupteur « Calendrier du Mac » (Réglages, accueil) : décoché, le retrait se fait à l'instant, sans attendre le
    /// relevé de 10 s (H2). Une observation à la fois, réarmée après chaque changement (`withObservationTracking`).
    private func suivreLeChoixDuCalendrier() {
        guard choixCalendrierSuivi !== choixCalendrier else { return }
        choixCalendrierSuivi = choixCalendrier
        observerLeChoix(choixCalendrier)
    }

    private func observerLeChoix(_ choix: ChoixCalendrierMac) {
        withObservationTracking { _ = choix.actif } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.choixCalendrierSuivi === choix else { return }
                if !choix.actif { self.retirerLeCalendrier() }
                self.observerLeChoix(choix)
            }
        }
    }

    /// Relit « Depuis · À suivre » et l'appareil pour le morceau EN COURS (API Web de Spotify), puis l'applique par
    /// `PlanAVenir`. Appelée à chaque changement de morceau ET par la relecture périodique de `refresh()` (10 s).
    ///
    /// Propre à Spotify : la playlist et la file d'une autre source ne seraient pas celles qui jouent. Une lecture revenue
    /// pour un AUTRE morceau (ou une autre source) que celui d'aujourd'hui est jetée : c'est la file d'avant.
    func relireAVenir() async {
        guard sourceMusique == .spotify, display.now.isPlaying else {
            aVenirLu = nil
            publier { $0.now.playlist = nil; $0.now.upNext = [] }
            return
        }
        let cle = lyricsTrackID
        guard !cle.isEmpty, relectureAVenirPour != cle else { return }
        relectureAVenirPour = cle
        defer { if relectureAVenirPour == cle { relectureAVenirPour = nil } }
        let lue = await lireAVenir()
        guard sourceMusique == .spotify, lyricsTrackID == cle, display.now.isPlaying else { return }
        let affiche = PlanAVenir.apres(affiche: aVenirLu, lue: lue, cle: cle,
                                       titre: display.now.title, artiste: display.now.artist)
        aVenirLu = affiche
        publier {
            $0.now.playlist = affiche.playlist; $0.now.upNext = affiche.aVenir
            // L'appareil ne change pas d'un morceau à l'autre : une relecture ratée garde le dernier connu.
            if let lue { $0.now.device = lue.appareil ?? "" }
        }
    }

    /// Rafraîchit l'horloge + toutes les sources disponibles (repli sur mock).
    ///
    /// Les secrets se lisent par `SecretStore.valeur` (asynchrone) : `AppModel` vit sur le fil
    /// principal, et une lecture synchrone du gestionnaire de secrets ici figeait l'interface (06/11 : cinq lectures
    /// de ~2 s par tick, la boucle ne dormait jamais).
    func refresh() async {
        let now = Date()
        let (heure, jour) = Self.heureEtJour(now)
        publier { $0.clock = heure; $0.dayLabel = jour }
        let theme = Theme.current(hour: Calendar.current.component(.hour, from: now))
        if theme != self.theme { self.theme = theme }

        // Now-playing : lecture LOCALE rapide (AppleScript) — voir refreshNowPlaying()
        // appelée par une boucle 3 s dédiée. Ici on s'assure d'un 1er remplissage, une fois
        // seulement : la boucle de 3 s fait le reste (un `osascript` de plus tous les 10 s sinon).
        if !loaded { await refreshNowPlaying() }

        // Enrichissement API Web (playlist jouée + à suivre) — ce qu'AppleScript ne donne pas.
        // Propre à Spotify : la playlist et la file d'une autre source ne seraient pas celles qui jouent.
        await relireAVenir()
        if let lieu = lieuMeteo {
            // L'empreinte du lieu est la clé de la relecture : un lieu changé se relit aussitôt.
            if relectureMeteo.doitRelire(maintenant: now, cle: lieu.empreinte) {
                await relire(.meteo) { [self] in
                    let w = await lireMeteo(lieu)
                    // Le lieu a changé pendant la lecture : cette météo n'est plus celle des réglages.
                    guard lieu == lieuMeteo else { return }
                    // Un échec sans rien avoir lu se dit : sans cela la carte annonçait un chargement sans fin.
                    publier {
                        if let w { $0.weather = w } else if $0.weather.icon == "ellipsis" {
                            $0.weather = WeatherInfo(icon: "icloud.slash", temp: "—", place: lieu.nom, avis: L("Pas de réponse"))
                        }
                    }
                    relectureMeteo.noter(succes: w != nil, maintenant: Date(), cle: lieu.empreinte)
                    if !meteoTentee { meteoTentee = true }
                }
            }
        } else {
            // Aucun lieu : rien n'est lu, et la météo le dit (jamais celle d'une ville devinée).
            publier { $0.weather = .sansLieu }
            if !meteoTentee { meteoTentee = true }
        }

        // Services live (lecture des JSON du watchdog ; aucune modif de la prod).
        // On garde le BRUT et on affiche IMMÉDIATEMENT la version réconciliée avec le
        // CACHE conteneurs (synchrone, AVANT tout await) → l'UI ne voit JAMAIS l'état
        // brut « 48/51 » qui faisait osciller allClear et sauter vers le Dashboard.
        if let feed = servicesClient.fetchFeed() {
            adopter(feed)
        } else {
            publierServices()
        }
        // Rien à surveiller (P4b) : la tuile dit comment ajouter un service, jamais « Connexion aux services… » sans fin. La
        // configuration n'est relue que quand le moteur ne rapporte aucun service.
        let aConfigurer = ServicesAConfigurer.verdict(rapportes: rawServices.count, source: RegistreMoteur.produit.source)
        publier { $0.servicesAConfigurer = aConfigurer }
        // Aucun compte Spotify (P4b) : la tuile le dit au lieu d'un lecteur vide « En pause sur Spotify ». Lu sans réseau
        // (le trousseau, la source de secrets du produit), à chaque tour : un compte branché dans les Réglages s'y voit au tour suivant.
        let compteSpotify = await Self.compteSpotifyBranche()
        let sansCompte = sourceMusique == .spotify && !compteSpotify
        publier { $0.sansCompteMusique = sansCompte }

        // Les modèles des unités relèvent leur état à LEUR moment du tour (`PhaseDuReleve`), jamais dans l'ordre du registre.
        let contexte = ContexteRafraichissement(
            publierServices: { [weak self] in self?.publierServices() },
            confirmerServices: { [weak self] in
                if self?.servicesConfirmes == false { self?.servicesConfirmes = true }
            },
            premierTour: !loaded,
            rendezVousRelus: { [weak self] in self?.assemblerRdv() })
        let modeles = modelesDesUnites
        func relever(_ phase: PhaseDuReleve) async {
            for modele in modeles where modele.phase == phase { await modele.rafraichir(contexte) }
        }

        // RDV live : l'agenda perso (iCal Google) + ce que les unités apportent, fusionnés/triés. Lus AVANT
        // les services du serveur domestique (12 s de délai, plus le SSH) : le résumé du réveil n'attend que l'agenda et la
        // première réconciliation des services, pas tout le tour.
        // Chaque source se relit à son rythme ; un échec garde sa dernière liste (au plus 30 min),
        // une URL ou un jeton changé (Réglages) relit aussitôt.
        let ical = await SecretStore.valeur(.icalURL)
        let cleAgenda = Relecture.empreinte(ical)
        agendaConfigure = ical != nil
        // Un connecteur RETIRÉ coupe tout de suite (bibliothèque de connecteurs, 30/11) : sa lecture ne sert plus son secret
        // (`LecteurSecrets`), et ce qu'il avait lu ne reste pas affiché. Une lecture ratée, elle, garde sa dernière liste.
        let retires = ConnecteursRetires.partage
        if retires.estRetire(.agenda), !rdvAgenda.isEmpty { rdvAgenda = [] }
        if relectureAgenda.doitRelire(maintenant: now, cle: cleAgenda) {
            await relire(.agenda) { [self] in
                var lus: [Appointment]? = nil
                if let ical, let url = URL(string: ical) { lus = await CalendarClient(icalURL: url).fetch() }
                if let lus { rdvAgenda = lus }
                relectureAgenda.noter(succes: lus != nil, maintenant: Date(), cle: cleAgenda)
                assemblerRdv()
            }
        }
        await releverCalendrier(maintenant: now)
        await relever(.agenda)
        // La tuile le DIT (« Connexion à … retirée · Reconnecter »), d'après ce que chaque unité déclare : l'agenda perso
        // d'abord, puis le connecteur qu'une unité de rendez-vous a perdu. Le calendrier du Mac choisi lit l'agenda perso sans
        // l'adresse iCal : une adresse retirée ne prend plus la place de ses rendez-vous (A5).
        let retraitPerso = etatCalendrier == .nonChoisi
            ? PlanBibliotheque.connecteurRetire(pourUnite: "rdv", retires: retires.ids)?.id : nil
        let retraitAgenda = retraitPerso
            ?? modeles.lazy.compactMap { $0.sourceRendezVous(maintenant: now)?.retrait }.first
        if display.retraitAgenda != retraitAgenda { publier { $0.retraitAgenda = retraitAgenda } }
        // À chaque tick : les RDV terminés sortent même quand aucune source n'a été relue.
        assemblerRdv()

        // Les unités qui réconcilient les services (le serveur domestique : UN appel GraphQL, métriques et conteneurs) les
        // relèvent, puis RÉ-appliquent la réconciliation avec ce qu'elles savent de plus récent (`publierServices`).
        await relever(.services)
        // Sans unité qui connaisse des conteneurs, les services sont confirmés par le flux seul.
        publierServices()
        if !servicesConfirmes { servicesConfirmes = true }
        // Ce que le résumé du réveil n'attend pas (la caisse de l'atelier, chez son unité).
        await relever(.fin)
        noterPannes()

        loaded = true   // 1er chargement réel terminé → fin des placeholders
    }
}
