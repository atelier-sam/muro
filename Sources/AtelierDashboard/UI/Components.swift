import AppKit
import QuartzCore
import SwiftUI

// Briques réutilisables (identité atelier).

extension View {
    /// La vue, ou rien : un bouton de lecture qui ne partirait pas n'est pas dessiné (V2 §2.4d, une source plugin ne
    /// déclare pas toujours les quatre gestes). Une seule écriture pour les cinq lecteurs du mur.
    @ViewBuilder func seulementSi(_ condition: Bool) -> some View {
        if condition { self }
    }
}

struct CardBG: ViewModifier {
    let p: Palette
    var padding: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(p.surface, in: RoundedRectangle(cornerRadius: Radius.widget))
            .shadow(color: p.ombre.opacity(p.estClair ? 0.06 : 0.35), radius: 16, y: 8)
    }
}

extension View {
    func card(_ p: Palette, padding: CGFloat = 18) -> some View {
        modifier(CardBG(p: p, padding: padding))
    }
    /// Carte qui REMPLIT l'emplacement alloué (pour la grille adaptative).
    func cardFill(_ p: Palette, padding: CGFloat = 16) -> some View {
        modifier(CardFillBG(p: p, padding: padding))
    }
    /// Carte de rail (même fond et même ombre que `card`) qui ne dépasse JAMAIS la place proposée ni `hauteurMax` : sa taille
    /// vient de la proposition, jamais de son contenu, et ce qui dépasse est coupé. Voir `CardBorneBG`.
    func cardBorne(_ p: Palette, padding: CGFloat = 18, hauteurMax: CGFloat) -> some View {
        modifier(CardBorneBG(p: p, padding: padding, hauteurMax: hauteurMax))
    }
    /// Carte de rail ÉTIRÉE (P4b, `PileBande`) : même fond et même ombre que `card`, mais elle REMPLIT la hauteur proposée ;
    /// sans proposition, sa hauteur idéale est celle de son contenu, ou `hauteurIdeale` quand la vue ne peut pas la dire
    /// (la liste des rendez-vous se mesure dans la place qu'on lui donne). Le contenu est aligné en haut, coupé au bord.
    func cardEtiree(_ p: Palette, padding: CGFloat = 18, hauteurIdeale: CGFloat? = nil) -> some View {
        modifier(CardEtireeBG(p: p, padding: padding, hauteurIdeale: hauteurIdeale))
    }
}

struct CardEtireeBG: ViewModifier {
    let p: Palette
    var padding: CGFloat = 18
    var hauteurIdeale: CGFloat?
    @ViewBuilder func body(content: Content) -> some View {
        if let hauteurIdeale {
            Color.clear
                .frame(maxWidth: .infinity, idealHeight: hauteurIdeale, maxHeight: .infinity)
                .overlay(alignment: .topLeading) { content.padding(padding) }
                .clipShape(RoundedRectangle(cornerRadius: Radius.widget))
                .background(p.surface, in: RoundedRectangle(cornerRadius: Radius.widget))
                .shadow(color: p.ombre.opacity(p.estClair ? 0.06 : 0.35), radius: 16, y: 8)
        } else {
            content
                .padding(padding)
                // `minHeight: 0` : sans lui, un contenu plus haut que la place AGRANDIT ce cadre (la coupe le suit), et la carte
                // déborde à moitié vers le haut (15/12 : six services tombés, la carte Services sur « Bonjour »).
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: Radius.widget))
                .background(p.surface, in: RoundedRectangle(cornerRadius: Radius.widget))
                .shadow(color: p.ombre.opacity(p.estClair ? 0.06 : 0.35), radius: 16, y: 8)
        }
    }
}

/// La carte d'un rail dont le contenu grandit avec les données (les rendez-vous). `CardBG` prend la hauteur de son contenu :
/// 7 RDV à venir, et la carte sortait de sa case, puis de l'écran. Ici la carte est un fond SANS contenu (`Color.clear`) qui
/// prend `min(place proposée, hauteurMax)`, et le contenu est posé EN SURIMPRESSION : il ne peut plus agrandir la carte, la
/// coupe (`clipShape`) rattrape ce que la vue n'aurait pas prévu. `hauteurMax` est la hauteur naturelle du contenu (une
/// carte plus haute n'aurait que du vide) : quand la place suffit, la carte est celle d'avant, au point près.
struct CardBorneBG: ViewModifier {
    let p: Palette
    var padding: CGFloat = 18
    let hauteurMax: CGFloat
    func body(content: Content) -> some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: hauteurMax)
            .overlay(alignment: .topLeading) { content.padding(padding) }
            .clipShape(RoundedRectangle(cornerRadius: Radius.widget))
            .background(p.surface, in: RoundedRectangle(cornerRadius: Radius.widget))
            .shadow(color: p.ombre.opacity(p.estClair ? 0.06 : 0.35), radius: 16, y: 8)
    }
}

