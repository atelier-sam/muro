import CoreGraphics

/// Géométrie de la grille du mur : UNE SEULE source pour les colonnes, les lignes, la gouttière et la
/// zone de contenu. `DashboardScene` en lit la hauteur, `GrilleVue` les cases, `Forme` les tailles.
///
/// `.mur` est la grille de RÉFÉRENCE (16:9). Un écran d'une autre forme a la sienne, donnée par `PlanCanevas`.
///
/// Le mur est un canevas de 960 × 540 pt (`RootView`), marges de 24 : la zone de contenu fait 912 pt de
/// large et 364 pt de haut (sous l'en-tête de 96 pt, hors bannière). Cinq colonnes de 169,6 pt et deux
/// lignes de 174 pt, gouttière 16, la remplissent exactement : 5 × 169,6 + 4 × 16 = 912 ; 2 × 174 + 16 = 364.
///
/// Écart avec l'ancien mur (zones fixes 539 + 16 + 357) : le héros fait 3 colonnes = 540,8 pt (+1,8) et le
/// rail 2 colonnes = 355,2 pt (−1,8). C'est le prix d'une grille régulière, et le seul écart accepté.
struct GeometrieGrille: Equatable, Hashable, Sendable {
    let colonnes: Int
    let lignes: Int
    let gouttiere: CGFloat
    let zone: CGSize
    /// Ce que la grille laisse vide de chaque côté de la zone, quand les cartes, au plafond de leur taille, ne la remplissent
    /// pas (`centree`) : elles gardent leur taille et le groupe se centre. Nulle partout ailleurs.
    var marge: CGSize = .zero

    /// La grille du mur de référence (écran 5 pouces, canevas 960 × 540).
    static let mur = GeometrieGrille(colonnes: 5, lignes: 2, gouttiere: 16, zone: CGSize(width: 912, height: 364))

    /// La grille d'un écran en hauteur.
    var debout: Bool { zone.height > zone.width }

    var largeurColonne: CGFloat {
        (zone.width - 2 * marge.width - gouttiere * CGFloat(colonnes - 1)) / CGFloat(colonnes)
    }

    var hauteurLigne: CGFloat {
        (zone.height - 2 * marge.height - gouttiere * CGFloat(lignes - 1)) / CGFloat(lignes)
    }

    /// Taille d'un bloc de `colonnes` × `lignes` cases, gouttières internes comprises.
    func taille(colonnes c: Int, lignes l: Int) -> CGSize {
        CGSize(width: largeurColonne * CGFloat(c) + gouttiere * CGFloat(max(0, c - 1)),
               height: hauteurLigne * CGFloat(l) + gouttiere * CGFloat(max(0, l - 1)))
    }

    /// Coin haut-gauche de la case (`colonne`, `ligne`), comptées depuis 0.
    func origine(colonne: Int, ligne: Int) -> CGPoint {
        CGPoint(x: marge.width + (largeurColonne + gouttiere) * CGFloat(colonne),
                y: marge.height + (hauteurLigne + gouttiere) * CGFloat(ligne))
    }

    /// Cadre d'une forme posée à (`colonne`, `ligne`).
    func cadre(_ forme: Forme, colonne: Int, ligne: Int) -> CGRect {
        CGRect(origin: origine(colonne: colonne, ligne: ligne), size: forme.taille(grille: self))
    }

    /// Cadre d'un placement, étirement compris (`Placement.cases`).
    func cadre(_ p: Placement) -> CGRect {
        CGRect(origin: origine(colonne: p.colonne, ligne: p.ligne), size: taille(colonnes: p.cases.colonnes, lignes: p.cases.lignes))
    }

    /// La même zone avec moins de cases de LA MÊME taille, le groupe au milieu. Autant de cases qu'ici : rien ne change.
    func centree(colonnes c: Int, lignes l: Int) -> GeometrieGrille {
        guard c != colonnes || l != lignes else { return self }
        let bloc = taille(colonnes: c, lignes: l)
        return GeometrieGrille(colonnes: c, lignes: l, gouttiere: gouttiere, zone: zone,
                               marge: CGSize(width: (zone.width - bloc.width) / 2, height: (zone.height - bloc.height) / 2))
    }

    /// La même zone, découpée autrement : moins de cases, donc de plus grandes.
    func avec(colonnes: Int, lignes: Int) -> GeometrieGrille {
        GeometrieGrille(colonnes: colonnes, lignes: lignes, gouttiere: gouttiere, zone: zone)
    }
}
