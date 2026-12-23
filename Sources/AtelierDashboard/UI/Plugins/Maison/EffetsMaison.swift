import SwiftUI

// MARK: - Les effets de la page Maison (V1.7) : halo néon, secousse d'un échec, fond de page qui s'éclaire
//
// RÈGLES (exigence : « la qualité des animations et du style est un critère d'acceptation ») :
//  - AUCUNE animation perpétuelle : un halo est STATIQUE, il n'a que son opacité qui suit la luminosité ;
//  - tout mouvement passe par un jeton de `Mouvement` (ici `secousse` et `fond`) ;
//  - le halo se peint sur le GPU : un rectangle flouté (filtre Core Animation, le processeur ne dessine pas le flou) dont
//    seule l'OPACITÉ change. Un flou qui change de rayon à chaque image se refloute ; une opacité, non.
//    Mesuré au banc CPU (`PluginsV17BancTests`, phase 5).
//  - la teinte d'une lampe est la SEULE couleur libre de la page : tout le reste vient des jetons du thème.

// MARK: Halo

/// Le halo néon d'une lampe : sa teinte, floue, derrière la tuile et DÉBORDANT d'elle (le disque intérieur est caché par la
/// tuile, qui est opaque : seul le débord se voit, comme un tube derrière du verre dépoli).
struct HaloNeon: View {
    let teinte: Color
    /// 0 à 1 : `HaloLampe.intensite`.
    let intensite: Double
    var rayonTuile: CGFloat = Radius.widget

    var body: some View {
        RoundedRectangle(cornerRadius: rayonTuile, style: .continuous)
            .fill(teinte)
            .padding(-HaloLampe.debord)
            .blur(radius: HaloLampe.rayonFlou)
            .opacity(intensite)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            // Une scène change la couleur de la lampe : le halo passe à la nouvelle en fondu, sans saut (jeton `fondu`).
            .animationMouvement(.fondu, value: teinte)
    }
}

// MARK: Secousse

/// La secousse d'un échec : la tuile part de six points à gauche et à droite, trois allers-retours qui s'éteignent, UNE
/// fois. Elle lit un COMPTEUR : `animatableData` passe de n à n + 1 et la sinusoïde de `SecousseCourbe` joue entre les deux.
struct SecousseEffet: GeometryEffect {
    var amplitude: CGFloat
    var compteur: CGFloat

    var animatableData: CGFloat {
        get { compteur }
        set { compteur = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let x = SecousseCourbe.decalage(progression: Double(compteur), amplitude: Double(amplitude))
        return ProjectionTransform(CGAffineTransform(translationX: CGFloat(x), y: 0))
    }
}

/// POURQUOI un `@State` local et un `onChange` plutôt qu'un `animationMouvement(.secousse, value: compteur)` : une animation
/// implicite posée ici s'appliquerait à TOUT ce que la tuile change dans la même transaction, donc aussi au retour de la
/// lampe à son niveau d'avant (qui doit être le ressort `carte`, pas une sortie de 0,45 s). La secousse a SA transaction.
private struct SecousseModifier: ViewModifier {
    let compteur: Int
    @Environment(\.mouvementReduit) private var reduit
    @State private var progression: CGFloat = 0

    func body(content: Content) -> some View {
        // Sous « Réduire » la tuile ne bouge pas : la phrase dit l'échec.
        content
            .modifier(SecousseEffet(amplitude: reduit ? 0 : CGFloat(SecousseCourbe.amplitude), compteur: progression))
            .onChange(of: compteur) { ancien, nouveau in
                guard nouveau > ancien else { return }
                Mouvement.changer(.secousse) { progression += CGFloat(nouveau - ancien) }
            }
    }
}

extension View {
    /// La tuile se secoue UNE fois chaque fois que `compteur` augmente.
    func secousse(_ compteur: Int) -> some View { modifier(SecousseModifier(compteur: compteur)) }
}

// MARK: Fond de page

/// Une lampe allumée, vue depuis la page : où elle est (l'ancre de sa tuile), de quelle teinte, à quelle force.
struct LueurPage: Equatable {
    let id: String
    let teinte: TeinteLampe
    let niveau: Int
    let cadre: Anchor<CGRect>
}

/// Les lampes allumées de la page, remontées par leurs cartes jusqu'à la scène qui peint le fond.
struct LueursPageCle: PreferenceKey {
    static var defaultValue: [LueurPage] { [] }
    static func reduce(value: inout [LueurPage], nextValue: () -> [LueurPage]) { value.append(contentsOf: nextValue()) }
}

/// Le fond de la page éclairé par les lampes allumées : un dégradé radial par lampe, centré sur sa tuile, STATIQUE. Il
/// s'allume et s'éteint en fondu lent (le jeton `fond`) quand les lampes changent ; jamais de boucle.
struct FondLueurs: View {
    let lueurs: [LueurPage]
    let claire: Bool
    /// 0 à 1 : la part de l'éclat montrée. 1 sur le mur ; les planches de film le fixent à l'instant du fondu `fond` qu'elles
    /// veulent montrer (l'animation elle-même est celle de SwiftUI, jamais rejouée ici).
    var avancement: Double = 1

    /// Les plus fortes d'abord, bornées : vingt-quatre lampes ne font pas vingt-quatre dégradés.
    private var retenues: [LueurPage] {
        Array(lueurs.filter { $0.niveau > 0 }.sorted { $0.niveau == $1.niveau ? $0.id < $1.id : $0.niveau > $1.niveau }
            .prefix(FondMaisonPlan.maxLueurs))
    }

    /// Ce qui fait changer le fond (les ancres ne se comparent pas : on compare l'allumage ET la couleur, sans quoi une scène qui
    /// change la couleur d'une lampe au même niveau changerait le fond d'un coup).
    private var signature: [String] {
        retenues.map { "\($0.id):\($0.niveau):\(Int($0.teinte.rouge * 255)),\(Int($0.teinte.vert * 255)),\(Int($0.teinte.bleu * 255))" }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(retenues, id: \.id) { l in
                    let r = geo[l.cadre]
                    let t = Color(.sRGB, red: l.teinte.rouge, green: l.teinte.vert, blue: l.teinte.bleu, opacity: 1)
                    RadialGradient(colors: [t.opacity(FondMaisonPlan.opacite(niveau: l.niveau, claire: claire) * avancement), t.opacity(0)],
                                   center: UnitPoint(x: r.midX / max(geo.size.width, 1), y: r.midY / max(geo.size.height, 1)),
                                   startRadius: 0, endRadius: FondMaisonPlan.rayon)
                        .apparition(.fondu)
                }
            }
            .animationMouvement(.fond, value: signature)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
