import CoreGraphics

// La transformation paroles ↔ lecteur de l'Ambient, en géométrie PURE (24/11 : « ça saute de partout, alors qu'on
// devrait avoir une animation dédiée à cette transformation »). Avant, deux branches `if`/`else` se remplaçaient et des
// `matchedGeometryEffect` recollaient les morceaux : les textes se croisaient chacun à son corps, le bloc changeait de
// hauteur (l'horloge sautait de 16 points) et la pochette passait sur la date. Ici UNE mise en page reçoit un avancement
// `p` (0 = lecteur, 1 = paroles) que SwiftUI interpole image par image ; chaque élément a sa place dans les deux
// dispositions et un chemin entre elles. Le dessin (`DispositionMusique`) ne fait qu'appliquer ce plan ; les tests le
// rejouent sans fenêtre, à tous les avancements.

/// Les rôles de l'Ambient musique. Un texte qui change de corps d'une disposition à l'autre a DEUX couches (lecteur,
/// paroles) : chacune garde ses retours à la ligne, elles voyagent ensemble au même point, et la mise à l'échelle de l'une
/// rejoint exactement la taille de l'autre (`Rendu.echelle`) : le fondu entre elles ne montre jamais deux tailles.
enum RoleMusique: Hashable, CaseIterable, Sendable {
    case pochette
    /// « EN LECTURE · MAC MINI » : même corps dans les deux dispositions, il glisse seul.
    case badge
    case titreLecteur, titreParoles
    case artisteLecteur, artisteParoles
    /// La barre de progression et ses temps : n'existe que dans le lecteur.
    case progression
    /// « Depuis · … À suivre · … » : n'existe que dans le lecteur.
    case playlist
    /// La rangée des commandes : présente des deux côtés, elle glisse et s'élargit.
    case commandes
    /// La colonne des paroles : n'existe que dans la disposition des paroles.
    case paroles
    /// Deux lignes de titre au corps des paroles, jamais dessinées : la place que la colonne d'identité réserve, pour que
    /// la pochette garde la même taille qu'un titre tienne sur une ligne ou sur deux.
    case reserveTitre
}

struct PlanDispositionMusique: Equatable, Sendable {

    /// Ce que la mise en page a mesuré, chaque texte à la largeur de SA disposition (hauteur libre).
    struct Mesures: Equatable, Sendable {
        var badge: CGSize = .zero
        var titreLecteur: CGSize = .zero
        var titreParoles: CGSize = .zero
        var artisteLecteur: CGSize = .zero
        var artisteParoles: CGSize = .zero
        var progression: CGFloat = 0
        /// `nil` : pas de ligne (ni playlist ni file d'attente).
        var playlist: CGFloat? = nil
        var commandes: CGFloat = 0
        var reserveTitre: CGFloat = 0
    }

    /// Où poser un rôle et ce qu'on lui propose. `largeurProposee`/`hauteurProposee` : la proposition faite à la vue (un
    /// texte reçoit TOUJOURS celle de sa disposition, même en chemin : ses retours à la ligne ne bougent jamais) ;
    /// `taille` : la place qu'il occupe avant sa mise à l'échelle (ce que les tests comparent).
    struct Placement: Equatable, Sendable {
        var origine: CGPoint
        var taille: CGSize
        var largeurProposee: CGFloat
        var hauteurProposee: CGFloat?

        var cadre: CGRect { CGRect(origin: origine, size: taille) }
    }

    /// L'effet de rendu d'un rôle à un avancement : échelle (ancrée en haut à gauche), opacité, décalage vertical (la
    /// remontée de ce qui n'existe que d'un côté). Ne dépend que de `p` : la vue le calcule sans les mesures.
    struct Rendu: Equatable, Sendable {
        var echelle: CGFloat = 1
        var opacite: Double = 1
        var decalage: CGFloat = 0
    }

    // MARK: Corps et proportions (la vue les lit ici : le rapport des couches en dérive, une valeur change à UN endroit)

    static let corpsTitreLecteur: CGFloat = 50
    static let corpsTitreParoles: CGFloat = 25
    static let corpsArtisteLecteur: CGFloat = 24
    static let corpsArtisteParoles: CGFloat = 17

