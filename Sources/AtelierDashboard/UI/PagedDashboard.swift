import SwiftUI
import AppKit
import MonitorEngine

// Carousel de PAGES plein écran, navigation à la MOLETTE (souris) ou au scroll
// trackpad : un cran = une page (snap façon Google Home). UNE SEULE page rendue
// à la fois → aucun chevauchement. Pages = vues complètes (Dashboard, Ambient).

/// Une page du carrousel : une identité, plus une liste fermée (P1c). Le cœur nomme les siennes (le mur, sa page 2,
/// l'Ambient) ; une unité déclare la sienne dans ses fichiers (`extension DashPage`) et la donne au carrousel par
/// `UniteDashboard.page`.
/// `package` depuis P2d : la page Agents est déclarée par le module privé des sessions.
public struct DashPage: RawRepresentable, Identifiable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var id: String { rawValue }

    static let dashboard = DashPage(rawValue: "dashboard")
    /// La PAGE 2 du mur (R2). Absente du carrousel quand rien n'y est rangé.
    static let murSuite = DashPage(rawValue: "murSuite")
    static let ambient = DashPage(rawValue: "ambient")
}

struct PagedDashboard: View {
    let p: Palette
    let d: DisplayState
    let ns: Namespace.ID
    let pages: [DashPage]
    var initial: DashPage? = nil
    var autoTarget: DashPage? = nil   // page « idéale » selon le contexte (musique/incident)
    var coverColors: [Color] = []
    var coverDark: Bool = true
    var dynamism: Double = 0.6
    var levels: () -> AudioLevels = { .zero }
    var monitorBlind: Bool = false
    var feedStale: Bool = false
    var feedAgeSeconds: TimeInterval = 0
    var probeFault: Bool = false
    var probesSuspect: Bool = false
    var probeFaultRelaunch: RaisonDeRelance? = nil
    var lyrics: Lyrics? = nil
    var position: () -> Double = { 0 }
    var showLyrics: Bool = false
    var parolesEnAttente: Bool = false
    var onToggleLyrics: () -> Void = {}
    /// « Afficher les paroles ? », tant que la personne n'a pas répondu.
    var questionParoles: QuestionParoles? = nil
    var lyricsOffset: Double = 0
    var onNudgeLyrics: (Double) -> Void = { _ in }
    var detailOpen: Bool = false      // détail ouvert → molette/auto gelés
    var onControl: (SpotifyAction) -> Void = { _ in }
    /// Ouvrir une carte plein cadre : quel widget, et d'où (`SourceCarte`).
    var onOpen: (SourceCarte) -> Void = { _ in }
    /// Les widgets posables du Dashboard (les natifs).
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    /// Le mur : la disposition rangée par la personne, après les échanges des alertes en cours (R2).
    var disposition: DispositionMur = .parDefautDesNatifs
    /// Ce que chaque page du mur montre sur CET écran (`ModeleDispositionMur.affichage`) ; nil : `disposition`, sur la référence.
    var affichage: AffichageMur? = nil
    /// La rangée de raccourcis de l'en-tête (R1), la même sur les trois pages.
    var raccourcis: [Raccourci] = RegistreUnites.rangeeDeDepart(fixe: true)
    /// Un raccourci mène à une page ou à une carte (`RootView.ouvrirPage`).
    var onPage: (PageInterne, OrigineCarte) -> Void = { _, _ in }
    /// Le bouton « … » de la rangée : la carte de tous les raccourcis.
    var onCarteRaccourcis: (OrigineCarte) -> Void = { _ in }
    /// Retour d'UN niveau (cf `RootView.closeDetail`).
    var onCloseDetail: () -> Void = {}
    /// La carte suit un peu le geste de retour à la molette (`Presentation.tirer`).
    var onTirage: (CGFloat) -> Void = { _ in }
    /// Fermeture dure de la carte, avant un changement de page (cf `RootView.dismissDetail`).
    var onDismissDetail: () -> Void = {}
    var goal: Double = 2000           // objectif CA mensuel (widget Caisse)
    /// Les modèles que les captures injectent dans les pages des unités, à la place des instances partagées de l'app.
    var injections: InjectionsCartes = []
    /// Le mur est arrangé SUR CE MUR (#72) : la molette et le clavier ne changent plus de page, et la page Dashboard est forcée.
    var arrangement: Bool = false
    /// Une surface arrange le mur (celui-ci ou une autre, `ModeleDispositionMur.enArrangement`) : la bascule automatique est gelée.
    var gelArrangement: Bool = false
    /// L'appui long sur une carte d'une page du mur : la racine cherche la carte sous le point appuyé (page regardée, cadre de
    /// sa grille, point de la fenêtre) et ouvre le mode. `true` si elle l'a ouvert (la suite du geste est avalée).
    var onAppuiLong: (AppuiSurLeMur) -> Bool = { _ in false }
    /// Le mode « arranger » oublié se ferme seul (M6, `PlanFermetureArrangement`), comme « Terminé ».
    var onFermerArrangement: () -> Void = {}

