import SwiftUI
import MonitorEngine

// MARK: - Ce qu'une unité APPORTE au Dashboard, hors de sa tuile (P1c)
//
// Décision « unités en modules » du 30/11, phase P1c (session de reprise du 27/11/2026).
// P1b a fait déclarer aux unités leur tuile et leur carte (`ModuleUnite`). Restait, dans le cœur, tout ce qui les NOMMAIT
// encore : le carrousel (cas des agents et du serveur), l'en-tête (la pastille du serveur), la capsule de l'Ambient, les
// destinations des raccourcis, la rangée de départ et ses migrations, et l'état (`AppModel` relevait le serveur domestique,
// `DisplayState` avait un champ par unité). Chaque unité les déclare ici ; le cœur itère `RegistreUnites`.
//
// Trois déclarations sont OBLIGATOIRES, sans implémentation par défaut, comme la carte en P1b : une unité qui ne les écrit
// pas ne se conforme pas au protocole, donc ne compile pas (la troisième, `reglages`, est de P1d : voir
// `DeclarationsUnites.swift`).
//  - `page` : sa page du carrousel, ou `.aucune(raison:)`. Sans quoi une unité neuve pourrait apporter un écran plein cadre
//    qu'aucune page ne montre, ou le cœur en garderait une liste à la main.
//  - `etat` : son modèle observable ENREGISTRÉ, ou `.aucun(raison:)`. Une unité porte SON état : le cœur le relève, le
//    démarre et le pose dans l'état affiché par ce protocole, sans jamais savoir de quoi il est fait.
//
// Alternatives écartées (stack pre-flight) :
//  - garder `DashPage`/`PageInterne` fermées et brancher les unités par `#if ATELIER` : refusé par la décision du 30/11 ;
//  - un champ « état » par unité dans `DisplayState`, typé par le cœur (`var serveur: …`) : le cœur nommerait toujours les
//    types de l'atelier. `EtatsDesUnites` range des valeurs par TYPE, que chaque unité déclare dans ses fichiers.

/// Une unité du Dashboard (tuile ou non : le serveur domestique n'a qu'une page et une pastille d'en-tête).
/// `package` depuis P2b : un module privé d'autorisation musicale s'y conforme. Ce que ses exigences nomment est donc `package` au
/// niveau du TYPE seulement (le compilateur l'exige) ; leurs membres restent internes tant qu'aucun module ne les lit.
public protocol UniteDashboard: Sendable {
    /// L'identifiant de l'unité dans `RegistreVersionsNatives`.
    var idUnite: String { get }
    /// Sa page du carrousel. OBLIGATOIRE, sans défaut : voir l'en-tête.
    var page: PageUnite { get }
    /// Son état propre. OBLIGATOIRE, sans défaut : voir l'en-tête.
    @MainActor var etat: EtatUnite { get }
    /// Ce qu'elle déclare aux Réglages (P1d) : la phrase « Apporte », ses pages et leur contenu, ses connecteurs. OBLIGATOIRE,
    /// sans défaut : une unité sans page le dit (`PagesReglagesUnite.aucune`). Lu par `DeclarationsUnites`.
    var reglages: ReglagesUnite { get }

