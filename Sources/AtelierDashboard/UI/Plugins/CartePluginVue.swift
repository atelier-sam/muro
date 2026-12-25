import SwiftUI
import MonitorEngine

// MARK: - La carte d'un plugin sur le mur : cinq composants dans leurs formes, et les états « en attente » et « muet »
//
// RÈGLE DE CE FICHIER (gardée par `GardeSourcesPluginsTests`, qui lit les sources) : tout texte venu d'un plugin
// est une DONNÉE. Il passe par `Text(verbatim:)`, jamais par `Text("…")` (qui interprète le Markdown et les
// clés de localisation), jamais par `AttributedString`, jamais par une image distante (`AsyncImage`), jamais
// par un `Link`. Le texte est déjà assaini et borné par le contrat (`TextePlugin`) ; la vue ajoute sa propre
// borne d'affichage (lignes, ellipse), jamais une interprétation.
//
// La couleur d'un statut est celle de la palette du mur ; un plugin SANS réponse fraîche n'a jamais de vert
// (`AffichagePlugin.muet` → `unknown`, gris). Un plugin dont aucune lecture n'a fini dit « Première lecture en
// cours » : la personne l'a rangé là, la case ne reste pas vide.

/// Une action que le filtre a accordée, prête à être montrée en bouton.
struct ActionPluginAffichee: Identifiable, Equatable {
    let id: Int
    let libelle: String
    let demandee: ActionDemandee
}

struct CartePluginVue: View {
    let p: Palette
    let presentation: PresentationPlugin
    let forme: Forme
    var grille: GeometrieGrille = .mur
    /// Les actions accordées par le filtre (seules les formes hautes les montrent : `PlanCartePlugin`).
    var actions: [ActionPluginAffichee] = []
    /// Le geste : le filtre est REFAIT au toucher par l'appelant, qui dit la phrase d'un refus ou d'un échec par
    /// le second argument (affichée 8 s sur la carte).
    var onAction: (ActionPluginAffichee, @escaping @MainActor (String) -> Void) -> Void = { _, _ in }
    /// Capture seulement : la phrase d'échec sans cliquer.
    var erreurInitiale: String? = nil

    /// La phrase d'échec (arrive, repart et s'efface par le même geste animé : `PhraseEchec`, audit I4).
    @State private var echec = PhraseEchec()
    @State private var initialise = false
    /// L'espace des lignes de la liste : une ligne qui change de colonne glisse (`glisse`), jamais un fondu de deux vues.
    @Namespace private var espaceLignes

    private var taille: CGSize { forme.taille(grille: grille) }
    private var statut: StatutPlugin { presentation.affichage.statut }

