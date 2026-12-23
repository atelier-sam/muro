import Foundation
import Observation
import MonitorEngine

// MARK: - Le catalogue des plugins, vivant (V5, PLAN §5)
//
// La galerie de Réglages › Plugins › « Catalogue » et la lecture quotidienne du mur passent par ce modèle (`partage`). Il ne
// fait que trois choses :
//
//  1. LIRE l'index signé (`LecteurCatalogue` : une fois par jour au plus en fond, à l'ouverture de la galerie au plus toutes
//     les dix minutes ; hors ligne, la copie signée gardée, re-vérifiée). Catalogue pas encore publié : rien ne part ;
//  2. dire, pour chaque plugin publié, ce qu'il propose (`PropositionCatalogue`, à partir de la marque `.catalogue` du dossier
//     et de l'accord ENREGISTRÉ) ;
//  3. INSTALLER ou METTRE À JOUR sur le geste de la personne : télécharger, comparer l'empreinte, comparer le manifeste
//     (`InstallationCatalogue`), poser le dossier. Puis l'approbation EXISTANTE, jamais une seconde :
//       - une installation, ou une mise à jour dont les capacités MONTENT (ou qu'on ne sait pas comparer) : le plugin attend
//         l'accord dans sa fiche, comme un plugin posé à la main, avec ce qui s'ajoute en rouge ;
//       - une mise à jour dont les capacités sont égales ou en baisse, accord actif : la confirmation de la galerie suffit, et
//         `ModelePlugins.approuver` enregistre l'accord sur ce qui est sur le disque À CET INSTANT. Avant, tout est rejugé
//         (manifeste du disque = celui de la fiche, module du disque = l'empreinte de la fiche, capacités pas en hausse
//         depuis l'accord relu) ; au moindre écart, c'est l'approbation complète.
//
// ⚠ Seul ce modèle écrit dans le dossier des plugins (`ModelePlugins` n'y écrit jamais), et seulement dans un dossier marqué
// `.catalogue` ou absent : un plugin que la personne a posé elle-même n'est jamais remplacé (`ErreurCatalogue.pasDuCatalogue`).
// Une mise à jour n'est jamais automatique : la lecture quotidienne ne fait que lire.

@MainActor
@Observable
final class ModeleCatalogue {

    /// Ce qu'un geste a donné, dit sous la fiche du plugin.
    struct Message: Equatable {
        let phrase: String
        let reussi: Bool
    }

    /// Ce qu'on sait d'un plugin du catalogue déjà dans le dossier (lu hors du fil principal).
    struct Origine: Equatable, Sendable {
        let present: Bool
        let version: String?
        let sha256: String?
    }

    private(set) var resultat: ResultatLectureCatalogue?
    private(set) var installes: [String: PropositionCatalogue.Installe] = [:]
    /// Le plugin dont le geste est en route (un seul à la fois).
    private(set) var enCours: String?
    private(set) var messages: [String: Message] = [:]

    @ObservationIgnored let lecteur: LecteurCatalogue
    @ObservationIgnored let telecharger: TelechargeurCatalogue
    @ObservationIgnored let plugins: ModelePlugins
    @ObservationIgnored private var lectureEnCours = false

    init(lecteur: LecteurCatalogue, telecharger: @escaping TelechargeurCatalogue, plugins: ModelePlugins) {
        self.lecteur = lecteur
        self.telecharger = telecharger
        self.plugins = plugins
    }

    /// Le modèle du processus : la configuration OFFICIELLE (`ConfigurationCatalogue.officielle`, vide tant que le catalogue
    /// n'a pas de nom : la galerie dit « pas encore publié » et rien ne part), la copie gardée dans le dossier de l'app.
    static let partage = ModeleCatalogue(
        lecteur: LecteurCatalogue(configuration: .officielle, cache: .parDefaut(), telecharger: TelechargementCatalogue.reel),
        telecharger: TelechargementCatalogue.reel, plugins: .partage)

    /// Un catalogue pas encore publié se sait sans rien lire : la page le dit d'emblée, jamais « Lecture du catalogue… » d'abord.
    var plan: PlanCatalogue {
        PlanCatalogue.calculer(resultat ?? (lecteur.configuration.estPublie ? nil : .nonPublie), installes: installes)
    }

    // MARK: Lire

    /// Lit l'index (ou non : la politique de lecture décide), puis relit ce qui est installé. Une lecture à la fois.
    func lire(_ raison: RaisonLecture, maintenant: Date = Date()) async {
        guard !lectureEnCours else { return }
        lectureEnCours = true
        defer { lectureEnCours = false }
        let lecteur = self.lecteur
        // Lecture du disque (copie gardée, carnet) et du réseau : hors du fil principal.
        resultat = await Task.detached(priority: .utility) { await lecteur.lire(raison, maintenant: maintenant) }.value
        await relireInstalles()
    }

    /// La lecture de fond : une tentative par heure, que la politique ramène à une par jour. Ne fait que LIRE. Par la primitive
    /// commune (`PresenceApp.boucler`) : app occultée, elle attend au lieu de tourner (garde CPU du mur).
    func boucleQuotidienne() async {
        await PresenceApp.partage.boucler(periode: .seconds(3600)) { await self.lire(.quotidienne) }
    }

