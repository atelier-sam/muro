import SwiftUI
import MonitorEngine

// LE FOND DE POCHETTE DE LA MUSIQUE, UNE SEULE PIÈCE POUR LES QUATRE FORMES (16/12 : « le widget musique, quand il
// change de taille, il supprime des fonctionnalités. On ne voit plus l'arrière-plan, comme c'est le cas avec l'autre »).
//
// Avant, seule la tuile héros (3 × 2) fabriquait et peignait le fond (`FondPochette`) : le bandeau (3 × 1 et 2 × 1) et la
// petite case (1 × 1) redevenaient des cartes grises. Ici vit ce que le héros portait seul : l'état du fond (`fond`, l'adresse
// dont il est le flou), sa lecture (cache par adresse de `FondPochette`, flou calculé hors du fil principal une fois par
// pochette), sa peinture (l'image floutée posée, aucun filtre à l'affichage, la version assoupie en fondu croisé) et son voile.
//
// Trois règles :
//  1. UN SEUL flou par pochette, quelle que soit la forme : `FondPochette.connu/retenir` est la mémoire commune, la même
//     `CGImage` sert la grande carte, le bandeau et la petite case (un glissement d'une forme à l'autre ne recalcule rien et
//     le fond ne clignote pas : il est déjà prêt).
//  2. Le fond est peint à la MÊME échelle sur toutes les formes (celle de la case héros, 541 pt + le débord), centré sur la
//     carte, et coupé à son arrondi : le flou a le même rayon en points partout, une carte plus petite en montre le milieu.
//  3. Le VOILE se calcule sur ce que la forme montre : la couleur la plus claire du fond sous le texte de CETTE forme
//     (`PlanMusiqueCompacte.zoneTexte`). Le héros garde le sien (calculé par `FondPochette.preparer`, inchangé).
//
// Sans pochette (absente, pas encore lue, illisible) : aucun fond, la carte normale à l'encre du thème. Jamais un fond inventé.

/// Ce qu'une forme compacte peut montrer en plus du titre, de la lecture/pause et du fond (qui ne partent JAMAIS).
enum ElementCompact: Equatable, Sendable {
    case heures, artiste, precedentSuivant, pochette
}

/// Les étapes de ce qui part quand le titre ne laisse plus la place (consigne : le titre, le fond et lecture/pause restent) :
/// d'abord les heures, puis l'artiste, puis précédent/suivant, enfin la pochette nette. La « source » de la maquette n'a pas de
/// ligne dans les formes compactes (elle n'y est jamais dessinée), l'ordre reste donc celui de la maquette.
enum NiveauCompact: Int, CaseIterable, Comparable, Sendable {
    case complet, sansHeures, sansArtiste, sansPrecedentSuivant, sansPochette

    static func < (a: NiveauCompact, b: NiveauCompact) -> Bool { a.rawValue < b.rawValue }

    /// L'élément est encore montré à ce niveau. Chaque élément part au rang qui lui est propre, jamais avant le précédent.
    func garde(_ e: ElementCompact) -> Bool {
        switch e {
        case .heures: rawValue < NiveauCompact.sansHeures.rawValue
        case .artiste: rawValue < NiveauCompact.sansArtiste.rawValue
        case .precedentSuivant: rawValue < NiveauCompact.sansPrecedentSuivant.rawValue
        case .pochette: rawValue < NiveauCompact.sansPochette.rawValue
        }
    }
}

/// La grille des formes compactes de la musique, en points du canevas (la maquette « Musique à chaque taille », 16/12) : les
/// vues ne portent aucun nombre à elles, et la zone du texte (d'où le voile se calcule) se lit sur les MÊMES mesures.
enum PlanMusiqueCompacte {
    struct Mesures: Equatable, Sendable {
        /// Le côté de la pochette nette ; nil : la forme n'en a pas (la petite case n'a que le fond).
        let pochette: CGFloat?
        /// L'écart entre la pochette et la colonne.
        let ecart: CGFloat
        let corpsTitre: CGFloat
        let corpsArtiste: CGFloat
        /// Le nombre de lignes du titre au plus.
        let lignesTitre: Int
        let disque: CGFloat
        let corpsDisque: CGFloat
        let corpsGlyphe: CGFloat
    }

    /// Les mesures d'une forme compacte (`wide`, `medium`, `small`) ; toute autre forme reçoit celles du bandeau large.
    static func mesures(_ forme: Forme) -> Mesures {
        switch forme {
        case .medium:
            Mesures(pochette: 104, ecart: 16, corpsTitre: 22, corpsArtiste: 14, lignesTitre: 2, disque: 40,
                    corpsDisque: 16, corpsGlyphe: 18)
        case .small:
            Mesures(pochette: nil, ecart: 0, corpsTitre: 19, corpsArtiste: 13, lignesTitre: 3, disque: 46,
                    corpsDisque: 18, corpsGlyphe: 18)
        default:
            Mesures(pochette: 126, ecart: 18, corpsTitre: 26, corpsArtiste: 15, lignesTitre: 2, disque: 40,
                    corpsDisque: 16, corpsGlyphe: 18)
        }
    }

