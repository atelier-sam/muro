import CoreGraphics
import Foundation
import MonitorEngine

// Le PLAN d'un gabarit de musique (V1.7 étape 4) : de la composition déclarative (`GabaritMusique`, sur la grille 12 x 6)
// aux cadres en points d'une surface, et de deux surfaces (la tuile, l'ambient) au glissement d'une à l'autre. Pur, testé,
// sans SwiftUI : la vue ne fait que peindre ce que ce plan a décidé, et les planches de film des captures lisent le même
// calcul que l'écran.

/// Un bloc posé dans une surface : son identité et son cadre, en points, dans le repère de la surface.
struct CadreBloc: Equatable, Sendable {
    let bloc: BlocMusique
    let cadre: CGRect
}

enum PlanGabaritMusique {
    /// L'écart entre deux blocs voisins (la moitié de chaque côté d'un cadre). Le néon, un fond, n'en a pas.
    static let gouttiere: CGFloat = 10

    /// Le corps d'un texte de gabarit, en points : titre petit / moyen / grand, artiste idem. Le Dashboard n'a pas d'autre
    /// taille que celles-ci : un gabarit choisit dans la liste, il n'invente pas de corps.
    static func corpsTitre(_ t: TailleTexte?) -> CGFloat {
        switch t ?? .moyen { case .petit: 20; case .moyen: 28; case .grand: 38 }
    }
    static func corpsArtiste(_ t: TailleTexte?) -> CGFloat {
        switch t ?? .moyen { case .petit: 14; case .moyen: 17; case .grand: 22 }
    }
    /// Le nombre de lignes du titre quand le gabarit n'en dit rien (la vue le borne ; le minimum, lui, ne demande qu'UNE
    /// ligne : un titre à l'étroit se réduit ou se coupe, il ne fait pas rejeter le gabarit).
    static let lignesTitreParDefaut = 2
    static let interligne: CGFloat = 1.18

    /// Les surfaces où le plan juge qu'un gabarit tient, en points : celles de Réglages et du contrôle d'ouverture.
    /// - tuile : la plus petite tuile en forme héros (`Forme.large`, 3 x 2 cases du mur) moins le remplissage de la carte (16).
    /// - ambient : la largeur du canevas (960) moins ses marges (2 x 48), et la hauteur laissée à la musique entre la barre du haut et le bas.
    static var tailleReference: [SurfaceMusique: CGSize] {
        let t = Forme.large.taille(grille: .mur)
        return [.tuile: CGSize(width: t.width - 32, height: t.height - 32), .ambient: tailleAmbient]
    }

    /// La surface d'un gabarit d'ambient : celle que `MusicBlock` lui donne dans la scène (largeur fixe du canevas moins les
    /// marges, hauteur fixe), jamais une mesure qui bougerait avec le contenu : le gabarit se juge et se dessine sur la même.
    static let tailleAmbient = CGSize(width: 864, height: 320)

    /// Les cadres d'une surface, dans l'ordre du gabarit.
    static func cadres(_ placements: [PlacementBloc], dans taille: CGSize) -> [CadreBloc] {
        let w = taille.width / CGFloat(GabaritMusique.colonnes)
        let h = taille.height / CGFloat(GabaritMusique.lignes)
        return placements.map { p in
            let brut = CGRect(x: CGFloat(p.colonne) * w, y: CGFloat(p.ligne) * h, width: CGFloat(p.colonnes) * w, height: CGFloat(p.lignes) * h)
            return CadreBloc(bloc: p.bloc, cadre: p.bloc.estFond ? brut : brut.insetBy(dx: gouttiere / 2, dy: gouttiere / 2))
        }
    }

    /// Le dessin d'un bloc une fois les réglages du gabarit résolus : chaque réglage absent prend le choix du Dashboard sur
    /// cette surface. Pur : la vue ne lit que ça, et le glissement l'INTERPOLE (la pochette arrondit ses coins et le titre
    /// change de corps en glissant, jamais d'un coup au milieu du trajet).
    struct StyleBloc: Equatable, Sendable {
        var rayon: CGFloat
        var corpsTitre: CGFloat
        var corpsArtiste: CGFloat
        var lignesTitre: Int
        var volume: Bool
        var temps: Bool
        /// L'opacité du cœur de la lueur du néon.
        var lueur: CGFloat
        /// L'ombre de la pochette : celle du Dashboard sur chaque surface (la tuile : 0,22 sur 14 pt ; l'ambient : 0,4 sur 26 pt).
        /// Dans le style, pour que la pochette qui glisse d'une surface à l'autre change d'ombre EN CHEMIN et que l'ombre de la
        /// pochette posée soit celle du dessin d'avant, au point près.
        var ombreOpacite: CGFloat
        var ombreRayon: CGFloat
        var ombreDecalage: CGFloat

