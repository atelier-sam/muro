// EffetsMaisonPlan.swift
//
// Les NOMBRES des effets de la page Maison (V1.7) : le halo d'une lampe, le fond de page qui s'éclaire, la secousse d'un
// échec, l'onde d'une scène, l'arc d'un thermostat. PURS, sans SwiftUI : les vues (`EffetsMaison`, `TuilesMaison`) ne font
// que les peindre, les tests les pèsent. Aucun mouvement ici : un nombre dit CE QUI est montré, jamais comment il y va
// (c'est le rôle des jetons de `Mouvement`).

import CoreGraphics
import Foundation

// MARK: - Halo néon

enum HaloLampe {

    /// Le flou du halo, en points : large, doux, comme un néon vu à travers du verre dépoli. Constant : seule l'OPACITÉ
    /// bouge avec la luminosité (une opacité se joue sur le GPU sans reflouter).
    static let rayonFlou: CGFloat = 20
    /// De combien le halo dépasse la tuile avant de se flouter.
    static let debord: CGFloat = 6

    /// Le facteur du thème clair : 0,55 faisait une lueur invisible sur la page crème (relu sur les captures du 23/11) ; ×1,6,
    /// soit 0,88, la montre sans la dépasser (elle reste sous celle du thème sombre, un fond clair se salit vite).
    static let facteurClair: Double = 0.55 * 1.6
    /// De combien la teinte du halo est saturée en thème clair (`TeinteLampe.halo(claire:)`), pour que la lueur garde sa couleur
    /// au lieu de virer au beige.
    static let saturationClair: Double = 1.35

    /// L'opacité du halo, 0 à 1, croissante avec la luminosité : une lampe éteinte n'a pas de halo, une lampe à 1 % en a un
    /// à peine visible, une lampe à fond en a un franc. Un peu plus faible en thème clair (`facteurClair`) : une lueur
    /// dense y salirait la page.
    static func intensite(allume: Bool, niveau: Int, claire: Bool) -> Double {
        guard allume, niveau > 0 else { return 0 }
        let n = Double(min(max(niveau, 0), 100)) / 100
        let base = 0.16 + 0.64 * n
        return claire ? base * facteurClair : base
    }
}

// MARK: - Le remplissage d'une lampe

/// Les nombres du remplissage d'une tuile de lampe : un dégradé vertical dans la teinte de la lampe, plus lumineux vers son
/// bord haut, dont le bord est ADOUCI (une lueur floue, jamais un trait). Un trait opaque de 3,4 pt barrait les chiffres
/// d'une lampe réglée à 35 % (relu sur les captures V1.7 du 23/11) : le bord passe DERRIÈRE le texte, et ne se compte plus
/// en traits mais en lueur.
enum RemplissageLampe {

    /// De combien la lueur du bord déborde de part et d'autre du bord, en points (6 à 8 : floue sans baver sur la tuile).
    static let lueur: CGFloat = 7
    /// Le filet qui reste au bord : 1 pt, translucide (jamais plus de 0,35 : au-delà il se lit comme un trait).
    static let filetEpaisseur: CGFloat = 1
    static let filetOpaciteMax: Double = 0.35
    static let filetOpacite: Double = 0.30

    /// Le profil de la lueur, du haut (0) au bas (1) de sa bande de `2 x lueur` : une cloche (gaussienne échantillonnée) dont le
    /// cœur, à 0,5, est sur le bord. Paires (position, part du pic).
    static let profil: [(position: Double, part: Double)] = [
        (0, 0), (0.15, 0.04), (0.30, 0.22), (0.42, 0.62), (0.5, 1), (0.58, 0.62), (0.70, 0.22), (0.85, 0.04), (1, 0),
    ]

    /// L'opacité du pic de la lueur (sa teinte est celle du bord, éclaircie en thème sombre).
    static func pic(claire: Bool) -> Double { claire ? 0.42 : 0.50 }
    /// L'opacité du dégradé au bord haut du remplissage, et à son pied : plus lumineux en haut, plus calme en bas, là où le
    /// texte se pose. `opaciteHaut` est le PLAFOND de l'opacité du haut : l'opacité réelle est `opaciteHautRetenue`, jamais
    /// au-dessus.
    static func opaciteHaut(claire: Bool) -> Double { claire ? 0.50 : 0.52 }
    static func opaciteBas(claire: Bool) -> Double { claire ? 0.14 : 0.12 }

