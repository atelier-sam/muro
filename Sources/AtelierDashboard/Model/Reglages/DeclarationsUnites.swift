import SwiftUI
import MonitorEngine

// MARK: - Ce que chaque unité déclare aux Réglages (PLAN §1.10, D-R5 à D-R7, D-R12 ; unités en modules, P1d)
//
// Jusqu'à P1c, CE fichier nommait les unités : une table de pages, de phrases « Apporte », de connecteurs, et
// `PagesDesUnitesVue` branchait chaque page sur sa vue par un `switch`. Depuis P1d (décision « unités en modules » du 30/11,
// session de reprise du 27/11/2026), chaque unité DÉCLARE ses réglages
// (`UniteDashboard.reglages`) dans SES fichiers : ses pages et leur contenu, la phrase « Apporte », les connecteurs qu'elle
// utilise, le chemin d'autorisation qu'elle offre, les valeurs par défaut de ses réglages. Ce fichier ne fait plus que LIRE
// le registre (`RegistreUnites`) : il ne nomme aucune unité, et les plans et les vues communs (`PlanPlugins`,
// `PlanBibliotheque`, la fenêtre) gardent la même API.
//
// La déclaration est OBLIGATOIRE, sans implémentation par défaut (comme la carte en P1b, la page et l'état en P1c) : une
// unité qui ne l'écrit pas ne se conforme pas à `UniteDashboard`, donc ne compile pas. Celle qui n'a pas de page de réglages
// le DIT (`PagesReglagesUnite.aucune(raison:)`), avec sa raison écrite chez elle.
//
// ⚠ Un Dashboard publié (V4) n'embarque QUE les unités de son registre : une page, une phrase ou un connecteur d'une unité
// absente ne se déclare plus, faute d'unité pour le déclarer (`GardeDeclarationsUnitesTests`, `GardePorteeReglagesTests`).
//
// Alternatives écartées (stack pre-flight) :
//  - garder la table ici, triée par `#if ATELIER` : refusé par la décision du 30/11 (le cœur nommerait toujours l'atelier) ;
//  - un registre de pages par chaînes (`[String: (Contexte) -> AnyView]`) à côté du protocole : une page déclarée sans
//    contenu serait une clé absente découverte à l'exécution (« Ce plugin n'est plus là »), plus une erreur de compilation.

/// Ce qu'une unité déclare aux Réglages.
public struct ReglagesUnite: Sendable {
    /// La ligne « Apporte » de sa fiche et la phrase sous son nom (« un widget », « l'autorisation de Spotify »).
    let apporte: String
    /// Ses pages de réglages. Sans défaut : une unité sans page le dit.
    let pages: PagesReglagesUnite
    /// Les connecteurs qu'elle utilise (le pendant du champ `connecteurs` du manifeste d'un plugin du dossier) : elle
    /// n'embarque aucun compte, elle dit lequel elle utilise et ce qu'elle en fait (« Les plugins qui s'en servent »).
    var besoins: [BesoinConnecteur] = []
    /// Ce qu'elle demande à CE Mac, hors de tout compte (la position, le calendrier, un fichier), dans l'ordre où elle en a
    /// besoin (#72, A4). Avec les connecteurs qui ne sont pas facultatifs, c'est son « prix » (`PrixUnite`) : l'effort qu'il
    /// faut pour qu'une donnée vraie arrive, jamais la promesse de cette donnée.
    var demande: [BesoinSysteme] = []
    /// Le chemin d'autorisation qu'elle offre EN PLUS pour un connecteur (« Ré-autoriser par Echo ») : il n'existe que si
    /// elle est au registre et ajoutée.
    var reautorisation: Reautorisation? = nil
    /// Les valeurs par défaut de ses réglages dans `SettingsStore` (clé des préférences → valeur), quand rien n'est écrit.
    var defauts: [String: String] = [:]

