import AppKit
import Observation
import MonitorEngine

// MARK: - La session d'arrangement d'UNE surface (#72, A2a)
//
// Ce que la personne a sous la main pendant qu'elle range : l'onglet regardé, la carte choisie, la carte « en main » (clavier),
// la page du bac, le glisser en cours (A2b). Elle vit dans la vue qui arrange (`ArrangerMurVue`, un `@State`), jamais dans le
// modèle partagé du mur : celui-ci ne porte que le gel (`ModeleDispositionMur.arrangementsOuverts`) et les relectures. Chaque geste passe par le modèle
// (`appliquer` : relecture du dehors, fichier, refus en phrase) ; la session ne décide rien de ce qui est permis.

@MainActor
@Observable
final class SessionArranger {
    let mur: ModeleDispositionMur
    /// Le mur ou la fenêtre de Réglages (A3) : chaque surface a SA session, jamais partagée ; seul le modèle est commun.
    let surface: SurfaceArranger
    private(set) var onglet: PageMur
    private(set) var choisie: WidgetRef?
    /// La carte choisie est « en main » : les flèches la déplacent au lieu de choisir la voisine.
    private(set) var enMain = false
    var pageBac = 0
    /// Les relectures du dehors déjà dites (ou rendues caduques par un geste) : au-delà, le bandeau le dit.
    private(set) var relecturesVues: Int

    @ObservationIgnored private var jetonClavier: Any?
    @ObservationIgnored private let fenetre: () -> NSWindow?
    /// La fenêtre qui porte la vue, quand la vue la connaît (les Réglages la lisent de leur hôte, `HoteFenetreArranger`) :
    /// elle prime sur `fenetre`. Faible : la fenêtre fermée ne reste pas retenue par une session.
    @ObservationIgnored weak var fenetreHote: NSWindow?

    /// `onglet` : la page à montrer quand aucune carte n'est choisie (ou que la carte est hors du mur) ; la page de la carte
    /// choisie sinon.
    init(mur: ModeleDispositionMur, choisie: WidgetRef? = nil, onglet: PageMur? = nil, surface: SurfaceArranger = .mur,
         fenetre: @escaping () -> NSWindow? = { FenetreMurale.fenetre }) {
        self.mur = mur
        self.surface = surface
        self.fenetre = fenetre
        let pose = choisie.flatMap { mur.disposition.pose($0) }
        let demandee = onglet.flatMap { $0 == .masque ? nil : $0 } ?? .premiere
        let page = pose?.page ?? demandee
        self.onglet = page == .masque ? demandee : page
        self.choisie = page == .masque ? nil : pose?.ref
        self.relecturesVues = mur.relectures
    }

    // MARK: Ce que montre la surface

    var placements: [Placement] { mur.disposition.placements(page: onglet) }
    var bac: [WidgetRef] { PlanArranger.bac(mur.disposition) }
    /// Les cartes en alerte effective : elles prendront la grande case en sortant du mode (pastille).
    var enAlerte: Set<WidgetRef> { Set(mur.alertesEffectives.map(\.ref)) }

    /// Un geste annulé au lâcher parce que le mur a changé pendant (M1) : sa phrase, jusqu'au prochain geste ou choix.
    private(set) var annonce: String?
    static let phraseMurChangePendantLeGeste = L("Le mur a changé pendant le geste : rien n'a bougé.")

    var phrase: PlanArranger.Phrase {
        PlanArranger.phrase(erreur: mur.erreurEcriture, glisser: glisser?.verdict.phrase, refus: annonce ?? mur.dernierRefus,
                            relecture: mur.relectures != relecturesVues ? mur.phraseRelecture : nil,
                            choisie: choisie, enMain: enMain)
    }

    // MARK: Le glisser (A2b)

