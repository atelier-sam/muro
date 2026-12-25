import SwiftUI
import MonitorEngine

// MARK: - Dashboard (grille modulaire)

struct DashboardScene: View {
    let p: Palette
    let d: DisplayState
    let ns: Namespace.ID
    var monitorBlind: Bool = false      // réseau du Mac coupé → surveillance en pause
    var feedStale: Bool = false         // watchdog n'écrit plus → états figés
    var feedAgeSeconds: TimeInterval = 0
    var probeFault: Bool = false        // le Mac n'a pas pu lancer des sondes → états non fiables
    var probesSuspect: Bool = false     // presque tout échoue mais le serveur tourne → états non fiables
    var probeFaultRelaunch: RaisonDeRelance? = nil   // écrit par le moteur : la bannière ne promet que ça
    var coverColors: [Color] = []
    var dynamism: Double = 0.6
    var levels: () -> AudioLevels = { .zero }
    var onControl: (SpotifyAction) -> Void = { _ in }
    var onOpen: (SourceCarte) -> Void = { _ in }
    /// Les widgets posables du mur (`RegistreWidgets.natifs`).
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    /// Ce que la page montre : les placements de SA page de la disposition (déjà passés par les alertes).
    /// Par défaut le mur par défaut de la page 1 : une scène sans carrousel (capture, test) a son mur.
    var placements: [Placement] = DispositionMur.parDefautDesNatifs.placements(page: .premiere)
    /// La rangée de raccourcis de l'en-tête (R1).
    var entete = EnteteRaccourcis()
    var goal: Double = 2000

    /// La grille de la page, donnée avec ses placements (`AffichageMur`).
    var grille: GeometrieGrille = .mur

    // Zones FIXES — aucune ne peut chevaucher l'autre. La hauteur du contenu vient de la grille (une seule source) :
    // 2 lignes + gouttière = 364 sur la référence.
    private let headerH: CGFloat = 96
    private var contentH: CGFloat { grille.zone.height }
    @Environment(\.planCanevas) private var plan
    @Environment(\.joursDEssai) private var joursDEssai

    private var musicGlow: Color { coverColors.first ?? p.accent }
    @Environment(\.sceneMusicale) private var sceneMusicale
    @Environment(\.choregraphieMusique) private var choregraphie
    /// La scène de la musique : celle de la racine (anti-rebond, passages), sinon déduite de l'état affiché.
    private var scene: SceneMusicale { sceneMusicale ?? .depuis(d.now) }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Courbe d'amplitude diffuse, à moitié sous la bordure, tant qu'un morceau est là (tâche #73) : vivante en
            // lecture, assoupie (ou figée, effacée) en pause ; elle n'entre et ne part qu'avec le morceau, par les effets
            // d'apparition et d'arrêt de la chorégraphie (la porte est sur le `Group`, au-dessus du `if`, et ne touche
            // pas la grille).
            Group {
                if PlanDecorMusical.decorMonte(scene.phase) {
                    AmbientWave(color: musicGlow, levels: levels, dynamism: dynamism, scene: scene)
                        .frame(height: 230)
                        .offset(y: 56)
                        .apparition(entree: PlanDecorMusical.entreeOnde(choregraphie),
                                    sortie: PlanDecorMusical.sortieOnde(choregraphie))
                }
            }
            .porte(.dashboardOnde, value: PlanDecorMusical.decorMonte(scene.phase))
            // L'état du FLUX (surveillance en pause, sondes en défaut…) ne vit JAMAIS dans cette colonne : un bandeau
            // inséré entre l'en-tête et la grille la faisait descendre de 50 pt et coupait les tuiles (27/11 :
            // « ça décale toute l'interface et ça me coupe certains widgets »). Il prend la place de la pastille des
            // services de l'en-tête (`pastilleServices`), à hauteur d'en-tête constante : la grille garde sa taille et
            // sa place quel que soit l'état.
            VStack(spacing: 16) {
                header.frame(height: headerH).clipped()
                if placements.isEmpty {
                    // Aucune carte sur la page (un mur neuf, #72 A6) : l'heure en grand et ce qu'il faut faire, jamais un vide muet.
                    MurSansCarte(p: p, d: d).frame(height: contentH)
                } else {
                    GrilleVue(p: p, d: d, ns: ns, placements: placements, geometrie: grille, modules: modules, onControl: onControl,
                              onOpen: onOpen, goal: goal)
                        .frame(height: contentH)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // La page Maison (V1.7) : les lampes allumées d'un plugin éclairent le fond de la page (statique, fondu lent `fond`).
        // Sans lampe allumée la préférence est vide et rien ne se dessine. Posé AVANT `.background(p.bg)` : la lueur est
        // peinte AU-DESSUS du fond du thème.
        .backgroundPreferenceValue(LueursPageCle.self) { lueurs in FondLueurs(lueurs: lueurs, claire: p.estClair) }
        .background(p.bg)   // fond propre → indépendant du letterbox (frameBG)
        .clipped()
        // Les couleurs de la pochette pour le néon et l'onde d'un gabarit de musique (tuile comprise).
        .environment(\.teintePochette, TeintePochette(couleurs: coverColors))
    }

    /// Sur un canevas en hauteur, le salut et les pastilles ne tiennent pas toujours côte à côte : les pastilles passent alors
    /// dessous, dans la même hauteur d'en-tête (la grille ne bouge pas).
    @ViewBuilder var header: some View {
        if plan.enHauteur {
            ViewThatFits(in: .horizontal) {
                enTeteEnLigne(ecart: 20)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        salut
                        Spacer(minLength: 0)
                        jour
                    }
                    pastilles(pageEntete)
                }
            }
        } else {
            enTeteEnLigne()
        }
    }

    /// Posé par l'image partagée masquée (`SceneMurVue`) : pas de prénom, rien des unités dans l'en-tête.
    @Environment(\.salutImpose) private var salutImpose

