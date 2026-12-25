import Foundation
import Observation
import MonitorEngine

// MARK: - Le catalogue des plugins, vivant (V5, PLAN §5)
//
// La galerie de Réglages › Plugins › « Bibliothèque » et la lecture quotidienne du mur passent par ce modèle (`partage`). Il ne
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
//         (manifeste du disque = celui de la fiche, module du disque = l'empreinte de la fiche, capacités pas en hausse depuis
//         l'accord relu, même auteur et même dépôt) ; au moindre écart, c'est l'approbation complète.
//
// ⚠ Seul ce modèle écrit dans le dossier des plugins (`ModelePlugins` n'y écrit jamais), et seulement dans un dossier marqué
// `.catalogue` ou absent : un plugin que la personne a posé elle-même n'est jamais remplacé (`ErreurCatalogue.pasDuCatalogue`).
// Une mise à jour n'est jamais automatique : la lecture quotidienne ne fait que lire.

/// Où en est un plugin demandé par un lien. Aucun de ces états n'a écrit ni approuvé quoi que ce soit.
enum PreparationPlugin: Equatable {
    /// L'index se lit, puis le module se télécharge et se vérifie.
    case enCours(String)
    /// Vérifié (signature, empreinte, manifeste) : il ne manque que l'accord de la personne.
    case pret(ModuleVerifie)
    /// Pareil, pour une version plus récente que celle de ce Mac.
    case miseAJourPrete(ModuleVerifie)
    case dejaInstalle(String)
    case retire(String, raison: String)
    case absent(String)
    case horsLigne(String)
    /// L'heure de ce Mac est fausse : on ne sait pas de quand date la liste des retraits.
    case horlogeFausse(String)
    /// Le module n'est pas celui que la fiche annonce.
    case refuse(String, phrase: String)

    var id: String {
        switch self {
        case .enCours(let id), .dejaInstalle(let id), .retire(let id, _), .absent(let id), .horsLigne(let id), .horlogeFausse(let id),
             .refuse(let id, _): id
        case .pret(let m), .miseAJourPrete(let m): m.fiche.id
        }
    }

    var module: ModuleVerifie? {
        switch self {
        case .pret(let m), .miseAJourPrete(let m): m
        default: nil
        }
    }

    /// Dit tant que le plugin demandé n'a pas de fiche dans la copie gardée : la lecture en cours en apportera peut-être une.
    static func jeCherche(_ id: String) -> String { L("Je cherche « \(id) »…") }

    /// Ce qui empêche, en une phrase ; nil quand la fiche suffit.
    var phrase: String? {
        switch self {
        case .enCours, .pret, .miseAJourPrete, .dejaInstalle: nil
        case .retire(let id, let raison): L("« \(id) » a été retiré de la bibliothèque : \(raison)")
        case .absent:
            L("Ce plugin n'est pas dans la bibliothèque. Le lien est peut-être ancien, ou il vient de paraître : réessaie dans un moment.")
        case .horlogeFausse(let id): L("« \(id) » n'a pas pu être préparé : l'heure de ce Mac semble fausse.")
        case .horsLigne(let id): L("« \(id) » n'a pas pu être préparé : la bibliothèque n'est pas joignable. Réessaie quand tu seras en ligne.")
        case .refuse(let id, let phrase): L("« \(id) » n'est pas installé : \(phrase)")
        }
    }
}

@MainActor
@Observable
final class ModeleCatalogue {

    /// Ce qu'un geste a donné, dit sous la fiche du plugin.
    struct Message: Equatable {
        let phrase: String
        let reussi: Bool
    }


    /// Chaque index lu donne aussitôt ses fiches à qui prouve les provenances.
    private(set) var resultat: ResultatLectureCatalogue? { didSet { donnerLesFiches() } }
    private(set) var installes: [String: PropositionCatalogue.Installe] = [:]
    /// Le plugin dont le geste est en route (un seul à la fois).
    private(set) var enCours: String?
    private(set) var messages: [String: Message] = [:]
    /// Le plugin qu'un lien `muro://plugin/<id>` a demandé, et où il en est.
    private(set) var preparation: PreparationPlugin?
    /// La fiche montrée ; nil : la première de la liste. Tenue ici pour que `agir` la garde sur le plugin qu'il touche.
    var choisi: String?