    /// La page REGARDÉE, par son identité et jamais par un rang (audit A5) : la page 2 du mur arrive ou s'en va AVANT elle,
    /// son rang change mais pas la page, et la bande et son décalage bougent dans la MÊME mise à jour. Avec un rang, la
    /// bande se recomposait tout de suite et le décalage deux temps plus tard, en glissant : la page regardée sautait
    /// d'une largeur puis revenait. nil jusqu'à l'apparition : la première page.
    @State private var courante: DashPage?
    /// Le rang de la page regardée dans la bande, mémorisé tant qu'elle y est : si elle disparaît, elle reste à cette place.
    @State private var rangRegarde = 0
    /// La bande telle qu'elle était quand la page regardée a disparu (la page 2 rangée sous les yeux) : la page garde sa
    /// place le temps du glissement vers le Dashboard, puis la bande se resserre sans animation (`.task(id: courante)`).
    @State private var bandeFigee: [DashPage]?
    /// Pages dont les horloges tournent (cf `PagesVivantes`) : la regardée, plus la quittée pendant le
    /// glissement. Les quatre pages restent construites, mais une page cachée ne redessine plus rien.
    @State private var vivantes = PagesVivantes(regardee: nil)
    /// App entièrement masquée/occultée : la page Agents ne relit plus le catalogue pour personne. Recopie de la réponse
    /// unique du mur (`PresenceApp`, la même que celle de ses boucles de données) : un `@State` plutôt qu'une lecture
    /// directe, pour que la bande se réévalue à coup sûr (une lecture d'`@Observable` dans la fermeture d'un
    /// `GeometryReader` n'est pas garantie d'être suivie).
    @State private var appVisible = PresenceApp.partage.visible
    @State private var wheel = WheelNav()
    @State private var keys = KeyNav()
    /// Le dernier geste dans la fenêtre du mur : il retient la bascule automatique `PlanAutoBascule.delaiSansGeste`
    /// (30 s) après lui. Remplace le pointeur au-dessus de la fenêtre : un pointeur immobile n'est pas un geste.
    @State private var geste = SuiviGeste()
    /// L'appui long qui ouvre le mode « arranger » (#72), et la boîte où la grille de chaque page note le pointeur.
    @State private var appui = AppuiLongMur()
    @State private var pointeur = PointeurGrille()
    /// Une bascule automatique est due mais retenue (un geste récent, une carte ouverte, une recherche en cours) : elle
    /// se rejoue à la levée du gel, jamais avant. Sans cela, un changement de contexte arrivé pendant un geste se perdait.
    @State private var basculeEnAttente = false
    /// Compte les réveils de fin de silence : la vue se réévalue (`onChange`) avec ses valeurs d'AUJOURD'HUI, jamais avec
    /// celles qu'un rappel aurait capturées en s'armant (la cible peut avoir changé depuis).
    @State private var finDuSilence = 0

    private var entete: EnteteRaccourcis {
        // L'engrenage n'existe que si quelqu'un a posé la porte des Réglages (le mur de l'app) : un banc n'en a pas.
        var reglages: (@MainActor () -> Void)?
        if !ModeBanc.actif { reglages = { ClicDock.ouvrirReglages?() } }
        return EnteteRaccourcis(raccourcis: raccourcis, onPage: onPage, onPlus: onCarteRaccourcis, onReglages: reglages)
    }
    /// Les pages d'unités où une saisie est en cours (la recherche de la page Agents) : rien ne change de page sous les
    /// doigts de la personne (ni l'auto-bascule vers Ambient, ni la molette), sinon la frappe partirait avec la page.
    private var pagesRetenues: Set<DashPage> {
        Set(RegistreUnites.pages.filter { $0.retient(injections) }.map(\.id))
    }
    /// La bascule automatique attend aussi une page qu'on lit longtemps (`retientLAuto`) : seule elle, jamais la molette.
    private var rechercheEnCours: Bool {
        !pagesRetenues.isEmpty || RegistreUnites.pages.contains { $0.retientLAuto(injections) }
    }
    /// La molette ne gèle le carrousel que si la page qui retient est À L'ÉCRAN : une recherche restée posée
    /// pendant qu'une autre page s'affiche (le temps que la page Agents l'efface) ne bloque rien.
    private var moletteGelee: Bool { Self.moletteGelee(retenues: pagesRetenues, pages: bande, index: index) }

    static func moletteGelee(retenues: Set<DashPage>, pages: [DashPage], index: Int) -> Bool {
        pages.indices.contains(index) && retenues.contains(pages[index])
    }

    /// La page regardée : le choix de la personne, à défaut la première.
    /// Avant l'apparition, la page d'ARRIVÉE : sans elle, le mur naissait sur la première page puis glissait vers la sienne.
    private var regardee: DashPage? { courante ?? initial.flatMap { pages.contains($0) ? $0 : nil } ?? pages.first }

    /// Les pages de la BANDE : celles du mur, plus la page regardée si elle vient de disparaître (elle part en glissant,
    /// elle ne s'efface pas d'un coup). Pure et testée.
    private var bande: [DashPage] { Self.bande(pages: pages, regardee: regardee, rang: rangRegarde, figee: bandeFigee) }

    static func bande(pages: [DashPage], regardee: DashPage?, rang: Int, figee: [DashPage]?) -> [DashPage] {
        if let figee { return figee }
        guard let regardee, !pages.contains(regardee) else { return pages }
        var b = pages
        b.insert(regardee, at: min(max(rang, 0), b.count))
        return b
    }

    /// Le rang de la page regardée dans la bande (0 si rien n'est regardé).
    private var index: Int { regardee.flatMap { bande.firstIndex(of: $0) } ?? 0 }
    /// Le rang de la page regardée parmi les pages du mur (les points) : jamais la page en train de partir.
    private var actif: Int { regardee.flatMap { pages.firstIndex(of: $0) } ?? 0 }

