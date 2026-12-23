import SwiftUI
import AppKit
import MonitorEngine

// MARK: - Réglages d'un plugin > Raccourcis : composer la rangée de boutons ronds de l'en-tête (R1, D3')
//
// Une seule liste : les boutons de l'en-tête, de gauche à droite (le gestionnaire de secrets d'abord). Pour chacun, le
// pictogramme, le libellé (dit au survol et dans la carte « … »), l'ordre, et où il mène (application, adresse,
// page du Dashboard). Au-dessus, la rangée REELLE, à l'échelle : ce qu'on règle se voit, et l'on voit où elle
// passe sur « … ». Tout passe par `ModeleRaccourcis.partage`, le même que le mur : l'en-tête bouge quand on
// touche ici. Le fichier `raccourcis.json` reste la source, éditable à la main : cet écran n'est qu'une porte
// de plus.
//
// L'ordre se change par des BOUTONS (monter, descendre), pas par glisser-déposer : un glisser ne peut pas
// être prouvé sans une vraie fenêtre sous une vraie souris, et lancer une seconde instance du Dashboard pour
// l'essayer est exclu (le moteur d'alertes tournerait en double). Le geste que les tests savent jouer est
// aussi celui qui marche partout, au clavier compris.
//
// Refonte (PLAN §1.10) : les mêmes gestes avec les primitives de la fenêtre ; les feuilles « une application » et « une adresse »
// prennent les jetons du thème, comme la fenêtre.

struct ReglagesRaccourcisVue: View {
    var modele: ModeleRaccourcis
    var applications: ApplicationsInstallees = .partage

    @State private var ajoutApplication = false
    @State private var ajoutAdresse = false
    @State private var pageAjoutee: PageInterne?
    @Environment(\.jetonsReglages) private var j

    /// Le champ du libellé d'un raccourci ÉCRIT dans le modèle à chaque frappe : le mur, qui lit le même modèle, suit aussitôt.
    static func liaisonLibelle(_ brouillon: Binding<String>, modele: ModeleRaccourcis, id: UUID) -> Binding<String> {
        Binding(get: { brouillon.wrappedValue }, set: { saisie in
            brouillon.wrappedValue = saisie
            modele.renommer(id, libelle: saisie)
        })
    }

