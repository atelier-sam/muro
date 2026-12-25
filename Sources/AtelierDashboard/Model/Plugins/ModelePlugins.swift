import Foundation
import Observation
import MonitorEngine

// MARK: - Les plugins vivants : découverts, approuvés, lus
//
// UN modèle pour le mur ET la fenêtre de Réglages (`partage`). Il ne fait que trois choses :
//
//  1. DÉCOUVRIR les dossiers de `~/Library/Application Support/AtelierDashboard/plugins/` et juger chacun par
//     le registre des approbations (`ApprobationsPlugins`), empreintes recalculées ;
//  2. LIRE, à la cadence du manifeste, les seuls plugins APPROUVÉS et allumés — par l'entrée unique
//     `LecteurPlugin.lireApprouve`, qui refuse tout le reste pour les trois transports ;
//  3. ENREGISTRER les décisions de la personne (approuver, refuser, allumer, oublier, permettre l'alerte d'échec).
//
// Il dit aussi au mur ce qu'il peut poser (`declarations` : les plugins approuvés, allumés et inchangés, avec
// leurs formes) et quels plugins ont le droit de passer devant en cas d'échec (`echecsEnAlerte`). Il ne place
// rien : le mur est rangé par la personne.
//
// Il n'écrit JAMAIS dans le dossier d'un plugin, ne lit rien d'autre que ce que le contrat prévoit, et ne
// mène aucune action : une action demandée par une réponse passe par `autoriserAction`, qui relit l'état
// d'approbation À CET INSTANT (le filtre est refait au toucher, pas seulement à l'arrivée de la réponse).
//
// ⚠ Rien de ce qui lit le disque ne tourne sur le fil principal (revue Codex du 09/11, MED 5) : juger un plugin,
// c'est hacher son programme et ses fichiers (jusqu'à 64 Mo chacun, 256 Mo pour un fichier épinglé : un interpréteur
// ou un binaire système, `InstantanesPlugins.estEpingle`). `decouvrir()` examine HORS du fil principal et
// ne publie qu'ensuite, sous un numéro de génération : le résultat d'un examen que plus récent a dépassé est jeté,
// il ne vient jamais écraser un état plus frais (un geste de la personne, une approbation qui vient d'être écrite).
// Par conséquent tout ce qui dépend de l'état du disque (`decouvrir`, `approuver`, `autoriserAction`, les décisions)
// est `async`, et `init` ne découvre rien : la première découverte est celle de `boucle()`.

@MainActor
@Observable
final class ModelePlugins {

    /// Une lecture d'UN EXEMPLAIRE de plugin : injectable (les tests y mettent un faux), par défaut l'entrée unique
    /// du moteur, qui lui donne ses réglages (entrée du plugin `exec`, adresse du plugin `http`).
    typealias Lecteur = @Sendable (PluginDecouvert, ExemplairePlugin, ApprobationsPlugins, String) async -> Result<ReponsePlugin, EchecLecturePlugin>
    /// Idem, avec ce que l'hôte passe EN PLUS de la configuration : l'évènement reçu sur la connexion d'abonnement (le JSON
    /// que `MiroirEntites` a écrit, V1.7 bis) et ce que joue le mur (V2 §2.4e, pour un plugin qui lit `musique.source@1`).
    typealias LecteurAvecContexte = @Sendable (PluginDecouvert, ExemplairePlugin, ApprobationsPlugins, String, ContexteLecture) async -> Result<ReponsePlugin, EchecLecturePlugin>

    /// Ce qu'une lecture reçoit en plus de la configuration de l'exemplaire.
    struct ContexteLecture: Sendable, Equatable {
        /// L'évènement de la connexion d'abonnement, ou nil.
        var evenement: Data?
        /// Ce que joue le mur (nil : rien ne joue, ou ce plugin ne lit pas la musique). `entreeExec` ne le passe qu'à un
        /// manifeste qui LIT le point, quoi qu'on lui donne.
        var musique: LectureTransmise?
    }

    /// L'examen d'un dossier de plugins : lit les manifestes et recalcule les empreintes (donc LIT et HACHE les
    /// programmes). Sans acteur, il tourne hors du fil principal ; injectable pour que les tests le ralentissent
    /// ou observent où il tourne.
    typealias Examinateur = @Sendable (URL, ApprobationsPlugins) -> [EntreePlugin]

    nonisolated static let examinerParDefaut: Examinateur = { dossier, approbations in
        DecouvertePlugins.decouvrir(dans: dossier).map { d in
            let verdict = approbations.etat(de: d)
            approbations.releverLeFormat(de: d, verdict: verdict.etat)
            let accord = approbations.enregistrement(d.id)
            return EntreePlugin(decouvert: d, approbation: verdict.etat, empreinte: verdict.empreinte, probleme: verdict.probleme,
                                alerteEchec: accord?.alerteEchec ?? false, versionApprouvee: accord?.version,
                                capacitesApprouvees: accord?.capacites,
                                formatCapacitesApprouvees: accord?.formatCapacites ?? CapacitesPlugin.formatCourant,
                                origine: InstallationCatalogue.lireMarque(dossier: d.dossier).origine, publicationApprouvee: accord?.publication)
        }
    }

    /// Le modèle du processus : le vrai (dossier et registre de la personne), ou, avec `--demo-plugins`, un
    /// jeu FICTIF de bout en bout (`DemoPlugins`) qui ne touche ni ses plugins ni son registre.
    static let partage: ModelePlugins = DemoPlugins.demandee() ? DemoPlugins.modele() : ModelePlugins()

    /// UNE entrée par exemplaire de plugin (`EntreePlugin.id` = `plugin#exemplaire`), les exemplaires d'un même
    /// plugin à la suite, dans l'ordre des dossiers.
    private(set) var entrees: [EntreePlugin] = []
    /// Registre illisible, écriture ratée, plugin modifié pendant l'examen : dit dans les Réglages.
    private(set) var avertissement: String?
    /// Les exemplaires que la personne a créés (`exemplaires.json`), et pourquoi le fichier n'a pas été lu en entier.
    private(set) var exemplaires = ListeExemplaires()
    private(set) var avertissementExemplaires: String?
    /// Les plugins dont la réponse est FRAÎCHE à la dernière passe. Le temps qui passe n'est pas un
    /// changement que l'observation voit : cet ensemble est réaffecté (seulement s'il change) quand un plugin se
    /// tait, et le mur se redessine en « muet » sans qu'aucun geste ne l'y pousse.
    private(set) var fraiches: Set<String> = []

    @ObservationIgnored let dossier: URL
    @ObservationIgnored private let approbations: ApprobationsPlugins
    @ObservationIgnored private let home: String
    @ObservationIgnored private let horloge: () -> Date
    @ObservationIgnored private let lecteur: Lecteur
    /// La lecture qui reçoit le CONTEXTE : l'évènement que l'hôte a reçu sur sa connexion (V1.7 bis), ce que joue le mur
    /// (V2 §2.4e). `nil` quand un essai a injecté son seul `lecteur` : rien de plus n'est passé, le plugin est lu comme
    /// d'habitude.
    @ObservationIgnored private let lecteurContexte: LecteurAvecContexte?
    /// Les connexions d'abonnement des cartes Maison (V1.7 bis) : ouvertes tant qu'une tuile est regardée, rien d'autre.
    @ObservationIgnored let abonnements: AbonnementsMaison
    /// L'instant de la dernière « connectée » de chaque exemplaire : seule une lecture COMMENCÉE après lui prouve que l'état est
    /// à jour et donne la main à la poussée.
    @ObservationIgnored private var connectesLe: [String: Date] = [:]
    /// Une relecture demandée par la connexion pendant qu'une autre était en route : elle part dès que celle-ci a rendu la main.
    /// Un évènement porte l'état ENTIER des entités affichées : le dernier remplace les précédents.
    @ObservationIgnored private var enAttente: [String: LectureEnAttente] = [:]

    struct LectureEnAttente: Equatable {
        /// `nil` : relecture entière (après une connexion), sans évènement.
        var evenement: Data?
    }
    @ObservationIgnored private let examinateur: Examinateur
    /// Le trousseau des jetons de plugin (V1 §1.2). Les essais y mettent un autre préfixe de service.
    @ObservationIgnored let jetons: JetonsPlugin
    /// Les autorisations OAuth en cours des exemplaires (« Se connecter », V2 §2.4f), sur LES connexions de ces jetons.
    let connexionsExemplaires: ConnexionsExemplaires
    /// Numéro de la dernière découverte DEMANDÉE, et de la dernière PUBLIÉE : seule la plus récente publie.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var generationPubliee = 0
    @ObservationIgnored private var derniereDecouverte: Task<Void, Never>?
    @ObservationIgnored private var enCours: Set<String> = []
    /// La lecture en route de chaque plugin, annulable : désactiver, refuser, oublier ou suspendre un plugin
    /// ANNULE sa lecture (revue Codex du 09/11) — dans la file du limiteur elle en sort sans rien lancer, en route
    /// elle tue le groupe du plugin. Le numéro distingue une lecture annulée de celle qui l'a remplacée.
    @ObservationIgnored private var lectures: [String: (numero: Int, tache: Task<Result<ReponsePlugin, EchecLecturePlugin>, Never>)] = [:]
    @ObservationIgnored private var numeroLecture = 0
    /// Les commandes dont une requête est en route (`exemplaire|commande|entité`) : un second toucher n'en lance pas une autre.
    /// L'entité n'en fait partie que pour une commande sur l'élément touché : elle pilote vingt lampes, et l'une n'attend pas
    /// l'autre. Une commande ordinaire envoie la même chose quel que soit l'élément qui la cite : une seule à la fois.
    @ObservationIgnored private var commandesEnVol: Set<String> = []
    /// La confirmation qui attend la réponse de la personne (`ConfirmationHote`), montrée par `RootView`. Une à la fois.
    private(set) var confirmation: DemandeConfirmation?
    @ObservationIgnored private var reponseAttendue: CheckedContinuation<(accord: Bool, nePlusDemander: Bool), Never>?
    @ObservationIgnored private var numeroConfirmation = 0
    @ObservationIgnored private var confirmationPosee = ContinuousClock.now
    /// Un oui plus rapide que cela n'a pas été lu : le bouton est apparu sous un doigt déjà en route (double toucher).
    @ObservationIgnored var delaiAvantOui: Duration = .milliseconds(500)
    /// Une question restée sans réponse vaut non : sur un mur, personne ne sait qui touchera l'écran dans une heure.
    @ObservationIgnored var delaiConfirmation: Duration = .seconds(30)
    /// Les gestes que chaque exemplaire (`plugin#exemplaire`) fait sans question, parce que la personne l'a voulu.
    private(set) var sansQuestion: [String: Set<GesteRetenu>] = [:]
    @ObservationIgnored private let magasinConfirmations: MagasinConfirmations
    /// Le nombre d'écritures du registre des autorisations depuis le lancement, avancé de façon SYNCHRONE à chacune
    /// (`ecrire`, `approuver`), sur le fil principal, avant que le registre soit touché.
    ///
    /// Pourquoi : « Désactiver » écrit le registre, PUIS relance un examen hors du fil principal ; entre les deux, l'état
    /// publié (`entrees`) date encore d'avant. Une commande dont la préparation attendait (rafraîchissement OAuth, jusqu'à
    /// 10 s) refaisait son filtre dans cet intervalle et lisait l'accord ANCIEN. `lancerCommande` capture ce compteur
    /// avant de préparer et le compare juste avant d'envoyer : s'il a bougé, une décision de la personne est passée par là
    /// et rien ne part (re-revue Codex de 19e6b1d). Global à dessein : un refus de trop vaut mieux qu'un ordre de trop.
    @ObservationIgnored private(set) var ecrituresRegistre = 0
    /// L'envoi d'une requête de commande : le vrai (`ExecutionCommandePlugin.executer`, session des sondes), ou un faux
    /// que les essais posent pour ne pas ouvrir de socket (le réseau est prouvé, contre un serveur de boucle locale, par
    /// les essais du moteur). Ne se règle qu'ici : aucun réglage de la personne ne le change.
    @ObservationIgnored var executeurCommande: @Sendable (RequeteCommande) async -> Result<Void, EchecCommande> = { r in
        await ExecutionCommandePlugin.executer(r)
    }
    /// La formation d'une requête de commande (trousseau, rafraîchissement OAuth) : la vraie, ou une que les essais
    /// retiennent pour changer le plugin PENDANT qu'elle attend. Ne se règle qu'ici, comme l'envoi.
    /// Le dernier argument est l'entité de l'élément touché.
    @ObservationIgnored var preparateurCommande: @Sendable (CommandePlugin, ManifestePlugin, ExemplairePlugin, JetonsPlugin, Double?, String?)
        async -> Result<RequeteCommande, EchecCommande> = { c, m, e, j, g, entite in
            await ExecutionCommandePlugin.preparerConnecte(c, manifeste: m, exemplaire: e, jetons: j, geste: g, entite: entite)
        }
    /// Appelé au début de chaque passe de la boucle : le mode démo y renouvelle ses fichiers de données.
    @ObservationIgnored var entretien: (@MainActor () -> Void)?
    /// La variante de lampe préférée de chaque exemplaire (V1.7, Réglages).
    @ObservationIgnored let variantesMaison = VariantesMaison()
    /// L'état vivant des cartes Maison, un par exemplaire : il dure plus longtemps que la vue, refaite à chaque réponse.
    @ObservationIgnored private var maisons: [String: (etat: EtatMaison, envoyeur: EnvoyeurMaison)] = [:]
    /// Hors du dossier des plugins : un plugin ne l'a pas sous la main.
    @ObservationIgnored let registre: URL
    /// `exemplaires.json`, à côté du registre (donc dans le dossier de test d'un test qui passe son registre).
    @ObservationIgnored private let magasinExemplaires: MagasinExemplaires
    /// `couleurs-scenes.json` (V1.7 bis), à côté du registre : ce que chaque scène a donné à ses lampes. Un cache, jamais
    /// `state.json`. Écrit hors du fil principal, un fichier à la fois (`fileEcritureCouleurs`).
    @ObservationIgnored private let magasinCouleurs: MagasinCouleursScenes
    @ObservationIgnored private let fileEcritureCouleurs = DispatchQueue(label: "atelier.dashboard.couleurs-scenes", qos: .utility)
    /// La seconde relecture de chaque exemplaire après un ordre (`programmerSecondeRelecture`) : un ordre de plus l'avance, il
    /// n'en lance pas deux. Le délai se règle pour les essais.
    @ObservationIgnored private var relecturesDifferees: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var delaiSecondeRelecture: Duration = .seconds(2)
    /// Le dernier examen des dossiers (UNE entrée par plugin, sans exemplaire) : un exemplaire créé, modifié ou
    /// retiré se republie sans relire ni hacher le disque.
    @ObservationIgnored private var dernierExamen: [EntreePlugin] = []
    /// Où copier `exemplaires.json` avant la première écriture quand il a été trouvé illisible.
    @ObservationIgnored private var copieAvantEcritureExemplaires: URL?
    /// De qui vient chaque plugin ; ce que la bibliothèque a posé est noté par l'app à côté du registre (`RegistrePoses`).
    @ObservationIgnored let provenances: ProvenancesPlugins
    var poses: RegistrePoses { provenances.poses }
    @ObservationIgnored private let notesAjout: MagasinNotesAjout
    /// Les parcours d'ajout que l'app précédente n'a pas finis (`nil` : une note illisible), jusqu'à ce qu'ils soient défaits.
    @ObservationIgnored private var aDefaire: [String: NoteAjout?] = [:]
    /// Ceux dont l'accord est déjà défait.
    @ObservationIgnored private var accordsDefaits: Set<String> = []
    @ObservationIgnored private var reprise: Task<Void, Never>?
    @ObservationIgnored private var notation: Task<Void, Never>?