    // MARK: Le haut du dégradé : l'encre doit s'y lire, dans les deux thèmes

    /// Les contrastes (WCAG AA) que le texte d'une tuile de lampe tient sur son remplissage : 4,5 pour le chiffre et le nom, 3,0
    /// pour la pièce (l'encre secondaire, la plus pâle). `margeContraste` : de combien on vise AU-DELÀ, pour que l'arrondi d'un
    /// rendu (dégradé, crénelage des lettres) ne fasse pas redescendre sous le seuil.
    static let contrastePrincipal: Double = 4.5
    static let contrasteSecondaire: Double = 3.0
    static let margeContraste: Double = 1.05

    /// De combien la teinte du haut du dégradé est saturée en thème sombre. Une teinte pâle (le blanc chaud d'une ampoule) à la
    /// luminosité que l'encre permet vire au kaki ; poussée vers sa couleur à luminance égale, elle reste ambre.
    static let saturationHautSombre: Double = 1.3

    /// La teinte qui peint le haut du dégradé en thème sombre : sa couleur, d'autant plus saturée, À TEINTE ÉGALE. Le plus
    /// clair des canaux reste, le plus sombre descend de `saturationHautSombre` fois son écart, le canal du milieu suit à la
    /// même proportion (`TeinteLampe.saturee` pousse vers le gris et écrête : un or pâle y glissait vers le jaune olive).
    /// Un gris ou un blanc reste tel quel.
    static func teinteHautSombre(_ teinte: TeinteLampe) -> TeinteLampe {
        let canaux = [teinte.rouge, teinte.vert, teinte.bleu].map { min(max($0.isFinite ? $0 : 0, 0), 1) }
        guard let haut = canaux.max(), let bas = canaux.min(), haut > bas else { return teinte }
        let nouveauBas = max(haut - (haut - bas) * saturationHautSombre, 0)
        let facteur = (haut - nouveauBas) / (haut - bas)
        let n = canaux.map { nouveauBas + ($0 - bas) * facteur }
        return TeinteLampe(rouge: n[0], vert: n[1], bleu: n[2])
    }

