import SwiftUI
import MonitorEngine

// MARK: - L'accessoire universel, DESSINÉ puis VIVANT (V1.7 bis)
//
// Une tuile pour tout ce que les cinq composants fermés ne couvrent pas : capteur, serrure, ventilateur, aspirateur,
// sélecteur de mode, lecteur multimédia. Une icône d'une liste fermée dans un rond à la teinte de l'état, le nom, l'état
// (une phrase ou une mesure), et zéro à deux contrôles d'une liste fermée : bascule, valeur bornée, choix, action.
//
// `DessinAccessoire` est SANS ÉTAT (comme les autres `Dessin…`) : on lui donne l'accessoire déjà projeté, la valeur que le doigt
// tient, l'action armée, et — pour la tuile vivante seulement — les gestes. Les captures l'appellent sans gestes : mêmes pixels.
// `TuileAccessoireVive` y branche la séance (`SeanceAccessoire`).
//
// RÈGLES (gardées par `GardeSourcesPluginsTests`) : tout texte venu du plugin passe par `Text(verbatim:)` ; les couleurs
// viennent des jetons du thème (la teinte d'un accessoire choisit parmi CINQ jetons, jamais une couleur libre) ; toute
// animation passe par un jeton de `Mouvement`.

/// Les gestes d'une tuile d'accessoire vivante (rien : le dessin montre les contrôles sans les brancher).
struct ActionsAccessoire {
    var basculer: (_ commande: String, _ actif: Bool) -> Void
    var choisir: (_ commande: String) -> Void
    var tirer: (_ commande: String, _ x: Double, _ largeur: Double, _ bornes: BornesRiche) -> Void
    var relacher: (_ commande: String, _ courante: Double) -> Void
    var action: (_ commande: String, _ confirmer: Bool) -> Void
}

extension TeinteAccessoire {
    /// Le jeton du thème que porte chaque teinte : succès, alerte, danger, accent (actif), texte discret (inactif).
    func couleur(_ p: Palette) -> Color {
        switch self {
        case .ok: p.moss
        case .alerte: p.gold
        case .danger: p.danger
        case .actif: p.accent
        case .inactif: p.textDim
        }
    }

    /// La couleur du TEXTE de l'état : la teinte, sauf `inactif`, qui reste discret mais lisible.
    func couleurTexte(_ p: Palette) -> Color { self == .inactif ? p.textMuted : couleur(p) }
}

struct DessinAccessoire: View {
    let p: Palette
    let taille: CGSize
    let nom: String
    let lieu: String?
    /// L'accessoire PROJETÉ (valeur demandée comprise).
    let accessoire: AccessoireRiche
    /// La commande d'action armée (« Confirmer ? »).
    var armee: String? = nil
    /// La valeur que le doigt tient sur le curseur de chaque commande.
    var glisse: [String: Double] = [:]
    var actions: ActionsAccessoire? = nil
    var elevation: Double = 0
    var attenuee: Double = 1
    var phrase: String? = nil

    /// Le rond de l'icône (sous la hauteur compacte il rétrécit, comme l'ampoule d'une lampe).
    static func diametreIcone(taille: CGSize) -> CGFloat { taille.height < MesuresTuile.hauteurCompacte ? 30 : 36 }

    var body: some View {
        SurfaceTuile(p: p, taille: taille, elevation: elevation, attenuee: attenuee) {
            Color.clear
        } contenu: {
            contenuTuile
        }
    }

    private var teinte: TeinteAccessoire { accessoire.teinte }

    /// Un nom d'accessoire est écrit par l'utilisateur (« Détecteur de fumée du couloir ») : il passe à la ligne au lieu d'être
    /// coupé par « … » au milieu d'un mot, TANT QUE la tuile a la place de sa deuxième ligne. C'est la mesure qui tranche
    /// (`ViewThatFits`, sur la hauteur), pas une estimation : la même tuile compacte (137 pt) porte un nom sur deux lignes avec
    /// un bouton, et sur une ligne avec un choix à deux rangées.
    @ViewBuilder private var contenuTuile: some View {
        ViewThatFits(in: .vertical) {
            corps(lignesDuNom: 2)
            corps(lignesDuNom: 1)
        }
    }