    init(dossier: URL = DecouvertePlugins.dossierParDefaut(),
         registre: URL = DecouvertePlugins.registreParDefaut(),
         exemplaires magasin: MagasinExemplaires? = nil,
         couleursScenes: MagasinCouleursScenes? = nil,
         home: String = NSHomeDirectory(),
         horloge: @escaping () -> Date = Date.init,
         jetons: JetonsPlugin = .production,
         lecteur: Lecteur? = nil,
         lecteurContexte: LecteurAvecContexte? = nil,
         fabriqueAbonnement: FabriqueTransport? = nil,
         delaiAntirebondAbonnement: TimeInterval = AntireboundEvenements.delaiParDefaut,
         navigateur: (@Sendable (URL) async -> Bool)? = nil,
         echeanceConnexion: Duration = ClientOAuth.echeanceAutorisation,
         examinateur: @escaping Examinateur = ModelePlugins.examinerParDefaut) {
        self.dossier = dossier
        self.registre = registre
        self.magasinExemplaires = magasin
            ?? MagasinExemplaires(fichier: registre.deletingLastPathComponent().appendingPathComponent("exemplaires.json"))
        // Dans le dossier du registre, comme `exemplaires.json` : un modèle d'essai (registre à lui) n'écrit jamais dans celui de
        // production.
        self.magasinCouleurs = couleursScenes
            ?? MagasinCouleursScenes(fichier: registre.deletingLastPathComponent().appendingPathComponent("couleurs-scenes.json"))
        self.magasinConfirmations = MagasinConfirmations(
            fichier: registre.deletingLastPathComponent().appendingPathComponent("confirmations.json"))
        self.provenances = ProvenancesPlugins(
            poses: RegistrePoses(fichier: registre.deletingLastPathComponent().appendingPathComponent("plugins-poses.json")))
        self.notesAjout = MagasinNotesAjout(
            dossier: registre.deletingLastPathComponent().appendingPathComponent("ajouts-en-cours", isDirectory: true))
        self.home = home
        self.horloge = horloge
        self.jetons = jetons
        // Le navigateur de la personne par défaut ; les bancs passent un faux (aucun navigateur ne s'ouvre).
        self.connexionsExemplaires = navigateur.map {
            ConnexionsExemplaires(jetons: jetons, ouvrir: $0, echeance: echeanceConnexion)
        } ?? ConnexionsExemplaires(jetons: jetons, echeance: echeanceConnexion)
        // Le lecteur par défaut lit avec LES jetons de ce modèle : un modèle d'essai n'atteint jamais le trousseau de production.
        self.lecteur = lecteur ?? { plugin, exemplaire, approbations, home in
            await LecteurPlugin.lireApprouve(plugin, exemplaire: exemplaire, approbations: approbations, home: home, jetons: jetons)
        }
        if let lecteurContexte {
            self.lecteurContexte = lecteurContexte
        } else if lecteur == nil {
            self.lecteurContexte = { plugin, exemplaire, approbations, home, contexte in
                await LecteurPlugin.lireApprouve(plugin, exemplaire: exemplaire, approbations: approbations, home: home,
                                                 jetons: jetons, evenement: contexte.evenement, musique: contexte.musique)
            }
        } else {
            self.lecteurContexte = nil
        }
        self.abonnements = AbonnementsMaison(jetons: jetons, fabrique: fabriqueAbonnement ?? TransportURLSession.fabrique,
                                             delaiAntirebond: delaiAntirebondAbonnement)
        self.examinateur = examinateur
        self.approbations = ApprobationsPlugins(url: registre)
        self.avertissement = approbations.erreurLecture
        self.sansQuestion = magasinConfirmations.lire()
        branchementAbonnements()
        // Connecté ou déconnecté : le trousseau a changé, l'exemplaire passe de « à régler » à prêt (ou l'inverse) et se relit.
        connexionsExemplaires.apres = { [weak self] e in
            guard let self else { return }
            self.republier()
            Task { await self.lire([e.cle]) }
        }
        chargerExemplaires()
        aDefaire = notesAjout.lire()
        // Hors du mur dès la première seconde ; le reste se défait à la première découverte, avant qu'elle publie.
        enAjout = Set(aDefaire.keys)
        // Aucune découverte ici : elle hache des fichiers, et `init` tourne sur le fil principal. `boucle()` ouvre
        // par la première, et tout ce qui dépend du disque la demande avant de répondre.
    }

    // MARK: Découverte

    /// Relit le dossier et le registre, HORS du fil principal, et publie le résultat s'il est encore le plus récent.
    /// Rend la main quand un état au moins aussi récent que cet appel est publié (le sien, ou celui d'une découverte
    /// demandée entre-temps) : l'appelant relit `entrees` sans craindre une valeur d'avant sa demande.
    func decouvrir() async {
        defaireLesAccords()
        await relireLeDossier()
        await finirLaReprise()
    }

    private func relireLeDossier() async {
        generation += 1
        let g = generation
        let dossier = self.dossier, registre = approbations, examinateur = self.examinateur, provenances = self.provenances
        let tache = Task { [weak self] in
            let examens = await Task.detached(priority: .userInitiated) {
                examinateur(dossier, registre).map { e in
                    var e = e
                    e.provenance = provenances.de(e)
                    return e
                }
            }.value
            await self?.noterLesSitesDAvant(examens)
            self?.publier(examens, generation: g)
        }
        derniereDecouverte = tache
        await tache.value
        // Dépassé par une demande plus récente : son résultat à elle est le bon, on l'attend aussi.
        while generationPubliee < g, let suivante = derniereDecouverte, suivante != tache { await suivante.value }
    }

    /// Les clés rangées avant que leur site soit noté le reçoivent ici, avant que rien ne soit publié : ni lecture, ni retouche ne peut les
    /// croiser. Une fois par lancement au plus ; `noterLesSitesDAvant` sait ensuite, par le trousseau, où en est son plan.
    ///
    /// Seulement les plugins que la personne a acceptés tels qu'ils sont : un manifeste changé depuis son accord dirait lui-même vers quelle
    /// adresse part la clé.
    private func noterLesSitesDAvant(_ examens: [EntreePlugin]) async {
        if let notation { return await notation.value }
        let jetons = jetons
        // Une démonstration (son propre registre) sur le trousseau de l'app dirait « c'est fait » sans avoir vu les vrais exemplaires.
        let chezElle = !jetons.estCeluiDeProduction || registre == DecouvertePlugins.registreParDefaut()
        let acceptes = examens.filter { ($0.approbation == .approuve || $0.approbation == .desactive) && !accordEnTrop($0.pluginId) }
        let liste = acceptes.flatMap { examen in
            examen.manifeste.map { m in (exemplaires.de(plugin: examen.pluginId)).map { (exemplaire: $0, manifeste: m) } } ?? []
        }
        let t = Task.detached(priority: .userInitiated) {
            if chezElle { jetons.noterLesSitesDAvant(liste) }
        }
        notation = t
        await t.value
    }

    /// Publie un examen. Garde la dernière lecture d'un exemplaire dont le manifeste ET les réglages n'ont pas
    /// changé ; une lecture d'AVANT un changement ne vaut rien pour ce qui est approuvé et réglé maintenant.
    private func publier(_ examens: [EntreePlugin], generation g: Int) {
        // Périmé : une découverte plus récente a été demandée depuis (un geste, une approbation écrite). Publier
        // celle-ci ferait revenir en arrière.
        guard g == generation else { return }
        generationPubliee = g
        // Un accord d'un ajout jamais fini, que le registre n'a pas pu oublier (disque) : il ne vaut pas pour autant.
        dernierExamen = examens.map { e in
            guard accordEnTrop(e.pluginId) else { return e }
            var e = e
            e.approbation = .nonApprouve
            return e
        }
        republier()
    }

    // MARK: Un ajout que l'app quittée n'a pas fini (`NoteAjout`)

    private func accordEnTrop(_ id: String) -> Bool {
        guard let note = aDefaire[id], !accordsDefaits.contains(id) else { return false }
        return note?.accord != .garde
    }

