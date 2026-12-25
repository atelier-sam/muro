import SwiftUI
import MonitorEngine

// MARK: - La fiche d'un plugin, et l'accord : un seul écran
//
// La vraie carte à gauche, ce qu'il pourra faire à droite, en quatre blocs que l'app écrit elle-même (`AccordRegroupe`) ; « à
// vérifier » au-dessus du détail, qui montre tout. Le bouton du bas porte le geste : ce qui est lu est ce qui est accepté.

struct FicheAjoutVue: View {
    @Environment(\.jetonsReglages) private var j
    let ajout: ModeleAjoutPlugin
    let sujet: ModeleAjoutPlugin.Sujet
    let espace: Namespace.ID
    /// Ce qu'il ne fera plus (une mise à jour) : des phrases de `PlanCatalogue`.
    var retirees: [String] = []
    /// Il est retiré de la bibliothèque : la phrase de l'arrêt, et aucun accord possible.
    var arret: String? = nil
    let revenir: () -> Void
    /// `nil` : rien n'est dans le dossier, il n'y a rien à gérer.
    var gerer: (() -> Void)? = nil
    let retirerDuMur: () -> Void

    @State private var forme: Forme?
    @State private var detailOuvert = false
    /// Ce que la personne a changé ici ; `nil` : le droit tel qu'il est.
    @State private var alerteEchec: Bool?
    /// Pour quel contenu la case est cochée : celle d'un autre plugin, ou d'une autre version, ne compte pas.
    @State private var descente: ModeleAjoutPlugin.DescenteAcceptee?
    @State private var echecLien: String?

