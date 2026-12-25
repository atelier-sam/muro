import SwiftUI
import MonitorEngine

// MARK: - Le mur en mode « arranger » (#72, A2a-A2b), posé sur tout le canevas
//
// Le mur s'arrange sur lui-même : la VRAIE grille (`GrilleVue`, mêmes cartes, mêmes formes), inactive, montre le RANGEMENT
// de l'onglet choisi (`disposition`, jamais `resultat` : un échange d'alerte ne se fige pas par erreur) ; un calque de zones
// par-dessus reçoit les touchers (comme `MurReglagesVue`). Le bandeau du haut devient le bac : les onglets Page 1 / Page 2
// (une page 2 vide existe ICI, pas dans le carrousel), les cartes hors du mur, « Terminé » ; dessous, la phrase du dernier
// geste (le refus du MODÈLE, jamais recalculé) ou ce qu'on peut faire.
//
// A2b, le glisser. POURQUOI un `DragGesture` (distance 0) sur le calque des zones, et ni `.draggable`/`.dropDestination` ni un
// moniteur d'événements : la grille réelle est inactive (aucun geste interne de tuile à concurrencer), le glisser-déposer du
// système impose son fantôme et ne sait ni poser une ombre sur NOTRE grille ni refuser en phrase, et le moniteur est réservé à
// l'appui long d'entrée. Un seul geste par zone fait le toucher (moins de 8 pt, `PlanAppuiLong.tolerance`) ET le glisser : pas
// d'arbitrage entre un bouton et un glisser. Les points sont lus dans le repère NOMMÉ de l'arrangeur (`espace`), sous le
// `scaleEffect` du canevas : aucune échelle calculée à la main.
//  - Carte : un FANTÔME suit la main (la vue du module, SANS `.glisse` et dans son propre espace : jamais deux sources d'un même
//    identifiant), sa place quittée est voilée, l'OMBRE se pose sur le cadre des cases visées (`EditionMur.caseVisee`) ;
//    lâchée, `deposer` (échange compris) ; lâchée sur l'onglet de l'autre page, `changerPage`.
//  - Coin (terracotta, en bas à droite de chaque carte) : l'ombre prend la forme que `changerFormeParLaMain` choisirait.
//  - Carte du bac : l'ombre prend la forme que `poserDepuisLeBac` choisirait à la case sous la main.
// Ombre et phrase viennent du `Resultat` d'essai (`SessionArranger.glisser`, `PlanGlisser`) ; rien n'est écrit avant le lâcher.
// Les cartes se déplacent par le ressort de la porte `murWidgets` (une seule spring) ; l'ombre et le fantôme, eux, partent SECS.
//
// A3, UN seul éditeur : la même vue arrange le mur (racine, `SurfaceArranger.mur`) et Réglages › Disposition
// (`MurReglagesVue`, `.reglages`, à l'échelle de la page). Ce qui diffère vient de `session.surface` (pas de « Terminé », Échap
// retenu, Tab au système, les portes de `ReglagesAtteignablesTests`) ; le relais de l'appui long tenu reste au mur (`versCanevas`).
//
// Terracotta : « Terminé » et les coins seulement. La carte choisie est cernée d'encre, la carte en alerte porte une pastille
// rouge (une vraie alerte). Rien de superposé : la phrase vit dans le bandeau, jamais sur une carte. Rien sous 22 pt.

struct ArrangerMurVue: View {
    /// Le repère des gestes et des cadres mesurés (le canevas 960 × 540 de l'arrangeur).
    static let espace = "arranger"

    let p: Palette
    let d: DisplayState
    var modules: [any WidgetModule] = RegistreWidgets.natifs
    @State private var session: SessionArranger
    var onTermine: () -> Void = {}
    @Namespace private var ns
    /// Les cadres RÉELS des cartes à hauteur naturelle, lus de la grille (`CadresTuilesCle`, comme `MurReglagesVue`) : une carte
    /// de rail peut être plus haute ou plus basse que sa case, son contour, son ✕ et son coin suivent la CARTE. Vide (ou carte
    /// qui remplit sa case) : le cadre de la case.
    @State private var mesures: [String: CGRect] = [:]
    /// La largeur du titre de chaque puce du bac, mesurée : les pages du bac en dépendent.
    @State private var largeursPuces: [String: CGFloat] = [:]
    /// La largeur du prix de chaque puce (A4), mesurée : il ne s'affiche que s'il tient (`PlanArranger.puce`).
    @State private var largeursPrix: [String: CGFloat] = [:]
    /// Une main est posée (un des gestes du calque est en cours) : quand elle se lève, la session le sait, même si le système
    /// a abandonné le geste sans lâcher (vue retirée).
    @GestureState private var mainPosee = false

