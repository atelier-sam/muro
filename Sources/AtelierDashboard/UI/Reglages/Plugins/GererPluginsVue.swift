import SwiftUI
import MonitorEngine

// MARK: - Gérer : la liste et la fiche
//
// Tout ce qu'on fait d'un plugin déjà là (mettre en pause, retirer, régler un exemplaire, ouvrir ses pages) et des fonctions livrées
// avec l'app. La bibliothèque sert à ajouter ; ceci sert à tenir.

struct GererPluginsVue: View {
    @Bindable var navigation: NavigationReglages
    let plan: PlanPlugins
    let modele: ModelePlugins
    @Bindable var settings: SettingsStore
    var sources: SourcesReglages
    var maintenant: Date
    let revenir: () -> Void
    /// L'espace des lignes de la liste : une ligne qui change de groupe y glisse.
    @Namespace private var espaceLignes
    @Environment(\.jetonsReglages) private var j

    /// La fiche choisie ; à défaut (aucune, ou une qui n'existe plus : un plugin qu'on a retiré du dossier) la première de la liste.
    private var idChoisi: String? {
        if let f = navigation.fiche, plan.fiches[f] != nil { return f }
        return plan.lignes.first?.id
    }

    /// L'ancre de défilement d'une ligne. PRÉFIXÉE : la `ForEach` de la liste a déjà l'identifiant de la fiche pour identité, et un
    /// `.id` de même valeur et de même type dans la ligne laissait `scrollTo` sans cible (mesuré à la capture : la page ne bougeait pas).
    static func ancreDeLigne(_ idFiche: String) -> String { "ligne-de-liste:\(idFiche)" }

    var body: some View {
        // La liste et la fiche défilent CHACUNE de leur côté : la page entière défilait, et amener une ligne basse sous les yeux
        // (Musique, Maison) emportait le haut de la fiche hors de la fenêtre (capture du 23/11 : fiche sans titre ni bouton).
        PageReglages(titre: SectionReglages.plugins.titre, sousTitre: SectionReglages.plugins.resume, defile: false) {
            HStack(spacing: 16) {
                BoutonReglage(titre: "‹ \(L("Tous les plugins"))", style: .discret, action: revenir)
                    .keyboardShortcut(.cancelAction)
                BoutonReglage(titre: L("Relire le dossier"), style: .discret) { Task { await modele.decouvrir() } }
                    .reglage("plugins.relire")
            }
        } contenu: {
            VStack(alignment: .leading, spacing: 14) {
                if let phrase = modele.avertissement { ProblemeReglage(texte: phrase).apparition(.fondu) }
                HStack(alignment: .top, spacing: 18) {
                    DefilementReglages(ancre: idChoisi.map(Self.ancreDeLigne), colonne: true) { listeDesUnites }
                    DefilementReglages(colonne: true) { fiche }.frame(width: 330)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .porte(.reglagesBlocs, value: modele.avertissement != nil)
        }
    }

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

    /// Le dossier des plugins ; vide, ce qu'un auteur doit savoir pour y poser le sien.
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