    private var actionsMontrees: [ActionPluginAffichee] {
        Array(actions.prefix(PlanCartePlugin.actionsVisibles(forme: forme, accordees: actions.count)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            entete
            // La PORTE du mouvement de la tuile (règle 2 de `Mouvement`) : au-dessus du `switch` qui monte le contenu, la valeur
            // est ce qui se voit (`ValeurTuileAnimee`). Jauge, chiffres, lignes et ronds de places lisent TOUS cette animation ;
            // elle ne joue qu'à un CHANGEMENT de valeur, jamais à l'apparition de la carte (rien ne s'anime à vide).
            contenu
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .porte(.pluginTuile, value: presentation.affichage.valeurAnimee)
            if !actionsMontrees.isEmpty, case .donnees = presentation.affichage { rangeeActions }
        }
        .cardFill(p, padding: PlanCartePlugin.marge(forme))
        .frame(width: taille.width, height: taille.height)
        .overlay(alignment: .bottom) { phraseErreur }
        .onAppear {
            guard !initialise else { return }
            initialise = true
            if let erreurInitiale { echec.poser(erreurInitiale) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: presentation.nom))
    }

    // MARK: En-tête

    private var entete: some View {
        HStack(spacing: 8) {
            // Le nom le plus long qui tient (« CAISSE SQUARE · ATELIER », puis « CAISSE SQUARE », puis « CAISSE »),
            // jamais un mot coupé ; seul un premier mot trop long pour la case finit en ellipse.
            ViewThatFits(in: .horizontal) {
                ForEach(PlanCartePlugin.replis(presentation.nom, auxMots: true), id: \.self) { version in
                    Text(verbatim: version.uppercased())
                        .font(Typo.sans(12, weight: .semibold)).tracking(1.0)
                        .foregroundStyle(p.textDim).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Circle().fill(couleur(statut)).frame(width: 10, height: 10)
                .accessibilityLabel(Text(verbatim: PlanCartePlugin.mot(statut)))
        }
        .frame(height: PlanCartePlugin.enTete - 8)
        .padding(.bottom, 8)
    }

    private func couleur(_ s: StatutPlugin) -> Color {
        switch s {
        case .ok: p.moss
        case .warn: p.gold
        case .fail: p.accent
        case .unknown: p.textDim
        }
    }

    // MARK: Contenu

    @ViewBuilder private var contenu: some View {
        switch presentation.affichage {
        case .enAttente:
            attente
        case .muet(let phrase, let raison):
            muet(phrase: phrase, raison: raison)
        case .donnees(let r):
            switch r.donnees {
            case .stat(let d): stat(d)
            case .gauge(let d): jauge(d)
            case .status(let d): etat(d, statut: r.statut)
            case .list(let d): liste(d)
            case .text(let d): texte(d)
            }
        }
    }

    // MARK: En attente

    private var attente: some View {
        let petit = forme == .small
        return VStack(alignment: .leading, spacing: 6) {
            Spacer(minLength: 0)
            Image(systemName: "hourglass")
                .font(.system(size: petit ? 26 : 38, weight: .regular)).foregroundStyle(p.textDim)
            Text(verbatim: L("Première lecture en cours…"))
                .font(Typo.sans(petit ? 16 : 22, weight: .semibold)).foregroundStyle(p.textMuted)
                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: Muet

    private func muet(phrase: String, raison: String?) -> some View {
        let petit = forme == .small
        return VStack(alignment: .leading, spacing: 6) {
            Spacer(minLength: 0)
            Image(systemName: "moon.zzz.fill")
                .font(.system(size: petit ? 26 : 38, weight: .regular)).foregroundStyle(p.textDim)
            // La phrase tient entière (« Muet depuis 25 min » sur deux lignes si besoin) : en petite case elle
            // passe avant la raison, que les Réglages disent de toute façon.
            Text(verbatim: phrase)
                .font(Typo.sans(petit ? 16 : 22, weight: .semibold)).foregroundStyle(p.textMuted)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .texteQuiChange(phrase)
            if let raison, !petit {
                Text(verbatim: raison)
                    .font(Typo.sans(14)).foregroundStyle(p.textDim)
                    .lineLimit(3)
                    .texteQuiChange(raison)
            }
            // Centré : posé en bas, l'état laissait les trois quarts d'une grande case vides.
            Spacer(minLength: 0)
        }
    }

    // MARK: stat

    private func stat(_ d: DonneesStat) -> some View {
        let g = PlanCartePlugin.stat(forme)
        let valeur = HStack(alignment: .firstTextBaseline, spacing: 4) {
            ChiffresRubanAjustes(texte: d.valeur, taille: g.valeur, minimum: 0.3).foregroundStyle(p.text)
            if let unite = d.unite {
                Text(verbatim: unite).font(Typo.sans(max(13, g.libelle), weight: .semibold)).foregroundStyle(p.textMuted)
                    .lineLimit(1)
                    .texteQuiChange(unite)
            }
            // Sans la place d'une phrase, la tendance est une flèche seule : elle se pose contre le chiffre qu'elle
            // qualifie, jamais seule sur sa ligne.
            if let t = d.tendance, !g.tendanceEnMots {
                let (symbole, mots) = PlanCartePlugin.tendance(t)
                Image(systemName: symbole).font(.system(size: max(14, g.libelle), weight: .bold)).foregroundStyle(p.textMuted)
                    .accessibilityLabel(Text(verbatim: mots))
            }
        }
        let texte = VStack(alignment: .leading, spacing: 3) {
            if let libelle = d.libelle {
                Text(verbatim: libelle).font(Typo.sans(g.libelle, weight: .medium)).foregroundStyle(p.text)
                    .lineLimit(g.lignesLibelle)
                    .texteQuiChange(libelle)
            }
            if let t = d.tendance, g.tendanceEnMots {
                let (symbole, mots) = PlanCartePlugin.tendance(t)
                HStack(spacing: 5) {
                    Image(systemName: symbole).font(.system(size: g.detail, weight: .bold)).remplacementSymbole()
                    Text(verbatim: mots).font(Typo.sans(g.detail, weight: .medium)).texteQuiChange(mots)
                }
                .foregroundStyle(p.textMuted)
                .accessibilityLabel(Text(verbatim: mots))
            }
            if let detail = d.detail, g.lignesDetail == 1 {
                // Une seule ligne : la version la plus longue qui tient (« moy. 95 €/j »), sinon rien (le libellé dit
                // déjà l'essentiel), jamais coupée au milieu d'un mot. Le cadre vide est le dernier choix : il tient
                // toujours, là où `EmptyView` ne compterait pas comme un choix.
                ViewThatFits(in: .horizontal) {
                    ForEach(PlanCartePlugin.replis(detail, auxMots: false), id: \.self) { version in
                        Text(verbatim: version).font(Typo.sans(g.detail)).foregroundStyle(p.textMuted).lineLimit(1)
                            .texteQuiChange(version)
                    }
                    Color.clear.frame(width: 0, height: 0)
                }
            } else if let detail = d.detail, g.lignesDetail > 1 {
                Text(verbatim: detail).font(Typo.sans(g.detail)).foregroundStyle(p.textMuted).lineLimit(g.lignesDetail)
                    .texteQuiChange(detail)
            }
        }
        // Le texte garde sa colonne : sans ce plancher, une valeur longue (« 1234567,89 ») prenait toute la largeur et le
        // libellé se dessinait en traits verticaux d'un point. La valeur, elle, sait rétrécir.
        let aDuTexte = d.libelle != nil || d.detail != nil || (d.tendance != nil && g.tendanceEnMots)
        let plancher = aDuTexte ? PlanCartePlugin.largeurUtile(forme, grille: grille) * 0.34 : 0
        return Group {
            if g.horizontal {
                HStack(alignment: .center, spacing: 22) {
                    valeur.layoutPriority(1)
                    texte.frame(minWidth: plancher, maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Spacer(minLength: 0)
                    valeur
                    texte
                }
            }
        }
    }

    // MARK: gauge

    private func jauge(_ d: DonneesJauge) -> some View {
        let couleurJauge = couleur(statut)
        // Le centre est TOUJOURS la valeur (« 73 % ») : le `texte` du plugin est une légende, plus longue, qui se lit
        // dessous. Un centre fait de la légende se coupait au milieu d'un mot dans l'anneau.
        let centre = PlanCartePlugin.nombre(d.valeur) + (d.unite.map { " " + $0 } ?? "")
        switch PlanCartePlugin.jauge(forme) {
        case .anneau(let diametre):
            return AnyView(VStack(spacing: 8) {
                Spacer(minLength: 0)
                anneau(d, diametre: diametre, centre: centre, couleur: couleurJauge)
                if let libelle = d.libelle {
                    Text(verbatim: libelle).font(Typo.sans(forme == .small ? 13 : 18, weight: .medium))
                        .foregroundStyle(p.text).lineLimit(2).multilineTextAlignment(.center)
                        .texteQuiChange(libelle)
                }
                if forme != .small, let texte = d.texte, texte != centre {
                    Text(verbatim: texte).font(Typo.sans(15)).foregroundStyle(p.textMuted).lineLimit(2)
                        .multilineTextAlignment(.center)
                        .texteQuiChange(texte)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity))
        case .anneauEtTexte(let diametre):
            return AnyView(HStack(spacing: 28) {
                anneau(d, diametre: diametre, centre: centre, couleur: couleurJauge)
                VStack(alignment: .leading, spacing: 6) {
                    if let libelle = d.libelle {
                        Text(verbatim: libelle).font(Typo.sans(26, weight: .semibold)).foregroundStyle(p.text).lineLimit(2)
                            .texteQuiChange(libelle)
                    }
                    let sur = centre + L(" sur ") + PlanCartePlugin.nombre(d.max) + (d.unite.map { " " + $0 } ?? "")
                    Text(verbatim: sur)
                        .font(Typo.sans(18)).foregroundStyle(p.textMuted).lineLimit(1)
                        .chiffreAnime(sur)
                    if let texte = d.texte, texte != centre {
                        Text(verbatim: texte).font(Typo.sans(18)).foregroundStyle(p.textMuted).lineLimit(3)
                            .texteQuiChange(texte)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity))
        case .barre:
            return AnyView(VStack(alignment: .leading, spacing: 12) {
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    ChiffresRubanAjustes(texte: centre, taille: forme == .wide ? 46 : 40).foregroundStyle(p.text)
                    Spacer(minLength: 8)
                    if let libelle = d.libelle {
                        Text(verbatim: libelle).font(Typo.sans(17, weight: .medium)).foregroundStyle(p.textMuted).lineLimit(1)
                            .texteQuiChange(libelle)
                    }
                }
                // La largeur du remplissage suit `fraction` : la porte de la tuile (`.pluginTuile`, jeton `fondu`) la fait glisser.
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(p.surfaceDeep)
                        Capsule().fill(couleurJauge).frame(width: g.size.width * d.fraction)
                    }
                }
                .frame(height: 14)
                if let texte = d.texte, texte != centre {
                    Text(verbatim: texte).font(Typo.sans(15)).foregroundStyle(p.textMuted).lineLimit(forme == .wide ? 2 : 1)
                        .texteQuiChange(texte)
                }
                Spacer(minLength: 0)
            })
        }
    }

    private func anneau(_ d: DonneesJauge, diametre: CGFloat, centre: String, couleur: Color) -> some View {
        let epaisseur = diametre * 0.12
        return ZStack {
            Circle().stroke(p.surfaceDeep, lineWidth: epaisseur)
            // L'arc suit `fraction` (`trim` est animable) : il glisse d'une valeur à l'autre sous la porte de la tuile.
            Circle().trim(from: 0, to: d.fraction)
                .stroke(couleur, style: StrokeStyle(lineWidth: epaisseur, lineCap: .round))
                .rotationEffect(.degrees(-90))
            ChiffresRubanAjustes(texte: centre, taille: diametre * 0.24).foregroundStyle(p.text).padding(.horizontal, epaisseur + 2)
        }
        .frame(width: diametre, height: diametre)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: (d.libelle ?? "") + " " + centre))
    }

    // MARK: status

    private func etat(_ d: DonneesEtat, statut: StatutPlugin) -> some View {
        let g = PlanCartePlugin.etat(forme)
        let picto = Image(systemName: PlanCartePlugin.pictogramme(statut))
            .font(.system(size: g.pictogramme)).foregroundStyle(couleur(statut))
            .remplacementSymbole()
            .accessibilityLabel(Text(verbatim: PlanCartePlugin.mot(statut)))
        let texte = VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: d.titre).font(Typo.sans(g.titre, weight: .semibold)).foregroundStyle(p.text).lineLimit(g.lignesTitre)
                .texteQuiChange(d.titre)
            if let m = d.message, g.lignesMessage > 0 {
                Text(verbatim: m).font(Typo.sans(g.message)).foregroundStyle(p.textMuted).lineLimit(g.lignesMessage)
                    .texteQuiChange(m)
            }
        }
        return Group {
            if g.horizontal {
                HStack(spacing: 20) {
                    picto
                    texte.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Spacer(minLength: 0)
                    picto
                    texte
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: list

    private func liste(_ d: DonneesListe) -> some View {
        let g = PlanCartePlugin.liste(forme: forme, nombre: d.lignes.count,
                                      avecActions: !actionsMontrees.isEmpty, avecTitre: d.titre != nil)
        // Chaque ligne a son IDENTITÉ (texte + rang d'occurrence, `IdentiteCarte`) : une ligne qui arrive monte, une qui part
        // redescend, une qui change de rang ou de colonne GLISSE, jamais « la 3e ligne change de contenu ».
        let visibles = IdentiteCarte.lignesTuile(Array(d.lignes.prefix(g.visibles)))
        let avecPastille = d.lignes.contains { $0.statut != nil }
        let colonnes = stride(from: 0, to: visibles.count, by: g.lignesParColonne).map {
            Array(visibles[$0..<min($0 + g.lignesParColonne, visibles.count)])
        }
        return VStack(alignment: .leading, spacing: 0) {
            if let titre = d.titre {
                Text(verbatim: titre).font(Typo.sans(g.police + 2, weight: .semibold)).foregroundStyle(p.text)
                    .lineLimit(1).frame(height: g.hauteurLigne, alignment: .leading)
                    .texteQuiChange(titre)
            }
            // Une liste vide se dit : sans cette ligne, la carte ne montrait qu'un titre sur du blanc, comme une panne.
            if d.lignes.isEmpty {
                Text(verbatim: L("Rien à afficher"))
                    .font(Typo.sans(g.police)).foregroundStyle(p.textDim)
                    .frame(height: g.hauteurLigne, alignment: .leading)
            }
            HStack(alignment: .top, spacing: 26) {
                ForEach(Array(colonnes.enumerated()), id: \.offset) { _, colonne in
                    VStack(spacing: 0) {
                        ForEach(colonne) { l in
                            ligne(l.element, g, pastille: avecPastille)
                                .glisse(id: l.id, dans: espaceLignes)
                                .apparition(.remontee(6))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                // Une colonne vide garde la largeur de l'autre (une seule ligne en `wide` ne s'étire pas).
                if colonnes.count < g.colonnes {
                    ForEach(0..<(g.colonnes - colonnes.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
            if g.reste > 0 {
                Text(verbatim: g.reste > 1 ? L("et \(g.reste) autres") : L("et 1 autre"))
                    .font(Typo.sans(g.police - 1)).foregroundStyle(p.textDim)
                    .frame(height: g.hauteurLigne, alignment: .leading)
                    .texteQuiChange(g.reste)
            }
        }
    }

    private func ligne(_ l: LignePlugin, _ g: PlanCartePlugin.GabaritListe, pastille: Bool) -> some View {
        HStack(spacing: 8) {
            // La pastille de statut ne réserve sa place que si une ligne de la liste en porte une : sans elle, les lignes
            // (Tâches lourdes n'envoie un statut que sur un problème) ne seraient pas décalées de 17 pt pour rien.
            if pastille {
                Circle().fill(couleur(l.statut ?? .unknown)).frame(width: 9, height: 9)
                    .opacity(l.statut == nil ? 0 : 1)
            }
            if l.places.isEmpty {
                Text(verbatim: l.texte).font(Typo.sans(g.police)).foregroundStyle(p.text).lineLimit(1)
            } else {
                // Schéma 2 : les places de la ligne, en ronds dessinés par le Dashboard (« Mac ●○■ libre »). Le texte a une
                // largeur minimale pour que les ronds de deux lignes voisines (Mac, Serveur) commencent au même endroit.
                Text(verbatim: l.texte).font(Typo.sans(g.police)).foregroundStyle(p.text).lineLimit(1)
                    .frame(minWidth: g.police * 5, alignment: .leading)
                RondsPlacesVue(p: p, places: l.places, diametre: max(11, (g.police * 0.8).rounded())).fixedSize()
            }
            Spacer(minLength: 6)
            if let v = l.valeur {
                Text(verbatim: v).font(Typo.sans(g.police, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(l.statut.map { $0 == .ok || $0 == .unknown ? p.textMuted : couleur($0) } ?? p.textMuted)
                    .lineLimit(1)
                    .chiffreAnime(v)
            }
        }
        .frame(height: g.hauteurLigne)
    }

    // MARK: text

    private func texte(_ d: DonneesTexte) -> some View {
        let g = PlanCartePlugin.texte(forme, avecActions: !actionsMontrees.isEmpty, avecTitre: d.titre != nil)
        return VStack(alignment: .leading, spacing: 6) {
            if let titre = d.titre {
                Text(verbatim: titre).font(Typo.sans(g.policeTitre, weight: .semibold)).foregroundStyle(p.text)
                    .lineLimit(g.lignesTitre)
                    .texteQuiChange(titre)
            }
            Text(verbatim: d.texte).font(Typo.sans(g.police)).foregroundStyle(p.text)
                .lineLimit(g.lignes).truncationMode(.tail).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .texteQuiChange(d.texte)
        }
    }

    // MARK: Actions

    private var rangeeActions: some View {
        HStack(spacing: 10) {
            ForEach(actionsMontrees) { a in
                Button {
                    toucher(a)
                } label: {
                    Text(verbatim: a.libelle).font(Typo.sans(14, weight: .semibold)).foregroundStyle(p.text)
                        .lineLimit(1).padding(.horizontal, 14).frame(height: 34)
                        .background(p.surfaceDeep, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .frame(height: PlanCartePlugin.hauteurActions - 8)
        .padding(.top, 8)
    }

    private func toucher(_ a: ActionPluginAffichee) {
        echec.effacer()   // en fondu : une retouche avant l'échéance ne fait pas disparaître la phrase à sec
        onAction(a) { echec.dire($0) }
    }

    @ViewBuilder private var phraseErreur: some View {
        if let erreur = echec.phrase {
            Text(verbatim: erreur)
                .font(Typo.sans(14, weight: .medium)).foregroundStyle(p.text)
                .lineLimit(3).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(p.bg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.gold.opacity(0.7), lineWidth: 1.5))
                .padding(8)
                .apparition(.fondu)
                .allowsHitTesting(false)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}
