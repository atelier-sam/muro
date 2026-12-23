import SwiftUI
import AppKit
import MonitorEngine

// Le décor musical (halo de la page Ambient, onde du bas du Dashboard) joué par CORE ANIMATION (chantier #13).
//
// Pourquoi : mesuré le 16/11 sur l'app installée, Spotify en lecture, ces deux décors tenaient l'app à ~17 % de CPU
// (9 à 24 % par fenêtre de 5 s, 4,4 % en pause). Le sample montre 21 % du fil principal dans `CA::Transaction::flush`
// → `RBLayer display` : SwiftUI recalculait le graphe et redessinait des formes floutées de 36 à 150 pt vingt fois par
// seconde. Le halo d'incident a payé la même chose et l'a réglée de la même façon le 15/11 (`HaloRespirant`).
//
// Ici, chaque forme floutée est PHOTOGRAPHIÉE une seule fois (par `ImageRenderer`, la même forme SwiftUI que les
// captures, donc le même flou), en basse définition (un flou de 150 pt n'a aucun détail à perdre), puis :
// - le mouvement lent (dérive des blobs, respiration, défilement de l'onde) est une boucle que le SERVEUR DE RENDU joue
//   seul : l'app ne calcule plus aucune image ;
// - la réaction à la musique est une transaction minuscule posée à cadence fixe, interpolée par le serveur de rendu
//   (`Mouvement.reagirCA`) : jamais un redessin. Le halo : une échelle, 10 fois par seconde. L'onde (28/11) : 30 fois
//   par seconde, l'opacité de photos prises à plusieurs hauteurs (`PlanOnde.niveauxPhoto`), jamais une échelle.
//
// La forme SwiftUI animée par `HorlogeVivante` reste pour les captures (`instantFige` : `ImageRenderer` ne dessine pas
// une NSView) et pour « Réduire les animations » (décor figé à son premier dessin). Les deux formes lisent la MÊME
// géométrie (`PlanOnde`, `PlanHalo`), pure et testée.

// MARK: - Géométrie de l'onde

/// L'onde du Dashboard : deux vagues de fréquences et de vitesses différentes, qui réagissent CHACUNE à sa façon (28/11,
/// demande : « J'aime bien les rythmes, mais il faut juste que ça soit plus vivant ») :
/// - la grande suit les basses, relues 30 fois par seconde (`ampleur`, le battement d'avant, inchangé) : chaque coup
///   est vu (à 10 Hz, un coup de ~0,1 s était vu à moitié et en retard : le « rythme qui saute ») ;
/// - la petite suit le niveau, lissé (montée 0,15 s, descente 0,5 s) : elle respire au lieu de battre ;
/// - les deux coulent plus vite quand la musique s'emporte (niveau lissé sur 0,8 s) ;
/// - leurs crêtes ne montent pas partout pareil (`relief`).
/// Le flou ne s'étire JAMAIS : chaque hauteur est photographiée déjà floutée, et passer d'une hauteur à l'autre est un
/// fondu exact entre deux photos voisines (`alphaEcart`), pas une échelle sur une image floue.
enum PlanOnde {
    struct Vague: Equatable, Sendable {
        /// Nombre de bosses sur la largeur.
        let frequence: Double
        /// Vitesse de phase (rad/s) ; positive = le motif file vers la gauche.
        let vitesse: Double
        /// Hauteur relative de la crête à ampleur 1.
        let hauteur: Double
        /// Opacité du remplissage.
        let opacite: Double
        /// Le relief se répète toutes les `periodesRelief` périodes de la vague : la bande photographiée en couvre
        /// autant, pour que la boucle du défilement retombe exactement sur son image de départ. Choisi pour que le
        /// relief fasse ~0,55 tour sur la largeur, comme la maquette (1,6 / 3 = 0,53 ; 2,8 / 5 = 0,56).
        let periodesRelief: Int
        /// Déphasages des deux termes du relief (la maquette : i × 2,1 et i × 0,7) : les deux vagues ne culminent pas
        /// aux mêmes endroits.
        let phaseRelief: Double
        let phaseDetail: Double
        /// L'ampleur la plus haute que la musique peut demander à cette vague (niveaux à 1, réglage à 1) : la photo la
        /// plus haute. Testé contre `ampleur` et `ciblePetite`.
        let ampleurMax: Double
    }

    static let vagues: [Vague] = [
        Vague(frequence: 1.6, vitesse: 0.6, hauteur: 0.8, opacite: 0.7,
              periodesRelief: 3, phaseRelief: 0, phaseDetail: 0, ampleurMax: 1.35),
        Vague(frequence: 2.8, vitesse: -0.45, hauteur: 0.55, opacite: 0.5,
              periodesRelief: 5, phaseRelief: 2.1, phaseDetail: 0.7, ampleurMax: 1.2),
    ]
    /// Diffusion « vitre acrylique ».
    static let flou: CGFloat = 36
    /// Opacité de l'ensemble.
    static let opacite: Double = 0.9
    /// Pas du tracé (pt) : sous le flou, une ligne brisée de 5 pt est une courbe.
    static let pas: Double = 5
    /// Marge photographiée autour de la bande : le flou déborde de ~2,5 rayons.
    static let marge: CGFloat = flou * 2.5
    /// Définition des photos : le flou de 36 pt garde 18 px de flou, rien à perdre.
    static let echellePhoto: CGFloat = 0.5
    /// L'ampleur la plus basse (le socle, en silence) : la première photo.
    static let ampleurMin: Double = 0.5

    // MARK: Les poses et les passages (tâche #73)

    /// Assoupie (pause) : l'onde, réduite à son socle aux couleurs décolorées, descend de tant (pt) : une ligne basse dont
    /// la crête affleure le bord, sous son flou. Jamais une échelle (le flou ne s'étire pas) : une translation.
    static let abaissementAssoupi: CGFloat = 26
    /// La « ligne plate » d'où l'onde se relève à l'éveil quand elle ne dormait pas déjà (figée, effacée) : la crête du
    /// socle sous le bord, seul le haut du flou dépasse.
    static let abaissementPlat: CGFloat = 70
    /// L'opacité du socle assoupi, relative à celle du socle vif (≈ 0,45 au total pour la grande vague, la maquette).
    static let opaciteAssoupie: Float = 0.7
    /// La vitesse du défilement assoupi (1 = celle de la lecture).
    static let vitesseAssoupie: Float = 0.3
    /// La respiration de la ligne assoupie : de combien (pt) elle monte, en combien de temps (s, une demi-période).
    static let souffleAssoupi: Double = 7
    static let demiPeriodeSouffle: Double = 3.2
    /// La lumière du balayage : sa largeur (fraction de la zone) et son opacité au plus fort.
    static let largeurLumiere: CGFloat = 0.35
    static let opaciteLumiere: Float = 0.9     // 0,55 ne se voyait pas sur la crête qui dépasse du bord (planche du 02/12)
    /// L'entrée par la montée et la sortie par la descente de la VUE (SwiftUI, pt) : la descente pousse la zone entière
    /// (230 pt, dont 56 déjà sous le bord) hors de l'écran.
    static let montee: Double = 60
    static let descente: Double = 200

    // MARK: Réaction à la musique

    /// Lectures de la musique par seconde (l'onde seule ; le halo garde les siennes). À 10, une basse qui retombe en
    /// ~0,13 s était prise à moitié une fois sur deux (`DecorMusicalTests`, suite de coups).
    static let cadence: Double = 30
    /// Lissage de la petite vague : montée et descente (s).
    static let monteePetite: Double = 0.15
    static let descentePetite: Double = 0.5
    /// Lissage du niveau qui règle la vitesse (s), et ce que gagne la vitesse à niveau 1.
    static let lissageVitesse: Double = 0.8
    static let emportement: Double = 0.8

    /// Ampleur de la GRANDE vague d'après les niveaux audio : socle bien visible + réaction aux basses et au niveau,
    /// dosée par le réglage. Le battement d'avant le 28/11, inchangé.
    static func ampleur(_ lv: AudioLevels, dynamisme: Double) -> Double {
        0.5 + (lv.bass * 0.6 + lv.level * 0.25) * max(0.3, dynamisme)
    }

    /// Ce que vise la PETITE vague : surtout le niveau, un peu les basses.
    static func ciblePetite(_ lv: AudioLevels, dynamisme: Double) -> Double {
        0.5 + (lv.level * 0.5 + lv.bass * 0.2) * dynamisme
    }

    /// Un pas de lissage exponentiel de durée `dt` (s) vers `cible`, de constante de temps `constante` (s). Exact quel
    /// que soit le pas : deux pas de 1/60 s valent un pas de 1/30 s, la cadence ne change pas la courbe.
    static func lisser(_ valeur: Double, vers cible: Double, dt: Double, constante: Double) -> Double {
        guard dt > 0 else { return valeur }
        guard constante > 0 else { return cible }
        return valeur + (cible - valeur) * (1 - exp(-dt / constante))
    }

