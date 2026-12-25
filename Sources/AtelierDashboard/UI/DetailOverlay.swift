import SwiftUI
import AppKit
import MonitorEngine

// Overlay PLEIN CADRE affiché au clic sur un widget → ses vraies options/détails.
// Apparition scale+opacity (robuste, rend partout). Fermeture : clic hors panneau,
// bouton ✕, ou Échap (géré par RootView). La molette/auto-surface sont gelées
// pendant l'ouverture (cf AppModel.detail).
///
/// Le titre et le contenu viennent de l'unité (`ModuleUnite.carte`, P1) : ce fichier ne nomme plus aucune unité.
struct DetailOverlay: View {
    let p: Palette
    let kind: WidgetKind
    let d: DisplayState
    let ns: Namespace.ID
    var goal: Double = 2000
    /// Le profil du navigateur où s'ouvrent les liens d'une carte (Réglages › Général).
    var profilNavigateur: String = ""
    var onControl: (SpotifyAction) -> Void = { _ in }
    var onClose: () -> Void = {}
    /// Pourquoi les états des services ne sont pas fiables (nil = flux sain) : la carte Services dit la phrase complète que
    /// la pastille de l'en-tête (une ligne) ne peut pas porter.
    var flux: BandeauFlux? = nil
    /// Les raccourcis de la carte « … » (la rangée de l'en-tête, en entier).
    var raccourcis: [Raccourci] = []
    /// Un raccourci de la carte mène à une page ou une carte du Dashboard.
    var onPage: (PageInterne, OrigineCarte) -> Void = { _, _ in }
    /// Les modèles que les captures et les épreuves injectent (vide = les instances de l'app ; chaque carte lit le sien).
    var injections: InjectionsCartes = []
    /// La carte détaillée d'un PLUGIN (tâche #82) : son nom et sa vue, pour un `kind` qu'aucune unité ne porte
    /// (`EntreePlugin.kindCarte`). Toujours paginée : jamais de zone défilante.
    var cartePlugin: (WidgetKind) -> (titre: String, contenu: AnyView)? = { _ in nil }
    /// Ce qu'une unité pose sur la ligne du titre de la carte d'un plugin qu'elle complète (`CartePluginHabillee.enTete`).
    var enTetePlugin: AnyView? = nil

    /// Ce que l'unité déclare. Une carte qu'aucune unité enregistrée ne porte n'a rien à montrer (aucun chemin ne l'ouvre :
    /// la grille ne pose pas un widget inconnu).
    private var detail: (titre: String, defilement: DetailUnite.Defilement, contenu: AnyView) {
        let module = RegistreModules.module(kind)
        if module == nil, let c = cartePlugin(kind) { return (c.titre, .paginee, c.contenu) }
        let contexte = ContexteCarte(p: p, d: d, ns: ns, goal: goal, profilNavigateur: profilNavigateur,
                                     onControl: onControl, onClose: onClose,
                                     flux: flux, raccourcis: raccourcis, onPage: onPage, injections: injections)
        switch module?.carte(contexte) {
        case .carte(let titre, let defilement, let contenu)?: return (titre, defilement, contenu)
        // Une unité sans carte (l'horloge) garde son nom et une page vide, comme avant P1.
        case .aucune?, nil: return (module?.titre ?? kind.rawValue, .defile, AnyView(EmptyView()))
        }
    }

    @Environment(\.planCanevas) private var plan

    /// En hauteur, une carte qui sait se mettre debout prend la largeur du canevas sans réduction : son texte garde sa taille.
    private var largeurMinimale: CGFloat {
        let module = RegistreModules.module(kind)
        return (plan.enHauteur ? module?.largeurMinimaleDeCarteDebout : module?.largeurMinimaleDeCarte) ?? 960
    }