    /// Le plugin qu'un lien a demandé pendant une saisie : gardé (le dernier seulement), sans rien télécharger, et proposé après.
    private(set) var lienGarde: String?
    /// Le parcours d'ajout ouvert : tant qu'il est occupé, un lien attend.
    @ObservationIgnored weak var ajout: ModeleAjoutPlugin?

    @ObservationIgnored let lecteur: LecteurCatalogue
    @ObservationIgnored let telecharger: TelechargeurCatalogue
    @ObservationIgnored let plugins: ModelePlugins
    @ObservationIgnored private var lecture: Task<Void, Never>?
    @ObservationIgnored private var jetonPreparation: UUID?
    @ObservationIgnored private var preparationEnVol = false

    init(lecteur: LecteurCatalogue, telecharger: @escaping TelechargeurCatalogue, plugins: ModelePlugins) {
        self.lecteur = lecteur
        self.telecharger = telecharger
        self.plugins = plugins
    }

    /// Le modèle du processus : la configuration OFFICIELLE (`ConfigurationCatalogue.officielle`, l'adresse que le produit déclare ;
    /// sans elle, la galerie dit « pas encore publié » et rien ne part), la copie gardée dans le dossier de l'app.
    static let partage = ModeleCatalogue(
        lecteur: LecteurCatalogue(configuration: .officielle, cache: .parDefaut(), telecharger: TelechargementCatalogue.reel),
        telecharger: TelechargementCatalogue.reel, plugins: .partage)

    /// Un catalogue pas encore publié se sait sans rien lire : la page le dit d'emblée, jamais « Lecture de la bibliothèque… » d'abord.
    var plan: PlanCatalogue {
        PlanCatalogue.calculer(resultat ?? (lecteur.configuration.estPublie ? nil : .nonPublie), installes: installes)
    }

    // MARK: Préparer (un lien `muro://plugin/<id>`)

    /// Amène un plugin jusqu'à la demande d'accord : lit l'index, trouve la fiche, télécharge et vérifie le module. S'arrête là :
    /// rien n'est écrit dans le dossier des plugins, rien n'est approuvé. Le module attend en mémoire ; le geste de la personne
    /// (`agir`) le pose, `oublierPreparation` le jette.
    ///
    /// N'importe quel site peut appeler ceci en boucle : une seule préparation à la fois (la suivante est ignorée, false), un
    /// seul module en mémoire, dans le plafond d'une installation, et un plugin déjà prêt ne se retélécharge pas.
    @discardableResult
    func preparer(_ id: String, maintenant: Date = Date()) async -> Bool {
        if ajout?.occupe == true { lienGarde = id; return false }
        // Le téléchargement en vol, pas l'état affiché : une préparation oubliée finit de se télécharger avant qu'une autre parte.
        guard !preparationEnVol, enCours == nil else { return false }
        preparationEnVol = true
        defer { preparationEnVol = false }
        lienGarde = nil
        let dejaPret: ModuleVerifie? = preparation?.module
        preparation = .enCours(id)
        let jeton = UUID()
        jetonPreparation = jeton
        let issue = await issuePreparation(id, dejaPret: dejaPret, maintenant: maintenant)
        // Oubliée pendant le téléchargement : son module ne revient pas.
        if jetonPreparation == jeton { preparation = issue }
        return true
    }

    private func issuePreparation(_ id: String, dejaPret: ModuleVerifie?, maintenant: Date) async -> PreparationPlugin {
        await lire(.ouverture, maintenant: maintenant)
        if resultat?.peremption == .horlogeFausse { return .horlogeFausse(id) }
        guard let resultat, case .lu(let index) = resultat.etat, resultat.peremption == nil else { return .horsLigne(id) }
        guard let fiche = index.fiche(id) else {
            if let r = index.retraits.first(where: { $0.id == id }) { return .retire(id, raison: r.raison.enService) }
            if installes[id] != nil { return .dejaInstalle(id) }
            // Une copie d'hier ne sait pas dire qu'un plugin n'existe pas.
            return resultat.depuisCopie && resultat.avertissement != nil ? .horsLigne(id) : .absent(id)
        }
        let miseAJour: Bool
        switch PropositionCatalogue.proposer(fiche, installe: installes[id]) {
        case .installer: miseAJour = false
        case .miseAJour: miseAJour = true
        case .aJour, .plusAncienne, .pasDuCatalogue: return .dejaInstalle(id)
        }
        let module: ModuleVerifie
        if let dejaPret, dejaPret.fiche == fiche {
            module = dejaPret
        } else {
            switch await InstallationCatalogue.telechargerEtVerifier(fiche, telecharger: telecharger) {
            case .success(let v): module = v
            case .failure(let e): return e.code == .reseau ? .horsLigne(id) : .refuse(id, phrase: e.phrase)
            }
        }
        return miseAJour ? .miseAJourPrete(module) : .pret(module)
    }