    /// Le geste en cours. Il change à chaque mouvement du pointeur : seules les vues du geste le lisent (le calque de
    /// l'ombre, la phrase, les onglets), jamais la grille. Rien n'est écrit tant qu'il dure.
    struct Glisser: Equatable {
        let source: PlanGlisser.Source
        /// Points du repère de l'arrangeur (`ArrangerMurVue.espace`).
        let depart: CGPoint
        var point: CGPoint
        /// Carte : où elle a été saisie, depuis le coin haut-gauche de SA CASE (`EditionMur.caseVisee`).
        let prise: CGSize
        /// Le compteur de relectures au départ : s'il change, le mur n'est plus celui qu'on tenait, le geste est annulé.
        let relectures: Int
        /// La génération du rangement au départ (M1) : tout changement venu d'ailleurs (Réglages, plugin) l'avance.
        var generation = 0
        var verdict: PlanGlisser.Verdict
        var translation: CGSize { CGSize(width: point.x - depart.x, height: point.y - depart.y) }
    }

    private(set) var glisser: Glisser?
    /// Ce que la main tient, sans le point : change au début et à la fin du geste seulement (les puces du bac, les zones des
    /// cartes le lisent sans repasser à chaque mouvement).
    private(set) var sourceGlissee: PlanGlisser.Source?
    /// Un geste annulé en vol (relecture, Échap) : la main est encore posée, la suite de CE geste ne relance rien.
    @ObservationIgnored private(set) var attendreLeLacher = false
    /// Les cadres mesurés par la vue (grille, onglets) : un changement rejuge le geste en cours.
    @ObservationIgnored var reperes = PlanGlisser.Reperes() {
        didSet { if reperes != oldValue, var g = glisser { g.verdict = juger(g); glisser = g } }
    }

    /// Le pointeur a bougé de plus de 8 pt (`PlanAppuiLong.tolerance`) : la main prend `source`. Refusé pendant un autre
    /// geste, après une annulation (jusqu'au lâcher), ou pour une carte qui n'est plus où on la croyait.
    func commencerGlisser(_ source: PlanGlisser.Source, depart: CGPoint, prise: CGSize = .zero) {
        guard glisser == nil, !attendreLeLacher, let pose = mur.disposition.pose(source.ref) else { return }
        switch source {
        case .bac: guard pose.page == .masque else { return }
        case .carte, .coin:
            guard pose.page == onglet else { return }
            if choisie != source.ref { choisir(source.ref) }
        }
        mur.effacerRefus()
        annonce = nil
        noterActivite()
        relecturesVues = mur.relectures
        var g = Glisser(source: source, depart: depart, point: depart, prise: prise, relectures: mur.relectures,
                        generation: mur.generation, verdict: PlanGlisser.dehors(source))
        g.verdict = juger(g)
        glisser = g
        sourceGlissee = source
    }

    func suivreGlisser(_ point: CGPoint) {
        guard var g = glisser else { return }
        guard mur.relectures == g.relectures else { annulerGlisser(); return }
        guard point != g.point else { return }
        noterActivite()
        g.point = point
        g.verdict = juger(g)
        glisser = g
    }

    /// Le lâcher : UN geste passé au modèle (qui écrit, ou dit son refus), rien si le verdict ne lâche rien.
    func finirGlisser(_ point: CGPoint? = nil) {
        attendreLeLacher = false
        if let point { suivreGlisser(point) }
        guard let g = glisser else { return }
        glisser = nil; sourceGlissee = nil
        guard mur.relectures == g.relectures else { return }
        // Le rangement a changé pendant le geste (Réglages, plugin déclaré) : la carte a pu changer de page ou de case, la cible
        // jugée au départ ne vaut plus rien. Rien n'est lâché, et c'est dit (M1, revue AVAL #72).
        guard mur.generation == g.generation else {
            if g.verdict.lacher != nil { annonce = Self.phraseMurChangePendantLeGeste }
            return
        }
        guard let lacher = g.verdict.lacher else { return }
        // Le même contrôle, APRÈS la relecture du dehors que fait le modèle avant le geste (R3, re-revue Codex #72) : un mur.json
        // réécrit juste avant le lâcher n'est vu qu'à ce moment-là, et le dépôt n'est jamais rejoué sur ce nouveau mur.
        let joue = mur.sousGeneration(g.generation) {
            switch lacher {
            case .deposer(let ref, let c, let l):
                geste { mur.deposer(ref, colonne: c, ligne: l) }
            case .forme(let ref, let c, let l):
                geste { mur.changerFormeParLaMain(ref, colonnes: c, lignes: l) }
            case .poser(let ref, let page, let c, let l):
                geste { mur.poserDepuisLeBac(ref, page: page, colonne: c, ligne: l) }
                if mur.disposition.pose(ref)?.page == onglet { choisie = ref; enMain = false }
            case .page(let ref, let page):
                allerSurPage(ref, page)
            }
        }
        if !joue { annonce = Self.phraseMurChangePendantLeGeste }
    }

