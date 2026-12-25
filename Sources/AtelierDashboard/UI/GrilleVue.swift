import SwiftUI

// Rend un widget par son `kind` et sa FORME. Héros (`large`) → carte qui REMPLIT (cardFill) ; rail (`medium`)
// → carte à taille NATURELLE (card), alignée en haut ; `small` et `wide` ont chacune leur rendu (FormesCompactes)
// et remplissent leur case.
struct WidgetView: View {
    let kind: WidgetKind
    let p: Palette
    let d: DisplayState
    let ns: Namespace.ID
    var forme: Forme = .large
    var goal: Double = 2000               // objectif CA mensuel (jauge Caisse)
    var onControl: (SpotifyAction) -> Void = { _ in }
    var onOpen: (SourceCarte) -> Void = { _ in }
    @State private var hovering = false
    @State private var appeared = false   // entrée fondu + glissement vers le haut
    /// Le fondu d'entrée n'a de sens que sur la page qu'on REGARDE. Sur une page que personne ne regarde (le carrousel garde
    /// ses pages montées), une tuile qui arrive se pose d'un coup, comme toute donnée d'une page non vivante
    /// (`AnimationMouvement`) : sinon une tuile qui CHANGE DE FOYER dans la grille (une alerte range les places) au moment
    /// même où la page arrive, par la bascule auto de l'Ambient, rejouait son fondu alors qu'elle était déjà là et
    /// arrivait voilée, 185 ms durant (M1, filmé : `TuileMusiqueBasculeBancTests`).
    @Environment(\.animationsVivantes) private var vivantes
    /// Dans une bande qui partage sa hauteur libre (`PileBande`, P4b) : la carte remplit la hauteur que la pile lui donne.
    @Environment(\.carteEtiree) private var carteEtiree
    @Environment(\.carteVitree) private var vitree
    @Environment(\.carteDuPanneau) private var duPanneau

    private var hero: Bool { forme.rendHeros }
    /// Peinte pleine : entrée jouée, ou page que personne ne regarde (aucun fondu à attendre).
    private var peinte: Bool { appeared || !vivantes || duPanneau || entreePilotee }
    private var source: SourceId { duPanneau ? .duPanneau(kind) : .tuile(kind) }
    /// L'ouverture du mur la fait monter elle-même (`EntreeDuMur`).
    @Environment(\.entreePilotee) private var entreePilotee

    /// Le contenu vient de l'unité (`ModuleUnite.tuile`, P1) : le cœur ne nomme plus aucune unité. Un widget qu'aucune
    /// unité enregistrée ne porte ne se dessine pas (la disposition ne le pose jamais : `WidgetRef(cle:)` ne le lit pas).
    @ViewBuilder private var inner: some View {
        if let module = RegistreModules.module(kind) {
            module.tuile(forme: forme, contexte: ContexteWidget(p: p, d: d, ns: ns, goal: goal, onControl: onControl))
        }
    }

    @ViewBuilder private var cardBody: some View {
        switch forme {
        case .small, .colonne: inner.cardFill(p, padding: Compacte.marge)
        case .wide: inner.cardFill(p, padding: MusiqueBandeau.marge)
        default:
            if hero {
                inner.cardFill(p, padding: forme.margeTuile)
            } else if forme.cases.1 >= 2 {
                // La haute (2 × 2) : la carte prend la hauteur des deux rangées, son contenu en haut (`ModuleNatif.hauteur`).
                inner.cardEtiree(p, padding: forme.margeTuile)
            } else if ModuleNatif.borneeParLaBande(kind, forme) {
                // La liste des rendez-vous : sa hauteur naturelle quand la bande la lui laisse, jamais plus que ce qu'elle lui laisse.
                let naturelle = RdvTuilePlan.hauteurNaturelleTuile(total: d.appointments.count, marge: forme.margeTuile,
                                                                    sansAgenda: d.agendaABrancher)
                if carteEtiree {
                    inner.cardEtiree(p, padding: forme.margeTuile, hauteurIdeale: naturelle)
                } else {
                    inner.cardBorne(p, padding: forme.margeTuile, hauteurMax: naturelle)
                }
            } else if carteEtiree {
                inner.cardEtiree(p, padding: forme.margeTuile)
            } else {
                inner.card(p, padding: forme.margeTuile)
            }
        }
    }

