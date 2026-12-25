import Foundation

// Les secrets de l'application : le TROUSSEAU (ce que les Réglages écrivent), puis ce que fournissent les SOURCES DE
// SECRETS que le produit inscrit (P3, décision « unités en modules » du 30/11). Jamais de secret en clair dans le dépôt.
//
// COUCHE UNIQUE de l'app fusionnée (chantier 2026-06-18, P2a) : vit dans MonitorEngine et est consommée par l'UI ET le
// moteur.
//
// Pourquoi des sources inscrites (P3) : le cœur lisait lui-même, après le trousseau, les variables d'environnement puis
// un outil de développement propre à une installation (un script, le fichier qu'il déchiffre). Une build publique aurait
// embarqué ces chemins et lancé ce script chez n'importe qui. Le cœur ne connaît plus que le trousseau et le protocole
// `SourceSecrets` ; un exécutable inscrit les siennes (variables d'environnement, outil privé dans son propre module) par
// le même branchement que le reste du moteur (`ExtensionsDuProduit`, champ `sourcesDeSecrets`).
// Sans source, une clé absente du trousseau est ABSENTE : le connecteur se dit « disponible », la tuile dit sa phrase de
// connecteur manquant, rien ne plante et rien ne se tait.
//
// Pourquoi un registre ouvert : `SecretKey` était une énumération fermée qui nommait les clés du serveur et de Plex de
// l'atelier. Chaque clé est maintenant une valeur ; le cœur déclare les siennes (`SecretKey.duCoeur`), un module
// inscrit les siennes (`ExtensionMoteur.clesDeSecrets`, ex. le moteur privé pour les clés du serveur et `plex.*`). Ce que le
// produit n'a pas lié n'existe pas : jamais préchauffé, jamais montré dans les Réglages (`RegistreConnecteurs.livres`).
//
// Alternative écartée : garder la couche dans le cœur derrière un drapeau de compilation. Le code (chemins, script)
// resterait dans les sources publiques, et la garde de publication ne pourrait pas prouver son absence.

/// Une clé de secret : son nom dans le trousseau (`rawValue`), sa variable d'environnement, son libellé. Égalité et
/// hachage sur `rawValue` seul.
public struct SecretKey: Hashable, Sendable, CustomStringConvertible {
    /// Le compte de l'élément du trousseau (« spotify.refresh_token »). Identité de la clé.
    public let rawValue: String
    /// La variable d'environnement qu'une source d'environnement lit (`SourceSecretsEnvironnement`).
    public let env: String
    public let label: String

    public init(_ rawValue: String, env: String, label: String) {
        self.rawValue = rawValue; self.env = env; self.label = label
    }

    public static func == (a: SecretKey, b: SecretKey) -> Bool { a.rawValue == b.rawValue }
    public func hash(into h: inout Hasher) { h.combine(rawValue) }
    public var description: String { rawValue }

    public static let spotifyRefresh = SecretKey("spotify.refresh_token", env: "ATELIER_SPOTIFY_REFRESH_TOKEN",
                                                 label: "Spotify — refresh token")
    public static let spotifyClientId = SecretKey("spotify.client_id", env: "ATELIER_SPOTIFY_CLIENT_ID",
                                                  label: "Spotify — client id")
    public static let spotifyClientSecret = SecretKey("spotify.client_secret", env: "ATELIER_SPOTIFY_CLIENT_SECRET",
                                                      label: "Spotify — client secret")
    public static let icalURL = SecretKey("gcal.ical_url", env: "ATELIER_GCAL_ICAL_URL",
                                          label: "Google Calendar — URL iCal privée")
    public static let telegramToken = SecretKey("telegram.bot", env: "ATELIER_TELEGRAM_TOKEN",
                                                label: "Telegram — token du bot")
    /// Moteur : destinataire des alertes.
    public static let telegramChatId = SecretKey("telegram.chat_id", env: "ATELIER_TELEGRAM_CHAT_ID",
                                                 label: "Telegram — chat id")
    public static let squareToken = SecretKey("square.access_token", env: "ATELIER_SQUARE_TOKEN",
                                              label: "Square — access token")
    public static let squareLocation = SecretKey("square.location_id", env: "ATELIER_SQUARE_LOCATION",
                                                 label: "Square — location id")
    /// Le connecteur Home Assistant (bibliothèque de connecteurs, 30/11) : une clé NEUVE, vide tant qu'on ne l'a pas
    /// connecté. La Maison d'aujourd'hui garde le jeton de SON exemplaire (`JetonsPlugin`) : rien n'est déplacé.
    public static let homeAssistantToken = SecretKey("homeassistant.token", env: "ATELIER_HOMEASSISTANT_TOKEN",
                                                     label: "Home Assistant — jeton longue durée")
    public static let homeAssistantURL = SecretKey("homeassistant.url", env: "ATELIER_HOMEASSISTANT_URL",
                                                   label: "Home Assistant — adresse")

