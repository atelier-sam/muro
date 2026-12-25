import SwiftUI
import AppKit
import MonitorEngine

// MARK: - La fenêtre de l'accueil (#72, A6) : une étape à la fois
//
// Maquette v2 (« Au premier lancement, le Mac propose ») : un numéro (« 1 sur 3 »), une question en Playfair italique, ce
// que la carte montrera, ce qu'elle DEMANDE (la phrase d'A4, une seule source), puis deux réponses : le geste plein (« Afficher
// la musique ») et celui qui remet à plus tard, en lien. Une étape qui en remplace une autre arrive par une remontée en fondu
// (aucun élément n'est partagé d'une étape à l'autre). Couleurs et polices du thème en service (`jetonsReglages`), comme les
// Réglages : la fenêtre vit sur l'écran du Mac, pas sur le mur.
//
// Cette vue ne décide rien : elle dessine `ModeleAccueil` et lui passe les gestes.

struct AccueilVue: View {
    @Bindable var modele: ModeleAccueil
    @Environment(\.jetonsReglages) private var j
    /// Le texte du champ ville (la recherche en suit chaque frappe, comme Réglages › Météo).
    @State private var ville: String

    /// La hauteur MESURÉE de chaque étape (par sa clé) : la fenêtre prend celle de l'étape montrée (L5).
    @State private var hauteurs: [String: CGFloat] = [:]
    /// La hauteur totale voulue (étape + marges), dite à la fenêtre (`FenetreAccueil.ajusterHauteur`). Nil : captures.
    var surHauteur: ((CGFloat) -> Void)?

    /// `villeInitiale` : le champ déjà rempli (captures) ; vide à l'ouverture.
    init(modele: ModeleAccueil, villeInitiale: String = "", surHauteur: ((CGFloat) -> Void)? = nil) {
        self.modele = modele
        self.surHauteur = surHauteur
        _ville = State(initialValue: villeInitiale)
    }