    /// `package` depuis P2b : une unité d'un module privé séparé (autorisation musicale) déclare ses réglages. Même signature que
    /// l'initialiseur membre à membre qu'il remplace (les unités du cœur l'appellent sans changement) ; `demande` (A4) a
    /// un défaut, une unité qui ne demande rien à ce Mac ne l'écrit pas.
    public init(apporte: String, pages: PagesReglagesUnite, besoins: [BesoinConnecteur] = [],
                 demande: [BesoinSysteme] = [], reautorisation: Reautorisation? = nil, defauts: [String: String] = [:]) {
        self.apporte = apporte
        self.pages = pages
        self.besoins = besoins
        self.demande = demande
        self.reautorisation = reautorisation
        self.defauts = defauts
    }

    /// Son prix en une phrase courte (« sans compte », « la position du Mac », « Square »).
    var prix: String { PrixUnite.phrase(demande: demande, besoins: besoins) }
}

/// Les pages de réglages d'une unité.
public enum PagesReglagesUnite: Sendable {
    /// Aucune page : la raison est écrite dans l'unité.
    case aucune(raison: String)
    /// Ses pages, dans l'ordre de sa fiche.
    case pages([PageReglagesUnite])

    var declarees: [PageReglagesUnite] {
        if case .pages(let p) = self { return p }
        return []
    }
}

/// Une page de réglages qu'une unité déclare : la forme commune (`SousPageReglages`) et son contenu.
public struct PageReglagesUnite: Sendable {
    let page: SousPageReglages
    /// Son rang parmi toutes les pages déclarées : l'ordre (épreuves, captures) ne dépend pas de l'ordre du registre.
    let rang: Int
    /// Le contenu, sous le cadre commun de `PagesDesUnitesVue` (titre, « Retour aux plugins »).
    let contenu: @MainActor @Sendable (ContexteReglagesUnite) -> AnyView

    /// `package` depuis P2c : une unité d'un module séparé (la caisse) déclare sa page. Même signature que l'initialiseur
    /// membre à membre qu'il remplace.
    public init(page: SousPageReglages, rang: Int, contenu: @escaping @MainActor @Sendable (ContexteReglagesUnite) -> AnyView) {
        self.page = page; self.rang = rang; self.contenu = contenu
    }
}

/// Ce que le contenu d'une page d'unité reçoit de la fenêtre.
public struct ContexteReglagesUnite {
    public let settings: SettingsStore
    public let sources: SourcesReglages
    let modele: ModelePlugins
}

/// Un chemin d'autorisation qu'une unité offre pour un connecteur, et l'adresse qu'elle ouvre (nil : elle ne se construit
/// pas, et la fiche le dit).
public struct Reautorisation: Sendable {
    let connecteur: IdConnecteur
    let adresse: @Sendable () async -> URL?

    /// `package` : Echo (unité privée) offre le sien. Remplace l'initialiseur membre à membre, même signature.
    public init(connecteur: IdConnecteur, adresse: @escaping @Sendable () async -> URL?) {
        self.connecteur = connecteur
        self.adresse = adresse
    }
}

/// Ce que les captures injectent dans une page d'unité à la place de l'état réel de ce Mac (un démon, une liste lue sur le
/// disque), rangé par TYPE : la fenêtre ne nomme ni l'un ni l'autre, chaque page lit le sien (`InjectionsCartes`, pour les
/// réglages).
public struct InjectionsReglages {
    private var parType: [ObjectIdentifier: Any] = [:]

    init() {}

    /// Pose `valeur` pour son type (un objet, une liste…).
    mutating func poser<T>(_ valeur: T) { parType[ObjectIdentifier(T.self)] = valeur }

    /// La valeur injectée de ce type, nil = la page prend celle de l'app.
    public func valeur<T>(_ type: T.Type) -> T? { parType[ObjectIdentifier(type)] as? T }
}

/// Le lecteur des déclarations : le cœur et les plans passent par lui, jamais par une unité nommée.
public enum DeclarationsUnites {

    private static var unites: [any UniteDashboard] { RegistreUnites.toutes }