    /// L'état de la réaction : l'ampleur de chaque vague et le niveau lent qui règle leur vitesse.
    struct Reaction: Equatable, Sendable {
        var grande: Double
        var petite: Double
        var niveauLent: Double

        static let silence = Reaction(grande: ampleurMin, petite: ampleurMin, niveauLent: 0)

        /// L'ampleur de la vague `k` (0 = la grande).
        func ampleur(_ k: Int) -> Double { k == 0 ? grande : petite }
        /// Facteur de vitesse du défilement : 1 en silence, 1 + `emportement` quand la musique est à fond.
        var vitesseRelative: Double { 1 + emportement * min(1, max(0, niveauLent)) }
    }

    /// Un pas de la réaction : la grande vague prend l'ampleur de l'instant, la petite et la vitesse se lissent.
    static func pas(_ r: Reaction, _ lv: AudioLevels, dynamisme: Double, dt: Double) -> Reaction {
        let cible = ciblePetite(lv, dynamisme: dynamisme)
        return Reaction(
            grande: ampleur(lv, dynamisme: dynamisme),
            petite: lisser(r.petite, vers: cible, dt: dt, constante: cible > r.petite ? monteePetite : descentePetite),
            niveauLent: lisser(r.niveauLent, vers: lv.level, dt: dt, constante: lissageVitesse))
    }

    /// La réaction établie pour des niveaux tenus (les lissages arrivés) : ce que dessine un instant figé.
    static func repos(_ lv: AudioLevels, dynamisme: Double) -> Reaction {
        Reaction(grande: ampleur(lv, dynamisme: dynamisme), petite: ciblePetite(lv, dynamisme: dynamisme),
                 niveauLent: lv.level)
    }

    // MARK: Forme

    /// Période spatiale (pt) de la vague sur une zone de `largeur`.
    static func periode(largeur: Double, vague: Vague) -> Double { largeur / vague.frequence }

    /// Période du MOTIF (pt) : la vague et son relief ensemble.
    static func periodeMotif(largeur: Double, vague: Vague) -> Double {
        periode(largeur: largeur, vague: vague) * Double(vague.periodesRelief)
    }

    /// Ce que le motif a parcouru à l'instant `t` (pt) : y(x, t) = forme(x + avance).
    static func avance(t: Double, largeur: Double, vague: Vague) -> Double {
        vague.vitesse * periode(largeur: largeur, vague: vague) / (2 * .pi) * t
    }

    /// Le relief : un facteur de 0,54 à 1,10 sur la hauteur des crêtes, en fonction de l'abscisse dans le MOTIF (`xi`).
    /// Les valeurs de la maquette (`reliefCorrige`) : 0,82 + 0,18 sin(…) + 0,1 sin(…). Il est cuit dans la bande
    /// photographiée : il défile avec la vague (la maquette le faisait aussi dériver seul, très lentement ; une photo
    /// ne le peut pas).
    static func relief(xi: Double, largeur: Double, vague: Vague) -> Double {
        let u = xi / periodeMotif(largeur: largeur, vague: vague) * 2 * .pi
        return 0.82 + 0.18 * sin(u + vague.phaseRelief) + 0.1 * sin(2 * u + vague.phaseDetail)
    }

    /// Hauteur de la crête en fraction de la zone. Bornée à 1 : la crête ne dépasse JAMAIS la zone, quels que soient
    /// l'ampleur, le réglage et le relief.
    static func crete(ampleur: Double, relief: Double, vague: Vague) -> Double {
        min(1, max(0, vague.hauteur * ampleur * relief))
    }

    /// Ordonnée (depuis le haut) de la vague au point `x` d'une zone `largeur` × `hauteurZone`, à l'instant `t`.
    static func y(x: Double, largeur: Double, hauteurZone: Double, t: Double, vague: Vague, ampleur: Double) -> Double {
        let xi = x + avance(t: t, largeur: largeur, vague: vague)
        let r = relief(xi: xi, largeur: largeur, vague: vague)
        let bosse = 0.5 + 0.5 * sin(xi / periode(largeur: largeur, vague: vague) * 2 * .pi)
        return hauteurZone - hauteurZone * crete(ampleur: ampleur, relief: r, vague: vague) * bosse
    }

    /// Le contour fermé de la vague entre `xDebut` et `xFin` (le bas de la zone fait le fond), dans le repère où x = 0
    /// est le bord gauche de la zone ; `origine` décale le tracé dans le repère du dessin.
    static func chemin(largeur: Double, hauteurZone: Double, t: Double, vague: Vague, ampleur: Double,
                       xDebut: Double = 0, xFin: Double? = nil, origine: CGPoint = .zero) -> Path {
        let fin = xFin ?? largeur
        var p = Path()
        p.move(to: CGPoint(x: xDebut - origine.x, y: hauteurZone - origine.y))
        var x = xDebut
        while x <= fin + pas / 2 {
            let xx = min(x, fin)
            let yy = y(x: xx, largeur: largeur, hauteurZone: hauteurZone, t: t, vague: vague, ampleur: ampleur)
            p.addLine(to: CGPoint(x: xx - origine.x, y: yy - origine.y))
            x += pas
        }
        p.addLine(to: CGPoint(x: fin - origine.x, y: hauteurZone - origine.y))
        p.closeSubpath()
        return p
    }

    // MARK: Défilement

    /// Temps pour que le motif (vague et relief) file d'une période de motif entière, à vitesse 1 (s).
    static func dureeMotif(_ vague: Vague) -> Double { 2 * .pi / abs(vague.vitesse) * Double(vague.periodesRelief) }

    /// La bande photographiée et son défilement. La bande couvre la zone plus une période de MOTIF (côté d'où vient
    /// le motif) : décalée de 0 à `fin`, elle couvre toujours toute la zone, et à `fin` elle montre exactement l'image
    /// de 0 (vague ET relief).
    struct Bande: Equatable {
        /// Abscisse du bord gauche de la bande (hors marge), dans le repère de la zone.
        let xDebut: Double
        /// Abscisse du bord droit (hors marge).
        let xFin: Double
        /// Décalage horizontal au bout d'une période de motif (−R ou +R).
        let fin: Double
    }

    static func bande(largeur: Double, vague: Vague) -> Bande {
        let r = periodeMotif(largeur: largeur, vague: vague)
        // y(x, t) = y(x + avance(t), 0) : le contenu file de −avance(t).
        return vague.vitesse >= 0
            ? Bande(xDebut: 0, xFin: largeur + r, fin: -r)
            : Bande(xDebut: -r, xFin: largeur, fin: r)
    }

    /// Le décalage de la bande à l'instant `t` (dans [0, fin]) : ce que joue le défilement Core Animation à vitesse 1.
    static func decalage(t: Double, largeur: Double, vague: Vague) -> Double {
        let r = periodeMotif(largeur: largeur, vague: vague)
        let parcouru = abs(avance(t: t, largeur: largeur, vague: vague)).truncatingRemainder(dividingBy: r)
        return vague.vitesse >= 0 ? -parcouru : parcouru
    }

    // MARK: Photos à plusieurs hauteurs

    /// Nombre de hauteurs photographiées par vague, du socle (`ampleurMin`) à `ampleurMax`. Deux voisines sont assez
    /// proches pour que leur fondu, sous un flou de 36 pt, ne montre jamais deux crêtes (test pixel) : 25 pt d'écart de
    /// crête au plus pour la grande vague (230 × 0,8 × relief 1,1 × 0,85 / 7 ≈ 24,6 pt ; à 7 hauteurs, 28,7 pt).
    static let niveauxPhoto = 8

    /// L'ampleur de la photo `j` de la vague.
    static func ampleurPhoto(_ j: Int, vague: Vague) -> Double {
        ampleurMin + (vague.ampleurMax - ampleurMin) * Double(j) / Double(niveauxPhoto - 1)
    }

    /// La place continue d'une ampleur dans la gamme des photos (0 … niveauxPhoto − 1), bornée.
    static func rang(ampleur: Double, vague: Vague) -> Double {
        let u = (ampleur - ampleurMin) / (vague.ampleurMax - ampleurMin) * Double(niveauxPhoto - 1)
        return min(Double(niveauxPhoto - 1), max(0, u))
    }

