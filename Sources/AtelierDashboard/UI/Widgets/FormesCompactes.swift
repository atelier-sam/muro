import SwiftUI
import MonitorEngine

// MARK: - Les formes COMPACTES des natifs : la petite case (1 × 1) et le bandeau de la musique (3 × 1)
//
// Une petite case n'est pas la grande carte réduite : c'est un rendu à part, écrit pour 170 × 174 pt, vu de près
// sur un écran de 5 pouces. Règle (R2) : RIEN sous 22 pt dans ces formes, ni libellé ni chiffre. Un widget qui
// ne tient pas à cette taille dit moins, il ne rapetisse pas son texte.
//
// Chaque petite forme montre UNE chose, la plus utile d'un coup d'œil ; c'est l'unité qui la dit, dans son module
// (`ModuleUnite.tuile(forme: .small, …)`, P1) : le décompte des services, le chiffre du jour de la caisse, l'heure du
// prochain rendez-vous, ceux des agents qui attendent. Ici, le cadre et les deux corps de texte qu'elles partagent.

/// Le corps typographique minimal des formes compactes, et la marge de la petite case.
public enum Compacte {
    public static let corpsMini: CGFloat = 22
    /// Marge de la carte (la grande carte en prend 16) : 12 laisse 145 pt de large pour le texte. La règle vit dans
    /// `Forme.margeTuile`, partagée avec la carte d'un plugin.
    static let marge: CGFloat = Forme.small.margeTuile
}

/// Le cadre d'une petite forme : ce que l'unité y dit, empilé en haut à gauche.
public struct FormePetite<Contenu: View>: View {
    private let contenu: Contenu

    public init(@ViewBuilder _ contenu: () -> Contenu) { self.contenu = contenu() }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            contenu
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Le titre d'une petite forme (« Services », « Caisse »).
public struct TitrePetiteForme: View {
    let texte: String
    let p: Palette

    public init(_ texte: String, _ p: Palette) { self.texte = texte; self.p = p }

    public var body: some View {
        Text(texte).font(Typo.sans(Compacte.corpsMini, weight: .semibold)).foregroundStyle(p.textDim).lineLimit(1)
    }
}

/// Le mot d'une petite forme (« en service », « t'attend »), sur deux lignes au plus.
public struct MotPetiteForme: View {
    let texte: String
    let couleur: Color

    public init(_ texte: String, _ couleur: Color) { self.texte = texte; self.couleur = couleur }