struct CardFillBG: ViewModifier {
    let p: Palette
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)   // `minHeight: 0` : cf `CardEtireeBG`
            // Filet de sécurité : un contenu trop grand ne DÉBORDE jamais hors de la
            // carte (sinon il mordait sur le header / le reste du dashboard).
            .clipShape(RoundedRectangle(cornerRadius: Radius.widget))
            .background(p.surface, in: RoundedRectangle(cornerRadius: Radius.widget))
            .shadow(color: p.ombre.opacity(p.estClair ? 0.06 : 0.35), radius: 14, y: 6)
    }
}

/// Label de section (ex. « SERVICES » + résumé à droite).
/// `package` depuis P2d (la page Agents, module privé des sessions).
public struct SectionLabel: View {
    let p: Palette
    let title: String
    var trailing: String? = nil
    public init(p: Palette, title: String, trailing: String? = nil) {
        self.p = p; self.title = title; self.trailing = trailing
    }
    public var body: some View {
        HStack {
            Text(title.uppercased())
                .font(Typo.sans(13, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(p.textDim)
            Spacer()
            if let trailing {
                Text(trailing).font(Typo.sans(13)).foregroundStyle(p.accent)
            }
        }
    }
}

/// Pochette : image Spotify réelle si dispo, sinon dégradé. La pochette CROSSFADE
/// au changement de morceau (on garde l'ancienne image jusqu'à ce que la nouvelle
/// soit chargée, puis fondu) — jamais de saut/placeholder vide.
struct CoverArt: View {
    var url: String? = nil
    var corner: CGFloat = 14
    @State private var image: NSImage?
    @State private var shownURL: String?

    /// Les dernières pochettes décodées, partagées par toutes les `CoverArt`. Une bascule paroles ↔ lecteur crée une
    /// NOUVELLE pochette (une par disposition) : sans ce cache elle naissait vide et montrait le dégradé de secours pendant
    /// qu'elle glissait, le temps de relire l'URL (24/11 : « le poster de l'image, ça saute »). Petit (quelques
    /// pochettes de 640 px), vidé par le système sous pression mémoire (NSCache).
    @MainActor static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>(); c.countLimit = 12; return c
    }()

    /// La dernière pochette décodée, toutes vues confondues. Au changement de morceau ET de disposition à la fois, la
    /// nouvelle pochette n'est pas encore en cache : la vue neuve part de celle-ci (celle qui était à l'écran) et passe en
    /// fondu à la nouvelle quand elle arrive, la promesse de l'en-tête (« jamais de placeholder vide »).
    @MainActor static var derniere: (url: String, image: NSImage)?

    init(url: String? = nil, corner: CGFloat = 14) {
        self.url = url
        self.corner = corner
        // Née avec l'image déjà décodée : aucun dégradé, aucun fondu depuis le vide.
        if let url, let deja = CoverArt.cache.object(forKey: url as NSString) {
            _image = State(initialValue: deja); _shownURL = State(initialValue: url)
        } else if url != nil, let d = CoverArt.derniere {
            // `shownURL` reste l'ANCIENNE adresse : `load()` voit qu'elle diffère et va chercher la nouvelle.
            _image = State(initialValue: d.image); _shownURL = State(initialValue: d.url)
        } else {
            _image = State(initialValue: nil); _shownURL = State(initialValue: nil)
        }
    }

    private var gradient: AngularGradient {
        AngularGradient(colors: [
            Color(hex: "E9A24C"), Color(hex: "D1655A"), Color(hex: "9B6DBF"),
            Color(hex: "3F7D6A"), Color(hex: "E9A24C")], center: .init(x: 0.62, y: 0.38))
    }

    /// Aucune pochette à attendre : une case neutre et une note. Le dégradé coloré se lisait comme la pochette d'un
    /// morceau qui n'existe pas (25/12) ; il ne reste que le temps de charger une vraie adresse.
    private var sansAdresse: Bool { (url ?? "").isEmpty }

    var body: some View {
        RoundedRectangle(cornerRadius: corner)
            .fill(sansAdresse && image == nil ? AnyShapeStyle(Color.gray.opacity(0.24)) : AnyShapeStyle(gradient))
            .overlay {
                if sansAdresse && image == nil {
                    GeometryReader { g in
                        Image(systemName: "music.note")
                            .font(.system(size: min(g.size.width, g.size.height) * 0.36, weight: .medium))
                            .foregroundStyle(Color.gray.opacity(0.8))
                            .frame(width: g.size.width, height: g.size.height)
                    }
                    .accessibilityHidden(true)
                }
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                        .clipShape(RoundedRectangle(cornerRadius: corner))
                        .id(shownURL)                 // nouvelle pochette = nouvelle identité
                        .apparition(.fondu)           // → crossfade old↔new
                }
            }
            .animationMouvement(.fondu, value: shownURL)
            .task(id: url) { await load() }
    }

