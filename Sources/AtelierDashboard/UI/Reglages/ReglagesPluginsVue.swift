import SwiftUI
import AppKit
import MonitorEngine

// MARK: - Réglages > Plugins : UNE liste, UNE fiche (PLAN §1.10, D-R5 à D-R9)
//
// Un plugin est du CODE TIERS que le Dashboard lance ou dont il lit les données. Cet écran est la seule porte :
//
//  - un plugin jamais approuvé n'est ni lancé ni lu, pas même pour essayer ;
//  - l'accord porte sur ce que la personne VOIT dans la fiche (`PlanApprobationPlugin`) : le programme, ses arguments, les
//    fichiers empreints, les actions qu'il pourra demander d'ouvrir. Si le plugin change pendant qu'elle lit, rien n'est
//    approuvé (`ModelePlugins.approuver` compare les empreintes) ;
//  - une modification du manifeste ou d'un fichier empreint SUSPEND le plugin : il revient dans « À régler », avec la liste de
//    ce qui a changé, et ne tourne plus tant que la personne n'a pas dit oui.
//
// La liste (trois groupes) et la fiche viennent de `PlanPlugins` ; les unités livrées passent par la MÊME fiche que les plugins
// du dossier. Les réglages d'un plugin (Musique, Services, Cookies, la caisse, les exemplaires…) sont des pages ouvertes depuis
// sa fiche (`PagesDesUnitesVue`), pas des entrées du rail.

struct ReglagesPluginsVue: View {
    @Bindable var navigation: NavigationReglages
    let plan: PlanPlugins
    var modele: ModelePlugins
    @Bindable var settings: SettingsStore
    var sources: SourcesReglages = .reelles
    /// Pour les captures : l'instant dont la fraîcheur est jugée.
    var maintenant: Date = Date()
    /// Les formulaires d'exemplaire ouverts : l'état d'écran vit ici (et un test le pilote en le passant).
    @State private var formulaires: FormulairesExemplaire
    /// L'espace des lignes de la liste : une ligne qui change de groupe y glisse.
    @Namespace private var espaceLignes
    @Environment(\.jetonsReglages) private var j

    init(navigation: NavigationReglages, plan: PlanPlugins, modele: ModelePlugins, settings: SettingsStore,
         sources: SourcesReglages = .reelles, maintenant: Date = Date(),
         formulaires: FormulairesExemplaire = FormulairesExemplaire()) {
        self.navigation = navigation; self.plan = plan; self.modele = modele; self.settings = settings
        self.sources = sources; self.maintenant = maintenant
        _formulaires = State(initialValue: formulaires)
    }

    var body: some View {
        Group {
            if let page = navigation.sousPage, page == .catalogue {
                ReglagesCatalogueVue(navigation: navigation, modele: sources.catalogue ?? .partage,
                                     retour: { retour(depuis: page) })
                    .id(page.id)
            } else if let page = navigation.sousPage {
                PagesDesUnitesVue(page: page, retour: { retour(depuis: page) }, settings: settings,
                                  modele: modele, sources: sources, formulaires: formulaires, maintenant: maintenant)
                    .id(page.id)
            } else {
                liste
            }
        }
        // Une page de réglages qui s'ouvre sur la fiche, et la liste qui revient, se fondent (audit H4).
        .porte(.reglagesBlocs, value: navigation.sousPage?.id)
        .task { await modele.decouvrir() }
    }

    private func retour(depuis page: SousPageReglages) {
        navigation.fiche = page.idFiche ?? navigation.fiche
        navigation.sousPage = nil
    }

    // MARK: La page

    /// La fiche choisie ; à défaut (aucune, ou une qui n'existe plus : un plugin qu'on a retiré du dossier) la première de la liste.
    private var idChoisi: String? {
        if let f = navigation.fiche, plan.fiches[f] != nil { return f }
        return plan.lignes.first?.id
    }

    /// L'ancre de défilement d'une ligne. PRÉFIXÉE : la `ForEach` de la liste a déjà l'identifiant de la fiche pour identité, et un
    /// `.id` de même valeur et de même type dans la ligne laissait `scrollTo` sans cible (mesuré à la capture : la page ne bougeait pas).
    static func ancreDeLigne(_ idFiche: String) -> String { "ligne-de-liste:\(idFiche)" }

