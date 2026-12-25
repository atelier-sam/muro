import SwiftUI

// MARK: - Le cadre d'une page de la fenêtre des Réglages (PLAN §1.10, D-R1)
//
// `.contenu` de la planche : l'en-tête (titre en Playfair italique, sous-titre, actions à droite), puis le corps, qui défile
// quand il est plus haut que la fenêtre (marges 6 / 32 / 24). Toutes les pages commencent par ce cadre : aucune ne pose elle-même
// un titre, une marge ou un défilement, ce qui garde la même grammaire de page en page.

struct PageReglages<Actions: View, Contenu: View>: View {
    let titre: String
    var sousTitre: String? = nil
    /// `false` pour une page qui tient son propre défilement (la liste des plugins et sa fiche défilent chacune de leur côté).
    var defile = true
    /// L'`id` (posé par `.id(_:)` dans le contenu) de ce qui doit se trouver sous les yeux : la page y défile à l'ouverture et à
    /// chaque changement. Une fiche choisie d'ailleurs (un lien depuis Connexions, une cible de réglage) ne reste pas cachée sous la
    /// pliure de la liste. Sans effet quand l'`id` n'existe pas dans le contenu.
    var ancre: String? = nil
    @ViewBuilder var actions: () -> Actions
    @ViewBuilder var contenu: () -> Contenu

    var body: some View {
        VStack(spacing: 0) {
            // Devant le corps, qui déborde sous lui : ses boutons gardent leurs clics.
            EnteteReglage(titre: titre, sousTitre: sousTitre, actions: actions).zIndex(1)
            if defile {
                DefilementReglages(ancre: ancre) { corps }
            } else {
                corps.frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var corps: some View {
        contenu()
            .padding(.top, 6).padding(.horizontal, 32).padding(.bottom, MargesPageReglages.bas)
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

extension PageReglages where Actions == EmptyView {
    init(titre: String, sousTitre: String? = nil, defile: Bool = true, ancre: String? = nil, @ViewBuilder contenu: @escaping () -> Contenu) {
        self.init(titre: titre, sousTitre: sousTitre, defile: defile, ancre: ancre, actions: { EmptyView() }, contenu: contenu)
    }
}

enum MargesPageReglages {
    /// Sous la page. Une zone qui défile la traverse et s'arrête au bord de la fenêtre, pas avant.
    static let bas: CGFloat = 24
}

/// Un défilement vertical qui amène une ancre sous les yeux. UNE seule logique, pour la page entière comme pour une colonne qui
/// défile seule (la liste des plugins, à côté de sa fiche).
///
/// Une zone qui défile coupe net ce qui dépasse, donc l'ombre des cartes. Elle déborde alors de sa place (le contenu, lui, ne
/// bouge pas), et ce qui passe en haut s'estompe.
struct DefilementReglages<Contenu: View>: View {
    var ancre: String? = nil
    /// Une colonne à côté d'une autre déborde aussi sur les côtés, de l'écart entre deux colonnes.
    var colonne = false
    @ViewBuilder var contenu: () -> Contenu

    private static var haut: CGFloat { 20 }
    private var cotes: CGFloat { colonne ? 18 : 0 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) { contenu() }
                .contentMargins(.top, Self.haut, for: .scrollContent)
                .contentMargins(.bottom, MargesPageReglages.bas, for: .scrollContent)
                .contentMargins(.horizontal, cotes, for: .scrollContent)
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.haut)
                        Color.black
                    }
                }
                .padding(.top, -Self.haut).padding(.bottom, -MargesPageReglages.bas).padding(.horizontal, -cotes)
                // Sans animation (le défilement pose la page où elle doit être, ce n'est pas un mouvement de la fenêtre) et sans
                // ancre : « défiler le MOINS possible pour la rendre visible ». Une ligne déjà visible que l'on touche ne bouge
                // pas, seule une cible cachée sous la pliure fait défiler.
                .task(id: ancre) {
                    guard let ancre else { return }
                    // Au premier passage la page n'a pas encore sa taille : un `scrollTo` immédiat ne trouve pas sa cible et
                    // ne fait rien. On laisse la mise en page se faire (une image), puis on défile.
                    try? await Task.sleep(for: .milliseconds(80))
                    proxy.scrollTo(ancre, anchor: nil)
                }
        }
    }
}

/// Le fond de la fenêtre : la couleur de fond du thème en service, sous le rail et la page.
struct FondReglages: View {
    @Environment(\.jetonsReglages) private var j
    var body: some View { j.fond }
}

/// Une ligne de réglage avec un interrupteur à droite : le geste le plus courant de la fenêtre, posé une seule fois.
public struct LigneInterrupteurReglage: View {
    var premiere = false
    let nom: String
    var sous: String? = nil
    @Binding var estAllume: Bool
    var actif = true

    public init(premiere: Bool = false, nom: String, sous: String? = nil, estAllume: Binding<Bool>, actif: Bool = true) {
        self.premiere = premiere; self.nom = nom; self.sous = sous; _estAllume = estAllume; self.actif = actif
    }

    public var body: some View {
        LigneReglage(premiere: premiere) {
            NomSousReglage(nom: nom, sous: sous)
        } droite: {
            InterrupteurReglage(estAllume: $estAllume, libelle: nom)
        }
        .opacity(actif ? 1 : 0.55).disabled(!actif)
    }
}
