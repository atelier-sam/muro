import SwiftUI
import MonitorEngine

// Racine : héberge les scènes et orchestre leurs transitions.
// - briefing au lancement (réveil) → le carrousel : l'heure voyage, les cartes montent (`OuvertureDuMur`)
// - pages du carrousel : GLISSEMENT (`PagedDashboard`) ; il n'y a plus de morph du bloc musique entre Ambient et
//   Dashboard (les pages restent vivantes côte à côte, rien ne vole d'une page à l'autre)
// - carte plein cadre : elle grandit depuis le CADRE de sa source et y revient en se refermant (chantier « Animations
//   de base », phase C). La carte est mise en page UNE fois à sa taille finale, photographiée, et c'est l'instantané
//   (une couche Core Animation, `MorphInstantane`) qui voyage ; la carte vivante reste masquée dessous jusqu'à l'arrivée.
// Toute animation passe par `Design/Mouvement.swift` (jetons, « Réduire les animations »).
// Clic n'importe où = cycle manuel des modes (pour la démo).

struct RootView: View {
    @Environment(SettingsStore.self) private var settings
    @State private var model = AppModel()
    /// La carte plein cadre : intention, montage et phase de sa transition (hors d'`AppModel`, qui change dix fois par
    /// seconde). Le retour d'un niveau DANS la carte (« Tous les projets » : panneau, recherche, dossier) lui est prêté
    /// ici : le coordinateur ne connaît pas `ProjetsModel`.
    @State private var presentation: Presentation
    /// La vue web posée par une carte au-dessus du canevas (un appareil de test vu en grand).
    private let pleinCadre = PleinCadreNatif.partage
    /// Où est chaque source de carte (tuile, raccourci, pastille…), pour que la carte parte de là et y revienne.
    @State private var registre: RegistreSources
    /// Le morph : l'instantané de la carte qui voyage entre sa source et le plein cadre.
    @State private var morph: MorphInstantane
    @Environment(\.mouvementReduit) private var mouvementReduit
    /// La rangée de raccourcis de l'en-tête : le MÊME modèle que la fenêtre de Réglages (une retouche s'y voit aussitôt).
    private let raccourcis = ModeleRaccourcis.partage
    /// Le mur (disposition rangée par la personne, plus les échanges des alertes) : le MÊME modèle que l'onglet Widgets.
    private let mur = ModeleDispositionMur.partage
    /// Les plugins de données (P4) : découverts, jugés par le registre des approbations, lus à leur cadence. Le MÊME
    /// modèle que l'onglet Plugins des Réglages.
    private let plugins = ModelePlugins.partage
    /// Le mur est-il regardé ? La porte de toutes ses boucles de données (`PresenceApp`).
    private let presence = PresenceApp.partage
    @State private var keepAwake = DisplayKeepAwake()
    @State private var lastNotified: String?
    /// La scène de la musique (tâche #73) : la phase retenue par l'anti-rebond et le dernier passage, UNE pour le
    /// processus, lue par toutes les surfaces qui animent la musique.
    @State private var sceneMusicale = ModeleSceneMusicale()
    /// Le mur s'arrange SUR CE MUR (#72) : la carte touchée longuement, choisie à l'ouverture (nil depuis le menu). Un état de
    /// CETTE surface : les Réglages, demain, arrangeront de leur côté (le gel commun est le compteur du modèle).
    @State private var arrangement: Arrangement?
    /// Le gel du mur et la coupure des lampes pendant le mode, rendus à la fermeture de la fenêtre (M8) : la porte COMMUNE à
    /// toutes les fenêtres du mur, chaque jeton rangé sous l'identité de CETTE fenêtre (R6).
    private var porteArrangement: PorteArrangementMur { .partage }
    @State private var idFenetre = UUID()
    /// L'ouverture : le réveil, puis l'heure qui voyage. Une fois par montage du mur, jamais au retour de veille de l'écran.
    @State private var ouverture = OuvertureDuMur()
    /// La page demandée avant le lancement (`PageAuLancement`) : l'ouverture se pose directement sur elle.
    @State private var pageDemandee: DashPage?
    @Namespace private var ns

    /// Une ouverture du mode « arranger » : son identité force une session neuve à chaque ouverture.
    struct Arrangement: Identifiable, Equatable {
        let id = UUID()
        let choisie: WidgetRef?
    }

    init() {
        let registre = RegistreSources()
        let morph = MorphInstantane()
        morph.cadreDeSource = { [registre] in registre.cadre(de: $0) }
        _registre = State(initialValue: registre)
        _morph = State(initialValue: morph)
        _presentation = State(initialValue: Presentation(
            morph: morph,
            retourInterne: { kind in RegistreModules.module(kind)?.retourInterne() ?? false },
            sourceMesuree: { [registre] in registre.estMesuree($0) }))
    }

