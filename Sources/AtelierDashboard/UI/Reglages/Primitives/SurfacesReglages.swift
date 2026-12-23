import SwiftUI
import MonitorEngine

// MARK: - Les surfaces des Réglages : carte, intitulé, ligne, en-tête, dépliant (PLAN §1.10, D-R1)
//
// UN jeu de primitives, tiré de la planche au pixel près (cotes en points = px de la planche). Les pages ne dessinent rien
// d'autre qu'en PLAÇANT ces pièces : aucune page ne pose une couleur, une police ou un arrondi.

extension View {
    /// Les deux ombres chaudes de la planche, sous une forme déjà dessinée.
    fileprivate func ombresReglages(_ j: JetonsReglages) -> some View {
        let (grande, fine) = (j.ombres[0], j.ombres[1])
        return shadow(color: grande.couleur, radius: grande.rayon, x: 0, y: grande.y)
            .shadow(color: fine.couleur, radius: fine.rayon, x: 0, y: fine.y)
    }

    /// L'interligne de la planche (1,45) : SwiftUI pose Inter à ~1,21, ce qui rend chaque ligne plus basse que la maquette.
    func interligneReglages(_ taille: CGFloat) -> some View {
        lineSpacing(taille * 0.24).frame(minHeight: taille * 1.45, alignment: .leading)
    }
}

// MARK: Carte

/// Une carte : la surface, 18 pt d'arrondi, l'ombre chaude. Jamais de bordure.
public struct CarteReglages<Contenu: View>: View {
    @Environment(\.jetonsReglages) private var j
    var rayon: CGFloat = 18
    /// `overflow: hidden` de la planche (la liste des plugins) : le contenu est rogné à l'arrondi.
    var rogner = false
    /// `align-items: stretch` de la planche : la carte prend la hauteur de sa voisine (la fiche et la liste d'une même rangée).
    var etire = false
    @ViewBuilder var contenu: () -> Contenu

    /// `package` depuis P2c, comme les autres primitives qu'une page d'unité d'un module séparé dessine (la caisse) : même
    /// signature que l'initialiseur membre à membre qu'il remplace (la fenêtre l'appelle sans changement).
    public init(rayon: CGFloat = 18, rogner: Bool = false, etire: Bool = false, @ViewBuilder contenu: @escaping () -> Contenu) {
        self.rayon = rayon; self.rogner = rogner; self.etire = etire; self.contenu = contenu
    }

    public var body: some View {
        let forme = RoundedRectangle(cornerRadius: rayon, style: .continuous)
        // Une colonne SANS écart : le contenu d'une carte est une suite de pièces (un intitulé, des lignes). Sans elle, un
        // `@ViewBuilder` à plusieurs enfants recevait le fond et le cadre CHACUN à son tour, et une carte devenait autant de cartes
        // côte à côte dans une rangée (vu à la première capture de Général).
        let corps = VStack(alignment: .leading, spacing: 0) { contenu() }
            .frame(maxWidth: .infinity, maxHeight: etire ? .infinity : nil, alignment: .topLeading)
        // Le rognage ne doit pas manger l'ombre : seul le contenu est rogné, l'ombre est dans le fond.
        Group {
            if rogner { corps.clipShape(forme) } else { corps }
        }
        .background { forme.fill(j.carte).ombresReglages(j) }
    }
}

// MARK: Intitulé de section

/// « — l'écran » : onze points et demi, 600, le muet, précédé d'un trait court de 14 × 1 ; le compte à côté en discret.
public struct EtiquetteReglage: View {
    @Environment(\.jetonsReglages) private var j
    let titre: String
    var nombre: Int? = nil

    public init(titre: String, nombre: Int? = nil) { self.titre = titre; self.nombre = nombre }

    public var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(j.discret).frame(width: 14, height: 1)
            Text(verbatim: titre).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            if let nombre {
                Text(verbatim: "\(nombre)").font(Typo.inter(11.5, graisse: .medium, chiffresAlignes: true)).foregroundStyle(j.discret)
            }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Le point ambre

/// Sept points d'ambre : « il y a quelque chose à régler ici ». Toujours suivi de sa phrase (jamais seul : la couleur ne dit rien
/// à qui ne la voit pas).
public struct PointAmbre: View {
    @Environment(\.jetonsReglages) private var j
    public init() {}
    public var body: some View { Circle().fill(j.ambre).frame(width: 7, height: 7).accessibilityHidden(true) }
}

// MARK: Nom et sous-titre

/// Le bloc de gauche d'une ligne : le nom (13, 500), un point ambre optionnel, et sous lui une phrase (11,5, muet ou ambre).
public struct NomSousReglage: View {
    @Environment(\.jetonsReglages) private var j
    let nom: String
    var sous: String? = nil
    /// La phrase sous le nom parle d'un PROBLÈME : ambre, et le point ambre précède le nom.
    var ambre = false
    var point = false