    /// La pochette du lecteur, et sa borne : jamais plus haute que le bloc.
    static let pochetteLecteurMax: CGFloat = 280
    /// La pochette des paroles au plus grand : elle cède ce qu'il faut pour que l'identité tienne dessous.
    static let pochetteParolesMax: CGFloat = 240
    static let ecartLecteur: CGFloat = 32
    /// La colonne d'identité des paroles (pochette, titre, artiste) et l'écart qui la sépare des paroles.
    static let colonneIdentite: CGFloat = 252
    static let ecartParoles: CGFloat = 34
    static let margeSousPochette: CGFloat = 22
    static let ecartTitreParoles: CGFloat = 4
    static let ecartCommandesParoles: CGFloat = 14
    /// Les écarts de la colonne du lecteur, de haut en bas : badge → titre, titre → artiste, artiste → progression,
    /// progression → commandes, commandes → playlist (ceux de la disposition d'avant, en points).
    static let ecartsLecteur: [CGFloat] = [8, 8, 18, 22, 20]
    /// Une colonne du lecteur trop haute resserre ses écarts jusqu'à cette fraction avant de déborder (centrée).
    static let resserrementMin: CGFloat = 0.4
    /// La remontée de ce qui n'existe que dans le lecteur (progression, playlist) : plus courte que celle de la maison (12)
    /// pour que la progression, en s'effaçant vers le bas, ne touche jamais les commandes dans la colonne la plus serrée
    /// (écart progression → commandes au plus resserré, moins un point).
    static let decalageLecteurSeul: CGFloat = ecartsLecteur[3] * resserrementMin - 1
    /// La hauteur quand personne n'en propose (une mesure idéale) : celle du bloc sous la barre du mur, horloge réduite.
    static let hauteurIdeale: CGFloat = 341
    static let largeurIdeale: CGFloat = 864

    // MARK: Chemin

    /// Les fenêtres des fondus, sur l'avancement. Le chemin de l'identité (badge, titre, artiste) part vers la GAUCHE et
    /// rapetisse d'abord, puis descend : elle passe sous la pochette (dessinée au-dessus d'elle) et ressort dessous. Ainsi
    /// elle a quitté la colonne de droite avant que les paroles n'y paraissent, et elle ne descend qu'une fois la barre de
    /// progression effacée. Le retour refait le même chemin à l'envers. Vérifié à tous les avancements par
    /// `PlanDispositionMusiqueTests` (aucun texte visible sur un autre, hors la pochette qui le couvre).
    static let fonduCouches: ClosedRange<Double> = 0.35...0.65
    /// Ce qui n'existe que dans le lecteur s'efface dès le départ (et revient en dernier au retour).
    static let fonduLecteurSeul: ClosedRange<Double> = 0...0.25
    /// Les paroles ne paraissent qu'à la fin (et partent en premier au retour).
    static let fonduParoles: ClosedRange<Double> = 0.75...1

    /// L'avancement horizontal et l'échelle de l'identité : vite au départ.
    static func avanceeX(_ p: Double) -> Double { 1 - (1 - p) * (1 - p) }
    /// L'avancement vertical de l'identité : lent au départ.
    static func avanceeY(_ p: Double) -> Double { p * p }

    /// La courbe douce de `a` à `b` (0 avant, 1 après), bornée.
    static func lisse(_ fenetre: ClosedRange<Double>, _ x: Double) -> Double {
        let largeur = fenetre.upperBound - fenetre.lowerBound
        guard largeur > 0 else { return x < fenetre.lowerBound ? 0 : 1 }
        let t = min(1, max(0, (x - fenetre.lowerBound) / largeur))
        return t * t * (3 - 2 * t)
    }

    static func mi(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * CGFloat(t) }

    // MARK: Plan

    let taille: CGSize
    let mesures: Mesures
    /// Sur un écran en hauteur (23/12), les deux dispositions se lisent de haut en bas : pochette, titre, barre, commandes,
    /// puis les paroles. Les mêmes rôles, le même avancement : seules les places changent.
    let debout: Bool

