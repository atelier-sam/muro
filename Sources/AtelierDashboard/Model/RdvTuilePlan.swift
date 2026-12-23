// RdvTuilePlan.swift
//
// Combien de rendez-vous la TUILE murale « Prochains RDV » peut montrer dans la hauteur qu'on lui laisse. Règle PURE (sans
// SwiftUI), testée, sur une hauteur MESURÉE : la même démarche que `RdvCartePlan` pour la carte plein écran.
//
// Pourquoi : la tuile empilait toujours 4 lignes de ~44 pt, plus l'en-tête et « + N autres », quelle que soit la place
// que la grille lui laissait. Sur le mur, la colonne de droite porte la caisse (183 pt) PUIS les rendez-vous : il restait
// 165 pt pour ~230 pt de contenu, et la carte sortait par le bas de l'écran (28/11 : « le widget des prochains rendez-vous
// se déplace complètement de l'écran », 7 RDV à venir).
//
// Une seule arithmétique (n lignes = la somme de leurs hauteurs plus (n-1) écarts, comme `RdvCartePlan.hauteur`) mais
// DEUX jeux de mesures, parce que les deux rendus n'ont pas les mêmes polices : la carte plein écran pose des lignes de 70 pt
// (police 26), la tuile des lignes de 44 pt (polices 12 à 20). Les constantes de la tuile sont prouvées contre le rendu
// réel (`RdvTuilePlanTests.testLesMesuresSontCellesDuRendu`) : une police retouchée sans elles ferait de nouveau déborder.
//
// Deux rendus de la tuile :
//  - la LISTE (forme `medium`, rail) : en-tête, jusqu'à 4 lignes, « + N autres » ;
//  - le HÉROS (`large`) : le prochain RDV en grand, puis « À SUIVRE » et jusqu'à 3 lignes.
// Le texte ne change jamais de taille : seule la quantité de lignes s'ajuste. S'il reste de la place, aucune ligne n'est
// retirée ; quand des lignes manquent, l'en-tête le dit toujours (« 7 à venir ») et « + N autres » s'ajoute s'il reste la
// place : les rendez-vous passent avant la phrase, jamais une fin de liste qui se donne pour complète.

import Foundation
import CoreGraphics
import MonitorEngine

enum RdvTuilePlan {

    // MARK: Mesures du rendu actuel (liste)

    /// Les polices des lignes de texte simples : UNE valeur, lue par la vue ET par le test des mesures.
    static let policeReste: CGFloat = 14
    static let policeVide: CGFloat = 16
    static let policeSuivre: CGFloat = 11

    /// Au plus 4 lignes dans la liste (c'était déjà le plafond : `prefix(4)`).
    static let lignesMax = 4
    /// `SectionLabel` (police 13).
    static let hauteurEnTete: CGFloat = 16
    /// Une ligne de RDV : jour (12) + heure (20) à gauche, titre (16) + lieu (13) à droite. Fixée à la plus haute des
    /// variantes (avec ou sans lieu, avec ou sans heure) pour que la règle compte juste.
    static let hauteurLigne: CGFloat = 39
    /// « + N autres » (police 14).
    static let hauteurReste: CGFloat = 17
    /// « Aucun rendez-vous à venir. » (police 16).
    static let hauteurVide: CGFloat = 20
    /// Écart entre l'en-tête, chaque ligne et le « + N autres » (`VStack(spacing: 10)`).
    static let ecart: CGFloat = 10

    // MARK: Le vide

    /// Ce que dit une tuile (ou la carte) sans rendez-vous. UNE règle pour la tuile, sa petite forme et la carte plein écran.
    enum Vide: Equatable {
        /// Aucune source configurée n'a encore été lue.
        case chargement
        /// Au moins une source est configurée et rien n'est à venir.
        case aucunAVenir
        /// AUCUNE source configurée (P4b) : la tuile dit comment brancher un agenda. « Aucun rendez-vous à venir. »
        /// laisserait croire qu'un agenda a été lu.
        case sansAgenda
        /// Le calendrier du Mac est choisi mais pas autorisé (A5) : « Aucun rendez-vous » mentirait (rien n'a été lu).
        case calendrierAAutoriser
    }

    /// Pur, testé. Sans source configurée, rien n'est jamais « en chargement » (`EtatAgenda.absent`) : `sansAgenda` passe
    /// devant par sûreté, pour qu'un état incohérent ne promette pas un chargement qui ne viendra pas. Le calendrier du Mac
    /// choisi est une source (A5) : `sansAgenda` n'arrive pas avec lui ; pas autorisé, il le dit.
    static func vide(attente: Bool, sansAgenda: Bool, calendrier: EtatCalendrierMur = .nonChoisi) -> Vide {
        if sansAgenda && calendrier == .nonChoisi { return .sansAgenda }
        if attente { return .chargement }
        return calendrier == .aAutoriser ? .calendrierAAutoriser : .aucunAVenir
    }

    /// Les phrases du vide.
    static let phraseChargement = L("Chargement…")
    static let phraseAucunAVenir = L("Aucun rendez-vous à venir.")
    /// L'attente quand le calendrier du Mac est lu (A5) : ce qu'on fait, pas un « chargement » anonyme.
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
    /// Sans agenda (P4b, redessiné le 01/12) : l'invitation (`InvitationTexte.agenda`) avec son bouton, à la hauteur que
    /// son gabarit tuile demande (`InvitationPlan.hauteurTuile`) : le plan de la tuile la compte, rien n'est rogné.
    static var hauteurSansAgenda: CGFloat { InvitationPlan.hauteurTuile }

