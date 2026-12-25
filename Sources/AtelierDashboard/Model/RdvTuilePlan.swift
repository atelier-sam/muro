// RdvTuilePlan.swift
//
// Tout ce qui se CALCULE pour la tuile « Rendez-vous » : la disposition que la place permet, l'instant où en est un
// rendez-vous (journée entière, en cours, dans moins d'une heure), le mot du jour, les lignes qui tiennent et ce qui passe à
// « + N », la coupe d'un titre en fin de mot. Règles PURES (ni SwiftUI ni horloge cachée), testées : `RdvTuilePlanTests`.
//
// Pourquoi compter au lieu de laisser faire : la tuile sortait de l'écran par le bas quand elle empilait plus que sa case
// (28/11, 7 rendez-vous à venir). Chaque bloc a donc une hauteur FIXE, lue par la vue ET par la règle.
//
// La tuile répond à « qu'est-ce qui vient, et dans combien de temps ? » : l'heure est le seul grand chiffre, et le jour n'est
// écrit que s'il n'est pas aujourd'hui.

import Foundation
import CoreGraphics
import MonitorEngine

enum RdvTuilePlan {

    // MARK: Le vide

    static let policeVide: CGFloat = 16
    /// `SectionLabel` (police 13, composant commun à toutes les cartes).
    static let hauteurEnTete: CGFloat = 16
    static let hauteurVide: CGFloat = 20
    static let ecartVide: CGFloat = 10
    /// Sans agenda (P4b) : l'invitation (`InvitationTexte.agenda`) avec son bouton, à la hauteur de son gabarit tuile.
    static var hauteurSansAgenda: CGFloat { InvitationPlan.hauteurTuile }

    /// Ce que dit une tuile (ou la carte) sans rendez-vous. UNE règle pour la tuile, sa petite forme et la carte plein écran.
    enum Vide: Equatable {
        /// Aucune source configurée n'a encore été lue.
        case chargement
        /// Au moins une source est configurée et rien n'est à venir.
        case aucunAVenir
        /// AUCUNE source configurée (P4b) : la tuile dit comment brancher un agenda.
        case sansAgenda
        /// Le calendrier du Mac est choisi mais pas autorisé (A5) : « rien » mentirait (rien n'a été lu).
        case calendrierAAutoriser
    }

    /// Pur, testé. Sans source configurée, rien n'est jamais « en chargement ». Le calendrier du Mac choisi est une source (A5).
    static func vide(attente: Bool, sansAgenda: Bool, calendrier: EtatCalendrierMur = .nonChoisi) -> Vide {
        if sansAgenda && calendrier == .nonChoisi { return .sansAgenda }
        if attente { return .chargement }
        return calendrier == .aAutoriser ? .calendrierAAutoriser : .aucunAVenir
    }

    /// Les phrases du vide.
    static let phraseChargement = L("Chargement…")
    static let phraseAucunAVenir = L("Aucun rendez-vous à venir.")
    /// Ce que la TUILE dit quand rien n'est connu (la carte ouverte garde sa phrase). Le modèle ne connaît rien au-delà des
    /// rendez-vous relevés : sans eux, il n'y a pas de « premier jour où il y a quelque chose » à annoncer.
    static let phraseRienDePrevu = L("Rien de prévu")
    static let phraseLectureCalendrier = L("Je lis ton calendrier…")
    static let phraseCalendrierAAutoriser = L("Calendrier du Mac non autorisé.")

    /// La phrase d'un vide (hors `sansAgenda`, qui a son invitation).
    static func phrase(_ v: Vide, calendrier: EtatCalendrierMur = .nonChoisi) -> String {
        switch v {
        case .chargement: calendrier == .ouvert ? phraseLectureCalendrier : phraseChargement
        case .calendrierAAutoriser: phraseCalendrierAAutoriser
        case .aucunAVenir, .sansAgenda: phraseAucunAVenir
        }
    }

    static func hauteurEtatVide(sansAgenda: Bool) -> CGFloat {
        hauteurEnTete + ecartVide + (sansAgenda ? hauteurSansAgenda : hauteurVide)
    }

    // MARK: La hauteur naturelle de la tuile moyenne (son plafond sur le mur)

    /// Le contenu de la tuile 2 × 1 à son plus haut : en-tête, écart, heure, titre sur deux lignes, lieu.
    static let hauteurMoyenne: CGFloat = 128

    /// Plus haute, la carte n'aurait que du vide ; plus basse, elle montre moins.
    static func hauteurNaturelleTuile(total: Int, marge: CGFloat, sansAgenda: Bool = false) -> CGFloat {
        (total > 0 ? hauteurMoyenne : hauteurEtatVide(sansAgenda: sansAgenda)) + 2 * marge
    }