    init(taille: CGSize, mesures: Mesures = Mesures(), debout: Bool = false) {
        self.taille = taille
        self.mesures = mesures
        self.debout = debout
    }

    // MARK: Debout

    /// La pochette du lecteur au plus grand, debout ; avec les paroles, elle leur cède de la hauteur.
    static let pochetteDeboutMax: CGFloat = 440
    static let pochetteParolesDeboutMax: CGFloat = 360
    static let partPochetteParolesDebout: CGFloat = 0.42
    static let ecartSousPochetteDebout: CGFloat = 24

    /// La largeur proposée au titre et à l'artiste de la disposition des paroles.
    var largeurIdentite: CGFloat { debout ? parolesDebout.cote : Self.colonneIdentite }

    /// La colonne du lecteur debout : le côté de la pochette et les ordonnées (badge, titre, artiste, progression,
    /// commandes, playlist), l'ensemble centré. La pochette prend ce que les textes lui laissent.
    var lecteurDebout: (cote: CGFloat, haut: CGFloat, ys: [CGFloat]) {
        var hauteurs = [mesures.badge.height, mesures.titreLecteur.height, mesures.artisteLecteur.height,
                        mesures.progression, mesures.commandes]
        if let playlist = mesures.playlist { hauteurs.append(playlist) }
        let ecarts = Array(Self.ecartsLecteur.prefix(hauteurs.count - 1))
        let reste = hauteurs.reduce(0, +) + ecarts.reduce(0, +) + Self.ecartSousPochetteDebout
        let cote = max(0, min(Self.pochetteDeboutMax, taille.width, taille.height - reste))
        let haut = max(0, (taille.height - cote - reste) / 2)
        var y = haut + cote + Self.ecartSousPochetteDebout
        var ys: [CGFloat] = []
        for (i, h) in hauteurs.enumerated() {
            ys.append(y)
            y += h + (i < ecarts.count ? ecarts[i] : 0)
        }
        if mesures.playlist == nil { ys.append(y) }
        return (cote, haut, ys)
    }

    /// La disposition des paroles debout : la pochette, puis badge, titre, artiste, barre, commandes et les paroles.
    var parolesDebout: (cote: CGFloat, badge: CGFloat, titre: CGFloat, artiste: CGFloat, progression: CGFloat,
                        commandes: CGFloat, paroles: CGFloat) {
        // Le côté ne dépend que du bloc : les textes se mesurent à cette largeur avant que les hauteurs soient connues.
        let cote = max(0, min(Self.pochetteParolesDeboutMax, taille.width, taille.height * Self.partPochetteParolesDebout))
        let badge = cote + Self.margeSousPochette
        let titre = badge + mesures.badge.height + Self.ecartTitreParoles
        let artiste = titre + mesures.titreParoles.height
        let progression = artiste + mesures.artisteParoles.height + Self.ecartCommandesParoles
        let commandes = progression + mesures.progression + Self.ecartCommandesParoles
        return (cote, badge, titre, artiste, progression, commandes,
                commandes + mesures.commandes + Self.ecartCommandesParoles)
    }

