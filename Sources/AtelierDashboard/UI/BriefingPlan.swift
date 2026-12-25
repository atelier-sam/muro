import Foundation
import MonitorEngine

// MARK: - Plan du résumé du réveil (PUR et testé)
//
// 08/11 : « Le petit résumé initial s'anime très mal. Il affiche des choses qui rendent
// l'interface très moche. » Trois causes, chacune tenue ici et pas dans la vue :
// 1. Le résumé démarrait AVANT le premier chargement : « , — —, à . » et « Tous tes services
//    tournent. » sans rien avoir lu, puis les lignes changeaient de texte pendant l'animation.
//    → la vue fige UN plan, une fois les données là (ou au bout du délai), et chaque ligne a une
//    identité STABLE (`id`), jamais sa position.
// 2. « Aucun rendez-vous aujourd'hui. » suivi des RDV de DEMAIN sans le dire, et trois pannes
//    résumées en « Tout tourne, sauf X. » peint en vert.
//    → les RDV sont rangés par jour réel (date de début), les pannes toutes comptées, la teinte suit.
// 3. Aucune borne de hauteur : chaque ligne a une hauteur FIXE (`hauteur(_:)`), la vue la pose
//    telle quelle, et le plan retire des RDV listés jusqu'à tenir dans le budget.

/// Une source attendue avant de parler, montrée pendant l'attente du réveil.
struct BriefingChargement: Identifiable, Equatable, Sendable {
    enum Etat: Equatable, Sendable { case enCours, lue, manquee }
    let id: String
    let texte: String
    let etat: Etat
}

/// Une ligne du résumé. `id` est sémantique (« services », « rdv-<id> »…) : une donnée qui
/// change ne fait jamais glisser le texte d'une autre ligne dans une vue déjà animée.
struct BriefingLigne: Identifiable, Equatable, Sendable {
    enum Teinte: Equatable, Sendable { case panne, doute, bien, inconnu }
    enum Style: Equatable, Sendable {
        case salut             // « Bonjour Camille. »
        case entete            // le résumé des RDV du jour
        case etat(Teinte)      // l'état des services, une pastille de couleur devant
        case element           // un RDV, ou la ligne de demain
        case note              // « …et 3 autres aujourd'hui. »
    }
    let id: String
    let texte: String
    let style: Style
}

/// Ce que l'on sait de l'agenda au moment de parler. Une liste VIDE n'est « aucun rendez-vous »
/// que si au moins une source a répondu (revue 2d6829a, MED 2 : sans réseau, `fetch() ?? []`
/// devenait « Aucun rendez-vous aujourd'hui. »).
enum EtatAgenda: Equatable, Sendable {
    case attente        // pas encore lu
    case lu             // au moins une source configurée a répondu
    case indisponible   // toutes les sources configurées ont échoué
    case absent         // aucune source configurée

    static func apres(lectures reussies: [Bool]) -> EtatAgenda {
        if reussies.isEmpty { return .absent }
        return reussies.contains(true) ? .lu : .indisponible
    }

    /// Une entrée par source CONFIGURÉE : nil = jamais tentée, true = liste valable, false = ratée
    /// (ou périmée). Une source pas encore tentée fait attendre le résumé.
    static func depuis(_ sources: [Bool?]) -> EtatAgenda {
        if sources.contains(where: { $0 == nil }) { return .attente }
        return apres(lectures: sources.compactMap { $0 })
    }
}

enum BriefingPlan {