    var body: some View {
        let detail = detail
        // La carte a GRANDI depuis sa source jusqu'à la PLEINE PAGE (le morph, `MorphInstantane`, joué par
        // `Presentation` ; elle est mise en page UNE fois, à sa taille finale). Retour : Échap · ⌘← · glisser sur le côté.
        // PAS de ✕ : c'est une carte plein écran, pas un overlay.
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(detail.titre).font(Typo.serif(30)).foregroundStyle(p.text)
                Spacer()
                if let enTetePlugin { enTetePlugin.padding(.trailing, 8) }
                Button(action: onClose) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        Text(L("Retour")).font(Typo.sans(13, weight: .medium))
                    }
                    .foregroundStyle(p.textDim)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(p.surfaceDeep.opacity(0.6), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(L("Échap · ⌘← · bouton latéral « précédent » de la souris"))
            }
            .padding(.bottom, 16)

            if detail.defilement != .defile {
                // Cartes paginées ou à hauteur fixe (l'unité le déclare) : JAMAIS de zone défilante.
                // Un conteneur défilant capte le geste de la molette même quand rien ne défile, et sur le
                // mur la molette change de page ; ces cartes se paginent par boutons ‹ ›.
                detail.contenu.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                // La carte défile « comme un doigt » (clic-glisser) ET à la molette.
                DragScroll {
                    detail.contenu.frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .padding(34)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contenuPlein(minimum: largeurMinimale)
        .background(p.bg)
        .ignoresSafeArea()
    }
}

// Détail Services : liste complète + actions par service (Ouvrir / Tester / Logs /
// Restart conteneur AVEC confirmation). SSH/HTTP via ServiceActions.
/// L'état de la carte Services : ce que la personne a ouvert, lu, confirmé. Un type à part (et non des `@State` dans la
/// vue) pour que le test mette la carte dans chaque état SANS toucher aux actions (ouvrir une adresse, tester en HTTP, lire
/// des logs ou redémarrer un conteneur par SSH).
@MainActor @Observable
final class EtatServicesDetail {
    var selected: String?        // service développé
    var logs: String = ""
    var busy = false
    var confirmRestart: String?  // conteneur en attente de confirmation
    var toast: String?

    nonisolated init() {}
}

struct ServicesDetail: View {
    let p: Palette
    let services: [ServiceItem]
    /// Pourquoi les états ne sont pas fiables (nil = flux sain). En tête de carte : la phrase complète que l'ancien bandeau du
    /// Dashboard portait, maintenant que l'en-tête n'en garde que la pastille.
    let flux: BandeauFlux?
    /// Rien à surveiller (`DisplayState.servicesAConfigurer`) : la carte dit comment ajouter un service.
    let aConfigurer: Bool

    @State private var etat: EtatServicesDetail
    /// Debout, les lignes se touchent au doigt : plus hautes, en cartes.
    @Environment(\.planCanevas) private var plan

    /// `etat` : l'état de départ, que seul un test fournit ; la carte vivante part d'un état vide.
    init(p: Palette, services: [ServiceItem], flux: BandeauFlux? = nil, aConfigurer: Bool = false,
         etat: EtatServicesDetail = EtatServicesDetail()) {
        self.p = p
        self.services = services
        self.flux = flux
        self.aConfigurer = aConfigurer
        _etat = State(initialValue: etat)
    }

    private var sorted: [ServiceItem] {
        let rank: (ServiceItem.Status) -> Int = { switch $0 { case .down: 0; case .warn: 1; case .ok: 2 } }
        return services.sorted { rank($0.status) != rank($1.status) ? rank($0.status) < rank($1.status) : $0.name < $1.name }
    }

