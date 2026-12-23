import AppKit
import SwiftUI
import QuartzCore

// Le temps écoulé qui roule ses chiffres, joué par Core Animation (23/11).
//
// Le chiffre qui change roulait par `.contentTransition(.numericText())` : SwiftUI repassait TOUT l'arbre du mur à
// chaque image des 0,45 s de la roulade (cf. `CouchesCA.swift`). Ici chaque chiffre est une COUCHE portant l'image de
// son glyphe, photographiée une fois par SwiftUI (`PhotoVue`, la même police, la même encre) ; quand un chiffre
// change, l'app pose la couche du nouveau chiffre et la valeur d'arrivée, le serveur de rendu joue la roulade
// (l'ancien chiffre monte et s'efface, le nouveau monte d'en dessous et apparaît), même durée que le jeton `fondu`.
//
// La forme SwiftUI (`Text` + `chiffreAnime`) reste pour les captures (instant figé) et pour « Réduire les animations »
// (`ChiffresRoulants`). Ni l'une ni l'autre ne passe par `numericText` brut (`ChiffreAnimeGardeTests`).

// MARK: - Le plan, pur et testé

enum PlanChiffres {
    /// De combien le chiffre qui roule se décale, en fraction de la hauteur de la ligne : l'ancien monte d'autant, le
    /// nouveau part d'autant plus bas. Assez pour qu'on voie rouler, pas assez pour entrer dans la ligne voisine.
    static let decalageRelatif: CGFloat = 0.6

    /// Les positions (dans `nouveau`) dont le caractère diffère de `ancien` : celles-là roulent, les autres restent.
    /// Deux textes de longueur différente (9:59 → 10:00) n'ont plus de position commune sûre : tout roule.
    static func changes(de ancien: String, vers nouveau: String) -> [Int] {
        let a = Array(ancien), n = Array(nouveau)
        guard a.count == n.count else { return Array(n.indices) }
        return n.indices.filter { a[$0] != n[$0] }
    }

    /// L'abscisse de chaque caractère : la somme des avances de ceux qui le précèdent.
    static func abscisses(avances: [CGFloat]) -> [CGFloat] {
        var x: CGFloat = 0
        return avances.map { avance in defer { x += avance }; return x }
    }
}

// MARK: - Les glyphes : mesurés puis photographiés une fois

@MainActor
final class JeuGlyphes {
    struct Cle: Hashable {
        let taille: CGFloat
        let couleur: Color
        let echelle: CGFloat
    }

    struct Glyphe {
        let image: CGImage?
        /// La taille de l'image en points (déborde l'avance de moins d'un pixel : arrondie au pixel supérieur).
        let tailleImage: CGSize
    }

    private static var jeux: [Cle: JeuGlyphes] = [:]
    /// Les jeux gardés : le jour et la nuit, deux tailles. Au-delà, le plus ancien part : jamais de croissance sans fin.
    private static let plafond = 8
    private static var ordre: [Cle] = []

    static func pour(_ cle: Cle) -> JeuGlyphes {
        if let jeu = jeux[cle] { return jeu }
        let jeu = JeuGlyphes(cle)
        jeux[cle] = jeu
        ordre.append(cle)
        if ordre.count > plafond { jeux[ordre.removeFirst()] = nil }
        return jeu
    }

    let cle: Cle
    private var glyphes: [Character: Glyphe] = [:]
    private init(_ cle: Cle) { self.cle = cle }

    func glyphe(_ c: Character) -> Glyphe {
        if let g = glyphes[c] { return g }
        let avance = Self.avance(c, taille: cle.taille)
        let largeurPixel = (avance.width * cle.echelle).rounded(.up) / cle.echelle
        let hauteurPixel = (avance.height * cle.echelle).rounded(.up) / cle.echelle
        let photo = PhotoVue.photographier(
            Self.texte(String(c), taille: cle.taille, couleur: cle.couleur)
                .frame(width: largeurPixel, height: hauteurPixel, alignment: .topLeading),
            echelle: cle.echelle)
        let g = Glyphe(image: photo?.image, tailleImage: CGSize(width: largeurPixel, height: hauteurPixel))
        glyphes[c] = g
        return g
    }

    /// Le `Text` d'un caractère : le MÊME que celui de la forme SwiftUI (police, taille, encre).
    nonisolated static func texte(_ s: String, taille: CGFloat, couleur: Color) -> some View {
        Text(verbatim: s).font(Typo.sans(taille)).foregroundStyle(couleur).fixedSize()
    }