    private var salut: some View {
        // Un prénom long se resserre dans sa place : un salut de quatorze lettres poussait les pastilles 25 pt hors de l'en-tête (24/12).
        Text(verbatim: salutImpose ?? IdentiteProduit.courante.salut).font(Typo.serif(34)).foregroundStyle(p.text).lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: RangeeRaccourcisPlan.PageEntete.largeurDuNom, alignment: .leading)
            .modifier(EntreeDuMur(rang: 0, apres: EntreeDuMur.apresLHeure))
    }

    private var jour: some View {
        // Sans carte, l'heure est déjà en grand au milieu (`MurSansCarte`) : l'en-tête ne la redit pas.
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // L'espace insécable garde l'écart avec l'heure, qui est une vue à part.
            Text(verbatim: placements.isEmpty ? d.dayLabel : "\(d.dayLabel) ·\u{a0}").font(Typo.sans(15)).foregroundStyle(p.textMuted)
                .lineLimit(1)
                .modifier(EntreeDuMur(rang: 0, apres: EntreeDuMur.apresLHeure))
            if !placements.isEmpty { HeureDuMur(heure: d.clock, corps: 15, encre: p.textMuted) }
        }
    }

    /// L'en-tête du Dashboard à la largeur du canevas : plus d'écran, plus de raccourcis.
    private var pageEntete: RangeeRaccourcisPlan.PageEntete {
        var page = RangeeRaccourcisPlan.PageEntete.dashboard
        guard plan != .reference else { return page }
        let largeur = plan.canevas.width - PlanCanevas.margesLargeur - (joursDEssai == nil ? 0 : PastilleEssai.place)
        page.largeurUtile = plan.enHauteur ? largeur + RangeeRaccourcisPlan.PageEntete.largeurDuSalut : largeur
        return page
    }

    // Bande-statut : accueil (priorité) + 2 chips (services + météo) en fixedSize.
    /// `ecart` : l'espace minimal entre le salut et les pastilles ; nil = celui que laissent les raccourcis (référence).
    private func enTeteEnLigne(ecart: CGFloat? = nil) -> some View {
        let page = pageEntete
        let manque = entete.raccourcis.isEmpty ? 0 : max(0, page.diametre - page.largeurDisponible(capsuleDeFlux: bandeau != nil))
        // Récupérer d'abord l'espace libre. Avec la capsule, réduire ensemble les deux lignes
        // comme l'horloge de l'Ambient pour laisser les pastilles et le dernier bouton à taille réelle.
        let espace: CGFloat = 16   // 20 débordait de 4 pt avec la date la plus longue (l'heure du ruban est plus grasse, 24/12)
        let echelle = manque > espace ? 0.75 : 1.0
        return HStack(alignment: .center) {
            CadreALEchelle(echelle: echelle) {
                VStack(alignment: .leading, spacing: 2) {
                    salut
                    jour
                }
                .scaleEffect(echelle, anchor: .topLeading)
            }
            .layoutPriority(1)
            Spacer(minLength: ecart ?? max(0, espace - manque))
            pastilles(page)
        }
    }

    private func pastilles(_ page: RangeeRaccourcisPlan.PageEntete) -> some View {
        HStack(spacing: 12) {
            // Ce que les unités posent dans l'en-tête (la pastille CPU/RAM du serveur domestique), avant les services.
            let contexte = ContexteEntete(p: p, d: d, onOpen: onOpen)
            ForEach(Array((salutImpose == nil ? RegistreUnites.toutes : []).compactMap { $0.elementEntete(contexte) }.enumerated()),
                    id: \.offset) { $0.element }
            // Rien à surveiller (P4b) : pas de pastille. « ● — » ne disait rien, et la tuile des services dit déjà
            // comment en ajouter. Un bandeau du flux (surveillance en pause…) la garde : il a quelque chose à dire.
            if !(d.services.isEmpty && d.servicesAConfigurer && bandeau == nil) {
                pastilleServices
            }
            if d.weather.lieuManquant {
                // Aucun lieu choisi (P3) : la pastille le dit, jamais une température inventée.
                HStack(spacing: 8) {
                    Image(systemName: d.weather.icon).font(.system(size: 14)).foregroundStyle(p.textMuted)
                    Text(L("Choisis un lieu")).font(Typo.sans(15)).foregroundStyle(p.textMuted)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(p.surface, in: RoundedRectangle(cornerRadius: Self.rayonPastille))
                .help(WeatherInfo.phraseSansLieu)
            } else if !meteoAuMur {
                // Sa carte est sur le mur : la même température deux fois n'apprend rien.
                chip(icon: d.weather.icon, value: d.weather.temp, tint: p.gold)
            }
            if let jours = joursDEssai { PastilleEssai(p: p, restants: jours) }
            // Les raccourcis (le gestionnaire de secrets d'abord), à la hauteur des pastilles (≈ 44 pt).
            RangeeRaccourcis(p: p, entete: entete, page: page, capsuleDeFlux: bandeau != nil)
        }
        .fixedSize()
    }

    private var meteoAuMur: Bool { placements.contains { $0.ref == .natif(.weather) } }

    /// Pourquoi les états ne sont pas fiables (nil = flux sain). Une seule table, partagée avec la capsule de l'Ambient
    /// et avec la carte Services (`AppModel.bandeauFlux` pose la même table sur les champs du modèle).
    private var bandeau: BandeauFlux? {
        BandeauFlux.pour(aveugle: monitorBlind, defautDeSonde: probeFault,
                         sondesSuspectes: probesSuspect, perime: feedStale, ageSeconds: feedAgeSeconds,
                         relance: probeFaultRelaunch)
    }

    /// La pastille des services de l'en-tête : le COMPTE (« 39/39 ») tant que le flux est fiable ; sinon SA capsule,
    /// celle de l'Ambient (`CapsuleServices(flux:)`, un texte, une teinte, une seule source), qui prend la place du
    /// compte : un compte tiré d'états qu'on ne peut plus croire dirait « tout va bien ». Hauteur d'en-tête constante.
    ///
    /// Toucher la pastille ouvre la carte Services : la phrase complète du flux (`BandeauFlux.detail`, y compris ce que
    /// dit le moteur de la relance du Mac) s'y lit en entier, ce qu'une pastille d'une ligne ne peut pas porter.
    ///
    /// Le contenu change EN PLACE, en relais (`apparition(.relais)`) : l'ancien s'efface, le nouveau paraît, et le partant ne
    /// compte plus dans la mise en page, donc l'en-tête ne déborde pas le temps du fondu. La porte est au-dessus du `if`.
    private var pastilleServices: some View {
        let capsule = bandeau.map(CapsuleServices.init(flux:))
        return ZStack(alignment: .topLeading) {
            Group {
                if let c = capsule {
                    capsuleFlux(c)
                } else {
                    chip(icon: "circle.fill", value: d.services.isEmpty ? "—" : "\(d.servicesOK)/\(d.servicesTotal)",
                         tint: d.incident != nil ? p.accent : (d.hasWarn ? p.gold : p.moss))
                }
            }
            .id(capsule?.texte ?? "compte")
            .apparition(.relais)
        }
        .porte(.murPastilleFlux, value: capsule)
        .contentShape(Rectangle())
        .sourceDeCarte(.pastilleServices, rayon: Self.rayonPastille)
        .onTapGesture(coordinateSpace: .named("canvas")) {
            onOpen(SourceCarte(kind: .services, id: .pastilleServices, point: $0))
        }
        .help(L("Services"))
        .accessibilityAddTraits(.isButton)
    }

    /// Le rayon des pastilles de l'en-tête.
    fileprivate static let rayonPastille: CGFloat = 14

    /// La capsule d'un flux qu'on ne peut plus croire : le point de la capsule de l'Ambient, dans la teinte de
    /// `CapsuleServices` (ambre), et son texte. Même hauteur et même forme que les pastilles voisines.
    ///
    /// Le texte passe sur DEUX lignes (`CapsuleServices.lignes`) : « Le Mac ne peut plus sonder » fait 215 pt sur une
    /// ligne à 16 pt, plus de deux fois « 39/39 », et l'en-tête n'a pas cette place (largeur utile 912 pt, mesurée par
    /// `PastilleFluxTests`). Sur deux lignes la capsule reste dans ce que l'en-tête laisse, sans couper la date ni les
    /// boutons.
    private func capsuleFlux(_ c: CapsuleServices) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "circle.fill").font(.system(size: 11)).foregroundStyle(p.couleur(c.teinte))
            Text(c.lignes.joined(separator: "\n"))
                .font(Typo.sans(Self.policeCapsuleFlux, weight: .semibold)).foregroundStyle(p.text)
                .lineSpacing(Self.interligneCapsuleFlux)
                .multilineTextAlignment(.leading).fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: Self.hauteurPastille)
        .background(p.couleur(c.teinte).opacity(0.16), in: RoundedRectangle(cornerRadius: Self.rayonPastille))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(c.texte)
    }

    /// La police de la capsule d'un flux (le texte est sur deux lignes : voir `capsuleFlux`).
    fileprivate static let policeCapsuleFlux: CGFloat = 14
    /// Resserre les deux lignes pour qu'elles tiennent dans la hauteur d'une pastille.
    fileprivate static let interligneCapsuleFlux: CGFloat = -4
    /// La hauteur d'une pastille de l'en-tête (le compte, la météo, la capsule d'un flux).
    fileprivate static let hauteurPastille: CGFloat = 44

    private func chip(icon: String, value: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 14)).foregroundStyle(tint)
            Text(value).font(Typo.number(20)).foregroundStyle(p.text)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(p.surface, in: RoundedRectangle(cornerRadius: Self.rayonPastille))
    }
}