    /// Attente au plus des données (agenda lu ET services réconciliés) avant de parler. L'attente se
    /// VOIT (une ligne par source, cochée à l'arrivée) : elle peut durer un peu. 7 s laissaient l'écran vide trop longtemps (24/12).
    static let attenteChargement: Double = 5
    /// Quand l'attente s'est montrée, elle reste au moins ce temps (jamais un éclair illisible)…
    static let attenteMinimale: Double = 1.6
    /// …et la dernière coche reste visible ce temps avant que le résumé ne prenne la place.
    static let graceCoche: Double = 0.6
    /// Les lignes d'attente s'effacent pendant ce temps, puis la salutation glisse.
    static let departDesAttentes: Double = 0.16
    /// Toutes les lignes sont montées en ce temps au plus (08/11 : « un peu trop rapide »).
    static let montee: Double = 3.2
    /// Réponse du ressort d'une ligne qui monte.
    static let ressort: Double = 0.85
    static let lectureMaximale: Double = 11
    /// Durée la plus longue possible du résumé : attente + coche + montée + dernier ressort + lecture.
    /// Le filet de `RootView` s'en déduit, il ne coupe jamais un résumé en cours.
    static var dureeMaximale: Double { attenteChargement + graceCoche + departDesAttentes + montee + ressort + lectureMaximale }

    /// Ni l'agenda ni les services ne sont arrivés : le résumé n'aurait qu'un « pas encore confirmé » à dire. Une surveillance en
    /// pause ou périmée, elle, se dit.
    static func rienADire(agenda: EtatAgenda, servicesConfirmes: Bool, aveugle: Bool, perime: Bool) -> Bool {
        !servicesConfirmes && !aveugle && !perime && (agenda == .attente || agenda == .absent)
    }

    /// Délai avant de figer le plan, une fois les données prêtes. Prêtes dès l'apparition : tout de
    /// suite (aucune attente montrée). Sinon l'attente reste lisible : au moins `attenteMinimale`
    /// depuis l'apparition, et la dernière coche vue pendant `graceCoche`.
    static func delaiAvantDeFiger(pretesDesLApparition: Bool, ecoule: Double) -> Double {
        pretesDesLApparition ? 0 : max(graceCoche, attenteMinimale - ecoule)
    }

    /// Les sources attendues, dans l'ordre où `refresh` les lit (météo, agenda, services).
    /// - Parameter meteo: nil = pas encore tentée, true = lue, false = ratée.
    static func chargements(meteo: Bool?, agenda: EtatAgenda, servicesConfirmes: Bool) -> [BriefingChargement] {
        let m: BriefingChargement
        switch meteo {
        case nil: m = .init(id: "attente-meteo", texte: L("Je regarde la météo…"), etat: .enCours)
        case true?: m = .init(id: "attente-meteo", texte: L("Météo lue."), etat: .lue)
        case false?: m = .init(id: "attente-meteo", texte: L("Météo indisponible."), etat: .manquee)
        }
        let a: BriefingChargement
        switch agenda {
        case .attente: a = .init(id: "attente-agenda", texte: L("Je lis ton agenda…"), etat: .enCours)
        case .lu: a = .init(id: "attente-agenda", texte: L("Agenda lu."), etat: .lue)
        case .indisponible: a = .init(id: "attente-agenda", texte: L("Agenda illisible."), etat: .manquee)
        case .absent: a = .init(id: "attente-agenda", texte: L("Aucun agenda à lire."), etat: .lue)
        }
        let s: BriefingChargement = servicesConfirmes
            ? .init(id: "attente-services", texte: L("Services vérifiés."), etat: .lue)
            : .init(id: "attente-services", texte: L("Je vérifie les services…"), etat: .enCours)
        return [m, a, s]
    }

    /// Hauteur réservée à chaque style, au canevas 960×540. La vue pose CETTE hauteur
    /// (`frame(height:)`, une ligne, texte réduit au besoin) : le calcul du budget est la vérité.
    static func hauteur(_ s: BriefingLigne.Style) -> CGFloat {
        switch s {
        case .salut: return 44   // Inter 34 pt mesure 41 pt
        case .entete: return 42
        case .etat, .element: return 30
        case .note: return 24
        }
    }
    static let espacement: CGFloat = 10

    // L'heure en grand, puis le jour dessous (23/12) : la première chose qu'on voit, et la même heure ira se poser sur le mur.
    static let corpsHeure: CGFloat = 104
    /// Le jour monte pendant que les chiffres roulent encore.
    static let delaiDuJour = 0.25
    /// Inter 104 pt mesure 126 pt, le jour 27 pt.
    static let hauteurHeure: CGFloat = 154
    static let margeHaute: CGFloat = 26
    /// Canevas 540 pt moins la marge du bas (40), l'heure et son jour, et un peu d'air (16).
    static let budgetParDefaut: CGFloat = 540 - 40 - margeHaute - hauteurHeure - 16