        /// Le milieu de deux styles à l'avancement `a` : les nombres glissent, les choix (lignes, volume, temps) basculent
        /// à mi-course, du côté de l'arrivée.
        static func mixte(de d: StyleBloc, vers v: StyleBloc, avancement a: Double) -> StyleBloc {
            func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * CGFloat(a) }
            let arrivee = a >= 0.5
            return StyleBloc(rayon: m(d.rayon, v.rayon), corpsTitre: m(d.corpsTitre, v.corpsTitre),
                             corpsArtiste: m(d.corpsArtiste, v.corpsArtiste),
                             lignesTitre: arrivee ? v.lignesTitre : d.lignesTitre,
                             volume: arrivee ? v.volume : d.volume, temps: arrivee ? v.temps : d.temps,
                             lueur: m(d.lueur, v.lueur),
                             ombreOpacite: m(d.ombreOpacite, v.ombreOpacite), ombreRayon: m(d.ombreRayon, v.ombreRayon),
                             ombreDecalage: m(d.ombreDecalage, v.ombreDecalage))
        }
    }

    /// L'ombre de la pochette du Dashboard sur une surface (`MusicBlock` : `hero` et `ambient`).
    static func ombrePochette(_ s: SurfaceMusique) -> (opacite: CGFloat, rayon: CGFloat, decalage: CGFloat) {
        s == .tuile ? (0.22, 14, 6) : (0.4, 26, 12)
    }

    /// Le rayon des coins de la pochette sur chaque surface, quand le gabarit n'en dit rien : celui du Dashboard.
    static func rayonParDefaut(_ s: SurfaceMusique) -> CGFloat { s == .tuile ? 18 : 24 }

    static func style(_ p: PlacementBloc, sur surface: SurfaceMusique) -> StyleBloc {
        let r = p.parametres
        let lueur: CGFloat = switch r.intensite ?? .normal { case .doux: 0.22; case .normal: 0.38; case .fort: 0.56 }
        let ombre = ombrePochette(surface)
        return StyleBloc(
            rayon: CGFloat(r.rayon ?? Int(rayonParDefaut(surface))),
            corpsTitre: corpsTitre(r.taille), corpsArtiste: corpsArtiste(r.taille),
            lignesTitre: r.lignes ?? lignesTitreParDefaut,
            volume: r.volume ?? false, temps: r.temps ?? true, lueur: lueur,
            ombreOpacite: ombre.opacite, ombreRayon: ombre.rayon, ombreDecalage: ombre.decalage)
    }

    /// La plus petite taille où un bloc reste lisible. nil : aucun minimum (un fond de lumière).
    static func minimum(_ p: PlacementBloc) -> CGSize? {
        switch p.bloc {
        case .pochette: CGSize(width: 56, height: 56)
        case .titre:
            CGSize(width: 100, height: corpsTitre(p.parametres.taille) * interligne * CGFloat(p.parametres.lignes ?? 1))
        case .artiste: CGSize(width: 90, height: corpsArtiste(p.parametres.taille) * interligne)
        case .paroles: CGSize(width: 160, height: 90)
        case .onde: CGSize(width: 80, height: 24)
        // Trois boutons de 44 pt ; le curseur de volume en demande davantage.
        case .controles: CGSize(width: p.parametres.volume == true ? 280 : 150, height: 44)
        case .progression: CGSize(width: 100, height: p.parametres.temps == false ? 14 : 34)
        case .neon: nil
        }
    }

    /// Ce qui empêche un gabarit de tenir dans une surface : le premier bloc (dans l'ordre du gabarit) plus petit que son minimum.
    struct Insuffisance: Equatable, Sendable {
        let bloc: BlocMusique
        /// « largeur » ou « hauteur ».
        let axe: String
        let mesure: Int
        let requis: Int

        /// « « titre » n'a que 38 pt de haut pour 46 nécessaires. »
        var phrase: String {
            axe == "largeur" ? L("« \(bloc.rawValue) » n'a que \(mesure) pt de large pour \(requis) nécessaires")
                : L("« \(bloc.rawValue) » n'a que \(mesure) pt de haut pour \(requis) nécessaires")
        }
    }

    static func insuffisance(_ placements: [PlacementBloc], dans taille: CGSize) -> Insuffisance? {
        let cadres = cadres(placements, dans: taille)
        for (p, c) in zip(placements, cadres) {
            guard let min = minimum(p) else { continue }
            // Les mesures sont arrondies à l'entier le plus bas : « 37 pt » ne se dit jamais « 38 » quand il en manque.
            if c.cadre.width + 0.5 < min.width { return Insuffisance(bloc: p.bloc, axe: "largeur", mesure: Int(c.cadre.width), requis: Int(min.width.rounded(.up))) }
            if c.cadre.height + 0.5 < min.height { return Insuffisance(bloc: p.bloc, axe: "hauteur", mesure: Int(c.cadre.height), requis: Int(min.height.rounded(.up))) }
        }
        return nil
    }
}