    // Avances : indépendantes de l'échelle et de l'encre, mesurées une fois par taille et par caractère.
    private struct CleAvance: Hashable { let taille: CGFloat; let c: Character }
    private static var avances: [CleAvance: CGSize] = [:]

    static func avance(_ c: Character, taille: CGFloat) -> CGSize {
        let cle = CleAvance(taille: taille, c: c)
        if let a = avances[cle] { return a }
        let a = PhotoVue.mesurer(texte(String(c), taille: taille, couleur: .black))
        avances[cle] = a
        return a
    }

    /// La taille d'un texte posé caractère par caractère : somme des avances, hauteur d'une ligne.
    static func mesurer(_ texte: String, taille: CGFloat) -> CGSize {
        var largeur: CGFloat = 0, hauteur: CGFloat = 0
        for c in texte {
            let a = avance(c, taille: taille)
            largeur += a.width
            hauteur = max(hauteur, a.height)
        }
        if hauteur == 0 { hauteur = avance("0", taille: taille).height }
        return CGSize(width: largeur, height: hauteur)
    }
}

// MARK: - La vue

@MainActor
final class VueChiffresCA: VueCouchesCA {
    private(set) var texte = ""
    private var taille: CGFloat = 13
    private var couleur: Color = .black
    private var fentes: [CALayer] = []
    private var echelleDesImages: CGFloat = 0
    /// Pour les tests : les couches qui jouent encore une roulade (entrantes ou sortantes).
    private(set) var roulades = 0

    /// Ce que les vues de chiffres ont POSÉ sur leurs couches depuis le lancement du processus, toutes vues confondues.
    /// Il existe pour les bancs : quand le temps écoulé roule par Core Animation, le processus ne dessine plus rien
    /// (CPU ≈ 0 %, mesuré le 23/11 par `Scripts/banc-fuite-glyphes.sh`), et la seule preuve que ça roule est ce que l'app
    /// pose sur les couches. Cumulé, jamais remis à zéro : un banc lit la DIFFÉRENCE entre deux relevés (`depuis`). Trois
    /// entiers incrémentés par changement de valeur (une fois toutes les 3 s à l'écoute) : aucun coût mesurable.
    struct Bilan: Equatable {
        /// Valeurs posées qui ont CHANGÉ (un appel idempotent de SwiftUI n'en compte pas).
        var changements = 0
        /// Couches de chiffre créées : une image de glyphe posée sur une couche.
        var glyphesPoses = 0
        /// Couches qui ont reçu une animation de roulade (les entrantes et les sortantes).
        var rouladesJouees = 0

        /// Ce qui s'est posé depuis `avant`.
        func depuis(_ avant: Bilan) -> Bilan {
            Bilan(changements: changements - avant.changements, glyphesPoses: glyphesPoses - avant.glyphesPoses,
                  rouladesJouees: rouladesJouees - avant.rouladesJouees)
        }
    }
    private(set) static var bilan = Bilan()