// MARK: - Ambient (tout va bien + musique plein cadre)

struct AmbientScene: View {
    let p: Palette
    let d: DisplayState
    let ns: Namespace.ID
    var coverColors: [Color] = []
    var coverDark: Bool = true
    var dynamism: Double = 0.6
    var levels: () -> AudioLevels = { .zero }
    var lyrics: Lyrics? = nil
    var position: () -> Double = { 0 }
    var showLyrics: Bool = false
    var parolesEnAttente: Bool = false
    var onToggleLyrics: () -> Void = {}
    var lyricsOffset: Double = 0
    var onNudgeLyrics: (Double) -> Void = { _ in }
    var onControl: (SpotifyAction) -> Void = { _ in }
    /// Toucher la capsule d'une unité mène à sa page (la capsule Agents, 07/10 : signal discret, la musique reste).
    var onPageDuMur: (DashPage) -> Void = { _ in }
    /// Toucher la capsule des services ouvre leur carte.
    var onOpen: (SourceCarte) -> Void = { _ in }
    /// La demi-hauteur de la capsule : la carte part de sa forme.
    private static let rayonCapsule: CGFloat = 19
    /// Fiabilité du flux de surveillance (cf. `pastilleServices` du Dashboard, même capsule) : sans elle, la capsule
    /// dirait « Tout va bien » sur des états figés.
    var monitorBlind: Bool = false
    var feedStale: Bool = false
    var probeFault: Bool = false
    var probesSuspect: Bool = false
    /// Les cartes à droite de la page, sur un écran très large (`AdaptationMur.panneau`).
    var panneau: AffichageMur.Page? = nil
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    var goal: Double = 2000