    init(modele: ModeleRaccourcis = .partage, applications: ApplicationsInstallees = .partage) {
        self.modele = modele
        self.applications = applications
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let phrase = modele.avertissement { ProblemeReglage(texte: phrase).apparition(.fondu) }
            if let phrase = modele.erreurEcriture { ProblemeReglage(texte: phrase).apparition(.fondu) }
            apercu
            liste
        }
        // Les phrases du modèle (fichier illisible, écriture refusée) et la liste vide arrivent et repartent en fondu, le
        // reste se recale en glissant (audit H5). La porte est sur la colonne, au-dessus des `if`.
        .porte(.reglagesBlocs, value: [modele.avertissement != nil, modele.erreurEcriture != nil, modele.raccourcis.isEmpty])
        .sheet(isPresented: $ajoutApplication) {
            ChoixApplication { proposee in
                modele.ajouter(.application(proposee.nom, bundleID: proposee.bundleID))
                ajoutApplication = false
            } annuler: { ajoutApplication = false }
        }
        .sheet(isPresented: $ajoutAdresse) {
            SaisieAdresse { raccourci in
                modele.ajouter(raccourci)
                ajoutAdresse = false
            } annuler: { ajoutAdresse = false }
        }
    }

    // MARK: L'aperçu : la rangée de l'en-tête

    /// La rangée telle que le mur la dessine, sans réaction au toucher, avec la phrase qui dit combien tiennent.
    private var apercu: some View {
        let repartition = RangeeRaccourcisPlan.repartir(modele.pourAffichage)
        return CarteReglages {
            EtiquetteReglage(titre: L("Dans l'en-tête"))
            RangeeRaccourcis(p: j.palette, raccourcis: modele.pourAffichage, applications: applications)
                .allowsHitTesting(false)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(j.rail, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 18)
            NoteReglage(texte: [RangeeRaccourcisPlan.phrase(repartition), RangeeRaccourcisPlan.phrasePages()]
                            .filter { !$0.isEmpty }.joined(separator: " "), dansCarte: true)
        }
    }

    // MARK: La liste

    private var liste: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Les boutons"), nombre: modele.raccourcis.count)
            if modele.raccourcis.isEmpty {
                NoteReglage(texte: L("Aucun raccourci : l'en-tête n'a pas de bouton rond."), dansCarte: true).apparition(.fondu)
            }
            ForEach(Array(modele.raccourcis.enumerated()), id: \.element.id) { index, raccourci in
                LigneRaccourci(modele: modele, raccourci: raccourci, applications: applications, rang: index + 1,
                               premiere: index == 0,
                               peutMonter: index > 0, peutDescendre: index < modele.raccourcis.count - 1,
                               monter: { modele.deplacer(de: IndexSet(integer: index), vers: index - 1) },
                               descendre: { modele.deplacer(de: IndexSet(integer: index), vers: index + 2) })
            }
            HStack(spacing: 8) {
                BoutonReglage(titre: L("Une application…")) { ajoutApplication = true }.reglage("raccourcis.ajouterApplication")
                BoutonReglage(titre: L("Une adresse…")) { ajoutAdresse = true }.reglage("raccourcis.ajouterAdresse")
                MenuReglage(options: [(id: PageInterne?.none, titre: L("Une page de l'app"))]
                                + PageInterne.allCases.map { (id: PageInterne?.some($0), titre: $0.libelle) },
                            choix: Binding(get: { pageAjoutee }, set: { if let p = $0 { modele.ajouter(.page(p)) } }),
                            libelle: L("Ajouter une page de l'app"))
                    .reglage("raccourcis.ajouterPage")
                Spacer()
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            NoteReglage(texte: L("Les raccourcis sont les boutons ronds de l'en-tête du mur. ")
                        + L("Le fichier est ~/Library/Application Support/\(IdentiteProduit.courante.nomCourt)/raccourcis.json."), dansCarte: true)
                .padding(.bottom, 4)
        }
    }
}

// MARK: - Un raccourci

private struct LigneRaccourci: View {
    let modele: ModeleRaccourcis
    let raccourci: Raccourci
    let applications: ApplicationsInstallees
    /// Sa place dans la rangée, à partir de 1.
    let rang: Int
    let premiere: Bool
    let peutMonter: Bool
    let peutDescendre: Bool
    let monter: () -> Void
    let descendre: () -> Void
    @State private var libelle: String
    @State private var choixIcone = false
    @Environment(\.jetonsReglages) private var j

    init(modele: ModeleRaccourcis, raccourci: Raccourci, applications: ApplicationsInstallees, rang: Int, premiere: Bool,
         peutMonter: Bool, peutDescendre: Bool, monter: @escaping () -> Void, descendre: @escaping () -> Void) {
        self.modele = modele
        self.raccourci = raccourci
        self.applications = applications
        self.rang = rang
        self.premiere = premiere
        self.peutMonter = peutMonter
        self.peutDescendre = peutDescendre
        self.monter = monter
        self.descendre = descendre
        _libelle = State(initialValue: raccourci.libelle)
    }