    // Thème effectif (jour/nuit) — sert aussi de clé d'ANIMATION : quand il bascule,
    // toutes les couleurs de palette font un fondu doux au lieu de sauter.
    private var effectiveTheme: Theme { settings.theme(hour: Calendar.current.component(.hour, from: Date())) }
    private var p: Palette { effectiveTheme.palette }

    /// L'essai est terminé et aucune licence n'est active. Toujours faux pour un produit qui ne se vend pas.
    private var murArrete: Bool { ModeleLicence.partage?.murArrete ?? false }

    // Le canevas prend la FORME de la fenêtre (`PlanCanevas`) : 960 × 540 sur un écran 16:9, plus large ou plus haut ailleurs,
    // avec plus de cartes. Il est ensuite agrandi pour la remplir : aucune bande vide, quel que soit l'écran.

    // Fond du CADRE (letterbox + fenêtre). En lecture, l'Ambient peint un fond assorti
    // à la pochette (souvent sombre) → le cadre doit l'assortir, sinon bordures claires
    // autour du sombre (le bug « bordures blanches » : day.bg crème derrière l'Ambient).
    private var frameBG: Color {
        if murArrete { return p.bg }
        // La même condition que le glow de l'Ambient (`AmbientScene.glowing`) : le cadre reste assorti en pause.
        if PlanDecorMusical.fondPochette(sceneMusicale.scene.phase, choregraphie, couleurs: !model.coverColors.isEmpty) {
            return p.legibleOver(model.coverColors, dark: model.coverDark).bg
        }
        return p.bg
    }

    /// La chorégraphie de la musique RÉSOLUE, moment par moment (tâche #73) : le plugin source de la musique, puis le
    /// gabarit choisi (s'il dessine), puis le thème actif, puis le défaut. Une seule, posée en environnement.
    private var choregraphie: ChoregraphieMusique {
        _ = settings.versionTheme       // le thème actif change : relu
        return ChoregraphieMusique.resoudre(plugin: plugins.choregraphieSource(model.sourceMusique.clePlugin),
                                            gabarit: settings.resolutionGabarit.choregraphie,
                                            theme: ThemeActif.theme.choregraphie)
    }

