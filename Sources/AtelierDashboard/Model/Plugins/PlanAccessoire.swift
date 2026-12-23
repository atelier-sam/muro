// PlanAccessoire.swift
//
// L'ACCESSOIRE universel de la page Maison (V1.7 bis) : PUR, testé sans SwiftUI. Une icône d'une liste fermée, un état court
// (une phrase ou une mesure avec son unité), une teinte parmi cinq, zéro à deux contrôles d'une liste fermée (bascule, valeur
// bornée, choix, action). Ce fichier décide ce que la vue ne doit pas inventer : comment une mesure s'écrit, quelle valeur
// un doigt à `x` désigne sur les bornes DU MANIFESTE, quand une action demande une seconde touche, comment deux contrôles
// se rangent dans la largeur d'une tuile.
//
// Aucune confiance dans le plugin ici : l'icône est déjà ramenée à la liste (`IconeAccessoire`), la teinte à cinq valeurs,
// les bornes viennent du manifeste (`BornesRiche`), jamais de la réponse.

import CoreGraphics
import Foundation
import MonitorEngine

enum PlanAccessoire {

    // MARK: Icône

    /// Le symbole SF d'une icône du contrat : le nom lui-même, sauf l'icône générique, qui a le sien.
    static let symboleGenerique = "circle.grid.2x2.fill"

    static func symbole(_ icone: String) -> String {
        icone == IconeAccessoire.generique ? symboleGenerique : icone
    }

    // MARK: Ce que dit l'état

    /// Une mesure telle qu'on la lit au mur : la virgule française, le moins de décimales qui disent la valeur (deux sous 10,
    /// une jusqu'à 100, aucune au-delà), jamais un zéro de trop. Une valeur qui n'est pas un nombre fini : « – ».
    static func texteValeur(_ v: Double) -> String {
        guard v.isFinite else { return "–" }
        let a = abs(v)
        let decimales = a >= 100 ? 0 : (a >= 10 ? 1 : 2)
        var s = String(format: "%.\(decimales)f", v)
        if decimales > 0, s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        if s == "-0" { s = "0" }
        return s.replacingOccurrences(of: ".", with: ",")
    }

    /// L'état en une ligne : la phrase, ou la mesure suivie de son unité (« 21,5 °C », « 40 % »).
    static func texteEtat(_ e: EtatAccessoire) -> String {
        switch e {
        case .texte(let t): t
        case .valeur(let v, let unite): texteValeur(v) + (unite.map { "\u{00A0}" + $0 } ?? "")
        }
    }

    /// Une mesure sans phrase : c'est elle que la tuile écrit en GROS (un capteur). Une phrase s'écrit à taille de texte.
    static func estMesure(_ e: EtatAccessoire) -> Bool {
        if case .valeur = e { return true }
        return false
    }

    // MARK: La valeur bornée (même geste que le variateur)

    /// Où se trouve `valeur` entre les bornes du manifeste, de 0 à 1. Des bornes plates (min == max) donnent 0.
    static func fraction(valeur: Double, bornes: BornesRiche) -> Double {
        let etendue = bornes.max - bornes.min
        guard etendue > 0, valeur.isFinite else { return 0 }
        return min(max((valeur - bornes.min) / etendue, 0), 1)
    }

    /// La valeur qu'un doigt posé à `x` sur une piste de `largeur` points désigne : posée sur la grille du pas, bornée.
    /// L'hôte la borne et la pose une seconde fois à l'envoi (`ExecutionCommandePlugin.preparer`) : ici, c'est ce que la
    /// personne VOIT pendant qu'elle tire.
    static func valeurSurPiste(x: Double, largeur: Double, bornes: BornesRiche) -> Double {
        guard x.isFinite, largeur.isFinite, largeur > 0, bornes.max > bornes.min else { return bornes.min }
        let f = min(max(x / largeur, 0), 1)
        return quantifier(bornes.min + f * (bornes.max - bornes.min), bornes: bornes)
    }

    /// `valeur` ramenée à la grille `min + k × pas` la plus proche, dans les bornes. Sans pas (0), la valeur est gardée.
    static func quantifier(_ valeur: Double, bornes: BornesRiche) -> Double {
        let borne = min(max(valeur, bornes.min), bornes.max)
        guard bornes.pas > 0 else { return borne }
        let k = ((borne - bornes.min) / bornes.pas).rounded()
        // Arrondi final : sans lui, 0,1 × 3 donnerait 0,30000000000000004 à l'écran et dans la requête.
        let q = (bornes.min + k * bornes.pas)
        let net = (q * 1e6).rounded() / 1e6
        return min(max(net, bornes.min), bornes.max)
    }

    // MARK: La confirmation d'une action

