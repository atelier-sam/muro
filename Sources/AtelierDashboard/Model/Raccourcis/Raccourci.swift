import Foundation
import MonitorEngine

// MARK: - Le modèle des raccourcis (pur : aucune vue, aucun appel système)
//
// Les raccourcis sont les boutons ronds de l'EN-TÊTE du mur, comme le bouton clé du gestionnaire de secrets (phase R1, D3') :
// La personne les compose elle-même, chacun ouvre une application, une adresse (y compris le schéma d'une application,
// `exemple://…`) ou une page du Dashboard. Le fichier JSON (`MagasinRaccourcis`) est la source ; ces types en
// sont la forme décodée. Ce n'est plus une tuile du mur (retirée en R1) : une seule liste, une seule rangée.
//
// Ce fichier est écrit à la main ou par un agent autant que par les Réglages : tout ce qui y est lu est
// VALIDÉ au décodage (`ActionRaccourci`), jamais exécuté tel quel. Une adresse `file:` ouvrirait n'importe
// quel fichier du Mac par NSWorkspace : elle est refusée, sauf un paquet `.app`, qui devient `.app`.

/// Les pages et cartes du Dashboard qu'un raccourci peut ouvrir : une liste DÉCLARÉE (un raccourci ne vise pas une vue
/// arbitraire), plus une liste fermée du cœur (P1c). Le cœur déclare les siennes ici (`destinationsDuCoeur`) ; une unité
/// déclare les siennes dans ses fichiers (`UniteDashboard.destinations`). Le texte est celui de `raccourcis.json`,
/// inchangé depuis l'ancienne énumération (`agents`, `carteReprise`…).
///
/// `init?(rawValue:)` ne reconnaît que les destinations DÉCLARÉES : une page d'une unité absente de cette build est un
/// raccourci illisible, comme un cas inconnu de l'ancienne énumération.
/// `package` depuis P2d : les agents et « Tout relancer » (module privé des sessions) déclarent leurs destinations.
public struct PageInterne: RawRepresentable, Hashable, Codable, Sendable, CaseIterable {
    public let rawValue: String

    /// Une identité DÉCLARÉE (sans consulter le registre : c'est elle qui le remplit).
    public init(id: String) { rawValue = id }

    /// Une identité LUE (le fichier des raccourcis) : nil si personne ne la déclare.
    public init?(rawValue: String) {
        guard Self.allCases.contains(PageInterne(id: rawValue)) else { return nil }
        self.rawValue = rawValue
    }

    static let dashboard = PageInterne(id: "dashboard")
    /// L'écran Ambient (musique plein cadre).
    static let musique = PageInterne(id: "musique")
    static let carteRdv = PageInterne(id: "carteRdv")
    static let carteServices = PageInterne(id: "carteServices")

    /// Où ça mène : une page du carrousel ou la carte plein écran d'un widget.
    public enum Destination: Equatable, Sendable {
        case page(DashPage)
        case carte(WidgetKind)
    }

    /// Celles du cœur, à leur rang dans la liste (l'ordre de l'ancienne énumération ; les unités prennent les rangs
    /// laissés entre elles).
    static let destinationsDuCoeur: [DestinationDeclaree] = [
        DestinationDeclaree(page: .dashboard, rang: 0, libelle: "Dashboard", destination: .page(.dashboard),
                            symbole: "square.grid.2x2"),
        DestinationDeclaree(page: .musique, rang: 3, libelle: L("Musique"), destination: .page(.ambient), symbole: "music.note"),
        DestinationDeclaree(page: .carteRdv, rang: 4, libelle: L("Rendez-vous"), destination: .carte(.rdv), symbole: "calendar"),
        DestinationDeclaree(page: .carteServices, rang: 6, libelle: L("Services"), destination: .carte(.services),
                            symbole: "checklist"),
    ]

    /// Toutes les destinations déclarées, dans l'ordre de leurs rangs.
    static var declarees: [DestinationDeclaree] {
        (destinationsDuCoeur + RegistreUnites.destinations).sorted { $0.rang < $1.rang }
    }

    public static var allCases: [PageInterne] { declarees.map(\.page) }

    private var declaree: DestinationDeclaree? { Self.declarees.first { $0.page == self } }

    var libelle: String { declaree?.libelle ?? rawValue }

    var destination: Destination { declaree?.destination ?? .page(.dashboard) }