    private func placementDebout(_ role: RoleMusique, p: Double) -> Placement {
        let l = lecteurDebout, t = parolesDebout
        // Les textes s'alignent sur le bord gauche de leur colonne, centrée ; la pochette est centrée aussi.
        let xl = (taille.width - largeurColonneLecteur) / 2, xp = (taille.width - t.cote) / 2
        let x = Self.mi(xl, xp, p)
        func texte(_ yl: CGFloat, _ yp: CGFloat, _ taille: CGSize, largeur: CGFloat, hauteur: CGFloat? = nil) -> Placement {
            Placement(origine: CGPoint(x: x, y: Self.mi(yl, yp, p)), taille: taille, largeurProposee: largeur,
                      hauteurProposee: hauteur)
        }
        func bloc(_ yl: CGFloat, _ yp: CGFloat, _ h: CGFloat) -> Placement {
            let largeur = Self.mi(largeurColonneLecteur, t.cote, p)
            return texte(yl, yp, CGSize(width: largeur, height: h), largeur: largeur)
        }
        switch role {
        case .pochette:
            let cote = Self.mi(l.cote, t.cote, p)
            return Placement(origine: CGPoint(x: (taille.width - cote) / 2, y: Self.mi(l.haut, 0, p)),
                             taille: CGSize(width: cote, height: cote),
                             largeurProposee: cote, hauteurProposee: cote)
        case .badge: return texte(l.ys[0], t.badge, mesures.badge, largeur: mesures.badge.width)
        case .titreLecteur:
            return texte(l.ys[1], t.titre, mesures.titreLecteur, largeur: largeurColonneLecteur, hauteur: hauteurMaxTitreLecteur)
        case .titreParoles: return texte(l.ys[1], t.titre, mesures.titreParoles, largeur: largeurIdentite)
        case .artisteLecteur: return texte(l.ys[2], t.artiste, mesures.artisteLecteur, largeur: largeurColonneLecteur)
        case .artisteParoles: return texte(l.ys[2], t.artiste, mesures.artisteParoles, largeur: largeurIdentite)
        case .progression: return bloc(l.ys[3], t.progression, mesures.progression)
        case .commandes:
            // Avec les paroles, les commandes prennent toute la largeur : le décalage et le volume débordent de la pochette.
            return Placement(origine: CGPoint(x: Self.mi(xl, 0, p), y: Self.mi(l.ys[4], t.commandes, p)),
                             taille: CGSize(width: Self.mi(largeurColonneLecteur, taille.width, p), height: mesures.commandes),
                             largeurProposee: Self.mi(largeurColonneLecteur, taille.width, p), hauteurProposee: nil)
        case .playlist: return bloc(l.ys[5], l.ys[5], mesures.playlist ?? 0)
        case .paroles:
            let hauteur = max(0, taille.height - t.paroles)
            return Placement(origine: CGPoint(x: 0, y: t.paroles), taille: CGSize(width: taille.width, height: hauteur),
                             largeurProposee: taille.width, hauteurProposee: hauteur)
        case .reserveTitre:
            return Placement(origine: .zero, taille: CGSize(width: largeurIdentite, height: mesures.reserveTitre),
                             largeurProposee: largeurIdentite, hauteurProposee: nil)
        }
    }

    // Les largeurs ne dépendent que de la taille du bloc : la mise en page les lit AVANT de mesurer.

    var pochetteLecteur: CGFloat { max(0, min(Self.pochetteLecteurMax, taille.height)) }
    var xColonneLecteur: CGFloat { debout ? 0 : pochetteLecteur + Self.ecartLecteur }
    var largeurColonneLecteur: CGFloat { debout ? min(Self.pochetteDeboutMax, taille.width) : max(0, taille.width - xColonneLecteur) }
    var xColonneParoles: CGFloat { Self.colonneIdentite + Self.ecartParoles }
    var largeurColonneParoles: CGFloat { debout ? taille.width : max(0, taille.width - xColonneParoles) }

    /// La pochette des paroles : au plus 240, et ce qui reste une fois l'identité réservée dessous (badge, deux lignes de
    /// titre, artiste). Le bloc ne grandit JAMAIS en passant aux paroles (avant : 364 points dans 325, la scène montait).
    var pochetteParoles: CGFloat {
        let identite = mesures.badge.height + Self.ecartTitreParoles + mesures.reserveTitre + mesures.artisteParoles.height
        return max(0, min(Self.pochetteParolesMax, taille.height - Self.margeSousPochette - identite))
    }

