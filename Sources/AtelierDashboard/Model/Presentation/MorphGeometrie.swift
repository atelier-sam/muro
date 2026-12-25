import CoreGraphics
import Foundation

// La géométrie PURE du morph de la carte plein cadre (chantier « Animations de base », phase C).
//
// Le morph ne redessine rien : la carte est mise en page UNE fois à sa taille finale, photographiée UNE fois (un
// instantané bitmap), et c'est l'instantané qu'une couche Core Animation (`MorphInstantane`) fait grandir de la source
// au plein cadre, ou rétrécir du plein cadre à la source. Le texte n'est donc jamais rastérisé à ~100 tailles
// (le spike « contenu à l'échelle » fuyait 109 / 63 / 5 Mo en 30 cycles : un cache de glyphes par taille) mais une seule
// fois, à la taille finale ; ensuite c'est le serveur de rendu (GPU) qui met un bitmap à l'échelle.
//
// Ce fichier ne dit QUE les nombres : où est le cadre, quel rayon, quelle échelle de contenu, quelle opacité, à une
// progression donnée (0 = la source, 1 = le plein cadre). Les captures (progression figée) et les tests s'en servent ;
// la couche, elle, laisse un ressort Core Animation interpoler les mêmes extrémités.
//
// Aucun SwiftUI, aucun AppKit : tout se teste sans fenêtre.

/// L'état d'une couche de morph à une progression donnée.
struct EtatMorph: Equatable, Sendable {
    /// Le cadre de la couche (même repère que `depart` et `arrivee`).
    var cadre: CGRect
    /// Le rayon des coins.
    var rayon: CGFloat
    /// L'échelle UNIFORME de l'instantané (ancré en haut à gauche) : 1 à pleine page.
    var echelleContenu: CGFloat
    /// L'opacité de la couche ENTIÈRE. Toujours 1 pour un morph de cadre : le mur ne transparaît jamais dans la carte en
    /// vol (une couche translucide laissait voir « Calculette » sous « Raccourcis »). Seules la remontée et le fondu
    /// (carte sans élément d'origine) la font varier : il n'y a alors pas de cadre à tenir.
    var opacite: Double
    /// L'opacité de l'instantané DANS le cadre, qui est opaque (fond de la carte) : le contenu monte sur le premier tiers
    /// de la course, vite, sans jamais rendre le cadre transparent.
    var fonduContenu: Double = 1
    /// L'opacité de l'ombre portée (0 hors vol : à 0 et à 1 le cadre est sur la source ou au plein cadre, qui ont déjà la
    /// leur ou n'en ont pas besoin).
    var ombre: Double = 0
}

enum MorphGeometrie {

    /// Le tiers de la course où la tuile et l'instantané se fondent l'un dans l'autre.
    static let partFondu: Double = 1.0 / 3.0

    /// Une remontée (sans source, ou fermeture dure) se fond un peu plus vite que le ressort ne finit de s'amortir :
    /// la carte est transparente quand elle atteint le bas de sa course.
    static let partFonduRemontee: Double = 0.6

    /// L'échelle de l'instantané quand la couche a la taille de la source : « couvrir » (le plus grand des deux
    /// rapports), jamais « contenir ». L'instantané déborde alors la source d'un côté, le cadre le rogne, et il
    /// couvre toujours le cadre : aucune bande vide entre la source et le plein cadre (le cadre et le contenu
    /// grandissent par la même interpolation linéaire, donc l'écart reste de même signe de bout en bout).
    static func echelleDepart(depart: CGRect, arrivee: CGRect) -> CGFloat {
        guard arrivee.width > 0, arrivee.height > 0 else { return 1 }
        return max(depart.width / arrivee.width, depart.height / arrivee.height)
    }

    /// L'état à la progression `t`. `t` n'est pas borné : un ressort dépasse 1 un instant, le cadre le suit (une
    /// surcourse de quelques pour cent est ce qui fait « vivant »), l'opacité, elle, reste dans 0…1.
    static func etat(progression t: Double, depart: CGRect, arrivee: CGRect,
                     rayonDepart: CGFloat, rayonArrivee: CGFloat = 0) -> EtatMorph {
        let s0 = echelleDepart(depart: depart, arrivee: arrivee)
        let cadre = CGRect(x: lerp(depart.minX, arrivee.minX, t), y: lerp(depart.minY, arrivee.minY, t),
                           width: max(0, lerp(depart.width, arrivee.width, t)),
                           height: max(0, lerp(depart.height, arrivee.height, t)))
        return EtatMorph(cadre: cadre,
                         rayon: max(0, lerp(rayonDepart, rayonArrivee, t)),
                         echelleContenu: max(0, lerp(s0, 1, t)),
                         opacite: 1,
                         fonduContenu: fonduContenu(progression: t),
                         ombre: ombre(progression: t))
    }