    // MARK: La disposition

    enum Disposition: Equatable {
        /// 1 × 1 : l'heure et le titre.
        case petite
        /// 1 × 2 : le prochain, puis une liste étroite.
        case colonne
        /// 2 × 1 : le prochain à gauche, les deux suivants à droite.
        case deux
        /// 2 × 2 : le prochain en haut, la liste par jour dessous.
        case haute
        /// 3 × 2 (choisie par la personne) : le prochain à gauche, la liste à droite (jamais une ligne trop longue).
        case large
    }

    static let largeurEtroite: CGFloat = 240
    static let hauteurBasse: CGFloat = 240
    static let largeurDeuxColonnes: CGFloat = 440

    /// Décidée par la place réellement laissée, pas par le nom de la forme : un écran d'une autre forme étire les cases.
    static func disposition(largeur: CGFloat, hauteur: CGFloat) -> Disposition {
        if largeur < largeurEtroite { return hauteur < hauteurBasse ? .petite : .colonne }
        if hauteur < hauteurBasse { return .deux }
        return largeur >= largeurDeuxColonnes ? .large : .haute
    }

    // MARK: Où en est un rendez-vous

    enum Instant: Equatable {
        case journee
        /// `fraction` : la part écoulée, `nil` quand la fin n'est pas connue.
        case enCours(fraction: Double?)
        /// Dans moins d'une heure, en minutes (0 = maintenant).
        case bientot(Int)
        case plusTard
    }

    static let minutesBientot = 60

    static func debutConnu(_ a: Appointment) -> Bool { a.start != .distantPast }
    static func finConnue(_ a: Appointment) -> Bool { a.end != .distantFuture }

    /// Les rendez-vous qui ne sont pas finis.
    static func aVenir(_ rdv: [Appointment], maintenant: Date) -> [Appointment] { rdv.filter { !$0.ended(maintenant) } }

    static func instant(_ a: Appointment, maintenant: Date) -> Instant {
        if a.time.isEmpty { return .journee }
        guard debutConnu(a) else { return .plusTard }
        if a.start <= maintenant {
            guard maintenant < a.end else { return .plusTard }
            let fraction = finConnue(a) && a.end > a.start
                ? maintenant.timeIntervalSince(a.start) / a.end.timeIntervalSince(a.start) : nil
            return .enCours(fraction: fraction)
        }
        let minutes = Int(a.start.timeIntervalSince(maintenant) / 60)
        return minutes < minutesBientot ? .bientot(minutes) : .plusTard
    }

    // MARK: Le jour et la durée

    /// Le jour à écrire, ou `nil` aujourd'hui : « Demain », le jour de la semaine sur six jours, puis la date (avec l'année
    /// quand elle change). Sans date connue, le mot que la source a donné.
    static func jour(_ a: Appointment, maintenant: Date, calendar: Calendar = .current) -> String? {
        guard debutConnu(a) else { return a.day.isEmpty || a.day == L("Auj.") || a.day == "Auj." ? nil : a.day }
        let ecart = calendar.dateComponents([.day], from: calendar.startOfDay(for: maintenant),
                                            to: calendar.startOfDay(for: a.start)).day ?? 0
        if ecart <= 0 { return nil }
        if ecart == 1 { return L("Demain") }
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Traduction.locale
        if ecart < 7 {
            f.dateFormat = "EEEE"
        } else {
            let memeAnnee = calendar.component(.year, from: a.start) == calendar.component(.year, from: maintenant)
            f.dateFormat = memeAnnee ? "EEE d MMM" : "d MMM yyyy"
        }
        let texte = f.string(from: a.start)
        return texte.prefix(1).uppercased() + texte.dropFirst()
    }

    /// « 45 min », « 1 h », « 1 h 30 » ; `nil` sans fin ou début connus, pour une journée entière, ou au-delà d'un jour.
    static func duree(_ a: Appointment) -> String? {
        guard !a.time.isEmpty, debutConnu(a), finConnue(a) else { return nil }
        let minutes = Int((a.end.timeIntervalSince(a.start) / 60).rounded())
        guard minutes > 0, minutes < 24 * 60 else { return nil }
        if minutes < 60 { return L("\(minutes) min") }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(String(format: "%02d", m))"
    }

    // MARK: Le bloc du prochain et les lignes

    /// Deux titres au plus sous la même heure ; les autres vont dans la liste.
    static let titresParTeteMax = 2

