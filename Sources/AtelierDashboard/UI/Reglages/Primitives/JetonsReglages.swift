import SwiftUI

// MARK: - Les jetons de la fenêtre des Réglages (PLAN §1.10, D-R1 à D-R3)
//
// La planche de référence (« Les Réglages, dans la matière du mur ») nomme dix teintes : fond, carte, rail, texte, muet, discret,
// accent, mousse, ambre, trait. Elles ne sont écrites NULLE PART ici : chacune est lue dans la `Palette` du thème en service,
// en clair comme en sombre (un thème de la personne repeint les Réglages comme le mur). Ce fichier est la correspondance :
//
//   planche  | Palette        || planche    | Palette
//   fond     | bg             || accent     | accent
//   carte    | surface        || mousse     | moss (interrupteur allumé SEULEMENT)
//   rail     | surfaceDeep    || ambre      | gold (un problème : point + phrase)
//   texte    | text           || trait      | trait
//   muet     | textMuted      || ombre      | text en clair (ombre CHAUDE), ombre en sombre
//   discret  | textDim        ||
//
// Trois jetons sont DÉRIVÉS, jamais nommés par la planche dans la palette :
//   - `accentDoux` et `ambreDoux` : l'accent et l'ambre à 10 / 14 % (clair), 14 / 13 % (sombre), comme la planche ;
//   - `ambre` en TEXTE : le `gold` de l'Atelier clair (C08A2E) ne tient que 2,9:1 sur la carte, la planche pose un ambre plus
//     profond (9A6A14, 4,9:1). On le dérive du thème en service (`ambreLisible`) : `gold` mêlé d'encre jusqu'à tenir 4,5:1
//     sur la carte ET sur le fond d'avis. `JetonsReglagesTests` le garde pour l'Atelier et pour des thèmes hostiles.
//     Le badge du rail (l'ambre sur le rail teinté d'ambre doux) n'est PAS dans ce garde : la planche elle-même n'y tient
//     que 3,2:1 ; c'est dit dans le rapport des captures, pas corrigé en silence.

public struct JetonsReglages: Equatable, Sendable {
    let palette: Palette
    /// Le compteur de mises en service du thème (`SettingsStore.versionTheme`) : un thème qui change fait changer la valeur de
    /// l'environnement, donc redessiner chaque primitive (une `Palette` lue dans une statique ne préviendrait personne).
    let versionTheme: Int

    init(_ schema: ColorScheme, versionTheme: Int = 0) {
        self.init(palette: schema == .dark ? .night : .day, versionTheme: versionTheme)
    }

    /// Les jetons d'une palette donnée : une épreuve y pose un thème de la personne sans toucher au thème en service.
    init(palette: Palette, versionTheme: Int = 0) {
        self.palette = palette
        self.versionTheme = versionTheme
    }

    var fond: Color { palette.bg }
    var carte: Color { palette.surface }
    var rail: Color { palette.surfaceDeep }
    var texte: Color { palette.text }
    public var muet: Color { palette.textMuted }
    public var discret: Color { palette.textDim }
    var accent: Color { palette.accent }
    var accentDoux: Color { palette.accent.opacity(palette.estClair ? 0.10 : 0.14) }
    var mousse: Color { palette.moss }
    /// L'ambre d'un TEXTE ou d'un point : `gold` rendu lisible (voir `ambreLisible`).
    public var ambre: Color {
        Self.ambreLisible(gold: palette.gold, texte: palette.text, carte: palette.surface,
                          doux: Self.opaciteAmbreDoux(estClair: palette.estClair), depart: palette.estClair ? 0.30 : 0)
    }
    var ambreDoux: Color { palette.gold.opacity(Self.opaciteAmbreDoux(estClair: palette.estClair)) }
    /// V5 : le rouge d'un TEXTE, et seulement pour ce qui S'AJOUTE à un accord (une mise à jour qui demande plus que ce que la
    /// personne avait accepté). Lu dans `danger` du thème, rendu lisible comme l'ambre (même règle, sur la carte seule : le rouge
    /// n'a pas de fond d'avis). Aucune teinte nouvelle : la palette nomme déjà `danger`, le mur s'en sert pour une vraie alerte.
    var danger: Color {
        Self.ambreLisible(gold: palette.danger, texte: palette.text, carte: palette.surface, doux: 0, depart: 0)
    }

    static func opaciteAmbreDoux(estClair: Bool) -> Double { estClair ? 0.14 : 0.13 }

    /// Le plancher AA du texte courant (WCAG 2).
    static let plancherTexte = 4.5