    /// La taille la plus grande du contenu : toutes les suggestions de ville tiennent sans défiler (six dans 540 pt, 34 pt pour
    /// chacune de plus). Une étape plus courte prend SA hauteur (L5, revue AVAL #72 : une grande bande vide sous les étapes
    /// courtes), jamais plus que celle-ci.
    static let taille = CGSize(width: 620, height: 540 + 34 * CGFloat(max(0, ProduitDashboard.meteo.geocodage.nombre - 6)))
    /// Les marges autour de l'étape (haut, bas) : la hauteur de la fenêtre = celle de l'étape + celles-ci.
    static let margeHaut: CGFloat = 48, margeBas: CGFloat = 34

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                let c = cle
                etape
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    // Sa hauteur NATURELLE : les boutons suivent le contenu, jamais poussés au bas d'une fenêtre fixe.
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in hauteurs[c] = h }
                    // Chaque étape (et chaque état d'une étape) est UNE vue qui arrive et une qui repart.
                    .id(c)
                    .apparition(.remontee())
                    // L'erreur d'écriture du mur, dite par le gabarit de l'étape montrée (R4).
                    .environment(\.erreurAccueil, modele.erreurEcriture)
            }
            .padding(.horizontal, 44).padding(.top, Self.margeHaut).padding(.bottom, Self.margeBas)
            Spacer(minLength: 0)
        }
        // AU PLUS la largeur voulue (R7, re-revue Codex #72) : sur un écran plus étroit que la fenêtre, le placement la réduit et le
        // texte se replie au lieu d'être rogné ; jamais une largeur fixe plus grande que la fenêtre.
        .frame(maxWidth: Self.taille.width)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(FondReglages())
        .onChange(of: ville) { _, nouveau in modele.recherche.saisir(nouveau) }
        // La fenêtre suit la hauteur de l'étape MONTRÉE (celle qui part ne compte plus) : une seule mise à jour par étape.
        .onChange(of: hauteurs[cle], initial: true) { _, h in
            guard let h else { return }
            surHauteur?(PlanAccueil.hauteurFenetre(etape: h))
        }
    }

    /// L'identité de ce qui est montré : une étape, ou un état de l'étape.
    private var cle: String {
        switch modele.etape {
        case .musique: modele.demandeLesParoles ? "musique.paroles" : "musique"
        case .meteo:
            switch modele.meteo {
            case .choix: "meteo"
            case .position: "meteo.position"
            case .ville: "meteo.ville"
            }
        case .rendezVous:
            switch modele.rendezVous {
            case .choix: "rdv"
            case .demande: "rdv.demande"
            case .refuse: "rdv.refuse"
            }
        case .fin: "fin"
        }
    }

    @ViewBuilder private var etape: some View {
        switch modele.etape {
        case .musique:
            if modele.demandeLesParoles { paroles } else { musique }
        case .meteo:
            switch modele.meteo {
            case .choix, .position: meteo
            case .ville(let raison): ville(raison: raison)
            }
        case .rendezVous:
            switch modele.rendezVous {
            case .choix, .demande: rendezVous
            case .refuse(let acces): refus(acces)
            }
        case .fin: fin
        }
    }

    // MARK: Les étapes

    private var musique: some View {
        Gabarit(numero: modele.numero, titre: L("Ce qui joue sur ce Mac, en grand sur le mur"), prix: modele.prix,
                refus: modele.phraseRefus) {
            // Pas « Rien à autoriser » (M16) : Spotify se lit par Apple Events et son son se capte, deux invites de macOS.
            phrase(L("Spotify, Musique, une vidéo dans le navigateur : "), gras: L("la pochette et le titre s'affichent dès qu'un son joue"),
                   ". " + PlanAccueil.phraseAutorisationsMusique)
        } boutons: {
            BoutonAccueil(titre: L("Afficher la musique"), plein: true) { modele.musique(true) }
            BoutonAccueil(titre: L("Pas besoin")) { modele.musique(false) }
        }
    }

    /// Dans un produit qui demande avant de chercher des paroles : la même question que sur la page Musique.
    private var paroles: some View {
        Gabarit(numero: modele.numero, titre: QuestionParoles.titre, prix: nil, refus: nil) {
            Text(verbatim: QuestionParoles.explication).font(Typo.inter(15)).foregroundStyle(j.muet)
                .fixedSize(horizontal: false, vertical: true)
        } boutons: {
            BoutonAccueil(titre: QuestionParoles.oui, plein: true) { modele.paroles(true) }
            BoutonAccueil(titre: QuestionParoles.non) { modele.paroles(false) }
        }
    }

    private var meteo: some View {
        let enCours = modele.meteo == .position
        return Gabarit(numero: modele.numero, titre: L("La météo de là où tu es"), prix: modele.prix, refus: modele.phraseRefus) {
            phrase(L("Le Mac connaît sa position à peu près, par le Wi-Fi. "), gras: L("macOS va te demander la permission"),
                   L(" ; une seule lecture, pas de suivi."))
            if enCours { attente(L("Je demande la position du Mac… Si macOS affiche sa demande, réponds-y.")) }
        } boutons: {
            BoutonAccueil(titre: L("Utiliser la position du Mac"), plein: true) { Task { await modele.utiliserPosition() } }
                .disabled(enCours)
            BoutonAccueil(titre: L("Taper une ville")) { modele.taperUneVille() }
                .disabled(enCours)
        }
    }

    private func ville(raison: String?) -> some View {
        let r = modele.recherche
        let lieuDEntree = r.ligneDEntree.flatMap { r.lieux.indices.contains($0) ? r.lieux[$0].lieu : nil }
        return Gabarit(numero: modele.numero, titre: L("Quelle ville ?"), prix: nil, refus: modele.phraseRefus,
                       defaut: false) {
            if let raison {
                Text(verbatim: L("Sans la position, une ville suffit.")).font(Typo.inter(15)).foregroundStyle(j.muet)
                ProblemeReglage(texte: raison)
            }
            ChampReglage(indication: L("Le nom d'une ville"), texte: $ville) {
                if case .choisi(let lieu) = r.touche(.entree) { modele.choisirLieu(lieu) }
            }
            // ↑ ↓ et Échap ne concernent la liste que lorsqu'elle est là : sinon la touche reste au champ.
            .onKeyPress(.downArrow) { toucher(.bas) ? .handled : .ignored }
            .onKeyPress(.upArrow) { toucher(.haut) ? .handled : .ignored }
            .onKeyPress(.escape) { toucher(.echap) ? .handled : .ignored }
            VStack(spacing: 2) {
                ForEach(Array(r.lieux.enumerated()), id: \.element.id) { i, trouve in
                    LigneLieu(nom: trouve.lieu.nom, precision: trouve.precision, designee: i == r.designee) {
                        modele.choisirLieu(trouve.lieu)
                    }
                }
            }
            if let p = r.phrase {
                if r.phraseEstUnEchec { ProblemeReglage(texte: p) } else { NoteReglage(texte: p) }
            }
        } boutons: {
            BoutonAccueil(titre: L("Valider"), plein: true) { if let lieuDEntree { modele.choisirLieu(lieuDEntree) } }
                .disabled(lieuDEntree == nil)
            BoutonAccueil(titre: L("Pas de météo")) { ville = ""; modele.pasDeMeteo() }
        }
    }

    private var rendezVous: some View {
        let enCours = modele.rendezVous == .demande
        return Gabarit(numero: modele.numero, titre: L("Tes prochains rendez-vous"), prix: modele.prix, refus: modele.phraseRefus) {
            phrase(L("Ceux de l'app Calendrier : "), gras: L("Google, iCloud ou Exchange, tout ce que ce Mac connaît déjà"),
                   L(". macOS va te demander la permission ; rien n'est modifié, je lis seulement."))
            if enCours { attente(L("J'attends la réponse de macOS…")) }
        } boutons: {
            BoutonAccueil(titre: L("Montrer mes rendez-vous"), plein: true) { Task { await modele.montrerLesRendezVous() } }
                .disabled(enCours)
            BoutonAccueil(titre: L("Plus tard")) { modele.rendezVousPlusTard() }
                .disabled(enCours)
        }
    }

    private func refus(_ acces: AccesCalendrier) -> some View {
        let restreint = acces == .restreint
        return Gabarit(numero: modele.numero, titre: L("Pas d'accès au calendrier"), prix: nil, refus: nil) {
            Text(verbatim: restreint
                 ? L("L'accès au calendrier est bloqué sur ce Mac (un profil de gestion ou le contrôle parental).")
                 : L("macOS n'a pas donné l'accès. Tu pourras l'autoriser dans Réglages Système › Confidentialité et sécurité › Calendriers."))
                .font(Typo.inter(15)).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: L("La carte des rendez-vous attend dans le bac, pour plus tard."))
                .font(Typo.inter(15, graisse: .medium)).foregroundStyle(j.texte).fixedSize(horizontal: false, vertical: true)
        } boutons: {
            BoutonAccueil(titre: L("Continuer"), plein: true) { modele.continuer() }
            if !restreint {
                BoutonAccueil(titre: L("Ouvrir Confidentialité")) { NSWorkspace.shared.open(PlanCalendrierMac.adresseConfidentialite) }
            }
        }
    }

    private var fin: some View {
        Gabarit(numero: nil, titre: L("Ton mur est prêt"), prix: nil, refus: modele.phraseRefus) {
            VStack(spacing: 0) {
                ForEach(Array(modele.recapitulatif.enumerated()), id: \.offset) { _, l in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(verbatim: l.titre).font(Typo.inter(15, graisse: .medium)).foregroundStyle(j.texte)
                        Spacer(minLength: 12)
                        Text(verbatim: l.ou).font(Typo.inter(15)).foregroundStyle(j.muet)
                    }
                    .padding(.vertical, 11)
                    .overlay(alignment: .bottom) { Rectangle().fill(j.muet.opacity(0.18)).frame(height: 1) }
                }
            }
            Text(verbatim: L("Tu peux tout déplacer et agrandir directement sur le mur."))
                .font(Typo.inter(15)).foregroundStyle(j.muet).padding(.top, 6)
        } boutons: {
            BoutonAccueil(titre: L("Arranger le mur"), plein: true) { modele.arranger() }
            BoutonAccueil(titre: L("C'est bien comme ça")) { modele.terminer() }
        }
    }

    // MARK: Pièces

    /// Une phrase dont une partie compte plus (ce qui rassure ou ce qui va se passer), en encre pleine.
    private func phrase(_ avant: String, gras: String, _ apres: String) -> some View {
        Text("\(Text(verbatim: avant))\(Text(verbatim: gras).font(Typo.inter(15, graisse: .semibold)).foregroundStyle(j.texte))\(Text(verbatim: apres))")
            .font(Typo.inter(15)).foregroundStyle(j.muet).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Une demande au système en cours : l'arc qui tourne et ce qu'on attend.
    private func attente(_ texte: String) -> some View {
        HStack(spacing: 10) {
            IndicateurQuiTourne(couleur: j.accent, diametre: 14)
            Text(verbatim: texte).font(Typo.inter(14)).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    @discardableResult
    private func toucher(_ t: SuggestionsLieu.Touche) -> Bool {
        switch modele.recherche.touche(t) {
        case .ignore: return false
        case .gere: return true
        case .choisi(let lieu): modele.choisirLieu(lieu); return true
        }
    }
}

/// L'erreur d'écriture du mur, posée par `AccueilVue` pour le gabarit de l'étape montrée (R4).
private struct CleErreurAccueil: EnvironmentKey { static let defaultValue: String? = nil }
private extension EnvironmentValues {
    var erreurAccueil: String? {
        get { self[CleErreurAccueil.self] }
        set { self[CleErreurAccueil.self] = newValue }
    }
}

/// Le gabarit d'une étape : numéro, question, contenu, ce que ça demande, et les réponses en bas.
private struct Gabarit<Contenu: View, Boutons: View>: View {
    @Environment(\.jetonsReglages) private var j
    @Environment(\.erreurAccueil) private var erreurAccueil
    let numero: String?
    let titre: String
    let prix: String?
    /// La phrase d'une carte acceptée qui n'a pas trouvé de place à l'étape d'avant.
    let refus: String?
    /// Le bouton plein répond à Entrée ; pas sur l'étape du champ ville (Entrée y choisit la ligne désignée).
    var defaut = true
    @ViewBuilder let contenu: Contenu
    @ViewBuilder let boutons: Boutons

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let numero {
                Text(verbatim: numero).font(Typo.inter(13, graisse: .medium)).foregroundStyle(j.muet)
            }
            Text(verbatim: titre).font(Typo.playfairItalique(30, graisse: .semibold)).foregroundStyle(j.texte)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 2)
            if let refus { ProblemeReglage(texte: refus) }
            contenu
            if let prix {
                // Ce que la carte demande pour vivre : la phrase de sa déclaration (A4), jamais une promesse de donnée.
                HStack(spacing: 6) {
                    Text(verbatim: L("Ce qu'il faut :")).foregroundStyle(j.muet)
                    Text(verbatim: prix).foregroundStyle(j.texte)
                }
                .font(Typo.inter(13, graisse: .medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(j.carte))
                .padding(.top, 2)
            }
            // L'écriture du mur a échoué (M5 à la fin, R4 au bouton rouge et à ⌘W) : dite à l'étape où l'on est, l'accueil reste
            // ouvert.
            if let erreurAccueil { ProblemeReglage(texte: erreurAccueil) }
            // Ancrés sous le contenu (L5) : la fenêtre prend la hauteur de l'étape, aucun ressort ne les pousse plus bas.
            HStack(spacing: 20) { boutons }
                .environment(\.boutonParDefaut, defaut)
                .padding(.top, 14)
        }
    }
}