    /// Opacité de la couche `j` pour une ampleur au rang `u`. La couche 0 est la photo du socle, toujours pleine ; la
    /// couche j ≥ 1 est l'ÉCART de la photo j − 1 à la photo j (`alphaEcart`), pleine sous le rang, nulle au-dessus,
    /// fractionnaire entre deux : la pile montre exactement l'interpolation entre les deux photos voisines.
    static func opaciteCouche(_ j: Int, rang u: Double) -> Double {
        j == 0 ? 1 : min(1, max(0, u - Double(j - 1)))
    }

    /// L'alpha de la couche d'écart qui, posée à l'opacité f par-dessus la photo `bas` (alpha a), montre EXACTEMENT
    /// l'interpolation linéaire vers la photo `haut` (alpha b) : a + f·d·(1 − a) = a + f·(b − a). Même teinte partout,
    /// donc la couleur suit l'alpha. `a` ne vaut jamais 1 (l'opacité de la vague est en dessous) ; borné par prudence.
    static func alphaEcart(bas a: Double, haut b: Double) -> Double {
        guard a < 1 else { return 0 }
        return min(1, max(0, (b - a) / (1 - a)))
    }
}

// MARK: - Géométrie du halo musical

/// Le halo de la page Ambient : trois blobs flous aux couleurs de la pochette, qui dérivent lentement (Lissajous de 40 à
/// 50 s), respirent, et que la musique fait danser (chaque blob sur SA bande : basses, niveau, mélange).
enum PlanHalo {
    /// Ancrages (fractions de l'écran, depuis le centre) qui étalent les couleurs.
    static let ancrages: [(x: CGFloat, y: CGFloat)] = [(-0.26, -0.20), (0.30, 0.10), (-0.05, 0.28)]
    static let diametre: CGFloat = 640
    static let flou: CGFloat = 150
    /// Discret et STABLE : la musique joue sur la taille et le déplacement, jamais sur l'opacité.
    static let opacite: Double = 0.4
    static let marge: CGFloat = flou * 2.5
    /// Jusqu'où porte un disque flouté, et son opacité du centre au bord : un disque passé par un flou gaussien.
    static let rayonFloute: CGFloat = diametre / 2 + marge
    static func profilFloute(_ c: Color) -> [Gradient.Stop] {
        (0...16).map { k in
            let part = Double(k) / 16, ecart = (part * rayonFloute - diametre / 2) / flou
            return Gradient.Stop(color: c.opacity(k == 16 ? 0 : 0.5 * erfc(ecart / 2.0.squareRoot())), location: part)
        }
    }
    /// Un flou de 150 pt garde 30 px de flou à 0,2 : rien à perdre.
    static let echellePhoto: CGFloat = 0.2

    /// Pulsations (rad/s) de la dérive horizontale, verticale et de la respiration.
    static let omegaX = 0.16, omegaY = 0.12, omegaSouffle = 0.25
    /// Amplitude de la dérive, en fraction de la largeur et de la hauteur.
    static let ampleurX: CGFloat = 0.18, ampleurY: CGFloat = 0.22
    /// Respiration : ±5 % de la taille.
    static let souffle: Double = 0.05
    /// Assoupi (pause, tâche #73) : la dérive et la respiration ralenties à tant de leur vitesse.
    static let vitesseAssoupie: Float = 0.35

    static func phase(_ i: Int) -> Double { Double(i) * 2.2 }

    /// Luminosité du blob : à peine plus claire que la base (style Apple : discret, même ambiance).
    static func luminosite(sombre: Bool) -> Double { sombre ? 0.34 : 0.86 }

    /// La réaction du blob `i` (0 en silence ou réglage à 0).
    static func reaction(_ i: Int, _ lv: AudioLevels, dynamisme: Double) -> Double {
        let bandes = [lv.bass, lv.level, (lv.bass + lv.level) / 2]
        return bandes[i % bandes.count] * dynamisme
    }

    /// Facteur d'ampleur de la dérive (la musique AMPLIFIE la trajectoire).
    static func ampleurDerive(reaction: Double) -> Double { 1 + reaction * 0.8 }
    /// Gonflement musical de la taille (hors respiration).
    static func gonflement(reaction: Double) -> Double { 1 + reaction * 0.55 }

    /// Décalage du blob `i` depuis son ancrage à l'instant `t` (forme SwiftUI).
    static func derive(_ i: Int, t: Double, largeur: CGFloat, hauteur: CGFloat, reaction: Double) -> CGSize {
        let ph = phase(i), amp = CGFloat(ampleurDerive(reaction: reaction))
        return CGSize(width: CGFloat(sin(t * omegaX + ph)) * largeur * ampleurX * amp,
                      height: CGFloat(cos(t * omegaY + ph * 1.4)) * hauteur * ampleurY * amp)
    }

    /// Échelle du blob à l'instant `t` (forme SwiftUI) : respiration × gonflement.
    static func echelle(_ i: Int, t: Double, reaction: Double) -> Double {
        (1 + souffle * sin(t * omegaSouffle + phase(i))) * gonflement(reaction: reaction)
    }

    // Les boucles Core Animation vont de −A à +A (début de cycle = minimum). Une sinusoïde est à son minimum quand sa
    // phase vaut −π/2 (sinus) ou π (cosinus) : l'avance place chaque boucle à la phase du blob.

    /// Avance de la boucle horizontale du blob `i` (s) : sin(ω·t + φ) vaut −1 quand t = −avance.
    static func avanceX(_ i: Int) -> Double { (phase(i) + .pi / 2) / omegaX }
    /// Avance de la boucle verticale : cos(ω·t + 1,4 φ) vaut −1 quand t = −avance.
    static func avanceY(_ i: Int) -> Double { (phase(i) * 1.4 - .pi) / omegaY }
    /// Avance de la respiration.
    static func avanceSouffle(_ i: Int) -> Double { (phase(i) + .pi / 2) / omegaSouffle }
    /// Demi-périodes (s) des trois boucles.
    static var demiPeriodeX: Double { .pi / omegaX }
    static var demiPeriodeY: Double { .pi / omegaY }
    static var demiPeriodeSouffle: Double { .pi / omegaSouffle }
}

// MARK: - Photo d'une forme floutée

/// Photographie une vue SwiftUI (une forme et son flou) en `CGImage`, à la définition donnée. Une fois par couleur et par
/// taille, jamais par image.
@MainActor
enum PhotoDecor {
    static func photo<V: View>(_ vue: V, taille: CGSize, echelle: CGFloat) -> CGImage? {
        let renderer = ImageRenderer(content: vue.frame(width: taille.width, height: taille.height))
        renderer.scale = echelle
        renderer.isOpaque = false
        return renderer.cgImage
    }

