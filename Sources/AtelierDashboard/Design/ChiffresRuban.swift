import SwiftUI

// Les GRANDS chiffres qui changent, comme les rouleaux d'un compteur : l'heure, la température, les statistiques.
//
// POURQUOI ne pas garder `chiffreAnime` ici (23/12) : `.numericText()` mélange les deux dessins du chiffre avec un flou et une
// échelle. À 14 points il ne se voit pas ; à 96 points, lu de près, le chiffre se brouille à chaque minute (filmé image par
// image : `--capture-banc <dossier> --film heure`). Ici le chiffre ne se déforme jamais : l'ancien sort par le haut pendant que
// le nouveau entre par le bas, sur le même ruban, à une hauteur de ligne l'un de l'autre. Ni flou, ni fondu, ni étirement.
//
// POURQUOI pas la roulade Core Animation de `ChiffresCA` : elle photographie chaque glyphe à UNE taille et UNE couleur. L'heure
// change de taille (Ambient en lecture, voyage de l'ouverture) et de couleur (jour et nuit) en glissant : l'image serait étirée,
// donc floue. Le ruban ne bouge qu'une fois par minute, la vue peut le dessiner ; le temps écoulé, lui, bouge sans cesse.
//
// La fuite de glyphes (`ChiffreAnime.swift`) reste fermée : aucune taille intermédiaire n'est jamais dessinée, et le tout est
// rastérisé par le GPU (`drawingGroup`).

// MARK: - Le plan, pur et testé

/// Une écriture découpée en colonnes (« 14:32 » : cinq), et ce que chacune fait quand le texte change.
struct PlanRuban: Equatable, Sendable {
    enum Identite: Hashable, Sendable {
        /// Un chiffre : son groupe (les heures, puis les minutes) et son rang DEPUIS LA DROITE du groupe. 9:59 → 10:00 : les
        /// unités restent les unités, une colonne s'ouvre à leur gauche.
        case chiffre(groupe: Int, rang: Int)
        /// Ce qui suit le groupe de chiffres `apres` (deux-points, degré, « min »).
        case signes(apres: Int)
    }

    struct Colonne: Equatable, Identifiable, Sendable {
        let id: Identite
        var texte: String
        /// Le ruban : le chiffre écrit à chaque rang. Vide pour des signes.
        var ruban: [Int: String] = [:]
        /// Le rang à montrer. Il ne fait que monter : un changement pendant un autre continue la course, il ne la reprend pas.
        var rang = 0
        var delai: Double = 0
    }

    /// Entre deux colonnes qui changent ensemble, de droite à gauche, comme une retenue.
    static let ecart = 0.05
    /// Entre deux colonnes de l'ouverture, de gauche à droite.
    static let ecartOuverture = 0.06
    /// Les chiffres gardés sur un ruban : assez pour une valeur qui change plusieurs fois pendant sa course.
    static let memoire = 12

    private(set) var texte: String
    private(set) var colonnes: [Colonne]

    init(_ texte: String) {
        self.texte = texte
        colonnes = Self.decouper(texte).map { id, t in
            if case .chiffre = id { Colonne(id: id, texte: t, ruban: [0: t]) } else { Colonne(id: id, texte: t) }
        }
    }

    /// L'ouverture : chaque chiffre est posé à zéro, son ruban compte jusqu'à lui. Un zéro fait un tour entier, sinon il
    /// resterait immobile à côté des autres.
    init(depuisZero texte: String) {
        self.init(texte)
        for i in colonnes.indices {
            guard let n = Int(colonnes[i].texte), case .chiffre = colonnes[i].id else { continue }
            let course = n == 0 ? 10 : n
            colonnes[i].ruban = Dictionary(uniqueKeysWithValues: (0...course).map { ($0, "\($0 % 10)") })
        }
    }

    /// Lance l'ouverture : chaque colonne va au bout de son ruban.
    func lance() -> PlanRuban {
        var plan = self, k = 0
        for i in plan.colonnes.indices where !plan.colonnes[i].ruban.isEmpty {
            plan.colonnes[i].rang = plan.colonnes[i].ruban.keys.max() ?? 0
            plan.colonnes[i].delai = Double(k) * Self.ecartOuverture
            k += 1
        }
        return plan
    }