    /// Ce qu'elle pose dans l'en-tête du Dashboard, avant la pastille des services (nil : rien).
    @MainActor func elementEntete(_ c: ContexteEntete) -> AnyView?
    /// La capsule qu'elle pose en haut de l'Ambient, à côté de l'état des services (nil : rien à dire).
    func capsuleAmbient(_ d: DisplayState) -> CapsuleAmbient?
    /// Les pages et cartes qu'un raccourci de la rangée peut viser chez elle.
    var destinations: [DestinationDeclaree] { get }
    /// Les raccourcis qu'elle pose dans la rangée d'un PREMIER lancement. `fixe` : un identifiant stable (une scène sans
    /// fichier, une capture), sinon un identifiant neuf (le fichier qui va s'écrire).
    func raccourcisDeDepart(fixe: Bool) -> [Raccourci]
    /// Les migrations de contenu qu'elle joue sur `raccourcis.json` (une fois chacune, par son drapeau).
    var migrationsRaccourcis: [MigrationRaccourcisUnite] { get }
    /// La rangée tirée d'un fichier de TUILES (version 1 de `raccourcis.json`), quand elle sait la ranger (nil : non).
    func rangeeDepuisTuilesV1(_ tuiles: [[Raccourci]]) -> [Raccourci]?
    /// Le raccourci clavier GLOBAL qu'elle demande (un seul par Dashboard aujourd'hui, cf `RaccourciGlobalDuMur`).
    var raccourciGlobal: RaccourciGlobalUnite? { get }
    /// Ce qu'elle ajoute au popover de la barre des menus : boutons de la ligne d'actions, entrées du menu « … ».
    @MainActor var actionsBarreDesMenus: [ActionBarreDesMenus] { get }
    /// Le voyant qu'elle pose en haut à droite du popover (nil : rien). Il se cache seul quand il n'a rien à dire.
    @MainActor func voyantBarreDesMenus(_ settings: SettingsStore) -> AnyView?
    /// Sa tâche de fond, lancée avec l'app du mur (jamais par un banc, cf `GardeBancTests`), qui vit autant qu'elle
    /// (nil : aucune). Le canal dit à la personne ce qui échoue.
    var tacheDeFond: (@MainActor @Sendable (ToastCenter) async -> Void)? { get }
    /// Ce qu'elle pose dans le mur de DÉMONSTRATION `nom` (`ScenariosDemo` : l'aperçu des Réglages, les captures).
    /// Requis du protocole (pas seulement de l'extension) pour que l'appel par `any UniteDashboard` atteigne l'unité.
    func demo(_ nom: String, dans d: inout DisplayState)
    /// La carte détaillée du plugin `kind`, complétée (nil : la carte seule). Requis du protocole pour que l'appel par
    /// `any UniteDashboard` atteigne l'unité.
    @MainActor func habillerCartePlugin(_ carte: AnyView, kind: WidgetKind, _ c: ContexteHabillage) -> CartePluginHabillee?
}

// `package` : ces défauts servent aussi de témoins à une unité d'un autre module.
public extension UniteDashboard {
    @MainActor func elementEntete(_ c: ContexteEntete) -> AnyView? { nil }
    func capsuleAmbient(_ d: DisplayState) -> CapsuleAmbient? { nil }
    var destinations: [DestinationDeclaree] { [] }
    func raccourcisDeDepart(fixe: Bool) -> [Raccourci] { [] }
    var migrationsRaccourcis: [MigrationRaccourcisUnite] { [] }
    func rangeeDepuisTuilesV1(_ tuiles: [[Raccourci]]) -> [Raccourci]? { nil }
    var raccourciGlobal: RaccourciGlobalUnite? { nil }
    @MainActor var actionsBarreDesMenus: [ActionBarreDesMenus] { [] }
    @MainActor func voyantBarreDesMenus(_ settings: SettingsStore) -> AnyView? { nil }
    var tacheDeFond: (@MainActor @Sendable (ToastCenter) async -> Void)? { nil }
    func demo(_ nom: String, dans d: inout DisplayState) {}
    @MainActor func habillerCartePlugin(_ carte: AnyView, kind: WidgetKind, _ c: ContexteHabillage) -> CartePluginHabillee? { nil }
}

// MARK: - La barre des menus

/// Une action qu'une unité ajoute au popover de la barre des menus. Le cœur garde les siennes (Refresh, Copier, Réglages,
/// Services surveillés, Quitter) et place celles des unités entre elles, par `rang`, puis par section dans le menu « … »
/// (une ligne de séparation entre deux sections).
public struct ActionBarreDesMenus: Sendable {
    public enum Place: Sendable {
        /// Un bouton de la ligne d'actions, entre « Copier » et « Réglages ».
        case bouton
        /// Une entrée du menu « … », dans la section `section` (0 : juste après « Services surveillés… »).
        case menu(section: Int)
    }