    var body: some View {
        // La tuile reste en place pendant que sa carte s'ouvre : le morph (`MorphInstantane`) la recouvre d'un instantané
        // de la carte qui grandit depuis son CADRE (mesuré ici, `sourceDeCarte`) et la tuile se fond dans la carte. Elle
        // n'est plus masquée ni remontée : une vue qui change de branche perdrait son état (`appeared`) et clignoterait.
        cardBody
            .overlay {
                // Une carte translucide (double panneau sur la pochette) : un filet clair la détache de la lumière.
                if vitree {
                    RoundedRectangle(cornerRadius: Radius.widget).strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .sourceDeCarte(source, rayon: Radius.widget)   // le cadre de mise en page, avant tout effet de rendu
            .scaleEffect(hovering ? 1.012 : 1)
            .animationMouvement(.fonduCourt, value: hovering)
            .opacity(peinte ? 1 : 0)                   // entrée : fondu…
            .decalage(y: peinte ? 0 : 16)              // …+ léger glissement vers le haut (sauf sous « Réduire »)
            .onAppear {
                // Page non regardée : `appeared` est posé d'un coup (la tuile est déjà peinte, `peinte`), pour que le
                // passage de la page à « vivante » ne la rende pas à 0 avant un fondu qui ne viendrait plus.
                if vivantes { Mouvement.changer(.fondu) { appeared = true } } else { appeared = true }
            }
            .onHover { hovering = $0 }
            .contentShape(Rectangle())
            // Le point touché (repère canvas) ne sert plus que de repli si le cadre de la tuile n'est pas mesuré.
            .onTapGesture(coordinateSpace: .named("canvas")) { loc in
                onOpen(SourceCarte(kind: kind, id: source, point: loc))
            }
    }
}

/// Les cadres réels des cartes empilées en bande (clé d'un widget → son cadre, dans le repère de la grille). Posés par `GrilleVue`
/// à chaque mise en page ; ignorés par le mur, lus par l'éditeur de la fenêtre des Réglages, qui y pose le contour de la tuile
/// choisie : une carte à hauteur naturelle est plus basse que sa case, et cerner la case entourerait aussi sa voisine.
struct CadresTuilesCle: PreferenceKey {
    static let espace = "grille-du-mur"
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, nouveau in nouveau }
    }
}

// MARK: - La grille du mur : elle DESSINE les placements d'une page
//
// Cinq colonnes sur deux lignes sur la référence (`GeometrieGrille.mur`), plus sur un autre écran (`PlanCanevas`). Les placements viennent de la disposition de la
// personne (`DispositionMur`, plus les échanges des alertes) : cette vue ne choisit rien, elle dessine. Un
// module dit comment sa vue occupe sa case (`WidgetModule.hauteur(pour:)`) :
//  - `.cadre` : elle REMPLIT le cadre de sa case. Les formes à rendu HÉROS (`large`, `full`) en font partie
//    (le héros a une place STRUCTURELLE dans l'arbre, comme avant la grille), ainsi que la petite forme et le
//    bandeau de la musique ; les autres sont posées chacune à l'origine de leur case ;
//  - `.naturelle` : elle garde sa hauteur NATURELLE, alignée en haut, empilée par BANDES (`Grille.bandes`),
//    comme le rail d'avant la grille : une carte plus haute qu'une ligne ne mord pas sa voisine, une plus
//    basse ne laisse pas de trou. Ce sont les tuiles moyennes des natifs ;
//  - `.naturelleBornee` : comme `.naturelle`, mais la pile lui donne ce qui reste sous ses voisines et elle ne le dépasse
//    JAMAIS (la liste des rendez-vous, dont la hauteur grandit avec les données, pas la case).
// Aucun débordement, pas de ScrollView (la molette VERTICALE navigue entre les pages). Un widget sans donnée
// se dessine quand même, avec sa phrase (« Aucun rendez-vous à venir. ») : la personne l'a rangé là, le mur ne le
// retire pas.

struct GrilleVue: View {
    let p: Palette
    let d: DisplayState
    let ns: Namespace.ID
    /// Les placements de CETTE page, tels que la disposition les donne.
    let placements: [Placement]
    var geometrie: GeometrieGrille = .mur
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    var onControl: (SpotifyAction) -> Void = { _ in }
    var onOpen: (SourceCarte) -> Void = { _ in }
    var goal: Double = 2000
    /// Les bandes se partagent leur hauteur libre (P4b) : le choix du PRODUIT (`MurDuProduit`), surchargeable par une scène.
    @Environment(\.partageHauteurLibre) private var partageHauteur
    /// L'appui long du mode « arranger » (#72) : la grille d'une page du mur note où est le pointeur, dans SON repère. Une boîte
    /// non observée (`PointeurGrille`) : le survol ne redessine rien. Nil hors du carrousel.
    @Environment(\.pointeurGrille) private var pointeur
    @Environment(\.pageDuMur) private var pageDuMur
    /// L'espace où une tuile GLISSE d'un foyer à l'autre (héros, case, bande) quand la disposition change : un échange
    /// d'alerte (les rendez-vous prennent la grande case, la musique la leur), une forme changée dans les Réglages.
    /// POURQUOI un espace PROPRE à chaque grille, jamais le `ns` du mur : chaque page du carrousel et chaque aperçu des
    /// Réglages a sa grille, et un même widget peut s'y montrer deux fois à la fois (l'aperçu clair ET sombre) ; deux sources
    /// d'un même identifiant dans un espace feraient voler la tuile d'une grille à l'autre. Un widget qui change de PAGE
    /// (page 2 ↔ page 1) change donc de grille : il se fond, comme avant.
    @Namespace private var foyers