// MARK: - Quel gabarit sert, et la phrase quand le choisi ne sert pas

/// Ce qu'une surface dessine : le gabarit du Dashboard (le dessin d'avant, intact) ou la composition d'un gabarit.
enum GabaritRetenu: Equatable, Sendable {
    case dashboard
    case plugin(nom: String, placements: [PlacementBloc])

    var estDashboard: Bool { if case .dashboard = self { true } else { false } }
}

/// Le gabarit de chaque surface, et ce qu'il faut dire à la personne quand le choisi n'a pas pu servir.
struct ResolutionGabaritMusique: Equatable, Sendable {
    let tuile: GabaritRetenu
    let ambient: GabaritRetenu
    /// nil : tout va bien (ou rien n'est choisi). Sinon la phrase de REPLI : ce qui a échoué et ce que le Dashboard fait.
    let phrase: String?
    /// La chorégraphie que le gabarit déclare (tâche #73). Vide quand il ne dessine aucune surface : un gabarit qui a cédé
    /// partout au dessin du Dashboard ne décide pas non plus de ses animations.
    var choregraphie: ChoregraphieDeclaree = .vide

    static let dashboard = ResolutionGabaritMusique(tuile: .dashboard, ambient: .dashboard, phrase: nil)

    func retenu(_ surface: SurfaceMusique) -> GabaritRetenu { surface == .tuile ? tuile : ambient }
}

enum ChoixGabaritMusique {
    /// - Parameters:
    ///   - selection: l'identifiant choisi dans Réglages (le nom du fichier sans le suffixe) ; vide = le Dashboard.
    ///   - liste: le dossier des gabarits, tel qu'il a été lu.
    ///   - tailles: la taille de chaque surface (la référence pour Réglages, la mesurée pour l'écran).
    /// Un gabarit illisible, disparu, ou qui ne tient pas dans une surface : cette surface garde le dessin du Dashboard
    /// ET la phrase le dit. Jamais un bloc vide, jamais un gabarit rogné.
    static func resoudre(selection: String, liste: DossierGabarits.Liste, tailles: [SurfaceMusique: CGSize]) -> ResolutionGabaritMusique {
        guard !selection.isEmpty else { return .dashboard }
        guard let entree = liste.entree(selection) else {
            return ResolutionGabaritMusique(
                tuile: .dashboard, ambient: .dashboard,
                phrase: L("Le gabarit « \(selection) » n'est plus dans le dossier des gabarits de musique. L'app utilise le sien."))
        }
        guard let gabarit = entree.gabarit else {
            guard case .refuse(let raison) = entree.issue else { return .dashboard }
            return ResolutionGabaritMusique(
                tuile: .dashboard, ambient: .dashboard,
                phrase: L("Le gabarit « \(entree.id) » est illisible. \(raison) L'app utilise le sien."))
        }
        var phrases: [String] = []
        func surface(_ s: SurfaceMusique) -> GabaritRetenu {
            guard let placements = gabarit.blocs(s) else { return .dashboard }   // non décrite : le dessin du Dashboard, sans reproche
            if let taille = tailles[s], let manque = PlanGabaritMusique.insuffisance(placements, dans: taille) {
                phrases.append(s == .tuile ? L("Sur la tuile, \(manque.phrase) : l'app garde le sien.")
                               : L("Sur l'ambient, \(manque.phrase) : l'app garde le sien."))
                return .dashboard
            }
            return .plugin(nom: gabarit.nom, placements: placements)
        }
        let t = surface(.tuile), a = surface(.ambient)
        let phrase = phrases.isEmpty ? nil : L("Le gabarit « \(gabarit.nom) » ne tient pas. ") + phrases.joined(separator: " ")
        let dessine = !t.estDashboard || !a.estDashboard
        return ResolutionGabaritMusique(tuile: t, ambient: a, phrase: phrase,
                                        choregraphie: dessine ? gabarit.choregraphie : .vide)
    }
}