    let place: Place
    /// L'ordre parmi les actions de même place (les unités privées : gestionnaire de secrets 0, Agents 1).
    let rang: Int
    let libelle: String
    let symbole: String
    /// L'aide au survol (nil : aucune).
    var aide: String? = nil
    /// Lue pendant le rendu du popover : un modèle observable qui change la ré-évalue.
    var desactivee: @MainActor @Sendable () -> Bool = { false }
    let action: @MainActor @Sendable (ToastCenter) -> Void

    /// `package` depuis P2d (les agents, module privé des sessions). Même signature que l'initialiseur membre à membre, qui
    /// reste interne : les appelants du cœur ne changent pas.
    public init(place: Place, rang: Int, libelle: String, symbole: String, aide: String? = nil,
                 desactivee: @escaping @MainActor @Sendable () -> Bool = { false },
                 action: @escaping @MainActor @Sendable (ToastCenter) -> Void) {
        self.place = place; self.rang = rang; self.libelle = libelle; self.symbole = symbole; self.aide = aide
        self.desactivee = desactivee; self.action = action
    }

    var section: Int? {
        switch place {
        case .menu(let s): s
        case .bouton: nil
        }
    }
}

// MARK: - La page du carrousel

/// Ce que l'unité apporte au carrousel.
public enum PageUnite: Sendable {
    /// Aucune page : la raison est écrite dans le module.
    case aucune(raison: String)
    case page(PageDuCarrousel)

    var declaree: PageDuCarrousel? {
        if case .page(let p) = self { return p }
        return nil
    }
}

/// Une page plein écran du carrousel, entre le mur (et sa page 2) et l'Ambient.
public struct PageDuCarrousel: Sendable {
    let id: DashPage
    /// Son rang parmi les pages des unités : l'ordre du carrousel ne dépend pas de l'ordre du registre.
    let rang: Int
    /// L'en-tête de la page, quand elle porte la rangée de raccourcis (ses emplacements MESURÉS).
    var entete: RangeeRaccourcisPlan.PageEntete? = nil
    /// Une saisie en cours y RETIENT la personne : la molette ne change plus de page, la bascule automatique attend.
    var retient: @MainActor @Sendable (InjectionsCartes) -> Bool = { _ in false }
    /// Elle retient seulement la bascule AUTOMATIQUE (une page qu'on lit longtemps) : la molette, le glissé et les boutons
    /// latéraux changent de page comme partout. Sans cela une page à lire bloquait la personne dessus.
    var retientLAuto: @MainActor @Sendable (InjectionsCartes) -> Bool = { _ in false }
    /// Elle a été DEMANDÉE avant que le carrousel existe (un raccourci global pendant le briefing) : il y va en apparaissant.
    var demandeeEnAttente: @MainActor @Sendable (InjectionsCartes) -> Bool = { _ in false }
    /// Toucher la tuile `kind` du mur mène à cette page, jamais à une carte.
    var tuilesQuiYMenent: [WidgetKind] = []
    let contenu: @MainActor @Sendable (ContextePage) -> AnyView

    /// `package` depuis P2d (la page Agents, module privé des sessions). Même signature que l'initialiseur membre à membre.
    public init(id: DashPage, rang: Int, entete: RangeeRaccourcisPlan.PageEntete? = nil,
                 retient: @escaping @MainActor @Sendable (InjectionsCartes) -> Bool = { _ in false },
                 retientLAuto: @escaping @MainActor @Sendable (InjectionsCartes) -> Bool = { _ in false },
                 demandeeEnAttente: @escaping @MainActor @Sendable (InjectionsCartes) -> Bool = { _ in false },
                 tuilesQuiYMenent: [WidgetKind] = [], contenu: @escaping @MainActor @Sendable (ContextePage) -> AnyView) {
        self.id = id; self.rang = rang; self.entete = entete; self.retient = retient
        self.retientLAuto = retientLAuto
        self.demandeeEnAttente = demandeeEnAttente; self.tuilesQuiYMenent = tuilesQuiYMenent; self.contenu = contenu
    }
}