    var body: some View {
        let contexte = ContexteWidget(p: p, d: d, ns: ns, goal: goal,
                                      onControl: onControl, onOpen: onOpen, grille: geometrie)
        // Au plus UNE forme à rendu héros tient sur une page (deux `large` font six colonnes) : sa place dans
        // l'arbre est structurelle, comme le héros d'avant la grille (même état de vue d'un widget à l'autre).
        let heros = placements.first { $0.forme.rendHeros && hauteur($0) == .cadre }
        // Les autres modules qui remplissent leur case : chacun à l'origine de sa case.
        let cadres = placements.filter { $0.ref != heros?.ref && hauteur($0) == .cadre }
        // Les bandes de cartes à hauteur naturelle (le rail d'avant la grille), empilées de haut en bas.
        let bandes = Grille.bandes(placements, geometrie: geometrie, enBande: { hauteur($0) != .cadre })
        let entrees = Self.ordreDEntree(placements)
        let entree: (WidgetRef) -> EntreeDuMur = { EntreeDuMur(rang: entrees.firstIndex(of: $0) ?? 0, total: entrees.count) }

        // Chaque tuile porte son identifiant de glissement (`foyer(_:)`) dans les trois foyers : quand une disposition la change de
        // foyer, la tuile qui part et celle qui arrive sont appariées et passent de l'ancien cadre au nouveau, position ET taille,
        // par le ressort de la porte `murWidgets` (AGENTS.md : un élément partagé entre deux états glisse, jamais un fondu sur
        // place). Les tuiles sont PLACÉES par des marges (`placee`), jamais par `offset` : un `offset` déplace le dessin sans
        // déplacer le cadre de mise en page, et c'est ce cadre que l'appariement lit. Avec un `offset`, chaque tuile aurait
        // été appariée comme si elle était au coin de la grille.
        ZStack(alignment: .topLeading) {
            if let h = heros, let m = RegistreWidgets.module(h.ref, parmi: modules) {
                let cadre = geometrie.cadre(h)
                m.vue(forme: h.forme, contexte: contexte)
                    // Apparié AVANT son cadre fixe : en vol, la tuile prend la TAILLE du cadre apparié (elle rétrécit ou
                    // grandit), au lieu de garder la sienne et de seulement se déplacer.
                    .glisse(id: foyer(h.ref), dans: foyers)
                    .frame(width: cadre.width, height: cadre.height)
                    .modifier(entree(h.ref))
                    .placee(en: cadre.origin)
                    .apparition(.fondu)
                    // L'identité du héros est SON widget. Sans elle, la place structurelle gardait la même vue quand un autre
                    // widget prenait la grande case (l'alerte d'un rendez-vous, 02/12) : la musique s'y effaçait en
                    // fondu sur place pendant que les rendez-vous y paraissaient, et rien ne glissait. Le widget qui reste
                    // héros garde sa vue (son état, sa pochette chargée) d'une disposition à l'autre.
                    .id(foyer(h.ref))
            }
            ForEach(cadres) { c in
                if let m = RegistreWidgets.module(c.ref, parmi: modules) {
                    let cadre = geometrie.cadre(c)
                    m.vue(forme: c.forme, contexte: contexte)
                        .glisse(id: foyer(c.ref), dans: foyers)
                        .frame(width: cadre.width, height: cadre.height)
                        .modifier(entree(c.ref))
                        .placee(en: cadre.origin)
                        .apparition(.fondu)
                }
            }
            ForEach(Array(bandes.enumerated()), id: \.offset) { _, bande in
                let origine = geometrie.origine(colonne: bande.colonne, ligne: bande.ligne)
                let taille = geometrie.taille(colonnes: bande.largeur, lignes: bande.lignes)
                if partageHauteur || geometrie != .mur {
                    // Hors de la référence, les lignes sont plus hautes que les tuiles : sans partage, elles laisseraient un vide.
                    // P4b : les tuiles de la bande se partagent sa hauteur libre jusqu'au bas (`Grille.partagerHauteur`).
                    PileBande(ecart: geometrie.gouttiere) {
                        ForEach(bande.refs, id: \.self) { ref in
                            if let m = RegistreWidgets.module(ref, parmi: modules) {
                                m.vue(forme: forme(de: ref), contexte: contexte)
                                    .glisse(id: foyer(ref), dans: foyers)
                                    .modifier(entree(ref))
                                    .apparition(.fondu)
                                    .background {
                                        GeometryReader { g in
                                            Color.clear.preference(key: CadresTuilesCle.self,
                                                                   value: [ref.cle: g.frame(in: .named(CadresTuilesCle.espace))])
                                        }
                                    }
                                    // En dernier : la pile lit la valeur sur la vue qu'elle pose.
                                    .layoutValue(key: TuileBorneeCle.self, value: m.hauteur(pour: forme(de: ref)) == .naturelleBornee)
                                    .layoutValue(key: TuileExtensibleCle.self, value: m.extensible(pour: forme(de: ref)))
                            }
                        }
                    }
                    .environment(\.carteEtiree, true)
                    .frame(width: taille.width, height: taille.height, alignment: .top)
                    .placee(en: origine)
                } else {
                VStack(spacing: geometrie.gouttiere) {
                    ForEach(bande.refs, id: \.self) { ref in
                        if RegistreWidgets.module(ref, parmi: modules) != nil {
                            // Hauteur IDÉALE, jamais étirée : la caisse porte un `Spacer` final qui, à côté d'une carte
                            // plus basse (la musique déplacée par une alerte), prenait tout le reste de la bande.
                            // Sauf une tuile BORNÉE (`.naturelleBornee`) : elle n'est pas figée à sa hauteur idéale, la pile lui
                            // donne ce qui reste sous ses voisines et elle ne le dépasse jamais.
                            tuile(ref, contexte)
                                .glisse(id: foyer(ref), dans: foyers)
                                .modifier(entree(ref))
                                .apparition(.fondu)
                                // Le cadre RÉEL de la carte (sa hauteur naturelle, pas celle de sa case) : la fenêtre des Réglages
                                // y pose le contour de la tuile choisie. Le mur n'en fait rien.
                                .background {
                                    GeometryReader { g in
                                        Color.clear.preference(key: CadresTuilesCle.self,
                                                               value: [ref.cle: g.frame(in: .named(CadresTuilesCle.espace))])
                                    }
                                }
                        }
                    }
                    // Pas de `Spacer` final : une tuile bornée prend ce qui reste, un ressort de plus se partagerait la place avec
                    // elle. La pile est alignée en haut par son cadre.
                }
                .frame(width: taille.width, height: taille.height, alignment: .top)
                .placee(en: origine)
                }
            }
        }
        // Un widget qui arrive ou quitte la page (rangement, échange d'alerte) se fond, et ses voisins se recalent en
        // glissant au lieu de sauter (audit B1) : la porte est sur le conteneur, au-dessus des `ForEach` et du `if` du héros.
        // La valeur est la disposition de la page (les placements), jamais l'état d'un widget.
        .porte(.murWidgets, value: CasesDuMur(placements: placements, colonnes: geometrie.colonnes, lignes: geometrie.lignes))
        .frame(width: geometrie.zone.width, height: geometrie.zone.height, alignment: .topLeading)
        .modifier(SuiviPointeurGrille(pointeur: pointeur, page: pageDuMur))
        .coordinateSpace(name: CadresTuilesCle.espace)
    }

