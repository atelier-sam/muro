import SwiftUI
import MonitorEngine

// MARK: - Les contrôles des Réglages (PLAN §1.10, D-R1, D-R10 « les quatre primitives de plus »)
//
// Ce que la planche dessine : l'interrupteur, le bouton doux et le bouton plein, les puces, les onglets en pilule, les
// flèches, le lien « Retirer du mur ». Ce que le code demande en plus et que la planche ne dessine pas (le coordinateur les a
// acceptés, dans la même matière) : le champ, le champ secret, le curseur, le menu.
//
// Règle des couleurs : le terracotta est ce qui est CHOISI (une puce, un onglet, un curseur) et l'unique bouton d'action ; le
// vert mousse ne sert qu'à un interrupteur ALLUMÉ ; l'ambre dit un problème. Rien d'autre ne prend de couleur ici.

// MARK: Interrupteur

/// 34 × 20, un rond de 16 : le rail éteint, la mousse allumé.
public struct InterrupteurReglage: View {
    @Environment(\.jetonsReglages) private var j
    @Binding var estAllume: Bool
    var libelle: String

    public init(estAllume: Binding<Bool>, libelle: String) { _estAllume = estAllume; self.libelle = libelle }

    public var body: some View {
        Button { estAllume.toggle() } label: {
            ZStack(alignment: .leading) {
                Capsule().fill(estAllume ? j.mousse : j.rail)
                Circle().fill(j.carte).frame(width: 16, height: 16)
                    .shadow(color: Color.black.opacity(0.2), radius: 1.5, x: 0, y: 1)
                    .padding(2).offset(x: estAllume ? 14 : 0)
            }
            .frame(width: 34, height: 20)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animationMouvement(.petit, value: estAllume)
        .accessibilityLabel(Text(verbatim: libelle))
        .accessibilityValue(estAllume ? L("activé") : L("désactivé"))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: Boutons

/// Le bouton de la planche : une pilule de 12,5 pt en 500, 7 pt sur 14. DOUX = la carte et son ombre ; PLEIN = l'accent, texte
/// blanc, sans ombre (le seul bouton d'action d'une page) ; LIEN = du texte d'accent, sans fond, réservé à ce qui retire (« Retirer
/// du mur ») ; DISCRET = du texte secondaire, sans fond, pour un geste d'appoint (« Relire le dossier », « Retour aux plugins ») :
/// le terracotta ne désigne que ce qui est choisi, l'action de la page et ce qui retire (D-R3).
public struct BoutonReglage: View {
    public enum Style { case doux, plein, lien, discret }

    let titre: String
    var style: Style = .doux
    var action: () -> Void

    public init(titre: String, style: Style = .doux, action: @escaping () -> Void) {
        self.titre = titre; self.style = style; self.action = action
    }

    public var body: some View {
        Button(action: action) { Text(verbatim: titre) }
            .buttonStyle(StyleBoutonReglage(style: style))
    }
}

struct StyleBoutonReglage: ButtonStyle {
    @Environment(\.jetonsReglages) private var j
    @Environment(\.isEnabled) private var actif
    let style: BoutonReglage.Style

    func makeBody(configuration: Configuration) -> some View {
        let (grande, fine) = (j.ombres[0], j.ombres[1])
        let couleur: Color = switch style {
        case .doux: j.texte
        case .plein: j.surAccent
        case .lien: j.accent
        case .discret: j.muet
        }
        let nu = style == .lien || style == .discret
        // Un bouton ne se coupe jamais : « Réautoriser » en deux lignes (vu à la capture de Connexions) n'est plus un bouton.
        let pastille = configuration.label
            .font(TypoReglages.bouton).foregroundStyle(couleur)
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, nu ? 0 : 14).padding(.vertical, nu ? 0 : 7)
        return Group {
            switch style {
            case .doux:
                pastille.background {
                    Capsule().fill(j.carte)
                        .shadow(color: grande.couleur, radius: grande.rayon, x: 0, y: grande.y)
                        .shadow(color: fine.couleur, radius: fine.rayon, x: 0, y: fine.y)
                }
            case .plein: pastille.background(Capsule().fill(j.accent))
            case .lien, .discret: pastille
            }
        }
        .opacity(!actif ? 0.45 : (configuration.isPressed ? 0.75 : 1))
        .contentShape(Capsule())
    }
}

// MARK: Puces

/// Une puce de choix : le rail ; la CHOISIE inverse (le texte en fond, le fond en texte) ; « barrée » = écartée, en discret.
struct PuceReglage: View {
    @Environment(\.jetonsReglages) private var j
    @Environment(\.isEnabled) private var actif
    let titre: String
    var choisie = false
    var barree = false
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            Text(verbatim: titre).font(TypoReglages.puce)
                .strikethrough(barree)
                .foregroundStyle(choisie ? j.fond : (barree ? j.discret : j.texte))
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(Capsule().fill(choisie ? j.texte : j.rail))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(actif || choisie ? 1 : 0.55)
        .accessibilityAddTraits(choisie ? [.isButton, .isSelected] : .isButton)
    }
}

/// Une rangée de puces qui passent à la ligne.
struct PucesReglage<Contenu: View>: View {
    @ViewBuilder var contenu: () -> Contenu
    var body: some View { FlowReglage(espacement: 6) { contenu() } }
}

/// Le retour à la ligne des puces (`flex-wrap`), sans état : un `Layout`.
struct FlowReglage: Layout {
    var espacement: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        rangs(proposal.width ?? .infinity, subviews).taille
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = rangs(bounds.width, subviews)
        for (i, p) in r.positions.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func rangs(_ largeur: CGFloat, _ subviews: Subviews) -> (taille: CGSize, positions: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, hauteurRang: CGFloat = 0, maxX: CGFloat = 0
        var positions: [CGPoint] = []
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x > 0, x + t.width > largeur { x = 0; y += hauteurRang + espacement; hauteurRang = 0 }
            positions.append(CGPoint(x: x, y: y))
            x += t.width + espacement; hauteurRang = max(hauteurRang, t.height); maxX = max(maxX, x - espacement)
        }
        return (CGSize(width: maxX, height: y + hauteurRang), positions)
    }
}

