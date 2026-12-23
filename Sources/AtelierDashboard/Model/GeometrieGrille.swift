import CoreGraphics

/// Géométrie de la grille du mur : UNE SEULE source pour les colonnes, les lignes, la gouttière et la
/// zone de contenu. `DashboardScene` en lit la hauteur, `GrilleVue` les cases, `Forme` les tailles.
///
/// Le mur est un canevas de 960 × 540 pt (`RootView`), marges de 24 : la zone de contenu fait 912 pt de
/// large et 364 pt de haut (sous l'en-tête de 96 pt, hors bannière). Cinq colonnes de 169,6 pt et deux
/// lignes de 174 pt, gouttière 16, la remplissent exactement : 5 × 169,6 + 4 × 16 = 912 ; 2 × 174 + 16 = 364.
///
/// Écart avec l'ancien mur (zones fixes 539 + 16 + 357) : le héros fait 3 colonnes = 540,8 pt (+1,8) et le
/// rail 2 colonnes = 355,2 pt (−1,8). C'est le prix d'une grille régulière, et le seul écart accepté.
struct GeometrieGrille: Equatable, Sendable {
    let colonnes: Int
    let lignes: Int
    let gouttiere: CGFloat
    let zone: CGSize

    /// La grille du mur de référence (écran 5 pouces, canevas 960 × 540).
    static let mur = GeometrieGrille(colonnes: 5, lignes: 2, gouttiere: 16, zone: CGSize(width: 912, height: 364))

    var largeurColonne: CGFloat {
        (zone.width - gouttiere * CGFloat(colonnes - 1)) / CGFloat(colonnes)
    }

    var hauteurLigne: CGFloat {
        (zone.height - gouttiere * CGFloat(lignes - 1)) / CGFloat(lignes)
    }

    /// Taille d'un bloc de `colonnes` × `lignes` cases, gouttières internes comprises.
    func taille(colonnes c: Int, lignes l: Int) -> CGSize {
        CGSize(width: largeurColonne * CGFloat(c) + gouttiere * CGFloat(max(0, c - 1)),
               height: hauteurLigne * CGFloat(l) + gouttiere * CGFloat(max(0, l - 1)))
    }

    /// Coin haut-gauche de la case (`colonne`, `ligne`), comptées depuis 0.
    func origine(colonne: Int, ligne: Int) -> CGPoint {
        CGPoint(x: (largeurColonne + gouttiere) * CGFloat(colonne),
                y: (hauteurLigne + gouttiere) * CGFloat(ligne))
    }

    /// Cadre d'une forme posée à (`colonne`, `ligne`).
    func cadre(_ forme: Forme, colonne: Int, ligne: Int) -> CGRect {
        CGRect(origin: origine(colonne: colonne, ligne: ligne), size: forme.taille(grille: self))
    }
}