    /// L'accord d'abord, avant le premier examen : rien n'est publié, lu ni posé avec lui. Une note illisible vaut un accord neuf : un
    /// plugin à relire coûte moins qu'un plugin que personne n'a fini d'accepter.
    ///
    /// Une instance de banc partage le dossier de l'app qui tourne : ce qu'elle trouve là est peut-être un ajout en train de se faire.
    private func defaireLesAccords() {
        guard !ModeBanc.actif else { return }
        for (id, note) in aDefaire where !accordsDefaits.contains(id) {
            ecrituresRegistre += 1
            do {
                switch note?.accord {
                case .neuf, nil: redemander(plugin: id); try approbations.oublier(id: id)
                case .rallume: try approbations.regler(id: id, actif: false)
                case .garde: break
                }
                accordsDefaits.insert(id)
            } catch {
                avertissement = L("Le registre des approbations n'a pas pu être écrit : \(error.localizedDescription)")
            }
        }
    }

    /// Puis ce que le parcours avait ouvert ou écrit. Ce qui résiste (disque) garde sa note et se retente à la découverte suivante.
    private func finirLaReprise() async {
        if let reprise { return await reprise.value }
        guard aDefaire.keys.contains(where: accordsDefaits.contains) else { return }
        let t = Task {
            for (id, note) in aDefaire where accordsDefaits.contains(id) {
                if let note, await !defaireCeQuiReste(note) { continue }
                // Un nouveau parcours a pu écrire la sienne pendant l'attente.
                guard aDefaire[id] != nil else { continue }
                effacerLaNote(id)
                rendreAuMur(id)
            }
            reprise = nil
        }
        reprise = t
        await t.value
    }

    private func defaireCeQuiReste(_ n: NoteAjout) async -> Bool {
        let e = ExemplairePlugin(plugin: n.plugin, id: n.exemplaire)
        for nom in n.connexions { await connexionsExemplaires.deconnecter(e, nom: nom) }
        for nom in n.jetons { jetons.effacer(plugin: n.plugin, exemplaire: n.exemplaire, nom: nom) }
        var liste = exemplaires
        guard n.exemplaireNeuf, liste.retirer(plugin: n.plugin, id: n.exemplaire) else {
            republier()
            return true
        }
        return enregistrer(liste)
    }

    /// Note l'ajout en cours, avant que son accord s'écrive. `false` : le disque refuse, et l'accord ne doit pas être donné.
    func noterAjout(_ n: NoteAjout) -> Bool {
        do { try notesAjout.ecrire(n) } catch { return false }
        // La note d'avant est remplacée : ce parcours-ci répond de tout.
        aDefaire[n.plugin] = nil
        accordsDefaits.remove(n.plugin)
        return true
    }

    func effacerLaNote(_ pluginId: String) {
        aDefaire[pluginId] = nil
        accordsDefaits.remove(pluginId)
        notesAjout.effacer(pluginId)
    }

    /// Recalcule les entrées (un par exemplaire) depuis le dernier examen et la liste des exemplaires. Aucune
    /// lecture du disque : un exemplaire créé, modifié ou retiré passe par ici sans hacher un programme.
    private func republier() {
        let anciennes = Dictionary(entrees.map { ($0.id, $0) }, uniquingKeysWith: { premier, _ in premier })
        var aReinitialiser: [String] = []
        let neuves = Self.instancier(dernierExamen, exemplaires: exemplaires, jetonsPoses: nomsDeJetonsPoses()).map { e -> EntreePlugin in
            var e = e
            if let avant = anciennes[e.id], avant.empreinte?.manifeste == e.empreinte?.manifeste,
               avant.approbation.lancable == e.approbation.lancable, avant.exemplaire == e.exemplaire,
               avant.jetonsPoses == e.jetonsPoses {
                e.lecture = avant.lecture
                e.derniereTentative = avant.derniereTentative
                e.abonnementVivant = avant.abonnementVivant
            } else if anciennes[e.id] != nil {
                // L'exemplaire a changé (manifeste, réglage, jeton, approbation) : la connexion d'avant n'est plus celle qu'il
                // faut. Elle se referme et se rouvre sur ce qui est vrai maintenant, relecture entière à la clé.
                aReinitialiser.append(e.id)
            }
            return e
        }
        defer { for id in aReinitialiser { abonnements.reinitialiser(id) } }
        // Un plugin suspendu, éteint, refusé, oublié, disparu, dont le manifeste a changé ou dont l'exemplaire a été
        // retouché n'a plus le droit de finir la lecture qu'il avait commencée.
        for id in Array(lectures.keys) {
            let apres = neuves.first { $0.id == id }
            let avant = entrees.first { $0.id == id }
            if apres?.approbation.lancable != true || apres?.empreinte?.manifeste != avant?.empreinte?.manifeste
                || apres?.exemplaire != avant?.exemplaire || apres?.jetonsPoses != avant?.jetonsPoses {
                annulerLecture(id)
            }
        }
        if neuves != entrees { entrees = neuves }
        // Les noms que les phrases pures du mur emploient (`TitresWidgets`) suivent la découverte.
        TitresWidgets.connaitre(plugins: Dictionary(entrees.compactMap { e in
            e.manifeste.map { (e.id, TitresWidgets.FichePlugin(nom: e.nomComplet, composant: $0.composant)) }
        }, uniquingKeysWith: { premier, _ in premier }))
    }

    /// Les entrées d'un examen (une par plugin) déployées par exemplaire. Pure.
    ///  - Les exemplaires que la personne a créés, dans l'ordre du fichier.
    ///  - L'exemplaire « principal » virtuel s'ajoute en tête tant qu'aucun exemplaire du même nom n'est créé ET qu'il
    ///    est prêt (un plugin sans réglage, ou dont les défauts suffisent) : c'est le plugin « tel quel » de la
    ///    version 1, qui garde sa place sur le mur.
    ///  - Rien du tout (un plugin à régler, sans exemplaire) : le principal virtuel reste, « à régler », pour que les
    ///    Réglages le montrent et que sa place sur le mur reste gardée de côté.
    ///
    /// `jetonsPoses` : pour chaque exemplaire (`plugin#exemplaire`), les noms des jetons que le trousseau détient.
    nonisolated static func instancier(_ examens: [EntreePlugin], exemplaires: ListeExemplaires,
                                       jetonsPoses: [String: Set<String>]) -> [EntreePlugin] {
        examens.flatMap { e -> [EntreePlugin] in
            let crees = exemplaires.de(plugin: e.pluginId)
            let virtuel = ExemplairePlugin.virtuel(plugin: e.pluginId)
            var liste = crees
            if !crees.contains(where: { $0.id == ExemplairePlugin.principal }) {
                let pret = e.manifeste.map { virtuel.etat(manifeste: $0, jetonsPoses: jetonsPoses[virtuel.cle] ?? []).estPret } ?? true
                if pret || crees.isEmpty { liste.insert(virtuel, at: 0) }
            }
            return liste.map { x in
                var e = e
                e.exemplaire = x
                e.jetonsPoses = jetonsPoses[x.cle] ?? []
                return e
            }
        }
    }

    /// Les NOMS des jetons posés au trousseau, par exemplaire, pour les seuls plugins qui en déclarent. Une requête
    /// d'ATTRIBUTS (la valeur n'est pas lue : jamais d'invite). `republier` n'est appelé qu'à une découverte (30 s) ou à
    /// un geste de la personne : le trousseau n'est pas interrogé à chaque tour de boucle.
    private func nomsDeJetonsPoses() -> [String: Set<String>] {
        var poses: [String: Set<String>] = [:]
        for examen in dernierExamen {
            guard let m = examen.manifeste, !m.secrets.isEmpty else { continue }
            for e in exemplaires.de(plugin: examen.pluginId) + [.virtuel(plugin: examen.pluginId)] {
                poses[e.cle] = jetons.nomsPoses(de: e, manifeste: m)
            }
        }
        return poses
    }

    // MARK: Ce que le mur en sait

    /// Les plugins en cours d'ajout (`ModeleAjoutPlugin`) : acceptés, mais inconnus du mur tant que la personne n'a pas touché
    /// « Terminer ». Le mur écrit son fichier dès qu'un plugin lui est déclaré, et lui rendrait la place d'un ancien passage.
    private(set) var enAjout: Set<String> = []

    func tenirHorsDuMur(_ pluginId: String) { enAjout.insert(pluginId) }
    func rendreAuMur(_ pluginId: String) { enAjout.remove(pluginId) }

    /// Le mur a-t-il le droit de connaître cet exemplaire ?
    func estDeclarable(_ e: EntreePlugin) -> Bool { e.estPosable && !enAjout.contains(e.pluginId) }

    /// Les plugins que le mur peut poser et leurs formes (`ModeleDispositionMur.declarer`).
    var declarations: FormesDeclarees {
        Dictionary(entrees.filter(estDeclarable).map { ($0.ref, $0.formes) }, uniquingKeysWith: { premier, _ in premier })
    }

    /// Leurs plafonds d'étirement, donnés au mur avec leurs formes.
    var plafonds: [WidgetRef: Etendue] {
        Dictionary(entrees.filter(\.estPosable).map { ($0.ref, $0.plafond) }, uniquingKeysWith: { premier, _ in premier })
    }

    /// La version installée de chaque plugin dont le manifeste est lisible, par dossier (V1.9) : ce que le mur compare à la note
    /// `version_posee` de ses places (`ModeleDispositionMur.declarer(plugins:versions:)`).
    var versionsInstallees: [String: String] {
        Dictionary(entrees.compactMap { e in e.manifeste.map { (e.pluginId, $0.version) } }, uniquingKeysWith: { premiere, _ in premiere })
    }

    /// Les plugins en échec qui ont le droit de passer devant le reste du mur (`Alertes.detecter`). Un plugin
    /// muet, coupé, suspendu ou jamais autorisé n'y est pas : l'échec se dit sur sa carte, pas sur tout le mur.
    func echecsEnAlerte(maintenant: Date? = nil) -> [WidgetRef] {
        let t = maintenant ?? horloge()
        return entrees.filter { $0.echecAutorise(maintenant: t) }.map(\.ref)
    }

    /// Les plugins posables qui ont quelque chose à dire maintenant (`PresencePlugin`) : lu par le mur par priorité pour la
    /// présence `siADire` d'un plugin.
    func ontADire(maintenant: Date? = nil) -> Set<WidgetRef> {
        let t = maintenant ?? horloge()
        return Set(entrees.filter { e in
            e.estPosable && (e.presentation(maintenant: t).map { PresencePlugin.aQuelqueChoseADire($0.affichage) } ?? false)
        }.map(\.ref))
    }

    /// L'entrée d'un exemplaire (`plugin#exemplaire`) ou, pour un identifiant SANS `#`, la première entrée du plugin
    /// (les gestes d'approbation portent sur le plugin : ses exemplaires partagent le verdict et l'empreinte).
    func entree(_ id: String) -> EntreePlugin? { entrees(de: id).first }

    /// V5 : l'accord ENREGISTRÉ d'un plugin (version, empreinte, capacités notées, interrupteur), tel que le registre le tient
    /// maintenant (lu en mémoire, sous son verrou : aucun disque). Le catalogue juge une mise à jour sur lui.
    func accord(_ pluginId: String) -> EnregistrementPlugin? { approbations.enregistrement(pluginId) }

    /// Les entrées que désigne `id` : une seule pour une clé d'exemplaire, toutes celles du plugin pour un dossier.
    func entrees(de id: String) -> [EntreePlugin] {
        id.contains("#") ? entrees.filter { $0.id == id } : entrees.filter { $0.pluginId == id }
    }

    /// Les entrées d'un plugin, dans l'ordre : le principal d'abord quand il existe.
    func exemplaires(de plugin: String) -> [EntreePlugin] { entrees.filter { $0.pluginId == plugin } }

    /// Les entrées groupées par plugin, dans l'ordre des dossiers : ce que les Réglages dessinent (une carte par
    /// plugin, puisque l'approbation est celle du plugin et non de l'exemplaire).
    var groupes: [[EntreePlugin]] {
        var ordre: [String] = []
        var parPlugin: [String: [EntreePlugin]] = [:]
        for e in entrees {
            if parPlugin[e.pluginId] == nil { ordre.append(e.pluginId) }
            parPlugin[e.pluginId, default: []].append(e)
        }
        return ordre.compactMap { parPlugin[$0] }
    }