/// Ce qu'une page du carrousel reçoit du cœur. `package` depuis P2d (la page Agents, module privé des sessions), avec ce
/// qu'elle en lit.
public struct ContextePage {
    public let p: Palette
    /// L'état affiché. `package` depuis P2e (la page Serveur y lit l'instantané de son unité, via une propriété de `d`).
    public let d: DisplayState
    let ns: Namespace.ID
    /// La rangée de raccourcis de l'en-tête.
    public let entete: EnteteRaccourcis
    /// Elle est regardée ET l'app est visible : seulement alors elle interroge ses sources.
    public let visible: Bool
    /// Elle est la page regardée (l'app peut être cachée).
    public let courante: Bool
    /// Une carte plein écran est ouverte par-dessus.
    public let detailOuvert: Bool
    /// Ouvre une carte plein écran.
    public let onOpen: (SourceCarte) -> Void
    /// Les modèles que les captures injectent à la place des instances de l'app.
    public let injections: InjectionsCartes
}

// MARK: - L'état propre

/// Ce que l'unité déclare de son état.
@MainActor
public enum EtatUnite {
    /// Aucun état à elle : elle lit ce que le cœur sait déjà (ou rien). La raison est écrite dans le module.
    case aucun(raison: String)
    /// Son modèle observable, à elle : le cœur le démarre, le relève et le pose dans l'état affiché.
    case modele(any ModeleDUnite)

    var modele: (any ModeleDUnite)? {
        if case .modele(let m) = self { return m }
        return nil
    }
}

/// Le modèle observable d'une unité (`@Observable`, sur le fil principal). Sa valeur affichée vit dans `DisplayState.unites`,
/// rangée par TYPE : le mur, les alertes et les captures lisent un instantané, comme pour tout le reste de l'état.
@MainActor
public protocol ModeleDUnite: AnyObject {
    /// Un tour de la boucle de 10 s du mur (`AppModel.refresh`).
    func rafraichir(_ c: ContexteRafraichissement) async
    /// Pose son instantané dans l'état affiché. Lu à chaque rendu : une lecture observée.
    func poser(dans d: inout DisplayState)
    /// Le mur apparaît / disparaît (ses propres boucles).
    func demarrer()
    func arreter()
    /// L'état des conteneurs qu'elle CONNAÎT (nom → état), quand elle est joignable : les services s'y réconcilient.
    var conteneursConnus: [String: String]? { get }
    /// Ce que dit un service tombé dont elle ne connaît pas le conteneur (« introuvable côté serveur » dans le produit privé) :
    /// c'est elle qui sait OÙ vivent les conteneurs, le cœur ne le nomme pas (P3).
    var phraseConteneurIntrouvable: String { get }
    /// Échap (ou ⌘←) sans carte ouverte : ce qu'elle efface (la recherche de sa page).
    func echapSansCarte()
    /// À quel moment du tour de 10 s elle relève (`PhaseDuReleve`).
    var phase: PhaseDuReleve { get }
    /// Les rendez-vous qu'elle apporte à l'agenda du mur, à l'instant `maintenant` (nil : elle n'en apporte pas). Le cœur
    /// les fusionne avec ceux de l'agenda perso (`AssemblageRdv`), sans savoir d'où ils viennent.
    func sourceRendezVous(maintenant: Date) -> SourceRendezVous?
}

// `package` : un type PUBLIC d'un module d'unité (le démon d'une unité) adopte ce protocole ; ses témoins (ces défauts) suivent.
public extension ModeleDUnite {
    func rafraichir(_ c: ContexteRafraichissement) async {}
    func poser(dans d: inout DisplayState) {}
    func demarrer() {}
    func arreter() {}
    var conteneursConnus: [String: String]? { nil }
    var phraseConteneurIntrouvable: String { L("conteneur introuvable") }
    func echapSansCarte() {}
    var phase: PhaseDuReleve { .services }
    func sourceRendezVous(maintenant: Date) -> SourceRendezVous? { nil }
}