    var body: some View {
        VStack(spacing: 8) {            // scroll géré par la carte (DetailOverlay)
            if let flux { FluxPhrase(p: p, flux: flux).apparition(.remontee()) }
            // Une carte sans ligne ne reste jamais blanche (25/12) : elle dit comment ajouter un service, ou qu'on attend
            // le premier relevé. Sous une phrase de flux, celle-ci suffit.
            if services.isEmpty, flux == nil {
                VStack(spacing: 12) {
                    if aConfigurer {
                        InvitationABrancher(p: p, texte: .services, cible: .services, gabarit: .heros)
                    } else {
                        ProgressView().controlSize(.small)
                        Text(L("Connexion aux services…")).font(Typo.sans(17)).foregroundStyle(p.textDim)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 64)
            }
            ForEach(sorted) { s in row(s) }
        }
        // La phrase du flux arrive et repart en remontée + fondu, les lignes glissent avec elle : la porte est sur la
        // colonne, au-dessus du `if`.
        .porte(.servicesFlux, value: flux)
        .overlay(alignment: .bottom) {
            // Le toast (« URL copiée », « échec restart ») monte et repart en fondu (audit D11) : la porte est sur le
            // `Group`, au-dessus du `if`, dans l'overlay (l'animation ne couvre que son sous-arbre).
            Group {
                if let toast = etat.toast {
                    Text(toast).font(Typo.sans(14, weight: .medium)).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(p.text.opacity(0.85), in: Capsule()).padding(.bottom, 8)
                        .apparition(.remontee())
                }
            }
            .porte(.servicesToast, value: etat.toast)
        }
    }

    @ViewBuilder private func row(_ s: ServiceItem) -> some View {
        let open = etat.selected == s.name
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Circle().fill(s.status.color(p)).frame(width: 10, height: 10)
                Text(s.name).font(Typo.sans(plan.enHauteur ? 21 : 17, weight: .medium)).foregroundStyle(p.text).lineLimit(1)
                Spacer()
                Text(s.meta).font(Typo.sans(plan.enHauteur ? 16 : 13)).foregroundStyle(p.textDim).lineLimit(1)
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12)).foregroundStyle(p.textDim)
            }
            .padding(.vertical, plan.enHauteur ? 22 : 11).padding(.horizontal, plan.enHauteur ? 18 : 14)
            .contentShape(Rectangle())
            .onTapGesture { Mouvement.changer(.fonduCourt) { etat.selected = open ? nil : s.name; etat.logs = "" } }