private struct CleBoutonParDefaut: EnvironmentKey { static let defaultValue = true }
private extension EnvironmentValues {
    var boutonParDefaut: Bool {
        get { self[CleBoutonParDefaut.self] }
        set { self[CleBoutonParDefaut.self] = newValue }
    }
}

/// Une réponse : PLEINE (le geste qui dit oui, terracotta, répond à Entrée) ou en LIEN (ce qui remet à plus tard). Plus grande
/// que le bouton des Réglages : c'est la seule chose à faire dans la fenêtre.
private struct BoutonAccueil: View {
    @Environment(\.jetonsReglages) private var j
    @Environment(\.isEnabled) private var actif
    @Environment(\.boutonParDefaut) private var parDefaut
    let titre: String
    var plein = false
    let action: () -> Void

    var body: some View {
        let bouton = Button(action: action) {
            Text(verbatim: titre)
                .font(Typo.inter(plein ? 15 : 14.5, graisse: plein ? .semibold : .medium))
                .foregroundStyle(plein ? j.surAccent : j.muet)
                .underline(!plein, color: j.muet.opacity(0.5))
                .lineLimit(1).fixedSize()
                .padding(.horizontal, plein ? 22 : 2)
                .frame(minHeight: 42)
                .background { if plein { Capsule().fill(j.accent) } }
                .contentShape(Capsule())
                .opacity(actif ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        if plein && parDefaut { bouton.keyboardShortcut(.defaultAction) } else { bouton }
    }
}

/// Une ville proposée : son nom, sa précision (département, pays) ; la ligne désignée au clavier porte le fond de la carte.
private struct LigneLieu: View {
    @Environment(\.jetonsReglages) private var j
    let nom: String
    let precision: String
    let designee: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: nom).font(Typo.inter(14.5, graisse: .medium)).foregroundStyle(j.texte)
                Text(verbatim: precision).font(Typo.inter(13)).foregroundStyle(j.muet).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(designee ? j.carte : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