    @Environment(\.sceneMusicale) private var sceneMusicale
    @Environment(\.salutImpose) private var salutImpose
    @Environment(\.planCanevas) private var plan
    /// Le canevas de la PAGE : sur un écran très large elle reste la référence, à gauche (le fond, lui, couvre tout).
    private var planPage: PlanCanevas { plan.doublePanneau ? .reference : plan }
    static let hauteurMusiqueMaximale: CGFloat = 400
    @Environment(\.gabaritMusique) private var gabarit
    /// La page se met debout (23/12) : pleine largeur, texte à sa taille. Le gabarit d'un plugin, lui, est dessiné à une
    /// taille fixe : il reste réduit en entier.
    private var debout: Bool {
        if case .plugin = gabarit.ambient { return false }
        return planPage.enHauteur
    }
    @Environment(\.choregraphieMusique) private var choregraphie
    @Environment(\.mouvementReduit) private var reduit
    /// La scène de la musique : celle de la racine (anti-rebond, passages), sinon déduite de l'état affiché.
    private var scene: SceneMusicale { sceneMusicale ?? .depuis(d.now) }
    /// Le glow de la pochette : en lecture, et en pause où il s'assoupit (sauf « effacer », tâche #73) ; il part à l'arrêt.
    private var glowing: Bool { PlanDecorMusical.fondPochette(scene.phase, choregraphie, couleurs: !coverColors.isEmpty) }
    /// L'heure réduite = la musique JOUE, d'après la phase retenue par l'anti-rebond (comme le fond) : un relevé qui
    /// rebondit une fraction de seconde ne fait pas respirer l'heure.
    private var horlogeReduite: Bool { scene.phase == .lecture }
    /// La taille de l'heure au repos (pause, arrêt) et en lecture, en points du canevas.
    static let horlogeRepos: CGFloat = 96
    static let horlogeLecture: CGFloat = 46
    private var echelleHorloge: Double { horlogeReduite ? Double(Self.horlogeLecture / Self.horlogeRepos) : 1 }
    // Palette LISIBLE par-dessus le glow (encre/accent dérivés du fond effectif).
    private var pp: Palette { glowing ? p.legibleOver(coverColors, dark: coverDark) : p }

