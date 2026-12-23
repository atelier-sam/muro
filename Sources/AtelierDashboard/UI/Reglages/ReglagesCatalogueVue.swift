import SwiftUI
import MonitorEngine

// MARK: - Réglages › Plugins › Catalogue (V5, PLAN §5, décision 8)
//
// La galerie des plugins PUBLIÉS : une liste, une fiche (ce qu'il pourra faire, en mots), et les gestes « Installer » /
// « Mettre à jour ». Mêmes primitives que la page Plugins (D-R1 à D-R7) : aucune typographie, aucune teinte nouvelle ; le
// rouge de ce qui s'ajoute est le `danger` du thème, rendu lisible (`JetonsReglages.danger`).
//
// Ce que la vue dessine vient de `PlanCatalogue` (pur, testé) ; ce qu'elle fait passe par `ModeleCatalogue`. Rien ne s'installe
// sans un geste, et un plugin installé attend l'accord de SA fiche (l'approbation existante) : la galerie y mène.

struct ReglagesCatalogueVue: View {
    @Bindable var navigation: NavigationReglages
    var modele: ModeleCatalogue
    let retour: () -> Void
    /// Les captures posent l'état sans lire (`ModeleCatalogue.poser`) : false.
    var lireALOuverture = true
    /// La fiche choisie ; nil : la première de la liste.
    @State private var choisi: String?
    /// La mise à jour dont la confirmation simple est demandée (« Confirmer » / « Annuler »).
    @State private var aConfirmer: String?
    @Environment(\.jetonsReglages) private var j

    init(navigation: NavigationReglages, modele: ModeleCatalogue, retour: @escaping () -> Void, lireALOuverture: Bool = true,
         choisi: String? = nil, aConfirmer: String? = nil) {
        self.navigation = navigation; self.modele = modele; self.retour = retour; self.lireALOuverture = lireALOuverture
        _choisi = State(initialValue: choisi)
        _aConfirmer = State(initialValue: aConfirmer)
    }

    static let sousTitre = L("Les plugins publiés et signés. Rien ne s'installe sans ton geste, rien ne tourne sans ton accord.")

    var body: some View {
        let plan = modele.plan
        PageReglages(titre: SousPageReglages.catalogue.titre, sousTitre: Self.sousTitre, defile: false) {
            BoutonReglage(titre: L("Retour aux plugins"), style: .discret, action: retour)
                .reglage("catalogue.retour")
        } contenu: {
            Group {
                if plan.etat == .liste, !plan.lignes.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        if let phrase = plan.phrase { ProblemeReglage(texte: phrase).apparition(.fondu) }
                        HStack(alignment: .top, spacing: 18) {
                            DefilementReglages(ancre: nil) { liste(plan) }
                            ScrollView(.vertical) { fiche(plan) }.frame(width: 330)
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                } else {
                    vide(plan)
                }
            }
            .porte(.reglagesBlocs, value: plan.etat)
        }
        .task { if lireALOuverture { await modele.lire(.ouverture) } }
    }

    // MARK: Sans liste