    @ViewBuilder private func corps(lignesDuNom: Int) -> some View {
        let sansControle = accessoire.controles.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                PastilleIconeAccessoire(p: p, symbole: PlanAccessoire.symbole(accessoire.icone), teinte: teinte,
                                        diametre: Self.diametreIcone(taille: taille))
                VStack(alignment: .leading, spacing: 1) {
                    enTete(sansControle: sansControle, lignesDuNom: lignesDuNom)
                }
            }
            Spacer(minLength: 0)
            if let phrase {
                PhraseTuile(p: p, texte: phrase, lignes: 3)
            } else if sansControle {
                etatEnGrand
            } else {
                controles
            }
        }
    }

    /// Le nom (et la pièce quand la tuile n'est pas sous son titre) ; sous lui, l'état si des contrôles prennent le bas de la
    /// tuile, la pièce sinon.
    @ViewBuilder private func enTete(sansControle: Bool, lignesDuNom: Int) -> some View {
        Text(verbatim: nom).font(Typo.sans(15.5, weight: .semibold)).foregroundStyle(p.text)
            .lineLimit(lignesDuNom).fixedSize(horizontal: false, vertical: true)
        if !sansControle || phrase != nil {
            HStack(spacing: 5) {
                Text(verbatim: PlanAccessoire.texteEtat(accessoire.etat))
                    .font(Typo.sans(13, weight: .medium)).foregroundStyle(teinte.couleurTexte(p)).lineLimit(1)
                    .animationMouvement(.fondu, value: teinte)
                if let lieu, !lieu.isEmpty {
                    Text(verbatim: "· " + lieu).font(Typo.sans(12.5)).foregroundStyle(p.textMuted).lineLimit(1)
                }
            }
        } else if let lieu, !lieu.isEmpty {
            Text(verbatim: lieu).font(Typo.sans(12.5)).foregroundStyle(p.textMuted).lineLimit(1)
        }
    }

    /// Sans contrôle, l'état est la tuile : une mesure en gros chiffres, une phrase à taille de titre.
    @ViewBuilder private var etatEnGrand: some View {
        let couleur = teinte.couleurTexte(p)
        switch accessoire.etat {
        case .valeur(let v, let unite):
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: PlanAccessoire.texteValeur(v))
                    .font(Typo.sans(taille.height < MesuresTuile.hauteurCompacte ? 28 : 34, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(p.text).lineLimit(1).minimumScaleFactor(0.6)
                    .chiffreAnime(Int((v * 100).rounded()), duree: Mouvement.Jeton.fonduCourt.duree)
                if let unite, !unite.isEmpty {
                    Text(verbatim: unite).font(Typo.sans(15, weight: .medium)).foregroundStyle(couleur).lineLimit(1)
                }
            }
        case .texte(let t):
            Text(verbatim: t)
                .font(Typo.sans(taille.height < MesuresTuile.hauteurCompacte ? 18 : 22, weight: .semibold))
                .foregroundStyle(couleur).lineLimit(2).minimumScaleFactor(0.7)
                .animationMouvement(.fondu, value: teinte)
        }
    }

    // MARK: Les contrôles

    @ViewBuilder private var controles: some View {
        let c = accessoire.controles
        let rangs = PlanAccessoire.rangees(c, largeur: taille.width)
        VStack(alignment: .leading, spacing: PlanAccessoire.ecartControles) {
            ForEach(Array(rangs.enumerated()), id: \.offset) { _, rang in
                HStack(spacing: PlanAccessoire.ecartControles) {
                    ForEach(rang, id: \.self) { i in controle(c[i]) }
                }
            }
        }
    }

    @ViewBuilder private func controle(_ c: ControleAccessoire) -> some View {
        switch c {
        case .bascule(let commande, let actif):
            BasculeAccessoire(p: p, actif: actif, action: { actions?.basculer(commande, actif) })
        case .valeur(let commande, let valeur, let bornes):
            ValeurAccessoire(p: p, teinte: teinte, valeur: valeur, bornes: bornes, glisse: glisse[commande],
                             geste: actions.map { a in
                                 (tirer: { x, l, b in a.tirer(commande, x, l, b) }, relacher: { a.relacher(commande, valeur) })
                             })
        case .choix(let options, let choisi):
            ChoixAccessoire(p: p, options: options, choisi: choisi, action: { actions?.choisir($0) })
        case .action(let commande, let libelle, let confirmer):
            ActionAccessoire(p: p, libelle: libelle ?? commande, armee: armee == commande, confirmer: confirmer,
                             action: { actions?.action(commande, confirmer) })
        }
    }
}