    /// Le mur seulement (la racine) : ramène un point de la fenêtre au canevas, pour reprendre l'appui long TENU qui a ouvert
    /// le mode (`RelaisAppuiLong`). Nil ailleurs (Réglages, captures) : rien n'y est branché.
    var versCanevas: ((CGPoint) -> CGPoint?)?

    init(p: Palette, d: DisplayState, modules: [any WidgetModule] = RegistreWidgets.natifs, mur: ModeleDispositionMur,
         choisie: WidgetRef? = nil, versCanevas: ((CGPoint) -> CGPoint?)? = nil, onTermine: @escaping () -> Void = {}) {
        self.init(p: p, d: d, modules: modules, session: SessionArranger(mur: mur, choisie: choisie), onTermine: onTermine)
        self.versCanevas = versCanevas
    }

    /// Une session déjà préparée (les captures d'un glisser en cours).
    init(p: Palette, d: DisplayState, modules: [any WidgetModule] = RegistreWidgets.natifs, session: SessionArranger,
         onTermine: @escaping () -> Void = {}) {
        self.p = p; self.d = d; self.modules = modules; self.onTermine = onTermine
        _session = State(initialValue: session)
    }

    private let g = GeometrieGrille.mur
    /// Mesures du bandeau (points du canevas). Tout texte est à 22 pt au moins (DESIGN : rien sous 22 sur le mur).
    enum Mesures {
        static let marge: CGFloat = 24
        static let ecart: CGFloat = 16
        static let hauteurBandeau: CGFloat = 96
        /// La rangée onglets · bac · Terminé : assez haute pour une puce à deux lignes (titre, prix), A4. La phrase prend le
        /// reste du bandeau (`hauteurPhrase`), la grille ne bouge pas (même place que sur le mur).
        static let hauteurRangee: CGFloat = 62
        static let ecartBandeau: CGFloat = 4
        static var hauteurPhrase: CGFloat { hauteurBandeau - hauteurRangee - ecartBandeau }
        static let largeurOnglets: CGFloat = 212
        static let largeurTermine: CGFloat = 140
        static let ecartBac: CGFloat = 8
        static let fleche: CGFloat = 36
        static let intitule: CGFloat = 108
        static let poignee: CGFloat = 34
        /// La zone de prise du coin de taille (≥ 30 pt, PLAN A2).
        static let coin: CGFloat = 40
        static let margePuce: CGFloat = 12
        static let hauteurPuce: CGFloat = 60
        /// Une ligne de la puce (titre ou prix, 22 pt) : deux tiennent dans `hauteurPuce`.
        static let lignePuce: CGFloat = 28
        /// Assez pour « un fichier de services » à 22 pt (A4) ; un prix plus long laisse la puce à son titre seul.
        static let largeurMaxPuce: CGFloat = 264
        /// L'échelle de la carte tenue : soulevée, sans changer de taille au point de mentir sur sa forme.
        static let soulevee: CGFloat = 1.03
        /// Où la grille est posée dans le repère de l'arrangeur (marge, bandeau, écart) : la même place que sur le mur.
        static var origineGrille: CGPoint { CGPoint(x: marge, y: marge + hauteurBandeau + ecart) }
    }

