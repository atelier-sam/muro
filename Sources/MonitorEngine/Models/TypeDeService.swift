// TypeDeService.swift
//
// Le type d'une sonde, tel que `services.yaml` l'écrit (`type: http`), est OUVERT depuis P2f (« publication : unités de
// l'atelier en modules ») : un identifiant texte, et non plus une énumération fermée qui nommait les sondes de l'atelier.
// Le cœur du moteur ne connaît que les sondes que tout Dashboard publié peut faire : `http`, `tcp`, `json` (le contrat
// des plugins). Les autres (`ssh-docker`, `ssh-json`, `plex-remote`, `netdata-alarms`, dans le produit privé) sont INSCRITES par un
// module (`TypeDeSonde`, `ExtensionMoteur`) ; les clés YAML ne changent pas.
//
// Un type que personne n'a inscrit (un module absent de cette build, une faute de frappe) n'est ni un vert, ni un
// plantage, ni une alerte : la sonde rend un AMBRE qui le dit en phrase (« type de sonde inconnu : ssh-json »). Ambre =
// `ok` + préfixe `warn:` (`HealthOutcome.prefixeAmbre`) : orange au mur, jamais de Telegram (le moteur ne sait pas si le
// service va bien, il ne peut ni le dire vert ni crier « injoignable »). Avant P2f, un type inconnu faisait échouer la
// lecture de TOUT `services.yaml` (aucun service surveillé).
//
// Alternatives écartées :
//  - garder l'énumération et ajouter un cas `.autre(String)` : le cœur continuerait de nommer les sondes de l'atelier,
//    et le compilateur ne prouverait plus rien ;
//  - un type inconnu rendu EN PANNE (comme une entrée incomplète, « config error ») : il enverrait « injoignable » pour
//    un service que personne n'a mesuré, et toute une config venue de l'atelier ferait une panne massive au lancement.

import Foundation

/// L'identifiant d'un type de sonde (`type:` de `services.yaml`, `type` de services.json). Le même pour le moteur
/// (`ServiceConfig.ServiceType`) et la barre des menus (`ServiceMeta.ServiceType`).
public struct TypeDeService: RawRepresentable, Hashable, Sendable, Decodable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: Decoder) throws {
        self.rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public var description: String { rawValue }

    // Les sondes du cœur : tout Dashboard publié les fait.
    public static let http = TypeDeService(rawValue: "http")
    public static let tcp = TypeDeService(rawValue: "tcp")
    /// Réponse au contrat des plugins, lue par `url` (http) ou `path` (fichier) : cf `Checks+JSON`.
    public static let json = TypeDeService(rawValue: "json")

    /// Les types que le cœur sait sonder lui-même. Un module ne peut pas les réinscrire (`RegistreMoteur`).
    static let duCoeur: Set<TypeDeService> = [.http, .tcp, .json]

    /// Libellé court de la barre des menus (« HTTP », « Docker »). Un type inconnu se montre tel qu'il est écrit.
    public var label: String { libelle(RegistreMoteur.produit) }

    /// Symbole SF de la barre des menus.
    public var sfSymbol: String { symbole(RegistreMoteur.produit) }

    func libelle(_ registre: RegistreMoteur) -> String {
        switch self {
        case .http: return "HTTP"
        case .tcp: return "TCP"
        case .json: return "Plugin"
        default: return registre.sonde(self)?.libelle ?? rawValue
        }
    }

    func symbole(_ registre: RegistreMoteur) -> String {
        switch self {
        case .http: return "network"
        case .tcp: return "antenna.radiowaves.left.and.right"
        case .json: return "puzzlepiece.extension"
        default: return registre.sonde(self)?.symbole ?? "questionmark.circle"
        }
    }

    /// Vrai si la sonde de ce type passe par une session réseau DU PROCESSUS (donc par les flux que l'ENOMEM du 04/11 a
    /// épuisés). Les sondes `tcp` et par SSH ouvrent leurs connexions autrement et ne sont pas touchées par ce défaut :
    /// elles ne comptent pas dans le « défaut total ».
    var utiliseUneSessionReseau: Bool { utiliseUneSessionReseau(RegistreMoteur.produit) }

    func utiliseUneSessionReseau(_ registre: RegistreMoteur) -> Bool {
        switch self {
        case .http: return true
        // `json` : tantôt un fichier local, tantôt http ; il ne compte pas dans le « défaut total » (qui exige que TOUTES
        // les sondes réseau soient en défaut : un fichier ne le serait jamais).
        case .tcp, .json: return false
        // Un type inconnu ne mesure rien : il ne peut pas être « en défaut de sonde ».
        default: return registre.sonde(self)?.utiliseUneSessionReseau ?? false
        }
    }
}

/// Une sonde qu'un module inscrit auprès du moteur (`ExtensionMoteur.sondes`) : tout ce que le cœur faisait d'un cas de
/// l'ancienne énumération, rangé avec la sonde au lieu d'être réparti dans six `switch`.
public struct TypeDeSonde: Sendable {
    public let type: TypeDeService
    /// Barre des menus : libellé court et symbole SF.
    public let libelle: String
    public let symbole: String
    /// Ce que la ligne d'un service montre comme cible (« container «nginx» »).
    public let cible: @Sendable (ServiceMeta) -> String
    /// Cf `TypeDeService.utiliseUneSessionReseau`.
    public let utiliseUneSessionReseau: Bool
    /// La cause commune de ce type, quand elle ne se lit pas sur son hôte (l'accès distant Plex se lit chez plex.tv).
    public let causeCommune: String?
    /// La barre des menus montre les statistiques du conteneur (`ActionsConteneur.statistiques`) à l'ouverture du détail.
    public let montreLesStatsDuConteneur: Bool
    /// Le check. Une entrée incomplète rend `config error` AVANT toute E/S, comme les sondes du cœur.
    public let verifier: @Sendable (ServiceConfig) async -> CheckResult

    public init(type: TypeDeService, libelle: String, symbole: String,
                 cible: @escaping @Sendable (ServiceMeta) -> String,
                 utiliseUneSessionReseau: Bool, causeCommune: String? = nil, montreLesStatsDuConteneur: Bool = false,
                 verifier: @escaping @Sendable (ServiceConfig) async -> CheckResult) {
        self.type = type
        self.libelle = libelle
        self.symbole = symbole
        self.cible = cible
        self.utiliseUneSessionReseau = utiliseUneSessionReseau
        self.causeCommune = causeCommune
        self.montreLesStatsDuConteneur = montreLesStatsDuConteneur
        self.verifier = verifier
    }
}

extension CheckResult {
    /// Le verdict d'une sonde dont aucun module n'a inscrit le type : ambre, dit en phrase, sans E/S (cf l'en-tête).
    static func typeInconnu(_ type: TypeDeService) -> CheckResult {
        CheckResult(ok: true, statusCode: nil, latencyMs: 0, error: nil,
                    rawStatus: HealthOutcome.prefixeAmbre + "type de sonde inconnu : \(type.rawValue)")
    }
}