// MARK: - Briques

/// Le rond de l'icône : fond à la teinte de l'état (un voile), symbole à sa couleur ; les deux se fondent d'une teinte à l'autre.
private struct PastilleIconeAccessoire: View {
    let p: Palette
    let symbole: String
    let teinte: TeinteAccessoire
    let diametre: CGFloat

    var body: some View {
        let c = teinte.couleur(p)
        ZStack {
            Circle().fill(teinte == .inactif ? p.surfaceDeep : c.opacity(p.estClair ? 0.16 : 0.22))
            Image(systemName: symbole)
                .font(.system(size: diametre * 0.46, weight: .medium))
                .foregroundStyle(teinte == .inactif ? p.textMuted : c)
        }
        .frame(width: diametre, height: diametre)
        .animationMouvement(.fondu, value: teinte)
        .accessibilityHidden(true)
    }
}

/// Une bascule : la pastille d'un interrupteur, à la droite de sa rangée.
private struct BasculeAccessoire: View {
    let p: Palette
    let actif: Bool
    let action: () -> Void

    var body: some View {
        PastilleInterrupteur(p: p, allume: actif)
            .frame(height: PlanAccessoire.hauteurControle)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityElement(children: .ignore)
            .accessibilityValue(Text(verbatim: actif ? L("Activé") : L("Désactivé")))
            .accessibilityAddTraits(.isButton)
    }
}

/// Une valeur bornée : une piste que le doigt tire, SANS chiffre dedans (la valeur est celle de l'en-tête de la tuile ; écrite
/// aussi dans la piste, elle la répétait, et son encre se perdait sur la gorge sombre). Le remplissage suit le doigt sans retard ;
/// quand c'est la réponse du plugin qui change la valeur, il file au ressort `reglage`. VoiceOver lit toujours la valeur
/// (`accessibilityValue`).
private struct ValeurAccessoire: View {
    let p: Palette
    let teinte: TeinteAccessoire
    let valeur: Double
    let bornes: BornesRiche?
    /// La valeur que le doigt tient (`nil` : rien en cours).
    let glisse: Double?
    let geste: (tirer: (_ x: Double, _ largeur: Double, _ bornes: BornesRiche) -> Void, relacher: () -> Void)?

    var body: some View {
        let b = bornes ?? BornesRiche(min: 0, max: 100, pas: 1)
        let montree = glisse ?? valeur
        let f = PlanAccessoire.fraction(valeur: montree, bornes: b)
        let couleur = teinte == .inactif ? p.accent : teinte.couleur(p)
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(p.surfaceDeep)
                Capsule()
                    .fill(LinearGradient(colors: [couleur.opacity(0.7), couleur], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(PlanAccessoire.hauteurControle, g.size.width * CGFloat(f)))
                    .opacity(f > 0 ? 1 : 0)
            }
            .clipShape(Capsule())
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { v in geste?.tirer(Double(v.location.x), Double(g.size.width), b) }
                .onEnded { _ in geste?.relacher() })
        }
        .frame(minWidth: 96, maxWidth: .infinity)
        .frame(height: PlanAccessoire.hauteurControle)
        // Seule la valeur qui vient du PLUGIN s'anime ici : le doigt, lui, n'a pas de transaction.
        .animationMouvement(.reglage, value: valeur)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(Text(verbatim: PlanAccessoire.texteControle(valeur: montree)))
        .accessibilityAdjustableAction { sens in
            guard let geste else { return }
            let cible = PlanAccessoire.quantifier(montree + (sens == .increment ? b.pas : -b.pas), bornes: b)
            let l = 1000.0
            geste.tirer(l * PlanAccessoire.fraction(valeur: cible, bornes: b), l, b)
            geste.relacher()
        }
    }
}