    /// La carte va sur la page 1 ou 2 (lâchée sur l'onglet, ou l'action VoiceOver) : posée là, on la suit (comme la maquette),
    /// la carte reste choisie. Refusée, rien ne bouge et le modèle le dit.
    func allerSurPage(_ ref: WidgetRef, _ page: PageMur) {
        guard page != .masque else { ranger(ref); return }
        geste { mur.changerPage(ref, page: page) }
        if mur.disposition.pose(ref)?.page == page {
            onglet = page; choisie = ref; enMain = false
        }
    }

    /// Le geste est abandonné : rien n'est écrit, la main doit se lever avant d'en commencer un autre.
    func annulerGlisser() {
        guard glisser != nil else { return }
        glisser = nil; sourceGlissee = nil
        attendreLeLacher = true
    }

    /// Où la carte a été saisie, depuis le coin haut-gauche de SA CASE (repère de l'arrangeur) : `EditionMur.caseVisee` en
    /// retire ce décalage pour savoir où irait la case. Grille pas encore mesurée : sa place connue.
    func prise(_ depart: CGPoint, _ pl: Placement, geometrie g: GeometrieGrille = .mur) -> CGSize {
        let grille = reperes.grille.isNull ? ArrangerMurVue.Mesures.origineGrille : reperes.grille.origin
        let o = g.origine(colonne: pl.colonne, ligne: pl.ligne)
        return CGSize(width: depart.x - grille.x - o.x, height: depart.y - grille.y - o.y)
    }

    /// L'appui long qui a ouvert le mode, la main toujours posée (`RelaisAppuiLong`, points déjà dans le repère de
    /// l'arrangeur) : dès que la main a bougé de plus de 8 pt (`bouge`, jugé en points de la FENÊTRE par l'appelant), la carte
    /// choisie (celle qui a été appuyée) est glissée, sans lever la main, comme sur l'écran d'accueil d'iOS. Le lâcher la pose.
    func reprendreAppui(depart: CGPoint, point: CGPoint, bouge: Bool, lache: Bool) {
        if glisser == nil, bouge, let ref = choisie, let pl = placements.first(where: { $0.ref == ref }) {
            commencerGlisser(.carte(ref), depart: depart, prise: prise(depart, pl))
        }
        if lache {
            finirGlisser(point)
            mainLevee()
        } else {
            suivreGlisser(point)
        }
    }

    /// La main s'est levée (le geste du système est fini ou abandonné) : un geste encore en vol est annulé, la suivante
    /// peut commencer. Appelé APRÈS `finirGlisser` quand le lâcher a été vu.
    func mainLevee() {
        if glisser != nil { glisser = nil; sourceGlissee = nil }
        attendreLeLacher = false
    }