    private func load() async {
        guard let url, let u = URL(string: url) else {
            Mouvement.changer(.fondu) { image = nil; shownURL = nil }; return
        }
        guard url != shownURL else { return }
        if let deja = Self.cache.object(forKey: url as NSString) {
            Self.derniere = (url, deja)
            Mouvement.changer(.fondu) { image = deja; shownURL = url }; return
        }
        guard let (data, _) = try? await URLSession.shared.data(from: u),
              let img = NSImage(data: data) else { return }   // échec → on garde l'ancienne
        Self.cache.setObject(img, forKey: url as NSString)
        Self.derniere = (url, img)
        Mouvement.changer(.fondu) { image = img; shownURL = url }
    }
}

extension ServiceItem.Status {
    func color(_ p: Palette) -> Color {
        switch self { case .ok: return p.moss; case .warn: return p.gold; case .down: return p.accent }
    }
}

// Glow qui RESPIRE autour d'un élément à surveiller (ex. l'incident qui bloque
// l'Ambient) — discret mais voyant, pour attirer l'œil sans clignoter agressivement.
//
// Historique du coût : en `.animation` nu, le halo redessinait toute la fenêtre à chaque image de
// l'écran (14 à 32 % de CPU, 06/11) ; plafonné à 20 i/s par `TimelineView`, il tenait ENCORE ~8 % de
// CPU en continu (sample du 15/11, Spotify en pause, 5 services en panne : ~9 % du fil principal en
// `CA::Transaction::flush`, dont un tiers à ATTENDRE le serveur de fenêtres). Un incident critique
// reste des jours (pictanim-fr, 2,4 j) : ce coût court tout ce temps.
//
// Depuis le 15/11 la respiration est une animation CORE ANIMATION (`HaloRespirant`) : le serveur de
// rendu l'interpole lui-même, l'app ne recalcule plus aucune image ni aucun graphe SwiftUI. La forme
// SwiftUI (`halo(_:s:)`) reste pour les captures (`instantFige`, ImageRenderer ne dessine pas une
// NSView) et pour « Réduire les animations » (halo fixe à mi-respiration, sans coût continu).
struct BreathingGlow: ViewModifier {
    var color: Color
    var active: Bool = true
    /// « Réduire les animations » par la préférence CENTRALE (`Mouvement`), pas par `\.accessibilityReduceMotion` :
    /// injectable (les bancs), observable, la même pour tout le mur.
    @Environment(\.mouvementReduit) private var reduceMotion
    @Environment(\.animationsVivantes) private var vivantes
    @Environment(\.instantFige) private var instantFige

    /// Ancienne cadence de la forme SwiftUI animée (20 i/s) : gardée comme référence de la famille
    /// `Cadence`, la forme animée ne passe plus par une horloge.
    static let intervalle: TimeInterval = Cadence.halo

    /// 0 → 1 → 0, cycle d'environ 3 s (période π s). Les captures en tirent leur instant figé ;
    /// `HaloRespirant.demiPeriode` en dérive la durée de l'animation Core Animation.
    static func souffle(_ t: TimeInterval) -> Double { 0.5 + 0.5 * sin(t * 2.0) }

    @ViewBuilder func body(content: Content) -> some View {
        if !active {
            content
        } else if let instantFige {
            halo(content, s: Self.souffle(instantFige.timeIntervalSinceReferenceDate))
        } else if reduceMotion {
            halo(content, s: 0.5)
        } else {
            // Halo derrière le contenu, contour par-dessus : deux couches, UNE horloge (celle du serveur
            // de rendu). Arrêté quand la page n'est pas regardée (cf `Cadence`).
            content
                .background(HaloRespirant(role: .lueur, couleur: NSColor(color), anime: vivantes))
                .overlay(HaloRespirant(role: .contour, couleur: NSColor(color), anime: vivantes))
        }
    }