            if open { actions(s) }
        }
        .background(open ? p.surfaceDeep : (plan.enHauteur ? p.surface : .clear), in: RoundedRectangle(cornerRadius: plan.enHauteur ? 18 : 12))
    }

    @ViewBuilder private func actions(_ s: ServiceItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let url = s.webURL, !url.isEmpty {
                    actBtn(L("Ouvrir"), "arrow.up.right.square") { NSWorkspace.shared.open(URL(string: url)!) }
                    actBtn(L("Copier l'URL"), "doc.on.doc") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url, forType: .string)
                        flash(L("URL copiée"))
                    }
                    actBtn(L("Tester"), "bolt.horizontal") {
                        etat.busy = true
                        Task { let r = await ServiceActions.test(url: url); await MainActor.run { etat.busy = false; flash(r) } }
                    }
                }
                // Les gestes sur le conteneur : seulement si un module les fournit (`ActionsConteneur`, P2f).
                if let c = s.container, !c.isEmpty, ServiceActions.conteneur != nil {
                    actBtn(L("Logs"), "text.alignleft") {
                        etat.busy = true
                        Task { let l = await ServiceActions.logs(container: c)
                            await MainActor.run { etat.busy = false; etat.logs = l ?? L("(logs indisponibles)") } }
                    }
                    actBtn(L("Restart"), "arrow.clockwise", danger: true) { etat.confirmRestart = c }
                }
                if etat.busy { ProgressView().controlSize(.small).apparition(.fondu) }
                Spacer(minLength: 0)
            }
            if let log = s.log, etat.logs.isEmpty, !log.isEmpty {
                logBox(log).apparition(.fondu)
            }
            if !etat.logs.isEmpty { logBox(etat.logs).apparition(.fondu) }
            // Confirmation restart (action infra).
            if etat.confirmRestart == s.container, let c = s.container {
                HStack(spacing: 10) {
                    Text(L("Redémarrer « \(c) » ?")).font(Typo.sans(14, weight: .medium)).foregroundStyle(p.accent)
                    Button(L("Confirmer")) {
                        etat.busy = true; etat.confirmRestart = nil
                        Task { let ok = await ServiceActions.restart(container: c)
                            await MainActor.run { etat.busy = false; flash(ok ? L("\(c) redémarré") : L("échec restart")) } }
                    }.buttonStyle(.plain).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(p.accent, in: RoundedRectangle(cornerRadius: 8))
                    Button(L("Annuler")) { etat.confirmRestart = nil }.buttonStyle(.plain).foregroundStyle(p.textMuted)
                }
                .apparition(.fondu)
            }
        }
        // Le sablier, la boîte de logs et la confirmation du restart arrivent et repartent en fondu, et la carte se recale en
        // glissant (audit D12) : la porte est sur la colonne, au-dessus des `if`. Valeur DÉRIVÉE de ce qui s'affiche.
        .porte(.servicesActions, value: [etat.busy, !etat.logs.isEmpty, !(s.log ?? "").isEmpty && etat.logs.isEmpty,
                                         etat.confirmRestart != nil && etat.confirmRestart == s.container])
        .padding(.horizontal, 14).padding(.bottom, 12)
    }

    private func logBox(_ text: String) -> some View {
        ScrollView { Text(text).font(.system(size: 12, design: .monospaced)).foregroundStyle(p.textMuted)
            .frame(maxWidth: .infinity, alignment: .leading) }
            .frame(maxHeight: 120)
            .padding(10).background(p.bg.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private func actBtn(_ label: String, _ icon: String, danger: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { Image(systemName: icon); Text(label) }
                .font(Typo.sans(13, weight: .medium))
                .foregroundStyle(danger ? p.accent : p.text)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(danger ? p.accent.opacity(0.12) : p.surface, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
    }

    private func flash(_ msg: String) {
        etat.toast = msg
        Task { try? await Task.sleep(for: .seconds(2)); await MainActor.run { if etat.toast == msg { etat.toast = nil } } }
    }
}

// Détail Musique : vrai mini-lecteur Spotify — grande pochette, contrôles + seek +
// volume, contexte playlist, et FILE D'ATTENTE complète scrollable.
struct MusicDetail: View {
    let p: Palette
    let now: NowPlaying
    var onControl: (SpotifyAction) -> Void = { _ in }

    /// Debout, la file d'attente passe sous le lecteur.
    @Environment(\.planCanevas) private var plan
    /// Écran couché de 540 pt de haut (le mur de référence compris) : la grande pochette poussait les commandes hors de la carte,
    /// et leur colonne trop étroite rognait la pochette et le titre à gauche (24/12).
    private var resserree: Bool { plan.canevas.height <= PlanCanevas.reference.canevas.height }
    /// La file ne vient que de la plateforme de Spotify : un produit qui ne lui parle pas n'en réserve pas la place.
    var avecFile = ProduitDashboard.spotify != nil

    var body: some View {
        if avecFile || !now.upNext.isEmpty { avecLaFile } else { seul }
    }

    /// Sans file d'attente : la pochette en grand, et tout le reste face à elle (dessous, sur un écran en hauteur).
    private var seul: some View {
        let cadre = plan.enHauteur ? AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 44))
        let pochette: CGFloat = plan.enHauteur ? 420 : (resserree ? 300 : 380)
        return cadre {
            CoverArt(url: now.artURL, corner: 22).frame(width: pochette, height: pochette)
                .shadow(color: .black.opacity(0.4), radius: 26, y: 12)
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(now.title.isEmpty ? L("Rien en lecture") : now.titreAffiche)
                        .font(Typo.serif(38)).foregroundStyle(p.text).lineLimit(2).minimumScaleFactor(0.6)
                    Text([now.artist, now.album].filter { !$0.isEmpty }.joined(separator: " — "))
                        .font(Typo.sans(20)).foregroundStyle(p.textMuted).lineLimit(1)
                }
                seekBar.padding(.top, 6)
                controls
            }
            .frame(maxWidth: plan.enHauteur ? .infinity : 480, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: plan.enHauteur ? .top : .center)
        .padding(.vertical, 12)
    }

    private var avecLaFile: some View {
        let cadre = plan.enHauteur ? AnyLayout(VStackLayout(alignment: .center, spacing: 28))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 40))
        let pochette: CGFloat = plan.enHauteur ? 420 : (resserree ? 170 : 300)
        return cadre {
            // GAUCHE : pochette + lecteur.
            VStack(alignment: .leading, spacing: resserree ? 12 : 16) {
                CoverArt(url: now.artURL, corner: 22).frame(width: pochette, height: pochette)
                    .shadow(color: .black.opacity(0.4), radius: 26, y: 12)
                Text(now.title.isEmpty ? L("Rien en lecture") : now.titreAffiche)
                    .font(Typo.serif(resserree ? 28 : 34)).foregroundStyle(p.text).lineLimit(resserree ? 1 : 2).minimumScaleFactor(0.6)
                Text([now.artist, now.album].filter { !$0.isEmpty }.joined(separator: " — "))
                    .font(Typo.sans(20)).foregroundStyle(p.textMuted).lineLimit(1)
                seekBar
                controls
                if let pl = now.playlist { Text(L("Depuis · \(pl)")).font(Typo.sans(15, weight: .medium)).foregroundStyle(p.accent) }
                Spacer(minLength: 0)
            }
            // Alignée à gauche : un contenu plus large que la colonne déborde à droite, jamais hors de la carte.
            .frame(width: plan.enHauteur || resserree ? 420 : 360, alignment: resserree ? .leading : .center)

            // DROITE : file d'attente.
            VStack(alignment: .leading, spacing: 12) {
                Text(L("À SUIVRE")).font(Typo.sans(13, weight: .semibold)).tracking(1.2).foregroundStyle(p.textDim)
                if now.upNext.isEmpty {
                    Text(L("File d'attente vide.")).font(Typo.sans(16)).foregroundStyle(p.textDim)
                } else {
                    VStack(alignment: .leading, spacing: 2) {   // scroll géré par la carte
                        ForEach(Array(now.upNext.enumerated()), id: \.offset) { i, t in
                            QueueRow(p: p, index: i, entry: t)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var seekBar: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(p.surfaceDeep)
                    Capsule().fill(p.accent).frame(width: max(0, min(1, now.progress)) * w)
                    Circle().fill(p.text).frame(width: 13, height: 13)
                        .offset(x: max(0, min(1, now.progress)) * w - 6.5)
                }
                .contentShape(Rectangle().inset(by: -10))
                .gesture(DragGesture(minimumDistance: 0).onEnded { g in
                    onControl(.seek(min(1, max(0, g.location.x / w)) * max(1, now.durationSeconds)))
                })
                .allowsHitTesting(now.gestesComplets)   // une source qui ne sait pas se positionner : une barre à lire, pas à toucher
            }
            .frame(height: 7)
            HStack { Text(now.elapsed); Spacer(); Text(now.duration) }
                .font(Typo.sans(12)).foregroundStyle(p.textDim)
        }
        .seulementAvecMorceau(now)
    }

    private var controls: some View {
        HStack(spacing: 20) {
            if now.gestesComplets { ctlActive("shuffle", 16, on: now.shuffling) { onControl(.toggleShuffle) } }
            // Les commandes natives communes de la musique (`CommandesLecture.swift`) : même visage que la tuile.
            GlypheTransport(sens: .precedent, encre: EncreTransport.theme(p), corps: 22) { onControl(.previous) }
                .seulementSi(now.peut(.precedent))
            BoutonLectureVerre(accent: p.accent, encre: EncreTransport.theme(p), support: .uni,
                               enLecture: now.isPlaying, diametre: 58, corps: 22) {
                onControl(now.isPlaying ? .pause : .play)
            }.seulementSi(now.peutBasculer)
            GlypheTransport(sens: .suivant, encre: EncreTransport.theme(p), corps: 22) { onControl(.next) }
                .seulementSi(now.peut(.suivant))
            if now.gestesComplets {
                ctlActive("repeat", 16, on: now.repeating) { onControl(.toggleRepeat) }
                Spacer().frame(width: 8)
                ctl("speaker.wave.1.fill", 15) { onControl(.volumeDown) }
                ctl("speaker.wave.3.fill", 15) { onControl(.volumeUp) }
            }
            Spacer(minLength: 0)
        }
    }

    private func ctl(_ icon: String, _ size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: size)).foregroundStyle(p.textMuted) }
            .buttonStyle(.plain)
    }

    // Bouton à état (shuffle/repeat) : accent + point dessous quand actif, comme Spotify.
    private func ctlActive(_ icon: String, _ size: CGFloat, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: size, weight: on ? .bold : .regular))
                    .foregroundStyle(on ? p.accent : p.textDim)
                Circle().fill(on ? p.accent : .clear).frame(width: 3, height: 3)
            }
        }.buttonStyle(.plain)
    }
}