    /// Les clés du cœur, dans l'ordre de l'ancienne énumération (préchauffage). Celles de Spotify sont inscrites par le produit
    /// qui parle à sa plateforme : ailleurs, le trousseau n'est jamais interrogé pour elles.
    public static let duCoeur: [SecretKey] = [
        .icalURL, .telegramToken, .telegramChatId,
        .squareToken, .squareLocation, .homeAssistantToken, .homeAssistantURL,
    ]
}

/// Une source de secrets inscrite par le produit, interrogée APRÈS le trousseau, dans l'ordre d'inscription.
public protocol SourceSecrets: Sendable {
    /// Ce que dit la fiche d'un connecteur dont le secret vient d'ici (« hors du trousseau (environnement) »).
    var nom: String { get }
    /// `.valeur` (non vide), `.absent` (lecture faite, rien), `.echec` (on ne sait pas). Peut bloquer : le cache des
    /// secrets l'appelle hors du fil de l'interface.
    func resoudre(_ cle: SecretKey) -> ResolutionSecret
    /// La date de modification de ce que la source lit : tout se relit quand elle change. nil = rien à surveiller.
    func dateDeModification() -> Date?
}

/// Les variables d'environnement (`SecretKey.env`, posées par un LaunchAgent). Du cœur, car rien n'y est propre à
/// l'atelier ; active seulement si le produit l'inscrit.
public struct SourceSecretsEnvironnement: SourceSecrets {
    private let environnement: @Sendable () -> [String: String]

    public init(environnement: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }) {
        self.environnement = environnement
    }

    public var nom: String { "variable d'environnement" }

    public func resoudre(_ cle: SecretKey) -> ResolutionSecret {
        guard let v = environnement()[cle.env], !v.isEmpty else { return .absent }
        return .valeur(v)
    }

    public func dateDeModification() -> Date? { nil }
}

/// Le trousseau, puis les sources, dans l'ordre. Pur hors de ses deux entrées : un banc le construit avec des doubles.
public struct ResolveurSecrets: Sendable {
    let trousseau: @Sendable (SecretKey) -> String?
    public let sources: [any SourceSecrets]

    public init(trousseau: @escaping @Sendable (SecretKey) -> String?, sources: [any SourceSecrets]) {
        self.trousseau = trousseau; self.sources = sources
    }

    /// La première valeur non vide gagne. Aucune : `.echec` si une source n'a pas pu lire (on ne sait pas), sinon
    /// `.absent`. Sans aucune source, une clé hors du trousseau est donc `.absent`, jamais un échec qui se tairait.
    public func resoudre(_ cle: SecretKey) -> ResolutionSecret {
        if let v = trousseau(cle), !v.isEmpty { return .valeur(v) }
        var echec = false
        for s in sources {
            switch s.resoudre(cle) {
            case .valeur(let v) where !v.isEmpty: return .valeur(v)
            case .echec: echec = true
            case .valeur, .absent: break
            }
        }
        return echec ? .echec : .absent
    }

    /// La plus récente des dates des sources (le cache relit tout quand elle change).
    public func dateDeModification() -> Date? { sources.compactMap { $0.dateDeModification() }.max() }
}