    /// La progression d'un cadre donné entre `depart` (0) et `arrivee` (1), lue sur l'axe qui voyage le plus : une
    /// couche reprise en vol repart de là où elle est, et ses fondus avec elle. Hors course (ressort), la valeur
    /// dépasse 0…1 : c'est voulu.
    static func progression(cadre: CGRect, depart: CGRect, arrivee: CGRect) -> Double {
        let dl = arrivee.width - depart.width, dh = arrivee.height - depart.height
        if abs(dl) >= abs(dh), abs(dl) > 0.001 { return Double((cadre.width - depart.width) / dl) }
        if abs(dh) > 0.001 { return Double((cadre.height - depart.height) / dh) }
        return 1
    }

    /// L'état d'une REMONTÉE (sans source) ou d'un FONDU (Réduire) à la progression `t` : le cadre, le rayon et l'échelle
    /// vont tout droit de l'un à l'autre, l'opacité monte sur la part `partOpacite` de la course. Sert aux captures (le
    /// vrai vol, lui, est un ressort) : elles montrent le même point de la course que `etat` pour le morph de cadre.
    static func etatSimple(progression t: Double, depart: EtatMorph, arrivee: EtatMorph, partOpacite: Double) -> EtatMorph {
        EtatMorph(cadre: CGRect(x: lerp(depart.cadre.minX, arrivee.cadre.minX, t), y: lerp(depart.cadre.minY, arrivee.cadre.minY, t),
                                width: max(0, lerp(depart.cadre.width, arrivee.cadre.width, t)),
                                height: max(0, lerp(depart.cadre.height, arrivee.cadre.height, t))),
                  rayon: max(0, lerp(depart.rayon, arrivee.rayon, t)),
                  echelleContenu: max(0, lerp(depart.echelleContenu, arrivee.echelleContenu, t)),
                  opacite: partOpacite > 0 ? min(1, max(0, t / partOpacite)) : 1)
    }

    /// L'opacité de l'instantané dans le cadre opaque : 0 à la source (un fond plein, celui de la carte), 1 dès le premier
    /// tiers, et symétrique (à la fermeture la progression redescend, le contenu se retire sur le dernier tiers).
    static func fonduContenu(progression t: Double) -> Double {
        min(1, max(0, t / partFondu))
    }

    /// Le front de l'ombre : elle monte sur le premier quart de la course et s'éteint sur le dernier, de sorte qu'elle
    /// n'existe que pendant le vol (à 1 la carte occupe tout le canevas, une ombre y déborderait sur les marges d'une
    /// fenêtre qui n'est pas en 16:9 puis sauterait au retrait de la couche).
    static let partOmbre: Double = 0.25
    static func ombre(progression t: Double) -> Double {
        min(1, max(0, t / partOmbre)) * min(1, max(0, (1 - t) / partOmbre))
    }

    /// L'ombre portée de la couche, en points de canevas : un seul jeu de nombres pour la couche et les tests. Une ombre
    /// à `shadowPath` (un chemin donné, pas déduit de l'alpha de la couche) se calcule sans passe hors écran.
    static let ombreFlou: CGFloat = 28
    static let ombreDecalage: CGFloat = 12
    static let ombreOpaciteClair: Double = 0.30
    static let ombreOpaciteSombre: Double = 0.65

    /// Le filet clair du thème sombre, en vol seulement (même front que l'ombre) : un point d'épaisseur, `filetOpacite` de
    /// la couleur du jeton de palette à son plein. La couleur, elle, n'est jamais ici : elle vient de `Palette`.
    static let filetEpaisseur: CGFloat = 1
    static let filetOpacite: Double = 0.20

    /// Les valeurs d'une fonction de la progression aux instants du ressort, pour un fondu qui SUIT le cadre (une
    /// animation à images clés linéaire les rejoue) : `instants` est normalisé dans 0…1, `valeurs` va de `valeur(p0)` à
    /// `valeur(p1)`. Le ressort est échantillonné à 60 Hz ; entre deux points, une droite (jamais une courbe nommée).
    static func echantillons(ressort: RessortCA, duree: Double, de p0: Double, vers p1: Double,
                             valeur: (Double) -> Double) -> (instants: [Double], valeurs: [Double]) {
        let pas = 1.0 / 60.0
        let n = max(2, Int((duree / pas).rounded(.up)))
        var instants: [Double] = [], valeurs: [Double] = []
        for i in 0...n {
            let fraction = Double(i) / Double(n)
            let t = fraction * duree
            let p = i == n ? p1 : p0 + (p1 - p0) * ressort.valeur(a: t)
            instants.append(fraction)
            valeurs.append(valeur(p))
        }
        return (instants, valeurs)
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * CGFloat(t) }
}