    /// Les ordonnées de la colonne du lecteur, centrée sur la hauteur du bloc (comme la pochette) : badge, titre, artiste,
    /// progression, commandes, playlist (la dernière vaut la fin de la colonne quand il n'y a pas de ligne).
    var colonneLecteur: [CGFloat] {
        var hauteurs = [mesures.badge.height, mesures.titreLecteur.height, mesures.artisteLecteur.height,
                        mesures.progression, mesures.commandes]
        if let playlist = mesures.playlist { hauteurs.append(playlist) }
        let ecarts = Array(Self.ecartsLecteur.prefix(hauteurs.count - 1))
        let contenu = hauteurs.reduce(0, +)
        let naturels = ecarts.reduce(0, +)
        let facteur = naturels > 0 ? min(1, max(Self.resserrementMin, (taille.height - contenu) / naturels)) : 1
        var y = (taille.height - contenu - naturels * facteur) / 2
        var ys: [CGFloat] = []
        for (i, h) in hauteurs.enumerated() {
            ys.append(y)
            y += h + (i < ecarts.count ? ecarts[i] * facteur : 0)
        }
        if mesures.playlist == nil { ys.append(y) }
        return ys
    }

    /// La hauteur laissée au titre du lecteur : le bloc moins le reste de la colonne et ses écarts resserrés au plus. Un
    /// titre de deux lignes trop haut se réduit (`minimumScaleFactor`) au lieu de déborder sur la barre de la scène. Jamais
    /// moins d'une ligne au plus petit corps : le titre ne disparaît pas.
    var hauteurMaxTitreLecteur: CGFloat {
        let autres = mesures.badge.height + mesures.artisteLecteur.height + mesures.progression + mesures.commandes
            + (mesures.playlist ?? 0)
        let nombre = mesures.playlist == nil ? 4 : 5
        let ecarts = Self.ecartsLecteur.prefix(nombre).reduce(0, +) * Self.resserrementMin
        return max(Self.corpsTitreLecteur * 0.5 * 1.25, taille.height - autres - ecarts)
    }

    /// Les ordonnées de l'identité sous la pochette des paroles : badge, titre, artiste.
    var identiteParoles: (badge: CGFloat, titre: CGFloat, artiste: CGFloat) {
        let badge = pochetteParoles + Self.margeSousPochette
        let titre = badge + mesures.badge.height + Self.ecartTitreParoles
        return (badge, titre, titre + mesures.titreParoles.height)
    }

    /// Le point d'un élément de l'identité à l'avancement `p`, entre sa place dans le lecteur et dans les paroles.
    private func cheminIdentite(lecteur: CGPoint, paroles: CGPoint, p: Double) -> CGPoint {
        CGPoint(x: Self.mi(lecteur.x, paroles.x, Self.avanceeX(p)), y: Self.mi(lecteur.y, paroles.y, Self.avanceeY(p)))
    }

    /// L'avancement borné : le ressort de la porte dépasse un peu sa cible, la transformation ne rebondit pas.
    static func borne(_ p: Double) -> Double { min(1, max(0, p)) }