    /// Le texte change : seules les colonnes dont le chiffre change avancent d'un rang.
    func vers(_ nouveau: String) -> PlanRuban {
        var plan = PlanRuban(nouveau)
        var changees = 0
        for i in plan.colonnes.indices.reversed() {
            guard let avant = colonnes.first(where: { $0.id == plan.colonnes[i].id }), !avant.ruban.isEmpty else { continue }
            let chiffre = plan.colonnes[i].texte
            plan.colonnes[i].ruban = avant.ruban
            plan.colonnes[i].rang = avant.rang
            guard chiffre != avant.texte else { continue }
            plan.colonnes[i].rang += 1
            plan.colonnes[i].ruban[avant.rang + 1] = chiffre
            plan.colonnes[i].ruban = plan.colonnes[i].ruban.filter { $0.key > avant.rang + 1 - Self.memoire }
            plan.colonnes[i].delai = Double(changees) * Self.ecart
            changees += 1
        }
        return plan
    }

    private static func decouper(_ texte: String) -> [(Identite, String)] {
        var r: [(Identite, String)] = []
        var groupe = 0
        var reste = Substring(texte)
        while let premier = reste.first {
            let chiffres = estChiffre(premier)
            let morceau = reste.prefix { estChiffre($0) == chiffres }
            reste = reste.dropFirst(morceau.count)
            if chiffres {
                for (i, c) in morceau.enumerated() { r.append((.chiffre(groupe: groupe, rang: morceau.count - 1 - i), String(c))) }
                groupe += 1
            } else {
                r.append((.signes(apres: groupe), String(morceau)))
            }
        }
        return r
    }

    private static func estChiffre(_ c: Character) -> Bool { ("0"..."9").contains(c) }
}

// MARK: - La vue

/// Un texte dont les chiffres roulent quand il change. Remplace `Text(texte).font(police)…chiffreAnime(texte)` pour un grand
/// chiffre. La couleur vient de l'environnement (`foregroundStyle`).
public struct ChiffresRuban: View {
    private let texte: String
    private let police: Font
    private let depuisZero: Bool
    private let rastre: Bool
    @State private var plan: PlanRuban
    @State private var lance: Bool
    @Environment(\.mouvementReduit) private var reduit

    /// - Parameters:
    ///   - depuisZero: à son apparition, les chiffres comptent depuis zéro (l'heure de l'ouverture).
    ///   - rastre: faux quand l'appelant met le texte à l'échelle et pose lui-même le `drawingGroup` au-dessus (`CadreALEchelle`).
    public init(_ texte: String, police: Font, depuisZero: Bool = false, rastre: Bool = true) {
        self.texte = texte
        self.police = police
        self.depuisZero = depuisZero
        self.rastre = rastre
        _plan = State(initialValue: depuisZero ? PlanRuban(depuisZero: texte) : PlanRuban(texte))
        _lance = State(initialValue: !depuisZero)
    }

    public var body: some View {
        if rastre { ligne.drawingGroup() } else { ligne }
    }

    private var ligne: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(plan.colonnes) { c in
                Group {
                    if c.ruban.isEmpty {
                        Text(verbatim: c.texte).contentTransition(.opacity)
                    } else if reduit {
                        Text(verbatim: c.texte).contentTransition(.opacity)
                    } else {
                        ColonneRuban(position: Double(c.rang), ruban: c.ruban)
                    }
                }
                // Le jeton de l'ouverture tant que le compteur monte depuis zéro, celui d'une minute ensuite.
                .animationMouvement(enOuverture ? .compteur : .chiffre, value: c, delai: reduit ? 0 : c.delai)
                .apparition(.largeur)
            }
        }
        // Une colonne de plus ou de moins : elle s'ouvre, et ses voisines glissent du même ressort.
        .animationMouvement(.chiffre, value: plan.colonnes.map(\.id))
        .font(police).monospacedDigit()
        .lineLimit(1).fixedSize()
        .onAppear { if !lance { plan = plan.lance(); lance = true } }
        .onChange(of: texte) { _, nouveau in plan = plan.vers(nouveau); ouvert = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: texte))
    }

    @State private var ouvert = false
    private var enOuverture: Bool { depuisZero && !ouvert }
}

/// Une colonne : le ruban de ses chiffres, vu par une fenêtre d'une ligne.
private struct ColonneRuban: View, @preconcurrency Animatable {
    var position: Double
    let ruban: [Int: String]

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    /// Le bord adouci de la fenêtre, en part de la hauteur de ligne.
    private static let bord = 0.08

