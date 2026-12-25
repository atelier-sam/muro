import SwiftUI
import MonitorEngine

// MARK: - Ce que les écrans de l'ajout ont en commun : retour, pas, pied

/// Retour, les deux pas, le contenu, et le pied d'où part le geste. Échap fait la même chose que « ‹ retour ».
struct CadreAjout<Contenu: View, Pied: View>: View {
    @Environment(\.jetonsReglages) private var j
    let retour: String
    let revenir: () -> Void
    /// Combien de pas sont faits, sur combien ; `nil` : aucun à montrer.
    var pas: (faits: Int, total: Int)? = nil
    @ViewBuilder var contenu: () -> Contenu
    @ViewBuilder var pied: () -> Pied

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    BoutonReglage(titre: "‹ \(retour)", style: .discret, action: revenir)
                        .keyboardShortcut(.cancelAction)
                    Spacer(minLength: 0)
                }
                .monteEnArrivant()
                // La place des barres seulement : elles sont posées au-dessus des écrans (`EnTeteDesPas`), pour rester les mêmes de l'un à l'autre.
                if pas != nil { Color.clear.frame(height: EnTeteDesPas.hauteur) }
                contenu()
            }
            .padding(.horizontal, 32).padding(.top, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: 12) { pied() }
                // La hauteur de la planche ; elle grandit seulement quand le pied doit dire pourquoi son bouton est gris.
                .padding(.horizontal, 32).padding(.vertical, 10)
                .frame(minHeight: 72)
                .overlay(alignment: .top) { Rectangle().fill(j.trait).frame(height: 1) }
                .monteEnArrivant()
        }
    }
}

/// Les barres des pas, à la place que `CadreAjout` leur garde. Un SEUL élément d'un écran à l'autre : il ne s'efface pas entre
/// « Connecter » et « Placer », son segment suivant se remplit.
struct EnTeteDesPas: View {
    @Environment(\.jetonsReglages) private var j
    let faits: Int
    let total: Int

    static let hauteur: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // La hauteur du bouton « retour » de l'écran dessous.
            BoutonReglage(titre: "‹", style: .discret, action: {}).hidden().accessibilityHidden(true)
            HStack(spacing: 6) {
                ForEach(0..<total, id: \.self) { i in
                    Capsule().fill(j.trait)
                        .overlay { Capsule().fill(j.accent).scaleEffect(x: i < faits ? 1 : 0, anchor: .leading) }
                        .frame(maxWidth: .infinity).frame(height: Self.hauteur)
                }
            }
            .animationMouvement(.carte, value: faits, delai: EntreeDuMur.degagement)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: L("Étape \(String(faits)) sur \(String(total))")))
        }
        .padding(.horizontal, 32).padding(.top, 22)
    }
}

/// La phrase grise d'un pied, à gauche des boutons.
struct PhrasePied: View {
    @Environment(\.jetonsReglages) private var j
    let texte: String
    var body: some View {
        Text(verbatim: texte).font(TypoReglages.sous).foregroundStyle(j.muet)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Le titre d'un écran de l'ajout.
struct TitreAjout: View {
    @Environment(\.jetonsReglages) private var j
    let texte: String
    var body: some View {
        Text(verbatim: texte).font(TypoReglages.titreFiche).foregroundStyle(j.texte)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Ce qui n'a pas d'origine à l'écran monte et apparaît ; l'aperçu, lui, voyage et ne passe jamais par ici.
private struct MonteEnArrivant: ViewModifier {
    @State private var la = false

    func body(content: Content) -> some View {
        content.opacity(la ? 1 : 0).offset(y: la ? 0 : Mouvement.decalageRemontee)
            // Ce qui part s'efface d'abord : ensemble, deux textes se lisaient l'un sur l'autre.
            .onAppear { Mouvement.changer(.carte, delai: EntreeDuMur.degagement) { la = true } }
    }
}

extension View {
    func monteEnArrivant() -> some View { modifier(MonteEnArrivant()) }
}