    // Carousel à GLISSEMENT : toutes les pages restent vivantes (état préservé → plus
    // de cover qui re-flashe, plus de matchedGeometry qui fait « voler » les widgets
    // entre pages) ; on translate horizontalement. Une seule rendue visible (clip).
    // MARK: Le film de la musique (V1.7 étape 4)

    @Environment(\.gabaritMusique) private var gabarit
    @Environment(\.mouvementReduit) private var reduit
    @Environment(\.volMusiqueFige) private var volFige
    @Environment(\.sceneMusicale) private var sceneMusicale
    @Environment(\.choregraphieMusique) private var choregraphie
    /// Où est la musique dans le mur : la tuile (sur sa page) et l'Ambient, mesurées par les surfaces d'un gabarit de plugin.
    @State private var zones: [SurfaceMusique: ZoneMusique] = [:]
    /// Le film en cours : la cible et la permission de le jouer. Mis à jour DANS `regarder`, donc dans la même mise à jour que
    /// la page regardée : la bande et le film partent ensemble, dans la même transaction (la porte `murPages` couvre les deux).
    @State private var vol = EtatVolMusique()

    /// Le film n'existe que si la tuile ET l'Ambient ont un gabarit de plugin (sinon ce sont les dessins du Dashboard, qui
    /// glissent avec la bande comme avant) et que la tuile est mesurée.
    private var placementsFilm: (tuile: [PlacementBloc], ambient: [PlacementBloc])? {
        guard case .plugin(_, let t) = gabarit.tuile, case .plugin(_, let a) = gabarit.ambient else { return nil }
        return (t, a)
    }
    /// La page du mur qui porte la tuile de musique, quand le film peut se jouer.
    private var pageTuile: DashPage? { placementsFilm == nil ? nil : zones[.tuile]?.page }

    /// Le film tel qu'il se peint : celui du vrai passage, ou celui d'un vol figé (captures). Jamais sous « Réduire » : les
    /// pages s'y fondent l'une dans l'autre, les blocs partagés avec elles (un fondu, pas un glissement).
    private var filmAffiche: (etat: EtatVolMusique, avancement: Double) {
        if let f = volFige {
            let r = PlanVolMusique.etatFige(f, pageTuile: pageTuile)
            return (EtatVolMusique(cible: r.avancement, enVol: r.etat.enVol && !reduit), r.avancement)
        }
        return (EtatVolMusique(cible: vol.cible, enVol: vol.enVol && !reduit), vol.cible)
    }

    /// Le rang de la bande à l'écran : celui de la page regardée, ou, dans un vol figé, un rang entre deux pages.
    private var rangAffiche: Double {
        volFige.flatMap { $0.rang(bande) } ?? Double(index)
    }

    @ViewBuilder private func couche(_ taille: CGSize) -> some View {
        if let film = placementsFilm, let tuile = zones[.tuile], let ambient = zones[.ambient] {
            let affiche = filmAffiche
            // La même condition que le glow de l'Ambient (tâche #73 : gardé, assoupi, en pause).
            let glow = PlanDecorMusical.fondPochette((sceneMusicale ?? .depuis(d.now)).phase, choregraphie,
                                                     couleurs: !coverColors.isEmpty)
            Color.clear
                .modifier(VolMusiqueCouche(
                    avancement: affiche.etat.cible, enVol: affiche.etat.enVol, taille: taille, tuile: tuile, ambient: ambient,
                    placementsTuile: film.tuile, placementsAmbient: film.ambient,
                    p: p, pAmbient: glow ? p.legibleOver(coverColors, dark: coverDark) : p, glow: glow,
                    now: d.now, lyrics: showLyrics ? lyrics : nil, position: position, levels: levels, dynamism: dynamism))
                .frame(width: taille.width, height: taille.height)
                .environment(\.teintePochette, TeintePochette(couleurs: coverColors))
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .bottom) {
                // La bande ET le film de la musique dans la MÊME porte : le film et le glissement partent ensemble, par le même
                // ressort (AGENTS.md : « une seule spring »). Le film est peint au-dessus de la bande, jamais dedans.
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        ForEach(Array(bande.enumerated()), id: \.element.id) { rang, pg in
                            page(pg).frame(width: w, height: geo.size.height)
                                .coordinateSpace(name: CoordonneesMur.page)
                                .environment(\.pageDuMur, pg)
                                .environment(\.pointeurGrille, pointeur)
                                .environment(\.animationsVivantes, vivantes.anime(pg, appVisible: appVisible))
                                // Sous « Réduire » : les pages s'empilent et se fondent l'une dans l'autre (cf `PageCarrousel`).
                                .pageDuCarrousel(regardee: pg == (volFige?.vers ?? regardee),
                                                 visible: volFige.map { pg == $0.depuis || pg == $0.vers } ?? vivantes.contient(pg),
                                                 rang: rang, largeur: w, fondu: volFige?.avancement)
                        }
                    }
                    .environment(\.volMusique, filmAffiche.etat)
                    .frame(width: w, alignment: .leading)
                    .decalageBande(rang: rangAffiche, largeur: w)
                    .onPreferenceChange(ZonesMusiqueCle.self) { zones = $0 }

                    couche(geo.size)
                }
                // La bande glisse quand on CHANGE de page (la clé est la page, jamais son rang : audit A5)…
                .porte(.murPages, value: courante)
                // …et quand une page du mur arrive ou s'en va, la bande se recompose et son décalage suit dans la même mise à jour,
                // sans mouvement : la page regardée ne bouge pas d'un pixel (les pages qui arrivent sont hors de l'écran). Posé
                // APRÈS la porte, comme avant le film : c'est lui qui a le dernier mot quand les deux changent ensemble.
                .secQuand(pages, raison: "carrousel : une page arrive ou s'en va, la page regardée ne bouge pas")

