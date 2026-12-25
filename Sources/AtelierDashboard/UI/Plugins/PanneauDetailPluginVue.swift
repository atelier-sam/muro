import AppKit
import SwiftUI
import MonitorEngine

// MARK: - Le panneau de détail d'une place ou d'une ligne, VIVANT (17/12)
//
// La logique est pure (`Model/Plugins/PanneauDetailPlugin.swift` : qui est ouvert, ce qu'il montre, où il se pose) ; ce
// fichier la branche sur le doigt, le clavier et la souris, et dessine le panneau dans la charte (surface, filet, ombre
// légère, texte du plugin en `Text(verbatim:)`).
//
// Le MOUVEMENT : ouvrir et fermer sont des GESTES (`Mouvement.changer(.petit)`, règle 1) ; le panneau grandit depuis le point
// le plus proche de l'élément (`.apparition(.echelle)` ancrée là), jamais depuis le centre. Un panneau que la DONNÉE ferme
// (l'élément a quitté la réponse) passe par sa porte, `.porte(.pluginDetailPanneau, value:)` (règle 2, registre
// `SurfacesAnimees`). Un glissé horizontal (qui peut devenir le retour qui ferme la carte) le retire SEC : la carte qui se
// ferme est photographiée par le morph, et un panneau à demi effacé y resterait figé.

/// Les cadres des éléments touchables, remontés jusqu'à la carte (qui pose le panneau dans SON repère). Des ancres, pas des
/// mesures écrites dans un état : rien n'est réécrit à chaque mise en page.
struct CadresTouchablesCle: PreferenceKey {
    static let defaultValue: [ElementTouche: Anchor<CGRect>] = [:]
    static func reduce(value: inout [ElementTouche: Anchor<CGRect>], nextValue: () -> [ElementTouche: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, nouveau in nouveau }
    }
}

/// Le panneau d'UNE carte : sa machine (`EtatPanneauDetail`), et l'écoute des gestes de la personne tant qu'il est ouvert.
/// Une classe observable tenue par la carte (`@State`) : l'écoute (un moniteur d'événements d'AppKit) la tient faiblement,
/// jamais une copie de la vue.
@MainActor @Observable
final class ModelePanneauDetail {
    private(set) var etat: EtatPanneauDetail
    @ObservationIgnored private var jeton: Any?

    /// `ouvert` : le panneau de départ, que seuls les tests et les captures fournissent.
    init(ouvert: ElementTouche? = nil) {
        etat = EtatPanneauDetail(ouvert: ouvert)
    }

    var ouvert: ElementTouche? { etat.ouvert }

    /// Le toucher d'un élément touchable (panneau fermé : ouvert, l'écoute a déjà pris le clic, `geste(.clic)`).
    func toucher(_ e: ElementTouche) {
        attente?.cancel()
        Mouvement.changer(.petit) { etat.toucher(e) }
        armer()
    }

    // MARK: Le survol (une barre, 17/12)

    /// Avant d'ouvrir au survol : une souris qui traverse le pied ne fait pas surgir de panneau à chaque barre.
    static let delaiSurvol: Duration = .milliseconds(150)
    /// Avant de fermer quand la souris sort : le temps d'atteindre la barre voisine, sans fermer entre les deux.
    static let delaiSortie: Duration = .milliseconds(120)
    @ObservationIgnored private var attente: Task<Void, Never>?

