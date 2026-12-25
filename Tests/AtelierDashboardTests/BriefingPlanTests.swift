import XCTest
import SwiftUI
import AppKit
@testable import AtelierDashboard

/// Contrat du résumé du réveil (retour du 08/11 : « s'anime très mal… rend l'interface très moche »).
final class BriefingPlanTests: XCTestCase {
    private var cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Paris")!; return c }()
    private lazy var maintenant: Date = cal.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 7, minute: 42))!

    private func rdv(jour: Int, heure: Int, _ titre: String, etiquette: String = "?") -> Appointment {
        let debut = cal.date(byAdding: .day, value: jour, to: cal.startOfDay(for: maintenant))!.addingTimeInterval(Double(heure) * 3600)
        return Appointment(start: debut, end: debut.addingTimeInterval(1800), day: etiquette,
                           time: String(format: "%02d:00", heure), title: titre, place: "", source: "iCal")
    }

    private func etat(_ services: [ServiceItem], rdv: [Appointment] = []) -> DisplayState {
        var d = DisplayState.mock
        d.services = services; d.appointments = rdv
        d.dayLabel = "dimanche 8 novembre"; d.clock = "07:42"
        return d
    }
    private func ok(_ n: String) -> ServiceItem { .init(name: n, status: .ok, meta: "", log: nil) }
    private func panne(_ n: String) -> ServiceItem { .init(name: n, status: .down, meta: "", log: nil) }
    private func doute(_ n: String) -> ServiceItem { .init(name: n, status: .warn, meta: "", log: nil) }

    private func plan(_ d: DisplayState, agenda: EtatAgenda = .lu, confirmes: Bool = true,
                      budget: CGFloat = BriefingPlan.budgetParDefaut) -> [BriefingLigne] {
        BriefingPlan.lignes(d, agenda: agenda, servicesConfirmes: confirmes,
                            maintenant: maintenant, calendrier: cal, budget: budget)
    }
    private func texte(_ l: [BriefingLigne], _ id: String) -> String? { l.first { $0.id == id }?.texte }

    // Le cas vécu : rien aujourd'hui, beaucoup demain. Jamais un RDV de demain listé comme du jour.
    func testBeaucoupDeRdvDemainSontDitsDemainEtPasListesCommeDuJour() {
        let demain = (0..<8).map { rdv(jour: 1, heure: 8 + $0, "Client \($0)") }
        let l = plan(etat([ok("a")], rdv: demain))
        XCTAssertEqual(l.first { $0.id == "rdv-resume" }?.texte, "Aucun rendez-vous aujourd'hui.")
        XCTAssertEqual(l.first { $0.id == "rdv-suite" }?.texte, "Demain : 8 rendez-vous, dès 08:00.")
        XCTAssertFalse(l.contains { $0.texte.contains("Client") }, "\(l.map(\.texte))")
    }

    func testToutesLesPannesSontCompteesEtPeintesEnPanne() {
        let l = plan(etat([panne("alpha"), panne("beta"), panne("gamma"), doute("delta"), doute("epsilon"), ok("zeta")]))
        let s = l.first { $0.id == "services" }
        XCTAssertEqual(s?.texte, "3 services en panne : alpha, beta et 1 autre, 2 à surveiller.")
        XCTAssertEqual(s?.style, .etat(.panne))
        XCTAssertEqual(plan(etat([panne("alpha")])).first { $0.id == "services" }?.texte, "alpha est en panne.")
        XCTAssertEqual(plan(etat([panne("a"), panne("b")])).first { $0.id == "services" }?.texte, "a et b sont en panne.")
    }

    // Noms longs : on retire des noms, jamais la fin de la phrase.
    func testNomsLongsRetiresAvantDeCouperLaFin() {
        // Deux noms dépasseraient : un seul nom, puis le compte.
        let s = plan(etat([panne("service-alpha"), panne("service-beta-avec-un-nom-long"), panne("c"), doute("d"), doute("e")]))
            .first { $0.id == "services" }!.texte
        XCTAssertLessThanOrEqual(s.count, BriefingPlan.longueurEtat, s)
        XCTAssertEqual(s, "3 services en panne : service-alpha et 2 autres, 2 à surveiller.")
        // Même un seul nom ne tient pas : le compte seul, la fin de phrase gardée.
        let long = String(repeating: "n", count: 50)
        XCTAssertEqual(plan(etat([panne(long), panne("b"), panne("c"), doute("d")])).first { $0.id == "services" }?.texte,
                       "3 services en panne, 1 à surveiller.")
        let tresLong = String(repeating: "x", count: 80)
        XCTAssertEqual(plan(etat([panne(tresLong)])).first { $0.id == "services" }?.texte, "1 service en panne.")
    }

    func testDoutesSeulsEtToutVaBien() {
        let d = plan(etat([doute("delta"), ok("x")])).first { $0.id == "services" }
        XCTAssertEqual(d?.texte, "delta est à surveiller."); XCTAssertEqual(d?.style, .etat(.doute))
        let b = plan(etat([ok("x"), ok("y")])).first { $0.id == "services" }
        XCTAssertEqual(b?.texte, "Tes 2 services tournent."); XCTAssertEqual(b?.style, .etat(.bien))
        XCTAssertEqual(texte(plan(etat([ok("x")])), "services"), "Ton service tourne.")
    }

    // Lancement : rien n'est lu. Plus de « , — —, à . » ni de « Tous tes services tournent. ».
    func testAvantLePremierChargementOnNeDitQueCeQuOnSait() {
        let l = plan(.empty, agenda: .attente, confirmes: false)
        XCTAssertEqual(l.map(\.id), ["salut", "services"])
        XCTAssertEqual(l[1].texte, "Je n'ai pas encore l'état des services.")
        XCTAssertEqual(l[1].style, .etat(.inconnu))
        // Délai dépassé avec des services lus : pas un mot des RDV (une liste vide n'est pas « aucun »).
        XCTAssertFalse(plan(etat([ok("a")]), agenda: .attente).contains { $0.id.hasPrefix("rdv") })
    }

    func testSurveillanceEnPauseOuPerimeeNeDitJamaisToutVaBien() {
        let d = etat([ok("a")])
        XCTAssertEqual(BriefingPlan.lignes(d, agenda: .lu, aveugle: true).first { $0.id == "services" }?.style, .etat(.doute))
        XCTAssertEqual(BriefingPlan.lignes(d, agenda: .lu, perime: true).first { $0.id == "services" }?.style, .etat(.doute))
    }

    func testBeaucoupDeRdvDuJourTiennentDansLeBudgetEtLeResteEstCompte() {
        let jour = (0..<12).map { rdv(jour: 0, heure: 8 + $0 % 12, "RDV \($0)") }
        let demain = (0..<3).map { rdv(jour: 1, heure: 9 + $0, "D \($0)") }
        for budget: CGFloat in [460, BriefingPlan.budgetParDefaut, 220] {
            let l = plan(etat([panne("a"), panne("b"), panne("c")], rdv: jour + demain), budget: budget)
            XCTAssertLessThanOrEqual(BriefingPlan.hauteurTotale(l), budget, "budget \(budget)")
            let listes = l.filter { $0.id.hasPrefix("rdv-iCal") }.count
            if budget >= BriefingPlan.budgetParDefaut { XCTAssertGreaterThan(listes, 0, "budget \(budget)") }   // 220 : la tête seule
            let reste = l.first { $0.id == "rdv-reste" }
            XCTAssertEqual(reste?.texte, "…et \(12 - listes) autres aujourd'hui.")
            XCTAssertEqual(l.last?.id, "rdv-suite")
            XCTAssertEqual(Set(l.map(\.id)).count, l.count, "identités uniques")
        }
        XCTAssertEqual(plan(etat([ok("a")], rdv: jour)).filter { $0.id.hasPrefix("rdv-iCal") }.count, 3,
                       "l'heure en grand prend de la place : trois rendez-vous, le reste compté")
    }

    // L'étiquette « Auj./Demain » vieillit à minuit : le jour réel de début fait foi.
    func testLeJourReelDeDebutPrimeSurLEtiquette() {
        let l = plan(etat([ok("a")], rdv: [rdv(jour: 0, heure: 10, "Réparation", etiquette: "Demain")]))
        XCTAssertEqual(l.first { $0.id == "rdv-resume" }?.texte, "Tu as un rendez-vous aujourd'hui.")
        XCTAssertTrue(l.contains { $0.texte == "10:00  Réparation" })
    }

    func testProchainRdvPlusLoinQuandRienAujourdhuiNiDemain() {
        let loin = rdv(jour: 4, heure: 15, "Diagnostic", etiquette: "Jeu. 12")
        XCTAssertEqual(plan(etat([ok("a")], rdv: [loin])).first { $0.id == "rdv-suite" }?.texte,
                       "Prochain : Jeu. 12 à 15:00, Diagnostic.")
        // Le plus PROCHE, pas le premier de la liste.
        let plusLoin = rdv(jour: 6, heure: 9, "Plus loin", etiquette: "Dim. 14")
        XCTAssertEqual(texte(plan(etat([ok("a")], rdv: [plusLoin, loin])), "rdv-suite"), "Prochain : Jeu. 12 à 15:00, Diagnostic.")
    }

    func testLigneDuJourSansMeteoInventee() {
        var d = etat([])
        d.weather = .init(icon: "ellipsis", temp: "—", place: "")
        XCTAssertEqual(BriefingPlan.ligneDuJour(d), "Dimanche 8 novembre.")
        d.weather = .init(icon: "sun.max.fill", temp: "6°", place: "Annecy")
        XCTAssertEqual(BriefingPlan.ligneDuJour(d), "Dimanche 8 novembre · 6° à Annecy.")
        XCTAssertNil(BriefingPlan.ligneDuJour(.empty))
    }

    // Retour du 08/11 : « un peu trop rapide ». 0,45 s entre deux lignes, la montée bornée, environ une
    // seconde de lecture par ligne.
    func testLeRythmeLaisseLeTempsDeLire() {
        for n in 1...14 {
            XCTAssertLessThanOrEqual(BriefingPlan.delai(n - 1, sur: n), BriefingPlan.montee + 1e-9)
            XCTAssert((4.5...BriefingPlan.lectureMaximale).contains(BriefingPlan.lecture(n)))
        }
        XCTAssertEqual(BriefingPlan.delai(0, sur: 1), 0)
        XCTAssertEqual(BriefingPlan.delai(1, sur: 5), 0.45, accuracy: 1e-9)
        XCTAssertEqual(BriefingPlan.lecture(6), 8.5, accuracy: 1e-9)
    }

    // L'attente se montre source par source, dans l'ordre de lecture de `refresh`.
    func testLesLignesDAttenteDisentChaqueSource() {
        let rien = BriefingPlan.chargements(meteo: nil, agenda: .attente, servicesConfirmes: false)
        XCTAssertEqual(rien.map(\.id), ["attente-meteo", "attente-agenda", "attente-services"])
        XCTAssertEqual(rien.map(\.etat), [.enCours, .enCours, .enCours])
        XCTAssertEqual(rien.map(\.texte), ["Je regarde la météo…", "Je lis ton agenda…", "Je vérifie les services…"])
        let tout = BriefingPlan.chargements(meteo: true, agenda: .lu, servicesConfirmes: true)
        XCTAssertEqual(tout.map(\.etat), [.lue, .lue, .lue])
        XCTAssertEqual(tout.map(\.id), rien.map(\.id))   // mêmes ids : la ligne change, elle ne saute pas
        let rate = BriefingPlan.chargements(meteo: false, agenda: .indisponible, servicesConfirmes: true)
        XCTAssertEqual(rate.map(\.etat), [.manquee, .manquee, .lue])
        XCTAssertEqual(BriefingPlan.chargements(meteo: true, agenda: .absent, servicesConfirmes: true)[1].texte,
                       "Aucun agenda à lire.")
    }

    // Prêtes dès l'apparition : rien à montrer. Sinon l'attente reste lisible, jamais un éclair.
    func testLAttenteMontreeResteLisible() {
        XCTAssertEqual(BriefingPlan.delaiAvantDeFiger(pretesDesLApparition: true, ecoule: 0), 0)
        XCTAssertEqual(BriefingPlan.delaiAvantDeFiger(pretesDesLApparition: false, ecoule: 0.2),
                       BriefingPlan.attenteMinimale - 0.2, accuracy: 1e-9)
        XCTAssertEqual(BriefingPlan.delaiAvantDeFiger(pretesDesLApparition: false, ecoule: 5),
                       BriefingPlan.graceCoche, accuracy: 1e-9)
    }

    // Rien n'est arrivé à temps : on passe au mur. Dès qu'une chose est sue, elle se dit.
    func testSansRienASavoirLeResumeNeParlePas() {
        func rien(_ a: EtatAgenda, services: Bool = false, aveugle: Bool = false, perime: Bool = false) -> Bool {
            BriefingPlan.rienADire(agenda: a, servicesConfirmes: services, aveugle: aveugle, perime: perime)
        }
        XCTAssertTrue(rien(.attente))
        XCTAssertTrue(rien(.absent))
        XCTAssertFalse(rien(.lu))
        XCTAssertFalse(rien(.indisponible), "un agenda illisible se dit")
        XCTAssertFalse(rien(.attente, services: true))
        XCTAssertFalse(rien(.attente, aveugle: true))
        XCTAssertFalse(rien(.attente, perime: true))
    }

    // MARK: Revue 2d6829a

    // MED 2 : un agenda illisible n'est jamais « aucun rendez-vous ».
    func testAgendaIllisibleOuAbsentNeDitJamaisAucunRendezVous() {
        let ind = plan(etat([ok("a")]), agenda: .indisponible)
        XCTAssertEqual(texte(ind, "rdv-resume"), "Je n'ai pas pu lire l'agenda.")
        XCTAssertFalse(ind.contains { $0.texte.contains("Aucun") })
        XCTAssertFalse(plan(etat([ok("a")]), agenda: .absent).contains { $0.id.hasPrefix("rdv") })
        XCTAssertEqual(EtatAgenda.apres(lectures: []), .absent)
        XCTAssertEqual(EtatAgenda.apres(lectures: [false, false]), .indisponible)
        XCTAssertEqual(EtatAgenda.apres(lectures: [false, true]), .lu)
        // Une source configurée jamais tentée fait attendre ; tentées, la règle d'au-dessus.
        XCTAssertEqual(EtatAgenda.depuis([]), .absent)
        XCTAssertEqual(EtatAgenda.depuis([true, nil]), .attente)
        XCTAssertEqual(EtatAgenda.depuis([false, false]), .indisponible)
        XCTAssertEqual(EtatAgenda.depuis([false, true]), .lu)
    }

    // MED 1 : avant la réconciliation avec le serveur, des pannes peuvent être fausses : pas de rouge.
    func testPannesNonConfirmeesNeSontPasPeintesEnRouge() {
        let l = plan(etat([panne("a"), ok("b")]), confirmes: false)
        XCTAssertEqual(texte(l, "services"), "L'état des services n'est pas encore confirmé.")
        XCTAssertEqual(l.first { $0.id == "services" }?.style, .etat(.doute))
        XCTAssertEqual(texte(plan(etat([ok("b")]), confirmes: false), "services"), "Ton service tourne.")
    }

    // MED 3 : chaque branche du rangement, avec un témoin qui échouerait si la branche sautait.
    func testRangementEnCoursDepuisHierPasseJourneeEtEtiquette() {
        var hier = rdv(jour: -1, heure: 22, "Garde")
        hier.end = maintenant.addingTimeInterval(3600)                       // encore en cours
        let fini = rdv(jour: -1, heure: 9, "Fini hier")                       // terminé : écarté
        var journee = rdv(jour: 0, heure: 0, "Inventaire"); journee.time = ""
        journee.end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: maintenant))!  // comme l'iCal et Calendrier : minuit suivant
        let sansDate = Appointment(day: "Auj.", time: "16:00", title: "Fixture", place: "", source: "iCal")
        let r = RangementRdv([hier, fini, journee, sansDate], maintenant: maintenant, calendrier: cal)
        XCTAssertEqual(r.aujourdhui.map(\.title), ["Garde", "Inventaire", "Fixture"])
        XCTAssertTrue(r.demain.isEmpty && r.plusTard.isEmpty)
        let l = plan(etat([ok("a")], rdv: [hier, journee]))
        XCTAssertTrue(l.contains { $0.texte == "En cours  Garde" }, "\(l.map(\.texte))")
        XCTAssertTrue(l.contains { $0.texte == "Journée  Inventaire" })
        let demainSansDate = Appointment(day: "Demain", time: "", title: "X", place: "", source: "iCal")
        XCTAssertEqual(RangementRdv([demainSansDate], maintenant: maintenant, calendrier: cal).demain.count, 1)
    }

    /// 24/12, 18 h 38 : le réveil annonçait un rendez-vous de 10 h, que la tuile du mur ne montrait plus.
    func testUnRendezVousFiniNeSAnnoncePlus() {
        var fini = rdv(jour: 0, heure: 6, "Livraison")
        fini.end = maintenant.addingTimeInterval(-600)
        var enCours = rdv(jour: 0, heure: 7, "Visite")
        enCours.end = maintenant.addingTimeInterval(1800)
        let seul = plan(etat([ok("a")], rdv: [fini]))
        XCTAssertEqual(texte(seul, "rdv-resume"), "Plus de rendez-vous aujourd'hui.")
        XCTAssertFalse(seul.contains { $0.texte.contains("Livraison") })
        let deux = plan(etat([ok("a")], rdv: [fini, enCours]))
        XCTAssertEqual(texte(deux, "rdv-resume"), "Tu as un rendez-vous aujourd'hui.")
        XCTAssertTrue(deux.contains { $0.texte == "En cours  Visite" }, "\(deux.map(\.texte))")
        XCTAssertEqual(texte(plan(etat([ok("a")], rdv: [])), "rdv-resume"), "Aucun rendez-vous aujourd'hui.")
    }

    func testDemainDesLePremierRdvQuiAUneHeure() {
        var journee = rdv(jour: 1, heure: 0, "Salon"); journee.time = ""
        let l = plan(etat([ok("a")], rdv: [journee, rdv(jour: 1, heure: 9, "A"), rdv(jour: 1, heure: 11, "B")]))
        XCTAssertEqual(texte(l, "rdv-suite"), "Demain : 3 rendez-vous, dès 09:00.")
        XCTAssertEqual(texte(plan(etat([ok("a")], rdv: [journee])), "rdv-suite"), "Demain : un rendez-vous.")
    }

    func testDeuxRdvIdentiquesOntDesIdentitesDistinctes() {
        let a = rdv(jour: 0, heure: 10, "Rendez-vous")
        let l = plan(etat([ok("x")], rdv: [a, a]))
        XCTAssertEqual(Set(l.map(\.id)).count, l.count, "\(l.map(\.id))")
        XCTAssertEqual(l.filter { $0.texte == "10:00  Rendez-vous" }.count, 2)
    }

    // Le filet de RootView ne coupe jamais un résumé : il se déduit de la durée la plus longue.
    func testLeFiletDuMurDepasseLaDureeLaPlusLongueDuResume() {
        let pire = BriefingPlan.attenteChargement + BriefingPlan.graceCoche + (1...30).map {
            BriefingPlan.delai($0 - 1, sur: $0) + BriefingPlan.ressort + BriefingPlan.lecture($0)
        }.max()!
        XCTAssertLessThanOrEqual(pire, BriefingPlan.dureeMaximale + 1e-9)
        XCTAssertGreaterThan(RootView.filetBriefing, BriefingPlan.dureeMaximale)
    }

    // La hauteur RÉSERVÉE par style contre la hauteur MESURÉE du vrai dessin (police Inter chargée).
    @MainActor
    func testLaHauteurMesureeDeChaqueStyleTientDansSaReserve() {
        Fonts.register()
        XCTAssertTrue(Fonts.registered)
        let long = String(repeating: "Mesure de hauteur ÉÀÇ gjpqy ", count: 6)
        let styles: [BriefingLigne.Style] = [.salut, .entete, .element, .note, .etat(.panne)]
        for style in styles {
            let vue = BriefingLigneVue(l: BriefingLigne(id: "m", texte: long, style: style), p: .day)
                .frame(width: 852).fixedSize(horizontal: false, vertical: true)
            let hote = NSHostingView(rootView: vue)
            let h = hote.fittingSize.height
            XCTAssertLessThanOrEqual(h, BriefingPlan.hauteur(style), "\(style) : \(h) pt")
            XCTAssertGreaterThan(h, BriefingPlan.hauteur(style) * 0.6, "\(style) : mesure suspecte \(h) pt")
        }
        // La ligne d'attente occupe la réserve d'un élément.
        for c in BriefingPlan.chargements(meteo: nil, agenda: .lu, servicesConfirmes: false) {
            let hote = NSHostingView(rootView: BriefingChargementVue(c: c, p: .day)
                .frame(width: 852).fixedSize(horizontal: false, vertical: true))
            XCTAssertLessThanOrEqual(hote.fittingSize.height, BriefingPlan.hauteur(.element), c.id)
        }
    }
}