    /// Le lien gardé, à proposer ; `nil` tant que le parcours qui l'a fait attendre n'est pas fini.
    var lienAProposer: (id: String, nom: String)? {
        guard let id = lienGarde, ajout?.occupe != true else { return nil }
        return (id, PlanCatalogue.assainir(plugins.entree(id)?.nom ?? ficheLue(id)?.nom.enService ?? id, max: 80))
    }

    /// « Voir » : le lien reprend son cours, comme s'il venait d'être touché.
    func suivreLeLienGarde() async {
        guard let id = lienGarde else { return }
        await preparer(id)
    }

    /// La personne a fermé la page ou choisi un autre plugin : le module préparé est jeté.
    func oublierPreparation() {
        jetonPreparation = nil
        preparation = nil
    }

    // MARK: Lire

    /// Lit l'index (ou non : la politique de lecture décide), puis relit ce qui est installé. Une lecture à la fois : la seconde
    /// attend la première et se sert de son résultat.
    func lire(_ raison: RaisonLecture, maintenant: Date = Date()) async {
        if let lecture { return await lecture.value }
        let t = Task {
            await self.lireMaintenant(raison, maintenant: maintenant)
            self.lecture = nil
        }
        lecture = t
        await t.value
    }

    private func donnerLesFiches() {
        guard case .lu(let index)? = resultat?.etat else { return plugins.provenances.fiches = [:] }
        plugins.provenances.fiches = Dictionary(index.fiches.map { ($0.id, $0) }, uniquingKeysWith: { premiere, _ in premiere })
    }

    private func lireMaintenant(_ raison: RaisonLecture, maintenant: Date) async {
        let lecteur = self.lecteur
        // Lecture du disque (copie gardée, carnet) et du réseau : hors du fil principal.
        let avant = plugins.provenances.fiches
        resultat = await Task.detached(priority: .utility) { await lecteur.lire(raison, maintenant: maintenant) }.value
        // Un autre index : le sceau et l'auteur de ce qui est déjà affiché se rejugent.
        if plugins.provenances.fiches != avant { await plugins.decouvrir() }
        await relireInstalles()
        await appliquerRetraits()
    }

    /// Arrête ce que l'index retire (même lu de la copie gardée : au lancement, sans attendre le réseau).
    private func appliquerRetraits() async {
        guard case .lu(let index)? = resultat?.etat else { return }
        let c = ChangementsRetraits.calculer(index: index, installes: installes.compactMapValues(\.marque.version),
                                             sansMarque: Set(installes.filter { $0.value.marque == .absente }.keys),
                                             notes: plugins.arrets, modules: plugins.modulesRetires)
        guard !c.estVide else { return }
        await plugins.appliquer(c)
        await relireInstalles()
    }

    /// L'arrêt du plugin présent, tel que le registre l'a jugé.
    private func arret(_ id: String) -> ArretPlugin? {
        guard case .retire(let a)? = plugins.entree(id)?.approbation else { return nil }
        return a
    }

    /// À dire sur la page des plugins : la liste des retraits est trop vieille, et un plugin qu'elle peut arrêter est là : posé par la
    /// bibliothèque, ou tout module wasm, même posé à la main (un retrait vise aussi l'empreinte). Sans l'un ni l'autre, un index
    /// périmé ne concerne personne.
    var avertissementRetraits: String? {
        let unModule = plugins.entrees.contains { if case .wasm? = $0.manifeste?.transport { true } else { false } }
        guard unModule || installes.values.contains(where: { $0.marque != .absente }) else { return nil }
        return resultat?.phrasePerimee
    }