    var body: some View {
        LigneReglage(gabarit: .liste, premiere: premiere) {
            HStack(spacing: 12) {
                Text(verbatim: "\(rang)").font(TypoReglages.valeur).foregroundStyle(j.discret).frame(width: 18)
                Button { choixIcone = true } label: {
                    pictogramme.frame(width: 30, height: 30)
                        .background(j.rail, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain).help(L("Changer le pictogramme"))
                .reglage("raccourcis.pictogramme")
                .accessibilityLabel(Text(verbatim: L("Changer le pictogramme de \(raccourci.libelle)")))
                .popover(isPresented: $choixIcone, arrowEdge: .bottom) {
                    ChoixIcone(raccourci: raccourci, applications: applications) { icone in
                        modele.changerIcone(raccourci.id, icone: icone)
                        choixIcone = false
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    // Chaque frappe s'enregistre (audit des réglages du 30/11) : le libellé ne passait au mur que sur Entrée, et un
                    // clic ailleurs ou la fenêtre fermée le perdait en silence, le champ montrant pourtant le nouveau nom.
                    // `renommer` ignore un libellé vide : effacer pour retaper ne retire jamais le nom du mur.
                    ChampReglage(indication: L("Libellé"),
                                 texte: ReglagesRaccourcisVue.liaisonLibelle($libelle, modele: modele, id: raccourci.id),
                                 largeur: 240)
                        .reglage("raccourcis.libelle")
                    Text(verbatim: precision).font(TypoReglages.sous).foregroundStyle(estIntrouvable ? j.ambre : j.muet)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        } droite: {
            HStack(spacing: 6) {
                FlecheReglage(glyphe: "↑", aide: L("Monter"), action: monter).disabled(!peutMonter).reglage("raccourcis.monter")
                FlecheReglage(glyphe: "↓", aide: L("Descendre"), action: descendre).disabled(!peutDescendre).reglage("raccourcis.descendre")
                BoutonReglage(titre: L("Retirer"), style: .lien) { modele.retirer(raccourci.id) }
                    .help(L("Retirer ce raccourci")).padding(.leading, 6)
                    .reglage("raccourcis.retirer")
            }
        }
        .reglage("raccourcis.bouton")
    }

    private var estIntrouvable: Bool {
        if let id = raccourci.applicationRequise { return !applications.estInstallee(id) }
        return false
    }

    /// Où mène le raccourci, et si l'application manque (le mur la grise).
    private var precision: String {
        if let id = raccourci.applicationRequise, !applications.estInstallee(id) {
            return L("\(id) · application introuvable sur ce Mac")
        }
        return raccourci.action.description
    }

    @ViewBuilder private var pictogramme: some View {
        switch raccourci.icone {
        case .app(let id):
            if let image = applications.icone(id) {
                Image(nsImage: image).resizable().scaledToFit().padding(3)
            } else {
                Image(systemName: "questionmark.app.dashed").font(.system(size: 16)).foregroundStyle(j.muet)
            }
        case .symbole(let nom):
            Image(systemName: nom).font(.system(size: 15)).foregroundStyle(j.texte)
        }
    }
}

// MARK: Le pictogramme

private struct ChoixIcone: View {
    let raccourci: Raccourci
    let applications: ApplicationsInstallees
    let choisir: (Icone) -> Void
    private let colonnes = Array(repeating: GridItem(.fixed(34), spacing: 6), count: 8)
    @Environment(\.jetonsReglages) private var j

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: L("Pictogramme")).font(TypoReglages.titreCarte)
            if let id = raccourci.applicationRequise, let image = applications.icone(id) {
                Button { choisir(.app(id)) } label: {
                    HStack(spacing: 8) {
                        Image(nsImage: image).resizable().scaledToFit().frame(width: 24, height: 24)
                        Text(verbatim: L("L'icône de l'application")).font(TypoReglages.bouton)
                    }
                }
                .buttonStyle(StyleBoutonReglage(style: .doux))
            }
            LazyVGrid(columns: colonnes, spacing: 6) {
                ForEach(CatalogueIcones.symboles, id: \.self) { nom in
                    let choisie = raccourci.icone == .symbole(nom)
                    Button { choisir(.symbole(nom)) } label: {
                        Image(systemName: nom).font(.system(size: 15)).foregroundStyle(j.texte).frame(width: 34, height: 34)
                            .background(choisie ? j.accentDoux : j.rail, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain).help(nom)
                    .accessibilityLabel(Text(verbatim: nom))
                    .accessibilityAddTraits(choisie ? .isSelected : [])
                }
            }
        }
        .padding(16)
        .background(j.carte)
    }
}

// MARK: Feuille « une application »

private struct ChoixApplication: View {
    let choisir: (ApplicationProposee) -> Void
    let annuler: () -> Void
    @State private var toutes: [ApplicationProposee] = []
    @State private var recherche = ""
    @State private var chargee = false
    @Environment(\.jetonsReglages) private var j

    private var affichees: [ApplicationProposee] {
        let net = recherche.trimmingCharacters(in: .whitespaces)
        guard !net.isEmpty else { return toutes }
        return toutes.filter { $0.nom.localizedCaseInsensitiveContains(net) || $0.bundleID.localizedCaseInsensitiveContains(net) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: L("Choisir une application")).font(TypoReglages.titreCarte)
            ChampReglage(indication: L("Chercher"), texte: $recherche)
            ScrollView {
                CarteReglages {
                    LignesReglage(elements: affichees) { app, premiere, _ in
                        Button { choisir(app) } label: {
                            LigneReglage(gabarit: .liste, premiere: premiere) {
                                HStack(spacing: 10) {
                                    if let image = ApplicationsInstallees.partage.icone(app.bundleID) {
                                        Image(nsImage: image).resizable().scaledToFit().frame(width: 24, height: 24)
                                    }
                                    NomSousReglage(nom: app.nom, sous: app.bundleID)
                                }
                            } droite: { EmptyView() }
                        }
                        .buttonStyle(.plain)
                    }
                    if chargee && affichees.isEmpty { NoteReglage(texte: L("Aucune application."), dansCarte: true) }
                }
            }
            HStack { Spacer(); BoutonReglage(titre: L("Annuler"), action: annuler).keyboardShortcut(.cancelAction) }
        }
        .padding(22).frame(width: 480, height: 460)
        .background(j.fond)
        .task {
            // Lecture des dossiers d'applications hors du fil principal, une fois à l'ouverture.
            toutes = await Task.detached { ApplicationsInstallees.lister() }.value
            chargee = true
        }
    }
}

// MARK: Feuille « une adresse »

private struct SaisieAdresse: View {
    let ajouter: (Raccourci) -> Void
    let annuler: () -> Void
    @State private var libelle = ""
    @State private var adresse = ""
    @Environment(\.jetonsReglages) private var j

