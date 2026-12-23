import SwiftUI
import MonitorEngine

// LES COMMANDES DE LECTURE NATIVES de la musique (1/12 : « boutons raides, de base », « 100 % du style d'Apple sur la
// dernière version : l'effet glass », « réutilise évidemment des librairies d'origine »). Deux pièces, et seulement
// elles, dessinent précédent / lecture-pause / suivant sur TOUTES les surfaces de musique (tuile héros, carte « Lecture »,
// petites formes, bandeau, gabarits, Ambient) : une même chose, un même visage.
//
// - `GlypheTransport` : précédent / suivant, SF Symbols `backward.fill` / `forward.fill` en semi-gras, SANS conteneur,
//   à l'encre de la surface à 92 % (blanc sur la pochette floutée, encre du thème ailleurs).
// - `BoutonLectureVerre` : `play.fill` / `pause.fill` dans le VERRE SEUL (macOS 26 et après), sans disque coloré
//   dessous : le verre prend la couleur de ce qu'il couvre, le glyphe porte l'encre de la surface (la même que précédent /
//   suivant). Avant macOS 26 (la cible du paquet reste macOS 14) : le disque plat à l'accent, glyphe contrasté.
//   Historique (1/12, sur la première version : « j'ai pas l'impression que ça utilise le Liquid Glass officiel
//   d'Apple, mais le fait que ça prenne la couleur du fond me paraît pas mal ») : un disque terracotta OPAQUE sous le verre
//   cachait tout ce qui fait le verre. Planche native : `planche-trois.png`, colonne du milieu.
//
// PIÈGE MESURÉ (maquette native du 1/12, `maquette-verre/main.swift`) : dans une fenêtre NON ACTIVE (le mur, presque
// toujours), macOS retire la TEINTE du verre et la couleur d'accent des boutons système. `.buttonStyle(.glassProminent)
// .tint(…)` et `.glassEffect(.regular.tint(…))` y rendent GRIS. D'où les deux règles de ce fichier :
//   1. jamais de teinte portée par le verre ni par un bouton : le verre est `.clear` ou `.regular`, nu (`DessinBoutonLecture`
//      le décide hors de la vue, et `CommandesLectureTests` le garde, au pixel en vraie fenêtre non active) ;
//   2. boutons en style simple (`StylePressionTuile`, jamais un style système), et `controlActiveState` forcé à `.key`
//      sur chaque commande, pour que le glyphe ne s'éteigne pas quand la fenêtre n'a pas la main.
//
// Gardés de l'existant : zone de toucher de 44 pt au moins (la zone déborde du dessin SANS pousser la mise en page :
// marges négatives, chaque surface garde sa disposition), appui à 0,92 par le ressort `petit`, pause ↔ lecture se
// REMPLACENT (`remplacementSymbole`, la porte du mouvement), aucune animation continue (garde CPU du mur). Un geste que la source ne permet pas
// n'est pas dessiné : c'est l'appelant qui le décide (chaque surface garde ou non sa place).

/// Ce que le bouton de lecture dessine, décidé HORS de la vue (pur, testé) : la vue ne fait que le poser.
struct DessinBoutonLecture: Equatable {
    /// Ce que le bouton couvre : la règle du verre en dépend.
    enum Support: Equatable {
        /// Une image floutée de la pochette (tuile héros, fond de l'Ambient) : du relief et de la couleur sous le verre.
        case pochette
        /// Une surface PLATE du thème (carte « Lecture », petites formes, bandeau, gabarits) : rien à réfracter.
        case uni
    }

    /// Le verre. Il n'a pas de cas « teinté » : une teinte portée par le verre devient grise en fenêtre inactive.
    enum Verre: Equatable {
        /// Avant macOS 26 (ou verre coupé pour une capture) : pas de verre, le disque plat à l'accent.
        case aucun
        /// Liquid Glass `.clear`, interactif : le plus transparent, il prend la couleur de ce qu'il couvre.
        case clair
        /// Liquid Glass `.regular`, interactif : givré, il se voit aussi sur un fond plat.
        case givre
    }

    /// Le disque plat SOUS le glyphe, seulement sans verre (l'accent) ; nil avec le verre : le verre seul, rien dessous.
    let fond: Color?
    let verre: Verre
    /// La variante du verre, à l'OPPOSÉ de son encre : sombre sous un glyphe clair, claire sous un glyphe sombre ; nil sans
    /// verre. Mesuré le 1/12 en vraie fenêtre : le verre clair en variante claire ÉCLAIRCIT ce qu'il couvre ; sur la pochette
    /// crème sous son voile (135/128/110), l'intérieur montait à 164/158/142 et le glyphe blanc tombait à 2,7:1 (sous le
    /// 3:1 d'un symbole). Le verre qui s'oppose à son encre ne peut que creuser le contraste.
    let variante: ColorScheme?
    /// Le glyphe : l'encre de la surface avec le verre ; contrasté sur l'accent sans verre (jamais une icône invisible).
    let glyphe: Color
    /// `pause.fill` pendant la lecture, `play.fill` sinon.
    let symbole: String