    /// La zone où la forme pose du texte (blanc sur la pochette), dans le repère de la CARTE (marges comprises) : la colonne à
    /// droite de la pochette nette, ou tout l'intérieur de la petite case.
    static func zoneTexte(_ forme: Forme) -> CGRect {
        let carte = forme.taille(grille: .mur)
        let marge = forme.margeTuile
        let m = mesures(forme)
        let x = m.pochette.map { marge + $0 + m.ecart } ?? marge
        return CGRect(x: x, y: marge, width: max(1, carte.width - marge - x), height: max(1, carte.height - 2 * marge))
    }
}

/// L'état et le dessin du fond d'une surface de musique. À poser comme PROPRIÉTÉ de la vue (`private let fond:
/// FondMusique`), construit dans son `init` : née avec son fond quand la pochette est déjà floutée (cache par adresse) ou déjà
/// décodée (cache de `CoverArt`), pas de fond qui arrive après coup au retour sur la page, et les captures sont figées dès la
/// première image. La vue est refaite à chaque publication du lecteur (3 s) : l'adresse déjà floutée ne recalcule rien.
@MainActor
struct FondMusique: DynamicProperty {
    /// Le fond de la pochette en cours, flouté une fois (nil : la carte normale).
    @State private var fond: FondPochette.Fond?
    /// L'adresse dont `fond` est le flou : un fond d'une AUTRE pochette ne reste jamais sous un nouveau morceau.
    @State private var fondDe: String?
    /// La forme qui le peint : le voile se calcule sur ce qu'elle montre.
    let forme: Forme

    init(url: String?, forme: Forme) {
        self.forme = forme
        var f: FondPochette.Fond? = nil
        if let url {
            if let deja = FondPochette.connu(url) { f = deja } else if
                let image = CoverArt.cache.object(forKey: url as NSString)?.cgImagePochette,
                let neuf = FondPochette.preparer(image, carte: TuileHerosMusique.carteReference) {
                FondPochette.retenir(neuf, pour: url); f = neuf
            }
        }
        _fond = State(initialValue: f)
        _fondDe = State(initialValue: f == nil ? nil : url)
    }

    /// Le fond à peindre pour CE morceau (jamais celui d'une autre pochette, même pendant qu'on floute la nouvelle).
    func courant(pour url: String?) -> FondPochette.Fond? { fondDe != nil && fondDe == url ? fond : nil }

    /// L'encre de la surface : blanche sur la pochette, celle du thème sur la carte normale.
    func encre(_ p: Palette, pour url: String?) -> EncreTuile {
        courant(pour: url) == nil ? .carte(p) : .surPochette(p)
    }

    /// Le fond de la pochette : en cache si on l'a déjà floutée, sinon l'image que `CoverArt` a décodée, sinon lue à son
    /// adresse ; le flou se calcule hors du fil principal, une fois par pochette (`FondPochette` le retient par adresse).
    func lire(url: String?) async {
        guard let url else {
            if fond != nil { Mouvement.changer(.fondu) { fond = nil; fondDe = nil } }
            return
        }
        if fondDe == url, fond != nil { return }
        var f = FondPochette.connu(url)
        if f == nil {
            var image = CoverArt.cache.object(forKey: url as NSString)?.cgImagePochette
            if image == nil, let u = URL(string: url), let (data, _) = try? await URLSession.shared.data(from: u) {
                image = NSImage(data: data)?.cgImagePochette
            }
            guard !Task.isCancelled, let image else { return }
            let carte = TuileHerosMusique.carteReference
            let source = UncheckedImage(image: image)
            f = await Task.detached(priority: .utility) { FondPochette.preparer(source.image, carte: carte) }.value
            guard !Task.isCancelled, let f else { return }
            FondPochette.retenir(f, pour: url)
        }
        Mouvement.changer(.fondu) { fond = f; fondDe = url }
    }

    // MARK: Le dessin

    /// Le côté de l'image floutée à l'écran : celui de la case héros plus le débord. Toutes les formes la peignent à CETTE
    /// échelle (règle 2) ; une carte plus grande que la case héros (le plein mur) l'agrandit pour rester couverte.
    static var cotePeinte: CGFloat {
        let r = TuileHerosMusique.carteReference
        return max(r.width, r.height) + 2 * FondPochette.debord
    }

