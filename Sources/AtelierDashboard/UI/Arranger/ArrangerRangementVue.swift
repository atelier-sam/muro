import SwiftUI
import MonitorEngine

// MARK: - L'arrangeur du mur par priorité (BRIEF du 14/12, §7)
//
// 14/12 : « quand je clique long, ça met des widgets par défaut à des dimensions spécifiques, alors qu'on voit que
// notre système est adaptatif selon le contexte ». Le mur se compose (`CompositionMur`) ; on n'y pose plus rien à la case.
// L'arrangeur range donc une LISTE : on la réordonne au doigt (≡), on coche les formes qu'une carte accepte, on la verrouille
// (elle garde sa plus grande taille), on dit quand elle vient (● toujours, ◐ quand elle a à dire, ○ jamais). À droite, la
// PAGE ENTIÈRE que donnerait le rangement, dans six situations (◷ maintenant, ♪, ⏰, ⚠, ✋, ☾) : on voit ce que l'on règle.
// Les onglets du haut sont les VRAIES pages du carrousel (l'utilisateur prenait l'ancien bac « À ajouter ‹ Agents › » pour des
// onglets) : Mur, puis les pages des unités, rangées (≡) et affichées ou cachées (● ○). Le bac disparaît : une carte retirée
// est ○ et reste dans la liste.
//
// Symboles, pas de phrases (règle de présentation) : rien d'écrit à part les noms des cartes et des pages, le rang, et ⧗ (attend).
// Rien sous 22 pt pour le texte. Terracotta : ✓ (Terminé) et ce qui est permis ou verrouillé.
//
// TOUCHER : chaque contrôle est une `ToucheMur` (`onTapGesture`), jamais un `Button`. L'ancien arrangeur avait des `Button` qui
// ne répondaient pas aux clics au pixel (cua-driver), alors que l'AXPress marchait et que `BoutonPlus` (en-tête, tap gesture)
// répond. Le mur est une fenêtre qui n'est pas au premier plan (l'écran de 5 pouces, on travaille ailleurs) : le premier clic
// sur une fenêtre inactive sert à l'activer, et un `Button` AppKit-SwiftUI attend un clic dans une fenêtre CLÉ, quand un geste
// de toucher prend le premier. Le défaut n'a pas pu être rejoué ici (l'app qui tourne n'est jamais lancée par un agent) :
// l'explication est une hypothèse, la parade est celle qui marche déjà ailleurs sur le mur.

/// Un contrôle tactile du mur : un geste de toucher (jamais un `Button`, voir l'en-tête), un bouton pour VoiceOver (AXPress).
struct ToucheMur<Contenu: View>: View {
    let libelle: String
    var forme: AnyShape = AnyShape(Rectangle())
    let action: () -> Void
    @ViewBuilder let contenu: () -> Contenu

    var body: some View {
        contenu()
            .contentShape(forme)
            .onTapGesture(perform: action)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: libelle))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }
}

/// Les onglets de l'arrangeur : le mur, puis chaque page d'unité du carrousel.
enum OngletRangement: Hashable, Sendable {
    case mur
    case page(String)
}

/// Le pur de l'arrangeur (testé, `ArrangerRangementTests`).
enum PlanRangement {
    /// La position visée par une ligne tenue à `depart` et déplacée de `translation` points, des lignes de `hauteur`.
    static func indexVise(depart: Int, translation: CGFloat, hauteur: CGFloat, nombre: Int) -> Int {
        guard nombre > 0, hauteur > 0 else { return depart }
        let pas = Int((translation / hauteur).rounded())
        return max(0, min(nombre - 1, depart + pas))
    }

    /// La hauteur d'une ligne : 52 pt au plus, la liste tient toujours dans `disponible`.
    static func hauteurLigne(nombre: Int, disponible: CGFloat) -> CGFloat {
        guard nombre > 0 else { return 52 }
        return min(52, disponible / CGFloat(nombre))
    }

    /// Ce que la ligne d'une carte dit de son sort dans la situation regardée.
    enum Sort: Equatable { case montree, attend, absente }

    static func sort(_ ref: WidgetRef, dans r: CompositionMur.Resultat) -> Sort {
        if r.pose(ref) != nil { return .montree }
        return r.attendent.contains(ref) ? .attend : .absente
    }