    /// La règle du verre par support. Pochette : `.clear` (la planche native). Surface unie : MESURÉ en vraie fenêtre
    /// non active le 1/12 (`CommandesLectureTests.testMesurerLesVerresSurChaqueSupport`), cf `verreSurUni`.
    static func verre(sur support: Support) -> Verre {
        switch support {
        case .pochette: .clair
        case .uni: verreSurUni
        }
    }

    /// Le verre d'une surface unie du thème. Mesuré le 1/12 en vraie fenêtre non active (le verre y perd ses reflets) : le
    /// verre CLAIR sur le fond crème du thème (246/241/234) ne s'en écartait que de 7/255 au plus, 11/255 sur la carte
    /// blanche : un disque presque invisible. Le verre GIVRÉ (`.regular`, jamais teinté) garde un liseré au bord, 37 à
    /// 41/255 : le disque se voit.
    static let verreSurUni: Verre = .givre

    static func pour(accent: Color, encre: Color, support: Support, enLecture: Bool,
                     verreDisponible: Bool) -> DessinBoutonLecture {
        let symbole = enLecture ? "pause.fill" : "play.fill"
        guard verreDisponible else {
            return DessinBoutonLecture(fond: accent, verre: .aucun, variante: nil, glyphe: glyphe(surAccent: accent),
                                       symbole: symbole)
        }
        return DessinBoutonLecture(fond: nil, verre: verre(sur: support), variante: variante(sous: encre), glyphe: encre,
                                   symbole: symbole)
    }

    /// La variante du verre sous une encre (cf `variante`).
    static func variante(sous encre: Color) -> ColorScheme { encre.luminance > 0.5 ? .dark : .light }

    /// La règle de contraste de toutes les surfaces de musique (elle vivait recopiée dans chacune).
    static func glyphe(surAccent accent: Color) -> Color {
        accent.luminance > 0.55 ? Color(hex: "1A1510") : .white
    }
}

/// L'encre de précédent / suivant : celle de la surface, à 92 % (la maquette native).
enum EncreTransport {
    static let opacite = 0.92

    /// Sur la pochette floutée (tuile héros) : le blanc, le voile garantissant le contraste.
    static var surPochette: Color { Color.white.opacity(opacite) }

    /// Sur une surface du thème (carte, petites formes, bandeau, gabarits, Ambient) : l'encre du texte.
    static func theme(_ p: Palette) -> Color { p.text.opacity(opacite) }
}

private struct VerreCommandesCoupeCle: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Vrai : les commandes dessinent la branche SANS verre même sous macOS 26 (le rendu de macOS 14). Pour les captures
    /// « sans verre » du banc et rien d'autre ; l'app ne le pose jamais.
    var verreCommandesCoupe: Bool {
        get { self[VerreCommandesCoupeCle.self] }
        set { self[VerreCommandesCoupeCle.self] = newValue }
    }
}

/// Le verre est-il disponible sur ce système ? (macOS 26 et après.)
enum VerreLiquide {
    static var disponible: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }
}

/// Précédent ou suivant : un SF Symbol nu, semi-gras.
struct GlypheTransport: View {
    enum Sens {
        case precedent, suivant
        var symbole: String { self == .precedent ? "backward.fill" : "forward.fill" }
        var libelle: String { self == .precedent ? L("Morceau précédent") : L("Morceau suivant") }
    }

    let sens: Sens
    let encre: Color
    /// Le corps du symbole (points de police).
    let corps: CGFloat
    /// La place que la mise en page réserve au glyphe (largeur et hauteur). Par défaut, la largeur dessinée d'un double
    /// triangle semi-gras (≈ 1,45 × le corps).
    var place: CGFloat? = nil
    let action: () -> Void

    static let cible: CGFloat = 44

    private var empreinte: CGFloat { place ?? (corps * 1.45).rounded() }

    var body: some View {
        // La zone de toucher (44) déborde de la place réservée sans pousser la mise en page (marges négatives).
        let deborde = max(0, Self.cible - empreinte) / 2
        Button(action: action) {
            Image(systemName: sens.symbole)
                .font(.system(size: corps, weight: .semibold))
                .foregroundStyle(encre)
                .frame(width: max(Self.cible, empreinte), height: max(Self.cible, empreinte))
                .contentShape(Rectangle())
        }
        .buttonStyle(StylePressionTuile())
        .padding(-deborde)
        .environment(\.controlActiveState, .key)
        .accessibilityLabel(sens.libelle)
    }
}