    /// Ce que l'unité prépare avant que sa destination s'ouvre.
    @MainActor func preparer() { declaree?.avant?() }

    /// Pictogramme par défaut quand le raccourci n'en choisit pas.
    var symbole: String { declaree?.symbole ?? "questionmark" }
}

/// Pourquoi une action de raccourci est refusée. La phrase est dite à l'utilisateur (Réglages) ou au journal.
enum ErreurActionRaccourci: Error, Equatable, LocalizedError, Sendable {
    case adresseVide
    case adresseIllisible(String)
    case fichierRefuse
    case hoteManquant(String)
    case typeInconnu(String)

    var phrase: String {
        switch self {
        case .adresseVide: L("L'adresse est vide.")
        case .adresseIllisible(let a): L("« \(a) » n'est pas une adresse.")
        case .fichierRefuse: L("Une adresse de fichier n'est pas permise (seule une application .app l'est).")
        case .hoteManquant(let s): L("Une adresse \(s):// doit nommer un site.")
        case .typeInconnu(let t): L("Action « \(t) » inconnue.")
        }
    }

    var errorDescription: String? { phrase }
}

/// Ce que fait un raccourci quand on le touche.
/// `package` depuis P2d (le type et ses témoins de `Codable`) : la migration de « Tout relancer » (module privé des sessions)
/// reconnaît son raccourci à son action.
public enum ActionRaccourci: Hashable, Sendable {
    /// Ouvre l'application d'identifiant de paquet donné (NSWorkspace, jamais `open -a`).
    case app(String)
    /// http, https, ou le schéma d'une application (`exemple://…`). Jamais `file:`.
    case adresse(URL)
    case page(PageInterne)

    /// Lit l'identifiant de paquet d'une application. Injectable : le décodage ne touche pas le disque
    /// dans les tests.
    typealias LecteurPaquet = @Sendable (URL) -> String?
    static let lecteurPaquetSysteme: LecteurPaquet = { Bundle(url: $0)?.bundleIdentifier }

    /// Transforme une saisie (Réglages, JSON) en action. Règles (PLAN §2) :
    /// - `http`/`https` : un site est obligatoire ;
    /// - `file:` : refusé, SAUF un paquet `.app` dont l'identifiant se lit, qui devient `.app(id)` ;
    /// - tout autre schéma (`exemple://…`, `mailto:`, `x-apple.systempreferences:`) : accepté tel quel,
    ///   c'est l'application qui le possède qui le comprendra ;
    /// - sans schéma (« example.org »), `https://` est présumé.
    static func depuisAdresse(_ saisie: String,
                              lecteurPaquet: LecteurPaquet = lecteurPaquetSysteme) -> Result<ActionRaccourci, ErreurActionRaccourci> {
        let texte = saisie.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !texte.isEmpty else { return .failure(.adresseVide) }

        var url = URL(string: texte)
        if url?.scheme == nil, !texte.contains(":") { url = URL(string: "https://" + texte) }
        guard let url, let schema = url.scheme?.lowercased(), !schema.isEmpty else {
            return .failure(.adresseIllisible(texte))
        }
        switch schema {
        case "file":
            guard url.pathExtension.lowercased() == "app", let id = lecteurPaquet(url) else {
                return .failure(.fichierRefuse)
            }
            return .success(.app(id))
        case "http", "https":
            guard let hote = url.host, !hote.isEmpty else { return .failure(.hoteManquant(schema)) }
            return .success(.adresse(url))
        default:
            return .success(.adresse(url))
        }
    }

    /// Phrase qui dit où mène l'action (Réglages, aide au survol).
    var description: String {
        switch self {
        case .app(let id): id
        case .adresse(let url): url.absoluteString
        case .page(let page): page.libelle
        }
    }
}

extension ActionRaccourci: Codable {
    // Forme écrite : { "type": "app", "id": "com.apple.Notes" } | { "type": "adresse", "url": "…" } |
    // { "type": "page", "page": "serveur" }. Une énumération à valeurs associées s'encoderait en
    // `{"app":{"_0":…}}`, illisible à la main.
    private enum Cles: String, CodingKey { case type, id, url, page }

