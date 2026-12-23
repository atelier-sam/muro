// RdvCartePlan.swift
//
// Regroupement par jour et pagination PURS de la carte « Rendez-vous » (testés sans SwiftUI).
//
// Pourquoi une carte paginée : la tuile murale ne montre que 3 ou 4 RDV puis « + N autres », et la
// toucher ouvrait « Détail bientôt disponible. ». La carte n'a PAS de défilement : sur le mur, la
// molette change de page, et une zone défilante capte ce geste même quand rien ne défile (même raison
// que les cartes Agents). Lisible à ~90 cm : rien sous 22 pt.

import Foundation
import CoreGraphics
import MonitorEngine

/// Un jour civil et ses RDV, dans l'ordre.
struct JourRdv: Equatable {
    var debut: Date          // minuit du jour
    var titre: String        // « Aujourd'hui », « Demain », « Jeudi 30 octobre »
    var rdv: [Appointment]
}

/// Une ligne de la liste paginée : un en-tête de jour ou un RDV.
enum LigneRdv: Equatable {
    /// `suite` : la page reprend un jour commencé à la page d'avant.
    case jour(titre: String, suite: Bool)
    case rdv(Appointment)
}

enum RdvCartePlan {
    static let policeHeure: CGFloat = 26
    static let policeTitre: CGFloat = 26
    static let policeLieu: CGFloat = 22
    static let policeJour: CGFloat = 22
    static let policeBarre: CGFloat = 22

    static let hauteurJour: CGFloat = 32
    static let hauteurRdv: CGFloat = 70
    static let ecart: CGFloat = 8
    static let hauteurBarre: CGFloat = 48
    static let ecartBlocs: CGFloat = 14

    /// Hauteur laissée à la liste dans la carte (la barre du bas et son écart retirés).
    static func hauteurListe(carte: CGFloat) -> CGFloat {
        max(0, carte - hauteurBarre - ecartBlocs)
    }

    static func hauteur(_ l: LigneRdv) -> CGFloat {
        switch l { case .jour: hauteurJour; case .rdv: hauteurRdv }
    }

    /// n lignes occupent la somme de leurs hauteurs plus (n-1) écarts.
    static func hauteur(_ ls: [LigneRdv]) -> CGFloat {
        ls.isEmpty ? 0 : ls.reduce(0) { $0 + hauteur($1) } + CGFloat(ls.count - 1) * ecart
    }

    /// Regroupe par jour civil, triés par début. Un RDV commencé AVANT aujourd'hui et pas fini (journée
    /// de plusieurs jours, nuit) se range sous « Aujourd'hui » : c'est aujourd'hui qu'il compte.
    static func jours(_ rdv: [Appointment], maintenant: Date, calendar: Calendar = .current) -> [JourRdv] {
        let aujourdhui = calendar.startOfDay(for: maintenant)
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone
        Traduction.regler(f, motif: "EEEE d MMMM")

        func titre(_ jour: Date) -> String {
            let n = calendar.dateComponents([.day], from: aujourdhui, to: jour).day ?? 0
            switch n {
            case 0: return L("Aujourd'hui")
            case 1: return L("Demain")
            default:
                let s = f.string(from: jour)
                return s.prefix(1).uppercased() + s.dropFirst()
            }
        }

        var sortie: [JourRdv] = []
        for a in rdv.sorted(by: { $0.start < $1.start }) {
            let jour = max(calendar.startOfDay(for: a.start), aujourdhui)
            if let i = sortie.indices.last, sortie[i].debut == jour {
                sortie[i].rdv.append(a)
            } else {
                sortie.append(JourRdv(debut: jour, titre: titre(jour), rdv: [a]))
            }
        }
        return sortie
    }

    /// Découpe en pages qui tiennent dans `disponible` (hauteur de la liste).
    /// - Un en-tête de jour n'est jamais seul en bas d'une page : il part avec son premier RDV.
    /// - Une page qui reprend un jour en cours répète son en-tête, marqué `suite`.
    /// - Au moins un RDV par page, même si la hauteur est trop petite (sinon pagination infinie).
    static func pages(_ jours: [JourRdv], disponible: CGFloat) -> [[LigneRdv]] {
        var pages: [[LigneRdv]] = []
        var page: [LigneRdv] = []
        for j in jours {
            for (i, a) in j.rdv.enumerated() {
                let entete = LigneRdv.jour(titre: j.titre, suite: i > 0)
                // En début de jour, ou en début de page : l'en-tête accompagne le RDV.
                let ajout: [LigneRdv] = (i == 0 || page.isEmpty) ? [entete, .rdv(a)] : [.rdv(a)]
                if !page.isEmpty, hauteur(page + ajout) > disponible {
                    pages.append(page)
                    page = [entete, .rdv(a)]
                } else {
                    page += ajout
                }
            }
        }
        if !page.isEmpty { pages.append(page) }
        return pages
    }

    /// Tous les RDV d'une suite de pages, dans l'ordre (vérification « rien perdu, rien doublé »).
    static func rdv(_ pages: [[LigneRdv]]) -> [Appointment] {
        pages.flatMap { $0 }.compactMap { if case .rdv(let a) = $0 { a } else { nil } }
    }

    /// Mot de la pastille : celui de la catégorie que la source apporte (P3), jamais le nom technique de la source.
    static func motSource(_ a: Appointment) -> String { a.categorie.mot }
}
