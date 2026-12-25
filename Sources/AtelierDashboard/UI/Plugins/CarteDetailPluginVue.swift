import SwiftUI
import MonitorEngine

// MARK: - La carte détaillée d'un plugin, dessinée par le Dashboard (tâche #82)
//
// Le plugin a DÉCRIT sa carte par des pièces fermées (`CartePlugin`) ; cette vue les dessine dans la charte du mur, aux
// mesures que le plan a décidées (`PlanCarteDetailPlugin`, pur et testé). Jamais de défilement, rien sous 14 pt. Tout
// texte du plugin est une DONNÉE, posée en `Text(verbatim:)` (`GardeSourcesPluginsTests`). Les couleurs viennent de la
// palette : un plugin n'en choisit aucune. « rien » et « je ne sais pas » ne se dessinent jamais pareil.

/// La carte d'un plugin VIVANTE : relue toutes les 10 s contre la fraîcheur. Une réponse périmée ne montre plus ses
/// données (même règle que la tuile : `PresentationPlugin`), elle dit depuis quand elle ne sait plus.
struct CarteDetailPluginVivante: View {
    let p: Palette
    /// Relue à chaque battement : le plugin peut disparaître, être coupé ou se taire pendant que la carte est ouverte.
    let entree: @MainActor () -> EntreePlugin?

    var body: some View {
        // Par `HorlogeVivante` : arrêtée app occultée, figée dans les captures (un `TimelineView` direct tournerait caché).
        HorlogeVivante(intervalle: 10, decor: false) { date in
            CarteDetailPluginEtat(p: p, presentation: entree()?.presentation(maintenant: date))
        }
    }
}

/// Ce que la carte montre pour une présentation donnée : la carte décrite si la réponse est fraîche, sinon une phrase.
struct CarteDetailPluginEtat: View {
    let p: Palette
    let presentation: PresentationPlugin?
    var fuseau: TimeZone = .current

    var body: some View {
        switch presentation?.affichage {
        case .donnees(let r)?:
            if let carte = r.carte {
                CarteDetailPluginVue(p: p, carte: carte, fuseau: fuseau)
            } else {
                phrase(L("Le plugin ne décrit plus de carte détaillée."), symbole: "rectangle.dashed", raison: nil)
            }
        case .muet(let dit, let raison)?:
            phrase(L("\(dit) : cette carte n'est plus à jour, ses données ne sont plus montrées."), symbole: "moon.zzz.fill", raison: raison)
        case .enAttente?:
            phrase(L("Le plugin n'a pas encore répondu."), symbole: "hourglass", raison: nil)
        case nil:
            phrase(L("Ce plugin n'est plus sur le mur."), symbole: "questionmark.circle", raison: nil)
        }
    }

