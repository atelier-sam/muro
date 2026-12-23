import Foundation

// MARK: - Un connecteur : un compte que le Dashboard garde UNE fois pour tous les plugins qui en ont besoin
//
// Décision du 30/11 (« Square est posé en dur sur l'application, au lieu d'être un système révocable… il faut que l'on
// ait une bibliothèque de connecteurs, tout comme font les applications IA ») : un connecteur est une unité À PART, décrite
// ici, et les plugins DÉCLARENT ceux dont ils ont besoin (`DeclarationsUnites.besoins` pour les unités livrées, le champ
// `connecteurs` du manifeste pour un plugin du dossier). Aucun plugin n'embarque le sien : un compte partagé (Square sert la
// caisse ET les rendez-vous de l'atelier) se connecte et se retire en UN geste, à UN endroit.
//
// Alternatives écartées (brief du 30/11) :
//   - une extension par connecteur, chaque plugin apportant sa connexion : deux plugins sur un même compte auraient deux
//     secrets et deux révocations, sans aucun endroit où tout voir ;
//   - garder la table `PlanConnexions` et y ajouter un bouton « Retirer » : les connexions resteraient écrites dans le code
//     de la page, sans contrat que le manifeste d'un plugin puisse citer.
//
// Un connecteur pointe sur les MÊMES `SecretKey` qu'avant : aucun secret ne change de place, aucune migration. Ce fichier
// ne nomme aucune unité (une unité de l'atelier ne se nomme que dans `DeclarationsUnites`) : il dit le compte, pas qui
// s'en sert.

/// L'identifiant d'un connecteur : la même grammaire que celui d'un plugin (minuscules, chiffres et tirets), puisqu'un
/// manifeste le cite.
public struct IdConnecteur: RawRepresentable, Hashable, Comparable, Sendable, ExpressibleByStringLiteral,
                            CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ brut: String) { rawValue = brut }
    public init(stringLiteral value: String) { rawValue = value }
    public var description: String { rawValue }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public static let square: IdConnecteur = "square"
    public static let spotify: IdConnecteur = "spotify"
    public static let agenda: IdConnecteur = "agenda"
    public static let telegram: IdConnecteur = "telegram"
    public static let homeAssistant: IdConnecteur = "homeassistant"
}

/// Comment le compte s'ouvre. La fiche le dit en une ligne (« Par »).
public enum AuthentificationConnecteur: Equatable, Sendable {
    /// Un jeton que la personne colle (Square, Telegram, Home Assistant).
    case jeton
    /// Une autorisation dans le navigateur (OAuth 2) ; l'application la mène elle-même (`ConnexionsApp`).
    case oauth
    /// Une adresse qui EST le secret (le flux iCal privé de Google Agenda).
    case urlSecrete
}

/// Un champ que « Connecter » demande. `secret` : la valeur ne s'affiche jamais (ni celle du trousseau, ni celle qu'on
/// tape) ; sinon c'est un identifiant qu'on peut relire (l'identifiant de la boutique Square).
public struct ChampConnecteur: Equatable, Sendable, Identifiable {
    public let cle: SecretKey
    public let libelle: String
    public let indication: String
    public let secret: Bool
    public var id: String { cle.rawValue }

    public init(cle: SecretKey, libelle: String, indication: String, secret: Bool = true) {
        self.cle = cle; self.libelle = libelle; self.indication = indication; self.secret = secret
    }
}

public struct Connecteur: Equatable, Sendable, Identifiable {
    public let id: IdConnecteur
    /// Le nom que la personne lit (« Google Agenda »).
    public let nom: String
    /// Le site que le Dashboard joint avec ce compte.
    public let hote: String
    public let authentification: AuthentificationConnecteur
    /// « Par » dans la fiche : la façon de s'authentifier, en mots.
    public let par: String
    /// Ce qu'il permet, en une phrase (« Ce qu'il permet » de la fiche).
    public let permet: String
    /// Les secrets du COMPTE : effacés du trousseau par « Retirer », et plus jamais servis tant qu'il est retiré
    /// (`ConnecteursRetires`, `LecteurSecrets`), même si une variable d'environnement ou le gestionnaire de secrets les détient encore.
    public let secrets: [SecretKey]
    /// Ce qui identifie l'application ou la destination sans ouvrir le compte (l'identifiant d'application Spotify,
    /// l'identifiant de la conversation Telegram, celui de la boutique Square) : gardé au retrait, pour reconnecter
    /// sans tout ressaisir.
    public let identifiants: [SecretKey]
    /// Ce que « Connecter » demande de coller, dans l'ordre.
    public let champs: [ChampConnecteur]
    /// L'autorisation que l'application mène elle-même (`ConnexionsApp.toutes`, même identifiant) ; nil : aucune.
    public let autorisationApp: String?
    /// La pastille de la liste : une lettre sur la couleur du service. UNE source pour toutes les surfaces (la liste, la
    /// fiche d'un plugin) : une même chose a le même visage partout.
    public let lettre: String
    public let couleur: UInt32

    public init(id: IdConnecteur, nom: String, hote: String, authentification: AuthentificationConnecteur, par: String,
                permet: String, secrets: [SecretKey], identifiants: [SecretKey] = [], champs: [ChampConnecteur],
                autorisationApp: String? = nil, lettre: String, couleur: UInt32) {
        self.id = id; self.nom = nom; self.hote = hote; self.authentification = authentification; self.par = par
        self.permet = permet; self.secrets = secrets; self.identifiants = identifiants; self.champs = champs
        self.autorisationApp = autorisationApp; self.lettre = lettre; self.couleur = couleur
    }