/// Le moment du tour de 10 s (`AppModel.refresh`) où un modèle d'unité relève, dans cet ordre. L'ordre n'est pas celui du
/// registre : c'est celui qu'avait la boucle quand elle nommait les unités (P1d), et le résumé du réveil en dépend.
public enum PhaseDuReleve: Sendable, CaseIterable {
    /// Avec l'agenda perso, AVANT les services : le résumé du réveil n'attend que l'agenda et la première réconciliation
    /// des services, jamais le serveur domestique (12 s de délai, plus le SSH).
    case agenda
    /// Avec les services : un relevé qui les réconcilie (les conteneurs du serveur domestique).
    case services
    /// Après la confirmation des services : ce que le résumé du réveil n'attend pas (la caisse).
    case fin
}

/// Les rendez-vous qu'une unité apporte à l'agenda du mur, et ce qu'elle sait de sa lecture.
public struct SourceRendezVous: Equatable, Sendable {
    /// La liste gardée, nil = elle ne doit plus être montrée (jamais lue, source changée sans succès, trop vieille).
    let liste: [Appointment]?
    /// Son secret existe : seule une source configurée compte pour « l'agenda est-il lu ? ».
    let configuree: Bool
    /// `Relecture.lectureConnue` : nil = jamais tentée, true = une liste valable, false = tentée sans liste valable.
    let lecture: Bool?
    /// Le connecteur RETIRÉ dont elle a besoin (la tuile dit « Connexion à … retirée »), nil = rien de retiré.
    let retrait: IdConnecteur?
    /// La catégorie de ses rendez-vous (P3) : la fusion la pose sur chacun, l'affichage la lit (pastille, mot).
    let categorie: CategorieRdv

    /// `package` depuis P2c : c'est par elle qu'une unité d'un module séparé (les rendez-vous de l'atelier) entre dans la
    /// fusion de l'agenda, jamais par son nom. La catégorie est OBLIGATOIRE : une source dit ce qu'elle apporte.
    public init(liste: [Appointment]?, configuree: Bool, lecture: Bool?, retrait: IdConnecteur?, categorie: CategorieRdv) {
        self.liste = liste; self.configuree = configuree; self.lecture = lecture; self.retrait = retrait
        self.categorie = categorie
    }
}

/// Ce que la boucle du mur prête à un modèle d'unité pendant son relevé.
public struct ContexteRafraichissement {
    /// Republie les services (réconciliés avec ce que les unités connaissent À CET INSTANT). `package` depuis P2e (le
    /// relevé du serveur, dans son module privé, les republie autour de son SSH), comme `confirmerServices`.
    public let publierServices: @MainActor () -> Void
    /// Les états des services sont confirmés (le briefing peut les dire).
    public let confirmerServices: @MainActor () -> Void
    /// Le premier tour : une source lente y est ATTENDUE (le premier affichage est complet), ensuite elle tourne à côté
    /// (`LectureLente`).
    public var premierTour = false
    /// Des rendez-vous viennent d'être relus : le cœur recompose l'agenda du mur.
    public var rendezVousRelus: @MainActor () -> Void = {}
}

/// Une source lente relue à SON rythme (`Relecture`), jamais deux lectures en vol. Au premier tour on attend sa lecture ;
/// ensuite elle tourne à côté, et le tour (horloge, services, serveur) ne l'attend jamais : une source qui traîne ne fige
/// plus le reste. La règle d'`AppModel.relire`, pour les modèles des unités.
@MainActor
public final class LectureLente {
    private(set) var enVol = false

    /// `package` depuis P2c : le modèle d'une unité d'un module séparé (la caisse) relève par elle.
    public init() {}

    public func lancer(premierTour: Bool, _ travail: @escaping @MainActor () async -> Void) async {
        guard !enVol else { return }
        enVol = true
        if premierTour {
            await travail()
            enVol = false
        } else {
            Task { [weak self] in
                await travail()
                self?.enVol = false
            }
        }
    }
}

/// L'instantané d'une unité dans `DisplayState` : une valeur, comparable (le mur ne se redessine que s'il change).
public protocol EtatAffiche: Sendable, Equatable {}

extension EtatAffiche {
    fileprivate func egal(_ autre: any EtatAffiche) -> Bool { (autre as? Self) == self }
}

/// Les instantanés des unités, rangés par TYPE (chaque unité déclare le sien et son accesseur dans ses fichiers).
public struct EtatsDesUnites: Equatable, Sendable {
    private var valeurs: [ObjectIdentifier: any EtatAffiche] = [:]