    /// Le verdict du geste au point courant : le `Resultat` d'essai du modèle, lu par `PlanGlisser`.
    private func juger(_ g: Glisser) -> PlanGlisser.Verdict {
        let ref = g.source.ref
        let avant = mur.disposition
        switch g.source {
        case .coin:
            guard let pose = avant.pose(ref) else { return PlanGlisser.dehors(g.source) }
            let r = PlanGlisser.rectangleTire(forme: pose.forme, translation: g.translation)
            let resultat = mur.essai { EditionMur.changerFormeParLaMain($0, ref, colonnes: r.colonnes, lignes: r.lignes, declarations: $1) }
            return PlanGlisser.verdictCoin(ref, colonnes: r.colonnes, lignes: r.lignes, avant: avant, resultat: resultat,
                                           declarees: mur.declarations[ref] ?? [])
        case .carte, .bac:
            switch PlanGlisser.cible(g.point, reperes: reperes) {
            case .dehors:
                return PlanGlisser.dehors(g.source)
            case .onglet(let page):
                let resultat = mur.essai { EditionMur.changerPage($0, ref, page: page, declarations: $1) }
                return PlanGlisser.verdictOnglet(g.source, page: page, avant: avant, resultat: resultat)
            case .grille(let p):
                if case .bac = g.source {
                    guard let c = PlanGlisser.caseSous(p) else { return PlanGlisser.dehors(g.source) }
                    let page = onglet
                    let resultat = mur.essai {
                        EditionMur.poserDepuisLeBac($0, ref, page: page, colonne: c.colonne, ligne: c.ligne, declarations: $1)
                    }
                    return PlanGlisser.verdictBac(ref, page: page, colonne: c.colonne, ligne: c.ligne, resultat: resultat)
                }
                guard let c = EditionMur.caseVisee(p, decalagePrise: g.prise) else { return PlanGlisser.dehors(g.source) }
                let resultat = mur.essai { d, _ in EditionMur.deposer(d, ref, colonne: c.colonne, ligne: c.ligne) }
                return PlanGlisser.verdictCarte(ref, colonne: c.colonne, ligne: c.ligne, avant: avant, resultat: resultat)
            }
        }
    }

    // MARK: Choisir

    func changerOnglet(_ page: PageMur) {
        guard page != .masque, page != onglet else { return }
        onglet = page
        choisie = nil; enMain = false
        // Les deux refus partent ensemble (R9) : celui du modèle et le lâcher annulé de la session.
        annonce = nil
        mur.effacerRefus()
    }

    func choisir(_ ref: WidgetRef) {
        if choisie != ref { enMain = false }
        choisie = ref
        annonce = nil
        mur.effacerRefus()
    }

    func choisirVoisine(_ sens: Int) {
        guard let ref = PlanArranger.suivante(choisie, dans: PlanArranger.ordreDeLecture(placements), sens: sens) else { return }
        choisir(ref)
    }

    func prendre() { if choisie != nil { enMain = true } }
    func lacher() { enMain = false }

    /// Le fichier a changé ailleurs (`ModeleDispositionMur.relectures`) : ce qu'on avait en main est lâché (le geste
    /// porterait sur un mur qui n'existe plus), la carte choisie reste si elle est encore sur l'onglet.
    func murRelu() {
        enMain = false
        annulerGlisser()   // le geste en vol portait sur l'ancien mur : rien n'est lâché, la relecture se dit au bandeau
        if let c = choisie, mur.disposition.pose(c)?.page != onglet { choisie = nil }
    }

    // MARK: Les gestes (tous par le modèle)

    func decaler(colonnes: Int, lignes: Int) {
        guard let ref = choisie else { return }
        geste { mur.deplacer(ref, colonnes: colonnes, lignes: lignes) }
    }

    func changerForme(_ sens: Int) {
        guard let ref = choisie else { return }
        changerForme(ref, sens: sens)
    }

    /// Les actions VoiceOver d'une carte (A3) : la carte devient la choisie, puis le MÊME geste que le clavier.
    func decaler(_ ref: WidgetRef, colonnes: Int, lignes: Int) {
        choisir(ref)
        decaler(colonnes: colonnes, lignes: lignes)
    }