    /// La lecture de fond : une tentative par heure, que la politique ramène à une par jour. Ne fait que LIRE. Par la primitive
    /// commune (`PresenceApp.boucler`) : app occultée, elle attend au lieu de tourner (garde CPU du mur).
    func boucleQuotidienne() async {
        await PresenceApp.partage.boucler(periode: .seconds(3600)) { await self.lire(.quotidienne) }
    }

    /// Pour chaque plugin du dossier : marqué par le catalogue (quelle version, quel module) ? et l'accord enregistré. TOUS, pas
    /// seulement ceux que l'index propose : un plugin retiré n'y a plus de fiche.
    func relireInstalles() async {
        let dossier = plugins.dossier
        let marques = await Task.detached(priority: .utility) { () -> [(id: String, marque: MarqueCatalogue)] in
            ((try? FileManager.default.contentsOfDirectory(atPath: dossier.path)) ?? []).filter(ManifestePlugin.idValide).map { id in
                (id, InstallationCatalogue.lireMarque(dossier: dossier.appending(path: id, directoryHint: .isDirectory)))
            }
        }.value
        var r: [String: PropositionCatalogue.Installe] = [:]
        for (id, marque) in marques {
            // Par son nom, ou par l'empreinte de son module (que l'examen du dossier vient de juger).
            let retire = plugins.arrets[id].map { $0.version == marque.version } ?? false || arret(id) != nil
            r[id] = PropositionCatalogue.Installe(marque: marque, accord: plugins.accord(id), retire: retire)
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
        // Avant d'oublier la préparation : sans elle, la page sauterait à la première fiche, avec SON bouton « Installer ».
        choisi = id
        // Le module préparé par un lien se pose tel quel s'il est celui de cette fiche ; il est jeté dans tous les cas.
        let pret = preparation?.module
        oublierPreparation()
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
        let nom = PlanCatalogue.assainir(fiche.nom.enService, max: 80)
        // Un index trop vieux a pu être rejoué pour cacher un retrait : rien de neuf ne s'installe de lui.
        switch resultat?.peremption {
        case .jours?:
            messages[id] = Message(phrase: L("« \(nom) » n'est pas installé : la bibliothèque n'a pas pu être vérifiée depuis trop longtemps. Réessaie quand elle sera joignable."),
                                   reussi: false)
            return nil
        case .horlogeFausse?:
            messages[id] = Message(phrase: resultat?.phrasePerimee ?? "", reussi: false)
            return nil
        case nil: break
        }
        let verifie: ModuleVerifie
        if let pret, pret.fiche == fiche {
            verifie = pret
        } else {
            switch await InstallationCatalogue.telechargerEtVerifier(fiche, telecharger: telecharger) {
            case .failure(let e):
                messages[id] = Message(phrase: L("« \(nom) » n'est pas installé : \(e.phrase)"), reussi: false)
                return nil
            case .success(let v): verifie = v
            }
        }
        let racine = plugins.dossier, poses = plugins.poses
        let pose = await Task.detached(priority: .userInitiated) { () -> ErreurCatalogue? in
            do throws(ErreurCatalogue) { try InstallationCatalogue.installer(verifie, dans: racine) } catch { return error }
            poses.noter(verifie)
            return nil
        }.value
        if let e = pose {
            messages[id] = Message(phrase: L("« \(nom) » n'est pas installé : \(e.phrase)"), reussi: false)
            return nil
        }
        await plugins.decouvrir()
        // Un index reçu pendant le téléchargement a pu retirer cette version : elle n'était pas encore là, rien n'a été noté.
        await relireInstalles()
        await appliquerRetraits()
        if installes[id]?.retire == true, let arret = arret(id) ?? plugins.arrets[id] {
            messages[id] = Message(phrase: L("« \(nom) » vient d'être retiré de la bibliothèque, il ne tournera pas : \(arret.raison.enService)"),
                                   reussi: false)
            return nil
        }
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
              let accord = plugins.accord(fiche.id), accord.decision == .approuve, accord.actif, let notees = accord.capacites,
              let publiee = accord.publication,
              !publiee.changements(auteur: fiche.auteur, source: fiche.source, manifeste: m).contains(where: \.toutRelire)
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