/// Le passage du repère du CANEVAS (960 × 540, celui où les sources sont mesurées) au repère de la FENÊTRE (celui de
/// l'hôte AppKit où vit la couche). Le canevas est mis à l'échelle et centré par `RootView` ; la fenêtre peut avoir une
/// barre de titre transparente, et un écran autre que 16:9 : le cadre du canevas dans la fenêtre est MESURÉ
/// (`onGeometryChange(.global)`), jamais déduit de la taille de la fenêtre.
struct RepereCanevas: Equatable, Sendable {
    /// Où le canevas tombe dans la fenêtre.
    var cadre: CGRect
    /// La taille logique du canevas.
    var canevas: CGSize

    static let mur = CGSize(width: 960, height: 540)

    init(cadre: CGRect, canevas: CGSize = RepereCanevas.mur) {
        self.cadre = cadre
        self.canevas = canevas
    }

    /// Points de fenêtre par point de canevas.
    var echelle: CGFloat { canevas.width > 0 ? cadre.width / canevas.width : 1 }

    func versFenetre(_ r: CGRect) -> CGRect {
        CGRect(x: cadre.minX + r.minX * echelle, y: cadre.minY + r.minY * echelle,
               width: r.width * echelle, height: r.height * echelle)
    }

    func versFenetre(_ longueur: CGFloat) -> CGFloat { longueur * echelle }

    /// La carte ouverte, en repère canevas : l'arrivée du morph. Tout le canevas, ou sa partie 16:9 de gauche sur un écran
    /// très large (double panneau, `PlanCanevas.panneauGauche`).
    var plein: CGRect {
        canevas.width >= PlanCanevas.largeurDoublePanneau
            ? CGRect(origin: .zero, size: RepereCanevas.mur) : CGRect(origin: .zero, size: canevas)
    }
}

/// Un ressort Core Animation qui rend le même mouvement que `.spring(response:dampingFraction:)` de SwiftUI : le
/// jeton `.carte` reste la SEULE source des nombres (AGENTS.md : une seule spring pour ouvrir et fermer).
///
/// SwiftUI : `response` est la période de l'oscillation non amortie, `dampingFraction` le rapport d'amortissement ζ.
/// Avec une masse de 1 : raideur = ω² et amortissement = 2ζω, où ω = 2π / response.
struct RessortCA: Equatable, Sendable {
    var masse: Double
    var raideur: Double
    var amortissement: Double
    var reponse: Double
    var fraction: Double

    init(reponse: Double, amortissement fraction: Double) {
        let omega = 2 * Double.pi / max(reponse, 0.001)
        self.masse = 1
        self.raideur = omega * omega
        self.amortissement = 2 * fraction * omega
        self.reponse = reponse
        self.fraction = fraction
    }

    /// Le ressort du jeton `.carte`, sous la forme normale : le morph n'existe pas sous « Réduire ».
    static var carte: RessortCA {
        switch Mouvement.Jeton.carte.forme {
        case let .ressort(reponse, amortissement): RessortCA(reponse: reponse, amortissement: amortissement)
        // Le jeton `carte` est un ressort (testé) ; ce repli garde un mouvement sain si un jour il change de forme.
        case let .entreSortie(duree), let .sortie(duree): RessortCA(reponse: duree, amortissement: 1)
        }
    }

    /// La position normalisée (0 au départ, 1 à l'arrivée) à l'instant `t`, vitesse initiale nulle.
    func valeur(a t: Double) -> Double {
        let omega = 2 * Double.pi / max(reponse, 0.001)
        let z = fraction
        if t <= 0 { return 0 }
        if z < 1 {
            let omegaAmorti = omega * (1 - z * z).squareRoot()
            let decroissance = exp(-z * omega * t)
            return 1 - decroissance * (cos(omegaAmorti * t) + z * omega / omegaAmorti * sin(omegaAmorti * t))
        }
        // Critique ou sur-amorti : pas d'oscillation (le repli de `carte` est amorti à 1).
        return 1 - exp(-omega * t) * (1 + omega * t)
    }

    /// Le dernier instant où le ressort s'écarte de plus de `seuil` de sa cible : au-delà, la différence est
    /// invisible (0,001 de la course, moins d'un point sur 960). `logicallyComplete` de SwiftUI joue le même rôle ;
    /// la fin « physique » du ressort (`settlingDuration`) est bien plus longue pour rien.
    func dureeUtile(seuil: Double = 0.001) -> Double {
        let pas = 0.001
        var derniere = 0.0
        var t = 0.0
        while t < 10 {
            if abs(1 - valeur(a: t)) > seuil { derniere = t }
            t += pas
        }
        return derniere + pas
    }
}
