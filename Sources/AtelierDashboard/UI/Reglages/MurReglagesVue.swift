import AppKit
import SwiftUI
import MonitorEngine

// MARK: - Le mur dans Réglages › Disposition : le MÊME éditeur que le mur (#72, A3)
//
// Remarque de la personne à l'origine : « des cases à cocher où on ne sait pas où la carte va ni la taille ». Il n'y a plus qu'UN
// éditeur : `ArrangerMurVue` (UI/Arranger), celui du mur, posé ici à l'échelle de la page (`ProportionsMur` + `scaleEffect`).
// Les gestes y sont lus dans le repère NOMMÉ de l'arrangeur, sous la mise à l'échelle : aucune coordonnée recalculée à la main.
// Ce qui change d'une surface à l'autre est nommé dans `SurfaceArranger` : ni « Terminé » (la fenêtre se ferme), ni appui long
// (le mode est ouvert d'emblée, le pointeur est précis), Échap n'annule que le geste en cours. La session est À CETTE PAGE (un
// `@State` de `ReglagesWidgetsVue`), jamais celle du mur ; le relais de l'appui long tenu reste au mur (`versCanevas` nil).
//
// L'éditeur montre le RANGEMENT (`disposition`). Ce que les alertes déplaceraient se regarde À PART, dans « Voir une alerte »
// (`ApercuAlerteMurVue`), jamais sous les cartes qu'on déplace.

struct MurReglagesVue: View {
    let p: Palette
    let d: DisplayState
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    let session: SessionArranger
    @State private var gel: GelArrangementReglages

    init(p: Palette, d: DisplayState, modules: [any WidgetModule] = RegistreWidgets.natifs, session: SessionArranger) {
        self.p = p; self.d = d; self.modules = modules; self.session = session
        _gel = State(initialValue: GelArrangementReglages(mur: session.mur))
    }