    var body: some View {
        GeometryReader { geo in
            let plan = PlanCanevas.pour(geo.size)
            let canvas = plan.canevas
            let scale = plan.echelle(dans: geo.size)
            ZStack {
                frameBG.ignoresSafeArea()
                ZStack {
                    MurSelonLicence(p: p, licence: .partage, page: { mur.affichage(plan).premiere }) { scenes(plan) }
                        .murSousLaCarte(morph)
                        // Pendant le mode « arranger », le mur d'en dessous ne reçoit plus rien : le toucher qui a ouvert le mode
                        // (appui long) est abandonné par ses gestes au lieu d'ouvrir une carte ou de poser un scrub.
                        .allowsHitTesting(arrangement == nil)
                    // Sur un écran très large la carte ouverte prend la partie 16:9 de gauche, les autres glissent à droite.
                    if plan.doublePanneau, let ouverte = presentation.affichee {
                        let gauche = WidgetRef(carte: ouverte.kind)
                        PanneauCarteOuverte(p: p, d: displayDesUnites, ecran: plan, page: mur.panneau(plan, sans: gauche),
                                            gauche: gauche, ouvert: presentation.carteVoulue, registre: registre,
                                            modules: modulesDuMur, onControl: { model.control($0) }, onOpen: ouvrirTuile,
                                            goal: settings.monthlyGoal)
                    }
                    // La carte reste montée pendant sa fermeture, le temps que le morph la ramène à sa source.
                    CarteMorphee(presentation: presentation, morph: morph) { ouverte in
                        let plugin = habillageCartePlugin(ouverte.kind)
                        DetailOverlay(p: p, kind: ouverte.kind, d: displayDesUnites, ns: ns, goal: settings.monthlyGoal,
                                      profilNavigateur: settings.atelierChromeProfile,
                                      onControl: { model.control($0) }, onClose: closeDetail,
                                      flux: model.bandeauFlux,
                                      raccourcis: raccourcis.pourAffichage,
                                      onPage: ouvrirPage,
                                      cartePlugin: { _ in plugin.map { ($0.titre, $0.contenu) } },
                                      enTetePlugin: plugin?.enTete)
                        // La carte n'est dans aucune page du carrousel : elle ne reçoit donc pas l'état de présence qu'il
                        // pose. App occultée, ses horloges (compteurs d'une relance, âge d'un relevé) s'arrêtent.
                        .environment(\.animationsVivantes, presence.visible)
                        .enPanneauGauche(plan)
                    }
                    // Le mode « arranger » (#72) couvre tout le canevas : le mur rangé, son bac, « Terminé ». Il se fond sur le
                    // mur (mêmes cartes aux mêmes places sur la page 1) : aucun élément ne vole d'une couche à l'autre.
                    if let a = arrangement {
                        Group {
                            // Mur par priorité (14/12) : on range une LISTE, on ne pose plus à la case.
                            if mur.enModeRangement {
                                ArrangerRangementVue(p: p, d: displayDesUnites, modules: modulesDuMur, mur: mur,
                                                     pluginsADire: plugins.ontADire(), choisie: a.choisie,
                                                     onTermine: fermerArrangement, taille: canvas, ecran: plan)
                            } else {
                                ArrangerMurVue(p: p, d: displayDesUnites, modules: modulesDuMur, mur: mur, choisie: a.choisie,
                                               versCanevas: { [morph] in
                                                   PlanAppuiLong.pointDansLeCanevas($0, canevas: PlanAppuiLong.cadreEditeur(dans: morph.cadreCanevas))
                                               },
                                               onTermine: fermerArrangement)
                                    // Il édite les cases de `mur.json`, qui sont celles de la référence : jamais celles, en plus,
                                    // d'un écran plus grand. Il garde donc la forme de la référence, centré sur son fond.
                                    .scaleEffect(PlanCanevas.reference.echelle(dans: canvas))
                                    .frame(width: canvas.width, height: canvas.height)
                                    .background(p.bg)
                            }
                        }
                            .id(a.id)
                            // Le gel du mur et la coupure des lampes (molette, flèches) suivent CET arrangeur (M8).
                            .onAppear { porteArrangement.ouvrir(a.id, fenetre: idFenetre) }
                            .onDisappear { porteArrangement.fermer(a.id) }
                            .apparition(.fondu)
                    }
                }
                // La scène et la chorégraphie de la musique (tâche #73), les MÊMES pour le mur et la carte ouverte.
                .environment(\.sceneMusicale, sceneMusicale.scene)
                .environment(\.choregraphieMusique, choregraphie)
                // L'accueil ouvert sur l'écran du Mac (#72, A6) : un mur sans carte dit où regarder (`MurSansCarte`).
                .environment(\.accueilOuvert, EtatAccueil.partage.ouvert)
                .environment(\.planCanevas, plan)
                .environment(\.zoomDuCanevas, scale)
                .coordinateSpace(name: "canvas")   // repère stable pour mesurer les cartes
                .frame(width: canvas.width, height: canvas.height)
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: geo.size.height)
                .mesureCanevas(pour: morph, canevas: canvas, registre: registre)   // où le canevas tombe dans la fenêtre : MESURÉ, jamais déduit
                // Au-dessus du canevas et HORS de sa mise à l'échelle : la vue web d'un écran distant (`PleinCadreNatif`).
                // Carte fermée ou en train de se fermer, elle quitte l'arbre : ce qu'elle tenait est détruit.
                CouchePleinCadre(modele: pleinCadre, echelle: scale, canevas: canvas,
                                 visible: presentation.phase == .ouverte && arrangement == nil)
            }
            .onChange(of: plan, initial: true) { _, nouveau in mur.ecran = nouveau }
        }
        // Assez petit pour un écran en hauteur de 480 points de large.
        .frame(minWidth: 320, minHeight: 320)
        .background(frameBG)
        .hoteDuMorph(morph, registre: registre)   // la fenêtre que le morph photographie ; le registre des sources
        // Bascule clair↔sombre EN DOUCEUR : toutes les couleurs de palette s'interpolent
        // au lieu de sauter (déclenché par le changement de thème, rien d'autre, et sans détourner un geste en cours).
        .themeAnime(effectiveTheme)
        .background(WindowConfigurator(bg: frameBG))   // fond fenêtre assorti au cadre (anti bordures claires)
        // Échap ferme. Retiré tant qu'une vue web est là : Échap part alors dans l'écran distant.
        .background { if !pleinCadre.ouvert { Button("", action: closeDetail).keyboardShortcut(.cancelAction).opacity(0) } }
        .contentShape(Rectangle())
        .onTapGesture { dismissBriefing(dUnCoup: true) }
        .task { await runBriefingThenSettle() }
        .task {
            // La règle du lecteur (R5) posée AVANT le premier `refresh()`, qui remplit le lecteur une fois : jamais un Apple Event
            // vers Spotify avant un choix.
            model.lecteurPermis = { [mur] in !(ModeleLicence.partage?.murArrete ?? false) && Self.lecteurPermis(mur) }
            await refreshLoop()
        }
        .task { await nowPlayingLoop() }
        .task { await battementAlertes() }
        .task { await plugins.boucle() }
        // La question avant une serrure ou un ouvrant : posée par le modèle, quel que soit le geste, donc montrée ici.
        .background(ConfirmationHoteVue(modele: plugins))
        // V5 : le catalogue des plugins, lu une fois par jour au plus (rien ne part tant qu'il n'est pas publié). Il ne fait que
        // LIRE : une mise à jour est proposée dans la galerie, jamais faite seule. Jamais sur un banc de captures.
        .task { guard !ModeBanc.actif else { return }; await ModeleCatalogue.partage.boucleQuotidienne() }
        // M3 : le flux de l'adaptateur du Mac (un perl qui écoute) ne survit pas à l'app. Sans cet arrêt, il tournerait
        // jusqu'à sa prochaine écriture dans un tube que plus personne ne lit.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            model.arreterSourcesSansAttendre()
        }
        .onAppear {
            presence.surveiller()                               // la fenêtre est-elle regardée ? (occlusion de l'app)
            // V2 §2.4e : les plugins qui LISENT la musique reçoivent ce que joue le mur ; ceux qui la COMMANDENT passent par
            // la garde des boutons du mur. Branché ici, où vivent les deux modèles du processus (le vrai `model`, pas une
            // copie d'un `init` de vue rejouée).
            let plugins = self.plugins, modele = model
            modele.publierMusique = { lecture, identite in plugins.poserMusique(lecture, identite: identite) }
            plugins.commanderMusique = { [weak modele] geste in modele?.commanderDepuisPlugin(geste) ?? false }
            declarerAuMur()                                     // les plugins déjà approuvés ont leur place dès le premier dessin
            FenetrePartage.brancher(modele: model, reglages: settings)
            if settings.keepDisplayAwake && !ModeBanc.actif { keepAwake.start() } // kiosque (jamais pour un banc)
            RegistreUnites.modeles.forEach { $0.demarrer() }   // les boucles des unités (tuile Agents : toutes les 10 s)
        }
        // « Retirer » / « Ajouter » dans les Réglages : le mur le suit tout de suite (sans attendre le battement d'une seconde).
        .onChange(of: settings.unitesAjoutees) { _, _ in declarerAuMur() }
        // Chaque relevé du lecteur nourrit l'anti-rebond des passages (lecture, pause, arrêt, changement de morceau).
        .onChange(of: EtatLecture(model.display.now), initial: true) { _, _ in sceneMusicale.observer(model.display.now) }
        .onChange(of: settings.keepDisplayAwake) { _, on in on && !ModeBanc.actif ? keepAwake.start() : keepAwake.stop() }
        // « Réduire les animations » basculé pendant qu'une carte s'ouvre ou se ferme : elle finit en fondu court.
        .onChange(of: mouvementReduit) { _, reduit in presentation.reduitChange(reduit) }
        .onChange(of: murArrete, initial: true) { _, arrete in
            guard arrete else { return }
            presentation.fermetureDure(); fermerArrangement(); dismissBriefing()
        }
        // « Arranger le mur » d'un menu (#72) : servi ici, et une demande faite mur fermé l'attendait.
        .onReceive(NotificationCenter.default.publisher(for: .arrangerLeMurDemande)) { _ in
            if DemandeArrangement.prendre() { ouvrirArrangement(choisie: nil) }
        }
        .onAppear { if DemandeArrangement.prendre() { ouvrirArrangement(choisie: nil) } }
        // La fenêtre du mur se ferme pendant le mode : le gel et la coupure des lampes sont rendus ICI, sans compter sur la
        // disparition de l'arrangeur (M8).
        .onDisappear {
            // Ses jetons seulement (R6) : une autre fenêtre du mur qui arrange garde son gel et ses lampes coupées.
            porteArrangement.fermerFenetre(idFenetre)
            ouverture.quitter(auMur: model.mode == .paged)
            keepAwake.stop(); model.audioTap.stop(); RegistreUnites.modeles.forEach { $0.arreter() }
        }
    }

    // Plus de boutons Plein écran / Réglages en surimpression au coin haut-droit (revue 25ff250, MED 2) :
    // ils couvraient le bouton du gestionnaire de secrets, au bout de l'en-tête des trois pages, et captaient ses clics.
    // Chaque geste a sa porte ailleurs : Réglages au popover de la barre des menus et ⌘, ; plein écran
    // par ⌃⌘F, et hors de la dalle par le bouton vert (WindowConfigurator les remontre).

    private func scenes(_ plan: PlanCanevas) -> some View {
        // Au tout premier dessin l'horloge du modèle n'est pas encore lue : l'heure de l'ouverture n'attend pas.
        var d = model.display
        if d.clock.isEmpty { (d.clock, d.dayLabel) = AppModel.heureEtJour(Date()) }
        let affiche = d
        return OuvertureVue(ouverture: ouverture, heure: affiche.clock, fond: p.bg, auMur: model.mode == .paged) {
            PagedDashboard(p: p, d: displayDesUnites, ns: ns, pages: pages,
                           initial: pageDemandee ?? initialPage, autoTarget: initialPage,
                           coverColors: model.coverColors, coverDark: model.coverDark,
                           dynamism: settings.glowDynamism,
                           levels: { [model] in model.audioTap.levels },
                           monitorBlind: model.monitorBlind, feedStale: model.feedStale,
                           feedAgeSeconds: model.feedAgeSeconds,
                           probeFault: model.probeFault, probesSuspect: model.probesSuspect,
                           probeFaultRelaunch: model.probeFaultRelaunch,
                           lyrics: model.lyrics,
                           position: { [model, settings] in model.livePosition() + settings.lyricsOffset },
                           showLyrics: settings.showLyrics,
                           parolesEnAttente: model.parolesEnAttente,
                           onToggleLyrics: { settings.showLyrics.toggle() },
                           questionParoles: settings.parolesAChoisir ? QuestionParoles { [model, settings] oui in
                               settings.repondreAuxParoles(oui)
                               if oui { model.chercherLesParolesMaintenant() }
                           } : nil,
                           lyricsOffset: settings.lyricsOffset,
                           onNudgeLyrics: { settings.lyricsOffset = min(8, max(-8, settings.lyricsOffset + $0)) },
                           detailOpen: presentation.carteVoulue,
                           onControl: { model.control($0) },
                           onOpen: ouvrirTuile,
                           modules: modulesDuMur,
                           // Pendant le mode « arranger » : le RANGEMENT, sans les échanges des alertes (ils reprennent en sortant).
                           // Mur par priorité : la page COMPOSÉE, toujours (le rangement n'a pas de cases à montrer).
                           disposition: arrangement != nil && !mur.enModeRangement ? mur.disposition : mur.resultat.disposition,
                           affichage: mur.affichage(plan, sansAlertes: arrangement != nil),
                           raccourcis: raccourcis.pourAffichage,
                           onPage: ouvrirPage,
                           onCarteRaccourcis: { presentation.ouvrir(SourceCarte(kind: .raccourcis, origine: $0)) },
                           onCloseDetail: closeDetail,
                           onTirage: { presentation.tirer($0) },
                           onDismissDetail: dismissDetail,
                           goal: settings.monthlyGoal,
                           arrangement: arrangement != nil,
                           gelArrangement: mur.enArrangement,
                           onAppuiLong: appuiLong,
                           onFermerArrangement: fermerArrangement)
                // Le gabarit de musique de chaque surface (V1.7 étape 4) : celui du Dashboard tant qu'aucun n'est choisi.
                .environment(\.gabaritMusique, settings.resolutionGabarit)
        } reveil: {
            BriefingScene(p: p, d: affiche, agenda: model.agenda,
                          servicesConfirmes: model.servicesConfirmes, meteo: model.meteoLue,
                          aveugle: model.monitorBlind, perime: model.feedStale,
                          fini: { dismissBriefing() })
        }
    }

    /// Les widgets que le mur peut poser : les natifs et les plugins approuvés. Lire `fraiches` abonne la vue au silence
    /// d'un plugin : le temps qui passe n'est pas un changement que l'observation voit.
    private var modulesDuMur: [any WidgetModule] {
        _ = plugins.fraiches
        return RegistreWidgets.modules(plugins: plugins.entrees, modele: plugins)
    }

    // Pages plein écran du carousel (Dashboard · [suite du mur] · pages des unités · Ambient). Briefing = pas une page.
    // La suite du mur (page 2, R2) n'existe que si la personne y a rangé quelque chose : sans elle, rien ne change.
    // Les pages des unités viennent dans l'ordre de leurs rangs (Agents juste après le mur : c'est son « enfant », la
    // tuile y mène ; puis la page Serveur).
    private var pages: [DashPage] {
        // Pendant le mode « arranger » (#72), la page 2 est celle du RANGEMENT : une alerte ne la crée ni ne l'éteint.
        // Mur par priorité : jamais de page 2 (ce qui ne tient pas attend).
        let seconde = mur.enModeRangement ? false
            : arrangement != nil ? mur.disposition.poses.contains { $0.page == .seconde } : mur.aUneSecondePage
        // Mur par priorité : les pages des unités dans l'ordre et la visibilité que la personne a rangés (onglets de l'arrangeur).
        let unites = RegistreUnites.pages.map(\.id.rawValue)
        let rangees = mur.enModeRangement ? PlanPages.visibles(mur.pagesRangees, connues: unites) : unites
        return [.dashboard] + (seconde ? [.murSuite] : []) + rangees.map(DashPage.init(rawValue:)) + [.ambient]
    }

    // L'état affiché + les instantanés des unités (résumé des agents relevé toutes les 10 s, serveur domestique…) : les
    // tuiles et le moteur de layout lisent le MÊME `DisplayState`, comme pour les autres widgets.
    private var displayDesUnites: DisplayState { RegistreUnites.poser(dans: model.display) }
    // Page d'arrivée : Ambient si tout va bien + musique, sinon le Dashboard.
    private var initialPage: DashPage {
        (model.allClear && model.display.now.isPlaying) ? .ambient : .dashboard
    }

    /// Rafraîchit les sources live + notifie les incidents (selon Réglages).
    ///
    /// App occultée : une VEILLE d'une passe par minute, et non l'arrêt. Cette boucle porte la notification d'incident
    /// (`Notifier.incident`), qui doit sortir même quand le mur est caché derrière une autre fenêtre. Ce n'est pas
    /// l'alerte du moteur (Telegram), qui n'est pas ici et ne s'arrête jamais ; c'est la bannière du Mac, et elle garde
    /// au pire une minute de retard. Au retour à l'écran une passe part aussitôt.
    private func refreshLoop() async {
        await presence.boucler(periode: .seconds(10), cache: .veille(Self.veilleSources)) {
            model.choisirReglage(settings.choixMusique)   // avant le premier remplissage : jamais une lecture de Spotify « pour voir »
            model.choisirLieuMeteo(settings.lieuMeteo)    // Réglages › Météo › Lieu, relu à chaque tour (P3)
            await model.refresh()
            raccourcis.recharger()   // raccourcis.json édité à la main ou par un agent : un `stat`
            mur.recharger()          // idem mur.json
            // On NE notifie PAS quand le watchdog est aveugle (réseau du Mac coupé) ou
            // hors-ligne : sinon une perte réseau ferait croire que tout est down → 50
            // notifs pour un seul vrai problème (le réseau). On notifie 1× par incident.
            // Idem quand les sondes sont SUSPECTES (toute la flotte « tombe »). Un défaut de sonde, lui, ne
            // coupe rien : ses services sont nommés par le moteur et déjà « non vérifiables », donc pas un
            // incident ; un vrai « en panne » à côté reste notifié (cf `incidentsNotifiables`).
            if settings.notifyIncidents, !murArrete, model.incidentsNotifiables,
               let inc = model.display.incident, inc.name != lastNotified {
                Notifier.incident(inc.name); lastNotified = inc.name
            } else if model.display.incident == nil {
                lastNotified = nil
            }
        }
    }

    /// Ce que la personne a retiré (Réglages > Plugins > « Retirer », `SettingsStore.unitesAjoutees`), puis ce que les plugins
    /// peuvent poser : les unités d'abord, car les pages Maison quittent le mur avec leur unité. Sans effet tant que rien ne change.
    private func declarerAuMur() {
        let retirees = UnitesDuMur.retirees(ajoutees: settings.unitesAjoutees)
        mur.declarer(unitesRetirees: retirees)
        mur.declarer(plugins: plugins.declarations(maisonAjoutee: !UnitesDuMur.maisonRetiree(retirees)),
                     versions: plugins.versionsInstallees, plafonds: plugins.plafonds)
    }

    /// Veille de `refreshLoop` quand l'app est occultée.
    static let veilleSources: Duration = .seconds(60)

    /// Les alertes du mur : un battement par seconde note ce qui presse (service tombé, RDV dans 30 min, agent
    /// qui attend) et tient l'échange 60 s après sa fin. Rien ne se redessine tant que l'ensemble ne change pas
    /// (`ModeleDispositionMur.battre`). Les plugins que le mur peut poser lui sont redits à chaque battement (sans
    /// effet tant que rien ne change) ; un plugin en échec n'est une alerte que si la personne l'a permis.
    /// Occultée, le battement s'arrête : ces alertes sont des places sur le mur, que personne ne voit. Au retour à
    /// l'écran un battement part aussitôt, avec l'heure d'alors.
    private func battementAlertes() async {
        await presence.boucler(periode: .seconds(1)) {
            declarerAuMur()
            mur.battre(displayDesUnites, now: Date(), echecsAutorises: plugins.echecsEnAlerte(),
                       pluginsADire: mur.enModeRangement ? plugins.ontADire() : [])
        }
    }

    /// Lecteur de musique (la source choisie en Réglages › Musique) : maj rapide toutes les 3 s + pilotage
    /// de la capture audio (on ne capte que si la musique joue ET dynamisme > 0).
    ///
    /// Occultée : ni `osascript` vers Spotify, ni capture audio (le halo qui en vit n'est plus dessiné : sans
    /// elle, 80 réveils par seconde du fil audio s'arrêtent). Au retour à l'écran, le lecteur est relu aussitôt
    /// et la capture repart si la musique joue.
    /// R5 : la règle de `PlanAccueil.lireLeLecteur` sur CE mur (composé, carte Musique hors du bac).
    @MainActor static func lecteurPermis(_ mur: ModeleDispositionMur) -> Bool {
        PlanAccueil.lireLeLecteur(compose: mur.compose,
                                  musiqueSurLeMur: mur.estAuMur(.natif(.spotify)))
    }

    private func nowPlayingLoop() async {
        await presence.boucler(periode: .seconds(3), auCache: { model.audioTap.stop() }) {
            // Aucune invite de macOS avant un choix (M16, R5) : ni Apple Events vers Spotify ni capture du son tant que le mur
            // n'est pas composé ET que la musique n'y est pas (`lecteurPermis`, la même règle pour le premier remplissage).
            guard model.lecteurPermis() else {
                model.audioTap.stop()
                await model.refreshNowPlaying()   // fermé : rien n'est lu, ce qui jouait est dit arrêté (l'Ambient s'éteint)
                return
            }
            model.choisirReglage(settings.choixMusique)   // le réglage de Réglages › Musique, relu à chaque tour
            await model.refreshNowPlaying()
            if model.display.now.isPlaying && settings.glowDynamism > 0 {
                model.audioTap.start()
            } else {
                model.audioTap.stop()
            }
        }
    }

    /// Le briefing (réveil) laisse place au carousel quand IL a fini (`BriefingScene.fini` : attente
    /// des données, montée, lecture). Ce délai n'est qu'un filet si la scène ne rappelait jamais ; il
    /// se déduit de la durée la plus longue du résumé pour ne jamais en couper un en cours.
    static let filetBriefing: Double = BriefingPlan.dureeMaximale + 3

    private func runBriefingThenSettle() async {
        ouverture.ecouterLesGestes { dismissBriefing(dUnCoup: true) }
        await ouverture.attendreLaFenetre()
        guard !Task.isCancelled else { return }   // la vue a quitté sa fenêtre : sa remplaçante rejoue l'ouverture
        ouverture.lever()
        try? await Task.sleep(for: .seconds(Self.filetBriefing))
        guard !Task.isCancelled else { return }
        dismissBriefing()
    }

    /// Le réveil laisse place au mur : l'heure voyage, les cartes montent. `dUnCoup` : un geste, tout se pose aussitôt.
    private func dismissBriefing(dUnCoup: Bool = false) {
        guard model.mode == .briefing else {
            if dUnCoup { ouverture.finir() }
            return
        }
        // Une page demandée AVANT le lancement (`PageAuLancement`) : l'ouverture se pose sur elle. Une carte, elle, s'ouvre
        // une fois le mur en place. Jamais sur un banc de captures.
        let demandee = ModeBanc.actif ? nil : PageAuLancement.prendre()
        if let demandee, case .page(let page) = demandee.destination, pages.contains(page) {
            demandee.preparer()
            pageDemandee = page
        }
        // Le mur est monté d'un coup SOUS le réveil : c'est l'ouverture qui anime, jamais un fondu de la page entière.
        ouverture.partir(vers: pageDemandee ?? initialPage, reduit: mouvementReduit)
        if dUnCoup { ouverture.finir() }
        model.mode = .paged
        if let demandee, pageDemandee == nil {
            Task {
                try? await Task.sleep(for: .seconds(dUnCoup ? 0 : OuvertureDuMur.duree))
                let canevas = mur.ecran.canevas
                ouvrirPage(demandee, origine: OrigineCarte(id: .uneCarte, point: CGPoint(x: canevas.width / 2, y: canevas.height / 2)))
            }
        }
    }

    /// RETOUR (Échap, ⌘←, bouton latéral, glissé horizontal, bouton « Retour ») : remonte d'UN niveau.
    /// Dans « Tous les projets », le panneau « Nouveau projet » puis le dossier ouvert passent avant
    /// la carte (l'utilisateur ouvre un dossier : le retour le ramène à l'onglet, pas à la page).
    private func closeDetail() {
        // Échap pendant le mode « arranger » le ferme (une carte EN MAIN a déjà été lâchée par l'arrangeur, qui avale son Échap).
        if arrangement != nil { fermerArrangement(); return }
        // Une vue web en grand est un niveau au-dessus de la carte : le retour la ferme d'abord.
        if presentation.phase == .ouverte, pleinCadre.retour() { return }
        // Sans carte, Échap vide la recherche d'une page d'unité (le champ de la page Agents), et rien d'autre.
        if presentation.retour() == .aucuneCarte { RegistreUnites.modeles.forEach { $0.echapSansCarte() } }
    }

    // MARK: Arranger le mur (#72, A2a)

    /// Ouvre le mode : une carte ouverte se ferme (fermeture dure), le briefing cède, le carrousel se range sur le Dashboard
    /// (`PagedDashboard`, `arrangement`). Rouvrir pendant le mode ne fait rien.
    private func ouvrirArrangement(choisie: WidgetRef?) {
        guard arrangement == nil, !murArrete else { return }
        presentation.fermetureDure()
        dismissBriefing(dUnCoup: true)
        mur.effacerRefus()
        Mouvement.changer(.fondu) { arrangement = Arrangement(choisie: choisie) }
    }

    private func fermerArrangement() {
        guard arrangement != nil else { return }
        mur.effacerRefus()
        Mouvement.changer(.fondu) { arrangement = nil }
    }

    /// L'appui long d'une page du mur : la carte AFFICHÉE sous le doigt (échanges d'alerte compris, c'est elle qu'on voit)
    /// ouvre le mode, choisie. Rien sous le doigt, une page qui n'est pas le mur, une carte ouverte : rien.
    /// La carte se cherche au point APPUYÉ, ramené de la fenêtre au canevas par la mesure du rendu (`mesureCanevas`).
    private func appuiLong(_ appui: AppuiSurLeMur) -> Bool {
        guard arrangement == nil, !presentation.carteVoulue,
              let pm = PlanAppuiLong.pageDuRangement(appui.page) else { return false }
        let montree = mur.affichage(mur.ecran).page(pm)
        let placements = montree.placements
        // Une page SANS carte (un mur neuf, #72 A6) dit « Appui long pour arranger le mur » : l'appui n'y trouve aucune carte,
        // il ouvre le mode sans carte choisie (le bac est là), sinon la phrase mentirait.
        if placements.isEmpty {
            ouvrirArrangement(choisie: nil)
            return true
        }
        guard let ref = PlanAppuiLong.carteDepuisLaFenetre(appui, canevas: morph.cadreCanevas, taille: morph.tailleCanevas,
                                                               placements: placements, geometrie: montree.grille)
        else { return false }
        // La carte est peut-être là par un échange d'alerte : le mode montre le rangement, la carte reste choisie si elle y est.
        ouvrirArrangement(choisie: ref)
        return true
    }

    /// Un raccourci touché mène à une page du carrousel ou à la carte d'un widget.
    /// - Page : le carrousel la sert (`.pageDuMurDemandee` : même chemin que ⌥⌘P, il ferme d'abord la
    ///   carte ouverte par la fermeture DURE, puis glisse) ;
    /// - Carte : posée directement, la carte « +N » qui l'a demandée s'efface au profit de la nouvelle.
    /// Le toucher d'une tuile : sa carte, ou une page du carrousel quand la règle le dit (`RoutageTuile` : la musique
    /// mène à sa page plein cadre, jamais à la carte « Lecture »).
    private func ouvrirTuile(_ source: SourceCarte) {
        switch RoutageTuile.destination(source.kind) {
        case .carte: presentation.ouvrir(source)
        case .page(let page): NotificationCenter.default.post(name: .pageDuMurDemandee, object: page)
        }
    }

    private func ouvrirPage(_ page: PageInterne, origine: OrigineCarte) {
        guard !murArrete else { return }
        page.preparer()
        switch page.destination {
        case .page(let p):
            NotificationCenter.default.post(name: .pageDuMurDemandee, object: p)
        case .carte(let kind):
            presentation.ouvrir(SourceCarte(kind: kind, origine: origine))
        }
    }

    /// Fermeture DURE de la carte, sans étape : pour les raccourcis qui changent de page juste après
    /// (⌘1…9, ⌃Tab, ⌘⇧[ ]) — sortir d'un dossier puis changer de page derrière une carte restée
    /// ouverte serait absurde.
    /// La carte détaillée d'un plugin (tâche #82) : son nom complet, et sa vue VIVANTE, qui relit l'exemplaire à chaque
    /// battement (il peut être coupé, retiré ou se taire pendant que la carte est ouverte).
    private func habillageCartePlugin(_ kind: WidgetKind) -> (titre: String, contenu: AnyView, enTete: AnyView?)? {
        // Un exemplaire retiré pendant que sa carte est ouverte garde sa carte (qui le dit), jamais une page vide.
        let e = plugins.entrees.first(where: { $0.kindCarte == kind })
        guard e != nil || kind.rawValue.hasPrefix("plugin.") else { return nil }
        let palette = p
        let carte = AnyView(CarteDetailPluginVivante(p: palette, entree: { [plugins] in
            plugins.entrees.first { $0.kindCarte == kind }
        }))
        // Une unité peut la compléter (outils d'une installation, qu'un plugin public ne porte pas).
        let habillee = RegistreUnites.habiller(carte, kind: kind, ContexteHabillage(p: palette, d: displayDesUnites))
        return (e?.nomComplet ?? habillee?.titreDeRepli ?? "Plugin", habillee?.contenu ?? carte, habillee?.enTete)
    }

    private func dismissDetail() {
        presentation.fermetureDure()
    }
}