    private static func declaration(_ id: String) -> ReglagesUnite? {
        unites.first { $0.idUnite == id }?.reglages
    }

    // MARK: Pages de réglages

    /// Les pages que la fiche d'une unité propose, dans l'ordre où elle les liste.
    static func pages(pourUnite id: String) -> [SousPageReglages] {
        declaration(id)?.pages.declarees.map(\.page) ?? []
    }

    /// Toutes les pages déclarées, par rang (les épreuves et les captures les parcourent).
    static var toutesLesPages: [SousPageReglages] { pagesDeclarees.map(\.page) }

    /// La page déclarée d'identifiant `id` (et son contenu), nil = aucune unité ne la déclare.
    static func page(_ id: String) -> PageReglagesUnite? { pagesDeclarees.first { $0.page.id == id } }

    private static var pagesDeclarees: [PageReglagesUnite] {
        unites.flatMap { $0.reglages.pages.declarees }.sorted { $0.rang < $1.rang }
    }

    // MARK: Ce que l'unité apporte

    /// La ligne « Apporte » de chaque unité. `GardeDeclarationsUnitesTests` : une unité du registre (hors thème, qui a sa
    /// page) ne se livre pas sans dire ce qu'elle apporte.
    static var apporte: [String: String] {
        Dictionary(unites.map { ($0.idUnite, $0.reglages.apporte) }, uniquingKeysWith: { premier, _ in premier })
    }

    static func apporte(_ id: String) -> String? { declaration(id)?.apporte }

    // MARK: Connecteurs dont chaque unité a besoin (bibliothèque de connecteurs, 30/11)

    /// Les connecteurs déclarés, par unité (seules celles qui en déclarent). Le compte lui-même est décrit une fois dans
    /// `RegistreConnecteurs`.
    public static var besoins: [String: [BesoinConnecteur]] {
        Dictionary(unites.compactMap { u in
            let b = u.reglages.besoins
            return b.isEmpty ? nil : (u.idUnite, b)
        }, uniquingKeysWith: { premier, _ in premier })
    }

    static func besoins(pourUnite id: String) -> [BesoinConnecteur] { declaration(id)?.besoins ?? [] }

    // MARK: Le prix de chaque unité (#72, A4)

    /// Le prix de l'unité `id` ; nil : aucune unité de ce registre ne porte cet identifiant (jamais « sans compte » deviné).
    static func prix(pourUnite id: String) -> String? { declaration(id)?.prix }

    /// Le prix de chaque unité du registre, par identifiant (les épreuves parcourent toute la table).
    static var prix: [String: String] {
        Dictionary(unites.map { ($0.idUnite, $0.reglages.prix) }, uniquingKeysWith: { premier, _ in premier })
    }

    /// Le chemin d'autorisation qu'une unité offre EN PLUS pour un connecteur : connecteur → l'unité qui l'offre.
    static var reautorisation: [IdConnecteur: String] {
        Dictionary(unites.compactMap { u in u.reglages.reautorisation.map { ($0.connecteur, u.idUnite) } },
                   uniquingKeysWith: { premier, _ in premier })
    }

    /// L'adresse du chemin d'autorisation offert pour `connecteur` (nil : aucun, ou elle ne se construit pas).
    static func adresseReautorisation(_ connecteur: IdConnecteur) async -> URL? {
        guard let chemin = unites.lazy.compactMap({ $0.reglages.reautorisation }).first(where: { $0.connecteur == connecteur })
        else { return nil }
        return await chemin.adresse()
    }

    // MARK: Valeurs par défaut

    /// La valeur par défaut que l'unité déclare pour la préférence `cle` (nil : aucune ne la déclare).
    static func defaut(_ cle: String) -> String? {
        unites.lazy.compactMap { $0.reglages.defauts[cle] }.first
    }
}

