import SwiftUI
import MonitorEngine

// MARK: - Réglages > Aide : signaler un problème, poser une question, écrire pour sa licence
//
// Ce qui part avec le message est montré EN ENTIER, tel qu'il partira (`ContexteProbleme.lignes`). La carte de gauche ne
// grandit pas avec le texte saisi : le champ défile.

struct ReglagesAideVue: View {
    @Environment(\.jetonsReglages) private var j
    @State private var modele: ModeleAide
    private let plugins: ModelePlugins

    init(modele: ModeleAide, plugins: ModelePlugins) {
        _modele = State(initialValue: modele)
        self.plugins = plugins
    }

    var body: some View {
        PageReglages(titre: SectionReglages.aide.titre, sousTitre: SectionReglages.aide.resume) {
            DeuxColonnes(part: 1.12, ecart: 18) {
                signaler
                VStack(spacing: 18) {
                    avecLesAutres
                    if modele.vendu { licence }
                }
            }
        }
        .porte(.reglagesBlocs, value: [modele.retourRapport != nil, modele.retourLicence != nil])
        // Les plugins sont découverts après l'ouverture de la fenêtre, et les pannes changent entre deux visites.
        .onAppear { modele.relever(plugins.groupes) }
        .onChange(of: plugins.entrees) { modele.relever(plugins.groupes) }
    }

    // MARK: Signaler

    private var signaler: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Signaler un problème"))
            champ
            Rectangle().fill(j.trait).frame(height: 1)
            rapport
            Rectangle().fill(j.trait).frame(height: 1)
            boutons
        }
    }

    private var champ: some View {
        TextEditor(text: $modele.message)
            .font(TypoReglages.corps).foregroundStyle(j.texte)
            .scrollContentBackground(.hidden)
            // TextEditor a son propre retrait : ces 7 points le complètent jusqu'aux 12 de la planche.
            .padding(.horizontal, 7).padding(.vertical, 10)
            .overlay(alignment: .topLeading) {
                if modele.message.isEmpty {
                    Text(L("Ce que tu faisais, et ce que tu as vu."))
                        .font(TypoReglages.corps).foregroundStyle(j.muet)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 104)
            .background(j.rail, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(EdgeInsets(top: 2, leading: 18, bottom: 14, trailing: 18))
            .accessibilityLabel(L("Signaler un problème"))
            .reglage("aide.message")
    }

    private var rapport: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Ce qui part avec ton message")).font(TypoReglages.nom).foregroundStyle(j.texte)
                .padding(.bottom, 6)
            Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 5) {
                ForEach(modele.contexte.lignes(produit: modele.nomProduit), id: \.nom) { ligne in
                    GridRow {
                        Text(verbatim: ligne.nom).foregroundStyle(j.discret)
                            .frame(width: 74, alignment: .leading)
                        Text(verbatim: ligne.valeur).foregroundStyle(j.texte)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(Typo.inter(12, chiffresAlignes: true))
            Text(L("Aucun nom, aucune adresse, aucun rendez-vous."))
                .font(Typo.inter(12)).foregroundStyle(j.muet).padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 12, leading: 18, bottom: 14, trailing: 18))
    }

    private var boutons: some View {
        HStack(spacing: 8) {
            if let retour = modele.retourRapport {
                Text(verbatim: retour).font(TypoReglages.sous).foregroundStyle(j.muet)
                    .fixedSize(horizontal: false, vertical: true).apparition(.fondu)
            }
            Spacer(minLength: 0)
            BoutonReglage(titre: L("Copier")) { modele.copier() }.reglage("aide.copier")
            BoutonReglage(titre: L("Écrire un e-mail"), style: .plein) { modele.ecrire() }.reglage("aide.ecrire")
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
    }

    // MARK: Avec les autres, et la licence

    private var avecLesAutres: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Avec les autres"))
            lien(L("Poser une question"), L("En public, sur GitHub."), L("Ouvrir"), modele.produit.question,
                 premiere: true).reglage("aide.question")
            lien(L("Proposer une idée"), L("Vote aussi pour celles des autres."), L("Ouvrir"), modele.produit.idee)
                .reglage("aide.idee")
            lien(L("Créer un plugin"), L("Le guide, avec un exemple qui marche."), L("Lire"), modele.produit.guide)
                .reglage("aide.guide")
        }
    }

    private var licence: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Achat, clé, remboursement"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("M'écrire"), sous: modele.retourLicence ?? L("Je réponds moi-même."))
            } droite: {
                BoutonReglage(titre: L("Écrire")) { modele.ecrireLicence() }.reglage("aide.licence")
            }
        }
    }

    private func lien(_ nom: String, _ sous: String, _ bouton: String, _ url: URL, premiere: Bool = false) -> some View {
        LigneReglage(premiere: premiere) {
            NomSousReglage(nom: nom, sous: sous)
        } droite: {
            BoutonReglage(titre: bouton) { modele.ouvrir(url) }
        }
    }
}

/// Deux colonnes aux largeurs `part` : 1, alignées en haut (la grille `1.12fr 1fr` de la planche).
private struct DeuxColonnes: Layout {
    let part: CGFloat
    let ecart: CGFloat

    private func largeurs(_ totale: CGFloat) -> [CGFloat] {
        let libre = max(0, totale - ecart)
        let gauche = libre * part / (part + 1)
        return [gauche, libre - gauche]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let totale = proposal.replacingUnspecifiedDimensions().width
        let hauteurs = zip(subviews, largeurs(totale)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        return CGSize(width: totale, height: hauteurs.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (vue, largeur) in zip(subviews, largeurs(bounds.width)) {
            vue.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: largeur, height: nil))
            x += largeur + ecart
        }
    }
}
