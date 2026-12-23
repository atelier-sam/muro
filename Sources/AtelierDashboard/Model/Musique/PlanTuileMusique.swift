import CoreGraphics

// La grille de la tuile héros de la musique (maquette « Retenu, groupé », 1/12 : la version chargée était « trop
// lourde », l'allégée « séparait trop le haut des commandes » ; retenu : le modèle des lecteurs connus, tout ce qui touche
// au morceau groupé face à la pochette). La maquette est dessinée au canevas de l'écran (1280 × 720 px, tuile de
// 720 × 484) ; le mur est un canevas LOGIQUE de 960 × 540 pt agrandi ×4/3 (`RootView`, `CaptureMural`). Chaque mesure
// ci-dessous est donc celle de la maquette × 3/4, écrite en clair une fois ici : la vue (`TuileHerosMusique`) ne porte
// aucun nombre à elle.
//
//   ┌──────────────────────────────────────────────┐
//   │  ┌──────────┐   Sur Spotify, depuis Nuit     │  marge 36, rangée CENTRÉE verticalement
//   │  │          │   Titre (police titre thème)   │  pochette 222, ombre douce SOUS elle
//   │  │ pochette │   Artiste                      │
//   │  │   222    │   ━━━━━━━━━━━━━━━━━━━━━━━━━━   │  barre pleine largeur du bloc, sans pastille
//   │  │          │   1:02                  −2:37  │
//   │  └──────────┘   ⏮         (⏸)          ⏭   │  commandes réparties sur la largeur de la barre
//   └──────────────────────────────────────────────┘
//
// L'album, le volume et « Ensuite » ne sont PLUS dans la tuile : la tuile sert à jeter un œil ; ils restent dans le plein
// cadre (Ambient) et dans la carte « Lecture » (`MusicDetail`).

enum PlanTuileMusique {
    /// La maquette en pixels d'écran → points du canevas.
    static let echelle: CGFloat = 0.75

    static let marge: CGFloat = 48 * echelle             // 36
    static let pochette: CGFloat = 296 * echelle         // 222
    static let rayonPochette: CGFloat = 16 * echelle     // 12
    /// L'ombre de la pochette tombe SOUS elle (la maquette : `0 16px 32px rgba(0,0,0,.28)`), jamais un halo symétrique.
    static let decalageOmbre: CGFloat = 16 * echelle     // 12
    static let flouOmbre: CGFloat = 16 * echelle         // rayon SwiftUI ≈ flou CSS / 2
    static let opaciteOmbre = 0.28
    static let ecartColonne: CGFloat = 40 * echelle      // 30

    static let corpsSource: CGFloat = 16 * echelle       // 12
    static let ecartTitre: CGFloat = 8 * echelle         // 6
    /// La police de TITRE du thème (`Typo.serif`, Inter semi-gras sous l'Atelier), jamais Playfair en dur.
    static let corpsTitre: CGFloat = 38 * echelle        // 28,5
    /// Le titre se réduit doucement jusqu'à ce plancher pour tenir en deux lignes (jamais coupé au milieu d'un mot).
    static let corpsTitreMinimal: CGFloat = 26 * echelle
    /// Le titre se mesure sur 94 % de la colonne : la mesure CoreText et le dessin de SwiftUI (graisse 600 de la police
    /// variable) diffèrent de quelques points ; mesuré au plus juste, un titre long finissait coupé (capture du 30/11).
    static let margeMesureTitre: CGFloat = 0.94
    static let ecartArtiste: CGFloat = 8 * echelle       // 6
    static let corpsArtiste: CGFloat = 20 * echelle      // 15
    static let ecartProgres: CGFloat = 32 * echelle      // 24
    static let barre: CGFloat = 4 * echelle              // 3, sans pastille
    /// La barre s'épaissit pendant qu'on la glisse (une source qui permet de se positionner), puis revient.
    static let barreGlissee: CGFloat = 8 * echelle       // 6
    static let ecartHeures: CGFloat = 8 * echelle        // 6
    static let corpsTemps: CGFloat = 14 * echelle        // 10,5
    static let ecartCommandes: CGFloat = 16 * echelle    // 12
    /// Les commandes se répartissent sur la largeur de la barre, en retrait de 8 de chaque bord.
    static let retraitCommandes: CGFloat = 8 * echelle   // 6
    /// Précédent et suivant : SF Symbols `backward.fill` / `forward.fill` semi-gras, sans conteneur (`GlypheTransport`,
    /// maquette native du 1/12 : 22 pt face à un disque de 64, gardé en proportion ici). `icone` est la PLACE réservée.
    static let icone: CGFloat = 34 * echelle             // 25,5
    static let corpsIcone: CGFloat = 22 * echelle        // 16,5
    /// Le disque de lecture : l'accent du thème (terracotta sous l'Atelier) sous un verre clair (`BoutonLectureVerre`).
    static let disque: CGFloat = 64 * echelle            // 48
    /// Le corps du glyphe lecture / pause sur le disque.
    static let iconeDisque: CGFloat = 26 * echelle       // 19,5
    /// La zone de toucher de chaque commande, invisible, même quand le dessin est plus petit (Apple : 44 pt).
    static let cible: CGFloat = 44