    // MARK: Lecture

    /// La boucle du modèle (une tâche de la racine, annulée avec elle). Redécouvre toutes les 30 s, lit ce qui
    /// est dû toutes les 5 s. Tous les plugins sont lus ensemble ; les lancements `exec` se mettent en file
    /// derrière le limiteur commun (deux à la fois).
    ///
    /// App occultée : la boucle dort (`PresenceApp.boucler`), aucun plugin n'est lancé pour un mur que personne ne
    /// voit ; au retour à l'écran, une passe part aussitôt et lit tout ce qui est dû.
    func boucle(presence: PresenceApp = .partage) async {
        await decouvrir()   // la première : `init` ne découvre rien
        var derniere = horloge()
        await presence.boucler(periode: .seconds(5)) { [self] in
            entretien?()
            let maintenant = horloge()
            if maintenant.timeIntervalSince(derniere) >= 30 {
                await decouvrir()
                derniere = maintenant
            }
            await lireCeuxQuiSontDus()
            actualiserFraicheur()
        }
        // La boucle s'arrête : aucune seconde relecture ni connexion ne survit à son modèle.
        annulerRelecturesDifferees()
        abonnements.fermerTout()
    }

    /// Recalcule l'ensemble des plugins frais ; ne réaffecte que s'il a changé.
    func actualiserFraicheur() {
        let maintenant = horloge()
        let courantes = Set(entrees.compactMap { e -> String? in
            if case .donnees? = e.presentation(maintenant: maintenant)?.affichage { e.id } else { nil }
        })
        if courantes != fraiches { fraiches = courantes }
    }

    /// Une passe : lit chaque plugin approuvé dont la cadence est écoulée.
    func lireCeuxQuiSontDus() async {
        let maintenant = horloge()
        let dus = entrees.filter { $0.estDu(maintenant: maintenant) && !enCours.contains($0.id) }
        guard !dus.isEmpty else { return }
        await lire(dus.map(\.id))
    }

    /// Lit ces plugins tout de suite (après une approbation, ou « Relire » dans les Réglages). Un identifiant sans
    /// `#` désigne TOUS les exemplaires du plugin ; un exemplaire à régler n'est pas lu.
    ///
    /// `evenement` (V1.7 bis) : pour un exemplaire, l'évènement que l'hôte a reçu sur sa connexion ; le plugin `exec` le reçoit
    /// sur son entrée et rend la page SANS requête. Sans lecteur d'évènements (essai), ou pour un plugin qui n'est pas `exec`,
    /// il est sans effet : c'est une lecture ordinaire.
    func lire(_ ids: [String], evenement: [String: Data] = [:]) async {
        let maintenant = horloge()
        var travaux: [(id: String, plugin: PluginDecouvert, exemplaire: ExemplairePlugin, signature: String?, litMusique: Bool)] = []
        for id in ids.flatMap({ entrees(de: $0).map(\.id) }) where !enCours.contains(id) {
            guard let i = entrees.firstIndex(where: { $0.id == id }), entrees[i].approbation.lancable,
                  entrees[i].etatExemplaire.estPret else { continue }
            enCours.insert(id)
            entrees[i].derniereTentative = maintenant
            travaux.append((id, entrees[i].decouvert, entrees[i].exemplaire, entrees[i].empreinte?.manifeste,
                            entrees[i].litMusique))
        }
        guard !travaux.isEmpty else { return }
        let registre = approbations, racine = home, lecteur = self.lecteur, lecteurContexte = self.lecteurContexte
        let musique = lectureMusique
        // Une tâche PAR exemplaire, gardée dans `lectures` pour pouvoir l'annuler seule.
        var taches: [(id: String, numero: Int, signature: String?, tache: Task<Result<ReponsePlugin, EchecLecturePlugin>, Never>)] = []
        for t in travaux {
            let evt = evenement[t.id]
            // La musique ne part que vers un plugin qui la lit (et `entreeExec` le revérifie sur le manifeste approuvé).
            let contexte = ContexteLecture(evenement: evt, musique: t.litMusique ? musique : nil)
            let avecContexte = evt != nil || t.litMusique
            let tache = Task.detached {
                if avecContexte, let lireAvec = lecteurContexte { return await lireAvec(t.plugin, t.exemplaire, registre, racine, contexte) }
                return await lecteur(t.plugin, t.exemplaire, registre, racine)
            }
            numeroLecture += 1
            lectures[t.id] = (numeroLecture, tache)
            taches.append((t.id, numeroLecture, t.signature, tache))
        }
        let toutes = taches.map(\.tache)
        // Annulée (la boucle s'arrête), la passe annule toutes ses lectures : aucune ne survit à celui qui l'attend.
        await withTaskCancellationHandler {
            await withTaskGroup(of: (String, Int, String?, Result<ReponsePlugin, EchecLecturePlugin>).self) { groupe in
                for t in taches {
                    groupe.addTask { (t.id, t.numero, t.signature, await t.tache.value) }
                }
                for await (id, numero, signature, resultat) in groupe {
                    appliquer(resultat, a: id, numero: numero, signature: signature)
                }
            }
        } onCancel: {
            for t in toutes { t.cancel() }
        }
    }

    /// Annule la lecture en route de cet exemplaire (ou de TOUS ceux du plugin, pour un identifiant sans `#`), s'il y
    /// en a une, et libère sa place : une lecture neuve peut partir tout de suite, le résultat de l'ancienne (numéro
    /// périmé) sera jeté.
    private func annulerLecture(_ id: String) {
        let cles = id.contains("#") ? [id] : lectures.keys.filter { $0.hasPrefix("\(id)#") }
        for cle in cles {
            guard let l = lectures.removeValue(forKey: cle) else { continue }
            l.tache.cancel()
            enCours.remove(cle)
        }
    }

    private func appliquer(_ resultat: Result<ReponsePlugin, EchecLecturePlugin>, a id: String, numero: Int, signature: String?) {
        // Annulée (ou remplacée) pendant qu'elle courait : ce résultat n'est plus à nous, il ne touche à rien.
        guard lectures[id]?.numero == numero else { return }
        lectures[id] = nil
        enCours.remove(id)
        // Une relecture demandée par la connexion pendant celle-ci part maintenant, quoi que celle-ci ait rendu.
        defer { relancerEnAttente(id) }
        // Le plugin a été remplacé (manifeste changé) ou a disparu pendant la lecture : ce résultat ne
        // concerne plus ce qui est approuvé maintenant.
        guard let i = entrees.firstIndex(where: { $0.id == id }), entrees[i].empreinte?.manifeste == signature else { return }
        var lecture = entrees[i].lecture
        switch resultat {
        case .success(let reponse):
            lecture.reponse = reponse; lecture.terminee = true; lecture.echec = nil
            // V1.7 bis : une lecture COMMENCÉE après « connectée » et réussie prouve que l'état est à jour : la poussée prend
            // le relais de la cadence.
            if let connecte = connectesLe[id], let debut = entrees[i].derniereTentative, debut >= connecte {
                abonnements.marquerVivant(id)
            }
            // V1.7 bis : une scène vient d'être lancée ? Les lampes de la réponse disent les couleurs qu'elle leur a données.
            // Seulement une page déjà ouverte : une réponse que personne ne regarde n'ouvre pas d'état.
            maisons[id]?.etat.relever(elements: reponse.commandesRiches)
        case .failure(.annule):
            return
        case .failure(let echec):
            lecture.terminee = true; lecture.echec = echec.phrase
        }
        if lecture != entrees[i].lecture { entrees[i].lecture = lecture }
        actualiserFraicheur()
    }

    // MARK: Décisions de la personne

    /// Approuve CE que la personne a vu (`vue`). Si le plugin a changé pendant qu'elle le lisait, rien n'est
    /// approuvé : la fenêtre se met à jour et le dit.
    ///
    /// V1.9 : l'approbation note la version et les capacités du manifeste approuvé. Une version PLUS ANCIENNE que celle
    /// approuvée n'est approuvée qu'avec `accepterDescente` (la case « J'accepte une version plus ancienne ») : sans lui le
    /// registre refuse, rien n'est écrit, et `avertissement` dit les deux numéros.
    @discardableResult
    func approuver(_ id: String, vue: EmpreintePlugin, alerteEchec: Bool = false, accepterDescente: Bool = false) async -> Bool {
        // Le disque d'abord : l'état en mémoire date de la dernière découverte (30 s au plus), et ce que la
        // personne approuve doit être ce qui s'y trouve MAINTENANT, pas ce qui s'y trouvait. `decouvrir()` ne rend la
        // main que sur un état au moins aussi récent que cet appel, examiné hors du fil principal : l'empreinte de
        // `entree(id)` est celle du disque d'à l'instant, sans un second hachage.
        await decouvrir()
        guard let courante = entree(id) else { return false }
        guard let empreinte = courante.empreinte, empreinte == vue else {
            avertissement = L("« \(courante.nom) » a changé pendant que tu le lisais : rien n'est approuvé, relis-le.")
            return false
        }
        let nouvelles = courante.manifeste.map(CapacitesPlugin.init(manifeste:)), ancien = approbations.enregistrement(id)
        // L'auteur PROUVÉ, jamais celui que le dossier se donne : c'est lui qu'on comparera à la prochaine version.
        let publication = courante.provenance.publication.flatMap { p in
            courante.manifeste.map { PublicationApprouvee(auteur: p.auteur, source: p.source, manifeste: $0) }
        }
        ecrituresRegistre += 1
        do {
            try approbations.approuver(id: id, empreinte: empreinte, leEpoch: Int(horloge().timeIntervalSince1970),
                                       alerteEchec: alerteEchec, version: courante.manifeste?.version,
                                       capacites: nouvelles, publication: publication, accepterDescente: accepterDescente)
            avertissement = nil
            // « Ne plus demander » valait pour ce que le plugin savait faire : une commande neuve sur le même volet redemande.
            // Sans accord noté à comparer, on redemande aussi. Et il valait pour CET auteur : la question existe parce qu'un plugin
            // peut mentir sur le nom d'un appareil, et on ne sait rien de la franchise du suivant.
            let memeOrigine = switch (ancien?.publication, publication) {
            case (nil, nil): true
            case (let avant?, let neuve?): avant.memeOrigine(que: neuve)
            default: false
            }
            let evolution = ancien?.capacites.flatMap { notees in nouvelles?.evolution(depuis: CapacitesPlugin(elements: notees)) }
            switch evolution {
            case .egales?, .enBaisse?: if !memeOrigine { redemander(plugin: id) }
            case .enHausse?, nil: redemander(plugin: id)
            }
        } catch let refus as ErreurApprobation {
            avertissement = L("« \(courante.nom) » : \(refus.phrase)")
            return false
        } catch {
            avertissement = L("L'approbation n'a pas pu être enregistrée : \(error.localizedDescription)")
            return false
        }
        await decouvrir()
        Task { await lire([id]) }
        return true
    }

    func refuser(_ id: String) async {
        guard let e = entree(id), let empreinte = e.empreinte else { return }
        annulerLecture(id)
        redemander(plugin: id)
        await ecrire { try self.approbations.refuser(id: id, manifeste: empreinte.manifeste, leEpoch: Int(self.horloge().timeIntervalSince1970)) }
    }

    /// L'interrupteur d'un plugin approuvé. Sans effet sur un plugin jamais approuvé.
    func regler(_ id: String, actif: Bool) async {
        if !actif { annulerLecture(id) }
        await ecrire { try self.approbations.regler(id: id, actif: actif) }
        if actif { Task { await lire([id]) } }
    }

    /// D7 : permet (ou retire) à un plugin approuvé de passer devant le reste du mur quand il répond `fail`.
    func regler(_ id: String, alerteEchec: Bool) async {
        await ecrire { try self.approbations.regler(id: id, alerteEchec: alerteEchec) }
    }