    /// L'alpha (0…1) de chaque pixel d'une photo, ligne 0 = HAUT de l'image. Pur CoreGraphics : appelée hors du fil
    /// principal (`VueOndeCA.preparer`).
    nonisolated static func alphas(_ image: CGImage) -> (largeur: Int, hauteur: Int, valeurs: [Float])? {
        let l = image.width, h = image.height
        var octets = [UInt8](repeating: 0, count: l * h)
        let ok = octets.withUnsafeMutableBytes { tampon -> Bool in
            guard let ctx = CGContext(data: tampon.baseAddress, width: l, height: h, bitsPerComponent: 8, bytesPerRow: l,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
            else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: l, height: h))
            return true
        }
        guard ok else { return nil }
        return (l, h, octets.map { Float($0) / 255 })
    }

    /// Une image d'UNE teinte (composantes sRGB 0…1) dont l'alpha (0…255) est donné, ligne 0 = haut. Pur calcul, sans
    /// AppKit : appelée hors du fil principal (`VueOndeCA.teinter`).
    nonisolated static func teinte(_ alphas: [UInt8], largeur: Int, hauteur: Int, rouge: CGFloat, vert: CGFloat, bleu: CGFloat) -> CGImage? {
        guard alphas.count == largeur * hauteur else { return nil }
        var pixels = [UInt8](repeating: 0, count: largeur * hauteur * 4)
        let r = Float(min(1, max(0, rouge))), v = Float(min(1, max(0, vert))), b = Float(min(1, max(0, bleu)))
        for i in 0..<(largeur * hauteur) {
            let a = Float(alphas[i])
            // Prémultiplié : la couleur porte déjà l'alpha.
            pixels[i * 4] = UInt8((r * a).rounded())
            pixels[i * 4 + 1] = UInt8((v * a).rounded())
            pixels[i * 4 + 2] = UInt8((b * a).rounded())
            pixels[i * 4 + 3] = alphas[i]
        }
        guard let donnees = CGDataProvider(data: Data(pixels) as CFData),
              let espace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: largeur, height: hauteur, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: largeur * 4,
                       space: espace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: donnees, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

// MARK: - Vue Core Animation commune

/// Une NSView de décor : aucune interaction, des couches qui bouclent seules, et une réaction posée à cadence fixe
/// (`intervalleReaction`, propre à chaque décor) tant que le décor est animé.
@MainActor
class VueDecorCA: NSView {
    /// Cadence de la réaction à la musique, par défaut (le halo) : 10 i/s, chacune glissant en 0,1 s (le serveur de rendu
    /// interpole entre deux). Un décor la redéfinit pour lui seul (l'onde : 30 i/s) ; le halo n'en change pas.
    class var intervalleReaction: TimeInterval { 0.1 }
    /// Le conteneur, en coordonnées « y vers le bas » (comme SwiftUI).
    let conteneur = CALayer()
    var niveaux: () -> AudioLevels = { .zero }
    var dynamisme: Double = 0.6
    private(set) var anime = false
    private var minuterie: Timer?
    /// L'intervalle de la minuterie posée (nil à l'arrêt) : ce que la vue DEMANDE au système, lu par les tests.
    var intervalleMinuterie: TimeInterval? { minuterie?.timeInterval }
    private var derniers: AudioLevels?
    /// L'instant (temps des médias) de la lecture précédente : le pas de temps des lissages.
    private var dernierTic: CFTimeInterval?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        conteneur.isGeometryFlipped = true
        conteneur.masksToBounds = false
        layer?.addSublayer(conteneur)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        conteneur.frame = bounds
        CATransaction.commit()
    }

    /// Ce que l'appelant a demandé en dernier : rejoué quand la vue entre dans une fenêtre.
    private var demande = false

    /// La pose tenue (tâche #73). La réaction à la musique (la minuterie) ne tourne QUE vivante : assoupi, figé ou effacé,
    /// l'app ne lit plus les niveaux (la capture audio est d'ailleurs arrêtée en pause), seules les boucles lentes
    /// éventuelles tournent, jouées par le serveur de rendu.
    var pose: PoseDecor = .vivant

    /// Pose ou retire les boucles et la réaction. Idempotent : SwiftUI rappelle `updateNSView` souvent.
    func basculer(anime: Bool) {
        demande = anime
        let fenetre = window != nil
        let voulu = anime && fenetre
        if voulu != self.anime || (voulu && !bouclesPosees) {
            self.anime = voulu
            retirerBoucles()
            if voulu { poserBoucles() }
        }
        reglerMinuterie(voulu && pose.reagit)
    }

    /// Rejoue la dernière demande (après un changement de pose : la minuterie suit la pose).
    func rebasculer() { basculer(anime: demande) }

    private func reglerMinuterie(_ voulue: Bool) {
        guard voulue != (minuterie != nil) else { return }
        minuterie?.invalidate()
        minuterie = nil
        derniers = nil
        dernierTic = nil
        guard voulue else { return }
        let intervalle = type(of: self).intervalleReaction
        let m = Timer(timeInterval: intervalle, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tic() }
        }
        m.tolerance = intervalle / 4
        RunLoop.main.add(m, forMode: .common)
        minuterie = m
        tic()
    }

    // MARK: Figer (tâche #73)

    /// Tout s'arrête net à l'état courant : le temps du conteneur passe à 0, sans saut de phase (`changerVitesseCA`) ; les
    /// boucles restent posées et repartent d'où elles étaient.
    private(set) var fige = false

    func figer(_ oui: Bool) {
        guard oui != fige else { return }
        fige = oui
        Mouvement.changerVitesseCA(conteneur, vitesse: oui ? 0 : 1)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Sortie de fenêtre : plus rien ne tourne (la minuterie retient la vue). Entrée : la demande est rejouée.
        // Sans cela, une vue que SwiftUI met à jour AVANT de l'installer dans sa fenêtre (cas d'une page montée une fois,
        // dont rien ne change ensuite) restait figée : mesuré au banc le 28/11, 0 lecture par seconde.
        let voulu = demande
        if window == nil {
            basculer(anime: false)
            demande = voulu
        } else if voulu {
            basculer(anime: true)
        }
    }

    private func tic() {
        let maintenant = CACurrentMediaTime()
        // Le premier pas après une pause ne lisse rien (dt = 0) ; un pas n'excède jamais une seconde.
        let dt = dernierTic.map { min(1, max(0, maintenant - $0)) } ?? 0
        dernierTic = maintenant
        avancer(niveaux(), dt: dt)
    }

    /// Une lecture de la musique. Par défaut (le halo) : la réaction glisse vers les niveaux s'ils ont changé.
    func avancer(_ lv: AudioLevels, dt: Double) {
        guard lv != derniers else { return }
        derniers = lv
        Mouvement.reagirCA(duree: type(of: self).intervalleReaction) { reagir(lv) }
    }

    // À surcharger.
    var bouclesPosees: Bool { false }
    func poserBoucles() {}
    func retirerBoucles() {}
    func reagir(_ lv: AudioLevels) {}
}

// MARK: - L'onde en Core Animation

struct OndeCA: NSViewRepresentable {
    let couleur: NSColor
    let niveaux: () -> AudioLevels
    let dynamisme: Double
    let anime: Bool
    /// La pose et le passage à jouer (tâche #73) : par défaut l'onde vivante d'avant, sans passage.
    var passage: PassageDecor = .vivant

    func makeNSView(context: Context) -> VueOndeCA { VueOndeCA(frame: .zero) }

    func updateNSView(_ vue: VueOndeCA, context: Context) {
        vue.niveaux = niveaux
        vue.dynamisme = dynamisme
        vue.couleur = couleur
        vue.basculer(anime: anime)
        vue.appliquer(passage)
    }
}

/// Ce qu'une vue Core Animation du décor reçoit de la scène (tâche #73) : la pose à tenir et, s'il y en a un, le passage à
/// jouer une fois (son numéro le distingue ; un passage qui n'est plus frais n'est jamais rejoué).
struct PassageDecor: Equatable {
    var pose: PoseDecor
    var effets: Set<EffetPonctuel> = []
    var numero: Int? = nil
    var frais: Bool = false
    /// Le changement de pose se pose d'un coup (« aucun » à la lecture, « figer » à la pause, « Réduire »).
    var instantane: Bool = false

    static let vivant = PassageDecor(pose: .vivant)

    /// Le passage d'une scène, sous une chorégraphie.
    static func depuis(_ scene: SceneMusicale, _ c: ChoregraphieMusique, reduit: Bool, maintenant: Date = Date()) -> PassageDecor {
        let pose = PlanDecorMusical.pose(scene.phase, c) ?? .fige
        let p = scene.passage
        let instantane = reduit || pose == .fige || pose == .efface || (p?.moment == .lecture && c.lecture == .aucun)
        return PassageDecor(pose: pose, effets: PlanDecorMusical.effets(p, c, reduit: reduit), numero: p?.numero,
                            frais: p?.frais(a: maintenant) ?? false, instantane: instantane)
    }
}

/// L'onde jouée par Core Animation. Par vague : une BANDE qui défile (boucle du serveur de rendu, sa vitesse suit la
/// musique par `Mouvement.changerVitesseCA`) et, dedans, `PlanOnde.niveauxPhoto` couches empilées : la photo du socle
/// puis les écarts d'une hauteur à la suivante. La musique, 30 fois par seconde, ne pose que leurs opacités.
@MainActor
final class VueOndeCA: VueDecorCA {
    static let cleDefilement = "defilement"
    override class var intervalleReaction: TimeInterval { 1 / PlanOnde.cadence }

    var couleur: NSColor = .clear {
        // Comparée par ses composantes sRGB, pas par `isEqual` : SwiftUI refabrique la `NSColor` à chaque mise à jour
        // de la vue, et une couleur dynamique neuve peut ne pas être « égale » à l'ancienne. Une fausse différence
        // re-teinterait les photos à chaque rafraîchissement du modèle : le coût reviendrait.
        didSet { if !Self.memeTeinte(couleur, oldValue) { teintees = false; needsLayout = true } }
    }

    static func memeTeinte(_ a: NSColor, _ b: NSColor) -> Bool {
        guard let x = a.usingColorSpace(.sRGB), let y = b.usingColorSpace(.sRGB) else { return a.isEqual(b) }
        let e: CGFloat = 1.0 / 512
        return abs(x.redComponent - y.redComponent) < e && abs(x.greenComponent - y.greenComponent) < e
            && abs(x.blueComponent - y.blueComponent) < e && abs(x.alphaComponent - y.alphaComponent) < e
    }