    public init(nom: String, sous: String? = nil, ambre: Bool = false, point: Bool = false) {
        self.nom = nom; self.sous = sous; self.ambre = ambre; self.point = point
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if point { PointAmbre() }
                Text(verbatim: nom).font(TypoReglages.nom).foregroundStyle(j.texte).interligneReglages(13)
            }
            if let sous {
                Text(verbatim: sous).font(TypoReglages.sous).foregroundStyle(ambre ? j.ambre : j.muet)
                    .interligneReglages(11.5).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: Ligne

/// Une ligne de carte : à gauche ce qu'on règle, à droite la valeur ou le geste. Deux gabarits de la planche : la LISTE
/// (`.ligne` : 8 pt de haut, 12 d'écart) et le RÉGLAGE (`.reg` : 12 pt, 16 d'écart). Un trait de 1 pt sépare deux lignes, jamais
/// la première ni celle qui suit une ligne choisie ; la ligne CHOISIE est un fond d'accent doux arrondi à 12, rentré de 8.
public struct LigneReglage<Gauche: View, Droite: View>: View {
    public enum Gabarit { case liste, reglage }

    @Environment(\.jetonsReglages) private var j
    var gabarit: Gabarit = .reglage
    var premiere = false
    var choisie = false
    var apresChoisie = false
    @ViewBuilder var gauche: () -> Gauche
    @ViewBuilder var droite: () -> Droite

    public init(gabarit: Gabarit = .reglage, premiere: Bool = false, choisie: Bool = false, apresChoisie: Bool = false,
                 @ViewBuilder gauche: @escaping () -> Gauche, @ViewBuilder droite: @escaping () -> Droite) {
        self.gabarit = gabarit; self.premiere = premiere; self.choisie = choisie; self.apresChoisie = apresChoisie
        self.gauche = gauche; self.droite = droite
    }

    public var body: some View {
        let (hauteur, ecart): (CGFloat, CGFloat) = gabarit == .liste ? (8, 12) : (12, 16)
        HStack(alignment: .center, spacing: ecart) {
            gauche().frame(maxWidth: .infinity, alignment: .leading)
            droite()
        }
        .padding(.vertical, hauteur)
        .padding(.horizontal, choisie ? 10 : 18)
        .background(choisie ? j.accentDoux : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, choisie ? 8 : 0)
        .overlay(alignment: .top) {
            if !(premiere || choisie || apresChoisie) { Rectangle().fill(j.trait).frame(height: 1) }
        }
        .contentShape(Rectangle())
    }
}

/// Les lignes d'une collection : `premiere` et `apresChoisie` se calculent ici, une seule fois, pour toutes les pages.
public struct LignesReglage<Element: Identifiable, Ligne: View>: View {
    let elements: [Element]
    var choisi: (Element) -> Bool = { _ in false }
    @ViewBuilder var ligne: (Element, _ premiere: Bool, _ apresChoisie: Bool) -> Ligne

    public init(elements: [Element], choisi: @escaping (Element) -> Bool = { _ in false },
                 @ViewBuilder ligne: @escaping (Element, _ premiere: Bool, _ apresChoisie: Bool) -> Ligne) {
        self.elements = elements; self.choisi = choisi; self.ligne = ligne
    }

    public var body: some View {
        ForEach(Array(elements.enumerated()), id: \.element.id) { i, e in
            ligne(e, i == 0, i > 0 && choisi(elements[i - 1]))
        }
    }
}

// MARK: En-tête de page

/// Le haut d'une page : le titre en Playfair italique 30, le sous-titre en muet, les actions à droite, alignées sur le bas.
struct EnteteReglage<Actions: View>: View {
    @Environment(\.jetonsReglages) private var j
    let titre: String
    var sousTitre: String? = nil
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: titre).font(TypoReglages.titrePage).tracking(-0.15).foregroundStyle(j.texte)
                    .lineLimit(1).frame(height: 30, alignment: .bottom)
                    .accessibilityAddTraits(.isHeader)
                if let sousTitre {
                    Text(verbatim: sousTitre).font(TypoReglages.corps).foregroundStyle(j.muet).interligneReglages(13)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) { actions() }
        }
        .padding(.leading, 32).padding(.trailing, 32).padding(.top, 26).padding(.bottom, 14)
    }
}