    private func vide(_ plan: PlanCatalogue) -> some View {
        CarteReglages {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: plan.phrase ?? "").font(TypoReglages.nom).foregroundStyle(j.texte)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("catalogue.phrase")
                if plan.etat == .nonPublie {
                    Text(verbatim: L("Quand il le sera, cette page listera les plugins publiés. Chaque liste est vérifiée par sa signature avant d'être montrée, et chaque module par son empreinte avant d'être posé."))
                        .font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: La liste

    private func idChoisi(_ plan: PlanCatalogue) -> String? {
        if let c = choisi, plan.fiches[c] != nil { return c }
        return plan.lignes.first?.id
    }

    private func liste(_ plan: PlanCatalogue) -> some View {
        let id = idChoisi(plan)
        return CarteReglages(etire: true) {
            EtiquetteReglage(titre: L("Publiés"), nombre: plan.lignes.count)
            LignesReglage(elements: plan.lignes, choisi: { $0.id == id }) { l, premiere, apresChoisie in
                Button { choisi = l.id; aConfirmer = nil } label: {
                    LigneReglage(gabarit: .liste, premiere: premiere, choisie: l.id == id, apresChoisie: apresChoisie) {
                        NomSousReglage(nom: l.nom, sous: l.sous, point: l.demandePlus)
                    } droite: {
                        if let d = l.droite { VersionReglage(texte: d, ton: .discret) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: [l.nom, l.sous, l.droite].compactMap { $0 }.joined(separator: ", ")))
                .accessibilityAddTraits(l.id == id ? .isSelected : [])
                .reglage("catalogue.liste")
            }
            Spacer(minLength: 8)
        }
    }

    // MARK: La fiche

    @ViewBuilder private func fiche(_ plan: PlanCatalogue) -> some View {
        if let id = idChoisi(plan), let f = plan.fiche(id) {
            FicheReglage(titre: f.nom, origine: f.origine, version: f.version, legende: L("au catalogue")) {
                if let m = modele.messages[f.id] {
                    if m.reussi {
                        ConfirmationReglage(titre: L("Fait"), phrase: m.phrase) { EmptyView() }.apparition(.fondu)
                    } else {
                        ProblemeReglage(texte: m.phrase).apparition(.fondu)
                    }
                }
                if let etat = f.etat {
                    Text(verbatim: etat).font(TypoReglages.corps).foregroundStyle(j.texte).fixedSize(horizontal: false, vertical: true)
                }
                if !f.ajouts.isEmpty { lignes(L("Ce qui s'ajoute depuis ton accord"), f.ajouts, prefixe: "+ ", couleur: j.danger) }
                if !f.retirees.isEmpty { lignes(L("Ce qu'il ne fera plus"), f.retirees, prefixe: "− ", couleur: j.muet) }
                lignes(L("Ce qu'il pourra faire"), f.capacites, prefixe: "", couleur: j.texte, titreCouleur: j.muet)
                DuoReglage(lignes: f.duo.map { (libelle: $0.libelle, valeur: $0.valeur) })
                if aConfirmer == f.id, case .mettreAJour(confirmationSimple: true)? = f.bouton {
                    Text(verbatim: L("Passer à la version \(f.version) ? Il ne demande rien de plus que ce que tu as accepté."))
                        .font(TypoReglages.corps).foregroundStyle(j.texte).fixedSize(horizontal: false, vertical: true)
                }
            } actions: {
                gestes(f)
            }
            .id(id)
            .porte(.reglagesBlocs, value: [aConfirmer == f.id, modele.messages[f.id] != nil, modele.enCours == f.id])
        }
    }

    @ViewBuilder private func gestes(_ f: PlanCatalogue.Fiche) -> some View {
        let attend = modele.enCours == f.id
        switch f.bouton {
        case .installer?:
            BoutonReglage(titre: attend ? L("Installation…") : L("Installer"), style: .plein) { agir(f.id) }
                .disabled(modele.enCours != nil)
                .reglage("catalogue.installer")
        case .mettreAJour(let simple)?:
            if simple, aConfirmer == f.id {
                BoutonReglage(titre: attend ? L("Mise à jour…") : L("Confirmer"), style: .plein) { agir(f.id) }
                    .disabled(modele.enCours != nil)
                    .reglage("catalogue.confirmer")
                BoutonReglage(titre: L("Annuler")) { aConfirmer = nil }
                    .reglage("catalogue.annuler")
            } else {
                BoutonReglage(titre: attend ? L("Mise à jour…") : L("Mettre à jour"), style: .plein) {
                    if simple { aConfirmer = f.id } else { agir(f.id) }
                }
                .disabled(modele.enCours != nil)
                .reglage("catalogue.mettreAJour")
            }
        case nil:
            EmptyView()
        }
    }

    private func agir(_ id: String) {
        Task {
            aConfirmer = nil
            // Un plugin posé attend l'accord de SA fiche : on y va, comme pour un plugin déposé à la main.
            if let aOuvrir = await modele.agir(id) {
                navigation.fiche = "plugin:\(aOuvrir)"
                navigation.sousPage = nil
            }
        }
    }

    private func lignes(_ titre: String, _ lignes: [String], prefixe: String, couleur: Color, titreCouleur: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: titre).font(TypoReglages.etiquette).foregroundStyle(titreCouleur ?? couleur)
            ForEach(Array(lignes.enumerated()), id: \.offset) { _, l in
                Text(verbatim: prefixe + l).font(TypoReglages.corps).foregroundStyle(couleur).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