    /// Ce que fait un toucher sur un bouton d'action.
    enum Decision: Equatable { case envoyer, armer }

    /// Une action « à confirmer » (la serrure) demande deux touchers : le premier ARME le bouton (il dit « Confirmer ? »), le
    /// second, dans les `delai` secondes et sur le MÊME bouton, envoie. Un autre bouton, ou le silence, désarme. Pure : l'horloge
    /// est une donnée.
    struct Confirmation: Equatable, Sendable {
        static let delai: TimeInterval = 4

        private(set) var armee: String?
        private(set) var depuis: Date?

        init() {}

        /// Le bouton `commande` est touché.
        mutating func toucher(commande: String, confirmer: Bool, maintenant: Date) -> Decision {
            guard confirmer else { desarmer(); return .envoyer }
            if armee == commande, let d = depuis, maintenant.timeIntervalSince(d) < Self.delai {
                desarmer()
                return .envoyer
            }
            armee = commande
            depuis = maintenant
            return .armer
        }

        mutating func desarmer() { armee = nil; depuis = nil }

        /// Le bouton est-il armé à cet instant ?
        func estArmee(_ commande: String, maintenant: Date) -> Bool {
            guard armee == commande, let d = depuis else { return false }
            return maintenant.timeIntervalSince(d) < Self.delai
        }

        /// Quand le bouton armé se désarme tout seul (pour réveiller la vue à cette date, sans horloge d'images).
        var echeance: Date? { depuis.map { $0.addingTimeInterval(Self.delai) } }
    }

    // MARK: Ranger les contrôles

    /// Largeur minimale de chaque sorte de contrôle (points) : de quoi le lire et le toucher.
    static func largeurMin(_ c: ControleAccessoire) -> CGFloat {
        switch c {
        case .bascule: MesuresTuile.pastille.width
        case .action: 92
        case .valeur: 96
        case .choix: .infinity
        }
    }

    static let ecartControles: CGFloat = 8
    static let hauteurControle: CGFloat = 30

    /// Les rangées de contrôles d'une tuile de `largeur` points (marges comprises) : deux contrôles partagent une rangée quand
    /// leurs largeurs minimales tiennent, sinon chacun a la sienne ; un choix a toujours la sienne. Rend les rangs.
    static func rangees(_ controles: [ControleAccessoire], largeur: CGFloat) -> [[Int]] {
        let utile = largeur - 2 * MesuresTuile.marge
        var rangees: [[Int]] = []
        var courante: [Int] = []
        var occupe: CGFloat = 0
        for (i, c) in controles.enumerated() {
            let w = largeurMin(c)
            if w.isInfinite {
                if !courante.isEmpty { rangees.append(courante); courante = []; occupe = 0 }
                rangees.append([i])
                continue
            }
            let besoin = occupe + (courante.isEmpty ? 0 : ecartControles) + w
            if !courante.isEmpty, besoin > utile {
                rangees.append(courante)
                courante = [i]
                occupe = w
            } else {
                courante.append(i)
                occupe = besoin
            }
        }
        if !courante.isEmpty { rangees.append(courante) }
        return rangees
    }

    /// Les options d'un choix rangées par lignes de `parLigne` : trois par ligne au plus, deux si elles sont quatre (2 × 2).
    static func lignesDeChoix(_ nombre: Int) -> [Range<Int>] {
        guard nombre > 0 else { return [] }
        let parLigne = nombre <= 3 ? nombre : (nombre == 4 ? 2 : 3)
        return stride(from: 0, to: nombre, by: parLigne).map { $0..<min($0 + parLigne, nombre) }
    }

    /// La hauteur que prennent les contrôles de la tuile (rangées, choix sur plusieurs lignes, écarts).
    static func hauteurControles(_ controles: [ControleAccessoire], largeur: CGFloat) -> CGFloat {
        var h: CGFloat = 0
        let rangs = rangees(controles, largeur: largeur)
        for (n, r) in rangs.enumerated() {
            if n > 0 { h += ecartControles }
            if r.count == 1, case .choix(let options, _) = controles[r[0]] {
                let lignes = lignesDeChoix(options.count).count
                h += CGFloat(lignes) * hauteurControle + CGFloat(max(0, lignes - 1)) * 6
            } else {
                h += hauteurControle
            }
        }
        return h
    }

    // MARK: Le texte lu à voix haute

    /// « Verrouillée », « 21,5 °C » : ce que VoiceOver lit après le nom.
    static func valeurAccessible(_ a: AccessoireRiche) -> String { texteEtat(a.etat) }

    // MARK: La valeur que les contrôles montrent

    /// Le texte d'un contrôle de valeur : le nombre seul (l'unité est celle de l'état, dite ailleurs).
    static func texteControle(valeur: Double) -> String { texteValeur(valeur) }
}