    /// Oublie la décision : le plugin redevient « à approuver ».
    func oublier(_ id: String) async {
        annulerLecture(id)
        redemander(plugin: id)
        await ecrire { try self.approbations.oublier(id: id) }
    }

    /// Les plugins arrêtés par un retrait de la bibliothèque.
    var arrets: [String: ArretPlugin] { approbations.arrets() }
    /// Les empreintes de modules qu'elle a retirées.
    var modulesRetires: ModulesRetires? { approbations.modulesRetires() }

    /// Arrête les plugins que la bibliothèque retire : lectures, commandes en vol et connexions comprises (`republier`).
    func appliquer(_ c: ChangementsRetraits) async {
        guard !c.estVide else { return }
        await ecrire { try self.approbations.appliquer(c) }
    }

    /// Écrit la décision dans le registre (rapide, sur place), PUIS redécouvre hors du fil principal.
    private func ecrire(_ geste: () throws -> Void) async {
        ecrituresRegistre += 1   // avant le geste, dans le même tour du fil principal : cf `ecrituresRegistre`
        do { try geste(); avertissement = nil }
        catch { avertissement = L("Le registre des approbations n'a pas pu être écrit : \(error.localizedDescription)") }
        await decouvrir()
    }

    // MARK: Exemplaires (V1 §1.1)

    /// Lit `exemplaires.json` (au lancement). Illisible : liste vide, la raison est dite, le fichier est gardé à côté
    /// avant la première écriture qui l'écraserait.
    private func chargerExemplaires() {
        switch magasinExemplaires.lire() {
        case .absent:
            exemplaires = ListeExemplaires()
            avertissementExemplaires = nil
            copieAvantEcritureExemplaires = nil
        case .lu(let liste, let avertissements):
            exemplaires = ListeExemplaires(liste)
            avertissementExemplaires = avertissements.isEmpty ? nil : avertissements.joined(separator: " ")
            copieAvantEcritureExemplaires = avertissements.isEmpty ? nil : magasinExemplaires.fichierAvantReparation
        case .illisible(let raison):
            exemplaires = ListeExemplaires()
            avertissementExemplaires = L("exemplaires.json est illisible (\(raison)). Aucun exemplaire n'est repris ; le fichier est gardé tel quel.")
            copieAvantEcritureExemplaires = magasinExemplaires.fichierIllisible
        }
    }

    /// Écrit la liste ; en cas d'échec rien ne change en mémoire et la phrase le dit.
    private func enregistrer(_ liste: ListeExemplaires) -> Bool {
        do {
            try magasinExemplaires.ecrire(liste.tous, copierAvant: copieAvantEcritureExemplaires)
            copieAvantEcritureExemplaires = nil
            exemplaires = liste
            avertissementExemplaires = nil
            republier()
            return true
        } catch {
            avertissementExemplaires = L("Les exemplaires n'ont pas pu être enregistrés : \(error.localizedDescription)")
            return false
        }
    }

    /// Le manifeste du plugin (celui de n'importe lequel de ses exemplaires : ils partagent le même dossier).
    private func manifeste(du plugin: String) -> ManifestePlugin? { entrees.first { $0.pluginId == plugin }?.manifeste }

    /// Crée un exemplaire depuis ce que le formulaire a saisi (`saisies` : clé de réglage → texte du champ). Les
    /// refus sont rendus d'un coup, champ par champ ; rien n'est écrit tant qu'il en reste un. Un exemplaire créé est
    /// lu tout de suite si le plugin est approuvé.
    @discardableResult
    func ajouterExemplaire(plugin: String, nom: String, saisies: [String: String]) -> VerdictSaisie {
        guard let m = manifeste(du: plugin), m.schema >= 2 else {
            return .refuse([RefusSaisie(cle: nil, phrase: L("Ce plugin ne se règle pas : il n'a pas de réglages."))])
        }
        var pris = exemplaires.identifiants(plugin: plugin)
        // Le premier exemplaire d'un plugin qu'il faut régler PREND le nom « principal » : c'est à lui que la place
        // posée sur le mur par la version 1 (`plugin.<id>`) se rattache. Sinon « principal » reste réservé au plugin
        // tel quel (jamais un exemplaire neuf qui le masque sans le dire).
        var identifiant: String?
        let virtuel = ExemplairePlugin.virtuel(plugin: plugin)
        let posesDuVirtuel = jetons.nomsPoses(de: virtuel, manifeste: m)
        if !pris.contains(ExemplairePlugin.principal), !virtuel.etat(manifeste: m, jetonsPoses: posesDuVirtuel).estPret {
            identifiant = ExemplairePlugin.principal
        } else {
            pris.insert(ExemplairePlugin.principal)
        }
        // Un exemplaire neuf n'a aucun jeton au trousseau ; seul le « principal » peut en avoir hérité.
        let verdict = ExemplairePlugin.depuisSaisie(manifeste: m, nom: nom, saisies: saisies, id: identifiant, existants: pris,
                                                    jetonsPoses: identifiant == nil ? [] : posesDuVirtuel,
                                                    sites: identifiant == nil ? .aucun : jetons.sitesDesJetons(de: virtuel, manifeste: m))
        guard let e = verdict.exemplaire else { return verdict }
        // Les jetons d'abord : un exemplaire enregistré sans son jeton serait « à régler » alors que la personne l'a donné.
        let poses: [String]
        switch poserJetons(manifeste: m, exemplaire: e, saisies: saisies) {
        case .refuse(let refus): return .refuse(refus)
        case .poses(let noms): poses = noms
        }
        var liste = exemplaires
        do { try liste.ajouter(e) } catch {
            for nom in poses { jetons.effacer(plugin: e.plugin, exemplaire: e.id, nom: nom) }
            return .refuse([RefusSaisie(cle: nil, phrase: error.phrase)])
        }
        guard enregistrer(liste) else {
            for nom in poses { jetons.effacer(plugin: e.plugin, exemplaire: e.id, nom: nom) }
            return .refuse([RefusSaisie(cle: nil, phrase: avertissementExemplaires ?? L("Écriture impossible."))])
        }
        Task { await lire([e.cle]) }
        return verdict
    }

    /// Règle l'exemplaire du parcours d'ajout : retouché s'il existe, créé sinon. Le « principal » y naît SANS nom : la personne ajoute
    /// un plugin, elle ne nomme pas un exemplaire, et sa carte porte le nom du plugin.
    ///
    /// À part d'`ajouterExemplaire`, qui choisit lui-même l'identifiant : une connexion OAuth faite pendant le parcours a déjà rangé
    /// ses jetons sous celui-ci.
    @discardableResult
    func reglerPourLAjout(plugin: String, id: String, saisies: [String: String]) -> VerdictSaisie {
        let ancien = exemplaires.de(plugin: plugin).first { $0.id == id }
        if let ancien { return modifierExemplaire(plugin: plugin, id: id, nom: ancien.nomAffiche, garderLeNom: true, saisies: saisies) }
        guard let m = manifeste(du: plugin), m.schema >= 2 else {
            return .refuse([RefusSaisie(cle: nil, phrase: L("Ce plugin ne se règle pas : il n'a pas de réglages."))])
        }
        let dejaPoses = jetonsPoses(plugin: plugin, id: id)
        let verdict = ExemplairePlugin.depuisSaisie(manifeste: m, nom: id, saisies: saisies, id: id, existants: [], jetonsPoses: dejaPoses,
                                                    sites: sitesDesJetons(plugin: plugin, id: id))
        guard var e = verdict.exemplaire else { return verdict }
        e.nom = ""
        let poses: [String]
        switch poserJetons(manifeste: m, exemplaire: e, saisies: saisies) {
        case .refuse(let refus): return .refuse(refus)
        case .poses(let noms): poses = noms
        }
        var liste = exemplaires, refus: String?
        do { try liste.ajouter(e) } catch { refus = error.phrase }
        if refus == nil, !enregistrer(liste) { refus = avertissementExemplaires ?? L("Écriture impossible.") }
        if let refus {
            for nom in poses { jetons.effacer(plugin: plugin, exemplaire: id, nom: nom) }
            return .refuse([RefusSaisie(cle: nil, phrase: refus)])
        }
        Task { await lire([e.cle]) }
        return .accepte(e)
    }

    /// « Terminer » n'a pas abouti : l'exemplaire et ses jetons redeviennent ce qu'ils étaient (`ancien` nil : il n'y en avait pas). La clé
    /// neuve s'efface d'abord, que le fichier s'écrive ou non ; celle d'avant ne revient qu'APRÈS son adresse : à côté de l'adresse neuve,
    /// elle partirait vers un site pour lequel personne ne l'a donnée. `false` : une clé d'avant manque, elle est à recoller.
    ///
    /// À part de `retirerExemplaire`, qui vide le trousseau de l'exemplaire : une connexion faite dans ce parcours sert encore au
    /// « Terminer » suivant.
    func reprendreLAjout(plugin: String, id: String, ancien: ExemplairePlugin?, jetons avant: SauvegardeJetons) -> Bool {
        annulerLecture("\(plugin)#\(id)")
        let rienAPerdre = avant.effacer()
        var liste = exemplaires
        if let ancien { try? liste.remplacer(ancien) } else { liste.retirer(plugin: plugin, id: id) }
        let revenu = liste == exemplaires || enregistrer(liste)
        let rendus = revenu ? avant.remettre() : rienAPerdre
        republier()
        return rendus
    }

    /// La lecture d'un ESSAI (« Connecter »). Injectable : un essai de banc ne joint aucun serveur.
    typealias LecteurEssai = @Sendable (PluginDecouvert, ExemplairePlugin, ApprobationsPlugins, String, JetonsPlugin, TemoinLectures) async
        -> Result<ReponsePlugin, EchecLecturePlugin>
    @ObservationIgnored var lecteurEssai: LecteurEssai = { plugin, exemplaire, approbations, home, jetons, temoin in
        await LecteurPlugin.lireApprouve(plugin, exemplaire: exemplaire, approbations: approbations, home: home, jetons: jetons, temoin: temoin)
    }

    /// Lit UNE fois le plugin avec ce que la personne vient de taper, par le chemin de toutes les lectures (accord revérifié, mêmes sites,
    /// même délai, même plafond). Rien n'est gardé : ni les réglages, ni les jetons, ni la réponse. Rend les refus de la saisie, ou ce
    /// que la lecture a donné et ce que l'app a vu passer.
    func essayer(plugin: String, id: String, saisies: [String: String]) async
        -> Result<(resultat: Result<ReponsePlugin, EchecLecturePlugin>, constats: [TemoinLectures.Constat]), RefusDEssai> {
        guard let entree = entrees.first(where: { $0.pluginId == plugin }), let m = entree.manifeste else {
            return .failure(RefusDEssai(refus: [RefusSaisie(cle: nil, phrase: L("Ce plugin n'est plus dans ton dossier."))]))
        }
        let verdict = verdictPourLAjout(plugin: plugin, id: id, saisies: saisies)
        guard let candidat = verdict.exemplaire else { return .failure(RefusDEssai(refus: verdict.refus)) }
        let provisoires = jetons.pourUnEssai(ExemplairePlugin.jetonsSaisis(manifeste: m, saisies: saisies), de: candidat, manifeste: m)
        let lire = lecteurEssai, registre = approbations, racine = home, decouvert = entree.decouvert, temoin = TemoinLectures()
        let resultat = await Task.detached { await lire(decouvert, candidat, registre, racine, provisoires, temoin) }.value
        return .success((resultat, temoin.constats))
    }

    /// La saisie du parcours est-elle complète ? Rien n'est écrit.
    func verdictPourLAjout(plugin: String, id: String, saisies: [String: String]) -> VerdictSaisie {
        guard let m = manifeste(du: plugin) else {
            return .refuse([RefusSaisie(cle: nil, phrase: L("Ce plugin n'est plus dans ton dossier."))])
        }
        return ExemplairePlugin.depuisSaisie(manifeste: m, nom: id, saisies: saisies, id: id, existants: [],
                                             jetonsPoses: jetonsPoses(plugin: plugin, id: id), sites: sitesDesJetons(plugin: plugin, id: id))
    }