                // Les points : un point de plus ou de moins, le point actif qui se pose, avec la même douceur que la bande (A6).
                Group {
                    if pages.count > 1 { dots.apparition(.fondu) }
                }
                .porte(.murPoints, value: PointsCarrousel(nombre: pages.count, actif: actif))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onAppear {
            regarder(initial.flatMap { pages.contains($0) ? $0 : nil } ?? pages[0])
            wheel.onCloseDetail = { onCloseDetail() }
            wheel.onTirage = { onTirage($0) }
            wheel.detailOpen = detailOpen
            wheel.rechercheActive = moletteGelee
            wheel.start()
            brancherLaNavigation()
            keys.onCloseDetail = { onCloseDetail() }
            keys.onDismissDetail = { onDismissDetail() }
            keys.detailOpen = detailOpen
            keys.start()
            geste.demarrer()
            wheel.arrangement = arrangement; keys.arrangement = arrangement
            appui.actif = !detailOpen && !arrangement
            appui.demarrer()
            // Un raccourci global pressé pendant le briefing (⌥⌘P) : la demande attendait, le carrousel la sert en arrivant.
            // Jamais pendant le mode « arranger » (M12).
            if PortePagesDuMur.servir(arrangement: arrangement),
               let demandee = RegistreUnites.pages.first(where: { $0.demandeeEnAttente(injections) }) { goTo(demandee.id) }
        }
        // Pendant le mode « arranger », aucune demande de page n'est servie (M12, `PortePagesDuMur`) : la page ne glisse pas
        // sous les cartes qu'on range, la carte ouverte n'est pas fermée pour rien.
        .onReceive(NotificationCenter.default.publisher(for: .pageDemandeeParUnRaccourciGlobal)) { n in
            guard let page = n.object as? DashPage, PortePagesDuMur.servir(arrangement: arrangement) else { return }
            geste.noter()   // ⌥⌘P est un raccourci GLOBAL : le moniteur de la fenêtre ne le voit pas, c'est pourtant un geste
            onDismissDetail()
            goTo(page)
        }
        // Un raccourci « page » (bouton de l'en-tête ou carte de raccourcis) : même chemin que ⌥⌘P, fermeture DURE de la
        // carte ouverte puis glissement. Jamais une page atteinte derrière une carte restée ouverte.
        .onReceive(NotificationCenter.default.publisher(for: .pageDuMurDemandee)) { n in
            guard let page = n.object as? DashPage else { return }
            PortePagesDuMur.ouvrir(page, arrangement: arrangement, fermer: onDismissDetail, aller: goTo)
        }
        // Le mode « arranger » oublié se ferme seul (M6) : UNE attente jusqu'à l'échéance du plan, réévaluée au réveil (un geste
        // a pu la repousser) ; aucune boucle hors du mode (la tâche s'arrête quand il se ferme).
        .task(id: arrangement) {
            guard arrangement else { return }
            let ouverture = Date()
            while !Task.isCancelled {
                let dernier = [geste.dernier, ActiviteArrangement.derniere].compactMap { $0 }.max()
                switch PlanFermetureArrangement.decider(ouvertA: ouverture, dernierGeste: dernier, maintenant: Date()) {
                case .fermer:
                    onFermerArrangement()
                    return
                case .attendre(let echeance):
                    try? await Task.sleep(for: .seconds(max(1, echeance.timeIntervalSinceNow)))
                }
            }
        }
        // La page regardée anime aussitôt ; la quittée finit son glissement puis s'arrête (cf `PagesVivantes`).
        // `.task(id:)` annule l'attente d'un changement précédent : des tapes rapprochées gardent leurs pages
        // vivantes jusqu'à 0,9 s après la dernière, jamais une page figée en plein glissement.
        // La page regardée, pour l'appui long (boîte non observée : rien ne se redessine) et pour « Partager mon mur ».
        .onChange(of: regardee, initial: true) { _, page in noterRegardee(page) }
        .task(id: courante) {
            vivantes.regarder(regardee)
            try? await Task.sleep(for: PagesVivantes.delaiGlissement)
            guard !Task.isCancelled else { return }
            vivantes.poser(sur: regardee)
            // La page disparue a fini de sortir : la bande se resserre, sans mouvement (plus personne ne la regarde, et elle
            // est APRÈS le Dashboard : aucune page de l'écran ne bouge).
            if bandeFigee != nil {
                Mouvement.sec(raison: "carrousel : la page disparue sort de la bande, après son glissement") { bandeFigee = nil }
            }
        }
        .onChange(of: moletteGelee) { _, v in wheel.rechercheActive = v }
        // La page 2 du mur apparaît ou disparaît (un rangement, une alerte) : la personne reste sur SA page (identité,
        // jamais le rang). Si c'est la page regardée qui s'en va, elle reste dans la bande le temps de glisser vers le Dashboard.
        .onChange(of: pages) { ancien, nouvelles in
            brancherLaNavigation()
            guard let vue = courante, !nouvelles.isEmpty else { return }
            if let i = nouvelles.firstIndex(of: vue) { rangRegarde = i; return }
            var figee = nouvelles
            figee.insert(vue, at: min(max(rangRegarde, 0), figee.count))
            let cible = nouvelles.contains(.dashboard) ? DashPage.dashboard : nouvelles[0]
            bandeFigee = figee
            rangRegarde = figee.firstIndex(of: cible) ?? 0
            Mouvement.changer(.page) {
                vol = PlanVolMusique.apres(vol, de: courante, vers: cible, pageTuile: pageTuile)
                courante = cible
            }
        }
        // Bascule auto (Ambient ↔ Dashboard) : la page suit le contexte (`autoTarget`) sauf si quelqu'un vient de faire un
        // geste dans la fenêtre (< 30 s), qu'une carte est ouverte ou qu'une recherche est en cours. Elle se rejoue à la
        // fin du silence et à la levée d'un gel. Le POINTEUR au-dessus de la fenêtre ne compte plus : sa souris reste
        // posée sur le mur, et la page ne suivait plus jamais la musique (27/11).
        .onChange(of: autoTarget) { _, _ in appliquerLAuto() }
        .onChange(of: finDuSilence) { _, _ in appliquerLAuto() }
        .onChange(of: rechercheEnCours) { _, enCours in if !enCours, basculeEnAttente { appliquerLAuto() } }
        .onChange(of: detailOpen) { _, v in
            wheel.detailOpen = v; keys.detailOpen = v   // mode détail
            appui.actif = !v && !arrangement
            if !v, basculeEnAttente { appliquerLAuto() }
        }
        // Le mode « arranger » (#72) : molette et clavier rendus à l'arrangeur, appui long désarmé, et le mur se range sur le
        // Dashboard (depuis l'Ambient ou une page d'unité, c'est là qu'on retrouve ce qu'on vient de ranger en sortant).
        .onChange(of: arrangement) { _, v in
            wheel.arrangement = v; keys.arrangement = v
            appui.actif = !v && !detailOpen
            if v { goTo(.dashboard) }
            // À la sortie (« Terminé », Échap, fermeture seule) : le mode avait rangé le carrousel sur le Dashboard, la bascule
            // se réévalue (M9). Sans cela, rien ne la réarmait (la cible n'avait pas changé pendant le mode) et le mur restait
            // sur le Dashboard alors que la musique jouait. Le geste « Terminé » compte : elle attend le silence.
            if !v, PlanAutoBascule.aReevaluerALaSortieDuMode(cible: autoTarget, regardee: regardee, pages: pages) {
                basculeEnAttente = true
                appliquerLAuto()
            }
        }
        .onChange(of: gelArrangement) { _, gele in if !gele, basculeEnAttente { appliquerLAuto() } }
        .onChange(of: PresenceApp.partage.visible) { _, visible in appVisible = visible }
        .onDisappear { wheel.stop(); keys.stop(); geste.arreter(); appui.arreter() }
    }

    /// Aller à une page (tuile Agents, etc.) : même glissement que la molette et les points.
    private func goTo(_ page: DashPage) {
        guard pages.contains(page) else { return }
        Mouvement.changer(.page) { regarder(page) }
    }

    /// Exécute la décision du plan pur (`PlanAutoBascule`) : la vue n'a rien à y décider. `Date()` est lu ICI, une seule
    /// fois, et passé au plan : l'horloge reste une entrée.
    private func appliquerLAuto() {
        let decision = PlanAutoBascule.decider(.init(
            cible: autoTarget, regardee: regardee, pages: pages, carteOuverte: detailOpen,
            rechercheEnCours: rechercheEnCours, arrangement: gelArrangement || arrangement,
            dernierGeste: geste.dernier, maintenant: Date()))
        switch decision {
        case .rienAFaire:
            basculeEnAttente = false
            geste.annulerReveil()
        case .aller(let page):
            basculeEnAttente = false
            geste.annulerReveil()
            regarder(page)
        case .attendreLeSilence(let echeance):
            basculeEnAttente = true
            geste.reveiller(a: echeance) { finDuSilence += 1 }
        case .gele:
            basculeEnAttente = true
            geste.annulerReveil()
        }
    }

    /// Hors de `body` : une ligne de plus dans sa fermeture, et le compilateur renonce à typer toute la vue.
    private func noterRegardee(_ page: DashPage?) {
        pointeur.regarder(page)
        if let page { FenetrePartage.pageRegardee = page }
    }

    /// Regarder une page : l'identité et son rang dans la bande (le rang sert si la page disparaît sous les yeux).
    private func regarder(_ page: DashPage) {
        // Le film de la musique part dans la MÊME mise à jour que la page regardée (donc dans la transaction animée de la bande).
        vol = PlanVolMusique.apres(vol, de: courante, vers: page, pageTuile: pageTuile)
        courante = page
        rangRegarde = bande.firstIndex(of: page) ?? 0
    }

    /// Branche la molette et le clavier sur les pages D'AUJOURD'HUI : leurs rappels captent la vue telle qu'elle est à cet
    /// instant, donc ils se rebranchent à chaque changement des pages (sinon ils navigueraient dans les pages d'avant).
    private func brancherLaNavigation() {
        wheel.onStep = { step($0) }
        keys.pageCount = pages.count
        keys.onGoTo = { i in
            guard !pages.isEmpty else { return }
            let cible = pages[min(max(i, 0), pages.count - 1)]
            Mouvement.changer(.page) { regarder(cible) }
        }
        keys.onStep = { step($0) }
        // La racine résout la carte sous le doigt avec SON mur d'aujourd'hui ; la boîte du pointeur est lue au déclenchement,
        // au point du `mouseDown` (jamais au seul survol : un doigt n'en a pas).
        let pointeur = self.pointeur, appuiLong = onAppuiLong
        appui.declencher = { appuiLong(pointeur.appui(en: $0)) }
    }

    /// Le toucher d'une tuile du mur : la page d'une unité quand elle le déclare (la tuile Agents n'a pas de détail en
    /// surimpression, c'est une PAGE du carrousel : pas d'overlay, pas de fenêtre), sinon sa carte.
    private func ouvrirDepuisLeMur(_ source: SourceCarte) {
        if let cible = RegistreUnites.pages.first(where: { $0.tuilesQuiYMenent.contains(source.kind) }) {
            goTo(cible.id)
        } else {
            onOpen(source)
        }
    }

    @ViewBuilder private func page(_ pg: DashPage) -> some View {
        if pg == .dashboard || pg == .murSuite {
            let montre = (affichage ?? .reference(disposition)).page(pg == .dashboard ? .premiere : .seconde)
            DashboardScene(p: p, d: d, ns: ns,
                           monitorBlind: monitorBlind, feedStale: feedStale, feedAgeSeconds: feedAgeSeconds,
                           probeFault: probeFault, probesSuspect: probesSuspect,
                           probeFaultRelaunch: probeFaultRelaunch,
                           coverColors: coverColors, dynamism: dynamism, levels: levels,
                           onControl: onControl,
                           onOpen: ouvrirDepuisLeMur,
                           modules: modules, placements: montre.placements,
                           entete: entete, goal: goal, grille: montre.grille)
        } else if pg == .ambient {
            AmbientScene(p: p, d: d, ns: ns, coverColors: coverColors, coverDark: coverDark,
                         dynamism: dynamism, levels: levels,
                         lyrics: lyrics, position: position,
                         showLyrics: showLyrics, parolesEnAttente: parolesEnAttente, onToggleLyrics: onToggleLyrics,
                         lyricsOffset: lyricsOffset, onNudgeLyrics: onNudgeLyrics,
                         onControl: onControl,
                         onPageDuMur: { goTo($0) },
                         onOpen: ouvrirDepuisLeMur,
                         monitorBlind: monitorBlind, feedStale: feedStale,
                         probeFault: probeFault, probesSuspect: probesSuspect,
                         panneau: affichage?.panneauMusique, modules: modules, goal: goal)
                .environment(\.questionParoles, questionParoles)
        } else if let unite = RegistreUnites.page(pg) {
            unite.contenu(ContextePage(p: p, d: d, ns: ns, entete: entete,
                                       visible: appVisible && regardee == pg, courante: regardee == pg,
                                       detailOuvert: detailOpen, onOpen: onOpen, injections: injections))
                .contenuPlein()
                .modifier(EntreeDuMur(rang: 0))
                .background(p.bg)
        }
    }

    private func step(_ d: Int) {
        // Cyclage (comme ⌃Tab d'un navigateur) : après la dernière page on revient à la
        // première, et inversement. Permet d'enchaîner les taps sans rester bloqué au bout.
        guard pages.count > 0 else { return }
        regarder(pages[(actif + d + pages.count) % pages.count])
    }

    private var dots: some View {
        HStack(spacing: 9) {
            ForEach(pages.indices, id: \.self) { i in
                Capsule()
                    .fill(i == actif ? p.accent : p.textDim.opacity(0.35))
                    .frame(width: i == actif ? 18 : 7, height: 7)
                    .apparition(.fondu)
                    .onTapGesture { regarder(pages[i]) }
            }
        }
        .padding(.bottom, 12)
    }
}