    var body: some View {
        VStack(spacing: Mesures.ecart) {
            bandeau.frame(height: Mesures.hauteurBandeau)
            grille.frame(width: g.zone.width, height: g.zone.height, alignment: .topLeading)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Self.espace)) }) { session.reperes.grille = $0 }
        }
        .padding(Mesures.marge)
        .frame(width: 960, height: 540, alignment: .top)
        .background(p.bg)
        .overlay(alignment: .topLeading) {
            CalqueGlisser(p: p, d: d, modules: modules, session: session, mesures: mesures, g: g)
        }
        .coordinateSpace(name: Self.espace)
        .contentShape(Rectangle())
        .onAppear { session.demarrerClavier(); brancherRelais() }
        .onDisappear { session.arreterClavier(); RelaisAppuiLong.partage.debrancher(session) }
        .onChange(of: session.mur.relectures) { _, _ in session.murRelu() }
        // Après les rappels du geste (le lâcher est passé par `finirGlisser`) : seul un geste abandonné par le système y arrive
        // encore en vol. Le saut d'un tour garantit cet ordre, quel que soit celui des rappels de SwiftUI.
        .onChange(of: mainPosee) { _, posee in
            if !posee { Task { @MainActor [session] in session.mainLevee() } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: L("Arranger le mur")))
    }

    // MARK: Le geste d'une zone : toucher (moins de 8 pt) ou glisser

    /// `source` dit ce que la main prend (et où elle l'a saisie) au premier mouvement de plus de 8 pt ; `toucher` est le geste
    /// d'un appui sans mouvement. Le geste est le même pour une carte, son coin et une puce du bac.
    private func geste(_ source: @escaping (DragGesture.Value) -> (PlanGlisser.Source, CGSize)?,
                       toucher: @escaping () -> Void) -> some Gesture {
        let session = session
        return DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.espace))
            .updating($mainPosee) { _, posee, _ in posee = true }
            .onChanged { v in
                if session.glisser == nil {
                    guard PlanAppuiLong.abouge(depuis: v.startLocation, a: v.location), let (s, prise) = source(v) else { return }
                    session.commencerGlisser(s, depart: v.startLocation, prise: prise)
                }
                session.suivreGlisser(v.location)
            }
            .onEnded { v in
                if session.glisser != nil || session.attendreLeLacher {
                    session.finirGlisser(v.location)
                } else if !PlanAppuiLong.abouge(depuis: v.startLocation, a: v.location) {
                    toucher()
                }
            }
    }

    // MARK: Le bandeau : onglets, bac, Terminé, phrase

    private var bandeau: some View {
        VStack(alignment: .leading, spacing: Mesures.ecartBandeau) {
            HStack(spacing: 16) {
                OngletsArranger(p: p, session: session).frame(width: Mesures.largeurOnglets)
                    .porteReglages("disposition.onglets", session.surface)
                bacVue
                    .porteReglages("disposition.bac", session.surface)
                // Les Réglages n'ont pas de « Terminé » : le mode y est ouvert d'emblée, on ferme la fenêtre (A3).
                if session.surface.aUnBoutonTermine {
                    // Sur le mur, l'engrenage ouvre les Réglages sous le pointeur (14/12).
                    if !ModeBanc.actif {
                        BoutonReglages(p: p, diametre: 48) { ClicDock.ouvrirReglages?() }
                        Button { FenetrePartage.ouvrir() } label: {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(p.text).frame(width: 48, height: 48)
                                .background(Circle().fill(p.surfaceDeep)).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(L("Partager mon mur…"))
                        .accessibilityLabel(Text(verbatim: L("Partager mon mur…")))
                    }
                    Button(action: onTermine) {
                        Text(verbatim: L("Terminé")).font(Typo.sans(22, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: Mesures.largeurTermine, height: 48)
                            .background(Capsule().fill(p.accent))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text(verbatim: L("Sort du mode ; Échap aussi.")))
                }
            }
            .frame(height: Mesures.hauteurRangee)
            PhraseArranger(p: p, session: session).frame(height: Mesures.hauteurPhrase)
        }
    }

    /// Les cartes hors du mur, en pages ‹ › (jamais de défilement sur le mur, décision #72). Chaque puce porte son titre seul,
    /// sur une ligne, à sa largeur MESURÉE : autant de puces qu'il en tient.
    private var bacVue: some View {
        let refs = session.bac
        let disponible = largeurBac - Mesures.intitule - 12
        let pages = PlanArranger.pages(refs, largeur: largeurPuce, disponible: disponible, ecart: Mesures.ecartBac,
                                       fleches: 2 * (Mesures.fleche + Mesures.ecartBac))
        let page = PlanArranger.pageBornee(session.pageBac, nombre: pages.count)
        return HStack(spacing: 12) {
            Text(verbatim: L("À ajouter")).font(Typo.sans(22)).foregroundStyle(p.textMuted)
                .lineLimit(1).fixedSize()
                .frame(width: Mesures.intitule, alignment: .leading)
            if refs.isEmpty {
                Text(verbatim: L("Rien : tout est sur le mur.")).font(Typo.sans(22)).foregroundStyle(p.textDim)
                    .lineLimit(1)
            } else {
                HStack(spacing: Mesures.ecartBac) {
                    if pages.count > 1 { fleche("chevron.left", actif: page > 0) { session.pageBac = page - 1 } }
                    ForEach(pages[page], id: \.self) { ref in puce(ref) }
                    if pages.count > 1 {
                        fleche("chevron.right", actif: page < pages.count - 1) { session.pageBac = page + 1 }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Mesures.hauteurRangee)
        .overlay(alignment: .leading) { Rectangle().fill(p.trait).frame(width: 1.5).offset(x: -8) }
        // Les titres et les prix du bac mesurés hors de la vue (cachés, mais posés) : la pagination lit leurs largeurs.
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(refs, id: \.self) { ref in
                    titrePuce(ref).fixedSize()
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { largeursPuces[ref.cle] = $0 }
                    if let prix = prix(ref) {
                        prixPuce(prix).fixedSize()
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { largeursPrix[ref.cle] = $0 }
                    }
                }
            }
            .hidden()
        }
    }

    private func prix(_ ref: WidgetRef) -> String? { PlanArranger.prix(ref, modules: modules) }

    /// La puce d'une carte du bac : sa largeur (titre, ou le plus large du titre et du prix, plus ses marges, plafonnée) et
    /// si son prix y tient. La plus large, titre seul, avant mesure.
    private func planPuce(_ ref: WidgetRef) -> PlanArranger.Puce {
        PlanArranger.puce(titre: largeursPuces[ref.cle], prix: prix(ref) == nil ? nil : largeursPrix[ref.cle],
                          marge: Mesures.margePuce, plafond: Mesures.largeurMaxPuce)
    }

    private func largeurPuce(_ ref: WidgetRef) -> CGFloat { planPuce(ref).largeur }

    /// Le prix sous le titre : 22 pt (rien sous 22 sur le mur), sur une ligne, jamais tronqué (la puce le retire plutôt).
    private func prixPuce(_ prix: String) -> some View {
        Text(verbatim: prix).font(Typo.sans(22)).lineLimit(1)
    }

    /// Le titre, et dessous le prix quand il tient (A4).
    private func contenuPuce(_ ref: WidgetRef, avecPrix: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            titrePuce(ref).foregroundStyle(p.text).frame(height: Mesures.lignePuce)
            if avecPrix, let prix = prix(ref) {
                prixPuce(prix).foregroundStyle(p.textMuted).frame(height: Mesures.lignePuce)
            }
        }
    }

    /// La largeur du bac : ce que laissent les onglets et « Terminé » (un écart de la rangée chacun) ; sans « Terminé » (les
    /// Réglages), sa place revient au bac.
    private var largeurBac: CGFloat {
        let termine = session.surface.aUnBoutonTermine ? Mesures.largeurTermine + 16 : 0
        return g.zone.width - Mesures.largeurOnglets - 16 - termine
    }

    private func titrePuce(_ ref: WidgetRef) -> some View {
        Text(verbatim: TitresWidgets.titre(ref)).font(Typo.sans(22, weight: .semibold)).lineLimit(1)
    }

    /// Une carte du bac : toucher la pose à la première place libre de l'onglet ; la glisser montre où elle irait.
    private func puce(_ ref: WidgetRef) -> some View {
        let titre = TitresWidgets.titre(ref)
        let tenue = session.sourceGlissee == .bac(ref)
        let plan = planPuce(ref)
        // Le prix fait partie de l'étiquette VoiceOver même quand il ne tient pas à l'écran.
        let dit = prix(ref).map { L(" ; demande : \($0)") } ?? ""
        return contenuPuce(ref, avecPrix: plan.avecPrix)
            .padding(.horizontal, Mesures.margePuce)
            .frame(width: plan.largeur, height: Mesures.hauteurPuce, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(p.trait, lineWidth: 1.5))
            .opacity(tenue ? 0.35 : 1)
            .contentShape(Rectangle())
            .gesture(geste({ _ in (.bac(ref), .zero) }, toucher: { session.poserDuBac(ref) }))
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: L("Ajouter « \(titre) » à la \(session.onglet.libelle.lowercased())\(dit)")))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { session.poserDuBac(ref) }
            .help(titre)
    }

    private func fleche(_ symbole: String, actif: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbole).font(.system(size: 18, weight: .bold))
                .foregroundStyle(actif ? p.text : p.textDim.opacity(0.5))
                .frame(width: Mesures.fleche, height: Mesures.fleche)
                .background(Circle().fill(p.surface))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!actif)
        .accessibilityLabel(Text(verbatim: symbole == "chevron.left" ? L("Cartes précédentes") : L("Cartes suivantes")))
    }

    // MARK: La grille : le vrai mur inactif + le calque des zones

    private var grille: some View {
        let placements = session.placements
        return ZStack(alignment: .topLeading) {
            casesLibres(placements)
            GrilleVue(p: p, d: d, ns: ns, placements: placements, geometrie: g, modules: modules)
                // Le mur se regarde : un toucher ne doit ni ouvrir une carte ni lancer une action (comme `MurReglagesVue`).
                .allowsHitTesting(false)
                .onPreferenceChange(CadresTuilesCle.self) { mesures = $0 }
            ZStack(alignment: .topLeading) {
                ForEach(placements) { pl in zone(pl) }
            }
            // Les contours, les ✕ et les coins suivent leurs cartes par le ressort de la grille (une seule porte pour le
            // même changement : la même spring que les cartes).
            .porte(.murWidgets, value: placements)
        }
    }

    private func casesLibres(_ placements: [Placement]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(PlanArranger.casesLibresVisibles(placements, geometrie: g, enBande: { hauteur($0) != .cadre }), id: \.self) { c in
                let cadre = g.cadre(.small, colonne: c.colonne, ligne: c.ligne)
                RoundedRectangle(cornerRadius: Radius.widget, style: .continuous)
                    .strokeBorder(p.textDim.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .frame(width: cadre.width, height: cadre.height)
                    .padding(EdgeInsets(top: cadre.minY, leading: cadre.minX, bottom: 0, trailing: 0))
            }
        }
        .allowsHitTesting(false)
    }

    /// Comme la grille le décide (`GrilleVue.hauteur`) : une carte qui remplit sa case n'est pas empilée en bande.
    private func hauteur(_ pl: Placement) -> HauteurDeVue {
        RegistreWidgets.module(pl.ref, parmi: modules)?.hauteur(pour: pl.forme) ?? (pl.forme.rendHeros ? .cadre : .naturelle)
    }

    /// Une carte du calque : sa zone (toucher = choisir, glisser = déplacer), son contour, sa pastille d'alerte, son ✕ et son
    /// coin, sur le cadre MESURÉ de la carte (sinon celui de sa case). L'ombre, elle, se pose sur les cases (là où la carte va).
    private func zone(_ pl: Placement) -> some View {
        let cadre = mesures[pl.ref.cle] ?? g.cadre(pl.forme, colonne: pl.colonne, ligne: pl.ligne)
        let choisie = session.choisie == pl.ref
        let tenue = session.sourceGlissee?.ref == pl.ref
        let titre = TitresWidgets.titre(pl.ref)
        return ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
                .gesture(geste({ v in (.carte(pl.ref), prise(v.startLocation, pl)) }, toucher: { session.choisir(pl.ref) }))
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: "\(titre), \(pl.forme.libelle)"))
                .accessibilityAddTraits(choisie ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { session.choisir(pl.ref) }
                .modifier(ActionsVoiceOverCarte(session: session, ref: pl.ref))
                .porteReglages("disposition.place", session.surface)
            RoundedRectangle(cornerRadius: Radius.widget + 3, style: .continuous)
                .strokeBorder(choisie ? p.text : p.textDim.opacity(0.7),
                              style: choisie ? StrokeStyle(lineWidth: 3) : StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(choisie ? -4 : 0)
                .allowsHitTesting(false)
            if session.enAlerte.contains(pl.ref) {
                // À cheval sur le bord bas, comme une étiquette : elle cache le moins possible de la carte.
                pastilleAlerte(largeurMax: cadre.width - 24)
                    .alignmentGuide(.bottom) { $0[VerticalAlignment.center] }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.leading, 12)
                    .allowsHitTesting(false)
            }
            // Pendant que la carte est dans la main, son coin et son ✕ s'effacent mais RESTENT dans l'arbre : le coin porte
            // peut-être le geste en cours, et une vue retirée annule son geste (le lâcher ne viendrait jamais).
            coin(pl, decalage: choisie ? 4 : 0, efface: tenue)
            // À cheval sur le coin haut-droit (comme les écrans d'accueil qu'on range) : il ne couvre pas l'en-tête.
            Button { session.ranger(pl.ref) } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(p.bg)
                    .frame(width: Mesures.poignee, height: Mesures.poignee)
                    .background(Circle().fill(p.text))
                    .overlay(Circle().strokeBorder(p.bg, lineWidth: 2))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .offset(x: Mesures.poignee / 2 - 6, y: -(Mesures.poignee / 2 - 6))
            .opacity(tenue ? 0 : 1)
            .allowsHitTesting(!tenue)
            .accessibilityHidden(tenue)
            .accessibilityLabel(Text(verbatim: L("Ranger « \(titre) » au bac")))
            .help(L("Ranger au bac"))
            .porteReglages("disposition.retirer", session.surface)
        }
        .frame(width: cadre.width, height: cadre.height, alignment: .topLeading)
        .padding(EdgeInsets(top: cadre.minY, leading: cadre.minX, bottom: 0, trailing: 0))
    }

    /// L'appui long tenu qui a ouvert le mode continue ici : les mouvements de la main (points de la fenêtre) sont ramenés au
    /// canevas, la tolérance de 8 pt jugée en points de la fenêtre (ceux que le doigt parcourt).
    private func brancherRelais() {
        guard let versCanevas else { return }
        RelaisAppuiLong.partage.brancher(session) { [session] phase in
            let (depart, point, lache): (CGPoint, CGPoint, Bool) = switch phase {
            case .bouge(let d, let p): (d, p, false)
            case .lache(let d, let p): (d, p, true)
            }
            guard let d = versCanevas(depart), let p = versCanevas(point) else {
                if lache { session.mainLevee() }
                return
            }
            session.reprendreAppui(depart: d, point: p, bouge: PlanAppuiLong.abouge(depuis: depart, a: point), lache: lache)
        }
    }

    /// Où la carte a été saisie, depuis le coin haut-gauche de SA CASE (`SessionArranger.prise`).
    private func prise(_ depart: CGPoint, _ pl: Placement) -> CGSize { session.prise(depart, pl, geometrie: g) }

    /// Le coin de taille : l'arc terracotta du contour en bas à droite, et sa zone de prise (40 pt). Le dessin suit le contour
    /// de la carte ; le geste, lui, part de la FORME (`PlanGlisser.rectangleTire`) : un toucher sur le coin ne change rien.
    /// `decalage` : celui du contour (la carte choisie est cernée 4 pt plus loin) ; l'arc est posé SUR le contour.
    private func coin(_ pl: Placement, decalage: CGFloat, efface: Bool) -> some View {
        ZStack(alignment: .bottomTrailing) {
            CoinTaille(rayon: Radius.widget + 3)
                .stroke(p.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .padding(1 - decalage)   // le milieu du trait de 2-3 pt du contour
                .opacity(efface ? 0 : 1)
                .allowsHitTesting(false)
            Color.clear.frame(width: Mesures.coin, height: Mesures.coin)
                .contentShape(Rectangle())
                .offset(x: 8, y: 8)
                .gesture(geste({ _ in (.coin(pl.ref), .zero) }, toucher: { session.choisir(pl.ref) }))
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: L("Taille de « \(TitresWidgets.titre(pl.ref)) »")))
                .accessibilityHint(Text(verbatim: L("Glisse pour changer de taille ; + et − au clavier.")))
                .porteReglages("disposition.forme", session.surface)
        }
    }

    /// En alerte : elle prendra la grande case en sortant du mode (le mode montre le rangement, jamais l'échange). La phrase
    /// entière quand elle tient sur une ligne à 22 pt, « En alerte » sinon (une petite carte).
    private func pastilleAlerte(largeurMax: CGFloat) -> some View {
        let longue = L("En alerte : prendra la grande case")
        func etiquette(_ texte: String) -> some View {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 18, weight: .bold))
                Text(verbatim: texte).font(Typo.sans(22, weight: .semibold)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
        }
        return ViewThatFits(in: .horizontal) {
            etiquette(longue)
            etiquette(L("En alerte"))
        }
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(p.danger))
        .frame(maxWidth: largeurMax, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: longue))
    }
}