    struct RefusDEssai: Error, Equatable { let refus: [RefusSaisie] }

    /// Pose au trousseau les jetons que le formulaire a reçus. Rend les NOMS posés, ou les refus (le trousseau a refusé :
    /// ceux posés avant lui sont effacés, la personne ressaisit). Aucune phrase ne porte une valeur.
    private func poserJetons(manifeste m: ManifestePlugin, exemplaire e: ExemplairePlugin,
                             saisies: [String: String]) -> PoseDeJetons {
        var poses: [String] = []
        for (nom, valeur) in ExemplairePlugin.jetonsSaisis(manifeste: m, saisies: saisies).sorted(by: { $0.key < $1.key }) {
            if jetons.poser(valeur, nom: nom, de: e, manifeste: m) {
                poses.append(nom)
            } else {
                for deja in poses { jetons.effacer(plugin: e.plugin, exemplaire: e.id, nom: deja) }
                let libelle = m.secrets.first { $0.nom == nom }?.libelle ?? nom
                return .refuse([RefusSaisie(cle: SecretPlugin.cleDeSaisie(nom),
                                            phrase: L("Le trousseau a refusé d'enregistrer « \(libelle) » : saisis-le de nouveau. Rien n'est enregistré."))])
            }
        }
        return .poses(poses)
    }

    private enum PoseDeJetons {
        /// Les NOMS posés.
        case poses([String])
        case refuse([RefusSaisie])
    }

    /// Efface UN jeton d'un exemplaire (« Effacer » du formulaire). L'exemplaire passe « à régler » si sa lecture en a besoin.
    func effacerJeton(plugin: String, id: String, nom: String) {
        // Une connexion OAuth ne s'efface pas comme un jeton collé : « Déconnecter » (`deconnecter`) range ses jetons ailleurs.
        guard manifeste(du: plugin)?.secrets.contains(where: { $0.nom == nom && $0.oauth2 == nil }) == true else { return }
        jetons.effacer(plugin: plugin, exemplaire: id, nom: nom)
        republier()
    }

    /// « Se connecter » (V2 §2.4f) : ouvre le navigateur chez le fournisseur que l'approbation a nommé. La garde est ICI,
    /// pas seulement dans la vue : le secret doit être une connexion que le manifeste déclare, le plugin approuvé (la
    /// personne a lu « tu te connectes chez… »), et l'exemplaire enregistré (ses jetons ont une place au trousseau). La
    /// tâche est rendue pour les bancs ; `nil` : rien n'est lancé.
    @discardableResult
    func connecter(plugin: String, id: String, nom: String) -> Task<Void, Never>? {
        guard let m = manifeste(du: plugin), let s = m.secrets.first(where: { $0.nom == nom && $0.oauth2 != nil }),
              let entree = entrees.first(where: { $0.pluginId == plugin && $0.exemplaire.id == id }) else { return nil }
        switch entree.approbation {
        case .approuve, .desactive: break
        case .nonApprouve, .refuse, .suspendu, .retire: return nil
        }
        return connexionsExemplaires.connecter(entree.exemplaire, secret: s)
    }

    /// « Annuler » une connexion qui attend le navigateur.
    func annulerConnexion(plugin: String, id: String, nom: String) {
        connexionsExemplaires.annuler(ExemplairePlugin(plugin: plugin, id: id), nom: nom)
    }

    /// « Déconnecter » : les jetons de la connexion quittent le trousseau ; l'exemplaire repasse « à régler ».
    func deconnecter(plugin: String, id: String, nom: String) async {
        guard manifeste(du: plugin)?.secrets.contains(where: { $0.nom == nom && $0.oauth2 != nil }) == true else { return }
        await connexionsExemplaires.deconnecter(ExemplairePlugin(plugin: plugin, id: id), nom: nom)
    }

    /// Les noms des jetons posés pour cet exemplaire (ce que le formulaire montre : « posé » ou « à poser »).
    func jetonsPoses(plugin: String, id: String) -> Set<String> {
        guard let m = manifeste(du: plugin) else { return [] }
        return jetons.nomsPoses(de: ExemplairePlugin(plugin: plugin, id: id), manifeste: m)
    }

    /// Pour quels sites les clés posées de cet exemplaire ont été données (le formulaire redemande celle dont l'adresse change).
    func sitesDesJetons(plugin: String, id: String) -> SitesDesJetons {
        guard let m = manifeste(du: plugin) else { return .aucun }
        return jetons.sitesDesJetons(de: ExemplairePlugin(plugin: plugin, id: id), manifeste: m)
    }

    /// Retouche un exemplaire (son nom et ses valeurs ; l'identifiant et la place sur le mur ne bougent pas).
    @discardableResult
    func modifierExemplaire(plugin: String, id: String, nom: String, garderLeNom: Bool = false, saisies: [String: String]) -> VerdictSaisie {
        guard let m = manifeste(du: plugin), m.schema >= 2 else {
            return .refuse([RefusSaisie(cle: nil, phrase: L("Ce plugin ne se règle pas : il n'a pas de réglages."))])
        }
        // Des réglages qu'une version plus récente du plugin a écrits ne se retouchent pas avec le manifeste d'une plus ancienne
        // (V1.9) : ni devinés, ni réécrits. Le refus est ICI, dans le modèle, pas seulement dans la vue qui masque le bouton.
        if let stocke = exemplaires.de(plugin: plugin).first(where: { $0.id == id }),
           let phrase = stocke.etat(manifeste: m, jetonsPoses: []).phraseDeVersion(nomExemplaire: stocke.nomAffiche) {
            return .refuse([RefusSaisie(cle: nil, phrase: phrase)])
        }
        let verdict = ExemplairePlugin.depuisSaisie(manifeste: m, nom: nom, saisies: saisies, id: id, existants: [],
                                                    jetonsPoses: jetonsPoses(plugin: plugin, id: id),
                                                    sites: sitesDesJetons(plugin: plugin, id: id))
        guard var e = verdict.exemplaire else { return verdict }
        if garderLeNom { e.nom = exemplaires.de(plugin: plugin).first { $0.id == id }?.nom ?? nom }
        // Une saisie vide laisse le jeton posé tel quel ; une saisie le REMPLACE. Le jeton d'avant revient, avec son site, si la suite échoue :
        // l'exemplaire garde alors son ancienne adresse, pour laquelle le neuf n'a pas été donné.
        let avant = jetons.sauvegarder(Array(ExemplairePlugin.jetonsSaisis(manifeste: m, saisies: saisies).keys), plugin: plugin, exemplaire: id)
        if case .refuse(let refus) = poserJetons(manifeste: m, exemplaire: e, saisies: saisies) {
            avant.remettre()
            return .refuse(refus)
        }
        var liste = exemplaires
        let valeursAvant = exemplaires.de(plugin: plugin).first { $0.id == id }?.valeurs
        do { try liste.remplacer(e) } catch {
            avant.remettre()
            return .refuse([RefusSaisie(cle: nil, phrase: error.phrase)])
        }
        guard enregistrer(liste) else {
            avant.remettre()
            return .refuse([RefusSaisie(cle: nil, phrase: avertissementExemplaires ?? L("Écriture impossible."))])
        }
        // Un autre serveur a peut-être un autre « cover.garage » : ce que la personne avait accepté ne vaut plus pour lui.
        if valeursAvant != e.valeurs { redemander(exemplaire: e.cle) }
        Task { await lire([e.cle]) }
        return verdict
    }

    /// Retire un exemplaire créé : sa lecture s'arrête et son entrée disparaît. Sa place sur le mur reste gardée de
    /// côté (un exemplaire recréé sous le même nom la retrouve).
    @discardableResult
    func retirerExemplaire(plugin: String, id: String) -> Bool {
        var liste = exemplaires
        guard liste.retirer(plugin: plugin, id: id) else { return false }
        annulerLecture("\(plugin)#\(id)")
        // Les jetons de l'exemplaire partent avec lui : un trousseau ne garde pas de secret pour un exemplaire qui n'existe plus.
        // Effacés APRÈS l'écriture du fichier : si elle échoue, l'exemplaire reste et son jeton aussi.
        let manifesteDuPlugin = manifeste(du: plugin)
        guard enregistrer(liste) else { return false }
        redemander(exemplaire: "\(plugin)#\(id)")
        // Une autorisation encore ouverte dans le navigateur ne doit plus rien dire de cet exemplaire.
        connexionsExemplaires.oublier(ExemplairePlugin(plugin: plugin, id: id))
        if let m = manifesteDuPlugin {
            let toutEfface = jetons.effacerTout(de: ExemplairePlugin(plugin: plugin, id: id), manifeste: m)
            republier()
            // Le retrait n'est pas bloqué (l'exemplaire est déjà écrit hors de la liste), mais il ne s'annonce pas net quand le
            // trousseau a gardé des jetons : la personne le sait, et peut les retirer elle-même (re-revue Codex de 19e6b1d).
            if !toutEfface {
                avertissement = L("« \(plugin) » (« \(id) ») est retiré, mais ses jetons n'ont pas pu être effacés du trousseau : ")
                    + L("ils y restent, sans que plus rien ne les lise. Retire-les dans Trousseau d'accès.")
            }
        }
        return true
    }

    // MARK: Actions demandées par une réponse

    /// Le filtre, refait au TOUCHER : l'état d'approbation est relu à cet instant, jamais celui de l'arrivée de
    /// la réponse (un plugin suspendu entre-temps n'ouvre plus rien).
    func autoriserAction(_ action: ActionDemandee, pour id: String) async -> Result<OuvertureAutorisee, RefusAction> {
        await decouvrir()
        guard let e = entree(id), let m = e.manifeste else { return .failure(.pluginNonApprouve) }
        do { return .success(try FiltreActionsPlugin.evaluer(action, manifeste: m, etat: e.approbation)) }
        catch { return .failure(error) }
    }

    /// Le même filtre pour une COMMANDE, avec ou sans élément touché. Sans entité (un bouton d'action), c'est
    /// `autoriserAction`, qui refuse une commande sur l'élément touché. Avec, la commande peut en être une ; l'élément est
    /// ensuite cherché dans la réponse affichée (`elementAffiche`), et sa famille rejugée à la préparation.
    private func autoriserCommande(_ commande: String, sur entite: String?, pour id: String) async -> Result<Void, RefusAction> {
        guard entite != nil else { return await autoriserAction(.commande(id: commande), pour: id).map { _ in } }
        await decouvrir()
        guard let e = entree(id), let m = e.manifeste else { return .failure(.pluginNonApprouve) }
        do { _ = try FiltreActionsPlugin.evaluerGeste(commande: commande, manifeste: m, etat: e.approbation); return .success(()) }
        catch { return .failure(error) }
    }

    /// La réponse que CET exemplaire garde montre-t-elle un élément de cette entité, qui cite cette commande ? Sinon l'entité
    /// ne vient pas d'ici (un autre exemplaire, une réponse remplacée entre le dessin et le toucher) et rien ne part.
    private func elementAffiche(entite: String, commande: String, dans e: EntreePlugin) -> Bool {
        e.lecture.reponse?.commandesRiches.contains {
            ($0.entite?.utf8.elementsEqual(entite.utf8) ?? false) && $0.commandesCitees.contains(commande)
        } ?? false
    }

    // MARK: Commandes déclarées (V1 §1.3)

    /// Ce que devient le toucher d'un bouton de commande.
    enum VerdictCommande: Equatable {
        /// Le serveur a répondu 2xx ; le plugin est relu.
        case envoyee
        /// Le filtre, refait au toucher, refuse (plugin suspendu, commande retirée du manifeste…).
        case refusee(RefusAction)
        /// La requête n'est pas partie ou n'a pas abouti : la phrase le dit.
        case echec(EchecCommande)
        /// La personne n'a pas confirmé : rien n'est parti, et il n'y a rien à lui apprendre.
        case annulee

        /// La phrase à dire sous la carte ; `nil` quand tout s'est bien passé.
        var phrase: String? {
            switch self {
            case .envoyee, .annulee: nil
            case .refusee(let r): r.phrase
            case .echec(let e): e.phrase
            }
        }
    }