/// Ce que montrent les points : combien, et lequel est posé. La valeur de la porte `murPoints`.
private struct PointsCarrousel: Equatable {
    let nombre: Int
    let actif: Int
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// Écoute la molette/scroll via un MONITEUR d'événements (pas un calque) → ne
// bloque ni les clics ni les boutons. Un cran = une page (débounce → snap).
final class WheelNav: @unchecked Sendable {
    var onStep: ((Int) -> Void)?
    var onCloseDetail: (() -> Void)?
    var detailOpen = false          // mis à jour par PagedDashboard.onChange
    /// Recherche en cours sur la page Agents : la molette ne change plus de page (la frappe partirait avec).
    var rechercheActive = false
    /// Le mur s'arrange (#72) : ni la molette ni les boutons latéraux ne changent de page, et aucune lampe ne se règle.
    var arrangement = false
    /// Une vue web est en grand (`PleinCadreNatif`) : molette et balayages vont à elle, jamais à la page ni à la carte.
    var pleinCadre: () -> Bool = { MainActor.assumeIsolated { PleinCadreNatif.partage.ouvert } }
    /// Le geste vertical d'une carte (`RetourVertical`) la fait suivre un peu : part du seuil signée, puis 0 quand il lâche.
    var onTirage: ((CGFloat) -> Void)?
    private var vertical = RetourVertical()
    private var numeroTirage = 0
    private var token: Any?
    private var accum: CGFloat = 0
    /// Un retour a déjà été rendu pour le glissé en cours (réarmé à son début).
    private var retourDuGeste = false
    private var last = Date.distantPast

