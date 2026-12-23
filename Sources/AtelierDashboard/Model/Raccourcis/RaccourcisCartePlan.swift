import CoreGraphics
import Foundation

// MARK: - La carte « … » : tous les raccourcis, paginés par boutons ‹ ›
//
// Pure, testée sans SwiftUI. La rangée de l'en-tête (`RangeeRaccourcisPlan`) montre les premiers raccourcis
// et un bouton « … » : il ouvre la carte plein écran, qui les montre TOUS. Les polices de la carte suivent la
// règle « rien sous 22 pt » (lisible à ~90 cm).

/// Pagination PURE de la carte plein écran des raccourcis. Comme `RdvCartePlan` : pas de défilement (sur le
/// mur la molette change de page ; une zone défilante capte ce geste même quand rien ne défile), des
/// pages sur la hauteur MESURÉE de la carte, rien sous 22 pt.
enum RaccourcisCartePlan {
    static let policeLibelle: CGFloat = 22
    static let policeBarre: CGFloat = 22
    static let icone: CGFloat = 56
    static let hauteurCellule: CGFloat = 92
    static let ecart: CGFloat = 14
    static let hauteurBarre: CGFloat = 48
    static let ecartBlocs: CGFloat = 14
    static let colonnes = 3

    static func hauteurGrille(carte: CGFloat) -> CGFloat { max(0, carte - hauteurBarre - ecartBlocs) }

    /// Lignes de cellules qui tiennent dans `disponible` points (au moins une : une carte n'est jamais vide
    /// faute de place).
    /// Une hauteur infinie (la carte défile : « une seule page aussi haute que nécessaire », 19/12) tient en autant de lignes
    /// qu'on veut ; `Int(…)` d'un `Double` hors bornes plante le processus, d'où le plafond.
    static let lignesMax = 10_000
    static func lignes(disponible: CGFloat) -> Int {
        let tient = (disponible + ecart) / (hauteurCellule + ecart)
        guard tient < CGFloat(lignesMax) else { return lignesMax }
        return max(1, Int(tient))
    }

    static func parPage(disponible: CGFloat) -> Int { colonnes * lignes(disponible: disponible) }

    /// Découpe en pages de `parPage` raccourcis. Toujours au moins une page (vide si aucun raccourci).
    static func pages<T>(_ elements: [T], disponible: CGFloat) -> [[T]] {
        let n = parPage(disponible: disponible)
        guard !elements.isEmpty else { return [[]] }
        return stride(from: 0, to: elements.count, by: n).map { Array(elements[$0..<min($0 + n, elements.count)]) }
    }
}

// MARK: - Les libellés : pliés en lignes de MOTS ENTIERS

enum LibelleRaccourcis {
    /// Un libellé plié en lignes de MOTS ENTIERS.
    struct LibelleAjuste: Equatable, Sendable {
        var lignes: [String]
        /// Des mots ont été retirés : la dernière ligne finit par « … » après un mot entier.
        var abrege: Bool
        /// Un mot seul est plus large que la place : le rendu le tronque AU MILIEU (« git.ex…ple.org »), sans
        /// le réduire (un texte réduit à 10 pt ne se lit plus de loin). Rien dans le plan ne coupe un mot ;
        /// ce drapeau dit que SwiftUI devra le faire.
        var motTropLarge: Bool
    }

    /// Plie `libelle` en au plus `lignesMax` lignes de `largeur` points, sans jamais couper un mot.
    /// - Trop long : on garde les premiers mots et on termine par « … » (le dernier mot gardé est entier).
    /// - Un mot plus large que la ligne à lui seul : il reste entier sur sa ligne, `motTropLarge` le dit.
    /// `mesure` donne la largeur d'un texte (en points) ; injectée pour tester sans police.
    static func ajuster(_ libelle: String, largeur: CGFloat, lignesMax: Int,
                        mesure: (String) -> CGFloat) -> LibelleAjuste {
        let mots = libelle.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !mots.isEmpty, lignesMax > 0 else { return LibelleAjuste(lignes: [], abrege: false, motTropLarge: false) }

        var lignes: [[String]] = [[]]
        var tropLarge = false
        var reste = mots[...]
        while let mot = reste.first {
            if mesure(mot) > largeur { tropLarge = true }
            let essai = (lignes[lignes.count - 1] + [mot]).joined(separator: " ")
            if lignes[lignes.count - 1].isEmpty || mesure(essai) <= largeur {
                lignes[lignes.count - 1].append(mot)
                reste = reste.dropFirst()
            } else if lignes.count < lignesMax {
                lignes.append([])
            } else {
                break   // plus de ligne pour ce mot
            }
        }
        guard reste.isEmpty else {
            // Trop long : la dernière ligne perd des mots jusqu'à pouvoir porter « … » ; si elle n'a plus
            // aucun mot elle disparaît et la précédente porte le « … ».
            var gardees = lignes
            while let derniere = gardees.last {
                var mots = derniere
                while !mots.isEmpty {
                    if mesure(mots.joined(separator: " ") + "…") <= largeur || mots.count == 1 { break }
                    mots.removeLast()
                }
                gardees[gardees.count - 1] = mots
                if !mots.isEmpty { break }
                gardees.removeLast()
            }
            var rendues = gardees.map { $0.joined(separator: " ") }
            if rendues.isEmpty { rendues = [mots[0]] }
            rendues[rendues.count - 1] += "…"
            return LibelleAjuste(lignes: rendues, abrege: true, motTropLarge: tropLarge)
        }
        return LibelleAjuste(lignes: lignes.map { $0.joined(separator: " ") }, abrege: false, motTropLarge: tropLarge)
    }
}