    /// Lance UNE commande déclarée, au toucher de la personne, et rien d'autre : jamais seule, jamais en boucle, jamais
    /// rejouée après un échec.
    ///
    /// Dans l'ordre : une seule requête en vol par commande et par exemplaire ; le filtre refait À CET INSTANT (état
    /// d'approbation relu, commande encore déclarée par le manifeste approuvé) ; la confirmation de la personne si l'app ne
    /// prouve pas la requête sans danger (`confirmee`) ; la requête formée hors du fil principal
    /// (le trousseau n'y est pas lu) ; envoyée UNE fois ; et, si le serveur a répondu 2xx, le plugin est relu pour que
    /// la carte montre le nouvel état. Un échec, lui, ne relit rien : la carte garde ce qu'elle savait, et le dit.
    ///
    /// `geste` (V1.7) : la valeur brute du geste de la personne pour une commande à valeur (un variateur à 63, un
    /// thermostat à 20,5). C'est l'HÔTE qui la borne et la pose sur la grille du pas (`ExecutionCommandePlugin.preparer`) ;
    /// jamais une valeur de la réponse du plugin.
    ///
    /// `entite` : l'entité de l'élément que la personne a VU et touché (`Seance….entite`), pour une commande qui pilote
    /// l'élément touché. Elle doit être celle d'un élément que cet exemplaire montre encore : sinon `elementChange`, rien ne part.
    func lancerCommande(id commandeId: String, pour id: String, geste: Double? = nil, entite: String? = nil) async -> VerdictCommande {
        let surElement = entree(id)?.manifeste?.commandes.first { $0.id == commandeId }?.surElement ?? false
        let cle = "\(id)|\(commandeId)|\(surElement ? entite ?? "" : "")"
        guard !commandesEnVol.contains(cle) else { return .echec(.dejaEnCours) }
        commandesEnVol.insert(cle)
        defer { commandesEnVol.remove(cle) }
        // Capturé AVANT le premier filtre, donc avant la préparation : toute écriture du registre depuis cet instant, pendant
        // l'un ou l'autre des filtres ou pendant l'attente de la préparation, est vue au moment d'envoyer.
        let ecrituresAvant = ecrituresRegistre

        switch await autoriserCommande(commandeId, sur: entite, pour: id) {
        case .failure(let refus): return .refusee(refus)
        case .success: break
        }
        guard let e = entree(id), let m = e.manifeste, let c = m.commandes.first(where: { $0.id == commandeId }) else {
            return .echec(.inconnue(commandeId))
        }
        if c.surElement, let entite, !elementAffiche(entite: entite, commande: commandeId, dans: e) { return .echec(.elementChange) }

        // AVANT la préparation (le trousseau n'est pas lu pour une question restée sans réponse), et avant le second filtre : ce
        // qui change pendant que la personne réfléchit (plugin suspendu, appareil retiré, réglage retouché) arrête tout, plus bas.
        switch await confirmee(c, manifeste: m, entree: e, geste: geste, entite: entite) {
        case .success(true): break
        case .success(false): return .annulee
        case .failure(let echec): return .echec(echec)
        }

        // Hors du fil principal (trousseau) ; le jeton d'une connexion OAuth (V2 §2.4f) est rafraîchi juste avant, s'il le faut.
        let exemplaire = e.exemplaire, trousseau = jetons, preparer = preparateurCommande
        let requete = await Task.detached {
            await preparer(c, m, exemplaire, trousseau, geste, entite)
        }.value
        switch requete {
        case .failure(let echec): return .echec(echec)
        case .success(let r):
            // La préparation a pu attendre (rafraîchissement OAuth, jusqu'à 10 s) : entre-temps la personne a pu suspendre
            // le plugin, le retirer, ou un autre manifeste a pu remplacer celui qui a formé la requête. Le filtre est donc
            // refait JUSTE AVANT l'envoi, et la requête ne part que si le manifeste et l'exemplaire sont restés ceux qui
            // l'ont formée (revue Codex du 25/11/2026 : elle partait sur la foi du premier verdict).
            if case .failure(let refus) = await autoriserCommande(commandeId, sur: entite, pour: id) { return .refusee(refus) }
            guard let maintenant = entree(id), maintenant.manifeste == m, maintenant.exemplaire == exemplaire else {
                return .refusee(.pluginNonApprouve)
            }
            // L'élément aussi : une relecture arrivée pendant l'attente a pu le retirer ou lui donner une autre entité.
            if c.surElement, let entite, !elementAffiche(entite: entite, commande: commandeId, dans: maintenant) {
                return .echec(.elementChange)
            }
            // Le registre a été écrit pendant la préparation : le filtre ci-dessus a pu lire l'état publié d'AVANT cette
            // écriture (son examen n'est pas encore revenu). La décision de la personne est la plus récente : rien ne part.
            guard ecrituresRegistre == ecrituresAvant else { return .refusee(.pluginNonApprouve) }
            switch await executeurCommande(r) {
            case .failure(let echec): return .echec(echec)
            case .success:
                await lire([id])
                // Le système voit parfois l'ordre à moitié (une scène change huit lampes l'une après l'autre) : une seconde
                // relecture, ~2 s plus tard, corrige la première.
                programmerSecondeRelecture(de: id)
                return .envoyee
            }
        }
    }

    // MARK: La confirmation imposée (`ConfirmationHote`)

    /// La personne accepte-t-elle que CETTE requête parte ? Vrai sans rien demander si l'app la prouve sans danger, ou si c'est un geste
    /// pour lequel elle a dit « ne plus demander ». Jugé sur la requête remplie, jamais sur ce que le plugin en dit.
    private func confirmee(_ c: CommandePlugin, manifeste m: ManifestePlugin, entree e: EntreePlugin, geste: Double?,
                           entite: String?) async -> Result<Bool, EchecCommande> {
        let apercu: ApercuCommande
        switch ExecutionCommandePlugin.apercu(c, manifeste: m, exemplaire: e.exemplaire, geste: geste, entite: entite) {
        case .success(let a): apercu = a
        case .failure(let echec): return .failure(echec)
        }
        guard let cible = CibleSensible.juger(apercu, entite: entite) else { return .success(true) }
        if let retenue = cible.retenue, sansQuestion[e.id]?.contains(retenue) == true { return .success(true) }
        guard confirmation == nil else { return .failure(.confirmationEnCours) }

        numeroConfirmation += 1
        let numero = numeroConfirmation
        // Le nom que le plugin donne à l'élément touché, seulement si c'est bien LUI que la requête vise.
        let nom = cible.entites == [entite] ? e.lecture.reponse?.commandesRiches.first { $0.entite == entite }?.libelle : nil
        let echeance = Task { [weak self, delaiConfirmation] in
            try? await Task.sleep(for: delaiConfirmation)
            if !Task.isCancelled { self?.repondre(numero, accord: false) }
        }
        defer { echeance.cancel() }
        let reponse = await withCheckedContinuation { k in
            reponseAttendue = k
            confirmationPosee = .now
            confirmation = DemandeConfirmation(id: numero, cible: cible, commande: c, nom: nom, plugin: e.nomComplet)
        }
        // Pendant la question, la personne a pu changer de serveur ou retirer son accord : son oui valait pour celui d'avant.
        if reponse.accord, reponse.nePlusDemander, let retenue = cible.retenue,
           let maintenant = entree(e.id), maintenant.exemplaire == e.exemplaire, maintenant.approbation == .approuve {
            var s = sansQuestion
            s[e.id, default: []].insert(retenue)
            retenir(s)
        }
        return .success(reponse.accord)
    }

    /// La réponse de la personne à la confirmation `id`. Une réponse à une question déjà close ne fait rien, et un oui trop rapide non
    /// plus : la question reste là, à lire.
    func repondre(_ id: Int, accord: Bool, nePlusDemander: Bool = false) {
        guard confirmation?.id == id, let k = reponseAttendue, !accord || .now - confirmationPosee >= delaiAvantOui else { return }
        confirmation = nil
        reponseAttendue = nil
        k.resume(returning: (accord, nePlusDemander))
    }

    /// L'hôte demandera-t-il confirmation pour cette commande sur cet élément ? Le « Confirmer ? » que le plugin écrit dans sa
    /// réponse serait alors une seconde question pour le même geste.
    func demandera(_ commandeId: String, pour id: String, entite: String?) -> Bool {
        guard let e = entree(id), let m = e.manifeste, let c = m.commandes.first(where: { $0.id == commandeId }), c.parametre == nil,
              case .success(let a) = ExecutionCommandePlugin.apercu(c, manifeste: m, exemplaire: e.exemplaire, entite: entite),
              let cible = CibleSensible.juger(a, entite: entite) else { return false }
        return cible.retenue.map { sansQuestion[e.id]?.contains($0) != true } ?? true
    }

    /// Redemander pour ce geste (la fiche du plugin).
    func redemander(exemplaire cle: String, geste: GesteRetenu) {
        var s = sansQuestion
        s[cle]?.remove(geste)
        retenir(s)
    }

    private func redemander(exemplaire cle: String) { retenir(sansQuestion.filter { $0.key != cle }) }
    private func redemander(plugin: String) { retenir(sansQuestion.filter { !$0.key.hasPrefix("\(plugin)#") }) }

    /// Écrit la liste. Une question de MOINS ne vaut qu'une fois écrite ; un retrait vaut tout de suite, écrit ou non.
    private func retenir(_ neuve: [String: Set<GesteRetenu>]) {
        let nette = neuve.filter { !$0.value.isEmpty }
        guard nette != sansQuestion else { return }
        do { try magasinConfirmations.ecrire(nette); sansQuestion = nette }
        catch {
            avertissement = L("Tes choix de confirmation n'ont pas pu être enregistrés : \(error.localizedDescription)")
            for cle in Array(sansQuestion.keys) {
                let reste = sansQuestion[cle, default: []].intersection(nette[cle] ?? [])
                sansQuestion[cle] = reste.isEmpty ? nil : reste
            }
        }
    }

    // MARK: Les sources de musique (V2 §2.4d)

    /// Les exemplaires qui SONT des sources de musique maintenant : approuvés, réglés, et leur manifeste approuvé remplit
    /// `musique.source@1`. Ce que Réglages › Musique propose à côté des sources intégrées.
    var sourcesMusique: [EntreePlugin] { entrees.filter(\.estSourceMusique) }

    /// Les mêmes, comme les Réglages › Musique les proposent (nom lu, gestes que le manifeste approuvé déclare).
    var sourcesMusiqueProposees: [MusiquePlan.SourcePluginProposee] {
        sourcesMusique.map { e in
            MusiquePlan.SourcePluginProposee(cle: e.id, nom: e.nomComplet,
                                             gestes: e.manifeste.map(EtatSourcePlugin.gestes(declares:)) ?? [])
        }
    }

    /// La chorégraphie que déclare le plugin SOURCE de musique choisi (tâche #73) : la lecture et la pause de SON widget.
    /// Vide pour une source intégrée, un exemplaire disparu ou qui n'est plus une source : un plugin ne décide des
    /// animations que quand c'est sa musique que le mur montre. Un plugin ne dessine rien : le décor reste celui du
    /// Dashboard, il choisit seulement l'effet parmi ceux que le Dashboard sait jouer.
    func choregraphieSource(_ cle: String?) -> ChoregraphieDeclaree {
        guard let cle, let e = entree(cle), e.id == cle, e.estSourceMusique else { return .vide }
        return e.manifeste?.choregraphie ?? .vide
    }

    /// Le relevé d'un exemplaire pour sa source de musique, à cet instant ; nil s'il n'est plus là.
    func etatSourceMusique(_ cle: String) -> EtatSourcePlugin? {
        guard let e = entree(cle), e.id == cle else { return nil }
        let maintenant = horloge()
        var fraiche: ReponsePlugin?
        if case .donnees(let r)? = e.presentation(maintenant: maintenant)?.affichage { fraiche = r }
        return EtatSourcePlugin(
            nom: e.nomComplet, estSource: e.estSourceMusique, reponseFraiche: fraiche, luUneFois: e.lecture.terminee,
            hotes: e.manifeste.map { e.exemplaire.hotesAutorises(manifeste: $0) } ?? [],
            gestes: e.manifeste.map(EtatSourcePlugin.gestes(declares:)) ?? [], instant: maintenant)
    }