    static func hauteurTotale(_ l: [BriefingLigne]) -> CGFloat {
        l.map { hauteur($0.style) }.reduce(0, +) + espacement * CGFloat(max(l.count - 1, 0))
    }

    /// - Parameters:
    ///   - agenda: ce qu'on sait de l'agenda ; seul `.lu` permet de parler des rendez-vous.
    ///   - servicesConfirmes: la réconciliation avec le serveur a eu lieu. Sinon des pannes peuvent être
    ///     de faux « docker missing » : on ne les peint pas en rouge.
    ///   - aveugle, perime: la surveillance est en pause, ou son état ne se croit plus.
    /// « Bonjour Camille. » avec un prénom, « Bonjour. » sans prénom : le prénom est un paramètre du produit (P4).
    static var ligneDuSalut: BriefingLigne {
        BriefingLigne(id: "salut", texte: IdentiteProduit.courante.salut + ".", style: .salut)
    }

    static func lignes(_ d: DisplayState, agenda: EtatAgenda, servicesConfirmes: Bool = true,
                       aveugle: Bool = false, perime: Bool = false,
                       maintenant: Date = Date(), calendrier: Calendar = .current,
                       budget: CGFloat = budgetParDefaut) -> [BriefingLigne] {
        var tete: [BriefingLigne] = [ligneDuSalut]
        tete.append(services(d, confirmes: servicesConfirmes, aveugle: aveugle, perime: perime))
        switch agenda {
        case .attente, .absent: return tete
        case .indisponible:
            return tete + [BriefingLigne(id: "rdv-resume", texte: L("Je n'ai pas pu lire l'agenda."), style: .element)]
        case .lu: break
        }

        let rdv = RangementRdv(d.appointments, maintenant: maintenant, calendrier: calendrier)
        let resume: BriefingLigne
        switch rdv.aujourdhui.count {
        case 0 where rdv.finis > 0:
            resume = BriefingLigne(id: "rdv-resume", texte: L("Plus de rendez-vous aujourd'hui."), style: .entete)
        case 0: resume = BriefingLigne(id: "rdv-resume", texte: L("Aucun rendez-vous aujourd'hui."), style: .entete)
        case 1: resume = BriefingLigne(id: "rdv-resume", texte: L("Tu as un rendez-vous aujourd'hui."), style: .entete)
        case let n: resume = BriefingLigne(id: "rdv-resume", texte: L("Tu as \(n) rendez-vous aujourd'hui."), style: .entete)
        }
        let suite = ligneSuivante(rdv)   // demain, ou le prochain plus loin

        // Ce qui est TOUJOURS dit, puis autant de RDV du jour que le budget en laisse.
        let fixes = tete + [resume] + (suite.map { [$0] } ?? [])
        var vus: [String: Int] = [:]
        let items = rdv.aujourdhui.map { a -> BriefingLigne in
            // Deux RDV identiques (même source, début et titre : « Rendez-vous » Square sans client
            // résolu) auraient le même id dans le ForEach : on compte les occurrences.
            let n = vus[a.id, default: 0]; vus[a.id] = n + 1
            return BriefingLigne(id: "rdv-\(a.id)#\(n)",
                                 texte: "\(heure(a, maintenant: maintenant, calendrier: calendrier))  \(a.title)",
                                 style: .element)
        }
        var garde = items.count
        while garde > 0 {
            let reste = items.count - garde
            let essai = fixes + Array(items.prefix(garde)) + (reste > 0 ? [noteReste(reste)] : [])
            if hauteurTotale(essai) <= budget { break }
            garde -= 1
        }
        let reste = items.count - garde
        var l = tete + [resume] + Array(items.prefix(garde))
        if reste > 0, hauteurTotale(fixes + [noteReste(reste)]) <= budget { l.append(noteReste(reste)) }
        if let suite { l.append(suite) }
        return l
    }