    /// Le pictogramme (SF Symbols, monochrome) d'une page d'unité : celui que l'unité DÉCLARE (`DestinationDeclaree`), le
    /// même que ses raccourcis. Jamais recopié ici : une page nommée en dur serait une fuite de l'atelier dans le produit
    /// public (garde de publication) et deux visages pour la même chose.
    static func symbole(page id: String) -> String {
        let page = PageInterne(id: id)
        return PageInterne.declarees.contains { $0.page == page } ? page.symbole : "square"
    }

    /// Le pictogramme d'une situation de l'aperçu (`SituationsMur`), monochrome.
    static func symbole(situation id: String) -> String {
        switch id {
        case "maintenant": "clock"
        case "musique": "music.note"
        case "rdv": "alarm"
        case "service": "exclamationmark.triangle"
        case "agent": "hand.raised"
        case "calme": "moon"
        default: "circle"
        }
    }

    /// Le nom d'une page d'unité : son identifiant, capitalisé (Agents, Serveur).
    /// Le nom DÉCLARÉ de la page (« Agents », « Serveur »), à défaut l'identifiant capitalisé.
    static func nom(page id: String) -> String {
        let page = PageInterne(id: id)
        return PageInterne.declarees.contains { $0.page == page } ? page.libelle : id.prefix(1).uppercased() + id.dropFirst()
    }
}

struct ArrangerRangementVue: View {
    let p: Palette
    /// L'état vivant (« Maintenant »).
    let d: DisplayState
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    let mur: ModeleDispositionMur
    var surface: SurfaceArranger = .mur
    /// Les plugins qui ont à dire maintenant (`ModelePlugins.ontADire`) : la même présence dans toutes les situations.
    var pluginsADire: Set<WidgetRef> = []
    /// La carte appuyée pour ouvrir le mode : sa ligne est cernée.
    var choisie: WidgetRef?
    var onTermine: () -> Void = {}
    /// La place de l'arrangeur : tout le canevas sur le mur, la référence dans les Réglages.
    var taille: CGSize = RepereCanevas.mur
    /// L'écran que l'aperçu montre : celui du mur, à sa forme.
    var ecran: PlanCanevas = .reference

    @State private var onglet: OngletRangement = .mur
    @State private var situation = "maintenant"
    /// La ligne tenue (carte ou page) et son déplacement.
    @State private var tenue: (id: String, translation: CGFloat)?
    @Namespace private var ns

    enum Mesures {
        static let marge: CGFloat = 20
        static let barre: CGFloat = 52
        static let ecart: CGFloat = 12
        static let largeurListe: CGFloat = 500
        static let puce: CGFloat = 30
    }

    private var hauteurCorps: CGFloat { taille.height - 2 * Mesures.marge - Mesures.barre - Mesures.ecart }
    /// En hauteur, l'aperçu passe sous la liste, qui prend toute la largeur.
    private var empile: Bool { taille.width < taille.height }
    /// La liste passe d'abord (c'est elle qu'on touche), sans dépasser un peu plus de la moitié ; l'aperçu prend le reste.
    private var hauteurListe: CGFloat { empile ? min(hauteurCorps * 0.52, 52 * CGFloat(mur.cartesServies.count)) : hauteurCorps }
    private var largeurListe: CGFloat { empile ? taille.width - 2 * Mesures.marge : Mesures.largeurListe }
    private var largeurApercu: CGFloat { empile ? largeurListe : taille.width - 2 * Mesures.marge - Mesures.largeurListe - 16 }
    /// Sous l'aperçu : les situations (52), leur phrase (deux lignes) et les écarts.
    private var hauteurApercu: CGFloat { (empile ? hauteurCorps - hauteurListe - 16 : hauteurCorps) - 134 }

    private var unites: [String] { RegistreUnites.pages.map(\.id.rawValue) }