    /// La souris entre sur un élément qui se survole. Panneau déjà ouvert par le survol : il GLISSE vers lui tout de suite
    /// (une seule spring, `Mouvement.changer(.petit)` : le cadre du panneau change, le panneau ne se referme pas). Fermé : il
    /// s'ouvre après `delaiSurvol`, si la souris y est encore.
    func survolEntre(_ e: ElementTouche) {
        attente?.cancel()
        if etat.ouvert != nil {
            guard etat.parSurvol else { return }
            Mouvement.changer(.petit) { etat.survoler(e) }
            return
        }
        attente = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.delaiSurvol)
            guard !Task.isCancelled, let self else { return }
            Mouvement.changer(.petit) { self.etat.survoler(e) }
            self.armer()
        }
    }

    /// La souris sort d'un élément : le panneau qu'elle avait ouvert sur lui se ferme après `delaiSortie`, sauf si elle est
    /// entrée sur une voisine entre-temps (qui a pris le panneau, `quitterSurvol` ne fait alors rien).
    func survolSort(_ e: ElementTouche) {
        attente?.cancel()
        attente = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.delaiSortie)
            guard !Task.isCancelled, let self else { return }
            Mouvement.changer(.petit) { self.etat.quitterSurvol(e) }
            if self.etat.ouvert == nil { self.desarmer() }
        }
    }

    /// Un geste de la personne : rend `true` s'il est consommé (voir `EtatPanneauDetail.geste`).
    func geste(_ g: GestePanneau) -> Bool {
        guard etat.ouvert != nil else { return false }
        attente?.cancel()
        var consomme = false
        if g == .defilement {
            Mouvement.sec(raison: "un glissé peut devenir le retour qui ferme la carte : le morph la photographie, le panneau ne doit pas y être à demi effacé") {
                consomme = etat.geste(g)
            }
        } else {
            Mouvement.changer(.petit) { consomme = etat.geste(g) }
        }
        desarmer()
        return consomme
    }

    /// La carte du moment (ou `nil` : plus de carte montrée). Pas d'animation ici : la vue a déjà retiré le panneau dont
    /// l'élément n'existe plus (le contenu ne se résout plus), sous sa porte.
    func suivre(_ carte: CartePlugin?) {
        etat.suivre(carte)
        if etat.ouvert == nil { desarmer() }
    }

    /// L'écoute des gestes, posée À L'OUVERTURE seulement : panneau fermé, Échap, ⌘← et les clics vont où ils allaient. Le
    /// moniteur le plus récent passe le PREMIER (mesuré, 17/12) : il voit ⌘← et le bouton « précédent » avant le carrousel.
    func armer() {
        guard jeton == nil, etat.ouvert != nil else { return }
        jeton = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        ) { [weak self] e in
            // Rendre un Bool (Sendable) et non l'événement : `NSEvent` n'est pas Sendable.
            let consomme = MainActor.assumeIsolated { self?.traiter(e) ?? false }
            return consomme ? nil : e
        }
    }

    func desarmer() {
        if let j = jeton { NSEvent.removeMonitor(j); jeton = nil }
    }

    /// Le tri d'un événement : `true` = pris par le panneau.
    private func traiter(_ e: NSEvent) -> Bool {
        // Un événement d'une AUTRE fenêtre (Réglages, popover) n'est pas pour la carte du mur.
        if let w = e.window, let mur = FenetreMurale.fenetre, w !== mur { return false }
        // Un doigt posé sur la liste qui défile commence un glissé : le panneau reste ouvert.
        if e.type == .leftMouseDown, RepereZonePanneau.contient(e) { return false }
        // Chaque champ n'est lu que sur l'événement qui le porte : `keyCode` d'une molette ou d'un clic lève une exception
        // d'AppKit, et l'événement était perdu (23/12 : ni défilement, ni fermeture au clic).
        let bouton = switch e.type { case .leftMouseDown, .rightMouseDown, .otherMouseDown: e.buttonNumber; default: 0 }
        guard let g = Self.geste(type: e.type, keyCode: e.type == .keyDown ? e.keyCode : 0, modificateurs: e.modifierFlags,
                                 bouton: bouton,
                                 dx: e.type == .scrollWheel ? e.scrollingDeltaX : 0,
                                 dy: e.type == .scrollWheel ? e.scrollingDeltaY : 0) else { return false }
        return geste(g)
    }

    /// Ce qu'un événement est pour le panneau (pur, testé avec des valeurs fabriquées) : Échap, ⌘←, bouton « précédent » ou
    /// « suivant » de la souris (le carrousel en fait un retour quand une carte est ouverte), un clic, un glissé HORIZONTAL.
    /// Une autre touche, un défilement vertical : rien (`nil`).
    static func geste(type: NSEvent.EventType, keyCode: UInt16, modificateurs: NSEvent.ModifierFlags, bouton: Int,
                      dx: CGFloat, dy: CGFloat) -> GestePanneau? {
        switch type {
        case .keyDown:
            if keyCode == 53 { return .echap }
            if keyCode == 123, modificateurs.contains(.command) { return .retour }
            return nil
        case .leftMouseDown, .rightMouseDown:
            return .clic
        case .otherMouseDown:
            return bouton == 3 || bouton == 4 ? .retour : .clic
        case .scrollWheel:
            return abs(dx) > abs(dy) ? .defilement : nil
        default:
            return nil
        }
    }
}