// MARK: - Les vues qui lisent le geste en cours (elles repassent à chaque mouvement ; la grille, jamais)

/// Les onglets Page 1 / Page 2 : choisir la page à arranger ; pendant un glisser, l'onglet sous la main est cerné (encre :
/// lâcher y posera la carte ; rouge : la page n'a plus de place, la phrase le dit).
private struct OngletsArranger: View {
    let p: Palette
    let session: SessionArranger

    var body: some View {
        let vise = session.glisser?.verdict.ongletVise
        let refus = session.glisser?.verdict.phrase.refus == true
        HStack(spacing: 4) {
            ForEach([PageMur.premiere, .seconde], id: \.self) { page in
                let actif = session.onglet == page
                Button { session.changerOnglet(page) } label: {
                    Text(verbatim: page.libelle).font(Typo.sans(22, weight: .semibold))
                        .foregroundStyle(actif ? p.text : p.textMuted)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(Capsule().fill(actif ? p.surface : .clear))
                        .overlay {
                            if vise == page { Capsule().strokeBorder(refus ? p.danger : p.text, lineWidth: 3) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(actif ? [.isSelected] : [])
                // Une carte lâchée sur l'onglet change de page : c'est la porte de « Page du widget choisi » d'avant.
                .porteReglages("disposition.page", session.surface)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(ArrangerMurVue.espace)) }) {
                    session.reperes.onglets[page] = $0
                }
            }
        }
        .padding(5)
        .background(Capsule().fill(p.surfaceDeep))
    }
}