    var body: some View {
        let canevas = RepereCanevas.mur
        ProportionsMur(zone: canevas, marge: 0) {
            GeometryReader { geo in
                let s = max(0.01, geo.size.width / canevas.width)
                ArrangerMurVue(p: p, d: d, modules: modules, session: session)
                    .frame(width: canevas.width, height: canevas.height)
                    .scaleEffect(s, anchor: .topLeading)
                    .frame(width: canevas.width * s, height: canevas.height * s, alignment: .topLeading)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        // La fenêtre qui porte l'éditeur : son clavier n'écoute qu'elle, et le gel du mur suit qu'elle soit au premier plan.
        .background(HoteFenetreArranger { [session, gel] fenetre in
            session.fenetreHote = fenetre
            gel.suivre(fenetre)
        })
        .onDisappear { gel.arreter() }
    }
}

// MARK: - Le mur par priorité dans Réglages › Disposition : l'arrangeur du mur, à l'échelle de la page

/// `ArrangerRangementVue` (surface Réglages : ni ✓ ni ⚙, la fenêtre se ferme), posé à l'échelle comme `MurReglagesVue`.
struct RangementReglagesVue: View {
    let p: Palette
    let d: DisplayState
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    let mur: ModeleDispositionMur

    var body: some View {
        let canevas = RepereCanevas.mur
        ProportionsMur(zone: canevas, marge: 0) {
            GeometryReader { geo in
                let s = max(0.01, geo.size.width / canevas.width)
                ArrangerRangementVue(p: p, d: d, modules: modules, mur: mur, surface: .reglages, ecran: mur.ecran)
                    .frame(width: canevas.width, height: canevas.height)
                    .scaleEffect(s, anchor: .topLeading)
                    .frame(width: canevas.width * s, height: canevas.height * s, alignment: .topLeading)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - « Voir une alerte » : ce que les alertes déplaceraient, À PART de l'éditeur

/// La VRAIE `GrilleVue` du mur, réduite, inactive : l'affichage (`Alertes.appliquer`) d'une situation FICTIVE (`ScenariosDemo`).
/// Rien ne s'y touche : on ne range pas sur un mur dont une alerte a échangé les cartes.
struct ApercuAlerteMurVue: View {
    @Environment(\.jetonsReglages) private var j
    @Namespace private var ns
    let d: DisplayState
    let placements: [Placement]
    var modules: [any WidgetModule] = RegistreWidgets.natifs

    /// Le rail déborde la grille de 12 pt de chaque côté (le `padding` de `.ecran-mur`).
    static let marge: CGFloat = 12

    var body: some View {
        let g = GeometrieGrille.mur
        ProportionsMur(zone: g.zone, marge: Self.marge) {
            GeometryReader { geo in
                let s = max(0.01, (geo.size.width - 2 * Self.marge) / g.zone.width)
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(j.rail)
                    GrilleVue(p: j.palette, d: d, ns: ns, placements: placements, geometrie: g, modules: modules)
                        .frame(width: g.zone.width, height: g.zone.height, alignment: .topLeading)
                        .scaleEffect(s, anchor: .topLeading)
                        .frame(width: g.zone.width * s, height: g.zone.height * s, alignment: .topLeading)
                        .offset(x: Self.marge, y: Self.marge)
                        // L'aperçu se regarde : un clic ne doit ni ouvrir une carte ni lancer une action.
                        .allowsHitTesting(false)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: L("Aperçu du mur pendant l'alerte")))
    }
}

// MARK: - Les proportions d'un cadre mis à l'échelle

/// Un cadre qui garde la forme de `zone` (plus la marge de chaque côté) à n'importe quelle largeur : la hauteur suit la largeur
/// proposée. Un `aspectRatio` ne dirait pas la même chose quand la marge est fixe.
private struct ProportionsMur: Layout {
    let zone: CGSize
    let marge: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        var largeur = proposal.width ?? (zone.width * 0.5 + 2 * marge)
        if !largeur.isFinite { largeur = zone.width * 0.5 + 2 * marge }
        let hauteur = zone.width > 0 ? max(0, largeur - 2 * marge) * zone.height / zone.width + 2 * marge : 0
        return CGSize(width: largeur, height: hauteur)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for sous in subviews { sous.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

// MARK: - La fenêtre qui porte l'éditeur

/// Dit à qui la demande la fenêtre où la vue est posée (et `nil` quand elle en sort). POURQUOI : le clavier de l'arrangeur
/// écoute UNE fenêtre (un moniteur local voit celles de toute l'app), et celle des Réglages n'est pas publiée.
struct HoteFenetreArranger: NSViewRepresentable {
    let recevoir: @MainActor (NSWindow?) -> Void

    func makeNSView(context: Context) -> Sonde { Sonde(recevoir: recevoir) }
    func updateNSView(_ vue: Sonde, context: Context) { vue.recevoir = recevoir }

    final class Sonde: NSView {
        var recevoir: @MainActor (NSWindow?) -> Void
        init(recevoir: @escaping @MainActor (NSWindow?) -> Void) {
            self.recevoir = recevoir
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            recevoir(window)
        }
    }
}

// MARK: - Le gel du mur pendant qu'on arrange dans les Réglages

/// Le modèle partagé gèle la bascule automatique du mur tant qu'une surface arrange (`ModeleDispositionMur.ouvrirArrangement`).
/// Les Réglages comptent comme une surface ouverte TANT QUE leur fenêtre est au premier plan (fenêtre clé) ET qu'on y a fait un
/// geste depuis moins de `PlanAutoBascule.delaiSansGeste` (M7, revue AVAL #72, `PlanGelReglages`) : on voit sur le mur ce qu'on
/// range sans qu'il parte en Ambient, mais une fenêtre de Réglages oubliée au premier plan sur Disposition ne fige plus le mur.
/// Le prochain geste dans la fenêtre regèle. Toucher le mur (sa fenêtre devient clé) lève le gel.
@MainActor
final class GelArrangementReglages {
    private let mur: ModeleDispositionMur
    private let maintenant: () -> Date
    /// Un gel est posé dans le modèle par CETTE page (un seul, retiré une seule fois).
    private(set) var pose = false
    /// La fenêtre de l'éditeur est-elle au premier plan ?
    private(set) var cle = false
    private weak var fenetre: NSWindow?
    private var jetons: [NSObjectProtocol] = []
    /// Les gestes dans la fenêtre des Réglages (moniteur local, comme celui du mur) et le réveil à l'échéance du silence.
    private let suivi: SuiviGeste

    init(mur: ModeleDispositionMur, maintenant: @escaping () -> Date = { Date() }) {
        self.mur = mur
        self.maintenant = maintenant
        var cible: (() -> NSWindow?)?
        suivi = SuiviGeste(maintenant: maintenant, fenetre: { cible?() })
        cible = { [weak self] in self?.fenetre }
        // Un geste après le silence regèle tout de suite ; pendant le gel, le réveil déjà armé relit le dernier geste.
        suivi.auGeste = { [weak self] in
            guard let self, !self.pose else { return }
            self.evaluer()
        }
    }

    /// La fenêtre qui porte l'éditeur (nil : il n'est plus dans une fenêtre).
    func suivre(_ nouvelle: NSWindow?) {
        oublier()
        fenetre = nouvelle
        guard let nouvelle else { changerCle(false); return }
        let centre = NotificationCenter.default
        let suivis: [(Notification.Name, Bool)] = [(NSWindow.didBecomeKeyNotification, true),
                                                    (NSWindow.didResignKeyNotification, false),
                                                    (NSWindow.willCloseNotification, false)]
        jetons = suivis.map { nom, cle in
            centre.addObserver(forName: nom, object: nouvelle, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changerCle(cle) }
            }
        }
        suivi.demarrer()
        changerCle(nouvelle.isKeyWindow)
    }

    /// La fenêtre devient clé (un geste : on vient de la choisir) ou cesse de l'être.
    func changerCle(_ estCle: Bool) {
        if estCle && !cle { suivi.noter() }
        cle = estCle
        evaluer()
    }

    /// Un geste dans la fenêtre des Réglages (les épreuves l'appellent ; dans l'app, le moniteur de `suivi`).
    func noterGeste() {
        suivi.noter()
        if !pose { evaluer() }
    }

    /// Applique la décision du plan : gel posé et réveil à l'échéance, ou gel levé.
    func evaluer() {
        switch PlanGelReglages.decider(cle: cle, dernierGeste: suivi.dernier, maintenant: maintenant()) {
        case .gele(let echeance):
            poser(true)
            suivi.reveiller(a: echeance) { [weak self] in self?.evaluer() }
        case .libre:
            poser(false)
            suivi.annulerReveil()
        }
    }

    /// Pose ou retire LE gel de cette page : jamais deux, jamais un retrait sans pose (le compteur est partagé).
    func poser(_ actif: Bool) {
        guard actif != pose else { return }
        pose = actif
        if actif { mur.ouvrirArrangement() } else { mur.fermerArrangement() }
    }

    /// La page s'en va : plus d'écoute, le gel est rendu.
    func arreter() {
        oublier()
        suivi.arreter()
        fenetre = nil
        cle = false
        poser(false)
    }

    private func oublier() {
        jetons.forEach { NotificationCenter.default.removeObserver($0) }
        jetons = []
    }
}