    private func halo(_ content: Content, s: Double) -> some View {
        content
            .shadow(color: color.opacity(HaloRespirant.Mesure.opaciteLueur.valeur(s)),
                    radius: HaloRespirant.Mesure.rayonLueur.valeur(s))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.inner)
                    .stroke(color.opacity(HaloRespirant.Mesure.opaciteContour.valeur(s)),
                            lineWidth: HaloRespirant.epaisseurContour)
            )
    }
}

/// Le halo respirant tracé et animé par Core Animation (cf `BreathingGlow`). Une même description
/// (`Mesure`) sert la forme SwiftUI des captures et les bornes des animations : les deux ne peuvent pas
/// diverger.
public struct HaloRespirant: NSViewRepresentable {
    public enum Role { case lueur, contour }

    /// Grandeurs du halo en fonction du souffle `s` (0 = expiré, 1 = inspiré).
    enum Mesure {
        case opaciteLueur, rayonLueur, opaciteContour
        var bornes: (expire: Double, inspire: Double) {
            switch self {
            case .opaciteLueur: return (0.18, 0.60)
            case .rayonLueur: return (6, 22)
            case .opaciteContour: return (0.25, 0.70)
            }
        }
        func valeur(_ s: Double) -> Double { bornes.expire + (bornes.inspire - bornes.expire) * s }
    }

    static let epaisseurContour: CGFloat = 1.5
    /// Une inspiration (0 → 1), puis l'animation revient (`autoreverses`) : cycle complet de π s, celui
    /// de `BreathingGlow.souffle`. La courbe `easeInEaseOut` approche la sinusoïde.
    static let demiPeriode: CFTimeInterval = .pi / 2
    static let cleAnimation = "souffle"

    let role: Role
    let couleur: NSColor
    /// Faux : halo immobile à mi-respiration (page qu'on ne regarde pas), aucune animation en vol.
    let anime: Bool
    let rayonCoin: CGFloat

    public init(role: Role, couleur: NSColor, anime: Bool, rayonCoin: CGFloat = Radius.inner) {
        self.role = role
        self.couleur = couleur
        self.anime = anime
        self.rayonCoin = rayonCoin
    }

    public func makeNSView(context: Context) -> VueHaloRespirant { VueHaloRespirant(role: role) }

    public func updateNSView(_ vue: VueHaloRespirant, context: Context) {
        vue.configurer(couleur: couleur, rayonCoin: rayonCoin, anime: anime)
    }
}

/// La NSView du halo. Elle ne reçoit jamais un clic (`hitTest` → nil) : posée sur la carte d'incident,
/// elle ne doit pas voler le bouton « Copier en prompt IA ».
public final class VueHaloRespirant: NSView {
    let role: HaloRespirant.Role
    /// Couche qui porte l'ombre (lueur) ou le trait (contour).
    let trace = CAShapeLayer()
    /// Lueur : ne la montre qu'AUTOUR de la carte. Sans ce masque, un fond de carte translucide laisserait
    /// voir l'ombre dessous (la forme SwiftUI, elle, projette l'ombre du contenu, jamais dedans).
    private let masqueExterieur = CAShapeLayer()
    private var rayonCoin: CGFloat = 0
    private(set) var anime = false