    /// La phrase d'un gabarit de plugin qui n'a pas pu servir (trois lignes de 11 pt au plus, interligne compris), sous
    /// les commandes.
    static let hauteurPhrase: CGFloat = 42
    /// Le bloc ne descend jamais sous cette largeur : la pochette rétrécit avant.
    static let blocMinimal: CGFloat = 200

    /// Ce que la mesure d'un titre à un corps donné rapporte.
    struct MesureTitre: Equatable, Sendable {
        let lignes: Int
        /// Un mot, à lui seul, est plus large que la colonne : il serait coupé en son milieu.
        let motTropLarge: Bool
    }

    /// Le pas de la réduction douce du titre.
    static let pasTitre: CGFloat = 1.5

    /// Le corps du titre : le plus grand, de `corpsTitre` à `corpsTitreMinimal` par pas de `pasTitre`, qui tient en deux
    /// lignes sans couper un mot ; le plancher si aucun ne tient (la coupe en fin de ligne fait alors le reste). La mesure
    /// est injectée (CoreText dans la vue, une règle écrite dans les tests).
    static func corpsTitre(largeur: CGFloat, mesure: (CGFloat) -> MesureTitre) -> CGFloat {
        guard largeur > 0 else { return corpsTitreMinimal }
        var corps = corpsTitre
        while corps > corpsTitreMinimal + 0.01 {
            let m = mesure(corps)
            if m.lignes <= 2, !m.motTropLarge { return corps }
            corps -= pasTitre
        }
        return corpsTitreMinimal
    }

    /// La hauteur du bloc sous le titre (artiste d'une ligne, barre dans son cadre épaissi, heures, commandes) : ce qui doit
    /// tenir, avec le titre, face à la pochette.
    static var hauteurSousTitre: CGFloat {
        ecartArtiste + corpsArtiste * 1.3 + ecartProgres + barreGlissee + ecartHeures + corpsTemps * 1.3 + ecartCommandes
            + disque
    }

    /// Le côté de la pochette dans une tuile de cette taille (cadre INTÉRIEUR, marges de la carte déduites) : 222 tant
    /// qu'elle tient en hauteur et que le bloc garde sa largeur ; plus petit sinon, jamais négatif. La phrase de repli
    /// d'un gabarit se loge sous les commandes : la pochette ne rétrécit pas pour elle (elle est centrée face au bloc).
    static func cotePochette(interieur: CGSize) -> CGFloat {
        max(0, min(pochette, interieur.height, interieur.width - ecartColonne - blocMinimal))
    }

    /// La zone où la tuile pose du blanc, dans le repère de la CARTE (marges comprises) : le bloc, à droite de la
    /// pochette, sur toute la hauteur intérieure (le bloc est centré, sa hauteur varie avec le titre). Le voile
    /// (`FondPochette`) se calcule sur la couleur la plus claire du fond sous cette zone.
    static func zonesTexte(carte: CGSize) -> [CGRect] {
        let interieur = CGSize(width: max(0, carte.width - 2 * marge), height: max(0, carte.height - 2 * marge))
        let x = marge + cotePochette(interieur: interieur) + ecartColonne
        return [CGRect(x: x, y: marge, width: max(1, carte.width - marge - x), height: max(1, interieur.height))]
    }
}