    /// Luminance relative WCAG d'une couleur sRGB (composantes de 0 à 1, codées).
    static func luminance(_ c: TeinteLampe) -> Double {
        func lin(_ u: Double) -> Double {
            let v = min(max(u.isFinite ? u : 0, 0), 1)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(c.rouge) + 0.7152 * lin(c.vert) + 0.0722 * lin(c.bleu)
    }

    /// Le rapport de contraste WCAG entre une encre et un fond, d'après leurs luminances.
    static func contraste(luminanceEncre: Double, luminanceFond: Double) -> Double {
        let (a, b) = (max(luminanceEncre, luminanceFond), min(luminanceEncre, luminanceFond))
        return (a + 0.05) / (b + 0.05)
    }

    /// Les DEUX encres tiennent leur contraste (marge comprise) sur un fond de cette luminance. Une seule règle pour les deux
    /// thèmes : l'encre est foncée sur un fond clair ou claire sur un fond sombre, `contraste` prend le plus clair sur le plus
    /// sombre dans les deux cas.
    static func encresTiennent(fond: Double, encrePrincipale: Double, encreSecondaire: Double) -> Bool {
        contraste(luminanceEncre: encrePrincipale, luminanceFond: fond) >= contrastePrincipal * margeContraste
            && contraste(luminanceEncre: encreSecondaire, luminanceFond: fond) >= contrasteSecondaire * margeContraste
    }

    /// La teinte qui peint le haut du dégradé : celle de la lampe telle quelle en thème clair, saturée en thème sombre.
    static func teinteHaut(_ teinte: TeinteLampe, claire: Bool) -> TeinteLampe {
        claire ? teinte : teinteHautSombre(teinte)
    }

    /// L'opacité du HAUT du dégradé, dans les DEUX thèmes : la plus forte, au plus `opaciteHaut(claire:)`, pour laquelle la
    /// teinte posée à cette opacité sur la surface laisse le chiffre et le nom à 4,5:1 et la pièce à 3,0:1 (marge comprise).
    /// Une teinte qui tient déjà au plafond le GARDE (rien ne bouge d'un pixel) ; une teinte qui ne tient pas est rendue plus
    /// transparente, jamais grisée : sa couleur reste, sa part dans le mélange baisse. En sombre ce sont les teintes pâles
    /// (blanc, jaune, bleu clair) ; en clair ce sont les teintes vives et sombres (magenta, bleu profond). Les composantes se
    /// mélangent codées, comme SwiftUI compose une couleur translucide. Dichotomie : le contraste baisse quand l'opacité monte,
    /// et c'est le cas qui compte ; une surface qui ne tient déjà pas pour l'encre donne 0.
    static func opaciteHautRetenue(teinte: TeinteLampe, surface: TeinteLampe, encrePrincipale: Double,
                                   encreSecondaire: Double, claire: Bool) -> Double {
        let plafond = opaciteHaut(claire: claire)
        func tient(_ a: Double) -> Bool {
            encresTiennent(fond: luminance(surface.melange(vers: teinte, a)),
                           encrePrincipale: encrePrincipale, encreSecondaire: encreSecondaire)
        }
        if tient(plafond) { return plafond }
        if !tient(0) { return 0 }
        var bas = 0.0, haut = plafond
        for _ in 0..<32 {
            let milieu = (bas + haut) / 2
            if tient(milieu) { bas = milieu } else { haut = milieu }
        }
        return bas
    }

    /// LA DÉCOUPE DU LISERÉ sous le texte du pied de tuile (chiffre, nom, pièce). Le remplissage est UNIFORME sur toute la
    /// largeur : on n'y pose rien (un rectangle de la couleur de la surface derrière le texte « mangeait » la moitié gauche du
    /// niveau et se lisait comme une tache coupée, relu par la personne le 23/11). Seul le LISERÉ (la lueur du bord et son filet de
    /// 1 pt) s'interrompt là où il passerait sous les lettres : un masque, jamais une peinture, dont le trou est le cadre du
    /// bloc de texte grossi de `decoupeDebord…` (à droite et verticalement) et dont les bords sont fondus sur `decoupeFondu`. Le liseré garde sa pleine
    /// force de l'autre côté du bloc, et partout où il ne croise pas le texte (le trou est un rectangle, pas une bande
    /// horizontale : un liseré loin au-dessus du texte n'est jamais touché).
    /// Points.
    /// Le flou d'un masque a pour écart-type son rayon : à `2 x decoupeFondu` du bord du trou il reste moins de 3 % de liseré
    /// (mesuré : à 8 pt d'un fondu de 5 il en restait 10 %, une ligne encore lisible sur le dernier mot). Les marges comptent
    /// donc le fondu : le texte est dans le trou plein, le fondu est AU-DELÀ.
    static let decoupeFondu: CGFloat = 4
    static let decoupeDebordDroite: CGFloat = 12
    /// Verticalement, la moitié de la lueur (7 pt) plus 5 pt de marge : une lueur qui n'a que sa queue sur la première ligne du
    /// chiffre s'efface déjà.
    static let decoupeDebordVertical: CGFloat = lueur + 5
    static let decoupeRayon: CGFloat = 8

    /// Le trou du masque, dans l'espace de la tuile, pour un bloc de texte `bloc` (dans le même espace). Il s'étend jusqu'au
    /// bord gauche de la tuile : la marge de la tuile (14 pt) ne laisserait sinon qu'un trait de 6 pt entre le bord et le texte,
    /// qui se lisait comme une poussière plutôt que comme le début du liseré.
    static func decoupe(bloc: CGRect) -> CGRect {
        let gauche = -2 * decoupeFondu
        let droite = bloc.maxX + decoupeDebordDroite
        let haut = bloc.minY - decoupeDebordVertical
        let bas = bloc.maxY + decoupeDebordVertical
        return CGRect(x: gauche, y: haut, width: max(droite - gauche, 0), height: max(bas - haut, 0))
    }
}

// MARK: - Le fond de la page

enum FondMaisonPlan {