    /// Par vague : la bande qui défile et ses couches (socle, puis écarts) ; au-dessus, le socle ASSOUPI (aux couleurs
    /// décolorées, visible en pause) et la LUMIÈRE du balayage (le socle en blanc, vue par un masque en dégradé qui passe).
    private struct CouchesVague {
        let bande = CALayer()
        let couches: [CALayer]
        let assoupie = CALayer()
        let lumiere = CALayer()
        let masque = CAGradientLayer()
    }
    private var vagues: [CouchesVague] = []
    /// L'onde couchée (translation verticale, jamais une échelle) puis sa respiration (boucle lente), au-dessus des bandes.
    private let abaisse = CALayer()
    private let souffle = CALayer()
    static let cleSouffle = "souffle"
    /// Les alphas des couches, par vague, de la taille POSÉE, calculés une fois par taille (`ImageRenderer`, le flou de
    /// SwiftUI). Un changement de teinte (une autre pochette) ne fait que les re-teinter : aucune nouvelle photo.
    /// En octets : 7 couches × 2 vagues × ~0,4 Mpx ≈ 5,6 Mo (en flottants, 22 Mo).
    private var alphasCouches: [AlphasVague] = []
    /// La taille dont les images sont POSÉES (nil avant la première pose).
    private var photographiees: CGSize?
    /// La taille de la dernière préparation lancée : un `layout()` de plus à la même taille n'en relance pas une.
    private var tailleDemandee: CGSize?
    private var teintees = false
    private(set) var reaction = PlanOnde.Reaction.silence

    override init(frame: NSRect) {
        super.init(frame: frame)
        // L'opacité de l'ensemble est dans les photos (`photographier`), pas sur le conteneur : posée sur lui, Core
        // Animation l'appliquerait à CHAQUE couche de la pile (sans opacité de groupe), et la pile ne montrerait plus
        // l'interpolation exacte entre deux photos.
        conteneur.addSublayer(abaisse)
        abaisse.addSublayer(souffle)
        for _ in PlanOnde.vagues {
            let v = CouchesVague(couches: (0..<PlanOnde.niveauxPhoto).map { _ in CALayer() })
            for c in v.couches + [v.assoupie, v.lumiere] {
                c.contentsGravity = .resize
                v.bande.addSublayer(c)
            }
            v.assoupie.opacity = 0
            // La lumière : le socle peint en blanc, que seul le masque (transparent, noir, transparent) laisse voir.
            v.lumiere.isHidden = true
            v.lumiere.opacity = PlanOnde.opaciteLumiere
            v.masque.startPoint = CGPoint(x: 0, y: 0.5)
            v.masque.endPoint = CGPoint(x: 1, y: 0.5)
            v.masque.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
            v.lumiere.mask = v.masque
            souffle.addSublayer(v.bande)
            vagues.append(v)
        }
    }

