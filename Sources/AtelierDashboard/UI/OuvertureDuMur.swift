import AppKit
import SwiftUI

// L'OUVERTURE du mur : l'heure arrive en grand, puis voyage jusqu'à sa place pendant que les cartes montent.
//
// POURQUOI une couche au-dessus des deux scènes (23/12) : l'heure du réveil et celle du mur sont à deux places différentes, dans
// deux arbres différents. En fondu, elle s'efface d'un côté et naît de l'autre. `matchedGeometryEffect` entre deux pages est
// interdit (`docs/regles/animations.md`) : il emporterait les voisins. Chaque scène donne donc le CADRE de son heure
// (`HeureDuMur`), cache la sienne le temps du voyage, et une seule heure (`HeureEnVoyage`) va de l'un à l'autre : position et
// taille dans un seul ressort. Hors de l'ouverture, rien de tout cela n'est monté.

/// Où est l'heure d'une scène, dans le repère du canevas.
struct CadreHeure: Equatable, Sendable {
    var origine: CGPoint
    /// La taille de police telle qu'on la voit (mise à l'échelle comprise).
    var corps: CGFloat
    var encre: Color
}

enum LieuHeure: Hashable {
    case reveil
    case page(DashPage)
}

@MainActor @Observable
final class OuvertureDuMur {
    enum Phase: Equatable {
        /// La fenêtre n'est pas encore à l'écran : le fond du thème, seul.
        case attente
        case reveil
        case voyage
        case finie
    }

    private(set) var phase: Phase = .attente
    /// La page où l'ouverture se pose.
    private(set) var page: DashPage?
    /// L'heure est en vol : les deux scènes cachent la leur.
    private(set) var heureEnVol = false
    private var cadres: [LieuHeure: CadreHeure] = [:]
    @ObservationIgnored private var moniteur: Any?

    /// Tout est en place à ce moment-là, au plus tard (secondes après la fin du réveil).
    static let duree = 1.2
    /// Les pages qui montrent l'heure. Ailleurs, elle s'efface avec le réveil.
    static let pagesAvecHeure: Set<DashPage> = [.dashboard, .murSuite, .ambient]

    init(phase: Phase = .attente) { self.phase = phase }

    var depart: CadreHeure? { cadres[.reveil] }
    var arrivee: CadreHeure? { page.flatMap { cadres[.page($0)] } }

    func noter(_ cadre: CadreHeure, _ lieu: LieuHeure) {
        if phase != .finie, cadres[lieu] != cadre { cadres[lieu] = cadre }
    }

    func cache(_ lieu: LieuHeure) -> Bool {
        guard heureEnVol else { return false }
        return lieu == .reveil || lieu == page.map(LieuHeure.page)
    }

    /// Les éléments de cette page entrent-ils avec l'ouverture ?
    func faitEntrer(_ p: DashPage?) -> Bool { phase == .voyage && p == page }

    // MARK: Le déroulé

    func lever() { if phase == .attente { phase = .reveil } }