// MARK: Onglets en pilule

/// « Page 1 | Page 2 | Hors du mur (2) » : le rail en pilule, 3 pt de marge, l'onglet choisi sur la carte avec son ombre.
public struct OngletsReglage<ID: Hashable>: View {
    @Environment(\.jetonsReglages) private var j
    let options: [(id: ID, titre: String)]
    @Binding var choix: ID

    public init(options: [(id: ID, titre: String)], choix: Binding<ID>) { self.options = options; _choix = choix }

    public var body: some View {
        let (grande, fine) = (j.ombres[0], j.ombres[1])
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.id == choix
                Button { choix = o.id } label: {
                    Text(verbatim: o.titre).font(TypoReglages.nom).foregroundStyle(on ? j.texte : j.muet)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .background {
                            if on {
                                Capsule().fill(j.carte)
                                    .shadow(color: grande.couleur, radius: grande.rayon, x: 0, y: grande.y)
                                    .shadow(color: fine.couleur, radius: fine.rayon, x: 0, y: fine.y)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3)
        .background(Capsule().fill(j.rail))
        .animationMouvement(.petit, value: choix)
    }
}

// MARK: Flèche

/// Une flèche de déplacement : 32 × 30, 10 pt d'arrondi, sur le rail.
struct FlecheReglage: View {
    @Environment(\.jetonsReglages) private var j
    @Environment(\.isEnabled) private var actif
    let glyphe: String
    let aide: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: glyphe).font(Typo.inter(14)).foregroundStyle(j.muet)
                .frame(width: 32, height: 30)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(j.rail))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(actif ? 1 : 0.45)
        .help(aide)
        .accessibilityLabel(Text(verbatim: aide))
    }
}

// MARK: Libellé de champ

/// `.champ` de la planche : un petit libellé en 600 muet, puis le contrôle, 6 pt dessous.
struct ChampEtiquete<Contenu: View>: View {
    @Environment(\.jetonsReglages) private var j
    let libelle: String
    @ViewBuilder var contenu: () -> Contenu

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: libelle).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            contenu()
        }
    }
}

// MARK: Champ, champ secret, curseur, menu (les quatre de plus)

/// Un champ de texte : sur le rail, 10 pt d'arrondi, sans bordure ; au clavier, le contour est d'accent (ce qui est choisi).
public struct ChampReglage: View {
    @Environment(\.jetonsReglages) private var j
    @FocusState private var enFocus: Bool
    let indication: String
    @Binding var texte: String
    var chasseFixe = false
    var alignementDroite = false
    var largeur: CGFloat? = nil
    var validation: () -> Void = {}

    public init(indication: String, texte: Binding<String>, chasseFixe: Bool = false, alignementDroite: Bool = false,
                 largeur: CGFloat? = nil, validation: @escaping () -> Void = {}) {
        self.indication = indication; _texte = texte; self.chasseFixe = chasseFixe
        self.alignementDroite = alignementDroite; self.largeur = largeur; self.validation = validation
    }

    public var body: some View {
        TextField("", text: $texte, prompt: Text(verbatim: indication).foregroundStyle(j.discret))
            .textFieldStyle(.plain)
            .font(chasseFixe ? Typo.inter(12.5, chiffresAlignes: true) : TypoReglages.corps)
            .multilineTextAlignment(alignementDroite ? .trailing : .leading)
            .foregroundStyle(j.texte)
            .focused($enFocus).onSubmit(validation)
            .modifier(HabillageChamp(enFocus: enFocus, largeur: largeur))
    }
}