/// Les clés et les sources du produit qui a lié le moteur.
public enum RegistreSecrets {
    /// Le cœur puis les modules. Une clé inscrite deux fois est une faute de PROGRAMME (deux modules la revendiquent).
    public static func cles(duCoeur: [SecretKey] = SecretKey.duCoeur, inscrites: [SecretKey]) -> [SecretKey] {
        var vues = Set<SecretKey>()
        return (duCoeur + inscrites).map { k in
            precondition(vues.insert(k).inserted, "La clé de secret « \(k.rawValue) » est inscrite deux fois.")
            return k
        }
    }

    public static let produit: [SecretKey] = cles(inscrites: RegistreMoteur.produit.clesDeSecrets)

    public static func estInscrite(_ k: SecretKey) -> Bool { produit.contains(k) }
}

public enum SecretStore {
    /// Le trousseau puis les sources du produit.
    static let resolveur = ResolveurSecrets(trousseau: { Keychain.get($0.rawValue) },
                                            sources: RegistreMoteur.produit.sourcesDeSecrets)

    /// Cache en mémoire (cf `CacheSecrets`) : une source n'est relue qu'à expiration, ou quand sa date change.
    static let cache = fabriquerCache(resolveur)

    /// Sans source, rien à surveiller : le trousseau s'invalide par `set`, jamais par une date.
    static func fabriquerCache(_ r: ResolveurSecrets) -> CacheSecrets {
        guard !r.sources.isEmpty else { return CacheSecrets(resoudre: { cle in r.resoudre(cle) }) }
        return CacheSecrets(dateSource: { r.dateDeModification() }, resoudre: { cle in r.resoudre(cle) })
    }

    /// Les noms des sources inscrites, dans l'ordre (la fiche d'un connecteur : « hors du trousseau (…) »).
    public static var nomsDesSources: [String] { resolveur.sources.map(\.nom) }

    /// Lecture SYNCHRONE : bloque l'appelant le temps d'une résolution si le cache n'a rien de frais (une source peut
    /// lancer un processus, borné). Depuis le fil principal, préférer `valeur(_:)`.
    /// TOUTE lecture passe par la garde des connecteurs retirés : un secret d'un connecteur retiré n'est servi par aucune
    /// couche (les sources comprises), cf `ConnecteursRetires`.
    static let lecteur = LecteurSecrets(cache: cache, retires: .partage)

    public static func value(_ key: SecretKey) -> String? { lecteur.value(key) }

    /// Lecture pour le fil principal : un cache frais répond tout de suite, sinon la résolution se fait sur une file de
    /// fond (jamais une source lente sur le fil de l'interface).
    public static func valeur(_ key: SecretKey) async -> String? { await lecteur.valeur(key) }

    public static func set(_ key: SecretKey, _ value: String?) {
        Keychain.set(value, account: key.rawValue)
        cache.invalider(key)
    }

    /// Une source vient d'être écrite (hors de l'app) : tout se relit à la prochaine demande.
    public static func invaliderTout() { cache.invaliderTout() }

    /// Renseigné (trousseau ou une source) ? Lecture SYNCHRONE (cf `value`) : jamais depuis une vue.
    public static func isSet(_ key: SecretKey) -> Bool { value(key)?.isEmpty == false }

    /// Renseigné, d'après le cache SEUL : ne bloque jamais (pour une vue SwiftUI). `nil` = pas encore lu, ou plus frais :
    /// appeler `valeur(_:)` en tâche pour le savoir.
    public static func estPose(_ key: SecretKey) -> Bool? { lecteur.estPose(key) }

    /// L'élément du trousseau de l'application existe-t-il ? Une requête d'ATTRIBUTS : la valeur n'est jamais lue (la
    /// fiche d'un connecteur dit « dans le trousseau du Mac » ou « hors du trousseau », jamais le secret).
    public static func dansLeTrousseau(_ key: SecretKey) -> Bool { Keychain.exists(key.rawValue) }

    /// Résout à l'avance les clés du PRODUIT au lancement (cf `CacheSecrets.prechauffer`) : jamais celles d'un module
    /// qu'il n'a pas lié.
    public static func prechauffer() { cache.prechauffer(RegistreSecrets.produit) }
}