    // `package` : témoins d'une conformité d'un type `package` (le compilateur l'exige).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Cles.self)
        switch try c.decode(String.self, forKey: .type) {
        case "app":
            self = .app(try c.decode(String.self, forKey: .id))
        case "adresse":
            switch Self.depuisAdresse(try c.decode(String.self, forKey: .url)) {
            case .success(let action): self = action
            case .failure(let erreur): throw erreur
            }
        case "page":
            self = .page(try c.decode(PageInterne.self, forKey: .page))
        case let autre:
            throw ErreurActionRaccourci.typeInconnu(autre)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Cles.self)
        switch self {
        case .app(let id):
            try c.encode("app", forKey: .type); try c.encode(id, forKey: .id)
        case .adresse(let url):
            try c.encode("adresse", forKey: .type); try c.encode(url.absoluteString, forKey: .url)
        case .page(let page):
            try c.encode("page", forKey: .type); try c.encode(page, forKey: .page)
        }
    }
}

/// Le pictogramme d'un raccourci. `package` (le type et ses témoins de `Codable`) : un module d'unité pose et relit
/// l'icône des raccourcis qu'il déclare.
public enum Icone: Hashable, Sendable {
    /// L'icône de l'application (lue par NSWorkspace, gardée en cache : `ApplicationsInstallees`).
    case app(String)
    /// Un symbole SF (« key.fill »).
    case symbole(String)
}

extension Icone: Codable {
    private enum Cles: String, CodingKey { case type, id, nom }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Cles.self)
        switch try c.decode(String.self, forKey: .type) {
        case "app": self = .app(try c.decode(String.self, forKey: .id))
        case "symbole": self = .symbole(try c.decode(String.self, forKey: .nom))
        case let autre: throw ErreurActionRaccourci.typeInconnu(autre)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Cles.self)
        switch self {
        case .app(let id): try c.encode("app", forKey: .type); try c.encode(id, forKey: .id)
        case .symbole(let nom): try c.encode("symbole", forKey: .type); try c.encode(nom, forKey: .nom)
        }
    }
}

// `package` depuis P2b : `UniteDashboard` (que les modules séparés adoptent) nomme le type ; `id` suit (témoin d'`Identifiable`).
public struct Raccourci: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    // `package` (libellé, icône, initialiseur) : un module d'unité déclare ses raccourcis et sa migration.
    public var libelle: String
    public var icone: Icone
    public internal(set) var action: ActionRaccourci

    public init(id: UUID = UUID(), libelle: String, icone: Icone, action: ActionRaccourci) {
        self.id = id
        self.libelle = libelle
        self.icone = icone
        self.action = action
    }

    /// Une application : son icône est la sienne.
    static func application(_ libelle: String, bundleID: String, id: UUID = UUID()) -> Raccourci {
        Raccourci(id: id, libelle: libelle, icone: .app(bundleID), action: .app(bundleID))
    }

    /// Une page du Dashboard, avec le pictogramme par défaut de la page.
    public static func page(_ page: PageInterne, libelle: String? = nil, id: UUID = UUID()) -> Raccourci {
        Raccourci(id: id, libelle: libelle ?? page.libelle, icone: .symbole(page.symbole), action: .page(page))
    }

    // Les raccourcis qu'une unité pose d'office vivent dans son module (`UniteDashboard.raccourcisDeDepart`). Ce fichier
    // est le MÉCANISME (portée publique) et ne nomme aucune application particulière.

    /// Le bundleID dont l'application doit être installée pour que le raccourci marche, s'il y en a un.
    /// Un raccourci `.adresse` ou `.page` n'en dépend pas.
    var applicationRequise: String? {
        if case .app(let id) = action { return id }
        return nil
    }
}

/// Une page à ouvrir UNE fois au prochain lancement, demandée de l'extérieur :
/// `defaults write <identifiant du paquet> page-au-lancement -string <page>`, puis une relance.
///
/// Pourquoi (22/12/2026) : le mur ne reçoit pas les clics simulés, donc une page neuve ne pouvait être vue en vrai qu'en
/// attendant que quelqu'un l'ouvre. Rien de plus qu'un toucher : la valeur passe par la liste FERMÉE des pages déclarées, et
/// elle est effacée avant l'ouverture (une page qui planterait ne ferait pas planter chaque relance).
enum PageAuLancement {
    static let cle = "page-au-lancement"

    static func prendre(_ reglages: UserDefaults = .standard) -> PageInterne? {
        guard let lue = reglages.string(forKey: cle) else { return nil }
        reglages.removeObject(forKey: cle)
        return PageInterne(rawValue: lue)
    }
}