    private let minInterval: TimeInterval = 0.45   // délai mini entre deux pages

    func start() {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .otherMouseDown]) { [weak self] e in
            guard let self else { return e }
            return self.traiter(e)
        }
    }

    /// Le tri d'un événement (testé avec des événements fabriqués) : l'événement à laisser passer, ou nil s'il est pris.
    func traiter(_ e: NSEvent) -> NSEvent? {
            // Pendant le mode « arranger » : tout passe, rien ne change de page (M12).
            if self.arrangement { return e }

            // BOUTONS LATÉRAUX de la souris (précédent/suivant) — nav fiable sur toute
            // souris, contrairement à la molette horizontale (trackpad seulement).
            // bouton 3 = précédent (ou retour si carte ouverte) ; bouton 4 = suivant.
            if e.type == .otherMouseDown {
                if e.buttonNumber == 3 {
                    if self.detailOpen { let c = self.onCloseDetail; DispatchQueue.main.async { c?() } }
                    else { let s = self.onStep; DispatchQueue.main.async { s?(-1) } }
                    return nil
                }
                if e.buttonNumber == 4 {
                    if self.detailOpen { let c = self.onCloseDetail; DispatchQueue.main.async { c?() } }
                    else { let s = self.onStep; DispatchQueue.main.async { s?(1) } }
                    return nil
                }
                return e
            }

            if self.pleinCadre() { return e }
            if e.momentumPhase != [] { return e }   // ignore l'inertie
            // Une molette sur une AUTRE fenêtre (popover « Sessions récentes », réglages) n'est pas pour le mur.
            if let w = e.window, let mur = MainActor.assumeIsolated({ FenetreMurale.fenetre }), w !== mur { return e }

            // DÉTAIL OUVERT : le VERTICAL défile le contenu de la carte (on propage) ;
            // un HORIZONTAL franc = retour à l'accueil (rétracte la carte).
            if self.detailOpen {
                // Un nouveau geste se réarme QUEL QUE SOIT l'axe de son premier événement : commencé
                // vertical puis tourné horizontal, il doit pouvoir rendre son retour (revue Codex 15/10).
                if e.phase == .began { self.accum = 0; self.retourDuGeste = false }
                if abs(e.scrollingDeltaX) <= abs(e.scrollingDeltaY) {
                    self.retourParLaMolette(e)
                } else {
                    let th: CGFloat = e.hasPreciseScrollingDeltas ? 60 : 1
                    self.accum += e.scrollingDeltaX
                    // UN retour par glissé (trackpad : un geste a un début) : un glissé lent qui dure
                    // ne remonte pas deux niveaux (sortir d'un dossier PUIS fermer la carte).
                    if abs(self.accum) >= th, !self.retourDuGeste,
                       Date().timeIntervalSince(self.last) > self.minInterval {
                        self.accum = 0; self.last = Date()
                        if e.phase != [] { self.retourDuGeste = true }
                        let close = self.onCloseDetail
                        DispatchQueue.main.async { close?() }
                    }
                }
                return e   // toujours propager → le ScrollView du détail défile
            }

            // ACCUEIL : la molette NAVIGUE entre les pages (la personne préfère ça aux raccourcis
            // clavier laggy). Axe dominant, 1 cran = 1 page, snap.
            if self.rechercheActive { return e }
            // V1.7 : sur une lampe ou un volet, la molette VERTICALE règle (±5 %, `RelaisMaison`) au lieu de tourner la page.
            // (On passe des nombres, non l'événement : `NSEvent` n'est pas Sendable.)
            let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY, precis = e.hasPreciseScrollingDeltas
            if MainActor.assumeIsolated({ RelaisMaison.partage.molette(dx: dx, dy: dy, precis: precis) }) { return nil }
            // Une zone qui défile en vertical sous le pointeur (la page Statistiques) garde la molette verticale ; partout
            // ailleurs, et pour tout geste horizontal, le cran tourne la page.
            if abs(dy) >= abs(dx), Self.defileEnVertical(fenetre: e.window, point: e.locationInWindow) { return e }
            let delta = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : -e.scrollingDeltaY
            guard delta != 0 else { return e }
            let threshold: CGFloat = e.hasPreciseScrollingDeltas ? 60 : 1
            if e.phase == .began { self.accum = 0 }
            self.accum += delta
            if abs(self.accum) >= threshold, Date().timeIntervalSince(self.last) > self.minInterval {
                let dir = self.accum > 0 ? 1 : -1
                self.accum = 0; self.last = Date()
                let step = self.onStep
                DispatchQueue.main.async { step?(dir) }
            }
            if e.phase == .ended || e.phase == .cancelled { self.accum = 0 }
            return e
    }

    func stop() { if let token { NSEvent.removeMonitor(token); self.token = nil } }

    /// Carte ouverte, geste vertical : revenir d'UN niveau, comme le bouton « Retour », quand rien sous le pointeur ne défile.
    /// L'événement continue toujours son chemin (la zone défilante le reçoit).
    private func retourParLaMolette(_ e: NSEvent) {
        guard !rechercheActive else { return }
        let fenetre = e.window, point = e.locationInWindow
        let fini = e.phase == .ended || e.phase == .cancelled
        let decision = vertical.traiter(.init(
            dy: e.scrollingDeltaY, precis: e.hasPreciseScrollingDeltas, debut: e.phase == .began, fin: fini,
            avecPhase: e.phase != [], instant: ProcessInfo.processInfo.systemUptime,
            delaiEcoule: Date().timeIntervalSince(last) > minInterval),
            peutDefiler: { dy in MainActor.assumeIsolated { ZonesDeMolette.occupee(fenetre: fenetre, point: point, dy: dy) } })
        switch decision {
        case .rien: break
        case .suivre(let part):
            tirer(part)
            // Une molette de souris n'annonce pas sa fin : le silence la vaut.
            if e.phase == [] {
                let numero = numeroTirage
                DispatchQueue.main.asyncAfter(deadline: .now() + RetourVertical.silence) { [weak self] in
                    guard let self, self.numeroTirage == numero else { return }
                    self.tirer(0)
                }
            }
        case .relacher: tirer(0)
        case .retour:
            // Un seul retour par geste, quel que soit l'axe qui l'a déjà rendu.
            if e.phase != [] {
                if retourDuGeste { return }
                retourDuGeste = true
            }
            last = Date()
            numeroTirage += 1
            let close = onCloseDetail
            DispatchQueue.main.async { close?() }
        }
    }

    private func tirer(_ part: CGFloat) {
        numeroTirage += 1
        let tirage = onTirage
        DispatchQueue.main.async { tirage?(part) }
    }

    /// Le pointeur est au-dessus d'un `NSScrollView` dont le contenu dépasse : la molette verticale y défile, elle ne
    /// tourne pas la page. Sur la barre d'en-tête, entre deux cartes ou sur une page qui tient dans l'écran, il n'y en a
    /// aucun, donc la page tourne.
    static func defileEnVertical(fenetre: NSWindow?, point: NSPoint) -> Bool {
        MainActor.assumeIsolated {
            guard let contenu = fenetre?.contentView, let parent = contenu.superview else { return false }
            return defileEnVertical(vue: contenu.hitTest(parent.convert(point, from: nil)))
        }
    }

    @MainActor static func defileEnVertical(vue: NSView?) -> Bool {
        var courante = vue
        while let v = courante {
            if let zone = v as? NSScrollView, let document = zone.documentView,
               document.frame.height > zone.contentView.bounds.height + 1 { return true }
            courante = v.superview
        }
        return false
    }
}