    @Environment(\.displayScale) private var densite
    @Environment(\.zoomDuCanevas) private var zoom

    var body: some View {
        let bas = Int(position.rounded(.down)), part = position - Double(bas)
        // Au repos la fenêtre s'ouvre en entier : une police dont les chiffres descendent sous la ligne n'est pas voilée.
        let coin: Color = part == 0 ? .black : .clear
        Gabarit {
            Text(verbatim: "0\n1\n2\n3\n4\n5\n6\n7\n8\n9").lineLimit(nil).fixedSize()   // la largeur du plus large
            Text(verbatim: "0")
        }
        .hidden()
        .overlay {
            // L'encre est un aplat que les chiffres découpent : elle fond d'une couleur à l'autre (jour et nuit, voyage de
            // l'heure) pendant que les chiffres, eux, changent sans aucun fondu.
            Rectangle().fill(.foreground)
                .mask {
                    RubanEnPage(part: part, pixel: 1 / max(1, densite * zoom)) { chiffre(bas); chiffre(bas + 1) }
                        .foregroundStyle(.black)
                }
                .mask {
                    LinearGradient(stops: [.init(color: coin, location: 0), .init(color: .black, location: Self.bord),
                                           .init(color: .black, location: 1 - Self.bord), .init(color: coin, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
    }

    /// Toute la largeur de la colonne, quel que soit le chiffre : il n'a jamais à glisser de côté pour se centrer.
    private func chiffre(_ rang: Int) -> some View {
        Text(verbatim: ruban[rang] ?? "0").contentTransition(.identity).frame(maxWidth: .infinity).sansAnimationPropre()
    }
}

/// La place d'une colonne : la largeur du chiffre le plus large, la hauteur et la ligne de base d'une ligne.
private struct Gabarit: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: subviews[0].sizeThatFits(.unspecified).width, height: subviews[1].sizeThatFits(.unspecified).height)
    }

    func placeSubviews(in cadre: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for vue in subviews { vue.place(at: cadre.origin, anchor: .topLeading, proposal: .unspecified) }
    }

    func explicitAlignment(of guide: VerticalAlignment, in cadre: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                           cache: inout ()) -> CGFloat? {
        cadre.minY + subviews[1].dimensions(in: .unspecified)[guide]
    }
}

/// Pose deux chiffres voisins du ruban : le premier remonté de `part` ligne, le second juste dessous, bord à bord. La course
/// avance par pixels ENTIERS de l'écran : entre deux pixels, un trait horizontal s'étalerait sur deux lignes et pâlirait.
private struct RubanEnPage: Layout {
    let part: Double
    let pixel: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in cadre: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, vue) in subviews.enumerated() {
            let y = ((Double(i) - part) * cadre.height / pixel).rounded() * pixel
            vue.place(at: CGPoint(x: cadre.minX, y: cadre.minY + y), anchor: .topLeading,
                      proposal: ProposedViewSize(width: cadre.width, height: cadre.height))
        }
    }
}

private struct CleZoomDuCanevas: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    /// L'agrandissement du canevas à l'écran : avec la densité de l'écran, la taille d'un vrai pixel.
    var zoomDuCanevas: CGFloat {
        get { self[CleZoomDuCanevas.self] }
        set { self[CleZoomDuCanevas.self] = newValue }
    }
}

/// Un grand chiffre dans une place qui peut manquer (une tuile) : la plus grande taille qui tient, jusqu'à `minimum`. Un texte
/// sans chiffre, ou long, garde l'écriture ordinaire, qui sait se couper.
struct ChiffresRubanAjustes: View {
    let texte: String
    let taille: CGFloat
    var minimum: CGFloat = 0.4
    var police: (CGFloat) -> Font = Typo.number

    var body: some View {
        if texte.count <= 8, texte.contains(where: \.isNumber) {
            ViewThatFits(in: .horizontal) {
                ForEach(Self.echelles(minimum), id: \.self) { ChiffresRuban(texte, police: police(taille * $0)) }
            }
        } else {
            Text(verbatim: texte).font(police(taille)).minimumScaleFactor(minimum).lineLimit(1).chiffreAnime(texte)
        }
    }

    static func echelles(_ minimum: CGFloat) -> [CGFloat] {
        [1, 0.85, 0.72, 0.6, 0.5].filter { $0 > minimum } + [minimum]
    }
}