    override func layout() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        abaisse.frame = bounds
        souffle.frame = abaisse.bounds
        CATransaction.commit()
        super.layout()
        layoutOnde()
    }

    override var bouclesPosees: Bool { vagues.first?.bande.animation(forKey: Self.cleDefilement) != nil }

    private func layoutOnde() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        // Une nouvelle taille, ou une teinte demandée avant que la taille en cours ait ses alphas : tout est refait.
        if tailleDemandee != bounds.size || (!teintees && photographiees != bounds.size) {
            preparer(photographier: true)
        } else if !teintees {
            preparer(photographier: false)
        }
    }

    // MARK: Préparation des images, hors du fil principal (28/11)
    //
    // POURQUOI : depuis les photos à plusieurs hauteurs (#55), une taille neuve coûtait 16 photos PLUS le calcul de leurs
    // alphas et de leurs écarts, pixel par pixel, sur le fil principal, dans `layout()` : 2,8 à 4,2 s mesurées en debug
    // selon la charge du Mac, dont 72 à 115 ms de photos seulement (le reste : alphas et écarts). Le mur se figeait à chaque montage du Dashboard (la page 2 qui arrive, le
    // premier affichage) : les apparitions et les ressorts de SwiftUI repartaient en retard (le morph mesurait sa tuile
    // en pleine remontée, le carrousel ne prenait qu'une image en 0,9 s). Désormais :
    // - le fil principal ne fait que les photos (`ImageRenderer` l'exige), UNE par tour de boucle : une image peut être
    //   dessinée entre deux ;
    // - alphas, écarts et teinte sont calculés hors du fil principal ;
    // - tout est posé d'un bloc (cadres, images, boucles) : jusque-là, les anciennes images restent dans leurs anciens
    //   cadres (jamais un flou étiré dans un cadre neuf) ; au premier montage, l'onde arrive dès qu'elle est prête.
    // Une préparation plus récente rend la précédente caduque (`generation`), et l'annule.

    /// Les alphas des couches d'une vague (socle puis écarts, ligne 0 = haut), à la définition des photos.
    struct AlphasVague: Sendable {
        let largeur: Int
        let hauteur: Int
        let couches: [[UInt8]]
    }

    /// Les photos d'une vague, du socle à la plus haute, et l'opacité qui leur sera donnée. Une `CGImage` est immuable :
    /// la passer à un autre fil est sûr.
    private struct PhotosVague: @unchecked Sendable {
        let photos: [CGImage]
        let opacite: Float
    }

    /// Ce qu'une préparation rend : les alphas (gardés pour une re-teinte) et les images teintées, par vague.
    private struct Preparation: @unchecked Sendable {
        let alphas: [AlphasVague]
        let images: [[CGImage?]]
    }

    private var generation = 0
    private var tachePreparation: Task<Void, Never>?
    /// Vrai tant qu'une préparation (photos d'une taille neuve, ou re-teinte) n'est pas posée (lu par les tests, qui
    /// l'attendent).
    var teinteEnCours: Bool { tachePreparation != nil }
    /// Durée (s) du plus long morceau de la dernière préparation passé sur le fil principal (une photo, ou la pose).
    private(set) var plusLongBlocage: CFTimeInterval = 0

    private func preparer(photographier: Bool) {
        let taille = bounds.size
        let c = couleur.usingColorSpace(.sRGB) ?? .white
        let (r, v, b) = (c.redComponent, c.greenComponent, c.blueComponent)
        // Le socle assoupi (tâche #73) : la même onde aux couleurs décolorées et assombries, teintée une fois.
        let a = PlanDecorMusical.teinteAssoupie(r: Double(r), g: Double(v), b: Double(b))
        let alphasPoses = alphasCouches
        teintees = true
        tailleDemandee = taille
        generation += 1
        let ce = generation
        tachePreparation?.cancel()
        plusLongBlocage = 0
        tachePreparation = Task { [weak self] in
            var pire: CFTimeInterval = 0
            var photos: [PhotosVague] = []
            if photographier {
                for vague in PlanOnde.vagues {
                    var images: [CGImage] = []
                    for j in 0..<PlanOnde.niveauxPhoto {
                        await Self.tourSuivant()
                        if Task.isCancelled || self == nil { return }
                        let debut = CACurrentMediaTime()
                        if let image = Self.photo(vague: vague, niveau: j, taille: taille) { images.append(image) }
                        pire = max(pire, CACurrentMediaTime() - debut)
                    }
                    // L'opacité de la vague et celle de l'ensemble vont dans l'alpha : la pile de couches les atteint
                    // sans opacité de groupe (une passe hors écran de plus à chaque image).
                    photos.append(PhotosVague(photos: images, opacite: Float(vague.opacite * PlanOnde.opacite)))
                }
            }
            let prises = photos
            let calcul = Task.detached(priority: .userInitiated) { () -> Preparation? in
                let alphas = photographier ? prises.compactMap { Self.alphas(de: $0) } : alphasPoses
                guard !Task.isCancelled, alphas.count == PlanOnde.vagues.count else { return nil }
                var images: [[CGImage?]] = []
                for alph in alphas {
                    if Task.isCancelled { return nil }
                    var teintees = alph.couches.map {
                        PhotoDecor.teinte($0, largeur: alph.largeur, hauteur: alph.hauteur, rouge: r, vert: v, bleu: b)
                    }
                    // Après les couches : le socle assoupi, puis le socle blanc de la lumière du balayage.
                    let socle = alph.couches.first ?? []
                    teintees.append(PhotoDecor.teinte(socle, largeur: alph.largeur, hauteur: alph.hauteur,
                                                      rouge: a.r, vert: a.g, bleu: a.b))
                    teintees.append(PhotoDecor.teinte(socle, largeur: alph.largeur, hauteur: alph.hauteur,
                                                      rouge: 1, vert: 1, bleu: 1))
                    images.append(teintees)
                }
                return Preparation(alphas: alphas, images: images)
            }
            let resultat = await withTaskCancellationHandler { await calcul.value } onCancel: { calcul.cancel() }
            guard let self, self.generation == ce else { return }
            self.tachePreparation = nil
            guard let resultat, !Task.isCancelled else {
                // Aucune photo lisible : le prochain `layout()` réessaie (rien n'est posé, les anciennes images restent).
                if photographier { self.tailleDemandee = nil }
                return
            }
            let debut = CACurrentMediaTime()
            self.poser(resultat, taille: taille, nouvelleTaille: photographier)
            self.plusLongBlocage = max(pire, CACurrentMediaTime() - debut)
        }
    }

    /// Rend la main à la boucle principale (une image peut être dessinée) avant de reprendre.
    private static func tourSuivant() async {
        await withCheckedContinuation { (suite: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { suite.resume() }
        }
    }

    /// La bande d'une vague dans le repère de la zone : zone + une période de motif + marges.
    private static func cadreBande(_ vague: PlanOnde.Vague, taille: CGSize) -> CGRect {
        let w = Double(taille.width), h = Double(taille.height), m = PlanOnde.marge
        let b = PlanOnde.bande(largeur: w, vague: vague)
        return CGRect(x: b.xDebut - m, y: -m, width: b.xFin - b.xDebut + 2 * m, height: h + 2 * m)
    }

    /// La photo de la vague à la hauteur `niveau`, sur sa bande, à t = 0, en BLANC plein (la teinte et l'opacité viennent
    /// après). `ImageRenderer` : le flou de SwiftUI, celui des captures.
    private static func photo(vague: PlanOnde.Vague, niveau j: Int, taille: CGSize) -> CGImage? {
        let w = Double(taille.width), h = Double(taille.height)
        let cadre = cadreBande(vague, taille: taille)
        let a = PlanOnde.ampleurPhoto(j, vague: vague)
        let forme = Canvas { ctx, _ in
            ctx.fill(PlanOnde.chemin(largeur: w, hauteurZone: h, t: 0, vague: vague, ampleur: a,
                                     xDebut: cadre.minX, xFin: cadre.maxX, origine: cadre.origin),
                     with: .color(.white))
        }.blur(radius: PlanOnde.flou)
        return PhotoDecor.photo(forme, taille: cadre.size, echelle: PlanOnde.echellePhoto)
    }

    /// Les alphas des couches d'une vague d'après ses photos (hors du fil principal).
    private nonisolated static func alphas(de p: PhotosVague) -> AlphasVague? {
        var lues: [[Float]] = []
        var dims = (0, 0)
        for image in p.photos {
            guard let lu = PhotoDecor.alphas(image) else { continue }
            dims = (lu.largeur, lu.hauteur)
            lues.append(lu.valeurs.map { $0 * p.opacite })
        }
        guard !lues.isEmpty else { return nil }
        return AlphasVague(largeur: dims.0, hauteur: dims.1, couches: couches(lues))
    }

    /// Pose une préparation d'un bloc : cadres des bandes, images, boucles (leur période dépend de la largeur), opacités.
    private func poser(_ p: Preparation, taille: CGSize, nouvelleTaille: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (k, vague) in PlanOnde.vagues.enumerated() where k < vagues.count && k < p.images.count {
            let cadre = Self.cadreBande(vague, taille: taille)
            if nouvelleTaille { vagues[k].bande.frame = cadre }
            for (j, c) in vagues[k].couches.enumerated() {
                if nouvelleTaille { c.frame = CGRect(origin: .zero, size: cadre.size) }
                c.contents = j < p.images[k].count ? p.images[k][j] : nil
            }
            let n = PlanOnde.niveauxPhoto
            for (j, c) in [(n, vagues[k].assoupie), (n + 1, vagues[k].lumiere)] {
                if nouvelleTaille { c.frame = CGRect(origin: .zero, size: cadre.size) }
                c.contents = j < p.images[k].count ? p.images[k][j] : nil
            }
        }
        CATransaction.commit()
        alphasCouches = p.alphas
        let changee = photographiees != taille
        photographiees = taille
        if changee {
            if anime { retirerBoucles(); poserBoucles() }
            // Une onde assoupie (ou figée en dormant) garde son socle décoloré : la réaction n'y pose rien.
            if !endormie { poserOpacites(anime: false) }
        }
    }

    /// Les alphas des couches d'une vague d'après ses photos : la photo du socle, puis l'écart de chaque photo à la
    /// suivante (`PlanOnde.alphaEcart`, pixel par pixel).
    nonisolated static func couches(_ photos: [[Float]]) -> [[UInt8]] {
        func octet(_ a: Float) -> UInt8 { UInt8((min(1, max(0, a)) * 255).rounded()) }
        guard let socle = photos.first else { return [] }
        var sortie = [socle.map(octet)]
        for j in photos.indices.dropFirst() {
            let bas = photos[j - 1], haut = photos[j]
            var ecart = [UInt8](repeating: 0, count: bas.count)
            for i in bas.indices {
                ecart[i] = octet(Float(PlanOnde.alphaEcart(bas: Double(bas[i]), haut: Double(haut[i]))))
            }
            sortie.append(ecart)
        }
        return sortie
    }

    override func poserBoucles() {
        // La période du défilement suit la bande POSÉE (ses images), pas une taille dont les images se préparent encore.
        let w = Double(photographiees?.width ?? bounds.width)
        guard w > 0 else { return }
        for (k, vague) in PlanOnde.vagues.enumerated() {
            let fin = PlanOnde.bande(largeur: w, vague: vague).fin
            Mouvement.remettreTempsCA(vagues[k].bande)
            vagues[k].bande.add(Mouvement.defilementCA(chemin: "transform.translation.x", de: 0, vers: fin,
                                                       duree: PlanOnde.dureeMotif(vague)),
                                forKey: Self.cleDefilement)
        }
        vitessePosee = 1
        // Assoupie : le défilement ralenti et la ligne qui respire (le serveur de rendu les joue seuls).
        if endormie { endormirBoucles() }
    }

    override func retirerBoucles() {
        for v in vagues {
            v.bande.removeAnimation(forKey: Self.cleDefilement)
            Mouvement.remettreTempsCA(v.bande)
        }
        souffle.removeAnimation(forKey: Self.cleSouffle)
        vitessePosee = 1
    }

    // MARK: Les poses et les passages (tâche #73)

    /// L'onde montre le socle assoupi (décoloré, couché) : depuis une transition vers `assoupi`, et tant qu'elle n'est
    /// pas revenue vivante (une pause figée ou effacée APRÈS l'assoupissement garde ce visage).
    private(set) var endormie = false
    /// La pose déjà posée (nil avant le premier passage : il se pose d'un coup, sans animation).
    private var posee: PoseDecor?
    /// Le numéro du dernier passage joué (un passage ne joue qu'une fois).
    private var numeroJoue: Int?
    /// Jusqu'à quand une transition tient les opacités (la réaction ne les reprend qu'après).
    private var finTransition: CFTimeInterval = 0

    /// Applique ce que la scène demande. Idempotent : seuls un changement de pose et un passage neuf font quelque chose.
    func appliquer(_ p: PassageDecor) {
        let neuf = p.numero != nil && p.numero != numeroJoue
        if neuf { numeroJoue = p.numero }
        let effets = neuf && p.frais ? p.effets : []
        if posee != p.pose {
            let avant = posee
            posee = p.pose
            pose = p.pose
            transition(de: avant, vers: p.pose, releve: effets.contains(.releve), instantane: avant == nil || p.instantane)
            rebasculer()
        }
        if effets.contains(.balayage) { balayer() }
    }

    private func transition(de avant: PoseDecor?, vers apres: PoseDecor, releve: Bool, instantane: Bool) {
        let reduit = instantane
        switch apres {
        case .fige, .efface:
            // Net, à l'état courant (l'effacement est le fondu SwiftUI de la vue entière).
            figer(true)
        case .assoupi:
            figer(false)
            endormie = true
            reaction = .silence
            // Le fondu d'abord, PUIS le défilement ralenti : les couches vivent sous la bande, une bande ralentie à 0,3
            // étirerait aussi leur fondu (1,2 s → 4 s).
            Mouvement.transitionCA(.assoupir, reduit: reduit, {
                for v in self.vagues {
                    for c in v.couches where c.opacity != 0 { c.opacity = 0 }
                    v.assoupie.opacity = PlanOnde.opaciteAssoupie
                }
                self.abaisse.transform = CATransform3DMakeTranslation(0, PlanOnde.abaissementAssoupi, 0)
            }, fin: { [weak self] in
                guard let self, self.endormie, self.anime else { return }
                self.endormirBoucles()
            })
        case .vivant:
            figer(false)
            let dormait = endormie
            endormie = false
            souffle.removeAnimation(forKey: Self.cleSouffle)
            if bouclesPosees { for v in vagues { Mouvement.changerVitesseCA(v.bande, vitesse: 1) } }
            vitessePosee = 1
            reaction = .silence
            if releve && !reduit {
                // L'onde se relève d'une ligne plate : depuis la ligne assoupie, ou posée à plat si elle ne dormait pas.
                if !dormait {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    abaisse.transform = CATransform3DMakeTranslation(0, PlanOnde.abaissementPlat, 0)
                    CATransaction.commit()
                }
                finTransition = CACurrentMediaTime() + Mouvement.dureeTransitionCA(.eveil)
                Mouvement.transitionCA(.eveil, reduit: false) { self.poserReveil() }
            } else {
                Mouvement.transitionCA(.fondu, reduit: reduit || !dormait) { self.poserReveil() }
            }
        }
    }

    /// L'onde vivante au repos : le socle vif, plus de socle assoupi, à sa place.
    private func poserReveil() {
        for v in vagues { v.assoupie.opacity = 0 }
        abaisse.transform = CATransform3DIdentity
        appliquerOpacites()     // dans la transaction de l'appelant : les couches glissent avec elle
    }

    /// Les boucles de l'onde assoupie : le défilement ralenti, la respiration de la ligne.
    private func endormirBoucles() {
        guard bouclesPosees else { return }
        for v in vagues { Mouvement.changerVitesseCA(v.bande, vitesse: PlanOnde.vitesseAssoupie) }
        vitessePosee = Double(PlanOnde.vitesseAssoupie)
        if souffle.animation(forKey: Self.cleSouffle) == nil {
            souffle.add(Mouvement.boucleCA([Mouvement.animationCA(chemin: "transform.translation.y", de: 0,
                                                                  vers: -PlanOnde.souffleAssoupi)],
                                           demiPeriode: PlanOnde.demiPeriodeSouffle),
                        forKey: Self.cleSouffle)
        }
    }

    /// Une lumière passe de gauche à droite sur l'onde : sur chaque bande, le socle blanc vu par un masque en dégradé que
    /// Core Animation fait glisser sur toute la zone. Une fois, puis la lumière est cachée (rien ne reste à composer).
    private func balayer() {
        guard anime, !fige, photographiees != nil, bounds.width > 0 else { return }
        let w = bounds.width
        let largeur = w * PlanOnde.largeurLumiere
        for v in vagues {
            // Le bord gauche de la zone dans le repère de la bande, à l'instant (la bande défile).
            let decalage = (v.bande.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat) ?? 0
            let gauche = -v.bande.frame.minX - decalage
            let depart = gauche - largeur / 2, arrivee = gauche + w + largeur / 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            v.masque.bounds = CGRect(x: 0, y: 0, width: largeur, height: v.bande.bounds.height)
            v.masque.position = CGPoint(x: arrivee, y: v.bande.bounds.height / 2)
            v.lumiere.isHidden = false
            CATransaction.commit()
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard self != nil else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    v.lumiere.isHidden = true
                    CATransaction.commit()
                }
            }
            v.masque.add(Mouvement.jouerCA(.balayage, chemin: "position.x", de: Double(depart), vers: Double(arrivee)),
                         forKey: "balayage")
            CATransaction.commit()
        }
    }

    /// La vitesse posée sur les bandes (1 = celle de `PlanOnde.vagues`).
    private(set) var vitessePosee: Double = 1

    override func avancer(_ lv: AudioLevels, dt: Double) {
        reaction = PlanOnde.pas(reaction, lv, dynamisme: dynamisme, dt: dt)
        // Pendant la relève, la transition tient les opacités : la réaction ne les reprend qu'à son terme.
        guard !endormie, CACurrentMediaTime() >= finTransition else { return }
        poserOpacites(anime: true)
        // La vitesse ne change que par petites touches (niveau lissé sur 0,8 s) : on ne la repose qu'au-delà de 0,5 %.
        let v = reaction.vitesseRelative
        if abs(v - vitessePosee) > 0.005, bouclesPosees {
            for x in vagues { Mouvement.changerVitesseCA(x.bande, vitesse: Float(v)) }
            vitessePosee = v
        }
    }

    /// Pose les opacités des couches d'après la réaction : glissées en une lecture (1/30 s) quand l'onde vit, d'un coup
    /// sinon. Seules les couches qui changent sont touchées (une transaction minuscule).
    private func poserOpacites(anime: Bool) {
        let corps = { self.appliquerOpacites() }
        if anime {
            Mouvement.reagirCA(duree: Self.intervalleReaction, corps)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            corps()
            CATransaction.commit()
        }
    }

    /// Les opacités des couches d'après la réaction, posées dans la transaction en cours (seules celles qui changent).
    private func appliquerOpacites() {
        for (k, vague) in PlanOnde.vagues.enumerated() {
            let u = PlanOnde.rang(ampleur: reaction.ampleur(k), vague: vague)
            for (j, c) in vagues[k].couches.enumerated() {
                let o = Float(PlanOnde.opaciteCouche(j, rang: u))
                if c.opacity != o { c.opacity = o }
            }
        }
    }

    /// Pour les tests et les captures : impose une réaction, sans glissement.
    func imposer(_ r: PlanOnde.Reaction) {
        reaction = r
        poserOpacites(anime: false)
    }
}