    /// La couche posée SOUS la tuile, sur toute la carte (marge comprise, `padding(-marge)` côté appelant) : la pochette
    /// floutée sous son voile, puis, si la forme le veut, le fil de progression au pied. Rien quand il n'y a ni fond ni fil.
    @ViewBuilder
    func couche(now: NowPlaying, p: Palette, avecFil: Bool) -> some View {
        let f = courant(pour: now.artURL)
        if f != nil || avecFil {
            ZStack {
                if let f, let url = now.artURL {
                    peinture(f, voile: Self.voile(url: url, fond: f, forme: forme), now: now)
                }
                if avecFil, now.aUneProgression {
                    // Le fil avance comme la barre du héros : la MÊME pièce, la même progression (`now.progress`, relevée
                    // toutes les 3 s), sans geste (une barre à lire, pas à toucher) ; son rempli est l'accent.
                    BarreScrub(p: encre(p, pour: now.artURL).barre, valeur: now.progress, hauteur: Self.hauteurFil,
                               actif: false, remplissage: p.accent, poignee: 0) { _ in }
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            // La carte n'est pas toujours coupée par sa surface (la carte de rail naturelle) : le fond se coupe lui-même.
            .clipShape(RoundedRectangle(cornerRadius: Radius.widget))
        }
    }

    /// L'épaisseur du fil de progression au pied de la carte.
    static let hauteurFil: CGFloat = 4

    /// La pochette floutée (calculée une fois, `FondPochette.preparer`), agrandie du débord, puis le voile UNIFORME dont
    /// l'opacité a été calculée sur elle. Une image déjà floutée, simplement posée : aucun filtre ne tourne à l'affichage.
    private func peinture(_ f: FondPochette.Fond, voile: Double, now: NowPlaying) -> some View {
        GeometryReader { g in
            let cote = max(Self.cotePeinte, max(g.size.width, g.size.height) + 2 * FondPochette.debord)
            ZStack {
                Image(decorative: f.image, scale: 1).resizable().interpolation(.medium)
                    .frame(width: cote, height: cote)
                    .position(x: g.size.width / 2, y: g.size.height / 2)
                // En pause, le fond s'assoupit avec le décor (tâche #73) : sa version décolorée, préparée avec lui,
                // en fondu croisé par-dessus (aucun filtre à l'affichage).
                if let a = f.assoupie {
                    Image(decorative: a, scale: 1).resizable().interpolation(.medium)
                        .frame(width: cote, height: cote)
                        .position(x: g.size.width / 2, y: g.size.height / 2)
                        .visibleAssoupi(now)
                }
                FondPochette.couleurVoile.color.opacity(voile)
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        // La porte du mouvement (un fondu, réduit sous « Réduire ») : la garde refuse un `.transition` brut.
        .apparition(.fondu)
    }

    // MARK: Le voile, par forme

    /// Les voiles déjà calculés, par forme et par adresse : la vue est refaite toutes les 3 s, le voile d'une pochette ne se
    /// relit pas. Petit (une poignée de morceaux × quatre formes), vidé d'un coup au plafond.
    private static var voiles: [String: Double] = [:]
    private static let plafondVoiles = 48

    /// Le voile de CETTE forme sur CE fond. Le héros garde celui que `FondPochette.preparer` a calculé sur sa zone de texte.
    static func voile(url: String, fond f: FondPochette.Fond, forme: Forme) -> Double {
        if forme.rendHeros { return f.voile }
        let cle = "\(forme.rawValue)|\(url)"
        if let v = voiles[cle] { return v }
        let v = voile(pour: f.image, forme: forme)
        if voiles.count >= plafondVoiles { voiles.removeAll() }
        voiles[cle] = v
        return v
    }

    /// Le voile pour une image floutée déjà rendue : la couleur la plus claire sous la zone du texte de la forme, lue sur
    /// l'image comme elle est peinte (à l'échelle de la case héros, centrée sur la carte). Sans lecture possible : le voile le
    /// plus épais (le blanc doit rester lisible), jamais le plus léger (même règle que `FondPochette.voile(pour:carte:)`).
    static func voile(pour image: CGImage, forme: Forme) -> Double {
        let reference = TuileHerosMusique.carteReference
        let carte = forme.taille(grille: .mur)
        // La carte de la forme est centrée sur la case héros : sa zone de texte se décale d'autant dans le repère de l'image.
        let zone = PlanMusiqueCompacte.zoneTexte(forme)
            .offsetBy(dx: (reference.width - carte.width) / 2, dy: (reference.height - carte.height) / 2)
        let n = 48
        var octets = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = octets.withUnsafeMutableBytes { tampon in
            guard let ctx = CGContext(data: tampon.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        let z = FondPochette.zoneImage(carte: reference, debord: FondPochette.debord, zone: zone)
        guard ok, let claire = FondPochette.plusClaire(rgba: octets, largeur: n, hauteur: n, zone: z) else {
            return FondPochette.voileMaximal
        }
        return FondPochette.voile(plusClaire: claire)
    }
}

extension View {
    /// Pose le fond de pochette de la musique SOUS la vue : la couche couvre toute la carte (la marge de la forme déduite), la
    /// lecture du fond part avec la vue et se relance à chaque nouvelle pochette. À appeler depuis le `body` de la vue qui porte
    /// le `FondMusique` (l'état se lit là, et le rend dépendant de lui).
    func surFondDeMusique(_ fond: FondMusique, now: NowPlaying, p: Palette, marge: CGFloat, avecFil: Bool = false) -> some View {
        background { fond.couche(now: now, p: p, avecFil: avecFil).padding(-marge).allowsHitTesting(false) }
            .task(id: now.artURL) { await fond.lire(url: now.artURL) }
    }
}