// Raccourcis clavier façon navigateur pour changer de page/onglet (demande : « copier
// les raccourcis natifs des navigateurs »). ⌘1/2/3 = page directe ; ⌃Tab / ⌃⇧Tab =
// suivant/précédent ; ⌘⇧[ / ⌘⇧] = précédent/suivant ; ⌘← ferme le détail.
final class KeyNav: @unchecked Sendable {
    var pageCount = 1
    var onGoTo: ((Int) -> Void)?
    var onStep: ((Int) -> Void)?
    var onCloseDetail: (() -> Void)?
    var onDismissDetail: (() -> Void)?
    var detailOpen = false
    /// Le mur s'arrange (#72) : les touches sont à l'arrangeur, aucune ne change de page.
    var arrangement = false
    /// Une vue web est en grand (`PleinCadreNatif`) : toutes les touches sont à l'écran distant.
    var pleinCadre: () -> Bool = { MainActor.assumeIsolated { PleinCadreNatif.partage.ouvert } }
    private var token: Any?

    func start() {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            return self.traiter(e)
        }
    }

    /// Le tri d'une touche (testé avec des événements fabriqués) : l'événement à laisser passer, ou nil s'il est pris.
    func traiter(_ e: NSEvent) -> NSEvent? {
            // Pendant le mode « arranger » : toutes les touches vont à l'arrangeur, aucune ne change de page (M12).
            if self.arrangement || self.pleinCadre() { return e }
            let m = e.modifierFlags
            let cmd = m.contains(.command), ctrl = m.contains(.control), shift = m.contains(.shift)
            let chars = e.charactersIgnoringModifiers ?? ""

            // Avant un changement de page : fermeture DURE (pas « un niveau », sinon on sortirait d'un
            // dossier de « Tous les projets » et la page changerait derrière la carte restée ouverte).
            let close = self.detailOpen ? self.onDismissDetail : nil
            let goTo = self.onGoTo, step = self.onStep, closeDetail = self.onCloseDetail

            // ⌘1…9 → page directe (comme les onglets de navigateur sur macOS).
            if cmd, !ctrl, let n = Int(chars), n >= 1, n <= self.pageCount {
                DispatchQueue.main.async { close?(); goTo?(n - 1) }; return nil
            }
            // ⌃Tab / ⌃⇧Tab → onglet suivant / précédent (standard navigateur).
            if ctrl, e.keyCode == 48 {
                let dir = shift ? -1 : 1
                DispatchQueue.main.async { close?(); step?(dir) }; return nil
            }
            // ⌘⇧[ / ⌘⇧] → précédent / suivant (Safari/Chrome macOS).
            if cmd, shift, chars == "[" || chars == "{" { DispatchQueue.main.async { close?(); step?(-1) }; return nil }
            if cmd, shift, chars == "]" || chars == "}" { DispatchQueue.main.async { close?(); step?(1) }; return nil }
            // ⌘← → revenir (ferme le détail), comme « page précédente » d'un navigateur.
            // Une touche TENUE ne remonte qu'un niveau : la répétition est avalée.
            if self.detailOpen, cmd, e.keyCode == 123 {
                if !e.isARepeat { DispatchQueue.main.async { closeDetail?() } }
                return nil
            }

            return e
    }

    func stop() { if let token { NSEvent.removeMonitor(token); self.token = nil } }
}