    public subscript<T: EtatAffiche>(_ type: T.Type) -> T? {
        get { valeurs[ObjectIdentifier(type)] as? T }
        set { valeurs[ObjectIdentifier(type)] = newValue }
    }

    public static func == (a: Self, b: Self) -> Bool {
        a.valeurs.count == b.valeurs.count
            && a.valeurs.allSatisfy { cle, v in b.valeurs[cle].map { v.egal($0) } ?? false }
    }
}

// MARK: - La carte d'un plugin, habillée

/// Une unité complète la carte détaillée d'un PLUGIN avec ce que le plugin ne peut pas porter (des images, des liens,
/// les outils d'une installation). La carte reçue garde son dessin et ses touchers ; l'unité choisit sa place.
public struct ContexteHabillage {
    public let p: Palette
    public let d: DisplayState
}

public struct CartePluginHabillee {
    /// Le titre quand le plugin n'est pas (ou plus) là : l'habillage, lui, a toujours quelque chose à montrer.
    let titreDeRepli: String
    let contenu: AnyView
    /// Posé sur la ligne du titre, à gauche de « Retour » (les onglets d'une page complétée).
    let enTete: AnyView?

    public init(titreDeRepli: String, contenu: AnyView, enTete: AnyView? = nil) {
        self.titreDeRepli = titreDeRepli; self.contenu = contenu; self.enTete = enTete
    }
}

// MARK: - L'en-tête et l'Ambient

/// Ce qu'un élément de l'en-tête du Dashboard reçoit. Ses champs sont `package` depuis P2e : la CASE D'EN-TÊTE
/// (`UniteDashboard.elementEntete`, P1c) est remplie par une unité d'un module séparé (la pastille CPU/RAM du serveur
/// domestique), qui y lit la palette, l'état affiché et la façon d'ouvrir sa carte.
public struct ContexteEntete {
    public let p: Palette
    public let d: DisplayState
    public let onOpen: (SourceCarte) -> Void
}

/// La teinte d'une capsule de l'Ambient. `package` depuis P2d (la capsule des agents, module privé des sessions).
public enum TeinteCapsule: Equatable, Sendable {
    /// Seul l'orange d'accent : quelqu'un attend.
    case attend
    /// L'or : une alerte à traiter.
    case alerte
    /// Discret.
    case calme
}

/// Une capsule du haut de l'Ambient : un texte, une teinte, et la page où elle mène.
public struct CapsuleAmbient: Equatable, Sendable {
    let texte: String
    let teinte: TeinteCapsule
    let page: DashPage
    /// L'aide au survol.
    let aide: String

    /// `package` depuis P2d (les agents). Même signature que l'initialiseur membre à membre.
    public init(texte: String, teinte: TeinteCapsule, page: DashPage, aide: String) {
        self.texte = texte; self.teinte = teinte; self.page = page; self.aide = aide
    }
}

// MARK: - Les raccourcis

/// Une page ou une carte qu'un raccourci peut viser, déclarée par son unité.
public struct DestinationDeclaree: Sendable {
    let page: PageInterne
    /// Identité stable du bouton de « … » tant que la personne n'a pas posé son propre raccourci.
    let dansPlus: UUID?
    /// Son rang dans la liste des Réglages (l'ordre ne dépend pas de l'ordre du registre).
    let rang: Int
    let libelle: String
    let destination: PageInterne.Destination
    let symbole: String
    /// Joué juste avant d'ouvrir : l'unité choisit l'endroit de SA carte où l'on arrive (un onglet).
    let avant: (@MainActor @Sendable () -> Void)?

    /// `package` depuis P2d (les agents, « Tout relancer »). Même signature que l'initialiseur membre à membre.
    public init(page: PageInterne, rang: Int, libelle: String, destination: PageInterne.Destination, symbole: String,
                 dansPlus: UUID? = nil, avant: (@MainActor @Sendable () -> Void)? = nil) {
        self.dansPlus = dansPlus
        self.avant = avant
        self.page = page; self.rang = rang; self.libelle = libelle; self.destination = destination; self.symbole = symbole
    }
}