// MARK: - Le halo musical en Core Animation

struct HaloMusicalCA: NSViewRepresentable {
    /// Couleurs déjà posées à leur luminosité (au plus trois).
    let couleurs: [NSColor]
    let niveaux: () -> AudioLevels
    let dynamisme: Double
    let anime: Bool
    /// La pose et le passage à jouer (tâche #73).
    var passage: PassageDecor = .vivant

    func makeNSView(context: Context) -> VueHaloMusicalCA { VueHaloMusicalCA(couleurs: couleurs) }

    func updateNSView(_ vue: VueHaloMusicalCA, context: Context) {
        vue.niveaux = niveaux
        vue.dynamisme = dynamisme
        vue.basculer(anime: anime)
        vue.appliquer(passage)
    }
}

@MainActor
final class VueHaloMusicalCA: VueDecorCA {
    static let cleX = "deriveX", cleY = "deriveY", cleSouffle = "souffle"

    /// Les couches d'un blob, de l'extérieur vers l'intérieur.
    private struct Blob {
        let ancre = CALayer()       // position : centre + ancrage
        let ampli = CALayer()       // échelle : la musique amplifie la dérive (et la taille, compensée plus bas)
        let deriveX = CALayer()     // boucle : translation horizontale
        let deriveY = CALayer()     // boucle : translation verticale
        let souffle = CALayer()     // boucle : respiration
        let gonfle = CALayer()      // échelle : gonflement musical, divisé par l'amplification
        let disque = CALayer()      // la photo floutée
        let assoupi = CALayer()     // la même, aux couleurs décolorées (pause, tâche #73), photographiée à la première pause
    }

    /// La palette est fixée à la création : un changement de pochette fabrique une vue neuve (fondu croisé SwiftUI).
    let couleurs: [NSColor]
    private var blobs: [Blob] = []
    private var taillePosee: CGSize?

    init(couleurs: [NSColor]) {
        self.couleurs = Array(couleurs.prefix(PlanHalo.ancrages.count))
        super.init(frame: .zero)
        conteneur.masksToBounds = true
        let cote = PlanHalo.diametre + 2 * PlanHalo.marge
        let taille = CGSize(width: cote, height: cote)
        for c in self.couleurs {
            let b = Blob()
            b.ancre.addSublayer(b.ampli)
            b.ampli.addSublayer(b.deriveX)
            b.deriveX.addSublayer(b.deriveY)
            b.deriveY.addSublayer(b.souffle)
            b.souffle.addSublayer(b.gonfle)
            b.gonfle.addSublayer(b.disque)
            let forme = Circle().fill(Color(nsColor: c))
                .frame(width: PlanHalo.diametre, height: PlanHalo.diametre)
                .blur(radius: PlanHalo.flou)
            b.disque.bounds = CGRect(origin: .zero, size: taille)
            b.disque.position = .zero
            b.disque.contents = PhotoDecor.photo(forme, taille: taille, echelle: PlanHalo.echellePhoto)
            b.disque.contentsGravity = .resize
            b.disque.opacity = Float(PlanHalo.opacite)
            b.assoupi.bounds = b.disque.bounds
            b.assoupi.position = .zero
            b.assoupi.contentsGravity = .resize
            b.assoupi.opacity = 0
            b.gonfle.addSublayer(b.assoupi)
            conteneur.addSublayer(b.ancre)
            blobs.append(b)
        }
    }