/// Un choix : deux à six puces, la choisie pleine. Trois par ligne au plus.
private struct ChoixAccessoire: View {
    let p: Palette
    let options: [BoutonSceneRiche]
    let choisi: String?
    let action: (String) -> Void

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(PlanAccessoire.lignesDeChoix(options.count).enumerated()), id: \.offset) { _, ligne in
                HStack(spacing: 6) {
                    ForEach(ligne, id: \.self) { i in puce(options[i]) }
                }
            }
        }
    }

    private func puce(_ o: BoutonSceneRiche) -> some View {
        let actif = o.commande == choisi
        return Text(verbatim: o.libelle ?? o.commande)
            .font(Typo.sans(12.5, weight: .medium))
            .foregroundStyle(actif ? p.surface : p.text)
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: PlanAccessoire.hauteurControle)
            .background(actif ? p.accent : p.surfaceDeep, in: Capsule())
            .contentShape(Capsule())
            .animationMouvement(.fonduCourt, value: actif)
            .onTapGesture { action(o.commande) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: o.libelle ?? o.commande))
            .accessibilityAddTraits(actif ? [.isButton, .isSelected] : .isButton)
    }
}

/// Un bouton d'action. À confirmer (la serrure), le premier toucher l'ARME : il dit « Confirmer ? » en accent et le second, dans
/// les quatre secondes, envoie.
private struct ActionAccessoire: View {
    let p: Palette
    let libelle: String
    let armee: Bool
    let confirmer: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: armee ? L("Confirmer ?") : libelle)
                .font(Typo.sans(12.5, weight: .semibold))
                .foregroundStyle(armee ? p.surface : p.text)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(height: PlanAccessoire.hauteurControle)
                .background(armee ? p.accent : p.surfaceDeep, in: Capsule())
                .contentShape(Capsule())
                .animationMouvement(.fonduCourt, value: armee)
        }
        .buttonStyle(StylePressionTuile())
        .frame(minWidth: 92)
        .accessibilityLabel(Text(verbatim: libelle))
        .accessibilityHint(Text(verbatim: confirmer ? (armee ? L("Touchez encore pour confirmer.") : L("Demande une confirmation.")) : ""))
    }
}

// MARK: - La tuile vivante

struct TuileAccessoireVive: View {
    let c: ContexteMaison
    /// L'élément PROJETÉ.
    let element: ElementRiche
    let emplacement: PlanMaison.Emplacement
    let taille: CGSize
    @State private var seance: SeanceAccessoire

    init(c: ContexteMaison, element: ElementRiche, emplacement: PlanMaison.Emplacement, taille: CGSize) {
        self.c = c
        self.element = element
        self.emplacement = emplacement
        self.taille = taille
        _seance = State(initialValue: SeanceAccessoire(id: element.id, entite: element.entite, envoyeur: c.envoyeur))
    }

    var body: some View {
        let actions: ActionsAccessoire? = emplacement.geste ? ActionsAccessoire(
            basculer: { seance.basculer(commande: $0, actif: $1) },
            choisir: { seance.choisir(commande: $0) },
            tirer: { seance.tirer(commande: $0, x: $1, largeur: $2, bornes: $3) },
            relacher: { seance.relacher(commande: $0, courante: $1) },
            action: { seance.toucherAction(commande: $0, confirmer: $1) }) : nil
        let affichage = AffichageTuile(attenuee: c.etat.attenuation(de: element.id), phrase: c.etat.phrasePour(element.id),
                                       armee: seance.confirmation.armee, glisse: seance.glisse)
        TuileStatique(p: c.p, element: element, emplacement: emplacement, taille: taille, affichage: affichage,
                      actionsAccessoire: actions)
            .secousse(c.etat.secousses[element.id] ?? 0)
            .onChange(of: c.epoque, initial: true) { _, e in seance.synchroniser(epoque: e) }
            // Une action armée se désarme toute seule : UN réveil à l'échéance (jamais d'horloge d'images).
            .task(id: seance.confirmation.echeance) {
                guard let e = seance.confirmation.echeance else { return }
                let reste = e.timeIntervalSinceNow
                if reste > 0 { try? await Task.sleep(for: .seconds(reste)) }
                guard !Task.isCancelled else { return }
                seance.expirer()
            }
    }
}
