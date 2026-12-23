import XCTest
import SwiftUI
@testable import AtelierDashboard

// Les rendez-vous de l'app Calendrier du Mac (#72, PLAN.md A5), SANS EventKit : un fournisseur factice joue l'accès (accordé
// avec trois calendriers dont les anniversaires, refusé, pas encore demandé) et les événements (annulé, journée entière,
// doublon de l'iCal). Aucune épreuve n'ouvre l'invite du système ni ne lit le vrai calendrier.

/// Le calendrier factice : ce qu'il rend est posé par l'épreuve ; il compte ce qu'on lui demande.
@MainActor
final class CalendrierFactice: FournisseurCalendrier {
    var acces: AccesCalendrier
    /// L'accès que l'invite donnerait (la personne qui dit oui).
    var reponse: AccesCalendrier = .accorde
    var liste: [CalendrierDuMac]
    var evenements: [EvenementDuMac]
    private(set) var demandes = 0
    private(set) var lectures = 0
    private(set) var lusDans: Set<String> = []

    init(acces: AccesCalendrier, liste: [CalendrierDuMac] = [], evenements: [EvenementDuMac] = []) {
        self.acces = acces; self.liste = liste; self.evenements = evenements
    }

    /// L'invite reste ouverte jusqu'à `relacher()` (une personne qui tarde à répondre, M15).
    var bloquer = false
    private var attente: CheckedContinuation<Void, Never>?
    func relacher() { attente?.resume(); attente = nil }

    func demanderAcces() async -> AccesCalendrier {
        demandes += 1
        if bloquer { await withCheckedContinuation { attente = $0 } }
        if acces == .nonDemande { acces = reponse }
        return acces
    }

    func calendriers() async -> [CalendrierDuMac] { acces == .accorde ? liste : [] }

    func evenements(de debut: Date, a fin: Date, calendriers ids: Set<String>) async -> [EvenementDuMac]? {
        guard acces == .accorde else { return nil }
        lectures += 1
        lusDans = ids
        return evenements.filter { ids.contains($0.calendrier) && $0.debut >= debut && $0.debut <= fin }
    }

    /// Un abonnement par propriétaire (L3), comme la vraie porte.
    private var abonnes: [ObjectIdentifier: @MainActor () -> Void] = [:]
    var nombreAbonnes: Int { abonnes.count }
    func surChangement(pour proprietaire: AnyObject, _ action: @escaping @MainActor () -> Void) {
        abonnes[ObjectIdentifier(proprietaire)] = action
    }
    func retirerAbonnement(de proprietaire: AnyObject) { abonnes[ObjectIdentifier(proprietaire)] = nil }
    func signalerChangement() { abonnes.values.forEach { $0() } }

    /// Trois calendriers : Perso (iCloud), Travail (Google), Anniversaires (Contacts) ; et des fériés à part.
    static let perso = CalendrierDuMac(id: "perso", titre: "Perso", compte: "iCloud")
    static let travail = CalendrierDuMac(id: "travail", titre: "Travail", compte: "Google")
    static let anniversaires = CalendrierDuMac(id: "anniv", titre: "Anniversaires", compte: "Autre", nature: .anniversaires)
}

@MainActor
final class CalendrierMacTests: XCTestCase {