    /// Le réveil est fini : l'heure part vers `page`.
    func partir(vers page: DashPage, reduit: Bool) {
        guard phase == .attente || phase == .reveil else { return }
        self.page = page
        heureEnVol = !reduit && depart != nil && Self.pagesAvecHeure.contains(page)
        phase = .voyage
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.duree * Mouvement.ralentiDeBanc))
            self?.finir()
        }
    }

    func poserLHeure() { heureEnVol = false }

    /// Tout se pose, tout de suite.
    func finir() {
        guard phase != .finie else { return }
        phase = .finie
        oublier()
    }

    /// La vue du mur quitte sa fenêtre. Mur déjà là : tout est fini. Sinon l'ouverture se REJOUE au retour : `EcranMural.couvrir`
    /// retire la barre de titre, macOS détache alors la vue un instant, et l'ouverture déclarée finie laissait 24 s d'écran vide,
    /// jusqu'au filet (24/12).
    func quitter(auMur: Bool) {
        guard !auMur else { return finir() }
        phase = .attente
        page = nil
        oublier()
    }

    private func oublier() {
        heureEnVol = false
        cadres = [:]
        if let moniteur { NSEvent.removeMonitor(moniteur) }
        moniteur = nil
    }

    /// Attend que la fenêtre soit VUE : au lancement, la vue apparaît avant que la fenêtre ne soit à l'écran, puis le plein écran
    /// glisse par-dessus. Une animation partie à `onAppear` était finie avant qu'on ne voie quoi que ce soit.
    func attendreLaFenetre(auPlus delai: Double = 2.5) async {
        let limite = Date().addingTimeInterval(delai)
        while !WindowConfigurator.prete(FenetreMurale.fenetre), Date() < limite, phase == .attente {
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
        }
    }

    /// Un clic ou Échap pendant l'ouverture : `passer` pose tout, et le clic suit son cours.
    func ecouterLesGestes(passer: @escaping @MainActor () -> Void) {
        guard moniteur == nil, phase != .finie else { return }
        moniteur = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] e in
            let avale = MainActor.assumeIsolated { () -> Bool in
                guard let self, e.window != nil, e.window === FenetreMurale.fenetre else { return false }
                if e.type == .keyDown {
                    let t = Self.touche(code: e.keyCode, commande: e.modifierFlags.contains(.command))
                    if t.passe { passer() }
                    return t.avalee
                }
                let auReveil = self.phase != .voyage
                if e.type == .scrollWheel, auReveil || (e.scrollingDeltaX == 0 && e.scrollingDeltaY == 0) { return false }
                passer()
                return false
            }
            return avale ? nil : e
        }
    }

    /// Ce que fait une touche pendant l'ouverture. Échap seule la passe : macOS peut mettre le mur devant au lancement alors que
    /// la personne écrit dans une autre app, et sa lettre suivante coupait tout (vu le 24/12). Les autres sont avalées, sinon
    /// macOS sonne ; un raccourci (⌘Q) suit son cours.
    static func touche(code: UInt16, commande: Bool) -> (passe: Bool, avalee: Bool) {
        commande ? (false, false) : (code == 53, true)
    }
}

private struct CleOuverture: EnvironmentKey { static let defaultValue: OuvertureDuMur? = nil }
private struct CleEntreePilotee: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// L'ouverture en cours ; nil hors du mur de l'app (captures, aperçus) : tout est à sa place.
    var ouvertureDuMur: OuvertureDuMur? {
        get { self[CleOuverture.self] }
        set { self[CleOuverture.self] = newValue }
    }
    /// L'ouverture fait monter cette tuile : elle ne joue pas en plus son propre fondu d'arrivée.
    var entreePilotee: Bool {
        get { self[CleEntreePilotee.self] }
        set { self[CleEntreePilotee.self] = newValue }
    }
}

// MARK: - L'heure

/// L'heure d'une scène : la même écriture partout (`Typo.serif`), seule sa taille change. Elle dit où elle est, et se cache
/// pendant que l'heure voyage.
struct HeureDuMur: View {
    let heure: String
    let corps: CGFloat
    let encre: Color
    var depuisZero = false
    var rastre = true
    /// nil : la page du carrousel où elle est.
    var lieu: LieuHeure?
    @Environment(\.ouvertureDuMur) private var ouverture
    @Environment(\.pageDuMur) private var page

    var body: some View {
        let ici = lieu ?? page.map(LieuHeure.page)
        let cachee = ici.map { ouverture?.cache($0) ?? false } ?? false
        ChiffresRuban(heure, police: Typo.serif(corps), depuisZero: depuisZero, rastre: rastre)
            .foregroundStyle(encre)
            .opacity(cachee ? 0 : 1)
            .onGeometryChange(for: CadreHeure.self) { g in
                let vu = g.frame(in: .named("canvas"))
                return CadreHeure(origine: vu.origin, corps: g.size.height > 0 ? corps * vu.height / g.size.height : corps, encre: encre)
            } action: { cadre in
                if let ici { ouverture?.noter(cadre, ici) }
            }
    }
}

/// L'heure qui va du réveil à sa place sur le mur.
struct HeureEnVoyage: View {
    let ouverture: OuvertureDuMur
    let heure: String
    @State private var but: CadreHeure?

    var body: some View {
        if ouverture.heureEnVol, let depart = ouverture.depart {
            let vue = but ?? depart
            let echelle = Double(vue.corps / depart.corps)
            // La police du départ, mise à l'échelle sous le `drawingGroup` : redessinée nette à chaque image, jamais une image étirée.
            CadreALEchelle(echelle: echelle) {
                ChiffresRuban(heure, police: Typo.serif(depart.corps), rastre: false)
                    .foregroundStyle(vue.encre)
                    .scaleEffect(echelle, anchor: .topLeading)
                    .drawingGroup()
            }
            .offset(x: vue.origine.x, y: vue.origine.y)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: ouverture.arrivee, initial: true) { _, arrivee in
                guard let arrivee else { return }
                Mouvement.changer(.voyage, achevement: { if but == ouverture.arrivee { ouverture.poserLHeure() } }) { but = arrivee }
            }
        }
    }
}