    // MARK: Rythme de l'animation

    /// Décalage d'entrée de la ligne `i` : 0,45 s entre deux lignes, l'ensemble en `montee` au plus
    /// quel que soit le nombre de lignes (08/11 : 0,3 s par ligne, trop rapide pour lire).
    static func delai(_ i: Int, sur total: Int) -> Double {
        guard total > 1 else { return 0 }
        return Double(i) * min(0.45, montee / Double(total - 1))
    }

    /// Temps à l'écran une fois la dernière ligne posée : environ une seconde par ligne (une ligne
    /// fait 5 à 10 mots), entre 4,5 et 11 s. Toucher l'écran passe au tableau de bord.
    static func lecture(_ total: Int) -> Double { min(lectureMaximale, max(4.5, 2.5 + 1.0 * Double(total))) }

    // MARK: Morceaux

    /// Sous l'heure en grand : le jour, puis la météo quand on la sait.
    static func ligneDuJour(_ d: DisplayState) -> String? {
        let date = d.dayLabel
        guard !date.isEmpty else { return nil }
        let meteoConnue = d.weather.temp != "—" && !d.weather.temp.isEmpty
        guard meteoConnue else { return date.prefix(1).uppercased() + date.dropFirst() + "." }
        let lieu = d.weather.place.isEmpty ? "" : L(" à \(d.weather.place)")
        return date.prefix(1).uppercased() + date.dropFirst() + " · \(d.weather.temp)\(lieu)."
    }

    static func services(_ d: DisplayState, confirmes: Bool = true, aveugle: Bool, perime: Bool) -> BriefingLigne {
        func l(_ t: String, _ teinte: BriefingLigne.Teinte) -> BriefingLigne {
            BriefingLigne(id: "services", texte: t, style: .etat(teinte))
        }
        if aveugle { return l(L("La surveillance des services est en pause."), .doute) }
        if perime { return l(L("L'état des services n'est plus à jour."), .doute) }
        guard !d.services.isEmpty else { return l(L("Je n'ai pas encore l'état des services."), .inconnu) }
        let pannes = d.services.filter { $0.status == .down }.map(\.name)
        let doutes = d.services.filter { $0.status == .warn }.map(\.name)
        if !pannes.isEmpty && !confirmes {
            return l(L("L'état des services n'est pas encore confirmé."), .doute)
        }
        if !pannes.isEmpty {
            let plus = doutes.isEmpty ? "" : L(", \(doutes.count) à surveiller")
            let variantes = (0...2).reversed().map { noms in
                pannes.count == 1 && noms > 0 ? L("\(pannes[0]) est en panne")
                    : pannes.count == 2 && noms == 2 ? L("\(pannes[0]) et \(pannes[1]) sont en panne")
                    : noms == 0 ? (pannes.count > 1 ? L("\(pannes.count) services en panne") : L("1 service en panne"))
                    : L("\(pannes.count) services en panne : \(enumerer(pannes, noms: noms))")
            }.map { $0 + plus + "." }
            return l(premiereQuiTient(variantes), .panne)
        }
        if !doutes.isEmpty {
            let variantes = (0...2).reversed().map { noms in
                doutes.count == 1 && noms > 0 ? L("\(doutes[0]) est à surveiller.")
                    : noms == 0 ? (doutes.count > 1 ? L("\(doutes.count) services à surveiller.") : L("1 service à surveiller."))
                    : L("\(doutes.count) services à surveiller : \(enumerer(doutes, noms: noms)).")
            }
            return l(premiereQuiTient(variantes), .doute)
        }
        return l(d.services.count == 1 ? L("Ton service tourne.") : L("Tes \(d.services.count) services tournent."), .bien)
    }

    /// Longueur au-delà de laquelle la ligne d'état serait coupée (≈ 830 pt en Inter 23) :
    /// on retire des noms plutôt que de perdre la fin (« , 2 à surveiller » disparaissait).
    static let longueurEtat = 70