/// La phrase du bandeau : le verdict du geste en cours, sinon le dernier refus du modèle, sinon la consigne. 22 pt, une ligne.
private struct PhraseArranger: View {
    let p: Palette
    let session: SessionArranger

    var body: some View {
        let phrase = session.phrase
        HStack(spacing: 8) {
            Image(systemName: phrase.refus ? "exclamationmark.circle.fill" : "hand.point.up.left")
                .font(.system(size: 20, weight: .semibold))
            Text(verbatim: phrase.texte).font(Typo.sans(22, weight: phrase.refus ? .semibold : .regular))
                .lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(phrase.refus ? p.danger : p.textMuted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Le calque du geste, sur tout le canevas (le fantôme peut monter jusqu'aux onglets) : la place quittée voilée, le fantôme qui
/// suit la main, l'ombre de destination. Il ne reçoit aucun toucher ; il part SEC au lâcher (la carte, elle, glisse par la
/// porte de la grille).
private struct CalqueGlisser: View {
    let p: Palette
    let d: DisplayState
    let modules: [any WidgetModule]
    let session: SessionArranger
    let mesures: [String: CGRect]
    let g: GeometrieGrille
    /// L'espace du FANTÔME : un module qui apparie des vues (`ns`) ne doit jamais y retrouver la tuile de la grille.
    @Namespace private var espaceFantome

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let gl = session.glisser {
                let grille = session.reperes.grille.isNull ? ArrangerMurVue.Mesures.origineGrille : session.reperes.grille.origin
                if case .carte(let ref) = gl.source, let pl = session.placements.first(where: { $0.ref == ref }) {
                    let cadre = cadreCarte(pl)
                    // La place quittée : voilée, la carte est « dans la main ».
                    RoundedRectangle(cornerRadius: Radius.widget, style: .continuous)
                        .fill(p.bg.opacity(0.7))
                        .frame(width: cadre.width, height: cadre.height)
                        .placee(grille.x + cadre.minX, grille.y + cadre.minY)
                    // Un échange : la place libérée montre où va l'autre carte (contour fin, son nom).
                    if let e = gl.verdict.ombreEchange {
                        let c = g.cadre(e.forme, colonne: e.colonne, ligne: e.ligne)
                        ombre(e, plein: false).frame(width: c.width, height: c.height)
                            .placee(grille.x + c.minX, grille.y + c.minY)
                    }
                    fantome(pl, taille: cadre.size)
                        .placee(grille.x + cadre.minX + gl.translation.width, grille.y + cadre.minY + gl.translation.height)
                }
                if let o = gl.verdict.ombre {
                    let cadre = g.cadre(o.forme, colonne: o.colonne, ligne: o.ligne)
                    // Le coin grandit la carte depuis son coin haut-gauche : l'étiquette va en bas, hors de son en-tête.
                    ombre(o, ancre: gl.source == .coin(gl.source.ref) ? .bottomLeading : .topLeading)
                        .frame(width: cadre.width, height: cadre.height)
                        .placee(grille.x + cadre.minX, grille.y + cadre.minY)
                }
                if case .bac(let ref) = gl.source {
                    puceVolante(ref).frame(width: 240, height: ArrangerMurVue.Mesures.hauteurPuce)
                        .placee(gl.point.x - 120, gl.point.y - ArrangerMurVue.Mesures.hauteurPuce / 2)
                }
            }
        }
        .frame(width: 960, height: 540, alignment: .topLeading)
        .allowsHitTesting(false)
        // Ni l'ombre ni le fantôme ne s'animent : ils sont là où la main est, et partent d'un coup au lâcher.
        .secQuand(session.sourceGlissee, raison: "arranger : l'ombre et le fantôme suivent la main et partent secs au lâcher")
    }

    private func cadreCarte(_ pl: Placement) -> CGRect {
        mesures[pl.ref.cle] ?? g.cadre(pl.forme, colonne: pl.colonne, ligne: pl.ligne)
    }

    /// La carte elle-même, rendue une seconde fois pour la main : sans `.glisse`, dans son propre espace, hors du registre des
    /// sources (le morph d'ouverture ne doit jamais partir du fantôme) et sans horloge vivante.
    @ViewBuilder private func fantome(_ pl: Placement, taille: CGSize) -> some View {
        if let m = RegistreWidgets.module(pl.ref, parmi: modules) {
            m.vue(forme: pl.forme, contexte: ContexteWidget(p: p, d: d, ns: espaceFantome, grille: g))
                .frame(width: taille.width, height: taille.height, alignment: .top)
                .environment(\.registreSources, nil)
                .environment(\.animationsVivantes, false)
                // SOULEVÉE (revue du 03/12 : on la confondait avec une carte posée) : une ombre de contact nette sous le bord,
                // une ombre portée large, et un rien plus grande que sa place (×1,03, depuis son centre). Opaque : la carte
                // d'en dessous ne transparaît pas à travers celle qu'on tient.
                .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
                .shadow(color: .black.opacity(0.32), radius: 22, y: 16)
                .scaleEffect(ArrangerMurVue.Mesures.soulevee)
        }
    }

    /// L'ombre : le cadre des cases, pointillé, et son étiquette en haut à gauche (jamais sous la main, qui tient la carte au
    /// milieu ou le coin en bas à droite). `plein` faux : la place de l'autre carte d'un échange, sans fond.
    private func ombre(_ o: PlanGlisser.Ombre, plein: Bool = true, ancre: Alignment = .topLeading) -> some View {
        let couleur = o.valide ? p.text : p.danger
        return RoundedRectangle(cornerRadius: Radius.widget, style: .continuous)
            .fill(couleur.opacity(plein ? (o.valide ? 0.08 : 0.12) : 0))
            .overlay(RoundedRectangle(cornerRadius: Radius.widget, style: .continuous)
                .strokeBorder(couleur.opacity(plein ? 1 : 0.6), style: StrokeStyle(lineWidth: plein ? 3 : 2, dash: [10, 7])))
            .overlay(alignment: ancre) {
                ViewThatFits(in: .horizontal) {
                    pastille(o.etiquette, couleur.opacity(plein ? 1 : 0.75))
                    pastille(o.etiquetteCourte, couleur.opacity(plein ? 1 : 0.75))
                }
                .padding(12)
            }
    }

    private func pastille(_ texte: String, _ fond: Color) -> some View {
        Text(verbatim: texte).font(Typo.sans(22, weight: .semibold)).foregroundStyle(p.bg)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(Capsule().fill(fond))
    }

    private func puceVolante(_ ref: WidgetRef) -> some View {
        Text(verbatim: TitresWidgets.titre(ref)).font(Typo.sans(22, weight: .semibold)).foregroundStyle(p.text)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, ArrangerMurVue.Mesures.margePuce)
            .frame(height: ArrangerMurVue.Mesures.hauteurPuce)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(p.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(p.text, lineWidth: 2))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
            .frame(maxWidth: .infinity)
    }
}

/// L'arc du coin bas-droit d'un contour arrondi, prolongé d'un bras de chaque côté : la poignée de taille.
struct CoinTaille: Shape {
    var rayon: CGFloat
    var bras: CGFloat = 14

    func path(in r: CGRect) -> Path {
        let rr = min(rayon, r.width / 2, r.height / 2)
        var chemin = Path()
        chemin.move(to: CGPoint(x: r.maxX, y: r.maxY - rr - bras))
        chemin.addLine(to: CGPoint(x: r.maxX, y: r.maxY - rr))
        chemin.addArc(center: CGPoint(x: r.maxX - rr, y: r.maxY - rr), radius: rr,
                      startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        chemin.addLine(to: CGPoint(x: r.maxX - rr - bras, y: r.maxY))
        return chemin
    }
}

/// Les actions VoiceOver d'une carte (A3, PLAN « chaque carte garde ses actions ») : déplacer d'une case, taille suivante ou
/// précédente, l'autre page, hors du mur. Chacune appelle la MÊME méthode que le clavier ou le glisser (la session, puis le
/// modèle) : un refus est dit par le modèle, au bandeau, comme pour la main.
private struct ActionsVoiceOverCarte: ViewModifier {
    let session: SessionArranger
    let ref: WidgetRef

    func body(content: Content) -> some View {
        let autre: PageMur = session.onglet == .seconde ? .premiere : .seconde
        content
            .accessibilityAction(named: Text(verbatim: L("Déplacer d'une case à gauche"))) { session.decaler(ref, colonnes: -1, lignes: 0) }
            .accessibilityAction(named: Text(verbatim: L("Déplacer d'une case à droite"))) { session.decaler(ref, colonnes: 1, lignes: 0) }
            .accessibilityAction(named: Text(verbatim: L("Déplacer d'une case vers le haut"))) { session.decaler(ref, colonnes: 0, lignes: -1) }
            .accessibilityAction(named: Text(verbatim: L("Déplacer d'une case vers le bas"))) { session.decaler(ref, colonnes: 0, lignes: 1) }
            .accessibilityAction(named: Text(verbatim: L("Taille suivante"))) { session.changerForme(ref, sens: 1) }
            .accessibilityAction(named: Text(verbatim: L("Taille précédente"))) { session.changerForme(ref, sens: -1) }
            .accessibilityAction(named: Text(verbatim: L("Mettre en \(autre.libelle.lowercased())"))) { session.allerSurPage(ref, autre) }
            .accessibilityAction(named: Text(verbatim: L("Ranger hors du mur"))) { session.ranger(ref) }
    }
}

private extension View {
    /// Posée au point (`x`, `y`) du calque par des marges (le cadre de mise en page à sa place, comme `GrilleVue`).
    func placee(_ x: CGFloat, _ y: CGFloat) -> some View {
        padding(EdgeInsets(top: y, leading: x, bottom: 0, trailing: 0))
    }

    /// Dans les Réglages seulement : la porte de réglage (`ReglagesAtteignablesTests`, « aucun réglage perdu ») que ce
    /// contrôle remplace. Sur le mur, rien n'est posé (personne n'y lit les portes des Réglages).
    @ViewBuilder func porteReglages(_ id: ReglageId, _ surface: SurfaceArranger) -> some View {
        if surface == .reglages { reglage(id) } else { self }
    }
}