    init(role: HaloRespirant.Role) {
        self.role = role
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        clipsToBounds = false
        trace.fillColor = nil
        switch role {
        case .lueur:
            trace.shadowOffset = .zero
            masqueExterieur.fillRule = .evenOdd
            trace.mask = masqueExterieur
        case .contour:
            trace.lineWidth = HaloRespirant.epaisseurContour
        }
        layer?.addSublayer(trace)
        poserValeurs(s: 0.5)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configurer(couleur: NSColor, rayonCoin: CGFloat, anime: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let cg = couleur.usingColorSpace(.sRGB)?.cgColor ?? couleur.cgColor
        switch role {
        case .lueur: trace.shadowColor = cg
        case .contour: trace.strokeColor = cg
        }
        if self.rayonCoin != rayonCoin { self.rayonCoin = rayonCoin; needsLayout = true }
        CATransaction.commit()
        basculer(anime: anime)
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let chemin = CGPath(roundedRect: bounds, cornerWidth: rayonCoin, cornerHeight: rayonCoin, transform: nil)
        trace.frame = bounds
        switch role {
        case .lueur:
            trace.shadowPath = chemin
            // Grand cadre (au-delà du plus grand rayon de lueur) moins la carte, en pair-impair.
            let marge = HaloRespirant.Mesure.rayonLueur.bornes.inspire * 3
            let masque = CGMutablePath()
            masque.addRect(bounds.insetBy(dx: -marge, dy: -marge))
            masque.addPath(chemin)
            masqueExterieur.frame = bounds
            masqueExterieur.path = masque
        case .contour:
            // Trait centré sur le bord, comme `RoundedRectangle.stroke` de la forme SwiftUI.
            trace.path = chemin
        }
        CATransaction.commit()
    }

    /// Pose ou retire l'animation. Idempotent : SwiftUI rappelle `updateNSView` à chaque changement
    /// d'état de la carte, l'animation en vol n'est pas relancée (elle sauterait).
    func basculer(anime: Bool) {
        guard anime != self.anime || (anime && trace.animation(forKey: HaloRespirant.cleAnimation) == nil) else { return }
        self.anime = anime
        trace.removeAnimation(forKey: HaloRespirant.cleAnimation)
        poserValeurs(s: 0.5)
        guard anime else { return }
        // La boucle (va-et-vient infini, courbe douce) est construite par le module `Mouvement` : la garde y refuse
        // `repeatCount` partout ailleurs.
        trace.add(Mouvement.boucleCA(animations(), demiPeriode: HaloRespirant.demiPeriode), forKey: HaloRespirant.cleAnimation)
    }

    /// Les animations élémentaires, d'expiré à inspiré.
    func animations() -> [CABasicAnimation] {
        func anim(_ chemin: String, _ m: HaloRespirant.Mesure) -> CABasicAnimation {
            Mouvement.animationCA(chemin: chemin, de: m.bornes.expire, vers: m.bornes.inspire)
        }
        switch role {
        case .lueur: return [anim("shadowOpacity", .opaciteLueur), anim("shadowRadius", .rayonLueur)]
        case .contour: return [anim("opacity", .opaciteContour)]
        }
    }

    /// Valeurs posées hors animation (immobile, ou sous l'animation).
    private func poserValeurs(s: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch role {
        case .lueur:
            trace.shadowOpacity = Float(HaloRespirant.Mesure.opaciteLueur.valeur(s))
            trace.shadowRadius = HaloRespirant.Mesure.rayonLueur.valeur(s)
        case .contour:
            trace.opacity = Float(HaloRespirant.Mesure.opaciteContour.valeur(s))
        }
        CATransaction.commit()
    }
}

extension View {
    /// Halo respirant pour signaler discrètement un élément à regarder.
    func breathingGlow(_ color: Color, active: Bool = true) -> some View {
        modifier(BreathingGlow(color: color, active: active))
    }
}

/// Bouton ‹ › des cartes plein écran paginées (Sessions, Tous les projets, Rendez-vous). Les cartes
/// murales ne défilent JAMAIS (la molette change de page sur le mur) : elles se paginent par ces boutons.
/// Inactif = grisé et sans effet, jamais caché (la barre ne saute pas d'une page à l'autre).
/// `package` depuis P2d : les cartes des sessions (module privé des sessions) se paginent par lui.
public struct BoutonPage: View {
    let p: Palette
    let symbole: String
    let libelle: String
    let actif: Bool
    var taillePictogramme: CGFloat = 20
    var largeur: CGFloat = 56
    var hauteur: CGFloat = 48
    let action: () -> Void

    /// La signature de l'initialiseur membre à membre (qui reste interne : les appelants du cœur ne changent pas).
    public init(p: Palette, symbole: String, libelle: String, actif: Bool, taillePictogramme: CGFloat = 20,
                 largeur: CGFloat = 56, hauteur: CGFloat = 48, action: @escaping () -> Void) {
        self.p = p; self.symbole = symbole; self.libelle = libelle; self.actif = actif
        self.taillePictogramme = taillePictogramme; self.largeur = largeur; self.hauteur = hauteur; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbole).font(.system(size: taillePictogramme, weight: .semibold))
                .foregroundStyle(p.text)
                .frame(width: largeur, height: hauteur)
                .background(p.surface, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!actif)
        .opacity(actif ? 1 : 0.3)
        .accessibilityLabel(libelle)
    }
}