    static func premiereQuiTient(_ variantes: [String]) -> String {
        variantes.first { $0.count <= longueurEtat } ?? variantes.last ?? ""
    }

    /// `noms` noms au plus (2 par défaut), puis le compte : « a, b et 3 autres », « a et 4 autres ».
    static func enumerer(_ tous: [String], noms: Int = 2) -> String {
        let montres = Array(tous.prefix(max(noms, 1)))
        let r = tous.count - montres.count
        if r == 0 {
            return montres.count == 2 ? L("\(montres[0]) et \(montres[1])") : montres.joined(separator: ", ")
        }
        let cites = montres.joined(separator: ", ")
        return r > 1 ? L("\(cites) et \(r) autres") : L("\(cites) et 1 autre")
    }

    private static func noteReste(_ n: Int) -> BriefingLigne {
        BriefingLigne(id: "rdv-reste", texte: n > 1 ? L("…et \(n) autres aujourd'hui.") : L("…et 1 autre aujourd'hui."), style: .note)
    }

    /// Commencé avant aujourd'hui et pas fini : « En cours » (son heure d'hier se lirait « ce soir »).
    static func heure(_ a: Appointment, maintenant: Date, calendrier: Calendar) -> String {
        if a.start != .distantPast, a.start < calendrier.startOfDay(for: maintenant) { return L("En cours") }
        guard !a.time.isEmpty else { return L("Journée") }
        // Sans fin connue, on ne sait pas s'il dure encore : son heure.
        return a.inProgress(maintenant) && a.end != .distantFuture ? L("En cours") : a.time
    }

    private static func ligneSuivante(_ r: RangementRdv) -> BriefingLigne? {
        if !r.demain.isEmpty {
            let n = r.demain.count
            let combien = n == 1 ? L("un rendez-vous") : L("\(n) rendez-vous")
            // Le premier qui a une HEURE : un événement « toute la journée » commence à 00:00 et
            // effaçait le « dès 09:00 ».
            let premier = r.demain.filter { !$0.time.isEmpty }.min { $0.start < $1.start }
            let quand = premier.map { n == 1 ? L(", à \($0.time)") : L(", dès \($0.time)") } ?? ""
            return BriefingLigne(id: "rdv-suite", texte: L("Demain : \(combien)\(quand)."), style: .element)
        }
        guard r.aujourdhui.isEmpty, let p = r.plusTard.min(by: { $0.start < $1.start }) else { return nil }
        let quand = p.time.isEmpty ? p.day : L("\(p.day) à \(p.time)")
        return BriefingLigne(id: "rdv-suite", texte: L("Prochain : \(quand), \(p.title)."), style: .element)
    }
}

/// RDV rangés par jour RÉEL de début. L'étiquette `day` (« Auj. », « Demain ») est calculée au
/// moment de la lecture et vieillit à minuit ; elle ne sert que si la date manque (fixtures).
struct RangementRdv {
    var aujourdhui: [Appointment] = []
    var demain: [Appointment] = []
    var plusTard: [Appointment] = []
    /// Ceux d'aujourd'hui déjà terminés : la tuile ne les montre plus, le résumé non plus (24/12 : à 18 h 38, il annonçait celui de 10 h).
    var finis = 0

    init(_ rdv: [Appointment], maintenant: Date, calendrier: Calendar) {
        let demainDate = calendrier.date(byAdding: .day, value: 1, to: maintenant) ?? maintenant
        for a in rdv {
            if a.start == .distantPast {
                switch a.day {
                case L("Auj."): aujourdhui.append(a)
                case L("Demain"): demain.append(a)
                default: plusTard.append(a)
                }
            } else if a.ended(maintenant) {
                if calendrier.isDate(a.start, inSameDayAs: maintenant) { finis += 1 }
            } else if calendrier.isDate(a.start, inSameDayAs: maintenant) || a.inProgress(maintenant) {
                aujourdhui.append(a)
            } else if calendrier.isDate(a.start, inSameDayAs: demainDate) {
                demain.append(a)
            } else if a.start > maintenant {
                plusTard.append(a)
            }
        }
    }
}