    var body: some View {
        VStack(alignment: .leading, spacing: Mesures.ecart) {
            barre.frame(height: Mesures.barre)
            Group {
                switch onglet {
                case .mur: corpsMur
                case .page: corpsPages
                }
            }
            .frame(height: hauteurCorps, alignment: .top)
        }
        .padding(Mesures.marge)
        .frame(width: taille.width, height: taille.height, alignment: .topLeading)
        .background(p.bg)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: L("Ranger le mur")))
    }

    // MARK: La barre : onglets = vraies pages du carrousel, ⚙, ✓

    private var barre: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                onglet(.mur, symbole: "square.grid.2x2", nom: L("Mur"))
                ForEach(PlanPages.reparer(mur.pagesRangees, connues: unites).filter { unites.contains($0.id) }, id: \.id) { page in
                    onglet(.page(page.id), symbole: PlanRangement.symbole(page: page.id), nom: PlanRangement.nom(page: page.id))
                        .opacity(page.affichee ? 1 : 0.45)
                }
            }
            .padding(4)
            .background(Capsule().fill(p.surfaceDeep))
            Spacer(minLength: 0)
            if surface.aUnBoutonTermine {
                if !ModeBanc.actif {
                    BoutonReglages(p: p, diametre: 48) { ClicDock.ouvrirReglages?() }
                    ToucheMur(libelle: L("Partager mon mur…"), forme: AnyShape(Circle()), action: { FenetrePartage.ouvrir() }) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(p.text).frame(width: 48, height: 48).background(Circle().fill(p.surfaceDeep))
                    }
                }
                ToucheMur(libelle: L("Terminé"), forme: AnyShape(Capsule()), action: onTermine) {
                    Image(systemName: "checkmark").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 76, height: 48).background(Capsule().fill(p.accent))
                }
            }
        }
    }

    private func onglet(_ o: OngletRangement, symbole: String, nom: String) -> some View {
        let actif = onglet == o
        return ToucheMur(libelle: nom, forme: AnyShape(Capsule()), action: { onglet = o; tenue = nil }) {
            Label { Text(verbatim: nom).font(Typo.sans(22, weight: .semibold)) } icon: {
                Image(systemName: symbole).font(.system(size: 18, weight: .semibold))
            }
                .foregroundStyle(actif ? p.text : p.textMuted)
                .padding(.horizontal, 16).frame(height: 40)
                .background(Capsule().fill(actif ? p.surface : .clear))
        }
        .accessibilityAddTraits(actif ? [.isSelected] : [])
    }

    // MARK: Onglet Mur : la liste à gauche, la page entière à droite

    private var situations: [SituationMur] { SituationsMur.toutes(maintenant: d) }

    private func affichageVu(_ s: SituationMur) -> AffichageMur {
        let now = Date()
        return mur.affichage(ecran, aDire: SituationsMur.aDire(s.etat, now: now, plugins: pluginsADire),
                             urgentes: SituationsMur.urgentes(s.etat, now: now), vides: SituationsMur.vides(s.etat))
    }

    private var corpsMur: some View {
        let s = situations.first { $0.id == situation } ?? situations[0]
        let vu = affichageVu(s)
        let r = vu.composition ?? CompositionMur.Resultat(poses: [], attendent: [], urgentes: [], visibles: [])
        let cartes = mur.cartesServies
        let h = PlanRangement.hauteurLigne(nombre: cartes.count, disponible: hauteurListe)
        let pile = empile ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return pile {
            VStack(spacing: 0) {
                ForEach(Array(cartes.enumerated()), id: \.element.ref) { i, c in
                    ligneCarte(c, rang: i, sort: PlanRangement.sort(c.ref, dans: r), hauteur: h, nombre: cartes.count)
                }
            }
            .frame(width: largeurListe, height: empile ? hauteurListe : nil, alignment: .top)
            apercu(s, r, vu)
        }
    }

    private func ligneCarte(_ c: CarteRangee, rang: Int, sort: PlanRangement.Sort, hauteur: CGFloat, nombre: Int) -> some View {
        let declarees = CompositionMur.trier(mur.declarations[c.ref] ?? [])
        let tenueIci = tenue?.id == c.ref.cle
        let dim = sort == .montree ? 1.0 : 0.5
        return HStack(spacing: 6) {
            poignee(id: c.ref.cle, rang: rang, hauteur: hauteur, nombre: nombre) { cible in mur.deplacerCarte(c.ref, vers: cible) }
            // Pas de numéro de rang : la poignée et la place dans la liste le disent, et la place va au nom.
            HStack(spacing: 4) {
                // Coupé au MILIEU : « Tâches lourdes · stats » et « Tâches lourdes » restent distincts.
                Text(verbatim: TitresWidgets.titre(c.ref)).font(Typo.sans(22, weight: .semibold)).foregroundStyle(p.text)
                    .lineLimit(1).truncationMode(.middle)
                if sort == .attend { Text(verbatim: "⧗").font(Typo.sans(22)).foregroundStyle(p.textMuted) }
            }
            .opacity(dim)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 3) {
                ForEach(declarees, id: \.self) { f in puceForme(c, f) }
            }
            ToucheMur(libelle: c.verrou ? L("Déverrouiller") : L("Verrouiller"), forme: AnyShape(Circle()),
                      action: { mur.basculerVerrou(c.ref) }) {
                Image(systemName: c.verrou ? "lock.fill" : "lock.open").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(c.verrou ? p.accent : p.textDim).frame(width: 36, height: 36)
            }
            ToucheMur(libelle: L("Présence"), forme: AnyShape(Circle()),
                      action: { mur.changerPresence(c.ref, c.presence.suivante) }) {
                Text(verbatim: c.presence.symbole).font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(c.presence == .jamais ? p.textDim : p.text).frame(width: 36, height: 36)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: hauteur - 4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tenueIci ? p.surface : p.surfaceDeep.opacity(0.6)))
        .overlay {
            if choisie == c.ref { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(p.text, lineWidth: 2) }
        }
        .offset(y: tenueIci ? tenue!.translation : 0)
        .zIndex(tenueIci ? 1 : 0)
        .frame(height: hauteur)
    }

    /// La poignée ≡ : glisser la ligne réordonne (au lâcher, la place visée), sans geste concurrent sur le reste de la ligne.
    private func poignee(id: String, rang: Int, hauteur: CGFloat, nombre: Int, lacher: @escaping (Int) -> Void) -> some View {
        Image(systemName: "line.3.horizontal").font(.system(size: 20, weight: .semibold)).foregroundStyle(p.textMuted)
            .frame(width: 30, height: 40)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { v in tenue = (id, v.translation.height) }
                .onEnded { v in
                    tenue = nil
                    let cible = PlanRangement.indexVise(depart: rang, translation: v.translation.height, hauteur: hauteur, nombre: nombre)
                    if cible != rang { lacher(cible) }
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: L("Déplacer")))
            .accessibilityAdjustableAction { sens in
                switch sens {
                case .increment: lacher(max(0, rang - 1))
                case .decrement: lacher(min(nombre - 1, rang + 1))
                @unknown default: break
                }
            }
    }

    /// Une puce de forme : son dessin (les cases, à l'échelle), pleine si la carte l'accepte.
    private func puceForme(_ c: CarteRangee, _ f: Forme) -> some View {
        let oui = c.formes.contains(f)
        return ToucheMur(libelle: f.libelleAvecCases, forme: AnyShape(RoundedRectangle(cornerRadius: 8)),
                         action: { mur.basculerForme(c.ref, f) }) {
            GlypheForme(forme: f, couleur: oui ? p.accent : p.textDim.opacity(0.5))
                .frame(width: Mesures.puce, height: Mesures.puce)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(oui ? p.accent.opacity(0.14) : .clear))
        }
        .accessibilityValue(Text(verbatim: oui ? "permise" : "non"))
    }

    // MARK: L'aperçu : la page entière, et les situations

    private func apercu(_ s: SituationMur, _ r: CompositionMur.Resultat, _ vu: AffichageMur) -> some View {
        let l = largeurApercu
        let toile = ecran.canevas
        let echelle = ecran.echelle(dans: CGSize(width: l, height: hauteurApercu))
        return VStack(alignment: .leading, spacing: 10) {
            PageMurApercu(p: p, d: s.etat, modules: modules, affichage: vu)
                .environment(\.planCanevas, ecran)
                .frame(width: toile.width, height: toile.height)
                .scaleEffect(echelle, anchor: .topLeading)
                .frame(width: toile.width * echelle, height: toile.height * echelle, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(p.textDim.opacity(0.3), lineWidth: 1))
                .frame(width: l)
            HStack(spacing: 4) {
                ForEach(situations) { x in
                    ToucheMur(libelle: x.nom, forme: AnyShape(Capsule()), action: { situation = x.id }) {
                        Image(systemName: PlanRangement.symbole(situation: x.id)).font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(x.id == s.id ? p.text : p.textMuted)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(Capsule().fill(x.id == s.id ? p.surface : .clear))
                    }
                    .accessibilityAddTraits(x.id == s.id ? [.isSelected] : [])
                }
            }
            .padding(4)
            .background(Capsule().fill(p.surfaceDeep))
            Text(verbatim: r.attendent.isEmpty ? s.nom : "\(s.nom) · ⧗ " + r.attendent.map(TitresWidgets.titre).joined(separator: ", "))
                .font(Typo.sans(22, weight: .medium)).foregroundStyle(p.textMuted).lineLimit(2)
        }
        .frame(width: l, alignment: .topLeading)
    }

    // MARK: Les pages d'unités : leur place dans le carrousel, affichée ou cachée

    private var corpsPages: some View {
        let pages = PlanPages.reparer(mur.pagesRangees, connues: unites).filter { unites.contains($0.id) }
        let h: CGFloat = 60
        return VStack(spacing: 0) {
            ForEach(Array(pages.enumerated()), id: \.element.id) { i, page in
                let tenueIci = tenue?.id == "page." + page.id
                HStack(spacing: 10) {
                    poignee(id: "page." + page.id, rang: i, hauteur: h, nombre: pages.count) { cible in
                        mur.rangerPages(connues: unites) { PlanPages.deplacer($0, page.id, vers: cible) }
                    }
                    Text(verbatim: "\(i + 2)").font(Typo.sans(22, weight: .medium)).foregroundStyle(p.textDim).frame(width: 26)
                    Label { Text(verbatim: PlanRangement.nom(page: page.id)).font(Typo.sans(22, weight: .semibold)) } icon: {
                        Image(systemName: PlanRangement.symbole(page: page.id)).font(.system(size: 18, weight: .semibold))
                    }
                        .foregroundStyle(p.text)
                        .opacity(page.affichee ? 1 : 0.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ToucheMur(libelle: page.affichee ? L("Cacher") : L("Afficher"), forme: AnyShape(Circle()),
                              action: { mur.rangerPages(connues: unites) { PlanPages.basculer($0, page.id) } }) {
                        Text(verbatim: page.affichee ? "●" : "○").font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(page.affichee ? p.text : p.textDim).frame(width: 40, height: 40)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: h - 4)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(onglet == .page(page.id) || tenueIci ? p.surface : p.surfaceDeep.opacity(0.6)))
                .offset(y: tenueIci ? tenue!.translation : 0)
                .zIndex(tenueIci ? 1 : 0)
                .frame(height: h)
            }
        }
        .frame(width: Mesures.largeurListe, alignment: .top)
    }
}

/// Le dessin d'une forme : ses cases, à l'échelle de la puce.
struct GlypheForme: View {
    let forme: Forme
    let couleur: Color

    var body: some View {
        let (w, h) = forme.cases
        let pas: CGFloat = 5, ecart: CGFloat = 1.5
        RoundedRectangle(cornerRadius: 1.5)
            .fill(couleur)
            .frame(width: CGFloat(w) * pas + CGFloat(w - 1) * ecart, height: CGFloat(h) * pas + CGFloat(h - 1) * ecart)
    }
}

/// La page du mur telle qu'elle s'afficherait (en-tête, grille), inactive : l'aperçu de l'arrangeur et les captures.
/// `pointeurGrille` est coupé : sa grille ne doit jamais se noter comme celle du vrai mur (l'appui long s'y chercherait).
struct PageMurApercu: View {
    let p: Palette
    let d: DisplayState
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    let affichage: AffichageMur
    @Namespace private var ns

    var body: some View {
        PagedDashboard(p: p, d: d, ns: ns, pages: [.dashboard], initial: .dashboard, autoTarget: nil,
                       modules: modules, affichage: affichage, injections: [])
            .environment(\.pointeurGrille, nil)
            .environment(\.animationsVivantes, false)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