/// Une migration de CONTENU de `raccourcis.json`, jouée une fois (son drapeau est écrit dans le fichier).
public struct MigrationRaccourcisUnite: Sendable {
    /// Ce qu'elle a fait de la rangée.
    public struct Issue: Sendable {
        var rangee: [Raccourci]
        var migrations: [String]
        /// Déjà jouée (son drapeau était dans le fichier) : rien n'a changé.
        var dejaJouee: Bool
        /// La phrase du journal (jamais dite à la personne : c'est un réglage de départ). nil = rien à dire.
        var phrase: String?

        /// `package` depuis P2d (« Tout relancer »). Même signature que l'initialiseur membre à membre.
        public init(rangee: [Raccourci], migrations: [String], dejaJouee: Bool, phrase: String?) {
            self.rangee = rangee; self.migrations = migrations; self.dejaJouee = dejaJouee; self.phrase = phrase
        }
    }

    let drapeau: String
    let jouer: @Sendable (_ rangee: [Raccourci], _ migrations: [String]) -> Issue

    /// `package` depuis P2d (« Tout relancer »). Même signature que l'initialiseur membre à membre.
    public init(drapeau: String, jouer: @escaping @Sendable (_ rangee: [Raccourci], _ migrations: [String]) -> Issue) {
        self.drapeau = drapeau; self.jouer = jouer
    }
}

/// Un raccourci clavier global demandé par une unité (Carbon `RegisterEventHotKey`, sans droit « Accessibilité »).
public struct RaccourciGlobalUnite: Sendable {
    /// Le code de la touche (`kVK_…`) et les modificateurs Carbon (`optionKey | cmdKey`…).
    let touche: UInt32
    let modificateurs: UInt32
    /// Sa combinaison écrite (« ⌥⌘P ») et ce qu'elle fait (« le champ « Chercher un projet » »), pour la phrase d'échec.
    let combinaison: String
    let effet: String
    let action: @MainActor @Sendable () -> Void
    /// Ce que l'unité fait de la phrase d'échec de l'enregistrement, en plus du toast du popover (le bandeau de sa page).
    var echec: @MainActor @Sendable (String) -> Void = { _ in }

    /// `package` depuis P2d (⌥⌘P des agents). Même signature que l'initialiseur membre à membre.
    public init(touche: UInt32, modificateurs: UInt32, combinaison: String, effet: String,
                 action: @escaping @MainActor @Sendable () -> Void, echec: @escaping @MainActor @Sendable (String) -> Void = { _ in }) {
        self.touche = touche; self.modificateurs = modificateurs; self.combinaison = combinaison; self.effet = effet
        self.action = action; self.echec = echec
    }
}

// MARK: - Le registre

/// Toutes les unités du Dashboard : celles du mur (`RegistreModules`) et les autres. Le cœur ne connaît que lui.
enum RegistreUnites {
    /// Celles que le produit lie (`ProduitDashboard`, P2a), dans son ordre.
    static let toutes: [any UniteDashboard] = ProduitDashboard.inscriptions.map(\.unite)

    /// Le registre des versions RESTREINT aux unités que ce produit lie (plus le thème, qui n'est pas une unité). Depuis
    /// P5.3c, le registre ne porte plus que les unités du cœur et celles que le produit inscrit (`VersionsDuProduit`) ; le
    /// filtre reste la ceinture : une unité dont la version est déclarée sans être liée n'apparaît pas dans les Réglages.
    /// Chez un produit qui lie tout ce qu'il déclare, il ne retire rien (`IdentiteDuProduitTests`).
    static let versionsDuProduit: [UniteNative] = {
        let liees = Set(toutes.map(\.idUnite))
        return RegistreVersionsNatives.unites.filter { $0.id == PlanVersions.idThemeAtelier || liees.contains($0.id) }
    }()

    /// Les pages des unités, dans l'ordre de leurs rangs.
    static var pages: [PageDuCarrousel] { toutes.compactMap(\.page.declaree).sorted { $0.rang < $1.rang } }