    /// Ce que la liste montre dans une hauteur donnée.
    struct Liste: Equatable {
        /// Lignes de RDV montrées (0 à `lignesMax`).
        var lignes: Int
        /// « + N autres » quand des RDV ne tiennent pas ET que la phrase tient ; `nil` quand tout est montré ou qu'elle
        /// prendrait la place d'une ligne (l'en-tête dit alors le total).
        var reste: String?
        /// L'en-tête tient-il ? Faux seulement quand la hauteur ne laisse même pas la place d'une ligne de titre.
        var enTete: Bool
        /// Hauteur du contenu retenu (en-tête, lignes, reste), jamais plus que `disponible` quand `enTete` est vrai.
        var hauteur: CGFloat
    }

    /// n lignes occupent la somme de leurs hauteurs plus (n-1) écarts.
    private static func empiler(_ hauteurs: [CGFloat]) -> CGFloat {
        hauteurs.isEmpty ? 0 : hauteurs.reduce(0, +) + CGFloat(hauteurs.count - 1) * ecart
    }

    /// Hauteur d'une liste de `lignes` lignes, avec ou sans « + N autres ».
    static func hauteurListe(lignes: Int, avecReste: Bool) -> CGFloat {
        empiler([hauteurEnTete] + Array(repeating: hauteurLigne, count: lignes) + (avecReste ? [hauteurReste] : []))
    }

    /// « + 6 autres » : ce que la tuile dit des RDV qu'elle ne montre pas.
    static func phraseReste(_ n: Int) -> String { "+ \(n) autres" }

    /// Le plus grand nombre de lignes qui tient dans `disponible`, PUIS « + N autres » s'il reste la place. Les rendez-vous
    /// passent avant la phrase : l'en-tête dit déjà le total (« 7 à venir »), donc une liste coupée ne se donne jamais pour
    /// complète même sans la phrase. Avant le 28/11 matin, la phrase était réservée d'abord : au mur (129 pt, 7 RDV) elle
    /// prenait la place du deuxième rendez-vous pour redire ce que l'en-tête disait. Rien de caché, pas de « + N autres ».
    static func liste(total: Int, disponible: CGFloat, sansAgenda: Bool = false) -> Liste {
        guard total > 0 else {
            let h = empiler([hauteurEnTete, sansAgenda ? hauteurSansAgenda : hauteurVide])
            return Liste(lignes: 0, reste: nil, enTete: disponible >= hauteurEnTete, hauteur: h)
        }
        for lignes in stride(from: min(total, lignesMax), through: 0, by: -1) {
            guard hauteurListe(lignes: lignes, avecReste: false) <= disponible else { continue }
            let cache = total - lignes
            let avecReste = cache > 0 && hauteurListe(lignes: lignes, avecReste: true) <= disponible
            return Liste(lignes: lignes, reste: avecReste ? phraseReste(cache) : nil, enTete: true,
                         hauteur: hauteurListe(lignes: lignes, avecReste: avecReste))
        }
        // Même l'en-tête seul ne tient pas : la carte est trop basse pour dire quoi que ce soit sans couper une ligne.
        return Liste(lignes: 0, reste: nil, enTete: disponible >= hauteurEnTete, hauteur: hauteurEnTete)
    }

    /// La hauteur d'une tuile qui montre TOUT ce qu'elle sait montrer (sa hauteur naturelle), marges comprises : le plafond
    /// de la carte. Une carte plus haute n'aurait que du vide ; une carte moins haute montre moins de lignes (`liste`).
    static func hauteurNaturelleTuile(total: Int, marge: CGFloat, sansAgenda: Bool = false) -> CGFloat {
        liste(total: total, disponible: .infinity, sansAgenda: sansAgenda).hauteur + 2 * marge
    }

    // MARK: Mesures du rendu actuel (héros)

    /// Au plus 3 RDV sous « À SUIVRE » (c'était déjà le plafond : `dropFirst().prefix(3)`).
    static let suivantsMax = 3
    /// Écart entre les blocs du héros (`VStack(spacing: 12)`) et entre « À SUIVRE » et ses lignes.
    static let ecartHeros: CGFloat = 12
    /// Le filet (`Divider` + 2 pt de marge de chaque côté).
    static let hauteurFilet: CGFloat = 5
    /// « À SUIVRE » (police 11).
    static let hauteurSuivre: CGFloat = 14
    /// Une ligne « jour · heure + titre » (police 15).
    static let hauteurSuivant: CGFloat = 19

    /// Hauteur du bloc « À SUIVRE » à `n` lignes (n ≥ 1), écarts d'avant le filet compris : deux, celui du haut du héros vers
    /// le ressort qui le pousse en bas, et celui du ressort vers le filet (le ressort, lui, peut tomber à 0).
    static func hauteurSuivants(_ n: Int) -> CGFloat {
        guard n > 0 else { return 0 }
        return 2 * ecartHeros + hauteurFilet + ecartHeros + hauteurSuivre + CGFloat(n) * (ecartHeros + hauteurSuivant)
    }

    /// Combien de RDV « À SUIVRE » tiennent dans `disponible`, une fois `reserve` prise par le haut du héros (en-tête, heure,
    /// titre, lieu : mesuré, car le titre et le lieu passent sur une ou deux lignes). `total` : tous les RDV, le premier
    /// compris. Un « À SUIVRE » sans aucune ligne n'est jamais dessiné.
    static func suivants(total: Int, disponible: CGFloat, reserve: CGFloat) -> Int {
        let voulus = min(max(0, total - 1), suivantsMax)
        for n in stride(from: voulus, through: 1, by: -1) where reserve + hauteurSuivants(n) <= disponible {
            return n
        }
        return 0
    }
}