    private var verdict: Result<ActionRaccourci, ErreurActionRaccourci>? {
        adresse.trimmingCharacters(in: .whitespaces).isEmpty ? nil : ActionRaccourci.depuisAdresse(adresse)
    }

    private var peutAjouter: Bool { if case .success? = verdict { true } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: L("Ajouter une adresse")).font(TypoReglages.titreCarte)
            ChampEtiquete(libelle: L("Libellé")) { ChampReglage(indication: L("Libellé"), texte: $libelle) }
            ChampEtiquete(libelle: L("Adresse")) { ChampReglage(indication: L("https://… ou monapp://…"), texte: $adresse, chasseFixe: true) }
            switch verdict {
            case .failure(let erreur)?:
                ProblemeReglage(texte: erreur.phrase)
            case .success(let action)?:
                NoteReglage(texte: L("Ouvrira : \(action.description)"))
            case nil:
                NoteReglage(texte: L("Un site, ou l'adresse d'une application (monapp://…). Une adresse de fichier est refusée."))
            }
            HStack(spacing: 8) {
                Spacer()
                BoutonReglage(titre: L("Annuler"), action: annuler).keyboardShortcut(.cancelAction)
                BoutonReglage(titre: L("Ajouter"), style: .plein) { valider() }
                    .keyboardShortcut(.defaultAction).disabled(!peutAjouter)
            }
        }
        .padding(22).frame(width: 440)
        .background(j.fond)
    }

    private func valider() {
        guard case .success(let action)? = verdict else { return }
        let net = libelle.trimmingCharacters(in: .whitespacesAndNewlines)
        let nom = net.isEmpty ? Self.nomParDefaut(action) : net
        let icone: Icone
        if case .app(let id) = action { icone = .app(id) } else { icone = .symbole("link") }
        ajouter(Raccourci(libelle: nom, icone: icone, action: action))
    }

    /// Un libellé quand la personne n'en a pas écrit : le site, ou le nom de l'application.
    private static func nomParDefaut(_ action: ActionRaccourci) -> String {
        if case .adresse(let url) = action { return url.host ?? url.scheme ?? url.absoluteString }
        return action.description
    }
}