    private var suite: String!
    private var defaults: UserDefaults!
    private let paris: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Paris")!; return c }()
    /// Mercredi 3 décembre 2026, 10:00 à Paris.
    private var maintenant: Date { paris.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 10))! }

    override func setUp() {
        suite = "fr.exemple.dashboard.test.calendrier-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func a(_ jour: Int, _ heure: Int, _ minute: Int = 0) -> Date {
        paris.date(from: DateComponents(year: 2026, month: 12, day: jour, hour: heure, minute: minute))!
    }

    // MARK: Les calendriers montrés

    func testAnniversairesEtJoursFeriesSontCachesParDefaut() {
        XCTAssertEqual(PlanCalendrierMac.nature(titre: "Anniversaires", anniversaires: true), .anniversaires)
        XCTAssertEqual(PlanCalendrierMac.nature(titre: "Jours fériés en France", anniversaires: false), .joursFeries)
        XCTAssertEqual(PlanCalendrierMac.nature(titre: "US Holidays", anniversaires: false), .joursFeries)
        XCTAssertEqual(PlanCalendrierMac.nature(titre: "Travail", anniversaires: false), .ordinaire)
        let feries = CalendrierDuMac(id: "feries", titre: "Jours fériés", nature: .joursFeries)
        let tous = [CalendrierFactice.perso, CalendrierFactice.travail, CalendrierFactice.anniversaires, feries]
        XCTAssertEqual(PlanCalendrierMac.montres(tous, choix: [:]), ["perso", "travail"])
    }

    func testLeChoixDeLaPersonnePasseDevantLeDefaut() {
        let tous = [CalendrierFactice.perso, CalendrierFactice.travail, CalendrierFactice.anniversaires]
        XCTAssertEqual(PlanCalendrierMac.montres(tous, choix: ["anniv": true, "travail": false]), ["perso", "anniv"])
    }

    func testLeChoixSeGardeDansLesPreferences() {
        let c = ChoixCalendrierMac(defaults: defaults)
        XCTAssertFalse(c.actif, "défaut : non choisi, le mur de qui lit l'iCal ne change pas")
        c.actif = true
        c.montrer("anniv", true)
        let relu = ChoixCalendrierMac(defaults: defaults)
        XCTAssertTrue(relu.actif)
        XCTAssertEqual(relu.choix, ["anniv": true])
    }

    // MARK: Les événements en rendez-vous, comme l'iCal

    func testUnEvenementAnnuleEstEcarte() {
        let rdv = PlanCalendrierMac.rendezVous([
            EvenementDuMac(titre: "Dentiste", debut: a(4, 9), fin: a(4, 10)),
            EvenementDuMac(titre: "Annulé", debut: a(4, 11), fin: a(4, 12), annule: true),
        ], maintenant: maintenant, calendar: paris)
        XCTAssertEqual(rdv.map(\.title), ["Dentiste"])
        XCTAssertEqual(rdv[0].day, "Demain")
        XCTAssertEqual(rdv[0].time, "09:00")
        XCTAssertEqual(rdv[0].categorie, .perso)
    }

    /// Une journée entière : sans heure, finie au minuit qui suit son dernier jour (EventKit dit 23:59:59, l'iCal minuit).
    func testUneJourneeEntiereSeLitCommeLICal() {
        let evk = EvenementDuMac(titre: "Salon", debut: a(5, 0), fin: a(5, 23, 59).addingTimeInterval(59), journeeEntiere: true)
        let rdv = PlanCalendrierMac.rendezVous([evk], maintenant: maintenant, calendar: paris)
        XCTAssertEqual(rdv.first?.time, "")
        XCTAssertEqual(rdv.first?.end, a(6, 0))
        // Même jour en iCal (DTEND exclusif) : même fin.
        let ics = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:1\nSUMMARY:Salon\nDTSTART;VALUE=DATE:20261205\nDTEND;VALUE=DATE:20261206\nEND:VEVENT\nEND:VCALENDAR"
        let ical = ICalParser.appointments(from: ics, now: maintenant, calendar: paris)
        XCTAssertEqual(ical.first?.end, rdv.first?.end)
        XCTAssertEqual(ical.first?.day, rdv.first?.day)
    }

    func testLaFenetreEstCelleDeLICal() {
        let rdv = PlanCalendrierMac.rendezVous([
            EvenementDuMac(titre: "Hier", debut: maintenant.addingTimeInterval(-13 * 3600), fin: maintenant),
            EvenementDuMac(titre: "Dans 44 jours", debut: maintenant.addingTimeInterval(44 * 86_400), fin: maintenant.addingTimeInterval(44 * 86_400 + 3600)),
            EvenementDuMac(titre: "Dans 46 jours", debut: maintenant.addingTimeInterval(46 * 86_400), fin: maintenant.addingTimeInterval(46 * 86_400 + 3600)),
        ], maintenant: maintenant, calendar: paris)
        XCTAssertEqual(rdv.map(\.title), ["Dans 44 jours"])
    }

    // MARK: La fusion avec l'iCal

    func testUnDoublonDeLICalNeSAfficheQuUneFois() {
        let ical = [Appointment(start: a(4, 9), end: a(4, 10), day: "Demain", time: "09:00", title: "Dentiste", place: "", source: "iCal")]
        let mac = [Appointment(start: a(4, 9), end: a(4, 10), day: "Demain", time: "09:00", title: " dentiste ", place: "", source: "Calendrier"),
                   Appointment(start: a(4, 9, 30), end: a(4, 10), day: "Demain", time: "09:30", title: "Dentiste", place: "", source: "Calendrier")]
        let f = PlanCalendrierMac.fusionner(ical: ical, mac: mac)
        XCTAssertEqual(f?.map(\.source), ["iCal", "Calendrier"], "même titre et même début : celui de l'iCal reste ; une autre heure n'est pas un doublon")
        XCTAssertNil(PlanCalendrierMac.fusionner(ical: nil, mac: nil))
        XCTAssertEqual(PlanCalendrierMac.fusionner(ical: nil, mac: mac)?.count, 2)
        XCTAssertEqual(PlanCalendrierMac.fusionner(ical: ical, mac: nil), ical)
    }

    // MARK: Le mur (AppModel), branché sur le factice

    private func modele(_ f: CalendrierFactice, actif: Bool = true) -> AppModel {
        let m = AppModel()
        let choix = ChoixCalendrierMac(defaults: defaults)
        choix.actif = actif
        m.choixCalendrier = choix
        m.fournisseurCalendrier = f
        return m
    }

    private func accorde() -> CalendrierFactice {
        let demain9h = Date().addingTimeInterval(86_400)
        return CalendrierFactice(acces: .accorde, liste: [CalendrierFactice.perso, CalendrierFactice.travail, CalendrierFactice.anniversaires],
                                 evenements: [
                                    EvenementDuMac(titre: "Dentiste", debut: demain9h, fin: demain9h.addingTimeInterval(3600), calendrier: "perso"),
                                    EvenementDuMac(titre: "Annulé", debut: demain9h, fin: demain9h.addingTimeInterval(3600), annule: true, calendrier: "travail"),
                                    EvenementDuMac(titre: "Anniversaire de Zoé", debut: demain9h, fin: demain9h.addingTimeInterval(86_400),
                                                   journeeEntiere: true, calendrier: "anniv"),
                                 ])
    }

    func testNonChoisiRienNeChange() async {
        let f = accorde()
        let m = modele(f, actif: false)
        await m.releverCalendrier(maintenant: Date())
        m.assemblerRdv()
        XCTAssertEqual(f.lectures, 0)
        XCTAssertEqual(m.etatCalendrier, .nonChoisi)
        XCTAssertEqual(m.display.calendrierMac, .nonChoisi)
        XCTAssertTrue(m.display.sansAgenda, "sans iCal ni calendrier choisi : la tuile dit comment brancher un agenda, comme avant")
    }

    func testAccordeLeCalendrierEstLuSansLesAnniversairesNiLesAnnules() async {
        let f = accorde()
        let m = modele(f)
        await m.releverCalendrier(maintenant: Date())
        XCTAssertEqual(f.lectures, 1)
        XCTAssertEqual(f.lusDans, ["perso", "travail"], "anniversaires exclus par défaut")
        XCTAssertEqual(m.display.appointments.map(\.title), ["Dentiste"])
        XCTAssertEqual(m.agenda, .lu)
        XCTAssertFalse(m.display.sansAgenda, "le calendrier choisi est une source : jamais « brancher un agenda »")
        XCTAssertEqual(m.display.calendrierMac, .ouvert)
        XCTAssertEqual(f.demandes, 0, "le mur ne demande jamais l'accès : seul le bouton des Réglages le fait")
    }

    func testChoisiEtAutoriseMaisPasEncoreLuLaTuileDitQuElleLit() {
        let m = modele(accorde())
        m.etatCalendrier = .ouvert
        m.assemblerRdv()
        XCTAssertTrue(m.display.attenteAgenda)
        XCTAssertFalse(m.display.sansAgenda)
        let vide = RdvTuilePlan.vide(attente: m.display.attenteAgenda, sansAgenda: m.display.sansAgenda, calendrier: m.display.calendrierMac)
        XCTAssertEqual(RdvTuilePlan.phrase(vide, calendrier: m.display.calendrierMac), "Je lis ton calendrier…")
    }

    func testLeDoublonDeLICalNeSAffichePasDeuxFois() async throws {
        let f = accorde()
        let m = modele(f)
        // L'iCal a déjà lu le même rendez-vous.
        m.agendaConfigure = true
        await m.releverCalendrier(maintenant: Date())
        let dentiste = try XCTUnwrap(m.display.appointments.first)
        m.rdvAgenda = [Appointment(start: dentiste.start, end: dentiste.end, day: dentiste.day, time: dentiste.time,
                                   title: "Dentiste", place: "", source: "iCal")]
        m.relectureAgenda.noter(succes: true, maintenant: Date(), cle: 1)
        m.assemblerRdv()
        XCTAssertEqual(m.display.appointments.count, 1)
        XCTAssertEqual(m.display.appointments.first?.source, "iCal")
    }

    func testRefuseLaTuileNeDitNiAucunNiBrancher() async {
        let f = CalendrierFactice(acces: .refuse)
        let m = modele(f)
        await m.releverCalendrier(maintenant: Date())
        m.assemblerRdv()
        XCTAssertEqual(m.display.calendrierMac, .aAutoriser)
        XCTAssertFalse(m.display.attenteAgenda, "refusé : rien ne viendra, pas d'attente sans fin")
        XCTAssertFalse(m.display.sansAgenda)
        let vide = RdvTuilePlan.vide(attente: false, sansAgenda: false, calendrier: .aAutoriser)
        XCTAssertEqual(vide, .calendrierAAutoriser)
        XCTAssertEqual(RdvTuilePlan.phrase(vide, calendrier: .aAutoriser), "Calendrier du Mac non autorisé.")
        XCTAssertEqual(f.lectures, 0)
        XCTAssertEqual(f.demandes, 0)
    }

    func testNonDemandeLeMurNOuvreJamaisLInvite() async {
        let f = CalendrierFactice(acces: .nonDemande)
        let m = modele(f)
        await m.releverCalendrier(maintenant: Date())
        XCTAssertEqual(f.demandes, 0)
        XCTAssertEqual(m.etatCalendrier, .aAutoriser)
    }

    func testUnChangementDansLeSystemeFaitRelire() async {
        let f = accorde()
        let m = modele(f)
        await m.releverCalendrier(maintenant: Date())
        await m.releverCalendrier(maintenant: Date())
        XCTAssertEqual(f.lectures, 1, "dans sa cadence, rien n'est relu")
        f.signalerChangement()
        XCTAssertEqual(f.lectures, 1, "le rappel ne lit rien lui-même (aucune boucle)")
        await m.releverCalendrier(maintenant: Date())
        XCTAssertEqual(f.lectures, 2)
    }

    // MARK: Revue AVAL #72 (H2, L3, L4)

    /// H2 : le calendrier du Mac, SEULE source, décoché : ses rendez-vous quittent la liste et l'alerte RDV tout de suite (avant,
    /// `AssemblageRdv` gardait la liste affichée faute d'aucune source connue, jusqu'au relancement).
    func testDecocherLaSeuleSourceRetireAussitotSesRendezVousEtLAlerte() async throws {
        let dans10min = Date().addingTimeInterval(600)
        let f = CalendrierFactice(acces: .accorde, liste: [CalendrierFactice.perso],
                                  evenements: [EvenementDuMac(titre: "Dentiste", debut: dans10min, fin: dans10min.addingTimeInterval(3600),
                                                              calendrier: "perso")])
        let m = modele(f)
        await m.releverCalendrier(maintenant: Date())
        XCTAssertEqual(m.display.appointments.map(\.title), ["Dentiste"])
        XCTAssertTrue(Alertes.detecter(m.display, now: Date()).contains { $0.ref == .natif(.rdv) }, "dans 10 min : alerte")

        m.choixCalendrier.actif = false
        // L'interrupteur est suivi (pas besoin d'attendre le relevé de 10 s) : un saut de tour suffit.
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(m.display.appointments, [], "retiré aussitôt, sans relevé")
        XCTAssertFalse(Alertes.detecter(m.display, now: Date()).contains { $0.ref == .natif(.rdv) }, "plus d'alerte RDV")
        // Les relevés suivants ne le font pas revenir (aucune source connue : la liste affichée, vide, reste).
        await m.releverCalendrier(maintenant: Date())
        m.assemblerRdv()
        XCTAssertEqual(m.display.appointments, [])
        XCTAssertEqual(m.display.calendrierMac, .nonChoisi)
    }

    /// R2 (re-revue Codex #72) : l'alerte RDV DÉJÀ active (le rendez-vous en grande case) se lève au battement qui suit le
    /// décochage, sans la tenue de 60 s. Prouvé sur ce que le mur MONTRE (`resultat`), pas sur la détection.
    func testDecocherLeveAussitotLAlerteDejaAfficheeSansLaTenue() async throws {
        let dans10min = Date().addingTimeInterval(600)
        let f = CalendrierFactice(acces: .accorde, liste: [CalendrierFactice.perso],
                                  evenements: [EvenementDuMac(titre: "Dentiste", debut: dans10min, fin: dans10min.addingTimeInterval(3600),
                                                              calendrier: "perso")])
        let m = modele(f)
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent("mur-r2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let mur = ModeleDispositionMur(magasin: MagasinDispositionMur(fichier: dossier.appendingPathComponent("mur.json")),
                                       preferencesP3: nil, murNeuf: .parDefaut)
        let rdv = WidgetRef.natif(.rdv)
        let rangee = try XCTUnwrap(mur.disposition.pose(rdv))
        await m.releverCalendrier(maintenant: Date())
        let t = Date()
        mur.battre(m.display, now: t)
        XCTAssertNotEqual(mur.resultat.disposition.pose(rdv), rangee, "dans 10 min : le rendez-vous prend la grande case")

        m.choixCalendrier.actif = false
        for _ in 0..<5 { await Task.yield() }
        mur.battre(m.display, now: t.addingTimeInterval(1))
        XCTAssertEqual(mur.resultat.disposition.pose(rdv), rangee, "la source retirée : rendu à sa place au battement suivant")
        XCTAssertFalse(mur.alertesEffectives.contains { $0.ref == rdv })

        // La tenue vaut toujours pour une donnée qui disparaît D'ELLE-MÊME : sans retrait, une alerte finie reste 60 s.
        let tenue = ModeleDispositionMur(magasin: MagasinDispositionMur(fichier: dossier.appendingPathComponent("autre.json")),
                                         preferencesP3: nil, murNeuf: .parDefaut)
        var avecRdv = m.display
        avecRdv.retraitsDeSource = [:]
        avecRdv.appointments = [Appointment(start: dans10min, end: dans10min.addingTimeInterval(3600), day: "", time: "",
                                            title: "Dentiste", place: "", source: "iCal")]
        tenue.battre(avecRdv, now: t)
        var sans = avecRdv
        sans.appointments = []
        tenue.battre(sans, now: t.addingTimeInterval(1))
        XCTAssertTrue(tenue.alertesEffectives.contains { $0.ref == rdv }, "sans retrait : tenue 60 s, comme avant")
    }

    /// H2 : l'accès retiré pendant que le calendrier est choisi : ses rendez-vous partent aussi, la tuile dit « non autorisé ».
    func testLAccesRetireRetireSesRendezVous() async {
        let f = accorde()
        let m = modele(f)
        await m.releverCalendrier(maintenant: Date())
        XCTAssertFalse(m.display.appointments.isEmpty)
        f.acces = .refuse
        await m.releverCalendrier(maintenant: Date())
        XCTAssertEqual(m.display.appointments, [])
        XCTAssertEqual(m.display.calendrierMac, .aAutoriser)
    }

    /// L3 : un seul abonnement par modèle, rendu quand la source n'est plus choisie.
    func testUnSeulAbonnementParModeleRetireASaFin() async {
        let f = accorde()
        let m = modele(f)
        await m.releverCalendrier(maintenant: Date())
        await m.releverCalendrier(maintenant: Date())
        XCTAssertEqual(f.nombreAbonnes, 1)
        let autre = modele(f)
        await autre.releverCalendrier(maintenant: Date())
        XCTAssertEqual(f.nombreAbonnes, 2, "un par modèle")
        m.choixCalendrier.actif = false
        await m.releverCalendrier(maintenant: Date())
        XCTAssertEqual(f.nombreAbonnes, 1, "décoché : l'abonnement de CE modèle est rendu")
    }

    /// L4 : la mise en rendez-vous hors du fil principal rend la même liste que la règle pure.
    func testLaMiseEnRendezVousHorsDuFilPrincipalRendLaMemeListe() async {
        let maintenant = Date()
        let evts = (0..<200).map { i in
            EvenementDuMac(titre: "R\(i)", debut: maintenant.addingTimeInterval(Double(i) * 3600),
                           fin: maintenant.addingTimeInterval(Double(i) * 3600 + 1800), annule: i % 7 == 0, calendrier: "perso")
        }
        let horsFil = await PlanCalendrierMac.rendezVousHorsDuFilPrincipal(evts, maintenant: maintenant)
        XCTAssertEqual(horsFil, PlanCalendrierMac.rendezVous(evts, maintenant: maintenant))
        let rien = await PlanCalendrierMac.rendezVousHorsDuFilPrincipal(nil, maintenant: maintenant)
        XCTAssertNil(rien)
    }

    // MARK: La page des réglages

    func testAutoriserDemandeUneFoisPuisRelit() async {
        let f = CalendrierFactice(acces: .nonDemande, liste: [CalendrierFactice.perso])
        let page = ModeleAgendaReglages(fournisseur: f)
        await page.relire()
        XCTAssertEqual(page.acces, .nonDemande)
        XCTAssertTrue(page.calendriers.isEmpty)
        await page.autoriser()
        XCTAssertEqual(f.demandes, 1)
        XCTAssertEqual(page.acces, .accorde)
        XCTAssertEqual(page.calendriers.map(\.id), ["perso"])
    }

    // MARK: Le vide de la tuile

    func testLesPhrasesDuVide() {
        XCTAssertEqual(RdvTuilePlan.vide(attente: false, sansAgenda: true), .sansAgenda)
        XCTAssertEqual(RdvTuilePlan.vide(attente: true, sansAgenda: false), .chargement)
        XCTAssertEqual(RdvTuilePlan.phrase(.chargement), "Chargement…")
        XCTAssertEqual(RdvTuilePlan.phrase(.chargement, calendrier: .ouvert), "Je lis ton calendrier…")
        XCTAssertEqual(RdvTuilePlan.vide(attente: false, sansAgenda: false, calendrier: .ouvert), .aucunAVenir)
        // Choisi : jamais l'invitation à brancher, même si un état incohérent le demandait.
        XCTAssertNotEqual(RdvTuilePlan.vide(attente: false, sansAgenda: true, calendrier: .ouvert), .sansAgenda)
    }
}