    /// Pour chaque plugin de l'index : présent dans le dossier ? marqué par le catalogue (quelle version, quel module) ? et
    /// l'accord enregistré.
    func relireInstalles() async {
        guard case .lu(let index)? = resultat?.etat else { installes = [:]; return }
        let dossier = plugins.dossier, ids = index.fiches.map(\.id)
        let origines = await Task.detached(priority: .utility) { () -> [String: Origine] in
            var o: [String: Origine] = [:]
            for id in ids {
                let d = dossier.appending(path: id, directoryHint: .isDirectory)
                guard FileManager.default.fileExists(atPath: d.path) else { continue }
                let marque = InstallationCatalogue.origine(dossier: d)
                o[id] = Origine(present: true, version: marque?.version, sha256: marque?.sha256)
            }
            return o
        }.value
        var r: [String: PropositionCatalogue.Installe] = [:]
        for (id, o) in origines where o.present {
            let marque: (version: String, sha256: String)? = o.version.flatMap { v in o.sha256.map { (v, $0) } }
            r[id] = PropositionCatalogue.Installe(origineCatalogue: marque, accord: plugins.accord(id))
        }
        installes = r
    }

    // MARK: Installer, mettre à jour

    /// Le geste « Installer » ou « Mettre à jour » (la confirmation simple, s'il y a lieu, a été donnée dans la galerie).
    /// Rend l'identifiant du plugin dont la FICHE doit s'ouvrir (son accord y est demandé), ou nil (refus, ou mise à jour déjà
    /// approuvée par la confirmation simple).
    @discardableResult
    func agir(_ id: String) async -> String? {
        guard enCours == nil, case .lu(let index)? = resultat?.etat, let fiche = index.fiche(id) else { return nil }
        enCours = id
        defer { enCours = nil }
        // Ce qui est proposé se rejuge À CET INSTANT : le dossier et l'accord ont pu changer depuis l'affichage.
        await relireInstalles()
        let proposition = PropositionCatalogue.proposer(fiche, installe: installes[id])
        switch proposition {
        case .installer, .miseAJour: break
        case .aJour, .plusAncienne, .pasDuCatalogue:
            messages[id] = Message(phrase: L("Rien à faire : la fiche a changé depuis l'affichage, relis-la."), reussi: false)
            return nil
        }
        let nom = PlanCatalogue.assainir(fiche.manifeste.nom, max: 80)
        let verifie: ModuleVerifie
        switch await InstallationCatalogue.telechargerEtVerifier(fiche, telecharger: telecharger) {
        case .failure(let e):
            messages[id] = Message(phrase: L("« \(nom) » n'est pas installé : \(e.phrase)"), reussi: false)
            return nil
        case .success(let v): verifie = v
        }
        let racine = plugins.dossier
        let pose = await Task.detached(priority: .userInitiated) { () -> ErreurCatalogue? in
            do throws(ErreurCatalogue) { try InstallationCatalogue.installer(verifie, dans: racine); return nil } catch { return error }
        }.value
        if let e = pose {
            messages[id] = Message(phrase: L("« \(nom) » n'est pas installé : \(e.phrase)"), reussi: false)
            return nil
        }
        await plugins.decouvrir()
        var aOuvrir: String? = id
        if case .miseAJour(_, let a, _, .simple) = proposition, await confirmerSansRelire(fiche) {
            messages[id] = Message(phrase: L("« \(nom) » est passé à la version \(PlanCatalogue.assainir(a, max: 64))."), reussi: true)
            aOuvrir = nil
        } else {
            messages[id] = Message(phrase: L("« \(nom) » est dans ton dossier. Il attend ton accord : relis ce qu'il fera, puis approuve-le."),
                                   reussi: true)
        }
        await relireInstalles()
        return aOuvrir
    }

    /// La confirmation simple (capacités égales ou en baisse) : tout est rejugé sur ce qui est sur le disque et dans le registre
    /// MAINTENANT. Au moindre écart, false : l'approbation complète prend le relais.
    private func confirmerSansRelire(_ fiche: FicheCatalogue) async -> Bool {
        guard let entree = plugins.entree(fiche.id), let vue = entree.empreinte, let m = entree.manifeste, m == fiche.manifeste,
              vue.fichiers.values.contains(fiche.sha256),
              let accord = plugins.accord(fiche.id), accord.decision == .approuve, accord.actif, let notees = accord.capacites
        else { return false }
        if case .enHausse = CapacitesPlugin(manifeste: m).evolution(depuis: CapacitesPlugin(elements: notees)) { return false }
        return await plugins.approuver(fiche.id, vue: vue, alerteEchec: accord.alerteEchec)
    }

    #if DEBUG
    /// Pour les captures et les essais : un état posé sans lecture.
    func poser(resultat: ResultatLectureCatalogue?, installes: [String: PropositionCatalogue.Installe] = [:],
               messages: [String: Message] = [:]) {
        self.resultat = resultat; self.installes = installes; self.messages = messages
    }
    #endif
}
