import SwiftUI

// Les cartes à DROITE d'une page plein cadre (la musique, une carte ouverte) sur un écran très large : les cases de la grille
// du mur, à deux lignes, dans le cadre que `PlanCanevas.panneauDroit` donne. Ce qu'elles montrent vient d'`AdaptationMur.panneau`.
//
// POURQUOI pas `GrilleVue` : quand une carte s'ouvre, chaque carte voyage de sa place sur le mur à sa case d'ici, et revient.
// Une carte à la fois, avec son cadre : la grille du mur, elle, empile des bandes dont les cartes n'ont pas de cadre propre.

/// La grille de droite. `trajet` : d'où chaque carte vient (nil : la page est là, rien ne voyage).
struct PanneauCartes: View {
    let p: Palette
    let d: DisplayState
    let page: AffichageMur.Page
    /// Le cadre de la grille dans le canevas.
    let cadre: CGRect
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    /// Sur la lumière d'une pochette : des cartes sombres et translucides, qui la laissent passer.
    var vitre = false
    var onControl: (SpotifyAction) -> Void = { _ in }
    var onOpen: (SourceCarte) -> Void = { _ in }
    var goal: Double = 2000
    var trajet: ((WidgetRef) -> CGRect?)? = nil
    /// Les cartes sont à leur place (vrai) ou retournent d'où elles viennent (la carte ouverte se referme).
    var ouvert = true
    @Namespace private var ns