/// Un connecteur qu'une unité déclare, et ce qu'elle en fait (« le CA du jour et du mois »).
public struct BesoinConnecteur: Equatable, Sendable {
    let connecteur: IdConnecteur
    let usage: String
    /// La carte vit SANS ce compte (#72, A4) : il ajoute quelque chose (les commandes Spotify, les alertes Telegram), il n'est
    /// pas son prix. Par défaut non : un connecteur déclaré est requis tant que l'unité ne dit pas le contraire, la phrase ne
    /// promet donc jamais « sans compte » par oubli.
    let facultatif: Bool
    public init(_ connecteur: IdConnecteur, usage: String, facultatif: Bool = false) {
        self.connecteur = connecteur; self.usage = usage; self.facultatif = facultatif
    }
}

/// Ce qu'une unité demande à ce Mac, hors de tout compte (#72, A4). Pas d'énumération à côté de `ModuleUnite` (revue
/// d'ingénierie du 03/12, MED 11) : les comptes restent des `BesoinConnecteur`, ceci ne nomme que ce qui n'en est pas un.
public enum BesoinSysteme: Equatable, Sendable {
    /// La position de ce Mac (Service de localisation), ou une ville tapée à la place.
    case positionDuMac
    /// L'accès au calendrier de ce Mac.
    case calendrier
    /// Un fichier que la personne écrit elle-même : « un fichier de services ».
    case fichier(String)
    /// Une clé d'accès collée à la main, qui n'est pas un compte révocable de la bibliothèque : « une clé d'accès au serveur ».
    case cle(String)

    var phrase: String {
        switch self {
        case .positionDuMac: L("la position du Mac")
        case .calendrier: L("ton calendrier")
        case .fichier(let nom): L("un fichier de \(nom)")
        case .cle(let nom): L("une clé \(nom)")
        }
    }
}

/// Le prix d'une carte en une phrase courte, en EFFORT (ressenti §5, passe adverse : « marche tout de suite » promettait une
/// donnée que le Mac n'a pas si rien ne joue). Pur : le bac de l'arrangeur le lit (A4), l'accueil le lira (A6).
enum PrixUnite {
    /// Ce que dit une unité qui ne demande rien : ni compte, ni rien à ce Mac.
    static let sansCompte = L("sans compte")

    /// Ce que ce Mac demande d'abord (dans l'ordre déclaré), puis les comptes requis. Rien des deux : « sans compte ».
    static func phrase(demande: [BesoinSysteme], besoins: [BesoinConnecteur],
                       nom: (IdConnecteur) -> String = nomConnecteur) -> String {
        let termes = demande.map(\.phrase) + besoins.filter { !$0.facultatif }.map { nom($0.connecteur) }
        return joindre(sansDoublon(termes))
    }

    /// Le prix d'un plugin du dossier : les connecteurs de son manifeste (contrat v2), par leur nom ; aucun : « sans compte ».
    static func phrase(connecteursPlugin ids: [String], nom: (IdConnecteur) -> String = nomConnecteur) -> String {
        joindre(sansDoublon(ids.map { nom(IdConnecteur($0)) }))
    }

    /// Le nom que la personne lit (« Home Assistant ») : celui du registre, même pour un compte que ce produit ne livre pas
    /// (le prix reste vrai), sinon l'identifiant tel quel, jamais rien.
    static func nomConnecteur(_ id: IdConnecteur) -> String {
        (RegistreConnecteurs.connecteur(id) ?? RegistreConnecteurs.duCoeur.first { $0.id == id })?.nom ?? id.rawValue
    }

    /// « A », « A et B », « A, B et C ». Vide : « sans compte ».
    static func joindre(_ termes: [String]) -> String {
        switch termes.count {
        case 0: sansCompte
        case 1: termes[0]
        default: termes.dropLast().joined(separator: ", ") + L(" et ") + termes[termes.count - 1]
        }
    }

    private static func sansDoublon(_ termes: [String]) -> [String] {
        var vus = Set<String>()
        return termes.filter { vus.insert($0).inserted }
    }
}
