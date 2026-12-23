import AppKit
import SwiftUI
import QuartzCore

// La pile de paroles dont le passage d'une ligne est joué par Core Animation (23/11).
//
// Quand la ligne active changeait, SwiftUI animait trois choses en même temps, image après image, et repassait TOUT
// l'arbre du mur à chacune (cf. `CouchesCA.swift`) : le ressort de défilement de la pile (`.paroles`, 0,55 s), puis
// l'échelle, l'opacité et l'ombre de la ligne qui s'allume et de celle qui s'éteint (`.fonduCourt`, 0,2 s). Ici SwiftUI
// DESSINE chaque ligne une fois (`TexteParole`, photographié par `PhotoVue`, la même police et la même encre que la forme
// SwiftUI) ; à chaque changement de ligne l'app pose la valeur d'arrivée de chaque couche et le serveur de rendu joue le
// mouvement : un ressort sur la position, une courbe sur l'échelle, l'opacité et l'ombre (`Mouvement.jouerCA`, mêmes
// jetons que la forme SwiftUI). La géométrie vient de `PlanParolesCA`, lue aussi par la forme SwiftUI.
//
// La forme SwiftUI (`LyricsLignes`) reste pour les captures (instant figé) et pour « Réduire les animations » : la ligne
// active s'y allume en fondu court, sans glissement ni échelle continue. `LyricsView` choisit.
//
// Les images : une par ligne VISIBLE seulement (`PlanParolesCA.visibles`), à la définition de l'écran fois le zoom de la
// ligne active (1,18) : l'image de la ligne agrandie reste nette, les autres sont réduites d'un cheveu. Une ligne qui
// sort de la vue rend son image quand son mouvement est fini.

@MainActor
final class VueParolesCA: VueCouchesCA {
    private(set) var paroles: Lyrics?
    private(set) var active = -1
    private var couleur: Color = .black
    private var animer = false

    /// Ce qui oblige à tout redessiner : d'autres paroles, une autre encre, une autre largeur, une autre définition.
    private struct Contenu: Equatable {
        let paroles: Lyrics
        let couleur: Color
        let largeur: CGFloat
        let hauteur: CGFloat
        let echelle: CGFloat
    }

    private struct Mesures {
        let paroles: Lyrics
        let largeur: CGFloat
        let hauteurs: [CGFloat]
    }