    /// La forme déclarée voisine (+1 plus grande, −1 plus petite) ; au bout, rien (et rien n'est dit).
    func changerForme(_ ref: WidgetRef, sens: Int) {
        if choisie != ref { choisir(ref) }
        guard let pose = mur.disposition.pose(ref) else { return }
        guard let forme = PlanArranger.formeVoisine(pose.forme, declarees: mur.declarations[ref] ?? [], sens: sens) else { return }
        geste { mur.changerForme(ref, forme: forme) }
    }

    /// ✕ ou Suppr : la carte quitte le mur (`changerPage(.masque)`) et rejoint le bac.
    func ranger(_ ref: WidgetRef) {
        geste { mur.changerPage(ref, page: .masque) }
        if choisie == ref, mur.disposition.pose(ref)?.page == .masque { choisie = nil; enMain = false }
    }

    /// Une carte du bac touchée : posée à la première place libre de l'onglet (glisser = A2b), et choisie si elle y est.
    func poserDuBac(_ ref: WidgetRef) {
        geste { mur.changerPage(ref, page: onglet) }
        if mur.disposition.pose(ref)?.page == onglet { choisie = ref; enMain = false }
    }

    /// « Rétablir le mur par défaut » (Réglages) : un geste comme un autre, la carte choisie ne reste pas choisie ailleurs.
    func retablir() {
        geste { mur.retablir() }
    }

    private func geste(_ corps: () -> Void) {
        annonce = nil
        noterActivite()
        corps()
        relecturesVues = mur.relectures   // la relecture est derrière nous : le bandeau dit le résultat de CE geste
        if let c = choisie, mur.disposition.pose(c)?.page != onglet { choisie = nil; enMain = false }
    }

    // MARK: Le clavier

    /// Exécute une action du clavier (`PlanClavierArranger`).
    func executer(_ action: ActionClavierArranger) {
        switch action {
        case .choisir(let sens): choisirVoisine(sens)
        case .prendre: prendre()
        case .lacher: lacher()
        case .decaler(let c, let l): decaler(colonnes: c, lignes: l)
        case .forme(let sens): changerForme(sens)
        case .auBac: if let c = choisie { ranger(c) }
        case .rien: break
        }
    }

    /// Branche le clavier (moniteur LOCAL, comme `KeyNav` : seulement la fenêtre de la surface, et un champ de texte actif
    /// garde ses touches). Une touche que le mode ne prend pas continue son chemin (sur le mur, Échap sans carte en main ferme
    /// le mode par `RootView.closeDetail` ; dans les Réglages il est retenu, `SurfaceArranger.echapFermeLeMode`).
    func demarrerClavier() {
        guard jetonClavier == nil else { return }
        jetonClavier = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let code = e.keyCode, caracteres = e.charactersIgnoringModifiers ?? ""
            let m = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let majuscule = m.contains(.shift), autre = !m.isDisjoint(with: [.command, .control, .option])
            let fenetreEvt = e.window
            let consommee = MainActor.assumeIsolated { () -> Bool in
                guard let self, let hote = self.fenetreHote ?? self.fenetre(), fenetreEvt === hote,
                      !(hote.firstResponder is NSText) else { return false }
                return self.recevoirTouche(code: code, caracteres: caracteres, majuscule: majuscule, autreModificateur: autre)
            }
            return consommee ? nil : e
        }
    }

    /// Une touche de la fenêtre de la surface (le tri, testé sans événement système) : `true` si le mode la prend.
    /// Pendant un glisser ET jusqu'au lâcher d'un glisser annulé (M11, revue AVAL #72) : Échap annule (rien n'est écrit), les
    /// touches du mode attendent la main levée. Avant, après Échap le glisser était nil et Suppr rangeait la carte au bac alors
    /// que la main était encore posée.
    func recevoirTouche(code: UInt16, caracteres: String, majuscule: Bool, autreModificateur autre: Bool) -> Bool {
        if glisser != nil || attendreLeLacher {
            if code == PlanClavierArranger.Code.echap { annulerGlisser(); return true }
            return PlanClavierArranger.action(code: code, caracteres: caracteres, majuscule: majuscule,
                                              autreModificateur: autre, choisie: true, enMain: true, surface: surface) != nil
        }
        guard let action = PlanClavierArranger.action(code: code, caracteres: caracteres, majuscule: majuscule,
                                                      autreModificateur: autre, choisie: choisie != nil,
                                                      enMain: enMain, surface: surface) else { return false }
        noterActivite()
        executer(action)
        return true
    }

    /// Le mode arranger du MUR se ferme seul après `PlanFermetureArrangement.delai` sans geste (M6) : chaque geste de la session
    /// le repousse. Le moniteur du mur (`SuiviGeste`) peut ne pas voir un événement qu'un autre moniteur avale (l'appui long
    /// tenu, une touche du mode) : la session le note elle-même. Les Réglages n'ont pas ce délai.
    private func noterActivite() {
        if surface == .mur { ActiviteArrangement.noter() }
    }

    func arreterClavier() {
        if let j = jetonClavier { NSEvent.removeMonitor(j); jetonClavier = nil }
    }
}