    public var body: some View {
        Text(texte).font(Typo.sans(Compacte.corpsMini, weight: .medium)).foregroundStyle(couleur)
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Le bandeau de la musique (3 × 1 et 2 × 1)

/// Le bandeau de la musique, large (3 × 1) et moyen (2 × 1). 16/12 : « quand il change de taille, il supprime des
/// fonctionnalités » : il garde le FOND de pochette de la grande carte (`FondMusique`, la même pièce), l'encre blanche qui va
/// avec, la pochette nette, le titre, l'artiste et les trois commandes.
///
/// - Large : la barre de la grande carte (`BarreScrub`, mêmes pièces) et ses heures (`ChiffresRoulants`).
/// - Moyen : pas la place des heures ; un FIL de progression de 4 pt au pied de la carte, sur toute sa largeur, à l'accent
///   (la même barre, la même progression, aucun geste : `FondMusique.couche`).
///
/// Quand le titre ne laisse plus la place (deux lignes), `ViewThatFits` prend la première disposition qui tient dans
/// l'ordre de `NiveauCompact` : les heures partent d'abord, puis l'artiste, précédent/suivant, la pochette nette ; jamais le
/// fond, le titre ni lecture/pause. Sans pochette : la carte normale à l'encre du thème, sans fond inventé.
struct MusiqueBandeau: View {
    let p: Palette
    let now: NowPlaying
    /// `wide` (3 × 1, le défaut) ou `medium` (2 × 1) ; toute autre forme se lit comme le bandeau large.
    var forme: Forme = .wide
    var onControl: (SpotifyAction) -> Void = { _ in }

    static let marge: CGFloat = Forme.wide.margeTuile

    private let fond: FondMusique

    init(p: Palette, now: NowPlaying, forme: Forme = .wide, onControl: @escaping (SpotifyAction) -> Void = { _ in }) {
        self.p = p; self.now = now; self.forme = forme; self.onControl = onControl
        self.fond = FondMusique(url: now.artURL, forme: forme)
    }

    private typealias Plan = PlanMusiqueCompacte
    private var moyen: Bool { forme == .medium }
    /// Dans le panneau de droite d'un écran très large, la moyenne tient sur UNE colonne : pochette et écarts resserrés,
    /// sans quoi la carte déborde de l'écran.
    @Environment(\.carteDuPanneau) private var duPanneau
    private var serre: Bool { moyen && duPanneau }

    var body: some View {
        let e = fond.encre(p, pour: now.artURL)
        let sur = fond.courant(pour: now.artURL) != nil
        ViewThatFits(in: .vertical) {
            // Le moyen n'a jamais de heures : sa première étape se confond avec « sans heures » (même dessin, même place).
            disposition(.complet, e, sur)
            disposition(.sansHeures, e, sur)
            disposition(.sansArtiste, e, sur)
            disposition(.sansPrecedentSuivant, e, sur)
            disposition(.sansPochette, e, sur)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .surFondDeMusique(fond, now: now, p: p, marge: forme.margeTuile, avecFil: moyen && !now.sourceEnPanne)
    }

    /// Une disposition complète à ce niveau : la pochette nette, puis la colonne face à elle.
    private func disposition(_ niveau: NiveauCompact, _ e: EncreTuile, _ sur: Bool) -> some View {
        let m = Plan.mesures(forme)
        return HStack(spacing: serre ? 12 : m.ecart) {
            if let cote = m.pochette, niveau.garde(.pochette) { pochette(serre ? min(cote, 80) : cote, sur) }
            colonne(niveau, e, sur, m)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// L'ombre tombe SOUS la pochette (comme la grande carte), jamais un halo symétrique.
    private func pochette(_ cote: CGFloat, _ sur: Bool) -> some View {
        CoverArt(url: now.artURL, corner: 14).frame(width: cote, height: cote)
            .shadow(color: .black.opacity(sur ? PlanTuileMusique.opaciteOmbre : (p.estClair ? 0.18 : 0.4)), radius: 8, y: 4)
            .effetPochette(now, arrondi: 14)
    }

    private func colonne(_ niveau: NiveauCompact, _ e: EncreTuile, _ sur: Bool, _ m: PlanMusiqueCompacte.Mesures) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(now.titreAffiche).font(Typo.serif(m.corpsTitre)).foregroundStyle(e.texte)
                .lineLimit(m.lignesTitre).minimumScaleFactor(0.8).truncationMode(.tail)
                .contentTransition(.opacity).animationMouvement(.fondu, value: now.title)
            if niveau.garde(.artiste) {
                Text(now.artist).font(Typo.sans(m.corpsArtiste)).foregroundStyle(e.seconde).lineLimit(1)
                    .contentTransition(.opacity).animationMouvement(.fondu, value: now.artist)
                    .padding(.top, 2)
            }
            // La barre et ses heures : la grande carte seule, et seulement avec une position à montrer.
            if !moyen, now.aUneProgression { progression(niveau, e).padding(.top, 8) }
            commandes(niveau, e, sur, m).padding(.top, 8)
        }
    }

    /// La barre de la grande carte (3 pt, sans pastille, 6 pendant qu'on la glisse quand la source le permet), puis le temps
    /// écoulé à gauche et le restant à droite (Core Animation, `ChiffresRoulants`). Les heures partent les premières.
    private func progression(_ niveau: NiveauCompact, _ e: EncreTuile) -> some View {
        let G = PlanTuileMusique.self
        return VStack(spacing: 4) {
            BarreScrub(p: e.barre, valeur: now.progress, hauteur: G.barre, actif: now.gestesComplets,
                       remplissage: e.fil, poignee: 0, glissee: G.barreGlissee) { frac in
                onControl(.seek(frac * max(1, now.durationSeconds)))
            }
            if niveau.garde(.heures) {
                HStack {
                    ChiffresRoulants(texte: now.elapsed, taille: G.corpsTemps, couleur: e.temps)
                    Spacer(minLength: 0)
                    if let reste = LibelleLecture.tempsRestant(now: now) {
                        ChiffresRoulants(texte: reste, taille: G.corpsTemps, couleur: e.temps)
                    }
                }
            }
        }
    }

    /// Les commandes natives communes de la musique (`CommandesLecture.swift`) : un geste que la source ne permet pas n'est
    /// pas dessiné. Lecture/pause ne part jamais.
    private func commandes(_ niveau: NiveauCompact, _ e: EncreTuile, _ sur: Bool, _ m: PlanMusiqueCompacte.Mesures) -> some View {
        HStack(spacing: serre ? 12 : 22) {
            if niveau.garde(.precedentSuivant) {
                GlypheTransport(sens: .precedent, encre: e.icone, corps: m.corpsGlyphe) { onControl(.previous) }
                    .seulementSi(now.peut(.precedent))
            }
            BoutonLectureVerre(accent: p.accent, encre: e.icone, support: sur ? .pochette : .uni,
                               enLecture: now.isPlaying, diametre: m.disque, corps: m.corpsDisque) {
                onControl(now.isPlaying ? .pause : .play)
            }.seulementSi(now.peutBasculer)
            if niveau.garde(.precedentSuivant) {
                GlypheTransport(sens: .suivant, encre: e.icone, corps: m.corpsGlyphe) { onControl(.next) }
                    .seulementSi(now.peut(.suivant))
            }
        }
    }
}

// MARK: - La petite case de la musique (1 × 1)

/// La petite case de la musique : le fond de pochette de la grande carte (`FondMusique`), le titre (trois lignes au plus),
/// l'artiste (une ligne), le bouton lecture/pause en bas (le seul geste, `seulementSi(peutBasculer)`) et le fil de
/// progression au pied de la carte. Avant : un mot et le titre sur une carte grise, sans pochette ni geste (16/12).
/// Ce qui part quand le titre est long : l'artiste ; jamais le fond ni lecture/pause. Sans pochette : la carte normale.
struct PetiteFormeMusique: View {
    let p: Palette
    let now: NowPlaying
    var onControl: (SpotifyAction) -> Void = { _ in }

    private let fond: FondMusique

    init(p: Palette, now: NowPlaying, onControl: @escaping (SpotifyAction) -> Void = { _ in }) {
        self.p = p; self.now = now; self.onControl = onControl
        self.fond = FondMusique(url: now.artURL, forme: .small)
    }

    var body: some View {
        let e = fond.encre(p, pour: now.artURL)
        let sur = fond.courant(pour: now.artURL) != nil
        ViewThatFits(in: .vertical) {
            contenu(avecArtiste: true, e, sur)
            contenu(avecArtiste: false, e, sur)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .surFondDeMusique(fond, now: now, p: p, marge: Compacte.marge, avecFil: !now.sourceEnPanne)
    }

    private func contenu(avecArtiste: Bool, _ e: EncreTuile, _ sur: Bool) -> some View {
        let m = PlanMusiqueCompacte.mesures(.small)
        return VStack(alignment: .leading, spacing: 2) {
            Text(now.titreAffiche).font(Typo.serif(m.corpsTitre)).foregroundStyle(e.texte)
                .lineLimit(m.lignesTitre).minimumScaleFactor(0.85).truncationMode(.tail)
                .contentTransition(.opacity).animationMouvement(.fondu, value: now.title)
            if avecArtiste {
                Text(now.artist).font(Typo.sans(m.corpsArtiste)).foregroundStyle(e.seconde).lineLimit(1)
                    .contentTransition(.opacity).animationMouvement(.fondu, value: now.artist)
            }
            Spacer(minLength: 6)
            BoutonLectureVerre(accent: p.accent, encre: e.icone, support: sur ? .pochette : .uni,
                               enLecture: now.isPlaying, diametre: m.disque, corps: m.corpsDisque) {
                onControl(now.isPlaying ? .pause : .play)
            }.seulementSi(now.peutBasculer)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