    /// La vue d'une tuile de bande : à sa hauteur idéale, sauf une tuile bornée, qui reçoit la place restante de la pile.
    @ViewBuilder private func tuile(_ ref: WidgetRef, _ contexte: ContexteWidget) -> some View {
        if let m = RegistreWidgets.module(ref, parmi: modules) {
            let vue = m.vue(forme: forme(de: ref), contexte: contexte)
            if m.hauteur(pour: forme(de: ref)) == .naturelleBornee {
                vue
            } else {
                vue.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func forme(de ref: WidgetRef) -> Forme {
        placements.first { $0.ref == ref }?.forme ?? .medium
    }

    /// L'ordre où les cartes montent à l'ouverture : la plus grande d'abord, puis l'ordre de lecture. Pur.
    static func ordreDEntree(_ placements: [Placement]) -> [WidgetRef] {
        let lus = placements.sorted { ($0.ligne, $0.colonne) < ($1.ligne, $1.colonne) }
        func surface(_ p: Placement) -> Int { p.forme.cases.0 * p.forme.cases.1 }
        guard let grande = lus.max(by: { surface($0) < surface($1) }) else { return [] }
        return [grande.ref] + lus.map(\.ref).filter { $0 != grande.ref }
    }

    /// L'identifiant de glissement d'une tuile : son widget, le même dans les trois foyers (héros, case, bande). Pur.
    static func foyer(_ ref: WidgetRef) -> String { "tuile." + ref.cle }
    private func foyer(_ ref: WidgetRef) -> String { Self.foyer(ref) }

    private func hauteur(_ place: Placement) -> HauteurDeVue {
        RegistreWidgets.module(place.ref, parmi: modules)?.hauteur(pour: place.forme)
            ?? (place.forme.rendHeros ? .cadre : .naturelle)
    }
}

/// La valeur de la porte de la grille. Le nombre de cases en fait partie : quand l'écran change de forme, les cartes glissent vers
/// leur nouvelle case. La TAILLE des cases n'y est pas : une fenêtre qu'on étire à la souris les suit, sans ressort de retard.
private struct CasesDuMur: Equatable {
    let placements: [Placement]
    let colonnes: Int
    let lignes: Int
}

private extension View {
    /// Pose la vue à `origine` dans la grille (alignée en haut à gauche) par des MARGES : son cadre de mise en page est à sa
    /// vraie place, celui que l'appariement d'un glissement lit (`GrilleVue.foyers`). Un `offset` ne déplace que le dessin.
    func placee(en origine: CGPoint) -> some View {
        padding(EdgeInsets(top: origine.y, leading: origine.x, bottom: 0, trailing: 0))
    }
}

// MARK: - La bande qui partage sa hauteur libre (P4b)

/// Empile les tuiles d'une bande de haut en bas et leur donne les hauteurs de `Grille.partagerHauteur` : chacune est mesurée à
/// sa hauteur idéale (proposition sans hauteur), puis posée à la hauteur que la règle lui donne. Les cartes y sont ÉTIRÉES
/// (`carteEtiree`) : elles remplissent la hauteur reçue, et leur hauteur idéale reste celle de leur contenu.
struct PileBande: Layout {
    let ecart: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let largeur = bounds.width
        let naturelles = subviews.map { $0.sizeThatFits(ProposedViewSize(width: largeur, height: nil)).height }
        let hauteurs = Grille.partagerHauteur(naturelles: naturelles, bornees: subviews.map { $0[TuileBorneeCle.self] },
                                              extensibles: subviews.map { $0[TuileExtensibleCle.self] },
                                              disponible: bounds.height, ecart: ecart)
        var y = bounds.minY
        for (vue, h) in zip(subviews, hauteurs) {
            vue.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: largeur, height: h))
            y += h + ecart
        }
    }
}

