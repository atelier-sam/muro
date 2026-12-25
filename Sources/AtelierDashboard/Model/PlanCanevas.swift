import SwiftUI

/// Le canevas du mur et sa grille pour la forme de l'écran qui le montre : une fonction PURE de la taille de la zone.
///
/// Pourquoi : le mur dessinait toujours 960 × 540 pt, agrandi et centré. Sur tout écran qui n'est pas en 16:9 il restait deux
/// bandes vides (un écran de 1920 × 480 n'en montrait que 44 %). Le canevas prend maintenant la FORME de l'écran, et sa
/// grille y met plus de colonnes ou de lignes. L'échelle ne change pas de règle : `min(l / W, h / H)`.
///
/// | forme r = l / h     | canevas              | grille                                          |
/// |---------------------|----------------------|-------------------------------------------------|
/// | 16/9 à 1 % près     | 960 × 540 exactement | `.mur`, 5 × 2 : rien ne bouge d'un pixel         |
/// | plus large          | H 540, W = 540 r     | 2 lignes, de 5 à 12 colonnes                    |
/// | de 1 à 16/9         | W 960, H = 960 / r   | 5 colonnes, de 2 à 4 lignes                     |
/// | plus haut que large | W 588,8, H = W / r   | 3 colonnes, de 2 à 6 lignes                     |
struct PlanCanevas: Equatable, Hashable, Sendable {
    /// La taille logique du canevas, en points.
    let canevas: CGSize
    /// La grille du mur sur ce canevas. Ses cases s'étirent pour remplir la zone de contenu.
    let grille: GeometrieGrille

    /// L'écran de référence, 16:9.
    static let reference = PlanCanevas(canevas: CGSize(width: 960, height: 540), grille: .mur)

    /// Ce que le mur garde autour de sa grille : deux marges de 24 en largeur ; en hauteur les deux marges, l'en-tête (96) et
    /// l'écart (16), soit un canevas de 540 moins une zone de 364.
    static let margesLargeur: CGFloat = 48
    static let margesHauteur: CGFloat = 176
    /// Le pas d'une colonne et d'une ligne, gouttière comprise. Celui des colonnes est celui de la référence (169,6 + 16) ;
    /// celui des lignes est un peu plus court (180 au lieu de 190), pour qu'un écran 4:3 gagne sa troisième ligne.
    static let pasColonne: CGFloat = 185.6
    static let pasLigne: CGFloat = 180
    /// La largeur d'un canevas plus haut que large : trois colonnes de la référence et ses marges.
    static let largeurPortrait: CGFloat = 588.8

    static func pour(_ taille: CGSize) -> PlanCanevas {
        // Avant la première mesure la zone est nulle ; une taille absurde ne doit jamais donner un canevas infini.
        guard taille.width.isFinite, taille.height.isFinite, taille.width >= 1, taille.height >= 1 else { return .reference }
        let r = taille.width / taille.height
        let seize9: CGFloat = 16.0 / 9.0
        if abs(r / seize9 - 1) <= 0.01 { return .reference }
        if r > seize9 {
            let w = 540 * r
            return plan(CGSize(width: w, height: 540),
                        colonnes: borne((w - margesLargeur + 16) / pasColonne, 5...12), lignes: 2)
        }
        let w = r >= 1 ? 960 : largeurPortrait
        let h = w / r
        return plan(CGSize(width: w, height: h), colonnes: r >= 1 ? 5 : 3,
                    lignes: borne((h - margesHauteur + 16) / pasLigne, r >= 1 ? 2...4 : 2...6))
    }

    private static func plan(_ canevas: CGSize, colonnes: Int, lignes: Int) -> PlanCanevas {
        PlanCanevas(canevas: canevas, grille: GeometrieGrille(
            colonnes: colonnes, lignes: lignes, gouttiere: GeometrieGrille.mur.gouttiere,
            zone: CGSize(width: canevas.width - margesLargeur, height: canevas.height - margesHauteur)))
    }

    /// Bornée AVANT la conversion : une fenêtre d'un point de haut donnerait un nombre qu'`Int` ne tient pas.
    private static func borne(_ x: CGFloat, _ bornes: ClosedRange<Int>) -> Int {
        Int(min(CGFloat(bornes.upperBound), max(CGFloat(bornes.lowerBound), x.rounded(.down))))
    }