    private var contenuApplique: Contenu?
    private var mesures: Mesures?
    private var activeAppliquee = -1
    private var calques: [Int: CALayer] = [:]
    private let masque = CAGradientLayer()
    /// Pour les tests : les changements de ligne joués avec mouvement, et ceux posés d'un coup.
    private(set) var transitionsAnimees = 0
    private(set) var transitionsSeches = 0
    private(set) var reconstructions = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Comme `.clipped()` + le masque en dégradé de la forme SwiftUI : la pile s'efface en haut et en bas.
        layer?.masksToBounds = true
        masque.colors = [CGColor.clear, CGColor.black, CGColor.black, CGColor.clear]
        masque.locations = [0, 0.2, 0.8, 1]
        masque.startPoint = CGPoint(x: 0.5, y: 0)
        masque.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.mask = masque
    }

    /// Pose l'état voulu. Idempotent : SwiftUI rappelle `updateNSView` souvent. `anime` faux (page qu'on ne regarde pas)
    /// ou vue hors fenêtre : la ligne change d'un coup.
    func poser(paroles: Lyrics, active: Int, couleur: Color, anime: Bool) {
        self.paroles = paroles
        self.active = active
        self.couleur = couleur
        self.animer = anime
        synchroniser()
    }

    override func apresMiseEnPage() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        masque.frame = bounds
        CATransaction.commit()
        synchroniser()
    }

    override func echelleChangee() { synchroniser() }

    // MARK: Synchronisation

    private func synchroniser() {
        guard let paroles, bounds.width > 1, bounds.height > 1 else { return }
        let contenu = Contenu(paroles: paroles, couleur: couleur, largeur: bounds.width, hauteur: bounds.height,
                              echelle: echelleReelle)
        if contenu != contenuApplique {
            reconstruire(contenu)
        } else if active != activeAppliquee {
            transition(vers: active)
        }
    }

    private var largeurDeLaPile: CGFloat { contenuApplique?.largeur ?? bounds.width }
    private var hauteurDeLaVue: CGFloat { contenuApplique?.hauteur ?? bounds.height }

    /// Tout est redessiné d'un coup, sans mouvement : d'autres paroles, une autre encre ou une autre largeur.
    private func reconstruire(_ contenu: Contenu) {
        reconstructions += 1
        calques.values.forEach { $0.removeFromSuperlayer() }
        calques = [:]
        // Les hauteurs ne dépendent que du texte et de la largeur : le passage jour / nuit ne les remesure pas.
        if mesures?.paroles != contenu.paroles || mesures?.largeur != contenu.largeur {
            mesures = Mesures(paroles: contenu.paroles, largeur: contenu.largeur,
                              hauteurs: contenu.paroles.lines.map { Self.hauteur(de: $0.text, largeur: contenu.largeur) })
        }
        contenuApplique = contenu
        activeAppliquee = active
        guard let naturelles = mesures?.hauteurs else { return }
        let hauts = PlanParolesCA.hauts(naturelles: naturelles, active: active, hauteurVue: contenu.hauteur)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in PlanParolesCA.visibles(hauts: hauts, naturelles: naturelles, hauteurVue: contenu.hauteur) {
            calques[i] = creerCalque(i, haut: hauts[i], etat: PlanParolesCA.etat(i, active: active))
        }
        CATransaction.commit()
    }

    /// La ligne active a changé : chaque couche reçoit sa valeur d'arrivée (le modèle), et, vue et page vivantes, le
    /// mouvement de l'ancienne valeur à la nouvelle (le serveur de rendu l'interpole).
    private func transition(vers nouvelle: Int) {
        guard let naturelles = mesures?.hauteurs else { return }
        let ancienne = activeAppliquee
        activeAppliquee = nouvelle
        let hauteurVue = hauteurDeLaVue
        let hautsAvant = PlanParolesCA.hauts(naturelles: naturelles, active: ancienne, hauteurVue: hauteurVue)
        let hautsApres = PlanParolesCA.hauts(naturelles: naturelles, active: nouvelle, hauteurVue: hauteurVue)
        let visibles = PlanParolesCA.visibles(hauts: hautsApres, naturelles: naturelles, hauteurVue: hauteurVue)
        let jouer = animer && window != nil
        if jouer { transitionsAnimees += 1 } else { transitionsSeches += 1 }

        let presentes = Set(calques.keys)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in presentes.union(visibles) where i < naturelles.count {
            // Une ligne qui entre dans la vue naît DANS L'ÉTAT D'AVANT, à la place qu'elle avait : elle glisse jusqu'à la sienne.
            let calque = calques[i] ?? creerCalque(i, haut: hautsAvant[i], etat: PlanParolesCA.etat(i, active: ancienne))
            calques[i] = calque
            let etat = PlanParolesCA.etat(i, active: nouvelle)
            let depart = Self.valeurs(de: calque.presentation() ?? calque)
            let arrivee = Valeurs(y: hautsApres[i] + naturelles[i] / 2, opacite: PlanParolesCA.opacite(etat),
                                  echelle: PlanParolesCA.echelle(etat), ombre: PlanParolesCA.ombre(etat))
            poser(arrivee, sur: calque)
            guard jouer else { continue }
            if depart.y != arrivee.y {
                calque.add(Mouvement.jouerCA(.paroles, chemin: "position.y", de: depart.y, vers: arrivee.y), forKey: "paroles.y")
            }
            if depart.opacite != arrivee.opacite {
                calque.add(Mouvement.jouerCA(.fonduCourt, chemin: "opacity", de: Double(depart.opacite),
                                             vers: Double(arrivee.opacite)), forKey: "paroles.o")
            }
            if depart.echelle != arrivee.echelle {
                calque.add(Mouvement.jouerCA(.fonduCourt, chemin: "transform.scale", de: depart.echelle,
                                             vers: arrivee.echelle), forKey: "paroles.e")
            }
            if depart.ombre != arrivee.ombre {
                calque.add(Mouvement.jouerCA(.fonduCourt, chemin: "shadowOpacity", de: Double(depart.ombre),
                                             vers: Double(arrivee.ombre)), forKey: "paroles.s")
            }
        }
        // Les lignes qui quittent la vue : retirées de la pile tout de suite, de l'arbre quand leur glissement est fini.
        let sortantes = presentes.subtracting(visibles).compactMap { calques[$0] }
        presentes.subtracting(visibles).forEach { calques[$0] = nil }
        CATransaction.commit()
        if jouer {
            apres(Mouvement.dureeCA(.paroles) + 0.05) { sortantes.forEach { $0.removeFromSuperlayer() } }
        } else {
            sortantes.forEach { $0.removeFromSuperlayer() }
        }
    }

    // MARK: Les couches

    private struct Valeurs {
        var y: Double
        var opacite: Float
        var echelle: Double
        var ombre: Float
    }

    private static func valeurs(de couche: CALayer) -> Valeurs {
        // `m11` et non `transform.scale` : le chemin clé « transform.scale » rend la MOYENNE des échelles x, y et z, et z
        // vaut 1 ici (1,12 au lieu de 1,18) : l'animation serait partie d'une échelle fausse.
        Valeurs(y: Double(couche.position.y), opacite: couche.opacity,
                echelle: Double(couche.transform.m11), ombre: couche.shadowOpacity)
    }

    private func poser(_ v: Valeurs, sur couche: CALayer) {
        couche.position = CGPoint(x: 0, y: v.y)
        couche.opacity = v.opacite
        couche.transform = CATransform3DMakeScale(CGFloat(v.echelle), CGFloat(v.echelle), 1)
        couche.shadowOpacity = v.ombre
    }

    /// La couche d'une ligne, dans l'état voulu, avec son image. À appeler DANS une transaction sans actions implicites.
    private func creerCalque(_ i: Int, haut: CGFloat, etat: PlanParolesCA.Etat) -> CALayer {
        let naturelles = mesures?.hauteurs ?? []
        let hauteur = i < naturelles.count ? naturelles[i] : PlanParolesCA.hauteurParDefaut
        let couche = CALayer()
        // Ancrée à son bord GAUCHE, à mi-hauteur : l'échelle agrandit vers la droite autour du milieu de la ligne.
        couche.anchorPoint = CGPoint(x: 0, y: 0.5)
        couche.bounds = CGRect(x: 0, y: 0, width: largeurDeLaPile, height: hauteur)
        couche.contentsGravity = .resize
        couche.shadowColor = NSColor(couleur).cgColor
        couche.shadowRadius = PlanParolesCA.ombreRayon
        couche.shadowOffset = .zero
        if let paroles, i < paroles.lines.count {
            let echelle = (contenuApplique?.echelle ?? echelleReelle) * PlanParolesCA.echelleActive
            couche.contents = PhotoVue.photographier(
                TexteParole(texte: paroles.lines[i].text, couleur: couleur).frame(width: largeurDeLaPile, alignment: .leading),
                echelle: echelle)?.image
        }
        poser(Valeurs(y: Double(haut + hauteur / 2), opacite: PlanParolesCA.opacite(etat), echelle: PlanParolesCA.echelle(etat),
                      ombre: PlanParolesCA.ombre(etat)), sur: couche)
        conteneur.addSublayer(couche)
        return couche
    }

    /// La hauteur que SwiftUI donne à cette ligne à cette largeur (retours à la ligne compris).
    private static func hauteur(de texte: String, largeur: CGFloat) -> CGFloat {
        PhotoVue.mesurer(TexteParole(texte: texte, couleur: .black).frame(width: largeur, alignment: .leading)).height
    }

    // MARK: Pour les tests

    /// Les lignes qui ont une couche, triées.
    var lignesPosees: [Int] { calques.keys.sorted() }
    /// Le haut du texte d'une ligne (repère de la vue, y vers le bas) tel que posé dans le modèle.
    func hautPose(_ ligne: Int) -> CGFloat? {
        guard let c = calques[ligne] else { return nil }
        return c.position.y - c.bounds.height / 2
    }
    func opacitePosee(_ ligne: Int) -> Float? { calques[ligne]?.opacity }
    func echellePosee(_ ligne: Int) -> Double? { calques[ligne].map { Self.valeurs(de: $0).echelle } }
    func ombrePosee(_ ligne: Int) -> Float? { calques[ligne]?.shadowOpacity }
    /// Les animations en vol sur une ligne (clés), pour dire « rien ne joue » ou « ça glisse ».
    func animationsEnVol(_ ligne: Int) -> [String] { (calques[ligne]?.animationKeys() ?? []).sorted() }
    func animationPosee(_ ligne: Int, _ cle: String) -> CAAnimation? { calques[ligne]?.animation(forKey: cle) }
    func imagePosee(_ ligne: Int) -> CGImage? {
        guard let c = calques[ligne], let contenu = c.contents else { return nil }
        return (contenu as! CGImage)   // swiftlint:disable:this force_cast
    }
}

/// Le texte d'UNE ligne de paroles, sans état ni effet : la source des glyphes des DEUX formes de la pile (SwiftUI en
/// direct, photographié pour Core Animation) : même police, même retour à la ligne, même encre.
struct TexteParole: View {
    let texte: String
    let couleur: Color
    /// Le corps : celui du Dashboard, sauf dans un gabarit de plugin dont le cadre le resserre (`MesureParoles`).
    var corps: CGFloat = PlanParolesCA.taillePolice

    var body: some View {
        Text(texte)
            .font(.custom(Fonts.registered ? "Inter" : ".AppleSystemUIFont", size: corps).weight(.semibold))
            .foregroundStyle(couleur)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)   // hauteur naturelle (wrap si besoin)
    }
}

struct ParolesCA: NSViewRepresentable {
    let p: Palette
    let lyrics: Lyrics
    let active: Int
    let anime: Bool

    func makeNSView(context: Context) -> VueParolesCA { VueParolesCA(frame: .zero) }

    func updateNSView(_ vue: VueParolesCA, context: Context) {
        vue.poser(paroles: lyrics, active: active, couleur: p.text, anime: anime)
    }
}