// Ligne de file d'attente Spotify — survol = fond + icône lecture ; clic = ouvre le
// morceau dans Spotify (recherche, faute d'URI exposée par /me/player/queue côté texte).
private struct QueueRow: View {
    let p: Palette
    let index: Int
    let entry: String      // "Titre — Artiste"
    @State private var hover = false

    var body: some View {
        let parts = entry.components(separatedBy: " — ")
        HStack(spacing: 12) {
            ZStack {
                if hover {
                    Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(p.text)
                } else {
                    Text("\(index + 1)").font(Typo.number(14)).foregroundStyle(p.textDim)
                }
            }.frame(width: 24, alignment: .center)
            VStack(alignment: .leading, spacing: 1) {
                Text(parts.first ?? entry).font(Typo.sans(16, weight: .medium)).foregroundStyle(p.text).lineLimit(1)
                if parts.count > 1 { Text(parts[1]).font(Typo.sans(13)).foregroundStyle(p.textMuted).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if hover { Image(systemName: "arrow.up.right.square").font(.system(size: 12)).foregroundStyle(p.accent) }
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
        .background((hover || index == 0 ? p.surface : .clear), in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture {
            let q = entry.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? entry
            if let url = URL(string: "https://open.spotify.com/search/\(q)") { NSWorkspace.shared.open(url) }
        }
        .help(L("Ouvrir dans Spotify"))
    }
}

// Détail Météo : conditions actuelles + bande horaire 24 h (scroll horizontal) +
// prévisions 7 jours, telles que le fournisseur du produit les donne.
struct WeatherDetail: View {
    let p: Palette
    let w: WeatherInfo

    @Environment(\.planCanevas) private var plan
    /// Une journée entière se partage la largeur (37 pt par heure) ; au-delà, la bande défile.
    private var heuresEtalees: Bool { w.hourly.count <= 24 }

    private var maxHi: Int { w.daily.map(\.hi).max() ?? 1 }
    private var minLo: Int { w.daily.map(\.lo).min() ?? 0 }

    var body: some View {
        if w.lieuManquant {
            // Aucun lieu choisi (P3) : la carte dit où le choisir, jamais une météo inventée.
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: w.icon).font(.system(size: 40)).foregroundStyle(p.textDim)
                Text(WeatherInfo.phraseSansLieu).font(Typo.sans(19)).foregroundStyle(p.text)
                Text(L("Plugins › Météo › Lieu")).font(Typo.sans(15)).foregroundStyle(p.textMuted)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else if w.hourly.isEmpty && w.daily.isEmpty {
            // « ellipsis » : le premier relevé n'est pas encore arrivé (`DisplayState.empty`, lieu qui vient de changer).
            // On attend, on n'annonce pas une panne (25/12).
            VStack {
                Spacer()
                Text(!w.avis.isEmpty ? w.avis : w.icon == "ellipsis" ? L("Chargement des prévisions…") : L("Prévisions indisponibles."))
                    .font(Typo.sans(17)).foregroundStyle(p.textDim)
                Spacer()
            }
                .frame(maxWidth: .infinity)
        } else if plan.enHauteur {
            MeteoDebout(p: p, w: w)
        } else {
            // La grande mise en page si elle tient entière, sinon la resserrée : choisir sur la hauteur du canevas coupait
            // lundi et mardi à 1280 × 800.
            ViewThatFits(in: .vertical) {
                couchee(resserree: false)
                couchee(resserree: true)
            }
        }
    }

    private func couchee(resserree: Bool) -> some View {
            VStack(alignment: .leading, spacing: resserree ? 12 : 26) {
                // En-tête : grosse température + ressenti.
                HStack(alignment: .center, spacing: 22) {
                    IconeMeteo(p: p, nom: w.icon, corps: resserree ? 36 : 58)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w.temp).font(Typo.serif(resserree ? 36 : 56)).foregroundStyle(p.text)
                        Text(w.place + (w.feels.isEmpty ? "" : " · " + L("ressenti \(w.feels)")))
                            .font(Typo.sans(16)).foregroundStyle(p.textMuted)
                        if !w.avis.isEmpty { Text(w.avis).font(Typo.sans(16)).foregroundStyle(p.accent) }
                    }
                    Spacer()
                }

                // Bande horaire 24 h.
                if !w.hourly.isEmpty {
                    VStack(alignment: .leading, spacing: resserree ? 6 : 10) {
                        Text(L("PROCHAINES 24 H")).font(Typo.sans(12, weight: .semibold)).tracking(1.2).foregroundStyle(p.textDim)
                        if heuresEtalees {
                            HStack(spacing: 0) {
                                ForEach(w.hourly) { h in heure(h, resserree: resserree).frame(maxWidth: .infinity) }
                            }
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 18) {
                                    ForEach(w.hourly) { h in heure(h, resserree: resserree) }
                                }
                            }
                        }
                    }
                }

                // 7 jours, avec barre hi/lo proportionnelle.
                if !w.daily.isEmpty {
                    VStack(alignment: .leading, spacing: resserree ? 6 : 10) {
                        Text(L("7 JOURS")).font(Typo.sans(12, weight: .semibold)).tracking(1.2).foregroundStyle(p.textDim)
                        VStack(spacing: resserree ? 1 : 4) {
                            ForEach(w.daily) { d in dayRow(d, resserree: resserree) }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heure(_ h: HourPoint, resserree: Bool) -> some View {
        VStack(spacing: resserree ? 4 : 7) {
            Text(h.hour).font(Typo.sans(13)).foregroundStyle(p.textMuted)
            IconeMeteo(p: p, nom: h.icon, corps: 20).frame(height: 24)
            Text("\(h.temp)°").font(Typo.number(16)).foregroundStyle(p.text)
            if case .quantite = h.pluie {
                // « 1,2 mm » est plus large que la colonne d'une heure.
                Text(h.pluie.seVoit ? h.pluie.texte() : " ").font(Typo.number(11)).foregroundStyle(p.accent)
                    .lineLimit(1).minimumScaleFactor(h.pluie.echelleDuTexte)
            } else {
                Text(h.pluie.seVoit ? h.pluie.texte(colle: true) : " ")
                    .font(Typo.number(11)).foregroundStyle(p.accent)
            }
        }
    }

    private func dayRow(_ d: DayPoint, resserree: Bool) -> some View {
        HStack(spacing: 14) {
            Text(d.day).font(Typo.sans(16, weight: .medium)).foregroundStyle(p.text)
                .frame(width: 56, alignment: .leading)
            IconeMeteo(p: p, nom: d.icon, corps: 18).frame(width: 28)
            Text(d.pluie.seVoit ? d.pluie.texte(colle: true) : "").font(Typo.number(12)).foregroundStyle(p.accent)
                .frame(width: d.pluie.largeurDuTexte(38), alignment: .leading)
            Text("\(d.lo)°").font(Typo.number(15)).foregroundStyle(p.textMuted).frame(width: 34, alignment: .trailing)
            // Barre min→max sur l'amplitude de la semaine.
            GeometryReader { geo in
                let span = max(1, maxHi - minLo)
                let x0 = CGFloat(d.lo - minLo) / CGFloat(span) * geo.size.width
                let x1 = CGFloat(d.hi - minLo) / CGFloat(span) * geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(p.surfaceDeep).frame(height: 5)
                    Capsule().fill(LinearGradient(colors: [p.accent.opacity(0.5), p.accent],
                                                  startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(5, x1 - x0), height: 5).offset(x: x0)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 18)
            Text("\(d.hi)°").font(Typo.number(15)).foregroundStyle(p.text).frame(width: 34, alignment: .leading)
        }
        .padding(.vertical, resserree ? 1 : 5).padding(.horizontal, 8)
    }
}