    private func phrase(_ texte: String, symbole: String, raison: String?) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbole).font(.system(size: 34)).foregroundStyle(p.textDim)
            Text(verbatim: texte).font(Typo.sans(20, weight: .medium)).foregroundStyle(p.textMuted)
                .multilineTextAlignment(.center).lineLimit(3)
            if let raison {
                Text(verbatim: raison).font(Typo.sans(16)).foregroundStyle(p.textDim).multilineTextAlignment(.center).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// La carte décrite, mise en page par le plan.
struct CarteDetailPluginVue: View {
    let p: Palette
    let carte: CartePlugin
    var fuseau: TimeZone = .current

    /// Le panneau de détail de la carte (17/12) : un seul à la fois, fermé au départ.
    @State private var panneau: ModelePanneauDetail

    /// `panneauOuvert` : un panneau déjà ouvert, pour les tests et les captures seulement (l'app ouvre toujours au toucher).
    init(p: Palette, carte: CartePlugin, fuseau: TimeZone = .current, panneauOuvert: ElementTouche? = nil) {
        self.p = p
        self.carte = carte
        self.fuseau = fuseau
        _panneau = State(initialValue: ModelePanneauDetail(ouvert: panneauOuvert))
    }

    var body: some View {
        // Le contenu du panneau ouvert, RÉSOLU dans la carte du moment : il suit son élément (valeurs neuves), et un élément
        // parti (sa clé n'est plus dans la réponse) ne se résout plus : le panneau quitte l'écran à ce rendu même, sous la
        // porte du calque, et la machine le ferme pour de bon (`suivre`).
        let contenu = panneau.ouvert.flatMap { PanneauDetailPlugin.resoudre($0, dans: carte) }
        corps
            .overlayPreferenceValue(CadresTouchablesCle.self) { cadres in
                CalquePanneauDetail(p: p, ouvert: panneau.ouvert, contenu: contenu, cadres: cadres,
                                    fermer: { _ = panneau.geste(.clic) })
            }
            .onChange(of: contenu == nil) { _, parti in if parti { panneau.suivre(carte) } }
            .onAppear { panneau.armer() }
            // La carte quitte l'écran (fermée, réponse périmée, plugin parti) : l'écoute des gestes s'en va avec elle.
            .onDisappear { panneau.suivre(nil) }
    }

    private var corps: some View {
        GeometryReader { geo in
            let carte = PlanCarteDetailPlugin.repliee(self.carte, largeur: geo.size.width)
            let plan = PlanCarteDetailPlugin.calculer(carte, zone: geo.size)
            VStack(alignment: .leading, spacing: PlanCarteDetailPlugin.ecartZones) {
                if let ph = carte.phrase {
                    HStack(spacing: 20) {
                        entete(ph).layoutPriority(1)
                        if let r = plan.piedReduit {
                            Spacer(minLength: 0)
                            PiedReduitVue(p: p, pied: carte.pied, reduit: r, toucher: { panneau.toucher($0) })
                                .porte(.pluginDetailPied, value: carte.pied)
                        }
                    }
                }
                if let f = carte.frise { FrisePluginVue(p: p, frise: f, fuseau: fuseau).frame(height: plan.hauteurFrise) }
                if !carte.colonnes.isEmpty {
                    HStack(alignment: .top, spacing: PlanCarteDetailPlugin.ecartColonnes) {
                        // Une colonne se reconnaît à son titre (« Mac », « Serveur »), jamais à sa position.
                        ForEach(IdentiteCarte.colonnes(carte.colonnes)) { item in
                            ColonnePluginVue(p: p, colonne: item.element, plan: plan.colonnes[item.rang], idColonne: item.id,
                                             toucher: { panneau.toucher($0) })
                                .frame(width: plan.largeursColonnes[item.rang], height: plan.hauteurColonnes, alignment: .topLeading)
                        }
                    }
                }
                if !carte.pied.isEmpty, plan.piedReduit == nil {
                    // Le pied a sa PORTE (jeton `fondu` : une barre qui monte, un chiffre qui défile) : posée plus bas que celle du
                    // corps, elle l'emporte sur le pied quand les deux changent ensemble.
                    PiedPluginVue(p: p, pied: carte.pied, largeur: geo.size.width, ouvert: panneau.ouvert,
                                  toucher: { panneau.toucher($0) },
                                  survol: { e, dedans in dedans ? panneau.survolEntre(e) : panneau.survolSort(e) })
                        .frame(height: plan.hauteurPied, alignment: .bottomLeading)
                        .porte(.pluginDetailPied, value: carte.pied)
                }
                if let e = plan.ecartees {
                    Label {
                        Text(verbatim: e).font(Typo.sans(PlanCarteDetailPlugin.policeMin)).lineLimit(1).texteQuiChange(e)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 13))
                    }
                    .foregroundStyle(p.textDim)
                    .frame(height: PlanCarteDetailPlugin.hauteurEcartees)
                    .apparition(.remontee(6))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        // La PORTE du corps de la carte (règle 2 de `Mouvement`) : au-dessus de tout ce qui monte, descend, glisse ou change
        // d'état. Elle ne joue qu'à un CHANGEMENT de valeur : la carte qui s'ouvre (morph, photographiée une fois à sa taille
        // finale, `MorphInstantane`) n'a aucune animation en vol.
        .porte(.pluginDetail, value: carte.valeurCorps)
    }

    private func entete(_ ph: PhraseCarte) -> some View {
        let m = PlanCarteDetailPlugin.morceaux(ph)
        let texte = Text(verbatim: m.texte).foregroundStyle(p.text)
            + Text(verbatim: m.accent ?? "").foregroundStyle(p.accent)
            + Text(verbatim: m.suite ?? "").foregroundStyle(p.text)
        return texte.font(Typo.serif(PlanCarteDetailPlugin.policePhrase, italic: true)).lineLimit(1).minimumScaleFactor(0.75)
            .frame(height: PlanCarteDetailPlugin.hauteurPhrase, alignment: .leading)
            .texteQuiChange(ph)
    }
}

// MARK: - La frise

struct FrisePluginVue: View {
    let p: Palette
    let frise: FriseCarte
    let fuseau: TimeZone

    private typealias Plan = PlanCarteDetailPlugin

    var body: some View {
        let avecLibelles = frise.rails.count > 1
        GeometryReader { geo in
            let gauche = avecLibelles ? Plan.largeurLibelleRail : 0
            let largeur = max(1, geo.size.width - gauche)
            ZStack(alignment: .topLeading) {
                ForEach(Array(frise.rails.enumerated()), id: \.offset) { i, rail in
                    let y = 8 + CGFloat(i) * Plan.hauteurRailEnPlus
                    if avecLibelles, let l = rail.libelle {
                        Text(verbatim: l).font(Typo.sans(Plan.policeMin, weight: .medium)).foregroundStyle(p.textDim).lineLimit(1)
                            .frame(width: Plan.largeurLibelleRail - 8, alignment: .leading).offset(y: y - 6)
                    }
                    Capsule().fill(p.trait).frame(width: largeur, height: 10).offset(x: gauche, y: y)
                    ForEach(Array(rail.plages.enumerated()), id: \.offset) { _, plage in
                        let x0 = Plan.position(plage.debut, frise: frise, largeur: largeur)
                        let x1 = Plan.position(plage.fin, frise: frise, largeur: largeur)
                        plageVue(plage).frame(width: max(4, x1 - x0), height: 10).offset(x: gauche + x0, y: y)
                    }
                }
                if let m = frise.maintenant, m >= frise.debut, m <= frise.fin {
                    let hauteur = 10 + CGFloat(frise.rails.count - 1) * Plan.hauteurRailEnPlus + 14
                    RoundedRectangle(cornerRadius: 2).fill(p.accent).frame(width: 4, height: hauteur)
                        .offset(x: gauche + Plan.position(m, frise: frise, largeur: largeur) - 2, y: 1)
                }
                let yHeures = 8 + CGFloat(frise.rails.count - 1) * Plan.hauteurRailEnPlus + 14
                ForEach(Array(Plan.heures(frise, largeur: largeur, fuseau: fuseau).enumerated()), id: \.offset) { _, h in
                    Text(verbatim: h.texte)
                        .font(Typo.sans(Plan.policeMin, weight: h.forte ? .semibold : .medium)).monospacedDigit()
                        .foregroundStyle(h.forte ? p.text : p.textDim)
                        .frame(width: Plan.largeurHeure, alignment: alignement(h.x, largeur))
                        .offset(x: gauche + decalage(h.x, largeur), y: yHeures)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    @ViewBuilder private func plageVue(_ plage: PlageCarte) -> some View {
        switch plage.nature {
        case .pause: Capsule().fill(p.accent.opacity(0.38))
        // Peut-être prolongée : plus pâle, et cernée en pointillé (jamais confondue avec une pause certaine).
        case .incertaine:
            Capsule().fill(p.accent.opacity(0.14))
                .overlay(Capsule().stroke(p.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
        }
    }

    /// Une heure au bord reste dans la carte : alignée à gauche au début, à droite à la fin, centrée ailleurs.
    private func decalage(_ x: CGFloat, _ largeur: CGFloat) -> CGFloat {
        min(max(x - Plan.largeurHeure / 2, 0), largeur - Plan.largeurHeure)
    }

    private func alignement(_ x: CGFloat, _ largeur: CGFloat) -> Alignment {
        x < Plan.largeurHeure / 2 ? .leading : (x > largeur - Plan.largeurHeure / 2 ? .trailing : .center)
    }
}

// MARK: - Une colonne

struct ColonnePluginVue: View {
    let p: Palette
    let colonne: ColonneCarte
    let plan: PlanCarteDetailPlugin.PlanColonne
    /// L'identité de la colonne dans la carte (`IdentiteCarte.colonnes`), premier maillon du chemin d'un élément touchable.
    var idColonne: String = ""
    /// Le toucher d'un élément qui porte un détail ; `nil` : rien n'est touchable (aperçus).
    var toucher: ((ElementTouche) -> Void)? = nil

    private typealias Plan = PlanCarteDetailPlugin

    /// Le chemin d'un élément de la pièce `i` : la pièce se nomme par les pièces de la CARTE (pas du plan, qui peut en cacher),
    /// comme `PanneauDetailPlugin.resoudre` la retrouve.
    private func chemin(piece i: Int) -> (String) -> ElementTouche? {
        let pieces = IdentiteCarte.pieces(colonne.pieces.map(\.type))
        guard toucher != nil, let piece = pieces.first(where: { $0.rang == i }) else { return { _ in nil } }
        return { [idColonne] element in ElementTouche(colonne: idColonne, piece: piece.id, element: element) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Plan.ecartPieces) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let i = colonne.icone { Image(systemName: i).font(.system(size: 17, weight: .semibold)).foregroundStyle(p.textMuted) }
                Text(verbatim: colonne.titre).font(Typo.sans(20, weight: .semibold)).foregroundStyle(p.text).lineLimit(1)
                    .layoutPriority(1).texteQuiChange(colonne.titre)
                if let s = colonne.sousTitre {
                    // « en pause · 3 places · 18 en attente » : les nombres défilent, le reste se fond (`chiffreAnime`).
                    Text(verbatim: s).font(Typo.sans(15, weight: .medium)).foregroundStyle(p.textDim).lineLimit(1)
                        .chiffreAnime(s)
                }
            }
            .frame(height: Plan.hauteurTitreColonne - Plan.ecartPieces, alignment: .leading)
            // Chaque pièce a son identité (genre + rang d'occurrence dans la colonne) : une pièce qui arrive monte, une qui part
            // redescend, au lieu de « la 2e pièce change de nature ».
            ForEach(IdentiteCarte.pieces(plan.pieces.map(\.genre))) { item in
                piece(plan.pieces[item.rang]).apparition(.remontee(8))
            }
            if let libelle = plan.libelleCachees {
                // Ce qui ne tient pas est NOMMÉ et se touche : le panneau le montre (17/12, « C'est quoi, les 2 éléments qui ne
                // tiennent pas ici ? »).
                HStack(spacing: 5) {
                    Text(verbatim: libelle).font(Typo.sans(Plan.policeMin)).foregroundStyle(p.textDim).lineLimit(1)
                        .texteQuiChange(libelle)
                    if toucher != nil {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(p.textDim)
                    }
                }
                .frame(height: Plan.hauteurPlus, alignment: .leading)
                .touchable(toucher == nil ? nil : ElementTouche(colonne: idColonne, piece: ElementSynthetique.cachees,
                                                                element: ElementSynthetique.pieces(plan.cachees)),
                           libelle: libelle, debord: Plan.debordPlus, toucher: toucher)
            }
        }
        .padding(.vertical, Plan.margeColonneV).padding(.horizontal, Plan.margeColonneH)
        // Les minimums à zéro : sans eux, un contenu trop large AGRANDIT le cadre, et la colonne se dessine sur sa voisine
        // (vu le 23/12 sur « Tâches lourdes »). Avec eux, elle garde la largeur du plan et coupe chez elle.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipped()
    }

    @ViewBuilder private func piece(_ pp: Plan.PlanPiece) -> some View {
        switch pp {
        case .places(let i, let largeur, let rangees, let h):
            if case .places(let titre, let places)? = colonne.pieces[safe: i] {
                PlacesPluginVue(p: p, titre: titre, places: places, largeur: largeur, rangees: rangees,
                                chemin: chemin(piece: i), toucher: toucher)
                    .frame(height: h, alignment: .top)
            }
        case .groupePlaces(let indices, let largeur, let h):
            // Les rangées côte à côte (la colonne manquait de hauteur pour sa file) : alignées par le bas, chacune son titre.
            HStack(alignment: .bottom, spacing: Plan.ecartGroupePlaces) {
                ForEach(indices, id: \.self) { i in
                    if case .places(let titre, let places)? = colonne.pieces[safe: i] {
                        PlacesPluginVue(p: p, titre: titre, places: places, largeur: largeur, rangees: 1,
                                        chemin: chemin(piece: i), toucher: toucher)
                    }
                }
            }
            .frame(height: h, alignment: .bottomLeading)
        case .liste(let i, let visibles, let plus, let h):
            if case .liste(let titre, let lignes, _, let pied)? = colonne.pieces[safe: i] {
                ListePluginVue(p: p, titre: titre, lignes: Array(lignes.prefix(visibles)), plus: plus, pied: pied,
                               chemin: chemin(piece: i), toucher: toucher,
                               cheminPlus: plus == nil ? nil : chemin(piece: i)(ElementSynthetique.autres(visibles: visibles)))
                    .frame(height: h, alignment: .top)
            }
        case .phrase(let i, let lignes, let h, let version):
            // La version que le plan a choisie (l'écrite si elle tient sur une ligne, sinon coupée au mot) ; coupée, elle se
            // touche et le panneau dit le texte entier.
            if case .phrase(let ecrite)? = colonne.pieces[safe: i] {
                PhrasePluginVue(p: p, phrase: version, lignes: lignes).frame(height: h, alignment: .topLeading)
                    .touchable(version == ecrite ? nil : chemin(piece: i)(ElementSynthetique.phrase),
                               libelle: Plan.phraseComplete(ecrite), debord: Plan.debordPhrase, toucher: toucher)
            }
        }
    }
}

// MARK: - Les pièces

struct PlacesPluginVue: View {
    let p: Palette
    let titre: String?
    let places: [PlaceCarte]
    let largeur: CGFloat
    let rangees: Int
    /// Le chemin d'une place depuis son identité (`nil` : pas touchable) et son toucher.
    var chemin: (String) -> ElementTouche? = { _ in nil }
    var toucher: ((ElementTouche) -> Void)? = nil

    private typealias Plan = PlanCarteDetailPlugin

    /// L'espace des places : une place qui passe d'une rangée à l'autre (une de plus change `parRangee`) GLISSE de l'une à l'autre.
    @Namespace private var espace

    var body: some View {
        let parRangee = Plan.parRangee(places.count, rangees: rangees)
        // L'IDENTITÉ de chaque place (`cle` du plugin, sinon titre + rang d'occurrence : `IdentiteCarte`) : une place qui se
        // libère ou s'ajoute n'est plus « la 3e dont le contenu a changé », c'est CETTE place qui change d'état, arrive ou part.
        let identifiees = IdentiteCarte.places(places)
        VStack(alignment: .leading, spacing: Plan.ecartPlaces) {
            if let titre {
                Text(verbatim: titre).font(Typo.sans(Plan.policeMin, weight: .semibold)).foregroundStyle(p.textDim).lineLimit(1)
                    .frame(height: Plan.hauteurTitrePiece - Plan.ecartPlaces, alignment: .bottomLeading)
                    .texteQuiChange(titre)
            }
            ForEach(0..<rangees, id: \.self) { r in
                HStack(spacing: Plan.ecartPlaces) {
                    ForEach(Array(identifiees.dropFirst(r * parRangee).prefix(parRangee))) { item in
                        place(item.element).frame(width: item.element.courte ? Plan.largeurCourte(normale: largeur) : largeur,
                                                  height: Plan.hauteurPlace)
                            // Une place qui porte un détail se touche (46 pt de haut : au-dessus des 44 d'une cible).
                            .touchable(item.element.details.isEmpty ? nil : chemin(item.id),
                                       libelle: item.element.titre ?? Plan.motPlace(item.element.etat), toucher: toucher)
                            .glisse(id: item.id, dans: espace)
                            .apparition(.remontee(8))
                    }
                }
            }
        }
    }

    private func place(_ pl: PlaceCarte) -> some View {
        let chaud = pl.etat == .surveiller || pl.etat == .panne
        let encre = pl.etat == .libre || pl.etat == .inconnue || pl.etat == .suspendue ? p.textDim : p.text
        return VStack(alignment: .leading, spacing: 0) {
            // L'éclair d'une place courte est au PIED (17/12 : devant le titre, il coupait « Bureau nord » en « Bureau »).
            HStack(spacing: 4) {
                // Le titre le plus long qui tient (« Hub bureau du nord », puis « Hub bureau »), jamais un mot coupé ;
                // seul un premier mot trop long pour la case finit en ellipse (`PlanCartePlugin.replis`, comme l'en-tête
                // de la tuile). Un titre déjà borné par le plugin (« Un nouveau taff banc… ») perd d'abord ses mots.
                ViewThatFits(in: .horizontal) {
                    ForEach(PlanCartePlugin.replis(pl.titre ?? Plan.motPlace(pl.etat), auxMots: true), id: \.self) { version in
                        Text(verbatim: version)
                            .font(Typo.sans(15, weight: pl.etat == .libre || pl.etat == .inconnue ? .regular : .semibold))
                            .foregroundStyle(encre).lineLimit(1)
                            .texteQuiChange(version)
                    }
                }
            }
            Spacer(minLength: 0)
            // La précision entière, ou pas de précision : dans une case étroite elle cède sa place à la durée plutôt
            // que de se réduire à « c… » (une précision coupée ne dit plus rien).
            ViewThatFits(in: .horizontal) {
                piedPlace(pl, chaud: chaud, avecPrecision: true)
                piedPlace(pl, chaud: chaud, avecPrecision: false)
                // Sept places sur une ligne (23/12) : l'icône et « 13 min » dépassaient, les cases se touchaient.
                if pl.duree != nil { piedPlace(pl, chaud: chaud, avecPrecision: false, avecIcone: false) }
            }
        }
        .padding(.horizontal, Plan.margePlaceH).padding(.vertical, 5)
        // Minimums à zéro : un texte trop large ne fait jamais grossir la case, donc deux cases ne se touchent jamais.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .background { fond(pl) }
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous).inset(by: -1))
    }

    private func piedPlace(_ pl: PlaceCarte, chaud: Bool, avecPrecision: Bool, avecIcone: Bool = true) -> some View {
        HStack(spacing: 4) {
            if !avecIcone {
                EmptyView()
            } else if let symbole = symboleEtat(pl) {
                Image(systemName: symbole).font(.system(size: 12, weight: .semibold)).foregroundStyle(chaud ? p.accent : p.textDim)
                    .remplacementSymbole()
            } else if let i = pl.courte ? "bolt.fill" : pl.icone {
                // Une place courte se reconnaît à son éclair (il a quitté la ligne du titre), avant l'icône du plugin.
                Image(systemName: i).font(.system(size: 12)).foregroundStyle(p.textDim).remplacementSymbole()
            }
            // Le mot de l'état quand la place a un titre (un nom), sinon sa précision. Une place sans durée garde
            // toujours son mot (« libre ») : c'est tout ce qu'elle dit.
            if avecPrecision || pl.duree == nil {
                Text(verbatim: pl.precision ?? (pl.titre == nil ? "" : Plan.motPlace(pl.etat)))
                    .font(Typo.sans(Plan.policeMin)).foregroundStyle(p.textDim).lineLimit(1)
                    .texteQuiChange(pl.precision)
                    .fixedSize(horizontal: avecPrecision, vertical: false)
            }
            Spacer(minLength: 0)
            if let d = pl.duree {
                // La durée DÉFILE (« 12 min » → « 13 min ») : le signe de vie d'une place en cours, sans aucune boucle.
                Text(verbatim: d).font(Typo.sans(Plan.policeMin, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(chaud ? p.accent : p.textMuted).lineLimit(1).chiffreAnime(d).fixedSize()
            }
        }
    }

    private func symboleEtat(_ pl: PlaceCarte) -> String? {
        switch pl.etat {
        case .panne: "exclamationmark.octagon.fill"
        case .suspendue: "pause.fill"
        case .inconnue: "questionmark"
        case .surveiller: "exclamationmark.triangle.fill"
        case .libre, .prise: nil
        }
    }

    /// Le fond d'une place, par COUCHES (`CouchesPlaceDetail`) : toujours les mêmes, seule leur opacité dépend de l'état, donc
    /// prise → libre, libre → à surveiller… se voit (le contour pointillé s'efface pendant que le fond monte) au lieu de sauter.
    private func fond(_ pl: PlaceCarte) -> some View {
        let forme = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let c = CouchesPlaceDetail.de(pl.etat)
        return ZStack {
            forme.fill(p.surfaceDeep).opacity(c.fondProfond)
            forme.fill(p.accent).opacity(c.fondAccent)
            // Je ne sais pas : hachuré gris (jamais le pointillé vide d'une place libre).
            forme.fill(p.textDim).opacity(c.fondInconnu)
            forme.stroke(p.accent, lineWidth: 2).opacity(c.traitAccent)
            forme.stroke(p.textDim, lineWidth: 1).opacity(c.traitInconnu)
            // Libre : un contour pointillé, rien dedans.
            forme.stroke(p.trait, style: StrokeStyle(lineWidth: 2, dash: [5, 4])).opacity(c.pointilleLibre)
            forme.stroke(p.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 3])).opacity(c.pointillePanne)
        }
    }
}

struct ListePluginVue: View {
    let p: Palette
    let titre: String?
    let lignes: [LigneCarte]
    let plus: Int?
    let pied: String?
    var chemin: (String) -> ElementTouche? = { _ in nil }
    var toucher: ((ElementTouche) -> Void)? = nil
    /// Le chemin de « + N autres » (`nil` : pas touchable) : le panneau montre les lignes cachées avec leur rang.
    var cheminPlus: ElementTouche? = nil

    private typealias Plan = PlanCarteDetailPlugin

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let titre {
                Text(verbatim: titre).font(Typo.sans(Plan.policeMin, weight: .semibold)).foregroundStyle(p.textDim).lineLimit(1)
                    .frame(height: Plan.hauteurTitrePiece, alignment: .leading)
                    .texteQuiChange(titre)
            }
            // L'identité d'une ligne : sa `cle`, sinon son titre et le rang d'occurrence de ce titre (`IdentiteCarte`). Une ligne
            // qui arrive monte, une qui part redescend, une qui change de rang glisse à sa place.
            ForEach(IdentiteCarte.lignes(lignes)) { item in
                ligne(item.element)
                    // Une ligne de 27 pt : sa cible s'étend à 44 pt de haut sans rien déplacer (`touchable`).
                    .touchable(item.element.details.isEmpty ? nil : chemin(item.id), libelle: item.element.titre,
                               debord: Plan.debordLigne, toucher: toucher)
                    .apparition(.remontee(6))
            }
            let mots = [plus.map(Plan.plus), pied].compactMap { $0 }
            if !mots.isEmpty {
                HStack(spacing: 5) {
                    Text(verbatim: mots.joined(separator: " · ")).font(Typo.sans(Plan.policeMin)).foregroundStyle(p.textDim).lineLimit(1)
                        .chiffreAnime(mots)
                    if cheminPlus != nil, toucher != nil {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(p.textDim)
                    }
                }
                .frame(height: Plan.hauteurPlus, alignment: .bottomLeading)
                .touchable(cheminPlus, libelle: mots.joined(separator: " · "), debord: Plan.debordPlus, toucher: toucher)
            }
        }
    }

    /// Une ligne garde toujours son nom : quand la place manque, les étiquettes perdent leur mot et gardent leur pictogramme.
    private func ligne(_ l: LigneCarte) -> some View {
        ViewThatFits(in: .horizontal) {
            contenuLigne(l, mots: true)
            contenuLigne(l, mots: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Plan.hauteurLigne)
        .overlay(alignment: .top) { Rectangle().fill(p.trait).frame(height: 1) }
    }

    /// Le rang prend la place de ses chiffres, pas plus : le reste va au nom.
    private var largeurRang: CGFloat {
        lignes.compactMap(\.rang).max().map { CGFloat(String($0).count) * 9 + 2 } ?? 0
    }

    private func contenuLigne(_ l: LigneCarte, mots: Bool) -> some View {
        let chaud = l.statut == .warn || l.statut == .fail
        let grise = l.etiquettes.contains(.suspendu)
        return HStack(spacing: 6) {
            if largeurRang > 0 {
                Text(verbatim: l.rang.map(String.init) ?? "").font(Typo.sans(Plan.policeMin, weight: .medium)).monospacedDigit()
                    .foregroundStyle(p.textDim).chiffreAnime(l.rang).frame(width: largeurRang, alignment: .leading)
            }
            if let i = l.icone {
                Image(systemName: i).font(.system(size: 13)).foregroundStyle(p.textDim).frame(width: 18)
            }
            (Text(verbatim: l.titre).foregroundStyle(grise ? p.textDim : p.text)
             + Text(verbatim: l.precision.map { " · " + $0 } ?? "").foregroundStyle(p.textDim))
                .font(Typo.sans(Plan.policeTexte)).lineLimit(1).truncationMode(.tail)
                .texteQuiChange(l.precision)
                .frame(minWidth: 0, idealWidth: Plan.largeurNomLisible, maxWidth: .infinity, alignment: .leading)
            ForEach(l.etiquettes, id: \.self) { e in
                let (symbole, mot) = Plan.etiquette(e)
                HStack(spacing: 3) {
                    Image(systemName: symbole).font(.system(size: 11, weight: .semibold))
                    if mots { Text(verbatim: mot).font(Typo.sans(Plan.policeMin, weight: .semibold)) }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: mot))
                .foregroundStyle(p.textMuted).padding(.horizontal, 7).padding(.vertical, 1)
                .background(p.surfaceDeep, in: Capsule()).fixedSize()
            }
            if let d = l.duree {
                Text(verbatim: d).font(Typo.sans(Plan.policeTexte, weight: chaud ? .semibold : .medium)).monospacedDigit()
                    .foregroundStyle(chaud ? (l.statut == .fail ? p.accent : p.gold) : p.textDim).chiffreAnime(d).fixedSize()
            }
            if let s = l.statut, s != .ok {
                // Un statut n'est jamais dit par la couleur seule : son pictogramme.
                Image(systemName: PlanCartePlugin.pictogramme(s)).font(.system(size: 13))
                    .foregroundStyle(s == .unknown ? p.textDim : (s == .fail ? p.accent : p.gold))
                    .remplacementSymbole()
            }
        }
    }
}

struct PhrasePluginVue: View {
    let p: Palette
    let phrase: PhraseCarte
    let lignes: Int

    var body: some View {
        let m = PlanCarteDetailPlugin.morceaux(phrase)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let s = phrase.statut {
                Image(systemName: PlanCartePlugin.pictogramme(s)).font(.system(size: 14))
                    .foregroundStyle(s == .ok ? p.moss : (s == .warn ? p.gold : (s == .fail ? p.accent : p.textDim)))
            }
            (Text(verbatim: m.texte).foregroundStyle(p.textMuted)
             + Text(verbatim: m.accent ?? "").foregroundStyle(p.accent)
             + Text(verbatim: m.suite ?? "").foregroundStyle(p.textMuted))
                .font(Typo.sans(PlanCarteDetailPlugin.policeTexte)).lineLimit(lignes)
                .texteQuiChange(phrase)
        }
    }
}

/// Le pied en tout petit, sous « Retour » : les barres, puis le chiffre et son mot en dessous. Trop long à côté de la phrase, il perd ses
/// barres, JAMAIS son mot : un nombre seul ne dit rien, et c'est la phrase qui rétrécit. Un toucher ouvre tout ce que le pied sait.
struct PiedReduitVue: View {
    static let hauteurBarres: CGFloat = 18
    let p: Palette
    let pied: [PieceCarte]
    let reduit: PlanCarteDetailPlugin.PiedReduit
    var toucher: ((ElementTouche) -> Void)? = nil

    private var chiffre: ChiffreCarte? {
        guard let i = reduit.chiffres, case .chiffres(let c)? = pied[safe: i] else { return nil }
        return c.first
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 8) { barres; texte }
            texte
        }
        .frame(height: PlanCarteDetailPlugin.hauteurPhrase, alignment: .trailing)
        .touchable(toucher == nil ? nil : ElementSynthetique.piedEntier, libelle: chiffre.map { "\($0.valeur) \($0.libelle)" } ?? L("Statistiques"),
                   debord: (PlanCarteDetailPlugin.cibleMin - PlanCarteDetailPlugin.hauteurPhrase) / 2, toucher: toucher)
    }

    @ViewBuilder private var barres: some View {
        if let i = reduit.barres, case .barres(let valeurs, _, let surlignee, _, _)? = pied[safe: i] {
            let large = valeurs.count <= 14
            HStack(alignment: .bottom, spacing: large ? 2 : 1) {
                ForEach(Array(PlanCarteDetailPlugin.hauteursBarres(valeurs).enumerated()), id: \.offset) { j, h in
                    // Non mesuré : un point, jamais une barre à zéro.
                    RoundedRectangle(cornerRadius: 1)
                        .fill(j == surlignee ? p.accent : p.textDim.opacity(h == nil ? 0.2 : 0.5))
                        .frame(width: large ? 6 : 3,
                               height: max(1, (h ?? 0) * Self.hauteurBarres / PlanCarteDetailPlugin.hauteurBarres))
                }
            }
            .frame(height: Self.hauteurBarres, alignment: .bottom)
        }
    }

    @ViewBuilder private var texte: some View {
        if let c = chiffre {
            VStack(alignment: .trailing, spacing: 0) {
                Text(verbatim: c.valeur).font(Typo.sans(PlanCarteDetailPlugin.policeMin, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(p.textMuted).chiffreAnime(c.valeur)
                Text(verbatim: c.libelle).font(Typo.sans(PlanCarteDetailPlugin.policeMin)).foregroundStyle(p.textDim)
                    .texteQuiChange(c.libelle)
            }
            .lineLimit(1).fixedSize()
        }
    }
}

/// Le pied : ses pièces en rangées (`PlanCarteDetailPlugin.planPied`), une phrase prenant le reste de sa rangée. Les barres
/// qui portent un détail se survolent et se touchent (17/12).
struct PiedPluginVue: View {
    let p: Palette
    let pied: [PieceCarte]
    let largeur: CGFloat
    /// L'élément dont le panneau est ouvert (une barre survolée s'éclaire).
    var ouvert: ElementTouche? = nil
    var toucher: ((ElementTouche) -> Void)? = nil
    /// La souris entre (`true`) ou sort (`false`) d'une barre qui porte un détail.
    var survol: ((ElementTouche, Bool) -> Void)? = nil

    var body: some View {
        let plan = PlanCarteDetailPlugin.planPied(pied, largeur: largeur)
        let pieces = IdentiteCarte.pieces(pied.map(\.type))
        VStack(alignment: .leading, spacing: PlanCarteDetailPlugin.ecartRangeesPied) {
            ForEach(Array(plan.rangees.enumerated()), id: \.offset) { _, rangee in
                HStack(alignment: .bottom, spacing: PlanCarteDetailPlugin.ecartPied) {
                    // Une pièce du pied se reconnaît à son genre et son rang d'occurrence, comme celles d'une colonne.
                    ForEach(rangee.compactMap { i in pieces.first { $0.rang == i } }) { item in
                        PiecePiedVue(p: p, piece: pied[item.rang], legende: plan.legendes.contains(item.rang),
                                     idPiece: item.id, ouvert: ouvert, toucher: toucher, survol: survol)
                    }
                }
            }
        }
        .frame(maxWidth: largeur, alignment: .bottomLeading)
    }
}

struct PiecePiedVue: View {
    let p: Palette
    let piece: PieceCarte
    var legende: Bool = true
    /// L'identité de la pièce dans le pied (`IdentiteCarte.pieces`), pour le chemin d'une barre.
    var idPiece: String = ""
    var ouvert: ElementTouche? = nil
    var toucher: ((ElementTouche) -> Void)? = nil
    var survol: ((ElementTouche, Bool) -> Void)? = nil

    private typealias Plan = PlanCarteDetailPlugin

    var body: some View {
        switch piece {
        case .barres(let valeurs, let libelles, let surlignee, let legende, let details):
            let n = valeurs.count
            let w = Plan.largeurBarre(n), ecart = Plan.ecartBarres(n)
            HStack(alignment: .bottom, spacing: 14) {
                VStack(spacing: 4) {
                    HStack(alignment: .bottom, spacing: ecart) {
                        // Position seule : une barre EST son rang (le jour, l'heure) ; sa hauteur glisse sous la porte du pied.
                        ForEach(Array(Plan.hauteursBarres(valeurs).enumerated()), id: \.offset) { i, h in
                            let e = details[safe: i].flatMap { $0.isEmpty ? nil : ElementTouche(
                                colonne: ElementSynthetique.pied, piece: idPiece, element: ElementSynthetique.barre(i)) }
                            barre(h, surlignee: i == surlignee, largeur: w, eclairee: e != nil && e == ouvert)
                                .frame(height: Plan.hauteurBarres, alignment: .bottom)
                                .contentShape(Rectangle())
                                .onHover { dedans in if let e { survol?(e, dedans) } }
                                .touchable(toucher == nil ? nil : e, libelle: libelles?[safe: i] ?? L("barre \(i + 1)"),
                                           toucher: toucher)
                        }
                    }
                    .frame(height: Plan.hauteurBarres, alignment: .bottom)
                    if let libelles {
                        HStack(spacing: ecart) {
                            ForEach(Array(libelles.enumerated()), id: \.offset) { i, l in
                                // Barres étroites : un libellé sur trois, comptés depuis la dernière (jamais l'un sur l'autre).
                                Text(verbatim: Plan.libelleMontre(i, sur: n) ? l : "")
                                    .font(Typo.sans(Plan.policeMin, weight: i == surlignee ? .semibold : .medium))
                                    .foregroundStyle(i == surlignee ? p.text : p.textDim).lineLimit(1).fixedSize()
                                    .texteQuiChange(l)
                                    .frame(width: w)
                            }
                        }
                    }
                }
                if self.legende, let legende {
                    Text(verbatim: legende).font(Typo.sans(Plan.policeMin)).foregroundStyle(p.textDim).lineLimit(2)
                        .texteQuiChange(legende)
                        .frame(maxWidth: Plan.largeurLegende, alignment: .leading)
                }
            }
        case .chiffres(let chiffres):
            HStack(alignment: .bottom, spacing: 26) {
                ForEach(Array(chiffres.enumerated()), id: \.offset) { _, c in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: c.valeur).font(Typo.sans(22, weight: .semibold)).monospacedDigit().foregroundStyle(p.text).lineLimit(1)
                            .chiffreAnime(c.valeur)
                        Text(verbatim: c.libelle).font(Typo.sans(Plan.policeMin)).foregroundStyle(p.textDim).lineLimit(1)
                            .texteQuiChange(c.libelle)
                    }
                    .fixedSize()
                }
            }
        case .phrase(let ph):
            PhrasePluginVue(p: p, phrase: ph, lignes: 1).frame(minWidth: 140, alignment: .leading)
        case .places, .liste:
            EmptyView()   // hors de leur zone : le contrat les écarte déjà
        }
    }

    /// Une barre ; `eclairee` : survolée ou touchée, son panneau ouvert (un peu plus d'encre, sous le jeton `fonduCourt`).
    @ViewBuilder private func barre(_ h: CGFloat?, surlignee: Bool, largeur w: CGFloat, eclairee: Bool) -> some View {
        let rayon = min(5, w / 2.6)
        if let h {
            UnevenRoundedRectangle(topLeadingRadius: rayon, bottomLeadingRadius: 2, bottomTrailingRadius: 2, topTrailingRadius: rayon)
                .fill(surlignee ? p.accent : p.textDim.opacity(eclairee ? 0.6 : 0.35)).frame(width: w, height: max(h, 1))
                .brightness(surlignee && eclairee ? 0.08 : 0)
                .animationMouvement(.fonduCourt, value: eclairee)
        } else {
            // Non mesuré : un contour pointillé, jamais une barre à zéro.
            RoundedRectangle(cornerRadius: min(4, w / 3)).stroke(p.textDim.opacity(eclairee ? 0.9 : 0.6),
                                                                 style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .frame(width: w, height: 14)
                .animationMouvement(.fonduCourt, value: eclairee)
        }
    }
}