    var body: some View {
        let contexte = ContexteWidget(p: vitre ? p.vitree : p, d: d, ns: ns, goal: goal, onControl: onControl, onOpen: onOpen,
                                      grille: page.grille)
        ZStack(alignment: .topLeading) {
            ForEach(page.placements) { pl in
                if let m = RegistreWidgets.module(pl.ref, parmi: modules) {
                    CarteDePanneau(cadre: page.grille.cadre(pl).offsetBy(dx: cadre.minX, dy: cadre.minY),
                                   anime: trajet != nil, ouvert: ouvert, depart: trajet?(pl.ref)) {
                        m.vue(forme: pl.forme, contexte: contexte)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.carteVitree, vitre)
        .environment(\.carteDuPanneau, true)
        .environment(\.carteEtiree, true)
    }
}

/// Une carte du panneau : à sa case, ou en voyage depuis (vers) `depart`, position et taille d'un même ressort.
private struct CarteDePanneau<Contenu: View>: View {
    let cadre: CGRect
    let anime: Bool
    let ouvert: Bool
    /// D'où la carte vient, dans le canevas ; nil : elle n'existait pas ailleurs, elle se fond.
    let depart: CGRect?
    @ViewBuilder let contenu: () -> Contenu
    @Environment(\.mouvementReduit) private var reduit
    @Environment(\.instantFige) private var instantFige
    @State private var arrivee = false

    private var placee: Bool { !anime || instantFige != nil || (arrivee && ouvert) }
    private var montre: CGRect { placee || reduit ? cadre : depart ?? cadre }

    var body: some View {
        contenu()
            .frame(width: montre.width, height: montre.height, alignment: .topLeading)
            .padding(.leading, max(0, montre.minX))
            .padding(.top, max(0, montre.minY))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .opacity(placee || (depart != nil && !reduit) ? 1 : 0)
            // La case change (carte retirée, ajoutée) : les autres glissent vers la leur.
            .animationMouvement(.carte, value: cadre)
            .onAppear {
                guard anime else { return }
                Mouvement.changer(.carte) { arrivee = true }
            }
    }
}

/// Le panneau sous une carte ouverte : le fond couvre le mur, chaque carte part de sa place (sur le mur, ou sur le panneau de
/// la page musique) et y retourne à la fermeture. La carte qui quitte la gauche retourne à droite depuis la grande page.
struct PanneauCarteOuverte: View {
    let p: Palette
    let d: DisplayState
    let ecran: PlanCanevas
    let page: AffichageMur.Page
    /// La carte qui occupe la gauche.
    let gauche: WidgetRef
    let ouvert: Bool
    /// Où sont les cartes maintenant (nil : aucune mesure, les cartes se fondent).
    var registre: RegistreSources? = nil
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    var onControl: (SpotifyAction) -> Void = { _ in }
    var onOpen: (SourceCarte) -> Void = { _ in }
    var goal: Double = 2000
    @State private var memoire = Memoire()
    @State private var arrive = false
    @Environment(\.instantFige) private var instantFige

    /// Non observée : elle se lit et s'écrit pendant le même rendu que le changement de carte.
    private final class Memoire {
        var courante: WidgetRef?
        var precedente: WidgetRef?
    }

    var body: some View {
        if memoire.courante != gauche { memoire.precedente = memoire.courante; memoire.courante = gauche }
        return ZStack {
            p.bg
                .opacity(instantFige != nil || (arrive && ouvert) ? 1 : 0)
                .animationMouvement(.carte, value: ouvert)
            PanneauCartes(p: p, d: d, page: page, cadre: ecran.panneauDroit, modules: modules, onControl: onControl, onOpen: onOpen,
                          goal: goal, trajet: depart, ouvert: ouvert)
        }
        .onAppear { Mouvement.changer(.carte) { arrive = true } }
    }

    private func depart(_ ref: WidgetRef) -> CGRect? {
        if ref == memoire.precedente { return ecran.panneauGauche }
        let kind = ref.kindCarte
        return (registre?.cadre(de: .duPanneau(kind)) ?? registre?.cadre(de: .tuile(kind)))?.cadre
    }
}

extension View {
    /// La carte ouverte d'un écran très large : mise en page sur la référence 16:9, à gauche. Ailleurs, rien ne change.
    @ViewBuilder func enPanneauGauche(_ ecran: PlanCanevas) -> some View {
        let taille: CGSize? = ecran.doublePanneau ? ecran.panneauGauche.size : nil
        self.environment(\.planCanevas, ecran.doublePanneau ? .reference : ecran)
            .frame(width: taille?.width, height: taille?.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Une tuile dont le fond ouvre sa carte, avec l'identité de sa source selon l'endroit (le mur ou le panneau de droite).
private struct SourceDeTuile: ViewModifier {
    let kind: WidgetKind
    let onOpen: (SourceCarte) -> Void
    @Environment(\.carteDuPanneau) private var duPanneau

    func body(content: Content) -> some View {
        let source: SourceId = duPanneau ? .duPanneau(kind) : .tuile(kind)
        content
            .sourceDeCarte(source, rayon: Radius.widget)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .named("canvas")) { onOpen(SourceCarte(kind: kind, id: source, point: $0)) }
    }
}

extension View {
    func sourceDeTuile(_ kind: WidgetKind, onOpen: @escaping (SourceCarte) -> Void) -> some View {
        modifier(SourceDeTuile(kind: kind, onOpen: onOpen))
    }
}

extension WidgetRef {
    /// La carte qu'ouvre ce widget : le nom d'un natif, la clé d'un exemplaire de plugin (`EntreePlugin.kindCarte`).
    var kindCarte: WidgetKind {
        if case .natif(let kind) = self { return kind }
        return WidgetKind(id: cle)
    }

    /// L'inverse : le widget d'une carte ouverte.
    init(carte kind: WidgetKind) { self = WidgetRef(cle: kind.rawValue) ?? .natif(kind) }
}

extension SourceId {
    /// Une carte du panneau de droite : une identité à elle, car la même tuile est montée en même temps sur le mur dessous.
    static func duPanneau(_ kind: WidgetKind) -> SourceId { .element("panneau.\(kind.rawValue)") }

    /// Vrai pour une carte du panneau : la toucher la fait glisser à gauche, même quand une carte est déjà ouverte.
    var estDuPanneau: Bool {
        if case .element(let nom) = self { return nom.hasPrefix("panneau.") }
        return false
    }

    /// La tuile du mur du même widget, pour une carte du panneau dont la case n'est plus montée.
    var tuileDeRepli: SourceId? {
        guard case .element(let nom) = self, nom.hasPrefix("panneau.") else { return nil }
        return .tuile(WidgetKind(id: String(nom.dropFirst("panneau.".count))))
    }
}

extension Palette {
    /// Les cartes posées sur la lumière d'une pochette : la palette sombre du thème, sa surface laissant voir le fond.
    var vitree: Palette {
        let n = Palette.night
        return Palette(bg: n.bg, surface: Color(hex: "140F12").opacity(0.62), surfaceDeep: n.surfaceDeep, text: n.text,
                       textMuted: n.textMuted, textDim: n.textDim, accent: n.accent, moss: n.moss, gold: n.gold,
                       danger: n.danger, trait: n.trait, ombre: n.ombre, estClair: false)
    }
}

private struct CarteVitreeKey: EnvironmentKey {
    static let defaultValue = false
}

private struct CarteDuPanneauKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// La carte est translucide : un filet clair la détache de la lumière.
    var carteVitree: Bool {
        get { self[CarteVitreeKey.self] }
        set { self[CarteVitreeKey.self] = newValue }
    }
    /// La carte est dans le panneau de droite : sa source a une identité à elle, et elle ne rejoue pas son entrée.
    var carteDuPanneau: Bool {
        get { self[CarteDuPanneauKey.self] }
        set { self[CarteDuPanneauKey.self] = newValue }
    }
}