    func placement(_ role: RoleMusique, p avancement: Double) -> Placement {
        let p = Self.borne(avancement)
        if debout { return placementDebout(role, p: p) }
        let col = colonneLecteur
        let ident = identiteParoles
        switch role {
        case .pochette:
            let cote = Self.mi(pochetteLecteur, pochetteParoles, p)
            let y = Self.mi((taille.height - pochetteLecteur) / 2, 0, p)
            return Placement(origine: CGPoint(x: 0, y: y), taille: CGSize(width: cote, height: cote),
                             largeurProposee: cote, hauteurProposee: cote)
        case .badge:
            let o = cheminIdentite(lecteur: CGPoint(x: xColonneLecteur, y: col[0]), paroles: CGPoint(x: 0, y: ident.badge), p: p)
            return Placement(origine: o, taille: mesures.badge, largeurProposee: mesures.badge.width, hauteurProposee: nil)
        case .titreLecteur, .titreParoles:
            let o = cheminIdentite(lecteur: CGPoint(x: xColonneLecteur, y: col[1]), paroles: CGPoint(x: 0, y: ident.titre), p: p)
            return role == .titreLecteur
                ? Placement(origine: o, taille: mesures.titreLecteur, largeurProposee: largeurColonneLecteur,
                            hauteurProposee: hauteurMaxTitreLecteur)
                : Placement(origine: o, taille: mesures.titreParoles, largeurProposee: Self.colonneIdentite, hauteurProposee: nil)
        case .artisteLecteur, .artisteParoles:
            let o = cheminIdentite(lecteur: CGPoint(x: xColonneLecteur, y: col[2]), paroles: CGPoint(x: 0, y: ident.artiste), p: p)
            return role == .artisteLecteur
                ? Placement(origine: o, taille: mesures.artisteLecteur, largeurProposee: largeurColonneLecteur, hauteurProposee: nil)
                : Placement(origine: o, taille: mesures.artisteParoles, largeurProposee: Self.colonneIdentite, hauteurProposee: nil)
        case .progression:
            return Placement(origine: CGPoint(x: xColonneLecteur, y: col[3]),
                             taille: CGSize(width: largeurColonneLecteur, height: mesures.progression),
                             largeurProposee: largeurColonneLecteur, hauteurProposee: nil)
        case .playlist:
            return Placement(origine: CGPoint(x: xColonneLecteur, y: col[5]),
                             taille: CGSize(width: largeurColonneLecteur, height: mesures.playlist ?? 0),
                             largeurProposee: largeurColonneLecteur, hauteurProposee: nil)
        case .commandes:
            // Elles ne descendent qu'une fois la progression et la playlist effacées (lent au départ) : dans un bloc serré
            // (en pause, 261 points), la playlist n'est qu'à 8 points sous elles.
            let largeur = Self.mi(largeurColonneLecteur, largeurColonneParoles, p)
            let o = CGPoint(x: Self.mi(xColonneLecteur, xColonneParoles, p),
                            y: Self.mi(col[4], taille.height - mesures.commandes, Self.avanceeY(p)))
            return Placement(origine: o, taille: CGSize(width: largeur, height: mesures.commandes),
                             largeurProposee: largeur, hauteurProposee: nil)
        case .paroles:
            // Immobile : une pile qui arrive ou qui part ne dérive pas (elle remonte en fondu, `rendu`).
            let hauteur = max(0, taille.height - Self.ecartCommandesParoles - mesures.commandes)
            return Placement(origine: CGPoint(x: xColonneParoles, y: 0),
                             taille: CGSize(width: largeurColonneParoles, height: hauteur),
                             largeurProposee: largeurColonneParoles, hauteurProposee: hauteur)
        case .reserveTitre:
            return Placement(origine: .zero, taille: CGSize(width: Self.colonneIdentite, height: mesures.reserveTitre),
                             largeurProposee: Self.colonneIdentite, hauteurProposee: nil)
        }
    }

    /// Le rendu d'un rôle à l'avancement `p`. Les deux couches d'un texte ont à tout instant la MÊME taille à l'écran
    /// (`echelle × corps` égaux) : le fondu croisé entre elles ne fait que changer les retours à la ligne et l'album.
    static func rendu(_ role: RoleMusique, p avancement: Double, debout: Bool = false) -> Rendu {
        // Debout, la barre reste avec les paroles : il y a la place.
        if debout && role == .progression { return Rendu() }
        let p = borne(avancement)
        let e = avanceeX(p)
        let couches = lisse(fonduCouches, e)
        switch role {
        case .pochette, .badge, .commandes:
            return Rendu()
        case .titreLecteur:
            return Rendu(echelle: mi(1, corpsTitreParoles / corpsTitreLecteur, e), opacite: 1 - couches)
        case .titreParoles:
            return Rendu(echelle: mi(corpsTitreLecteur / corpsTitreParoles, 1, e), opacite: couches)
        case .artisteLecteur:
            return Rendu(echelle: mi(1, corpsArtisteParoles / corpsArtisteLecteur, e), opacite: 1 - couches)
        case .artisteParoles:
            return Rendu(echelle: mi(corpsArtisteLecteur / corpsArtisteParoles, 1, e), opacite: couches)
        case .progression, .playlist:
            let o = 1 - lisse(fonduLecteurSeul, p)
            return Rendu(opacite: o, decalage: decalageLecteurSeul * CGFloat(1 - o))
        case .paroles:
            let o = lisse(fonduParoles, p)
            return Rendu(opacite: o, decalage: CGFloat(Mouvement.decalageRemontee * (1 - o)))
        case .reserveTitre:
            return Rendu(opacite: 0)
        }
    }
}