    /// Pose la valeur. Idempotent : SwiftUI rappelle `updateNSView` souvent. `anime` faux (page qu'on ne regarde pas) ou
    /// vue hors fenêtre : la valeur change d'un coup, sans roulade.
    func poser(texte nouveau: String, taille: CGFloat, couleur: Color, anime: Bool) {
        let memeJeu = taille == self.taille && couleur == self.couleur
        if memeJeu, nouveau == texte, !fentes.isEmpty || nouveau.isEmpty { return }
        Self.bilan.changements += 1
        let ancien = memeJeu ? texte : ""
        self.taille = taille
        self.couleur = couleur
        let echelle = echelleReelle
        if echelle != echelleDesImages { echelleDesImages = echelle }
        let jeu = JeuGlyphes.pour(.init(taille: taille, couleur: couleur, echelle: echelle))
        let roule = anime && window != nil && memeJeu && !fentes.isEmpty
        let changes = Set(roule ? PlanChiffres.changes(de: ancien, vers: nouveau) : [])
        let anciennes = fentes
        let avances = nouveau.map { JeuGlyphes.avance($0, taille: taille).width }
        let abscisses = PlanChiffres.abscisses(avances: avances)
        let hauteur = JeuGlyphes.mesurer(nouveau, taille: taille).height
        let decalage = hauteur * PlanChiffres.decalageRelatif

        var sortantes: [CALayer] = []
        var nouvelles: [CALayer] = []
        var posees = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, c) in nouveau.enumerated() {
            // Un chiffre qui ne change pas garde sa couche (et son image) : seule sa position suit.
            if roule, !changes.contains(i), i < anciennes.count {
                anciennes[i].position = CGPoint(x: abscisses[i], y: 0)
                nouvelles.append(anciennes[i])
                continue
            }
            let g = jeu.glyphe(c)
            let couche = CALayer()
            couche.anchorPoint = .zero
            couche.bounds = CGRect(origin: .zero, size: g.tailleImage)
            couche.position = CGPoint(x: abscisses[i], y: 0)
            couche.contents = g.image
            couche.contentsScale = echelle
            conteneur.addSublayer(couche)
            nouvelles.append(couche)
            posees += 1
            if roule {
                couche.add(Mouvement.jouerCA(.fondu, chemin: "position.y", de: decalage, vers: 0), forKey: "roule.y")
                couche.add(Mouvement.jouerCA(.fondu, chemin: "opacity", de: 0, vers: 1), forKey: "roule.o")
            }
        }
        if roule {
            for (i, vieille) in anciennes.enumerated() where i >= nouveau.count || changes.contains(i) {
                vieille.position = CGPoint(x: vieille.position.x, y: -decalage)
                vieille.opacity = 0
                vieille.add(Mouvement.jouerCA(.fondu, chemin: "position.y", de: 0, vers: -decalage), forKey: "roule.y")
                vieille.add(Mouvement.jouerCA(.fondu, chemin: "opacity", de: 1, vers: 0), forKey: "roule.o")
                sortantes.append(vieille)
            }
        } else {
            anciennes.forEach { $0.removeFromSuperlayer() }
        }
        fentes = nouvelles
        self.texte = nouveau
        roulades = roule ? changes.count + sortantes.count : 0
        Self.bilan.glyphesPoses += posees
        Self.bilan.rouladesJouees += roulades
        CATransaction.commit()

        // Les chiffres remplacés partent quand leur roulade est finie (jamais avant : ils seraient coupés net).
        if roule {
            let aRetirer = sortantes
            apres(Mouvement.dureeCA(.fondu) + 0.05) { [weak self] in
                aRetirer.forEach { $0.removeFromSuperlayer() }
                self?.roulades = 0
            }
        }
    }

    /// La définition d'écran ou le zoom a changé : on re-photographie les glyphes (une fois), sans roulade.
    override func echelleChangee() {
        guard !texte.isEmpty, echelleReelle != echelleDesImages else { return }
        let t = texte
        fentes.forEach { $0.removeFromSuperlayer() }
        fentes = []
        texte = ""
        poser(texte: t, taille: taille, couleur: couleur, anime: false)
    }

    /// Pour les tests : les caractères posés, dans l'ordre.
    var nombreDeFentes: Int { fentes.count }
}

// MARK: - Pont SwiftUI

struct ChiffresCA: NSViewRepresentable {
    let texte: String
    let taille: CGFloat
    let couleur: Color
    let anime: Bool

    func makeNSView(context: Context) -> VueChiffresCA { VueChiffresCA(frame: .zero) }

    func updateNSView(_ vue: VueChiffresCA, context: Context) {
        vue.poser(texte: texte, taille: taille, couleur: couleur, anime: anime)
    }

    func sizeThatFits(_ proposition: ProposedViewSize, nsView vue: VueChiffresCA, context: Context) -> CGSize? {
        JeuGlyphes.mesurer(texte, taille: taille)
    }
}

/// Un nombre qui roule ses chiffres quand il change : Core Animation en direct, SwiftUI pour les captures et sous
/// « Réduire les animations » (le chiffre se fond alors, sans défiler : `chiffreAnime`).
struct ChiffresRoulants: View {
    let texte: String
    let taille: CGFloat
    let couleur: Color
    @Environment(\.instantFige) private var instantFige
    @Environment(\.mouvementReduit) private var reduit
    @Environment(\.animationsVivantes) private var vivantes

    var body: some View {
        if instantFige != nil || reduit {
            Text(verbatim: texte).font(Typo.sans(taille)).foregroundStyle(couleur).chiffreAnime(texte)
        } else {
            ChiffresCA(texte: texte, taille: taille, couleur: couleur, anime: vivantes)
                .accessibilityLabel(Text(verbatim: texte))
        }
    }
}