    var body: some View {
        ZStack {
            // Fond dynamique assorti à la pochette (sombre si pochette sombre, clair
            // sinon) UNIQUEMENT quand ça joue ; sinon fond du thème. Le fond du thème est TOUJOURS posé dessous : le glow
            // s'y fond (et s'en efface) sans laisser voir la fenêtre au milieu d'un fondu croisé entre deux fonds.
            p.bg.ignoresSafeArea()
            if glowing {
                GlowBackground(colors: coverColors, base: pp.bg, dark: coverDark, dynamism: dynamism, levels: levels,
                               passage: PassageDecor.depuis(scene, choregraphie, reduit: reduit))
                    .apparition(.fondu)
            }

            VStack(alignment: .leading, spacing: 0) {
                // Barre haute : horloge réduite (mais lisible) + état.
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        // 46 points en lecture, 96 en pause ou à l'arrêt, en GLISSANT de l'une à l'autre (10/12 : la
                        // page sautait à la pause). Une seule police, la grande, mise à l'échelle sous le `drawingGroup`
                        // (cf `CadreALEchelle`) ; le jour et le bloc musique suivent dans la même transaction.
                        CadreALEchelle(echelle: echelleHorloge) {
                            HeureDuMur(heure: d.clock, corps: Self.horlogeRepos, encre: pp.text, rastre: false)
                                .scaleEffect(echelleHorloge, anchor: .topLeading)
                                .drawingGroup()
                                .allowsHitTesting(false)
                        }
                        // La pause s'assoupit au rythme du fond (`assoupir`, 1,2 s) ; la reprise revient en ressort.
                        .animationMouvement(horlogeReduite ? .page : .assoupir, value: horlogeReduite)
                        // Sans lieu (P3), le jour seul : un « — » après le jour ne dirait rien.
                        Text(d.weather.lieuManquant ? d.dayLabel : "\(d.dayLabel) · \(d.weather.temp)")
                            .font(Typo.sans(16)).foregroundStyle(pp.textMuted)
                    }
                    Spacer()
                    // Capsule d'une unité (Agents) EN HAUT À DROITE, à côté de « Tout va bien » (07/10 : « il y a
                    // plus de place en haut à droite »), jamais en bas.
                    if let c = capsuleUnite {
                        Button(action: { onPageDuMur(c.page) }) {
                            HStack(spacing: 9) {
                                Circle().fill(couleur(c.teinte)).frame(width: 9, height: 9)
                                Text(c.texte).font(Typo.sans(15, weight: .medium)).foregroundStyle(pp.text)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(c.teinte == .attend ? pp.accent.opacity(0.18) : pp.text.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(c.aide)
                        .apparition(.fondu)
                    }
                    // L'état des services se montre TOUJOURS, panne comprise (07/10 : « pk je
                    // voi plus l'état des conteneurs depuis la page musique ») : avant, la capsule se
                    // cachait justement quand un service tombait.
                    if let c = capsuleServices {
                        HStack(spacing: 9) {
                            Circle().fill(couleur(c.teinte)).frame(width: 9, height: 9)
                            Text(c.texte).font(Typo.sans(15, weight: .medium)).foregroundStyle(pp.text)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(c.teinte == .panne ? pp.accent.opacity(0.18) : pp.text.opacity(0.10), in: Capsule())
                        .contentShape(Capsule())
                        // La même carte que la pastille du Dashboard et que la tuile (17/12 : « quand je clique
                        // dessus, ne ramène pas vers la page des services comme le widget ») : ici, rien ne répondait.
                        .sourceDeCarte(.capsuleServices, rayon: Self.rayonCapsule)
                        .onTapGesture(coordinateSpace: .named("canvas")) {
                            onOpen(SourceCarte(kind: .services, id: .capsuleServices, point: $0))
                        }
                        .help(L("Services"))
                        .accessibilityAddTraits(.isButton)
                        .apparition(.fondu)
                    }
                }
                // Les capsules arrivent, repartent et changent de texte en fondu : la porte est sur la barre, au-dessus des `if`.
                .porte(.ambientCapsules, value: CapsulesAmbient(unite: capsuleUnite, services: capsuleServices))
                // Le bloc PREND toute la place sous la barre (16 points de marge de part et d'autre) et y pose ses deux
                // dispositions : passer des paroles au lecteur ne change plus sa hauteur. Avant, entre deux `Spacer`, la
                // disposition des paroles (364 points) débordait de la place (325) et repoussait l'horloge de 16 points.
                Group {
                    if d.musiqueABrancher {
                        // Aucun compte et rien à montrer : la même phrase que la tuile, jamais un lecteur vide (25/12).
                        InvitationABrancher(p: pp, texte: .musique, cible: MusiqueABrancherVue.cible, gabarit: .heros)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        MusicBlock(p: pp, now: d.now, ns: ns, large: true,
                                   lyrics: lyrics, position: position,
                                   showLyrics: showLyrics, parolesEnAttente: parolesEnAttente, onToggleLyrics: onToggleLyrics,
                                   lyricsOffset: lyricsOffset, onNudgeLyrics: onNudgeLyrics,
                                   onControl: onControl, levels: levels, dynamism: dynamism)
                    }
                }
                    // Un écran plus haut ne doit pas écarter les commandes de la pochette : le bloc garde sa hauteur, centré.
                    .frame(maxHeight: planPage == .reference || debout ? .infinity : Self.hauteurMusiqueMaximale)
                    .frame(maxHeight: .infinity)
                    .padding(.vertical, 16)
                    .modifier(EntreeDuMur(rang: 0))
            }
            .padding(debout ? 32 : 48)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contenuPlein(minimum: debout ? planPage.canevas.width : 960)   // le fond, lui, remplit tout le canevas
            .glowLegible(pp.text, active: glowing)   // lisibilité garantie sur le glow
            .environment(\.planCanevas, planPage)
            .frame(width: plan.doublePanneau ? plan.panneauGauche.width : nil,
                   height: plan.doublePanneau ? plan.panneauGauche.height : nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // Les autres cartes du mur, à droite, sur la lumière de la pochette.
            if plan.doublePanneau, let panneau {
                PanneauCartes(p: p, d: d, page: panneau, cadre: plan.panneauDroit, modules: modules, vitre: glowing,
                              onControl: onControl, onOpen: onOpen, goal: goal)
            }
        }
        // Le glow arrive et repart en fondu, et la palette lisible dessus (encre, accent) glisse avec lui : la porte est
        // sur la racine, au-dessus du `if` du fond ET des textes qui lisent `pp`.
        .porte(.ambientFond, value: glowing)
        // Les couleurs de la pochette pour le néon et l'onde d'un gabarit de musique. Posées même sans glow (musique en
        // pause) : le gabarit garde alors sa teinte plutôt que de retomber sur l'encre.
        .environment(\.teintePochette, TeintePochette(couleurs: coverColors))
    }

    /// Les capsules du haut, d'après l'état (la valeur de la porte `ambientCapsules` ET ce que le rendu montre).
    /// La capsule de la première unité qui a quelque chose à dire (aujourd'hui, la seule : les agents).
    fileprivate var capsuleUnite: CapsuleAmbient? { Self.capsuleUnite(d, masquee: salutImpose != nil) }
    /// Mur masqué : aucune, comme l'en-tête du Dashboard. Une unité peut lire son propre modèle, que le masque ne vide pas.
    static func capsuleUnite(_ d: DisplayState, masquee: Bool, unites: [any UniteDashboard] = RegistreUnites.toutes) -> CapsuleAmbient? {
        masquee ? nil : unites.lazy.compactMap { $0.capsuleAmbient(d) }.first
    }
    fileprivate var capsuleServices: CapsuleServices? {
        CapsuleServices.pour(d, aveugle: monitorBlind, perime: feedStale,
                             defautDeSonde: probeFault, sondesSuspectes: probesSuspect)
    }
}

/// La valeur de la porte `ambientCapsules` : les deux capsules, comparées ensemble.
private struct CapsulesAmbient: Equatable {
    let unite: CapsuleAmbient?
    let services: CapsuleServices?
}

extension AmbientScene {
    /// La table des teintes est celle de la palette (`Palette.couleur`), la même que la pastille du Dashboard.
    fileprivate func couleur(_ t: CapsuleServices.Teinte) -> Color { pp.couleur(t) }

    fileprivate func couleur(_ t: TeinteCapsule) -> Color {
        switch t {
        case .attend: return pp.accent        // seul l'orange d'accent dit « t'attend »
        case .alerte: return pp.gold          // quota, compte, erreur, lanceur muet
        case .calme:  return pp.textMuted
        }
    }
}

/// Pourquoi les états des services ne sont pas fiables — UNE table pour la pastille du Dashboard, la
/// capsule de l'Ambient (`CapsuleServices(flux:)` en tire son texte : le TITRE d'ici, jamais recopié) et la
/// carte Services (le titre, l'icône et la phrase complète `detail`), PURE et testée. Plus un bandeau dans la
/// colonne du Dashboard : il décalait la grille. Priorité : cécité (le Mac n'a plus de réseau) > défaut de
/// sonde (le Mac ne peut plus ouvrir de connexion) > sondes suspectes (presque tout échoue mais le
/// serveur tourne) > flux périmé (le watchdog n'écrit plus). nil = flux sain.
struct BandeauFlux: Equatable {
    enum Cause: Equatable { case aveugle, defautDeSonde, sondesSuspectes, perime }
    let cause: Cause
    let titre: String
    let detail: String
    let icone: String

    /// - `relance` : ce que le MOTEUR dit de la relance automatique (`system.probe_fault_relaunch`). La
    ///   bannière ne promet « elle va se relancer » que sur `.prevue` ; sinon elle dit pourquoi non, ou
    ///   propose la relance à la main. nil (clé absente, ancien moteur) : aucune promesse.
    static func pour(aveugle: Bool, defautDeSonde: Bool, sondesSuspectes: Bool, perime: Bool,
                     ageSeconds: TimeInterval, relance: RaisonDeRelance? = nil) -> BandeauFlux? {
        if aveugle {
            return BandeauFlux(cause: .aveugle, titre: L("Surveillance en pause"),
                               detail: L("Le Mac a perdu le réseau — états des services non fiables."),
                               icone: "wifi.slash")
        }
        if defautDeSonde {
            return BandeauFlux(cause: .defautDeSonde, titre: L("Le Mac ne peut plus sonder"),
                               detail: detailDefautDeSonde(relance),
                               icone: "exclamationmark.triangle.fill")
        }
        if sondesSuspectes {
            return BandeauFlux(cause: .sondesSuspectes, titre: L("Sondes en cause"),
                               detail: L("Presque tout échoue mais le serveur tourne : états non fiables."),
                               icone: "exclamationmark.triangle.fill")
        }
        if perime {
            // Le titre est celui de la capsule de l'Ambient depuis toujours (« États des services périmés ») : la
            // bannière disait « Watchdog hors-ligne » pour la même cause. Une même chose a le même visage partout ;
            // la cause (le watchdog) reste dans la phrase.
            return BandeauFlux(cause: .perime, titre: L("États des services périmés"),
                               detail: L("Le watchdog n'écrit plus — états figés depuis \(ageLabel(ageSeconds))."),
                               icone: "bolt.horizontal.circle.fill")
        }
        return nil
    }

    /// Une phrase d'une ligne (5", lineLimit 1) par raison de relance, mot pour mot dans les bancs.
    static func detailDefautDeSonde(_ relance: RaisonDeRelance?) -> String {
        switch relance {
        case .prevue:
            return L("Connexions réseau de l'app épuisées : elle va se relancer. États non fiables.")
        case .coupee:
            return L("Connexions réseau de l'app épuisées. Relance automatique coupée : relance l'app à la main.")
        case .enPause:
            return L("Connexions réseau de l'app épuisées. Relance en pause (launchd) : relance l'app à la main.")
        case .tropRecente:
            return L("Connexions réseau de l'app épuisées. Déjà relancée il y a moins de 6 h : relance-la à la main.")
        case .partielle:
            return L("Certaines sondes n'ont pas pu s'ouvrir : ces services sont non vérifiables.")
        case nil:
            return L("Connexions réseau de l'app épuisées. États non fiables.")
        }
    }

    static func ageLabel(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        if m < 1 { return "\(Int(s)) s" }
        if m < 60 { return "\(m) min" }
        return "\(m / 60) h"
    }
}

/// Texte et teinte de la capsule des services de la scène Ambient — PUR et testé.
/// Ordre : un flux qu'on ne peut plus croire (surveillance en pause, sondes en défaut ou suspectes,
/// états périmés) passe avant tout, sinon on afficherait une mesure figée ou fausse comme vraie ; puis
/// les pannes, nommées s'il n'y en a qu'une ; puis ce qui est à surveiller ; sinon « Tout va bien ».
/// Aucun service connu ⇒ nil (jamais « Tout va bien · 0/0 »).
struct CapsuleServices: Equatable {
    enum Teinte: Equatable { case panne, doute, bien }
    let texte: String
    let teinte: Teinte

    static func pour(_ d: DisplayState, aveugle: Bool, perime: Bool,
                     defautDeSonde: Bool = false, sondesSuspectes: Bool = false) -> CapsuleServices? {
        // L'âge ne sert qu'à la phrase de la carte, pas au titre : 0 ici.
        if let flux = BandeauFlux.pour(aveugle: aveugle, defautDeSonde: defautDeSonde,
                                       sondesSuspectes: sondesSuspectes, perime: perime, ageSeconds: 0) {
            return CapsuleServices(flux: flux)
        }
        guard d.servicesTotal > 0 else { return nil }
        let compte = "\(d.servicesOK)/\(d.servicesTotal)"
        let pannes = d.services.filter { $0.status == .down }
        if pannes.count == 1, let s = pannes.first {
            return CapsuleServices(texte: L("\(s.name) en panne · \(compte)"), teinte: .panne)
        }
        if pannes.count > 1 {
            return CapsuleServices(texte: L("\(pannes.count) services en panne · \(compte)"), teinte: .panne)
        }
        if d.hasWarn {
            return CapsuleServices(texte: L("\(d.warnCount) à surveiller · \(compte)"), teinte: .doute)
        }
        return CapsuleServices(texte: L("Tout va bien · \(compte)"), teinte: .bien)
    }
}

extension CapsuleServices {
    /// La capsule d'un flux qu'on ne peut plus croire : le TITRE de la table `BandeauFlux`, en ambre (états douteux,
    /// jamais une panne). La seule porte vers ce texte : l'Ambient (`pour`) et la pastille du Dashboard passent ici.
    /// (Dans une extension : la déclaration garde son `init(texte:teinte:)`.)
    init(flux: BandeauFlux) {
        self.init(texte: flux.titre, teinte: .doute)
    }

    /// Au plus ce nombre de signes, le texte tient sur une seule ligne dans la pastille de l'en-tête (les quatre
    /// titres du flux en ont de 15 à 26 : tous passent sur deux lignes, les quatre capsules ont la même allure).
    static let signesSurUneLigne = 12

    /// Le texte en une ou deux lignes, PURE : la coupe qui rend la plus longue ligne la plus courte (« Surveillance /
    /// en pause », « Le Mac ne peut / plus sonder », « États des / services périmés », « Sondes / en cause »), jamais
    /// un mot seul accroché à la fin (« Surveillance en / pause »). Les deux lignes remises bout à bout, séparées
    /// d'une espace, redonnent `texte`.
    var lignes: [String] {
        let mots = texte.split(separator: " ").map(String.init)
        guard texte.count > Self.signesSurUneLigne, mots.count > 1 else { return [texte] }
        var meilleure: (plusLongue: Int, lignes: [String])?
        for i in 1..<mots.count {
            let a = mots[..<i].joined(separator: " "), b = mots[i...].joined(separator: " ")
            let plusLongue = max(a.count, b.count)
            if meilleure == nil || plusLongue < meilleure!.plusLongue { meilleure = (plusLongue, [a, b]) }
        }
        return meilleure?.lignes ?? [texte]
    }
}

extension Palette {
    /// La couleur d'une teinte de la capsule des services : UNE table, pour l'Ambient (sur sa palette lisible) et pour la
    /// pastille du Dashboard.
    func couleur(_ t: CapsuleServices.Teinte) -> Color {
        switch t {
        case .panne: return accent         // un service tombé : la seule alerte forte du mur
        case .doute: return gold           // à surveiller, ou états qu'on ne peut plus croire
        case .bien:  return moss
        }
    }
}

// MARK: - Briefing (réveil : lignes qui montent + fade)
//
// Le CONTENU vient de `BriefingPlan` (pur, testé). Tant que les données manquent, la scène le DIT :
// une ligne par source (météo, agenda, services), un indicateur qui tourne, cochée à l'arrivée
// (08/11 : « plus humain que de ne rien afficher »). Puis elle FIGE le plan, les lignes
// d'attente remontent en s'effaçant, la salutation glisse à sa place et chaque ligne monte à son
// tour. Une donnée qui arrive ensuite ne réécrit rien : le résumé dit ce qu'il savait au moment de
// parler, le tableau de bord suit.

struct BriefingScene: View {
    let p: Palette
    let d: DisplayState
    /// Ce qu'on sait de l'agenda (`AppModel.agenda`) et si les services ont été réconciliés avec
    /// le serveur (`AppModel.servicesConfirmes`). Jamais `loaded`, qui attend tout le tour (revue 2d6829a).
    var agenda: EtatAgenda = .lu
    var servicesConfirmes: Bool = true
    /// `AppModel.meteoLue` : nil = pas encore tentée. Elle ne retient pas le résumé (la ligne du
    /// jour s'en passe), elle n'a que sa ligne d'attente.
    var meteo: Bool? = true
    var aveugle: Bool = false
    var perime: Bool = false
    /// Attente au plus des données avant de parler avec ce qu'on a (injectable pour les captures).
    var attente: Double = BriefingPlan.attenteChargement
    /// Appelé UNE fois, quand le résumé a été lu (dernière ligne posée + temps de lecture).
    var fini: () -> Void = {}

    @State private var figees: [BriefingLigne]?
    @State private var delaiEcoule = false
    @State private var apparition: Date?
    @State private var attenteMontree = false
    @State private var figerDemande = false
    /// Les lignes d'attente s'effacent : le résumé arrive.
    @State private var attentesParties = false

    private var pret: Bool { servicesConfirmes && agenda != .attente }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HeureDuMur(heure: d.clock, corps: BriefingPlan.corpsHeure, encre: p.text, depuisZero: true, lieu: .reveil)
                LigneQuiMonte(delai: BriefingPlan.delaiDuJour) {
                    Text(verbatim: BriefingPlan.ligneDuJour(d) ?? " ").font(Typo.sans(22)).foregroundStyle(p.textMuted)
                        .lineLimit(1).contentTransition(.opacity).animationMouvement(.fondu, value: d.weather.temp)
                }
            }
            .frame(height: BriefingPlan.hauteurHeure, alignment: .top)
            Spacer(minLength: 16)
            resume
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 54)
        .padding(.top, BriefingPlan.margeHaute)
        .padding(.bottom, 40)
        .contenuPlein(minimum: 760)
        .background(p.bg)   // fond propre → indépendant du letterbox (frameBG)
        .task {
            try? await Task.sleep(for: .seconds(attente))
            guard !Task.isCancelled else { return }
            delaiEcoule = true
        }
        // Prêtes : figer, tout de suite si elles l'étaient dès l'apparition (rien à montrer), sinon
        // après que l'attente a été lue (`delaiAvantDeFiger`). La tâche ne fait que DEMANDER :
        // `figer` tourne dans `onChange`, dont la fermeture voit la vue COURANTE (une tâche garde la
        // copie de son lancement, où `d` peut être en retard).
        .task(id: pret) {
            if apparition == nil { apparition = Date(); attenteMontree = !pret }
            guard pret, figees == nil, let apparition else { return }
            let delai = BriefingPlan.delaiAvantDeFiger(pretesDesLApparition: !attenteMontree,
                                                      ecoule: Date().timeIntervalSince(apparition))
            if delai > 0 {
                try? await Task.sleep(for: .seconds(delai))
                guard !Task.isCancelled else { return }
            }
            figerDemande = true
        }
        .onChange(of: figerDemande) { _, f in if f { figer() } }
        .onChange(of: delaiEcoule) { _, e in if e { figer() } }
        // Lecture puis `fini` : une tâche liée à la scène, annulée si elle disparaît avant (tap).
        // Relancée quand `figees` passe de nil au plan : elle voit alors le plan courant.
        .task(id: figees?.count ?? 0) {
            guard let l = figees else { return }
            let duree = BriefingPlan.delai(l.count - 1, sur: l.count) + BriefingPlan.ressort
                + BriefingPlan.lecture(l.count)
            try? await Task.sleep(for: .seconds(duree))
            guard !Task.isCancelled else { return }
            fini()
        }
    }

