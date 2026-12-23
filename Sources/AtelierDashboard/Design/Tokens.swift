import SwiftUI
import MonitorEngine

// MARK: - Design tokens (design system Atelier — cf docs/DESIGN.md)
// Identité du thème « Atelier » : terracotta #D84D2B,
// Playfair Display (titres/em) + Poppins (corps), thèmes clair/sombre.

extension Color {
    /// Init hex `#RRGGBB` (alpha optionnel `#RRGGBBAA`).
    public init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b, a: UInt64
        switch s.count {
        case 8: (r, g, b, a) = (v >> 24 & 0xFF, v >> 16 & 0xFF, v >> 8 & 0xFF, v & 0xFF)
        default: (r, g, b, a) = (v >> 16 & 0xFF, v >> 8 & 0xFF, v & 0xFF, 255)
        }
        self.init(.sRGB,
                  red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255,
                  opacity: Double(a) / 255)
    }
}

/// Palette d'un mode (clair ou sombre) : la PROJECTION d'un thème en jetons (`ThemeJetons`, cf. `ThemeActif`). Les
/// ~40 fichiers qui lisent une palette gardent leurs noms ; seule la source change. Correspondance avec les jetons :
/// bg = fond, surface, surfaceDeep = surface-profonde, text / textMuted / textDim = texte / texte-secondaire /
/// texte-tertiaire, accent, moss = succes, gold = alerte, danger, trait, ombre.
/// `package` depuis P2c : la tuile et la carte d'un module séparé (la caisse) peignent avec la palette du thème.
public struct Palette: Sendable, Equatable {
    public let bg, surface, surfaceDeep: Color
    public let text, textMuted, textDim: Color
    public let accent: Color
    public let moss, gold: Color
    /// Rouge d'une erreur, filet translucide et couleur des ombres : les trois jetons que la palette n'avait pas.
    public let danger, trait, ombre: Color
    /// Vrai pour le mode clair d'un thème. Remplace l'ancienne comparaison `p.bg == Palette.day.bg`, qui ne reconnaissait
    /// que l'Atelier : avec un autre thème elle aurait pris le clair pour le sombre.
    public let estClair: Bool

    /// Le mode clair du thème actif (l'Atelier tant que la personne n'en a pas choisi un autre).
    static var day: Palette { ThemeActif.clair }
    /// Le mode sombre du thème actif.
    static var night: Palette { ThemeActif.sombre }
}

extension Palette {
    /// Le mode d'un thème en jetons, en couleurs SwiftUI. `Color(hex:)` : la même formule que celle qui peignait les
    /// constantes d'avant les thèmes, donc l'Atelier sort à l'identique, au bit près.
    init(_ theme: ThemeJetons, _ mode: ModeTheme) {
        func c(_ j: JetonTheme) -> Color { Color(hex: theme.couleur(j, mode).hex) }
        self.init(bg: c(.fond), surface: c(.surface), surfaceDeep: c(.surfaceProfonde),
                  text: c(.texte), textMuted: c(.texteSecondaire), textDim: c(.texteTertiaire),
                  accent: c(.accent), moss: c(.succes), gold: c(.alerte),
                  danger: c(.danger), trait: c(.trait), ombre: c(.ombre), estClair: mode == .clair)
    }
}

enum Theme: Sendable {
    case day, night

    /// Choix automatique selon l'heure (jour 7h–20h).
    static func current(hour: Int) -> Theme { (7..<20).contains(hour) ? .day : .night }

    var palette: Palette { self == .day ? Palette.day : Palette.night }
}

/// Familles typographiques du thème actif : les « titres » (`serif`, `number`) et le « corps » (`sans`). Les deux
/// familles sont choisies parmi les polices EMBARQUÉES (`ThemeJetons.polices`, enregistrées par `Fonts`) : un thème ne
/// charge jamais une police. L'Atelier met Inter aux deux endroits (la police d'Echo, lisible de près : titres en
/// semibold/bold, plus de serif italique difficile à lire en petit) ; sans police enregistrée, la sans système.
public enum Typo {
    public static func serif(_ size: CGFloat, italic: Bool = false) -> Font {
        Fonts.registered ? Font.custom(ThemeActif.titres, size: size).weight(.semibold)
                         : .system(size: size, weight: .semibold)
    }
    public static func sans(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        Fonts.registered ? Font.custom(ThemeActif.corps, size: size).weight(weight)
                         : .system(size: size, weight: weight)
    }
    public static func number(_ size: CGFloat) -> Font {
        Fonts.registered ? Font.custom(ThemeActif.titres, size: size).weight(.bold)
                         : .system(size: size, weight: .bold)
    }

    /// Playfair Display en italique, la police des TITRES de page (Maison, Réglages), et non la famille « titres » du thème :
    /// la maquette que la personne a validée l'impose (`docs/DESIGN.md`, « Typographie »). La police système en italique sérif sans
    /// elle. UNE seule déclaration : la page Maison et les Réglages l'appellent, aucune ne la recopie. `graisse` : la planche
    /// des Réglages veut du 600, la page Maison garde la graisse du fichier.
    static func playfairItalique(_ taille: CGFloat, graisse: Font.Weight? = nil) -> Font {
        let base: Font = Fonts.registered ? .custom("PlayfairDisplay-Italic", size: taille)
                                          : .system(size: taille, design: .serif).italic()
        return graisse.map { base.weight($0) } ?? base
    }

    /// Inter, la police du corps des Réglages : fixe, quel que soit le thème en service (la planche : « tout le reste en Inter »).
    /// `chiffresAlignes` : les chiffres tabulaires d'Inter (une colonne de versions s'aligne), pas une chasse fixe.
    static func inter(_ taille: CGFloat, graisse: Font.Weight = .regular, chiffresAlignes: Bool = false) -> Font {
        let base: Font = Fonts.registered ? .custom("Inter", size: taille).weight(graisse)
                                          : .system(size: taille, weight: graisse)
        return chiffresAlignes ? base.monospacedDigit() : base
    }
}

public enum Radius { public static let widget: CGFloat = 20; public static let inner: CGFloat = 14 }
