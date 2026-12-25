import SwiftUI
import AppKit
import MonitorEngine

// MARK: - La bibliothèque : grille, fiche, connecter, placer
//
// Cette vue AIGUILLE et ne décide rien : l'étape vient de `ModeleAjoutPlugin`, la liste de `ListePlugins`. Les écrans partagent un
// même espace : l'aperçu d'un plugin y est un seul élément qui voyage, position et taille, sur une seule spring.

struct BibliothequeVue: View {
    @Bindable var navigation: NavigationReglages
    @Bindable var etat: EtatBibliotheque
    let plan: PlanPlugins
    let modele: ModelePlugins
    @Bindable var settings: SettingsStore
    var sources: SourcesReglages
    var maintenant: Date
    @Namespace private var espace

    private var ajout: ModeleAjoutPlugin { etat.ajout }
    private var catalogue: ModeleCatalogue { etat.ajout.catalogue }

    var body: some View {
        let ecran = etat.ecran(fiche: navigation.fiche)
        ZStack(alignment: .topLeading) {
            contenu(ecran)
            if ecran == .connecter || ecran == .placer, let pas = ajout.parcours?.pas {
                EnTeteDesPas(faits: pas.faits, total: pas.total).monteEnArrivant().apparition(entree: .aucune, sortie: .relais)
            }
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animationMouvement(.carte, value: ecran)
            .task {
                await modele.decouvrir()
                // Une bibliothèque injectée (captures, essais) ou le vrai dossier : un essai ne lit jamais le réseau.
                if sources.catalogue != nil || modele === ModelePlugins.partage { await catalogue.lire(.ouverture) }
            }
            .task(id: navigation.fiche) { await suivre(navigation.fiche) }
            .task(id: catalogue.preparation) { await suivreLeLien() }
            .onChange(of: ajout.etape) { _, etape in
                if case .fini? = etape { navigation.fiche = nil }
            }
    }

    @ViewBuilder private func contenu(_ ecran: EtatBibliotheque.Ecran) -> some View {
        switch ecran {
        case .grille:
            grille.relaisDEcran()
        case .gerer:
            GererPluginsVue(navigation: navigation, plan: plan, modele: modele, settings: settings, sources: sources,
                            maintenant: maintenant, revenir: revenir)
                .relaisDEcran()
        case .natif(let kind):
            native(kind).relaisDEcran()
        case .fiche:
            if let sujet = ajout.sujet { fiche(sujet).relaisDEcran() }
        case .connecter:
            if let sujet = ajout.sujet { ConnecterPluginVue(ajout: ajout, sujet: sujet, espace: espace).relaisDEcran() }
        case .placer:
            if let sujet = ajout.sujet, let place = ajout.place {
                PlacerPluginVue(ajout: ajout, sujet: sujet, place: place, modules: modules, nomDe: nom,
                                etatMur: etatDeDemonstration, espace: espace)
                    .relaisDEcran()
            }
        }
    }

    // MARK: La grille

    private var grille: some View {
        GrillePluginsVue(
            liste: ListePlugins(catalogue: catalogue, plugins: modele, mur: sources.mur), etat: etat, espace: espace,
            avis: avis, information: information,
            lien: catalogue.lienAProposer.map { (nom: $0.nom, voir: voirLeLien) },
            contenu: { e in
                if let kind = e.natif { return .natif(kind, nom: e.nom) }
                return catalogue.contenuApercu(e.pluginId ?? "", nom: e.nom, plugins: modele)
            },
            ouvrir: { e in
                if let kind = e.natif { etat.natif = kind } else if let id = e.pluginId { navigation.fiche = "plugin:\(id)" }
            },
            relire: { Task { await modele.decouvrir() } },
            ouvrirDossier: ouvrirDossier,
            gerer: { etat.gerer = true },
            dossier: modele.dossier.path)
    }

    private func voirLeLien() {
        Task { await catalogue.suivreLeLienGarde() }
    }

    private var information: String? {
        if case .enCours(let id)? = catalogue.preparation { return PreparationPlugin.jeCherche(id) }
        return nil
    }

    /// Ce qui empêche : les phrases des modèles, jamais les nôtres.
    private var avis: [String] {
        [modele.avertissement, catalogue.avertissementRetraits, catalogue.preparation?.phrase, catalogue.plan.phrase].compactMap { $0 }
    }

    /// « Ajouter depuis un dossier » : un plugin est un dossier déposé dans celui des plugins.
    private func ouvrirDossier() {
        try? FileManager.default.createDirectory(at: modele.dossier, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([modele.dossier])
    }

    // MARK: Les fiches

    private func fiche(_ sujet: ModeleAjoutPlugin.Sujet) -> some View {
        let entrees = modele.entrees(de: sujet.id)
        return FicheAjoutVue(
            ajout: ajout, sujet: sujet, espace: espace,
            retirees: sujet.fiche == nil ? [] : catalogue.plan.fiche(sujet.id)?.retirees ?? [],
            arret: entrees.contains { if case .retire = $0.approbation { true } else { false } }
                ? plan.fiches["plugin:\(sujet.id)"]?.avis?.phrase ?? L("Retiré de la bibliothèque") : nil,
            revenir: revenir,
            gerer: entrees.isEmpty ? nil : { Task { await ajout.quitter() }; etat.gerer = true },
            retirerDuMur: { entrees.forEach { retirer($0.ref) }; revenir() })
    }

    @ViewBuilder private func native(_ kind: WidgetKind) -> some View {
        if let module = RegistreModules.module(kind) {
            FicheNativeVue(kind: kind, nom: module.titre, description: module.resume ?? module.reglages.apporte,
                           surLeMur: sources.mur.estAuMur(.natif(kind)), espace: espace, revenir: revenir,
                           placer: { navigation.placerSurLeMur(.natif(kind)) },
                           retirer: { retirer(.natif(kind)); revenir() },
                           gerer: { etat.natif = nil; etat.gerer = true })
        }
    }

    private func retirer(_ ref: WidgetRef) {
        if sources.mur.enModeRangement { sources.mur.changerPresence(ref, .jamais) } else { sources.mur.changerPage(ref, page: .masque) }
    }

    private var modules: [any WidgetModule] { sources.modulesImposes ?? RegistreWidgets.apercus(plugins: modele.entrees) }

    private func nom(_ ref: WidgetRef) -> String {
        switch ref {
        case .natif(let kind): RegistreModules.module(kind)?.titre ?? kind.rawValue
        case .plugin(let id, _): modele.entree(id)?.nom ?? id
        }
    }

    /// Une situation FICTIVE et calme, comme l'éditeur du mur.
    private var etatDeDemonstration: DisplayState {
        let scenarios = ScenariosDemo.apercu()
        return (scenarios.first { $0.nom == "musique" } ?? scenarios[0]).etat
    }

    // MARK: Aller, revenir

    private func revenir() {
        etat.gerer = false
        etat.natif = nil
        navigation.fiche = nil
    }

    /// Une fiche choisie ouvre son parcours ; aucune le quitte (rien n'est gardé d'un ajout abandonné).
    private func suivre(_ fiche: String?) async {
        guard let fiche else {
            // Rien d'ouvert : rien à quitter, et une fiche qu'un lien est en train d'ouvrir ne doit pas en souffrir.
            if ajout.parcours?.enCours == true { await ajout.quitter() }
            return
        }
        guard let id = fiche.pluginDeFiche else {
            // Une fiche venue d'ailleurs (Connexions, la recherche) : une fonction livrée se gère dans la liste.
            if plan.fiches[fiche] != nil { etat.gerer = true }
            return
        }
        guard !etat.gerer, ajout.sujet?.id != id || ajout.parcours?.enCours != true else { return }
        if modele.entree(id) == nil { await modele.decouvrir() }
        // Un manifeste illisible n'a pas de parcours : sa fiche dit pourquoi.
        if await !ajout.ouvrir(id), plan.fiches[fiche] != nil { etat.gerer = true }
    }

    /// Un lien `muro://plugin/<id>` ouvre la fiche, et s'arrête là.
    private func suivreLeLien() async {
        guard await ajout.suivreLeLien(), let id = ajout.sujet?.id else { return }
        etat.gerer = false
        etat.natif = nil
        navigation.sousPage = nil
        navigation.fiche = "plugin:\(id)"
    }
}

private extension View {
    /// L'écran qui arrive est là d'un coup, pour que son aperçu voyage opaque ; celui qui part s'efface dans la première moitié de la
    /// course, avant que les textes du suivant ne montent (`monteEnArrivant`).
    func relaisDEcran() -> some View { apparition(entree: .aucune, sortie: .relais) }
}