// MARK: - Le glissement entre la tuile et l'ambient

/// Ce que devient un bloc quand on passe d'une surface à l'autre (V1.7 : « matchedGeometryEffect par identité de bloc »).
enum SortBloc: Equatable, Sendable {
    /// Présent des deux côtés : il GLISSE d'un cadre à l'autre, en position ET en taille, sans jamais se fondre.
    case glisse(de: CGRect, vers: CGRect)
    /// Présent seulement à l'arrivée : il remonte en fondu.
    case arrive(CGRect)
    /// Présent seulement au départ : il repart en fondu.
    case part(CGRect)
}

/// L'état d'un bloc à un instant du glissement.
struct EtatGlissement: Equatable, Sendable {
    let cadre: CGRect
    let opacite: Double
    /// Décalage vertical (la remontée) : positif = plus bas que sa place.
    let decalage: CGFloat
}

enum PlanGlissementMusique {
    /// Le sort de chaque bloc, par IDENTITÉ : le même bloc des deux côtés glisse, les autres arrivent ou partent. Les
    /// cadres sont dans le MÊME repère (celui de l'écran : la surface posée à sa place, cf. `RepereMusique`).
    static func calculer(depuis: [CadreBloc], vers: [CadreBloc]) -> [BlocMusique: SortBloc] {
        var sorts: [BlocMusique: SortBloc] = [:]
        let arrivee = Dictionary(vers.map { ($0.bloc, $0.cadre) }, uniquingKeysWith: { premier, _ in premier })
        for d in depuis {
            if let a = arrivee[d.bloc] { sorts[d.bloc] = .glisse(de: d.cadre, vers: a) } else { sorts[d.bloc] = .part(d.cadre) }
        }
        for a in vers where sorts[a.bloc] == nil { sorts[a.bloc] = .arrive(a.cadre) }
        return sorts
    }

    /// Le moment où le bloc qui PART a fini de s'effacer, et celui où le bloc qui ARRIVE commence à monter (retouche du 23/11 :
    /// « un bloc qui n'existe que d'un côté ne doit jamais chevaucher un autre bloc »). Le premier s'efface sur la première
    /// moitié du trajet, le second apparaît sur la seconde : à mi-course les deux sont à zéro, jamais ensemble à moitié. Seuls
    /// les blocs PARTAGÉS traversent tout le trajet, par la même courbe.
    static let finDuDepart = 0.5
    static let debutDeLArrivee = 0.5

    /// L'avancement d'un bloc qui part ou arrive : 0 avant sa fenêtre, 1 après, entre les deux sur la fenêtre `[debut, fin]`.
    static func fenetre(_ a: Double, debut: Double, fin: Double) -> Double {
        min(1, max(0, (a - debut) / (fin - debut)))
    }

    /// L'état d'un bloc à l'avancement `a` (0 = départ, 1 = arrivée, déjà passé par la courbe du mouvement : un ressort peut
    /// dépasser 1 un instant, et le cadre le suit). Le glissé interpole position ET taille ; le bloc qui part monte de
    /// `Mouvement.decalageRemontee` en s'effaçant sur la première moitié, celui qui arrive remonte de la même hauteur en
    /// apparaissant sur la seconde (règle « remontée + fondu » de l'AGENTS : un élément sans lien avant/après).
    static func etat(_ sort: SortBloc, avancement a: Double, remontee: CGFloat = CGFloat(Mouvement.decalageRemontee)) -> EtatGlissement {
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * CGFloat(a) }
        switch sort {
        case let .glisse(de, vers):
            return EtatGlissement(
                cadre: CGRect(x: mix(de.minX, vers.minX), y: mix(de.minY, vers.minY), width: mix(de.width, vers.width), height: mix(de.height, vers.height)),
                opacite: 1, decalage: 0)
        case .arrive(let cadre):
            let t = fenetre(a, debut: debutDeLArrivee, fin: 1)
            return EtatGlissement(cadre: cadre, opacite: t, decalage: remontee * CGFloat(1 - t))
        case .part(let cadre):
            let t = fenetre(a, debut: 0, fin: finDuDepart)
            return EtatGlissement(cadre: cadre, opacite: 1 - t, decalage: -remontee * CGFloat(t))
        }
    }
}