// MARK: - Les ronds d'une ligne de tuile

/// Les places d'une ligne de liste (schéma 2), en ronds : plein = prise, terracotta = à surveiller, carré = place courte.
/// Contour pointillé = libre ; gris hachuré = je ne sais pas (jamais confondu avec libre).
struct RondsPlacesVue: View {
    let p: Palette
    let places: [PlaceLignePlugin]
    var diametre: CGFloat = 13

    var body: some View {
        HStack(spacing: 5) {
            // Position seule (`IdentiteCarte.ronds`) : un rond n'a ni titre ni clé. Un rond de plus ou de moins arrive ou part en
            // bout de rangée, un rond qui change d'état se redessine en place (couches, ci-dessous).
            ForEach(IdentiteCarte.ronds(places)) { item in
                rond(item.element).frame(width: diametre, height: diametre).apparition(.echelle(0.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: places.map { PlanCarteDetailPlugin.motPlace($0.etat) }.joined(separator: ", ")))
    }

    /// Le rond, par COUCHES (`CouchesRond`) : toujours les mêmes, seule leur opacité dépend de l'état (voir `CouchesPlace.swift`).
    private func rond(_ pl: PlaceLignePlugin) -> some View {
        let forme = pl.courte ? AnyShape(RoundedRectangle(cornerRadius: 3)) : AnyShape(Circle())
        let c = CouchesRond.de(pl.etat)
        return ZStack {
            forme.fill(p.text).opacity(c.pleinTexte)
            forme.fill(p.accent).opacity(c.pleinAccent)
            forme.fill(p.textDim).opacity(c.pleinGris)
            forme.stroke(p.textDim, lineWidth: c.epaisseurTrait).opacity(c.traitGris)
            forme.stroke(p.accent, style: StrokeStyle(lineWidth: 2, dash: [3, 2])).opacity(c.pointillePanne)
        }
    }
}