    static func page(_ id: DashPage) -> PageDuCarrousel? { pages.first { $0.id == id } }

    /// Les modèles d'état enregistrés, dans l'ordre du registre.
    @MainActor static var modeles: [any ModeleDUnite] { toutes.compactMap { $0.etat.modele } }

    /// L'état affiché, complété des instantanés des unités.
    @MainActor static func poser(dans d: DisplayState) -> DisplayState {
        var d = d
        for m in modeles { m.poser(dans: &d) }
        return d
    }

    /// Les destinations des raccourcis, dans l'ordre de leurs rangs.
    static var destinations: [DestinationDeclaree] { toutes.flatMap(\.destinations).sorted { $0.rang < $1.rang } }

    static func rangeeDeDepart(fixe: Bool) -> [Raccourci] { toutes.flatMap { $0.raccourcisDeDepart(fixe: fixe) } }

    static var migrationsRaccourcis: [MigrationRaccourcisUnite] { toutes.flatMap(\.migrationsRaccourcis) }

    /// La carte d'un plugin telle que la première unité qui la complète la rend (nil : personne).
    @MainActor static func habiller(_ carte: AnyView, kind: WidgetKind, _ c: ContexteHabillage) -> CartePluginHabillee? {
        toutes.lazy.compactMap { $0.habillerCartePlugin(carte, kind: kind, c) }.first
    }

    static var raccourciGlobal: RaccourciGlobalUnite? { toutes.lazy.compactMap(\.raccourciGlobal).first }

    /// Les boutons que les unités ajoutent à la ligne d'actions du popover, par rang.
    @MainActor static var boutonsBarreDesMenus: [ActionBarreDesMenus] {
        toutes.flatMap(\.actionsBarreDesMenus).filter { $0.section == nil }.sorted { $0.rang < $1.rang }
    }

    /// Les entrées que les unités ajoutent au menu « … », groupées par section (dans l'ordre), chacune par rang.
    @MainActor static var sectionsMenuBarreDesMenus: [[ActionBarreDesMenus]] {
        let entrees = toutes.flatMap(\.actionsBarreDesMenus).filter { $0.section != nil }
        return Set(entrees.compactMap(\.section)).sorted().map { s in
            entrees.filter { $0.section == s }.sorted { $0.rang < $1.rang }
        }
    }

    /// Les voyants des unités pour le popover, dans l'ordre du registre.
    @MainActor static func voyantsBarreDesMenus(_ settings: SettingsStore) -> [AnyView] {
        toutes.compactMap { $0.voyantBarreDesMenus(settings) }
    }

    /// Les tâches de fond des unités, ensemble : rend la main quand toutes sont finies (jamais, pour une surveillance).
    @MainActor static func lancerTachesDeFond(_ canal: ToastCenter) async {
        let taches = toutes.compactMap(\.tacheDeFond)
        await withTaskGroup(of: Void.self) { groupe in
            for tache in taches { groupe.addTask { await tache(canal) } }
        }
    }

    /// Le mur de démonstration `nom`, complété de ce que chaque unité y pose.
    static func demo(_ nom: String, _ d: DisplayState) -> DisplayState {
        var d = d
        for unite in toutes { unite.demo(nom, dans: &d) }
        return d
    }

    /// L'état des conteneurs que les unités connaissent, fusionné (nil : aucune ne sait rien).
    @MainActor static var conteneursConnus: [String: String]? {
        let connus = modeles.compactMap(\.conteneursConnus)
        guard !connus.isEmpty else { return nil }
        return connus.reduce(into: [:]) { $0.merge($1) { a, _ in a } }
    }

    /// La phrase d'un conteneur introuvable, dite par la première unité qui connaît des conteneurs (celle qui a parlé).
    @MainActor static var phraseConteneurIntrouvable: String { phraseIntrouvable(parmi: modeles) }

    @MainActor static func phraseIntrouvable(parmi modeles: [any ModeleDUnite]) -> String {
        modeles.first { $0.conteneursConnus != nil }?.phraseConteneurIntrouvable ?? L("conteneur introuvable")
    }
}