// MARK: - Ce qui monte pendant le voyage

/// Une carte (ou le contenu d'une page) qui monte et apparaît avec l'ouverture, à son tour. Hors de l'ouverture : sans effet.
struct EntreeDuMur: ViewModifier {
    static let course: CGFloat = 24
    static let ecart = 0.045
    /// Le départ de la dernière carte, au plus tard : tout est en place à `OuvertureDuMur.duree`, quel que soit leur nombre.
    static let etalement = 0.24
    /// Le réveil libère la place AVANT que la première carte ne monte : ensemble, le texte se lisait à travers la carte (24/12).
    static let degagement = 0.16
    /// Quand l'heure a quitté la place du salut.
    static let apresLHeure = 0.28

    let rang: Int
    var total = 1
    /// Attendre avant de paraître, sans monter : le salut et le jour de l'en-tête, que l'heure survole en arrivant.
    var apres: Double?
    @Environment(\.ouvertureDuMur) private var ouverture
    @Environment(\.pageDuMur) private var page
    @Environment(\.mouvementReduit) private var reduit
    @State private var arrivee = false

    static func delai(rang: Int, total: Int) -> Double {
        degagement + Double(rang) * min(ecart, etalement / Double(max(1, total - 1)))
    }

    func body(content: Content) -> some View {
        let joue = ouverture?.faitEntrer(page) ?? false
        content
            .environment(\.entreePilotee, joue)
            .modifier(Montee(avancement: arrivee ? 1 : 0, course: reduit || apres != nil ? 0 : Self.course, posee: !joue))
            // Posée ICI, au plus près de la carte : le carrousel anime son arrivée dans la même mise à jour, et l'animation la plus
            // proche l'emporte. Sinon toutes les cartes partiraient ensemble, sans leur retard.
            .animationMouvement(.page, value: arrivee, delai: reduit ? 0 : apres ?? Self.delai(rang: rang, total: total))
            // La page d'arrivée n'est déclarée vivante qu'un instant après son montage : l'entrée n'attend pas.
            .transformEnvironment(\.animationsVivantes) { if joue { $0 = true } }
            .onAppear { arrivee = true }
    }
}

/// Le réveil qui s'efface au-dessus du mur déjà monté.
struct SortieDuReveil: ViewModifier {
    let ouverture: OuvertureDuMur
    @Environment(\.mouvementReduit) private var reduit
    @State private var partie = false

    func body(content: Content) -> some View {
        content
            // Il monte en s'effaçant, dans le sens des cartes qui arrivent.
            .modifier(Montee(avancement: partie ? 0 : 1, course: reduit ? 0 : -EntreeDuMur.course, posee: false))
            .allowsHitTesting(!partie)
            .onChange(of: ouverture.phase == .voyage) { _, v in if v { Mouvement.changer(.fonduCourt) { partie = true } } }
    }
}

/// `posee` ignore l'animation en cours : un geste pendant l'ouverture met tout en place dans la même image.
private struct Montee: ViewModifier, @preconcurrency Animatable {
    var avancement: Double
    let course: CGFloat
    let posee: Bool

    var animatableData: Double {
        get { avancement }
        set { avancement = newValue }
    }

    func body(content: Content) -> some View {
        let v = posee ? 1 : avancement
        content.offset(y: (1 - v) * course).opacity(v)
    }
}

// MARK: - La scène de l'ouverture

/// Le réveil, le mur, et l'heure qui va de l'un à l'autre. La racine et le film de l'ouverture montent la même.
struct OuvertureVue<Reveil: View, Mur: View>: View {
    let ouverture: OuvertureDuMur
    let heure: String
    let fond: Color
    let auMur: Bool
    @ViewBuilder let mur: () -> Mur
    @ViewBuilder let reveil: () -> Reveil

    var body: some View {
        ZStack {
            fond
            if auMur { mur() }
            // Le réveil reste au-dessus le temps de s'effacer ; le mur est déjà plein dessous (même fond) : aucun trou.
            if ouverture.phase == .reveil || ouverture.phase == .voyage {
                reveil().modifier(SortieDuReveil(ouverture: ouverture))
            }
            HeureEnVoyage(ouverture: ouverture, heure: heure)
        }
        .environment(\.ouvertureDuMur, ouverture)
    }
}