    override var bouclesPosees: Bool { blobs.first?.deriveX.animation(forKey: Self.cleX) != nil }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0, taillePosee != bounds.size else { return }
        taillePosee = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, b) in blobs.enumerated() {
            let a = PlanHalo.ancrages[i]
            b.ancre.position = CGPoint(x: bounds.width / 2 + a.x * bounds.width, y: bounds.height / 2 + a.y * bounds.height)
        }
        reagir(.zero)
        CATransaction.commit()
        if anime { retirerBoucles(); poserBoucles() }   // les amplitudes dépendent de la taille
    }

    override func poserBoucles() {
        let w = Double(bounds.width), h = Double(bounds.height)
        guard w > 0, h > 0 else { return }
        let ax = w * Double(PlanHalo.ampleurX), ay = h * Double(PlanHalo.ampleurY)
        for (i, b) in blobs.enumerated() {
            b.deriveX.add(Mouvement.boucleCA([Mouvement.animationCA(chemin: "transform.translation.x", de: -ax, vers: ax)],
                                             demiPeriode: PlanHalo.demiPeriodeX, avance: PlanHalo.avanceX(i)),
                          forKey: Self.cleX)
            b.deriveY.add(Mouvement.boucleCA([Mouvement.animationCA(chemin: "transform.translation.y", de: -ay, vers: ay)],
                                             demiPeriode: PlanHalo.demiPeriodeY, avance: PlanHalo.avanceY(i)),
                          forKey: Self.cleY)
            b.souffle.add(Mouvement.boucleCA([Mouvement.animationCA(chemin: "transform.scale", de: 1 - PlanHalo.souffle,
                                                                    vers: 1 + PlanHalo.souffle)],
                                             demiPeriode: PlanHalo.demiPeriodeSouffle, avance: PlanHalo.avanceSouffle(i)),
                          forKey: Self.cleSouffle)
        }
        if endormi { ralentir(true) }
    }

    override func retirerBoucles() {
        for b in blobs {
            b.deriveX.removeAnimation(forKey: Self.cleX)
            b.deriveY.removeAnimation(forKey: Self.cleY)
            b.souffle.removeAnimation(forKey: Self.cleSouffle)
            Mouvement.remettreTempsCA(b.deriveX)
        }
    }

    // MARK: Les poses (tâche #73)

    /// Le halo montre ses couleurs assoupies (décolorées, assombries) et dérive lentement.
    private(set) var endormi = false
    private var posee: PoseDecor?

    /// Applique ce que la scène demande. Idempotent : seul un changement de pose fait quelque chose (le halo n'a pas
    /// d'effet ponctuel : l'apparition et le changement de pochette sont le fondu croisé SwiftUI d'une vue neuve).
    func appliquer(_ p: PassageDecor) {
        guard posee != p.pose else { return }
        let avant = posee
        posee = p.pose
        pose = p.pose
        let instantane = avant == nil || p.instantane
        switch p.pose {
        case .fige, .efface:
            figer(true)
        case .assoupi:
            figer(false)
            photographierAssoupis()
            endormi = true
            // Le fondu vers les couleurs assoupies d'abord, puis la dérive ralentit (ralentie pendant, elle étirerait aussi
            // le fondu : il vit dans les mêmes couches).
            Mouvement.transitionCA(.assoupir, reduit: instantane, {
                self.reagir(.zero)
                for b in self.blobs {
                    b.disque.opacity = 0
                    b.assoupi.opacity = Float(PlanHalo.opacite)
                }
            }, fin: { [weak self] in
                guard let self, self.endormi else { return }
                self.ralentir(true)
            })
        case .vivant:
            figer(false)
            let dormait = endormi
            endormi = false
            ralentir(false)
            let jeton: Mouvement.Jeton = p.effets.contains(.releve) && p.frais ? .eveil : .fondu
            Mouvement.transitionCA(jeton, reduit: instantane || !dormait) {
                for b in self.blobs {
                    b.disque.opacity = Float(PlanHalo.opacite)
                    b.assoupi.opacity = 0
                }
            }
        }
        rebasculer()
    }

    /// La dérive et la respiration (boucles portées sous `deriveX`) à leur vitesse assoupie, ou à la vitesse normale.
    private func ralentir(_ oui: Bool) {
        guard bouclesPosees else { return }
        for b in blobs { Mouvement.changerVitesseCA(b.deriveX, vitesse: oui ? PlanHalo.vitesseAssoupie : 1) }
    }

    /// Les photos assoupies : la couleur de chaque blob décolorée et assombrie (`PlanDecorMusical.teinteAssoupie`), le même
    /// flou. Une fois par vue (une palette neuve fabrique une vue neuve), à la première pause seulement.
    private func photographierAssoupis() {
        guard blobs.first?.assoupi.contents == nil else { return }
        let cote = PlanHalo.diametre + 2 * PlanHalo.marge
        for (b, c) in zip(blobs, couleurs) {
            let forme = Circle().fill(Color(nsColor: PlanDecorMusical.teinteAssoupie(c)))
                .frame(width: PlanHalo.diametre, height: PlanHalo.diametre)
                .blur(radius: PlanHalo.flou)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            b.assoupi.contents = PhotoDecor.photo(forme, taille: CGSize(width: cote, height: cote), echelle: PlanHalo.echellePhoto)
            CATransaction.commit()
        }
    }

    override func reagir(_ lv: AudioLevels) {
        for (i, b) in blobs.enumerated() {
            let r = PlanHalo.reaction(i, lv, dynamisme: dynamisme)
            let ampli = PlanHalo.ampleurDerive(reaction: r)
            b.ampli.transform = CATransform3DMakeScale(CGFloat(ampli), CGFloat(ampli), 1)
            let g = PlanHalo.gonflement(reaction: r) / ampli
            b.gonfle.transform = CATransform3DMakeScale(CGFloat(g), CGFloat(g), 1)
        }
    }

    /// Pour les tests : les couches qui portent les boucles et les photos.
    var nombreDeBlobs: Int { blobs.count }
    var photosPosees: Bool { blobs.allSatisfy { $0.disque.contents != nil } }
    func boucles(du blob: Int) -> [String] {
        let b = blobs[blob]
        return [(b.deriveX, Self.cleX), (b.deriveY, Self.cleY), (b.souffle, Self.cleSouffle)]
            .filter { $0.0.animation(forKey: $0.1) != nil }.map(\.1)
    }
}

extension VueOndeCA {
    /// Pour les tests.
    var photosPosees: Bool { vagues.allSatisfy { $0.couches.allSatisfy { $0.contents != nil } } }
    var defilementsPoses: Int { vagues.filter { $0.bande.animation(forKey: Self.cleDefilement) != nil }.count }
    /// Les opacités posées (modèle) des couches de la vague `k`.
    func opacites(_ k: Int) -> [Double] { vagues[k].couches.map { Double($0.opacity) } }
    /// La largeur (pt) du cadre POSÉ de la bande de la vague `k`.
    func largeurBande(_ k: Int) -> Double { Double(vagues[k].bande.frame.width) }
    /// La vitesse du temps de la bande de la vague `k`.
    func vitesseBande(_ k: Int) -> Double { Double(vagues[k].bande.speed) }
    /// Aucune couche n'est étirée : la bande et ses couches gardent l'échelle 1 (le flou garde sa forme).
    var aucuneEchelle: Bool {
        vagues.allSatisfy { v in
            CATransform3DIsIdentity(v.bande.transform) && v.couches.allSatisfy { CATransform3DIsIdentity($0.transform) }
        }
    }
    // Les poses (tâche #73).
    /// L'opacité posée du socle assoupi de la vague `k`, et s'il est photographié.
    func opaciteAssoupie(_ k: Int) -> Double { Double(vagues[k].assoupie.opacity) }
    var assoupiesPhotographiees: Bool { vagues.allSatisfy { $0.assoupie.contents != nil && $0.lumiere.contents != nil } }
    /// De combien (pt) l'onde est couchée (posé).
    var abaissement: Double { Double(abaisse.transform.m42) }
    /// La respiration de la ligne assoupie est posée.
    var soufflePose: Bool { souffle.animation(forKey: Self.cleSouffle) != nil }
    /// La lumière du balayage est visible (en course).
    var lumiereEnCourse: Bool { vagues.contains { !$0.lumiere.isHidden } }
    /// La vitesse du temps du conteneur (0 = figé).
    var vitesseConteneur: Double { Double(conteneur.speed) }
}

extension VueHaloMusicalCA {
    /// Pour les tests (tâche #73) : l'opacité posée du disque vif et du disque assoupi du blob `i`, la vitesse de sa dérive.
    func opacitesBlob(_ i: Int) -> (vif: Double, assoupi: Double) {
        (Double(blobs[i].disque.opacity), Double(blobs[i].assoupi.opacity))
    }
    var assoupisPhotographies: Bool { blobs.allSatisfy { $0.assoupi.contents != nil } }
    func vitesseDerive(_ i: Int) -> Double { Double(blobs[i].deriveX.speed) }
    var vitesseConteneur: Double { Double(conteneur.speed) }
}