    /// Points d'écran par point de canevas.
    func echelle(dans taille: CGSize) -> CGFloat {
        min(taille.width / canevas.width, taille.height / canevas.height)
    }

    var enHauteur: Bool { canevas.width < canevas.height }

    /// L'écran a-t-il plus de cases que la référence ? Il accueille alors des cartes qui, sur la référence, attendraient.
    var aPlusDeCases: Bool {
        grille.colonnes * grille.lignes > GeometrieGrille.mur.colonnes * GeometrieGrille.mur.lignes
    }

    // MARK: Le double panneau (les écrans très larges)

    /// Largeur de canevas à partir de laquelle une page plein cadre (la musique, une carte ouverte) laisse de la place à sa
    /// droite : la référence (960) plus une colonne lisible (232) et les marges.
    static let largeurDoublePanneau: CGFloat = 1240

    /// La page plein cadre reste un 16:9 à gauche, les autres cartes prennent la droite.
    var doublePanneau: Bool { canevas.width >= Self.largeurDoublePanneau }

    /// La page plein cadre, au point près celle de la référence.
    var panneauGauche: CGRect { CGRect(origin: .zero, size: Self.reference.canevas) }

    /// Le cadre de la grille de droite, dans le canevas. Vide sans double panneau.
    var panneauDroit: CGRect {
        guard doublePanneau else { return .zero }
        let x = panneauGauche.maxX + Self.margesLargeur / 2
        return CGRect(x: x, y: Self.margesLargeur / 2,
                      width: canevas.width - x - Self.margesLargeur / 2, height: canevas.height - Self.margesLargeur)
    }

    /// La grille de droite : deux lignes, autant de colonnes que le pas de la référence le permet (une au moins).
    var grillePanneau: GeometrieGrille {
        GeometrieGrille(colonnes: Self.borne((panneauDroit.width + GeometrieGrille.mur.gouttiere) / Self.pasColonne, 1...16), lignes: 2,
                        gouttiere: GeometrieGrille.mur.gouttiere, zone: panneauDroit.size)
    }

    // MARK: Un contenu plein écran (Ambient, carte ouverte, briefing, page d'une unité)

    /// Au-delà, une ligne de texte est trop longue pour se lire.
    static let largeurUtileMaximale: CGFloat = 1200

    /// Où dessiner un contenu pensé pour au moins `minimum` points de large : sa taille de mise en page, puis sa réduction.
    /// Trop large, il se centre ; trop étroit, il se réduit EN ENTIER (jamais coupé) et gagne la hauteur que ça libère.
    func contenu(minimum: CGFloat) -> (taille: CGSize, reduction: CGFloat) {
        guard canevas.width < minimum else {
            return (CGSize(width: min(canevas.width, Self.largeurUtileMaximale), height: canevas.height), 1)
        }
        let reduction = canevas.width / minimum
        return (CGSize(width: minimum, height: canevas.height / reduction), reduction)
    }
}

private struct PlanCanevasKey: EnvironmentKey {
    static let defaultValue = PlanCanevas.reference
}

extension EnvironmentValues {
    /// Le canevas où la vue se dessine. Posé par la racine d'après SA fenêtre : deux murs sur deux écrans ont chacun le leur.
    var planCanevas: PlanCanevas {
        get { self[PlanCanevasKey.self] }
        set { self[PlanCanevasKey.self] = newValue }
    }
}

/// Un contenu plein écran garde ses proportions sur un canevas d'une autre forme. À poser SOUS le fond, qui remplit tout.
private struct ContenuPlein: ViewModifier {
    let minimum: CGFloat
    @Environment(\.planCanevas) private var plan

    func body(content: Content) -> some View {
        let c = plan.contenu(minimum: minimum)
        // Sur la référence, aucune taille imposée : la même mise en page qu'avant, au pixel près. La structure, elle, ne change
        // jamais : passer d'un écran à l'autre ne remet aucun état à zéro.
        let taille: CGSize? = plan == .reference ? nil : c.taille
        content
            .frame(width: taille?.width, height: taille?.height)
            .scaleEffect(c.reduction)
            .frame(width: plan == .reference ? nil : plan.canevas.width, height: plan == .reference ? nil : plan.canevas.height)
    }
}

extension View {
    func contenuPlein(minimum: CGFloat = 960) -> some View { modifier(ContenuPlein(minimum: minimum)) }
}