/// Le cadre, dans la fenêtre, de la zone qui défile du panneau ouvert. Une vue d'AppKit : elle seule convertit son cadre à
/// travers la mise à l'échelle du mur, dans le repère des événements que l'écoute reçoit.
struct RepereZonePanneau: NSViewRepresentable {
    final class Vue: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// TOUTES les zones vivantes, tenues faiblement : une seule référence pointait vers une copie déjà partie dès que la vue
    /// était montée deux fois (le mur garde plusieurs pages et se photographie), et le glissé refermait la liste.
    @MainActor private static let vues = NSHashTable<Vue>.weakObjects()

    func makeNSView(context: Context) -> Vue {
        let v = Vue()
        Self.vues.add(v)
        return v
    }

    func updateNSView(_ v: Vue, context: Context) {}

    @MainActor static func contient(_ e: NSEvent) -> Bool {
        contient(e.locationInWindow, fenetre: e.window)
    }

    /// `fenetre` nil : AppKit donne alors le point à l'écran, et non dans une fenêtre.
    @MainActor static func contient(_ point: NSPoint, fenetre: NSWindow?) -> Bool {
        vues.allObjects.contains { v in
            guard let sienne = v.window, fenetre == nil || fenetre === sienne else { return false }
            let ici = fenetre == nil ? sienne.convertPoint(fromScreen: point) : point
            return v.convert(v.bounds, to: nil).contains(ici)
        }
    }
}

/// L'état pressé d'un élément touchable : discret (un léger retrait, un peu moins d'encre), sous le jeton `fonduCourt`.
struct StylePressionDiscrete: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animationMouvement(.fonduCourt, value: configuration.isPressed)
    }
}

extension View {
    /// Rend un élément de carte TOUCHABLE quand il a un chemin (`e` : il porte un détail) et un toucher : un bouton à l'état
    /// pressé discret, dont le cadre remonte à la carte (`CadresTouchablesCle`) pour y ancrer le panneau. Sans chemin, la vue
    /// telle quelle (un élément sans détail ne promet rien au doigt).
    /// `debord` : ce que la cible gagne en haut et en bas (une ligne de 27 pt se touche sur 44 : 8,5), sans rien déplacer de
    /// la mise en page (la forme touchable est posée sur la vue agrandie, puis le retrait négatif rend son cadre d'origine).
    @ViewBuilder
    func touchable(_ e: ElementTouche?, libelle: String, debord: CGFloat = 0,
                   toucher: ((ElementTouche) -> Void)?) -> some View {
        if let e, let toucher {
            Button { toucher(e) } label: {
                self.padding(.vertical, debord).contentShape(Rectangle()).padding(.vertical, -debord)
            }
                .buttonStyle(StylePressionDiscrete())
                .accessibilityLabel(Text(verbatim: libelle))
                .accessibilityHint(Text(L("Montre le détail")))
                .anchorPreference(key: CadresTouchablesCle.self, value: .bounds) { [e: $0] }
        } else {
            self
        }
    }
}

/// Le panneau lui-même : le titre de l'élément et son état (mot et symbole, comme la case), un filet, puis les paires en
/// deux colonnes alignées (libellé à gauche, en retrait ; valeur à droite, sur deux lignes au plus).
struct PanneauDetailPluginVue: View {
    let p: Palette
    let contenu: ContenuPanneau