    /// La source de musique d'un exemplaire, branchée sur CE modèle : relevé sur le fil principal, gestes envoyés comme le
    /// bouton d'une commande déclarée (filtre refait au toucher, une requête, relecture du plugin).
    func sourceMusique(_ cle: String) -> SourcePlugin {
        SourcePlugin(
            cle: cle,
            releve: { [weak self] in await self?.etatSourceMusique(cle) },
            envoyer: { [weak self] geste in
                guard let self else { return false }
                return await self.lancerCommande(id: geste.nomContrat, pour: cle) == .envoyee
            })
    }

    // MARK: La musique lue et commandée par les plugins (V2 §2.4e)

    /// Ce que joue le mur, posé par `AppModel` à chaque relevé (`poserMusique`) ; passé sur l'entrée des plugins qui LISENT
    /// `musique.source@1`. nil : rien ne joue, la source se tait, ou personne ne l'a encore posé.
    @ObservationIgnored private(set) var lectureMusique: LectureTransmise?
    /// Le morceau et son état (lecture / pause) au dernier relevé : ce qui, en changeant, fait relire les lecteurs.
    @ObservationIgnored private var signatureMusique: String?
    @ObservationIgnored private var relectureMusique: Task<Void, Never>?
    /// Le temps de laisser passer une rafale (trois « suivant » d'affilée font UNE relecture, du dernier morceau).
    @ObservationIgnored var delaiRelectureMusique: Duration = .seconds(1)
    /// Le geste d'une carte qui COMMANDE `musique.source@1`, branché par `RootView` sur `AppModel.commanderDepuisPlugin` (la
    /// garde des boutons du mur). Absent (essai, fenêtre de Réglages seule) : le geste se dit injoignable, rien ne part.
    @ObservationIgnored var commanderMusique: (@MainActor (CommandeMusique) async -> Bool)?

    /// Les exemplaires prêts dont le manifeste lit la musique.
    var lecteursMusique: [String] {
        entrees.filter { $0.litMusique && $0.approbation.lancable && $0.etatExemplaire.estPret }.map(\.id)
    }

    /// Ce que joue le mur vient d'être relevé. `identite` : la clé du morceau (`LectureEnCours.cle`). Les lecteurs sont relus
    /// quand le morceau change, ou passe de lecture à pause, jamais à chaque relevé : la position avance seule dans leur
    /// entrée (`LectureTransmise.json(maintenant:)`), et un plugin lancé toutes les 3 s pour une seconde de plus coûterait
    /// sans rien dire de neuf.
    func poserMusique(_ lecture: LectureTransmise?, identite: String?) {
        lectureMusique = lecture
        let signature = lecture.map { "\(identite ?? $0.titre)\u{1F}\($0.enLecture)" }
        guard signature != signatureMusique else { return }
        signatureMusique = signature
        guard !lecteursMusique.isEmpty else { return }
        relectureMusique?.cancel()
        let delai = delaiRelectureMusique
        relectureMusique = Task { [weak self] in
            try? await Task.sleep(for: delai)
            guard !Task.isCancelled, let self else { return }
            self.relectureMusique = nil
            // Un lecteur déjà en cours de lecture est relu dès qu'il rend la main (jamais deux à la fois, jamais un morceau
            // perdu) : le chemin des abonnements, qui fait exactement ça.
            await withTaskGroup(of: Void.self) { groupe in
                for id in self.lecteursMusique {
                    groupe.addTask { await self.relirePourAbonnement(id, evenement: nil) }
                }
            }
        }
    }

    /// Le geste de musique d'une carte, déjà accordé au toucher par le filtre d'actions (`autoriserAction` : le manifeste
    /// COMMANDE le point). Rend la phrase d'échec, ou nil quand le geste est parti vers la source choisie.
    func lancerGesteMusique(_ geste: CommandeMusique) async -> String? {
        guard let commander = commanderMusique else { return L("La musique du mur n'est pas joignable d'ici : rien n'est parti.") }
        return await commander(geste) ? nil : L("« \(geste.libelleBouton) » : la source de musique choisie ne prend pas ce geste.")
    }

    // MARK: Les abonnements (V1.7 bis)

    /// Branche le gestionnaire d'abonnements sur ce modèle : quoi ouvrir, que faire d'un rapport, que faire d'un changement
    /// d'état. Une fois, à la fin de l'init.
    private func branchementAbonnements() {
        abonnements.cible = { [weak self] id in
            guard let e = self?.entree(id), e.approbation.lancable, e.etatExemplaire.estPret, let m = e.manifeste, m.abonnement != nil
            else { return nil }
            return (m, e.exemplaire)
        }
        abonnements.surRapport = { [weak self] id, rapport in self?.recevoir(rapport, deLaConnexionDe: id) }
        abonnements.surEtat = { [weak self] id, etat in
            guard let self, let i = self.entrees.firstIndex(where: { $0.id == id }) else { return }
            if self.entrees[i].abonnementVivant != etat.estVivant { self.entrees[i].abonnementVivant = etat.estVivant }
            switch etat {
            case .ferme:
                // Plus personne ne regarde : ce qui attendait pour cette page n'a plus de raison de partir.
                self.connectesLe[id] = nil
                self.enAttente[id] = nil
            case .tombe, .jetonRefuse, .impossible:
                self.connectesLe[id] = nil
            case .connexion, .vivant:
                break
            }
        }
    }

    /// Ce que la connexion d'abonnement d'un exemplaire a rapporté. Aucune lecture n'est lancée ici sans le dire : « connectée »
    /// relit TOUT (l'état d'avant la connexion est inconnu), un groupe de changements relit avec son évènement.
    private func recevoir(_ rapport: PasserelleAbonnement.Rapport, deLaConnexionDe id: String) {
        switch rapport {
        case .connectee:
            connectesLe[id] = horloge()
            Task { await relirePourAbonnement(id, evenement: nil) }
        case .changements(_, let evenement):
            Task { await relirePourAbonnement(id, evenement: evenement) }
        case .deconnectee, .jetonRefuse:
            break   // l'état (`surEtat`) rend la main à la cadence du manifeste
        }
    }

    /// Relit `id` à cause de la connexion : tout de suite, ou dès que la lecture en cours aura rendu la main (jamais deux à la
    /// fois pour un exemplaire, jamais un changement perdu).
    private func relirePourAbonnement(_ id: String, evenement: Data?) async {
        if enCours.contains(id) {
            // Une relecture ENTIÈRE en attente absorbe un évènement qui arrive : elle part après les deux.
            let entiere = enAttente[id].map { $0.evenement == nil } ?? false
            enAttente[id] = LectureEnAttente(evenement: entiere ? nil : evenement)
            return
        }
        await lire([id], evenement: evenement.map { [id: $0] } ?? [:])
    }

    private func relancerEnAttente(_ id: String) {
        guard let a = enAttente.removeValue(forKey: id) else { return }
        Task { await relirePourAbonnement(id, evenement: a.evenement) }
    }

    /// Une tuile Maison de cet exemplaire est (ou n'est plus) regardée, et affiche ces entités.
    func presenceMaison(_ id: String, jeton: UUID, _ p: PresenceMaison) {
        abonnements.presence(id, jeton: jeton, p)
    }

    /// La seconde relecture d'un exemplaire après un ordre (V1.7 bis : toute la page suit le réel). Une tâche par exemplaire :
    /// un ordre de plus REPART du début de la fenêtre (la relecture suit le DERNIER ordre), il n'en lance jamais deux. Elle ne
    /// lit que si rien n'est déjà en route (`lire` ignore un exemplaire en cours) et s'éteint avec le modèle.
    func programmerSecondeRelecture(de id: String) {
        relecturesDifferees[id]?.cancel()
        let delai = delaiSecondeRelecture
        relecturesDifferees[id] = Task { [weak self] in
            try? await Task.sleep(for: delai)
            guard !Task.isCancelled, let self else { return }
            self.relecturesDifferees[id] = nil
            await self.lire([id])
        }
    }

    /// Annule les secondes relectures en attente (la boucle s'arrête, la fenêtre se ferme).
    func annulerRelecturesDifferees() {
        for t in relecturesDifferees.values { t.cancel() }
        relecturesDifferees.removeAll()
        relectureMusique?.cancel()
        relectureMusique = nil
    }

    // MARK: La page Maison (V1.7)

    /// L'état vivant et l'envoyeur de la carte Maison de cet exemplaire, créés au premier besoin. L'envoyeur passe par
    /// `lancerCommande` : le filtre est donc refait au toucher, une requête à la fois par commande.
    func maison(pour id: String) -> (etat: EtatMaison, envoyeur: EnvoyeurMaison) {
        if let m = maisons[id] { return m }
        let etat = EtatMaison()
        // Les couleurs que les scènes de cet exemplaire ont données à leurs lampes, relevées lors d'une session précédente :
        // lues une fois (un petit fichier), puis écrites hors du fil principal à chaque changement.
        etat.charger(memoire: magasinCouleurs.lire(instance: id))
        let magasin = magasinCouleurs, file = fileEcritureCouleurs
        etat.surMemoire = { memoire in file.async { magasin.ecrire(instance: id, memoire) } }
        let envoyeur = EnvoyeurMaison(etat: etat) { [weak self] commande, geste, entite in
            guard let self else { return .echec(.inconnue(commande)) }
            return await self.lancerCommande(id: commande, pour: id, geste: geste, entite: entite)
        }
        envoyeur.lHoteDemandera = { [weak self] commande, entite in self?.demandera(commande, pour: id, entite: entite) ?? false }
        maisons[id] = (etat, envoyeur)
        return (etat, envoyeur)
    }

    /// Le pas d'une commande de réglage (celui de son paramètre au manifeste), arrondi à l'entier ; 1 pour un bouton ou une
    /// commande inconnue.
    func pasDeCommande(_ commande: String, pour id: String) -> Int {
        guard let c = entree(id)?.manifeste?.commandes.first(where: { $0.id == commande }), let forme = c.parametre?.forme else { return 1 }
        return max(1, Int(forme.pas.rounded()))
    }

    /// Les actions de la dernière réponse que le filtre accorde, et la phrase de chacune qu'il refuse.
    nonisolated static func trierActions(_ actions: [ActionDemandee], manifeste: ManifestePlugin, approbation: EtatApprobation)
        -> (accordees: [(ActionDemandee, OuvertureAutorisee)], refusees: [(ActionDemandee, RefusAction)]) {
        var accordees: [(ActionDemandee, OuvertureAutorisee)] = []
        var refusees: [(ActionDemandee, RefusAction)] = []
        for a in actions {
            do { accordees.append((a, try FiltreActionsPlugin.evaluer(a, manifeste: manifeste, etat: approbation))) }
            catch { refusees.append((a, error)) }
        }
        return (accordees, refusees)
    }
}

extension ActionDemandee {
    /// Le texte d'un bouton. Pour une adresse ou une application, celui que la réponse écrit (borné et assaini par le
    /// contrat). Pour une commande, celui du MANIFESTE, que la personne a approuvé : une réponse ne choisit pas ce que
    /// dit le bouton qui envoie une requête. Pour un geste de musique, le nom du geste, écrit par le Dashboard.
    func libelleDuBouton(manifeste: ManifestePlugin) -> String {
        switch self {
        case .url(let l, _), .app(let l, _): l
        case .commande(let id): manifeste.commandes.first { $0.id == id }?.libelle ?? id
        case .musique(let g): g.libelleBouton
        }
    }
}

extension CommandeMusique {
    /// Le texte du bouton d'un geste demandé par un plugin qui commande la musique.
    var libelleBouton: String {
        switch self {
        case .lecture: L("Lecture")
        case .pause: L("Pause")
        case .suivant: L("Suivant")
        case .precedent: L("Précédent")
        }
    }
}