    /// Au plus ce nombre de lueurs : les plus fortes. Vingt-quatre lampes ne font pas vingt-quatre dégradés.
    static let maxLueurs = 8
    /// Le rayon d'une lueur de fond, en points : assez pour déborder sur les tuiles voisines, pas sur la page entière.
    static let rayon: CGFloat = 320

    /// L'opacité du cœur d'une lueur : proportionnelle à la luminosité, plus discrète que le halo (le fond ne se remarque
    /// pas, il se sent).
    static func opacite(niveau: Int, claire: Bool) -> Double {
        let n = Double(min(max(niveau, 0), 100)) / 100
        return (claire ? 0.10 : 0.24) * n
    }
}

// MARK: - La secousse d'un échec

enum SecousseCourbe {
    static let amplitude: Double = 6
    static let oscillations: Double = 3

    /// Le décalage horizontal, en points, à la progression `p` d'une secousse (0 au départ et à l'arrivée) : une sinusoïde à
    /// trois allers-retours dont l'amplitude décroît linéairement. Une progression qui dépasse 1 reprend à 0 (l'effet lit le
    /// COMPTEUR d'échecs, qui n'a que des valeurs entières à l'arrêt).
    static func decalage(progression: Double, amplitude: Double = SecousseCourbe.amplitude) -> Double {
        guard progression.isFinite else { return 0 }
        let p = progression - progression.rounded(.down)
        return amplitude * (1 - p) * sin(p * 2 * .pi * oscillations)
    }
}

// MARK: - Une scène lancée

enum OndeSceneCourbe {

    /// Le plus grand rayon utile : de l'origine au coin le plus éloigné du bouton. Au-delà l'onde n'a plus rien à remplir.
    static func rayonMax(origine: CGPoint, taille: CGSize) -> CGFloat {
        let x = origine.x * taille.width, y = origine.y * taille.height
        let dx = max(x, taille.width - x), dy = max(y, taille.height - y)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Le rayon à un remplissage donné (0 à 1, un ressort peut le dépasser un instant : jamais négatif).
    static func rayon(remplissage: Double, max maximum: CGFloat) -> CGFloat {
        guard remplissage.isFinite else { return 0 }
        return max(0, CGFloat(remplissage)) * maximum
    }
}

// MARK: - L'arc du thermostat

enum ArcThermostat {
    /// L'arc part en bas à gauche (150°, mesurés depuis l'axe des x vers le bas, sens des aiguilles) et balaie 240°.
    static let departDegres: Double = 150
    static let balayageDegres: Double = 240

    static func angleDegres(fraction: Double) -> Double {
        departDegres + balayageDegres * min(max(fraction.isFinite ? fraction : 0, 0), 1)
    }

    /// Le point d'un angle sur un cercle (repère de la vue : y vers le bas).
    static func point(centre: CGPoint, rayon: CGFloat, degres: Double) -> CGPoint {
        let a = degres * .pi / 180
        return CGPoint(x: centre.x + rayon * CGFloat(cos(a)), y: centre.y + rayon * CGFloat(sin(a)))
    }
}

// MARK: - Le pas d'un thermostat

enum PasThermostat {

    /// La consigne après un pas vers le haut ou le bas : bornée, posée sur la grille du pas à partir du minimum (jamais
    /// 20,499999 : un flottant qui dérive se verrait sur l'écran).
    static func apres(_ consigne: Double, haut: Bool, min bas: Double, max haut_: Double, pas: Double) -> Double {
        guard consigne.isFinite, bas.isFinite, haut_.isFinite, pas.isFinite, pas > 0, haut_ >= bas else { return consigne }
        let cible = consigne + (haut ? pas : -pas)
        let k = ((cible - bas) / pas).rounded()
        let posee = bas + k * pas
        let propre = (posee * 1_000_000).rounded() / 1_000_000
        return Swift.min(Swift.max(propre, bas), haut_)
    }
}