extension EnteteReglage where Actions == EmptyView {
    init(titre: String, sousTitre: String? = nil) { self.init(titre: titre, sousTitre: sousTitre, actions: { EmptyView() }) }
}

// MARK: Dépliant

/// Le coin d'un chevron : les bords droit et bas d'un carré, tourné de 45°.
private struct CoinChevron: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        return p
    }
}

/// « Détails pour le développement » : le dépliant de la planche, fermé par défaut. Chevron vers la droite fermé, vers le bas ouvert.
struct DepliantReglage<Contenu: View>: View {
    @Environment(\.jetonsReglages) private var j
    let titre: String
    @Binding var ouvert: Bool
    @ViewBuilder var contenu: () -> Contenu

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { ouvert.toggle() } label: {
                HStack(spacing: 6) {
                    CoinChevron().stroke(j.muet, style: StrokeStyle(lineWidth: 1.5, lineCap: .butt, lineJoin: .miter))
                        .frame(width: 6, height: 6).rotationEffect(.degrees(ouvert ? 45 : -45))
                        .frame(width: 8, height: 8)
                    Text(verbatim: titre).font(Typo.inter(12)).foregroundStyle(j.muet)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(ouvert ? "ouvert" : L("fermé"))
            if ouvert { contenu().apparition(.fondu) }
        }
        .animationMouvement(.fonduCourt, value: ouvert)
    }
}

// MARK: Un avis

/// L'avis de la fiche : un fond d'ambre doux arrondi à 14, un titre en gras et une phrase. C'est le seul endroit où un problème
/// prend un fond ; partout ailleurs, un point et une phrase.
struct AvisReglage: View {
    @Environment(\.jetonsReglages) private var j
    let titre: String
    let phrase: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: titre).font(Typo.inter(12.5, graisse: .bold)).foregroundStyle(j.texte)
            Text(verbatim: phrase).font(Typo.inter(12.5)).foregroundStyle(j.texte)
        }
        .lineSpacing(12.5 * 0.29)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(j.ambreDoux, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Ce qui vient de réussir

/// Le pendant vert de `AvisReglage` : un geste qui a RÉUSSI (« Approuvé ») le dit, par une coche qui se pose dans sa pastille
/// puis une phrase qui dit la suite. 30/11 : « il n'y a aucune animation quand je clique sur Approuver » ; le geste
/// changeait la fiche en silence, et rien ne disait où le plugin était passé. La coche se pose par `apparition(.echelle)`, la
/// forme réduite sous « Réduire les animations » (un fondu), comme la coche du briefing.
struct ConfirmationReglage<Suite: View>: View {
    @Environment(\.jetonsReglages) private var j
    let titre: String
    let phrase: String
    @ViewBuilder var suite: () -> Suite
    /// Posée à l'apparition, pour que la coche ARRIVE après la boîte au lieu d'être là d'emblée.
    @State private var coche = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(j.mousse)
                if coche {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(j.surAccent)
                        .apparition(.echelle(0.3))
                }
            }
            .frame(width: 22, height: 22)
            .animationMouvement(.petit, value: coche)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: titre).font(Typo.inter(12.5, graisse: .bold)).foregroundStyle(j.texte)
                    Text(verbatim: phrase).font(Typo.inter(12.5)).foregroundStyle(j.texte)
                        .lineSpacing(12.5 * 0.29).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                suite()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(j.mousse.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear { coche = true }
    }
}

// MARK: Deux colonnes libellé / valeur

/// Le `dl` de la fiche : le libellé en muet, la valeur en 500, 12,5 pt, 6 pt entre lignes et 16 entre colonnes.
struct DuoReglage: View {
    @Environment(\.jetonsReglages) private var j
    let lignes: [(libelle: String, valeur: String)]

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 6) {
            ForEach(Array(lignes.enumerated()), id: \.offset) { _, l in
                GridRow {
                    Text(verbatim: l.libelle).font(Typo.inter(12.5)).foregroundStyle(j.muet)
                    // La colonne des valeurs prend TOUT le reste de la largeur : sans `maxWidth`, la grille la réglait sur le plus petit
                    // retour possible (« une page, des / commandes » à 90 pt dans une fiche de 286).
                    Text(verbatim: l.valeur).font(Typo.inter(12.5, graisse: .medium)).foregroundStyle(j.texte)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .gridColumnAlignment(.leading)
                }
            }
        }
    }
}