    /// Toutes les clés que le connecteur range (secrets puis identifiants).
    public var cles: [SecretKey] { secrets + identifiants }
}

/// Les connecteurs livrés avec le Dashboard. Les quatre comptes d'avant (Spotify, Google Agenda, Telegram, Square) y sont,
/// révocables comme les autres ; Home Assistant arrive « disponible ».
public enum RegistreConnecteurs {

    /// Ceux du cœur.
    public static let duCoeur: [Connecteur] = [square, spotify, agenda, telegram, homeAssistant]

    /// Ceux que montrent les Réglages : le cœur, puis ceux des modules du produit (`ExtensionMoteur.connecteurs`), chacun
    /// seulement si TOUTES ses clés sont inscrites (P3).
    public static let livres: [Connecteur] = disponibles(duCoeur + RegistreMoteur.produit.connecteurs,
                                                          cles: Set(RegistreSecrets.produit))

    /// Un connecteur qui range une clé qu'aucun module lié n'a inscrite n'existe pas pour ce produit : on ne propose pas
    /// de coller un secret que personne ne lira. Pur (testé sans produit).
    public static func disponibles(_ connecteurs: [Connecteur], cles: Set<SecretKey>) -> [Connecteur] {
        connecteurs.filter { c in c.cles.allSatisfy(cles.contains) && c.champs.allSatisfy { cles.contains($0.cle) } }
    }

    public static func connecteur(_ id: IdConnecteur) -> Connecteur? { livres.first { $0.id == id } }

    /// Le connecteur dont `cle` est un SECRET (pas un identifiant) ; nil : la clé n'ouvre aucun compte révocable.
    public static func proprietaire(secret cle: SecretKey) -> IdConnecteur? {
        livres.first { $0.secrets.contains(cle) }?.id
    }

    static let square = Connecteur(
        id: .square, nom: "Square", hote: "connect.squareup.com", authentification: .jeton, par: L("Jeton d'accès personnel"),
        permet: L("Lire les ventes du jour et les rendez-vous de la boutique. Aucun paiement, aucune modification."),
        secrets: [.squareToken], identifiants: [.squareLocation],
        champs: [ChampConnecteur(cle: .squareToken, libelle: L("Jeton d'accès"), indication: "jeton d'accès Square"),
                 ChampConnecteur(cle: .squareLocation, libelle: L("Identifiant de la boutique"), indication: "location id",
                                 secret: false)],
        lettre: "□", couleur: 0x1F1F1F)

    static let spotify = Connecteur(
        id: .spotify, nom: "Spotify", hote: "api.spotify.com", authentification: .oauth, par: L("Autorisation Spotify"),
        permet: L("Voir ce qui joue et commander la lecture sur ce Mac."),
        // Le jeton de rafraîchissement est le compte ; l'identifiant et le secret d'application sont l'application
        // inscrite chez Spotify (une seule pour les deux chemins) : gardés pour reconnecter.
        secrets: [.spotifyRefresh], identifiants: [.spotifyClientId, .spotifyClientSecret],
        champs: [ChampConnecteur(cle: .spotifyRefresh, libelle: L("Jeton de rafraîchissement"), indication: "refresh token"),
                 ChampConnecteur(cle: .spotifyClientId, libelle: L("Identifiant de l'application"), indication: "client id",
                                 secret: false)],
        autorisationApp: "spotify", lettre: "S", couleur: 0x1DB954)

    static let agenda = Connecteur(
        id: .agenda, nom: L("Google Agenda"), hote: "calendar.google.com", authentification: .urlSecrete,
        par: L("Adresse iCal secrète"), permet: L("Lire ton agenda par son adresse iCal privée. Rien n'est écrit."),
        secrets: [.icalURL],
        champs: [ChampConnecteur(cle: .icalURL, libelle: L("Adresse iCal privée"),
                                 indication: "https://calendar.google.com/.../basic.ics")],
        lettre: "G", couleur: 0x4285F4)

    static let telegram = Connecteur(
        id: .telegram, nom: "Telegram", hote: "api.telegram.org", authentification: .jeton,
        par: L("Jeton du bot et identifiant de conversation"),
        permet: L("Envoyer les alertes de l'app dans ta conversation. Ne lit aucun message."),
        secrets: [.telegramToken], identifiants: [.telegramChatId],
        champs: [ChampConnecteur(cle: .telegramToken, libelle: L("Jeton du bot"), indication: "token du bot")],
        lettre: "T", couleur: 0x2AABEE)

    static let homeAssistant = Connecteur(
        id: .homeAssistant, nom: "Home Assistant", hote: L("l'adresse de ton serveur"), authentification: .jeton,
        par: L("Jeton longue durée"), permet: L("Lire et commander les appareils de la maison que tu choisis."),
        secrets: [.homeAssistantToken], identifiants: [.homeAssistantURL],
        champs: [ChampConnecteur(cle: .homeAssistantURL, libelle: L("Adresse du serveur"),
                                 indication: "http://homeassistant.local:8123", secret: false),
                 ChampConnecteur(cle: .homeAssistantToken, libelle: L("Jeton longue durée"), indication: "jeton longue durée")],
        lettre: "H", couleur: 0x18BCF2)
}