// MARK: - Ce que le mode « arranger » du MUR pose en entrant et retire en sortant (M8, revue AVAL #72)

/// Le gel du mur (`ModeleDispositionMur.ouvrirArrangement`) et la coupure du relais des lampes (`RelaisMaison.coupe`) : posés à
/// l'apparition de l'arrangeur, retirés à sa disparition, et TOUS retirés quand la fenêtre du mur se ferme (`RootView.onDisappear`).
/// Avant, la coupure suivait l'état de la racine (`onChange`) et le gel le cycle de vie de l'arrangeur : fermer la fenêtre pendant
/// le mode pouvait laisser le gel compté (bascule figée pour la session) et les lampes sourdes à la molette.
///
/// Par JETON (l'identité de chaque ouverture) et non par booléen : l'arrangeur qui part en fondu et le suivant qui arrive peuvent
/// se croiser, et un retrait en double ne doit jamais rendre le gel d'une AUTRE surface (les Réglages partagent le compteur).
///
/// UNE porte pour toute l'app (`partage`), chaque jeton rangé sous SA fenêtre (R6, re-revue Codex #72) : avec deux fenêtres du
/// mur, fermer B ne rend que les jetons de B ; la coupure du relais vaut tant qu'il reste un jeton, quelle que soit la fenêtre.
/// Avant, chaque fenêtre avait sa porte et sa fermeture remettait `coupe` à faux alors que A arrangeait encore.
@MainActor
final class PorteArrangementMur {
    static let partage = PorteArrangementMur()

    private let mur: ModeleDispositionMur
    private let relais: RelaisMaison
    /// Jeton → fenêtre qui l'a posé.
    private var ouverts: [UUID: UUID] = [:]

    init(mur: ModeleDispositionMur = .partage, relais: RelaisMaison = .partage) {
        self.mur = mur
        self.relais = relais
    }

    var ouvert: Bool { !ouverts.isEmpty }
    /// Le nombre de jetons posés (toutes fenêtres) : la coupure du relais vaut tant qu'il est positif.
    var nombre: Int { ouverts.count }

    func ouvrir(_ jeton: UUID, fenetre: UUID) {
        guard ouverts[jeton] == nil else { return }
        ouverts[jeton] = fenetre
        mur.ouvrirArrangement()
        relais.coupe = ouvert
    }

    func fermer(_ jeton: UUID) {
        guard ouverts.removeValue(forKey: jeton) != nil else { return }
        mur.fermerArrangement()
        relais.coupe = ouvert
    }

    /// La fenêtre `fenetre` se ferme : ses jetons seulement sont rendus ; le relais reste coupé si une autre fenêtre arrange.
    func fermerFenetre(_ fenetre: UUID) {
        for (jeton, f) in ouverts where f == fenetre { fermer(jeton) }
        relais.coupe = ouvert
    }
}