    var body: some View {
        CadreAjout(retour: L("Tous les plugins"), revenir: revenir) {
            HStack(alignment: .top, spacing: 30) {
                gauche.frame(width: 372)
                ScrollView(.vertical) { droite.padding(.bottom, 12).monteEnArrivant() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } pied: {
            pied
        }
        // D'une fiche à une autre sans repasser par la grille (un lien) : rien de choisi pour l'une ne vaut pour l'autre.
        .onChange(of: sujet.id) { _, _ in
            alerteEchec = nil
            forme = nil
            detailOuvert = false
            echecLien = nil
        }
    }

    private var formes: [Forme] { FormesPlugin.formes(sujet.manifeste) }

    private var gauche: some View {
        VStack(alignment: .leading, spacing: 12) {
            ApercuPluginVue(contenu: .plugin(manifeste: sujet.manifeste, reponse: ajout.reponseMontree, nom: sujet.nom), forme: forme)
                .glisse(id: "apercu:plugin:\(sujet.id)", dans: espace)
                .frame(height: 232)
                .animationMouvement(.carte, value: forme)
            if formes.count > 1 {
                HStack(spacing: 8) {
                    ForEach(formes, id: \.self) { f in
                        PuceReglage(titre: f.libelle, choisie: (forme ?? formes.first) == f) { forme = f }
                    }
                }
                .frame(maxWidth: .infinity)
                .monteEnArrivant()
            }
        }
    }

    private var droite: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                TitreAjout(texte: sujet.nom)
                HStack(spacing: 8) {
                    Text(verbatim: sujet.provenance.parQui).font(TypoReglages.corps).foregroundStyle(j.texte)
                    // Son dépôt, à l'adresse que l'index signé (ou la note de pose) porte.
                    if let source = sujet.provenance.source {
                        BoutonReglage(titre: Self.sourceCourte(source), style: .lien) { ouvrirLaSource(source) }
                            .help(source)
                            .accessibilityLabel(Text(verbatim: L("Voir le code source : \(source)")))
                    }
                }
                if let echecLien { PhraseAmbre(texte: echecLien) }
                HStack(spacing: 6) {
                    if sujet.provenance.verifie { Image(systemName: "checkmark.seal.fill").font(.system(size: 11)).foregroundStyle(j.mousse).accessibilityHidden(true) }
                    Text(verbatim: sujet.provenance.phrase).font(TypoReglages.sous).foregroundStyle(j.muet)
                }
                // Les mots de l'auteur, après son nom et entre guillemets : pas ceux de l'app.
                if let d = sujet.description {
                    Text(verbatim: L("« \(d) »")).font(TypoReglages.corps).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let arret { ProblemeReglage(texte: arret) }
            if let avis = Self.avisDeChangement(sujet) { AvisReglage(titre: L("Ce plugin a changé depuis ton accord"), phrase: avis) }
            if let message = ajout.message { ProblemeReglage(texte: message).apparition(.fondu) }
            ForEach(sujet.alertes, id: \.self) { a in
                Text(verbatim: a).font(TypoReglages.corps).foregroundStyle(j.danger).fixedSize(horizontal: false, vertical: true)
            }
            if !sujet.ajouts.isEmpty { BlocAjouts(lignes: sujet.ajouts) }
            if !retirees.isEmpty { BlocTexte(titre: L("Ce qu'il ne fera plus"), lignes: retirees.map { "− \($0)" }) }
            ForEach(sujet.accord.blocs) { b in bloc(b) }
            // Sous les blocs (l'un d'eux y renvoie : « juste en dessous ») et au-dessus du détail.
            if !sujet.accord.aVerifier.isEmpty { aVerifier }
            passerDevant
            DepliantReglage(titre: sujet.accord.titreDuDetail, ouvert: $detailOuvert) { DetailTechniqueVue(plan: sujet.detail) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Suspendu depuis l'accord : ce qui a changé, une ligne chacun. `nil` : rien n'a changé.
    static func avisDeChangement(_ s: ModeleAjoutPlugin.Sujet) -> String? {
        guard s.detail.etat == .suspendu, !s.detail.changements.isEmpty else { return nil }
        return s.detail.changements.joined(separator: "\n")
    }

    /// Le site d'abord, toujours entier en tête : c'est lui qui dit chez qui l'on va. Une adresse trop longue perd son milieu.
    static func sourceCourte(_ source: String) -> String {
        let s = source.hasPrefix("https://") ? String(source.dropFirst("https://".count)) : source
        guard s.count > 44, let barre = s.firstIndex(of: "/") else { return s }
        return "\(s[...barre])…\(s[barre...].suffix(20))"
    }

    private func ouvrirLaSource(_ source: String) {
        guard let url = URL(string: source), url.scheme == "https" else { return }
        echecLien = nil
        OuvreurRaccourci.systeme.ouvrir(Raccourci(libelle: source, icone: .symbole("link"), action: .adresse(url))) { echecLien = $0 }
    }

    /// Un droit déjà donné se voit et se retire ici : une mise à jour ne le change pas toute seule. Accepté : il change tout de suite ;
    /// sinon, avec l'accord.
    private var passerDevant: some View {
        let choix = Binding(get: { alerteEchec ?? ajout.alerteEchecActuelle }, set: { v in
            if ajout.accordDejaDonne { alerteEchec = nil; Task { await ajout.reglerAlerteEchec(v) } } else { alerteEchec = v }
        })
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: L("Passer devant le mur en cas de panne")).font(TypoReglages.nom).foregroundStyle(j.texte)
                Text(verbatim: sujet.detail.alerteEchec).font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            InterrupteurReglage(estAllume: choix, libelle: L("Passer devant le mur en cas de panne"))
        }
        .padding(.top, 10)
        .overlay(alignment: .top) { Rectangle().fill(j.trait).frame(height: 1) }
    }

    private var aVerifier: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: L("À vérifier")).font(TypoReglages.etiquette).foregroundStyle(j.ambre)
            ForEach(sujet.accord.aVerifier) { a in
                PhraseAmbre(texte: a.phrase)
                if let depart = a.depart {
                    Text(verbatim: depart).font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func bloc(_ b: AccordRegroupe.Bloc) -> some View {
        // Un programme lancé avec les droits de la personne : le seul bloc qui doit freiner.
        let programme = b.genre == .lit && sujet.accord.tourneAvecTesDroits
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: programme ? "terminal" : Self.symbole(b.genre)).font(.system(size: 15))
                .foregroundStyle(programme ? j.ambre : b.genre == .confirme ? j.accent : j.muet).frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: b.titre).font(TypoReglages.nom).foregroundStyle(programme ? j.ambre : j.texte)
                ForEach(Array(b.phrases.enumerated()), id: \.offset) { _, phrase in
                    Text(verbatim: phrase).font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
        .overlay(alignment: .top) { Rectangle().fill(j.trait).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    static func symbole(_ genre: AccordRegroupe.Genre) -> String {
        switch genre {
        case .lit: "eye"
        case .pilote: "hand.raised"
        case .confirme: "lock"
        case .rien: "checkmark.shield"
        }
    }

    @ViewBuilder private var pied: some View {
        if sujet.dejaAccepte && sujet.dejaAuMur {
            PhrasePied(texte: L("Il est déjà sur ton mur."))
            if let gerer { BoutonReglage(titre: L("Gérer"), action: gerer) }
            BoutonReglage(titre: L("Retirer du mur"), action: retirerDuMur)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                // Pourquoi le bouton est gris, à côté de lui : le détail replié ne suffit pas.
                ForEach(sujet.detail.problemes, id: \.self) { PhraseAmbre(texte: $0) }
                if let phrase = sujet.detail.phraseCaseDescente {
                    HStack(spacing: 10) {
                        InterrupteurReglage(estAllume: Binding(get: { descenteAcceptee }, set: { descente = $0 ? sujet.descente : nil }),
                                            libelle: phrase)
                        PhrasePied(texte: phrase)
                    }
                } else if sujet.detail.problemes.isEmpty {
                    // Un programme lancé sur ce Mac n'a droit à aucune phrase rassurante.
                    PhrasePied(texte: sujet.accord.tourneAvecTesDroits ? "" : L("Tu peux le retirer quand tu veux. Tes réglages du mur ne changent pas."))
                }
            }
            if let gerer { BoutonReglage(titre: L("Gérer"), action: gerer) }
            if arret == nil {
                // Pas de raccourci Entrée : un accord se donne en le touchant, pas en finissant une frappe.
                BoutonReglage(titre: ajout.travail == .installation ? L("Installation…") : ajout.titreDuGeste, style: .plein) { continuer() }
                    .disabled(ajout.travail != nil || !sujet.detail.problemes.isEmpty || (sujet.descente != nil && !descenteAcceptee))
            }
        }
    }

    private var descenteAcceptee: Bool { descente != nil && descente == sujet.descente }

    private func continuer() {
        ajout.lireLAccord()
        Task { await ajout.accepter(alerteEchec: alerteEchec, descente: descente) }
    }
}