    private var resume: some View {
        VStack(alignment: .leading, spacing: BriefingPlan.espacement) {
            let lignes = figees ?? [BriefingPlan.ligneDuSalut]
            ForEach(Array(lignes.enumerated()), id: \.element.id) { i, l in
                LigneQuiMonte(delai: BriefingPlan.delai(i, sur: lignes.count)) { BriefingLigneVue(l: l, p: p) }
                    .frame(height: BriefingPlan.hauteur(l.style), alignment: .leading)
            }
            if figees == nil, attenteMontree {
                let attentes = BriefingPlan.chargements(meteo: meteo, agenda: agenda, servicesConfirmes: servicesConfirmes)
                ForEach(Array(attentes.enumerated()), id: \.element.id) { i, c in
                    LigneQuiMonte(delai: 0.15 + 0.2 * Double(i)) { BriefingChargementVue(c: c, p: p) }
                        .frame(height: BriefingPlan.hauteur(.element), alignment: .leading)
                        // Sans lien avec ce qui suit : elles remontent en s'effaçant (AGENTS.md), leur place gardée jusque-là.
                        .offset(y: attentesParties ? -8 : 0).opacity(attentesParties ? 0 : 1)
                        .transition(.identity)
                }
            }
        }
    }

    private func figer() {
        guard figees == nil, !attentesParties else { return }
        // Rien n'est arrivé à temps : le mur, qui montre déjà ses cartes en attente, vaut mieux qu'une phrase qui dit qu'on ne sait
        // pas (24/12 : quinze secondes d'écran presque vide au lancement).
        guard !BriefingPlan.rienADire(agenda: agenda, servicesConfirmes: servicesConfirmes, aveugle: aveugle, perime: perime) else {
            fini()
            return
        }
        let l = BriefingPlan.lignes(d, agenda: agenda, servicesConfirmes: servicesConfirmes,
                                    aveugle: aveugle, perime: perime)
        // La salutation GLISSE vers sa place (une seule spring, jamais un saut), les autres lignes montent chacune à leur tour
        // (`LigneQuiMonte`). Les lignes d'attente s'effacent AVANT : la salutation descendait à travers elles (vu le 24/12).
        guard attenteMontree else { return Mouvement.changer(.briefing) { figees = l } }
        Mouvement.changer(.fonduCourt) { attentesParties = true }
        Task {
            try? await Task.sleep(for: .seconds(BriefingPlan.departDesAttentes * Mouvement.ralentiDeBanc))
            Mouvement.changer(.briefing) { figees = l }
        }
    }
}