/// Une tuile BORNÉE (`.naturelleBornee`) : elle cède la place quand la bande est trop courte.
struct TuileBorneeCle: LayoutValueKey {
    static let defaultValue = false
}

/// Une tuile EXTENSIBLE (`WidgetModule.extensible(pour:)`) : elle peut absorber la hauteur libre de sa bande.
struct TuileExtensibleCle: LayoutValueKey {
    static let defaultValue = true
}

/// Ce qu'un produit déclare pour son mur (même branchement que `DemoDuProduit`).
public protocol MurDuProduit {
    /// Les bandes du mur se partagent leur hauteur libre jusqu'au bas du héros (P4b). Défaut du cœur : oui.
    static var partageLaHauteurLibre: Bool { get }
}

extension ProduitDashboard {
    /// Le choix du produit ; sans déclaration, la règle du cœur (oui).
    static var hauteurLibrePartagee: Bool {
        ((ProduitDashboard.self as Any.Type) as? any MurDuProduit.Type)?.partageLaHauteurLibre ?? true
    }
}

private struct PartageHauteurLibreKey: EnvironmentKey {
    static let defaultValue: Bool = ProduitDashboard.hauteurLibrePartagee
}

private struct CarteEtireeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Les bandes partagent leur hauteur libre (`PileBande`) ; par défaut, le choix du produit.
    var partageHauteurLibre: Bool {
        get { self[PartageHauteurLibreKey.self] }
        set { self[PartageHauteurLibreKey.self] = newValue }
    }
    /// Une carte de rail remplit la hauteur que sa pile lui donne (dans `PileBande` seulement).
    var carteEtiree: Bool {
        get { self[CarteEtireeKey.self] }
        set { self[CarteEtireeKey.self] = newValue }
    }
}