    private typealias Plan = PanneauDetailPlugin

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: contenu.titre).font(Typo.sans(17, weight: .semibold)).foregroundStyle(p.text).lineLimit(1)
                    .texteQuiChange(contenu.titre)
                Spacer(minLength: 6)
                if let mot = contenu.mot {
                    HStack(spacing: 4) {
                        if let s = contenu.symbole {
                            Image(systemName: s).font(.system(size: 12, weight: .semibold)).remplacementSymbole()
                        }
                        Text(verbatim: mot).font(Typo.sans(PlanCarteDetailPlugin.policeMin, weight: .medium)).lineLimit(1)
                            .texteQuiChange(mot)
                    }
                    .foregroundStyle(contenu.chaud ? p.accent : p.textDim)
                    .fixedSize()
                }
            }
            .frame(height: Plan.hauteurEntete, alignment: .leading)
            Rectangle().fill(p.trait).frame(height: 1).padding(.vertical, (Plan.hauteurFilet - 1) / 2)
            // Plus haut que `hauteurMax` (une file de quarante lignes cachées) : le corps DÉFILE dans le panneau, l'en-tête reste.
            if Plan.hauteur(contenu) > Plan.hauteurMax {
                // `DragScroll`, comme partout sur le mur mis à l'échelle : la molette ET le doigt (23/12 : avec un `ScrollView`, la
                // liste des tâches en attente ne descendait pas).
                DragScroll { corps }.background(RepereZonePanneau())
            } else {
                corps
            }
        }
        .padding(Plan.marge)
        .frame(width: Plan.largeur, height: Plan.hauteurAffichee(contenu), alignment: .topLeading)
        .background(p.surface, in: RoundedRectangle(cornerRadius: Plan.rayon, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Plan.rayon, style: .continuous).stroke(p.trait, lineWidth: 1))
        .shadow(color: p.ombre.opacity(p.estClair ? 0.14 : 0.5), radius: 18, y: 8)
        .accessibilityElement(children: .combine)
    }

    private var corps: some View {
        VStack(alignment: .leading, spacing: Plan.ecartLignes) {
            // Une paire se reconnaît à son libellé (et son rang d'occurrence) : une valeur qui change se fond sur place.
            ForEach(IdentiteCarte.identifier(contenu.details, cle: { _ in nil }, titre: \.libelle)) { item in
                paire(item.element)
            }
            // Les blocs de ce que la carte cache, sous leur texte (et son rang d'occurrence) : une ligne qui monte dans la file
            // glisse, une qui part s'en va, comme sur la carte.
            ForEach(IdentiteCarte.identifier(contenu.blocs, cle: { _ in nil }, titre: \.nom)) { item in bloc(item.element) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func bloc(_ b: BlocPanneau) -> some View {
        switch b {
        case .texte(let t):
            Text(verbatim: t).font(Typo.sans(PlanCarteDetailPlugin.policeTexte)).foregroundStyle(p.text)
                .lineLimit(Plan.lignesTexte(t)).fixedSize(horizontal: false, vertical: true)
                .frame(height: Plan.hauteurBloc(b), alignment: .topLeading)
        case .intertitre(let t):
            Text(verbatim: t).font(Typo.sans(PlanCarteDetailPlugin.policeMin, weight: .semibold)).foregroundStyle(p.textDim)
                .lineLimit(1).frame(height: Plan.hauteurIntertitre, alignment: .bottomLeading)
        case .ligne(let rang, let titre, let precision, let duree):
            HStack(spacing: 8) {
                Text(verbatim: rang.map(String.init) ?? "").font(Typo.sans(PlanCarteDetailPlugin.policeMin, weight: .medium))
                    .monospacedDigit().foregroundStyle(p.textDim).frame(width: 30, alignment: .leading)
                (Text(verbatim: titre).foregroundStyle(p.text)
                 + Text(verbatim: precision.map { " · " + $0 } ?? "").foregroundStyle(p.textDim))
                    .font(Typo.sans(PlanCarteDetailPlugin.policeTexte)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                if let d = duree {
                    Text(verbatim: d).font(Typo.sans(PlanCarteDetailPlugin.policeMin, weight: .medium)).monospacedDigit()
                        .foregroundStyle(p.textDim).fixedSize()
                }
            }
            .frame(height: Plan.hauteurLigneBloc)
        case .reste(let t):
            Text(verbatim: t).font(Typo.sans(PlanCarteDetailPlugin.policeMin)).foregroundStyle(p.textDim).lineLimit(1)
                .frame(height: Plan.hauteurLigneBloc, alignment: .leading)
        }
    }

    private func paire(_ d: DetailCarte) -> some View {
        let lignes = Plan.lignes(d.valeur)
        return HStack(alignment: .firstTextBaseline, spacing: Plan.ecartColonnes) {
            Text(verbatim: d.libelle).font(Typo.sans(PlanCarteDetailPlugin.policeMin)).foregroundStyle(p.textDim).lineLimit(1)
                .frame(width: Plan.largeurLibelle, alignment: .leading)
            Text(verbatim: d.valeur).font(Typo.sans(PlanCarteDetailPlugin.policeTexte, weight: .medium)).foregroundStyle(p.text)
                .lineLimit(lignes).fixedSize(horizontal: false, vertical: true)
                .frame(width: Plan.largeurValeur, alignment: .leading)
                .chiffreAnime(d.valeur)
        }
        .frame(height: CGFloat(lignes) * Plan.hauteurLigne, alignment: .topLeading)
    }
}

/// Le calque du panneau sur la carte : lit les cadres des éléments, pose le panneau de l'élément ouvert (`poser`), le fait
/// grandir depuis lui. La PORTE est ici, au-dessus du `if` qui monte le panneau : un panneau que la donnée retire (l'élément
/// a quitté la réponse) part sous le jeton du registre.
struct CalquePanneauDetail: View {
    let p: Palette
    let ouvert: ElementTouche?
    let contenu: ContenuPanneau?
    let cadres: [ElementTouche: Anchor<CGRect>]
    /// Un clic à côté du panneau ouvert (17/12) : le ferme.
    var fermer: () -> Void = {}

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if let ouvert, let contenu, let ancre = ElementSynthetique.cadre(de: ouvert, dans: cadres) {
                    // POURQUOI un fond qui reçoit le clic, en plus de l'écoute d'AppKit (`ModelePanneauDetail.armer`) : la
                    // fenêtre du mur se déplace par son fond (`isMovableByWindowBackground`). Un clic sur une zone VIDE est
                    // pris par macOS comme le début d'un déplacement et n'atteint jamais l'app, donc jamais l'écoute :
                    // le panneau ne se fermait plus qu'avec Échap (17/12). Une vue qui porte un geste n'est plus
                    // une poignée de fenêtre : le clic arrive.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { fermer() }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .accessibilityHidden(true)
                    let taille = CGSize(width: PanneauDetailPlugin.largeur, height: PanneauDetailPlugin.hauteurAffichee(contenu))
                    let pose = PanneauDetailPlugin.poser(element: geo[ancre], taille: taille,
                                                         dans: CGRect(origin: .zero, size: geo.size))
                    // L'échelle s'applique au panneau DÉCALÉ, dont le cadre de mise en page reste au coin du calque : l'ancre
                    // s'exprime donc dans ce repère-là (une `UnitPoint` peut dépasser 1), pour grandir depuis l'élément.
                    let point = UnitPoint(x: pose.ancre.x / max(1, taille.width), y: pose.ancre.y / max(1, taille.height))
                    // Pas de `.id(ouvert)` : la machine ne passe jamais d'un élément à un autre sans fermer entre les deux.
                    PanneauDetailPluginVue(p: p, contenu: contenu)
                        .offset(x: pose.cadre.minX, y: pose.cadre.minY)
                        .apparition(.echelle(0.88, ancre: point))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .porte(.pluginDetailPanneau, value: contenu)
    }
}