/// Une source attendue : un indicateur qui tourne, puis une coche (ou un point d'exclamation or).
struct BriefingChargementVue: View {
    let c: BriefingChargement
    let p: Palette

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                switch c.etat {
                case .enCours:
                    IndicateurQuiTourne(couleur: p.accent).apparition(.fondu)
                case .lue:
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .bold))
                        .foregroundStyle(p.moss).apparition(.echelle(0.4))
                case .manquee:
                    Image(systemName: "exclamationmark").font(.system(size: 15, weight: .bold))
                        .foregroundStyle(p.gold).apparition(.echelle(0.4))
                }
            }
            .frame(width: 20, height: 20)
            Text(c.texte).font(Typo.sans(21))
                .foregroundStyle(c.etat == .enCours ? p.textMuted : p.textDim)
                .lineLimit(1)
                .contentTransition(.opacity)
        }
        .animationMouvement(.carte, value: c.etat)
    }
}

/// Le dessin d'UNE ligne du résumé, sans cadre : la scène lui pose la hauteur du plan, les tests
/// mesurent sa hauteur naturelle contre cette réserve (`BriefingPlan.hauteur`).
struct BriefingLigneVue: View {
    let l: BriefingLigne
    let p: Palette

    var body: some View {
        switch l.style {
        case .salut:
            Text(l.texte).font(Typo.serif(34)).foregroundStyle(p.text)   // la taille du salut de l'en-tête du mur
                .lineLimit(1).minimumScaleFactor(0.7)
        case .entete:
            Text(l.texte).font(Typo.serif(32)).foregroundStyle(p.textMuted)
                .lineLimit(1).minimumScaleFactor(0.75).truncationMode(.tail)
        case .element:
            Text(l.texte).font(Typo.sans(23)).foregroundStyle(p.textMuted)
                .lineLimit(1).truncationMode(.tail)
        case .note:
            Text(l.texte).font(Typo.sans(17)).foregroundStyle(p.textDim).lineLimit(1)
        case .etat(let t):
            HStack(spacing: 10) {
                Circle().fill(couleur(t)).frame(width: 11, height: 11)
                Text(l.texte).font(Typo.sans(23)).foregroundStyle(t == .bien ? p.moss : p.text)
                    .lineLimit(1).truncationMode(.tail)
            }
        }
    }

    private func couleur(_ t: BriefingLigne.Teinte) -> Color {
        switch t {
        case .panne: return p.accent      // même code que la capsule services de l'Ambient
        case .doute: return p.gold
        case .bien: return p.moss
        case .inconnu: return p.textDim
        }
    }
}

/// Une ligne qui monte et apparaît UNE fois, à son apparition, après son délai. L'état vit dans
/// la ligne : la salutation déjà montée ne rejoue pas quand les autres lignes arrivent.
private struct LigneQuiMonte<Contenu: View>: View {
    let delai: Double
    @ViewBuilder let contenu: () -> Contenu
    @State private var visible = false
    var body: some View {
        contenu()
            .opacity(visible ? 1 : 0)
            .decalage(y: visible ? 0 : 26)
            .onAppear {
                Mouvement.changer(.briefing, delai: delai) { visible = true }
            }
    }
}