    /// Le contraste WCAG 2 de deux couleurs opaques.
    static func contraste(_ a: Color, _ b: Color) -> Double {
        let (la, lb) = (a.luminance, b.luminance)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// L'ambre d'un texte : `gold` mêlé à l'encre du thème, de `depart` (la part d'encre que la planche pose en clair) vers 1,
    /// JUSQU'À tenir 4,5:1 sur la carte ET sur le fond d'avis (l'ambre doux posé sur la carte), les deux endroits où une phrase
    /// ambre est lue. Le contrat d'un thème ne garde aucune règle de contraste sur `alerte` (il n'en juge que quatre) : un
    /// thème de la personne peut poser un or illisible, et il ne rend pas les Réglages illisibles pour autant. Au pire, l'encre
    /// elle-même (que le contrat garde à 4,5:1 sur la surface) : l'ambre cesse alors de se distinguer, jamais de se lire mal.
    static func ambreLisible(gold: Color, texte: Color, carte: Color, doux: Double, depart: Double) -> Color {
        let avis = carte.entre(gold, doux)
        var t = depart
        while t < 1 {
            let c = gold.entre(texte, t)
            if contraste(c, carte) >= plancherTexte, contraste(c, avis) >= plancherTexte { return c }
            t += 0.05
        }
        return texte
    }
    var trait: Color { palette.trait }
    /// Le texte sur l'accent (le bouton plein) : blanc, comme la planche, quel que soit le mode.
    var surAccent: Color { .white }

    /// Les deux ombres de la planche : `0 10px 30px` puis `0 1px 2px`. Chaude en clair (l'encre à 7 % et 5 %), noire en sombre
    /// (35 % et 30 %). SwiftUI mesure le flou en rayon : la moitié du flou CSS.
    struct Ombre: Equatable, Sendable {
        let couleur: Color
        let rayon: CGFloat
        let y: CGFloat
    }
    var ombres: [Ombre] {
        if palette.estClair {
            return [Ombre(couleur: palette.text.opacity(0.07), rayon: 15, y: 10), Ombre(couleur: palette.text.opacity(0.05), rayon: 1, y: 1)]
        }
        return [Ombre(couleur: palette.ombre.opacity(0.35), rayon: 15, y: 10), Ombre(couleur: palette.ombre.opacity(0.30), rayon: 1, y: 1)]
    }
}

private struct CleJetonsReglages: EnvironmentKey {
    static let defaultValue = JetonsReglages(.light)
}

extension EnvironmentValues {
    public var jetonsReglages: JetonsReglages {
        get { self[CleJetonsReglages.self] }
        set { self[CleJetonsReglages.self] = newValue }
    }
}

extension View {
    /// Pose les jetons de la fenêtre des Réglages : le mode de la vue (clair/sombre) et la version du thème en service.
    func jetonsReglages(versionTheme: Int = 0) -> some View { modifier(PoseJetonsReglages(versionTheme: versionTheme)) }
}

extension View {
    /// Une fenêtre annexe (Réglages, Accueil) prend le thème du MUR (`SettingsStore.theme(hour:)` : automatique selon l'heure
    /// ou forcé), jamais l'apparence du Mac. 14/12 : « Pourquoi les paramètres sont dans un thème lumineux alors qu'il
    /// devrait être en thème sombre comme les autres ? » — la fenêtre suivait macOS (clair) pendant que le mur était sombre.
    /// Posé à la RACINE de la fenêtre seulement (pas dans `ReglagesHoteVue`) : les captures forcent clair/sombre de dehors.
    /// Doit être EXTÉRIEUR à `jetonsReglages`, qui lit le `colorScheme` de l'environnement.
    func themeDuMur(_ settings: SettingsStore) -> some View { modifier(ThemeDuMur(settings: settings)) }
}

private struct ThemeDuMur: ViewModifier {
    let settings: SettingsStore

    /// L'heure lue, changée seulement quand elle change : la vue n'est redessinée qu'au passage d'une heure.
    @State private var heure = Calendar.current.component(.hour, from: Date())

    func body(content: Content) -> some View {
        let schema = Self.schema(settings.theme(hour: heure))
        // Relu chaque minute, mais sans horloge à cadence (`GardeCpuMurTests` : une horloge redessine toute la vue à chaque
        // pas) : la boucle commune (`PresenceApp.boucler`, endormie app occultée, relue au retour) ne touche l'état qu'au
        // changement d'heure. En mode automatique, la fenêtre restée ouverte passe au sombre à l'heure où le mur y passe.
        // La tâche meurt avec la fenêtre.
        content.environment(\.colorScheme, schema).preferredColorScheme(schema)
            .task {
                await PresenceApp.partage.boucler(periode: .seconds(60)) {
                    let maintenant = Calendar.current.component(.hour, from: Date())
                    if maintenant != heure { heure = maintenant }
                }
            }
    }

    static func schema(_ theme: Theme) -> ColorScheme { theme == .night ? .dark : .light }
}

private struct PoseJetonsReglages: ViewModifier {
    let versionTheme: Int
    @Environment(\.colorScheme) private var schema

    func body(content: Content) -> some View {
        content.environment(\.jetonsReglages, JetonsReglages(schema, versionTheme: versionTheme))
    }
}

/// La typographie des Réglages, en une table : le même numéro de taille dit toujours la même chose. Playfair pour les titres
/// (`Typo.playfairItalique`, la logique de la page Maison), Inter pour le reste.
public enum TypoReglages {
    static var titrePage: Font { Typo.playfairItalique(30, graisse: .semibold) }
    static var titreFiche: Font { Typo.playfairItalique(24, graisse: .semibold) }
    static var titreCarte: Font { Typo.playfairItalique(22, graisse: .semibold) }
    static var marque: Font { Typo.playfairItalique(19, graisse: .semibold) }
    static var grosChiffre: Font { Typo.inter(26, graisse: .semibold, chiffresAlignes: true) }
    public static var corps: Font { Typo.inter(13, graisse: .regular) }
    static var nom: Font { Typo.inter(13, graisse: .medium) }
    public static var sous: Font { Typo.inter(11.5) }
    public static var etiquette: Font { Typo.inter(11.5, graisse: .semibold) }
    static var bouton: Font { Typo.inter(12.5, graisse: .medium) }
    static var puce: Font { Typo.inter(12, graisse: .medium) }
    static var version: Font { Typo.inter(13, graisse: .semibold, chiffresAlignes: true) }
    public static var valeur: Font { Typo.inter(13, graisse: .semibold, chiffresAlignes: true) }
    public static var valeurMot: Font { Typo.inter(13, graisse: .medium) }
    static var groupeRail: Font { Typo.inter(11) }
    static var badge: Font { Typo.inter(11, graisse: .semibold, chiffresAlignes: true) }
}