/// Lecture / pause : le verre seul, à l'encre de la surface (macOS 26), ou le disque plat à l'accent.
/// L'anneau qui part du bouton de lecture à l'éveil (tâche #73, la maquette : `ring` 0,9 s). `course` est animée d'un
/// entier au suivant : sa partie fractionnaire (0 → 1) grandit l'anneau de 1 à `PlanDecorMusical.echelleAnneau` en
/// l'effaçant ; au repos (fraction nulle) rien n'est dessiné.
struct AnneauEveil: ViewModifier, @preconcurrency Animatable {
    var course: Double
    let couleur: Color
    let diametre: CGFloat

    var animatableData: Double {
        get { course }
        set { course = newValue }
    }

    func body(content: Content) -> some View {
        let f = course - course.rounded(.down)
        content.overlay {
            if f > 0.001 {
                Circle()
                    .strokeBorder(couleur, lineWidth: PlanDecorMusical.epaisseurAnneau)
                    .frame(width: diametre, height: diametre)
                    .scaleEffect(1 + (PlanDecorMusical.echelleAnneau - 1) * f)
                    .opacity(0.9 * (1 - f))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

struct BoutonLectureVerre: View {
    /// L'accent du thème : le disque plat, sans verre seulement.
    let accent: Color
    /// L'encre de la surface (celle de précédent / suivant) : le glyphe dans le verre.
    let encre: Color
    /// Ce que le bouton couvre (la règle du verre en dépend).
    let support: DessinBoutonLecture.Support
    let enLecture: Bool
    let diametre: CGFloat
    /// Le corps du glyphe.
    let corps: CGFloat
    let action: () -> Void

    @Environment(\.verreCommandesCoupe) private var verreCoupe
    // L'anneau de l'éveil (tâche #73) : à la reprise, un anneau de la couleur de la pochette part du bouton, UNE fois, quand
    // la chorégraphie choisit `eveil` (un thème, un gabarit, un plugin ; plus le défaut depuis le 02/12). Le bouton est le
    // même sur toutes les surfaces (tuile, Ambient, gabarits, rangée compacte) : l'anneau vit ici, une fois.
    @Environment(\.sceneMusicale) private var sceneMusicale
    @Environment(\.choregraphieMusique) private var choregraphie
    @Environment(\.mouvementReduit) private var reduit
    @Environment(\.teintePochette) private var teinte
    /// Le nombre d'anneaux partis : animé de n à n + 1, sa partie fractionnaire est la course de l'anneau.
    @State private var anneaux: Double = 0

    static let cible: CGFloat = 44

    private var dessin: DessinBoutonLecture {
        DessinBoutonLecture.pour(accent: accent, encre: encre, support: support, enLecture: enLecture,
                                 verreDisponible: VerreLiquide.disponible && !verreCoupe)
    }

    var body: some View {
        let d = dessin
        let deborde = max(0, Self.cible - diametre) / 2
        Button(action: action) {
            disque(d)
                .modifier(AnneauEveil(course: anneaux, couleur: teinte.onde ?? accent, diametre: diametre))
                .frame(width: max(Self.cible, diametre), height: max(Self.cible, diametre))
                .contentShape(Rectangle())
                .animationMouvement(.petit, value: enLecture)
        }
        .buttonStyle(StylePressionTuile())
        .padding(-deborde)
        .environment(\.controlActiveState, .key)
        .accessibilityLabel(enLecture ? L("Pause") : L("Lecture"))
        .onChange(of: sceneMusicale?.passage?.numero) { _, _ in lancerAnneau() }
    }

    /// Un passage neuf et frais dont la chorégraphie demande l'anneau (jamais sous « Réduire les animations »).
    private func lancerAnneau() {
        guard let p = sceneMusicale?.passage, p.frais(a: Date()),
              PlanDecorMusical.effets(p, choregraphie, reduit: reduit).contains(.anneau) else { return }
        Mouvement.changer(.anneau) { anneaux = anneaux.rounded(.down) + 1 }
    }

    @ViewBuilder private func disque(_ d: DessinBoutonLecture) -> some View {
        let glyphe = Image(systemName: d.symbole)
            .font(.system(size: corps, weight: .semibold))
            .foregroundStyle(d.glyphe)
            .remplacementSymbole()
            .frame(width: diametre, height: diametre)
        // Le verre SEUL, rien dessous : il prend la couleur de la surface. Jamais `.tint(…)` (gris en fenêtre inactive,
        // cf en-tête). Sa variante s'oppose à l'encre du glyphe (`DessinBoutonLecture.variante`), qui a sa couleur propre.
        if #available(macOS 26, *), d.verre == .clair {
            glyphe.glassEffect(.clear.interactive(), in: .circle)
                .environment(\.colorScheme, d.variante ?? .light)
        } else if #available(macOS 26, *), d.verre == .givre {
            glyphe.glassEffect(.regular.interactive(), in: .circle)
                .environment(\.colorScheme, d.variante ?? .light)
        } else {
            glyphe.background(d.fond ?? accent, in: Circle())
        }
    }
}