/// Un champ MASQUÉ : il ne montre jamais la valeur (ni celle du trousseau, ni celle qu'on vient de taper).
public struct ChampSecretReglage: View {
    @Environment(\.jetonsReglages) private var j
    @FocusState private var enFocus: Bool
    let indication: String
    @Binding var texte: String
    var largeur: CGFloat? = nil
    /// Le champ prend le focus chaque fois que ce compte monte.
    var rappels = 0
    var validation: () -> Void = {}

    public init(indication: String, texte: Binding<String>, largeur: CGFloat? = nil, rappels: Int = 0, validation: @escaping () -> Void = {}) {
        self.indication = indication; _texte = texte; self.largeur = largeur; self.rappels = rappels; self.validation = validation
    }

    public var body: some View {
        SecureField("", text: $texte, prompt: Text(verbatim: indication).foregroundStyle(j.discret))
            .textFieldStyle(.plain).font(TypoReglages.corps).foregroundStyle(j.texte)
            .focused($enFocus).onSubmit(validation)
            .onChange(of: rappels) { avant, apres in if apres > avant { enFocus = true } }
            .modifier(HabillageChamp(enFocus: enFocus, largeur: largeur))
    }
}

private struct HabillageChamp: ViewModifier {
    @Environment(\.jetonsReglages) private var j
    let enFocus: Bool
    let largeur: CGFloat?

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12).padding(.vertical, 7)
            .frame(width: largeur).frame(maxWidth: largeur == nil ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(j.rail))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(enFocus ? j.accent : .clear, lineWidth: 1.5))
    }
}

/// Un curseur : un rail de 4 pt, la part choisie en accent, un rond de 16 sur la carte avec son ombre.
struct CurseurReglage: View {
    @Environment(\.jetonsReglages) private var j
    @Binding var valeur: Double
    var plage: ClosedRange<Double> = 0...1
    var libelle: String

    var body: some View {
        GeometryReader { g in
            let fraction = (valeur - plage.lowerBound) / (plage.upperBound - plage.lowerBound)
            let x = max(0, min(1, fraction)) * (g.size.width - 16)
            let (grande, fine) = (j.ombres[0], j.ombres[1])
            ZStack(alignment: .leading) {
                Capsule().fill(j.rail).frame(height: 4)
                // La partie remplie est dans l'encre du texte, comme une puce choisie : le terracotta reste aux sélections et à
                // l'action de la page (D-R3).
                Capsule().fill(j.texte).frame(width: x + 8, height: 4)
                // Le pouce : la carte et l'ombre de la planche, plus un anneau d'encre très léger. Sans lui, en sombre, un pouce
                // couleur de carte posé sur une carte disparaissait (capture de Thèmes du 23/11).
                Circle().fill(j.carte)
                    .overlay(Circle().strokeBorder(j.texte.opacity(0.22), lineWidth: 1))
                    .frame(width: 16, height: 16)
                    .shadow(color: grande.couleur, radius: grande.rayon, x: 0, y: grande.y)
                    .shadow(color: fine.couleur, radius: fine.rayon, x: 0, y: fine.y)
                    .offset(x: x)
            }
            .frame(height: 16).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let t = max(0, min(1, (v.location.x - 8) / max(1, g.size.width - 16)))
                valeur = plage.lowerBound + t * (plage.upperBound - plage.lowerBound)
            })
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: libelle))
        .accessibilityValue(L("\(Int(((valeur - plage.lowerBound) / (plage.upperBound - plage.lowerBound) * 100).rounded())) pour cent"))
        .accessibilityAdjustableAction { sens in
            let pas = (plage.upperBound - plage.lowerBound) / 10
            switch sens {
            case .increment: valeur = min(plage.upperBound, valeur + pas)
            case .decrement: valeur = max(plage.lowerBound, valeur - pas)
            @unknown default: break
            }
        }
    }
}

/// Un menu de choix : une pilule sur le rail qui dit le choix et ouvre la liste du système.
public struct MenuReglage<ID: Hashable>: View {
    @Environment(\.jetonsReglages) private var j
    let options: [(id: ID, titre: String)]
    @Binding var choix: ID
    var libelle: String

    public init(options: [(id: ID, titre: String)], choix: Binding<ID>, libelle: String) {
        self.options = options; _choix = choix; self.libelle = libelle
    }

    public var body: some View {
        let courant = options.first { $0.id == choix }?.titre ?? ""
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                Button(o.titre) { choix = o.id }
            }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: courant).font(TypoReglages.puce).foregroundStyle(j.texte).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(j.muet)
            }
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(Capsule().fill(j.rail))
            .contentShape(Capsule())
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
        .accessibilityLabel(Text(verbatim: libelle))
        .accessibilityValue(Text(verbatim: courant))
    }
}