    private var liste: some View {
        // La liste et la fiche défilent CHACUNE de leur côté : la page entière défilait, et amener une ligne basse sous les yeux
        // (Musique, Maison) emportait le haut de la fiche hors de la fenêtre (capture du 23/11 : fiche sans titre ni bouton).
        PageReglages(titre: SectionReglages.plugins.titre, sousTitre: SectionReglages.plugins.resume, defile: false) {
            HStack(spacing: 16) {
                // V5 : les plugins publiés et signés, à installer d'un geste (l'accord reste celui de la fiche).
                BoutonReglage(titre: L("Catalogue"), style: .discret) { navigation.sousPage = .catalogue }
                    .reglage("plugins.catalogue")
                BoutonReglage(titre: L("Relire le dossier"), style: .discret) { Task { await modele.decouvrir() } }
                    .reglage("plugins.relire")
                BoutonReglage(titre: L("Ajouter un plugin")) { ouvrirDossier() }
                    .reglage("plugins.ouvrirDossier")
            }
        } contenu: {
            VStack(alignment: .leading, spacing: 14) {
                if let phrase = modele.avertissement {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        PointAmbre()
                        Text(verbatim: phrase).font(TypoReglages.corps).foregroundStyle(j.ambre).fixedSize(horizontal: false, vertical: true)
                    }
                    .apparition(.fondu)
                }
                HStack(alignment: .top, spacing: 18) {
                    DefilementReglages(ancre: idChoisi.map(Self.ancreDeLigne)) { listeDesUnites }
                    ScrollView(.vertical) { fiche }.frame(width: 330)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            // La phrase d'avertissement arrive et repart en fondu (audit H5), au-dessus du `if`.
            .porte(.reglagesBlocs, value: modele.avertissement != nil)
        }
    }

    /// « Ajouter un plugin » : un plugin est un dossier déposé dans celui des plugins.
    private func ouvrirDossier() {
        try? FileManager.default.createDirectory(at: modele.dossier, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([modele.dossier])
    }

    // MARK: La liste

    private var listeDesUnites: some View {
        CarteReglages(etire: true) {
            ForEach(plan.groupes) { groupe in
                EtiquetteReglage(titre: groupe.titre, nombre: groupe.lignes.count)
                LignesReglage(elements: groupe.lignes, choisi: { $0.id == idChoisi }) { l, premiere, apresChoisie in
                    ligne(l, premiere: premiere, apresChoisie: apresChoisie)
                }
            }
            pied
            Spacer(minLength: 8)
        }
        // Un plugin approuvé quitte « À régler » pour « Ajoutés par toi » : sa ligne GLISSE d'un groupe à l'autre (`glisse`,
        // posé sur chaque ligne), les autres se recalent, au lieu que la liste saute (30/11 : aucune animation).
        .porte(.reglagesBlocs, value: plan.groupes.map { $0.lignes.map(\.id) })
    }

    private func ligne(_ l: PlanPlugins.Ligne, premiere: Bool, apresChoisie: Bool) -> some View {
        let choisie = l.id == idChoisi
        return Button { navigation.fiche = l.id } label: {
            LigneReglage(gabarit: .liste, premiere: premiere, choisie: choisie, apresChoisie: apresChoisie) {
                NomSousReglage(nom: l.nom, sous: l.sous, ambre: l.probleme, point: l.probleme)
            } droite: {
                if let d = l.droite { VersionReglage(texte: d, ton: .refus) }
            }
        }
        .buttonStyle(.plain)
        .glisse(id: l.id, dans: espaceLignes)
        .id(Self.ancreDeLigne(l.id))
        .accessibilityLabel(Text(verbatim: ([l.nom, l.sous] + [l.droite].compactMap { $0 }).filter { !$0.isEmpty }
            .joined(separator: ", ")))
        .accessibilityAddTraits(choisie ? .isSelected : [])
        .reglage("plugins.liste")
    }

    /// Le dossier des plugins, et ce qu'on y met : la phrase d'un dossier vide est celle d'avant, mot pour mot.
    private var pied: some View {
        VStack(alignment: .leading, spacing: 6) {
            if modele.entrees.isEmpty {
                Text(verbatim: L("Aucun plugin dans ton dossier. Un plugin est un dossier qui contient un fichier plugin.json. Le guide « docs/plugins.md » du dépôt explique le contrat pas à pas, et la commande « dashboard-plugin init » en crée un."))
                    .font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: modele.dossier.path).font(Typo.inter(11, chiffresAlignes: true)).foregroundStyle(j.discret)
                .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
        }
        .padding(.horizontal, 18).padding(.top, 10)
    }

    // MARK: La fiche

    @ViewBuilder private var fiche: some View {
        if let id = idChoisi, let f = plan.fiche(id) {
            FichePluginVue(fiche: f, entree: entree(de: f), modele: modele, settings: settings, navigation: navigation,
                           mur: sources.mur, maintenant: maintenant)
                // Une fiche à la fois : les cases de l'écran d'approbation ne passent pas d'un plugin à l'autre.
                .id(id)
        }
    }

    private func entree(de fiche: PlanPlugins.Fiche) -> EntreePlugin? {
        guard case .dossier(let pluginId) = fiche.genre else { return nil }
        return modele.groupes.first { $0.first?.pluginId == pluginId }?.first
    }
}