    /// Le prochain rendez-vous, avec celui qui commence à la même heure le même jour, puis les suivants.
    static func tete(_ rdv: [Appointment]) -> (tete: [Appointment], suite: [Appointment]) {
        guard let premier = rdv.first else { return ([], []) }
        var tete = [premier]
        if !premier.time.isEmpty {
            tete += rdv.dropFirst().prefix(titresParTeteMax - 1).prefix { $0.time == premier.time && $0.day == premier.day }
        }
        return (tete, Array(rdv.dropFirst(tete.count)))
    }

    /// Des identités uniques même quand deux rendez-vous sont identiques (« deux lignes identiques »).
    static func identites(_ rdv: [Appointment]) -> [String] {
        var vues: [String: Int] = [:]
        return rdv.map { a in
            let n = vues[a.id, default: 0]
            vues[a.id] = n + 1
            return n == 0 ? a.id : "\(a.id)#\(n)"
        }
    }

    struct Ligne: Identifiable {
        let id: String
        let rdv: Appointment
        /// Le jour écrit AU-DESSUS de cette ligne : la première d'un jour qui n'est ni aujourd'hui ni celui d'avant.
        let enTeteJour: String?
    }

    /// Les lignes de la liste, le jour écrit une seule fois. `apres` : le jour déjà dit au-dessus de la liste (celui du
    /// prochain rendez-vous).
    static func lignes(_ suite: [Appointment], ids: [String], apres: String?, maintenant: Date,
                       calendar: Calendar = .current) -> [Ligne] {
        var precedent = apres
        return zip(suite, ids).map { a, id in
            let j = jour(a, maintenant: maintenant, calendar: calendar)
            let enTete = j != precedent ? j : nil
            precedent = j
            return Ligne(id: id, rdv: a, enTeteJour: enTete)
        }
    }

    /// Combien de lignes tiennent dans `disponible` points. `hauteurs` : la hauteur de chaque ligne, jour compris ; `ecart`
    /// entre deux ; `reste` : la hauteur de la ligne « + N » quand elle est écrite dans la liste (0 = écrite ailleurs). Des
    /// lignes cachées réservent la place de « + N » : ce qui ne tient pas se COMPTE, jamais une fin qui se donne pour complète.
    static func tient(_ hauteurs: [CGFloat], disponible: CGFloat, ecart: CGFloat, reste: CGFloat) -> Int {
        for n in stride(from: hauteurs.count, through: 1, by: -1) {
            let lignes = hauteurs.prefix(n).reduce(0, +) + ecart * CGFloat(n - 1)
            let suite = n < hauteurs.count && reste > 0 ? ecart + reste : 0
            if lignes + suite <= disponible { return n }
        }
        return 0
    }

    // MARK: La coupe en fin de mot

    /// Le texte tel qu'il tient sur `lignes` lignes de `largeur` points, et le nombre de lignes qu'il prend. Coupé ENTRE deux
    /// mots, suivi de « … » ; seul un mot plus large que la place entière est laissé à la coupe du système (on ne peut pas
    /// faire autrement). `mesure` : la largeur d'un texte sur une ligne.
    static func coupe(_ texte: String, lignes: Int, largeur: CGFloat, mesure: (String) -> CGFloat) -> (texte: String, lignes: Int) {
        let mots = texte.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !mots.isEmpty, lignes > 0, largeur > 0 else { return (texte, texte.isEmpty ? 0 : 1) }

        func compter(_ m: [String]) -> Int {
            var total = 0
            var courante = ""
            for mot in m {
                let essai = courante.isEmpty ? mot : "\(courante) \(mot)"
                if mesure(essai) <= largeur { courante = essai; continue }
                if !courante.isEmpty { total += 1 }
                // Un mot plus large que la ligne en prend plusieurs ; son reste accueille la suite.
                let l = mesure(mot)
                if l > largeur {
                    total += Int(l / largeur)
                    courante = String(mot.suffix(max(1, Int(Double(mot.count) * Double(l.truncatingRemainder(dividingBy: largeur) / l)))))
                } else {
                    courante = mot
                }
            }
            return total + (courante.isEmpty ? 0 : 1)
        }

        let entier = compter(mots)
        if entier <= lignes { return (mots.joined(separator: " "), entier) }
        for k in stride(from: mots.count - 1, through: 1, by: -1) {
            var debut = Array(mots.prefix(k))
            let dernier = debut[k - 1].trimmingCharacters(in: CharacterSet(charactersIn: ",;:.-—–("))
            if dernier.isEmpty { continue }
            debut[k - 1] = dernier + "…"
            let n = compter(debut)
            if n <= lignes { return (debut.joined(separator: " "), n) }
        }
        return (mots.joined(separator: " "), lignes)
    }
}
