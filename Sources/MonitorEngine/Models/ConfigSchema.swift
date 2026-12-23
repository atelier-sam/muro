// ConfigSchema.swift
//
// Modèles Decodable pour parser services.yaml (source of truth de la config).
// Format YAML défini côté serveur (`services.yaml` dans le dossier de configuration du moteur) :
//
//   poll_interval_seconds: 30
//   flap_threshold_checks: 4
//   telegram:
//     cooldown_seconds: 3600
//     recovery_notify: true
//     recovery_cooldown_seconds: 300
//   monitor:
//     anchor_host: 1.1.1.1
//     anchor_port: 443
//     anchor_timeout_seconds: 4
//     blind_quorum_fraction: 0.5
//   services:
//     - id: foo
//       name: Foo Service
//       type: http
//       url: https://foo.com/
//       ok_codes: [200, 301]
//       timeout_seconds: 10
//       critical: true
//       monitored_by: [mac]
//
// Forward-compat : tous les champs optionnels ont un défaut raisonnable.

import Foundation

/// Racine du services.yaml.
public struct WatchdogConfig: Decodable, Sendable {
    let pollIntervalSeconds: Int
    let flapThresholdChecks: Int
    /// OK consécutifs requis avant de déclarer un service "revenu" (débounce de
    /// la recovery — anti-spam des flaps). Défaut 3.
    let recoveryThresholdChecks: Int
    let telegram: TelegramConfig
    let monitor: MonitorConfig
    public let services: [ServiceConfig]

    enum CodingKeys: String, CodingKey {
        case pollIntervalSeconds = "poll_interval_seconds"
        case flapThresholdChecks = "flap_threshold_checks"
        case recoveryThresholdChecks = "recovery_threshold_checks"
        case telegram
        case monitor
        case services
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.pollIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .pollIntervalSeconds) ?? 30
        // 4 cycles ≈ 2 min de panne soutenue avant alerte — un moniteur sur
        // laptop subit trop de micro-coupures pour un seuil à 2.
        self.flapThresholdChecks = try c.decodeIfPresent(Int.self, forKey: .flapThresholdChecks) ?? 4
        // 3 OK consécutifs (~1,5 min) avant de crier "revenu" → fini les 6
        // recovery par flap d'un service instable pendant une panne du serveur.
        self.recoveryThresholdChecks = try c.decodeIfPresent(Int.self, forKey: .recoveryThresholdChecks) ?? 3
        self.telegram = try c.decodeIfPresent(TelegramConfig.self, forKey: .telegram)
            ?? TelegramConfig.default
        self.monitor = try c.decodeIfPresent(MonitorConfig.self, forKey: .monitor)
            ?? MonitorConfig.default
        self.services = try c.decodeIfPresent([ServiceConfig].self, forKey: .services) ?? []
    }

    /// Filter "monitored_by mac" — équivalent de `config.services_mac` côté Python.
    var servicesMac: [ServiceConfig] {
        services.filter { $0.monitoredBy.contains("mac") }
    }
}

// MARK: - Telegram

struct TelegramConfig: Decodable, Sendable {
    let cooldownSeconds: TimeInterval
    let recoveryNotify: Bool
    /// Cooldown propre aux messages de rétablissement. Historiquement codé
    /// à 0 (chaque recovery envoyé) → spam pendant les flaps. Défaut 300 s.
    ///
    /// PLUS LU depuis le 29/11 (gardé pour lire une config qui le porte) : le « revenu » ne part que pour une alerte
    /// down ENVOYÉE, une fois par épisode (`ServiceRuntimeState.downAlertSent`), ce qui borne les retours au nombre
    /// d'alertes. Ce cooldown, compté depuis le dernier envoi quel qu'il soit, mangeait le « revenu » d'une panne de
    /// moins de 5 min (19:43 le 29/11 : 11 alertes, aucun retour) et laissait passer celui d'une alerte sautée.
    let recoveryCooldownSeconds: TimeInterval

    enum CodingKeys: String, CodingKey {
        case cooldownSeconds = "cooldown_seconds"
        case recoveryNotify = "recovery_notify"
        case recoveryCooldownSeconds = "recovery_cooldown_seconds"
    }

    init(cooldownSeconds: TimeInterval, recoveryNotify: Bool, recoveryCooldownSeconds: TimeInterval) {
        self.cooldownSeconds = cooldownSeconds
        self.recoveryNotify = recoveryNotify
        self.recoveryCooldownSeconds = recoveryCooldownSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.cooldownSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .cooldownSeconds) ?? 3600
        self.recoveryNotify = try c.decodeIfPresent(Bool.self, forKey: .recoveryNotify) ?? true
        self.recoveryCooldownSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .recoveryCooldownSeconds) ?? 300
    }

    static let `default` = TelegramConfig(
        cooldownSeconds: 3600, recoveryNotify: true, recoveryCooldownSeconds: 300
    )
}

// MARK: - Monitor (self-santé du watchdog)

/// Paramètres du disjoncteur « moniteur aveugle ». Avant d'alerter, le
/// Backend sonde une ancre réseau : si elle est injoignable, ses checks
/// ne valent rien et il se tait. `blindQuorumFraction` borne le cas inverse
/// (ancre OK mais panne massive réelle → alerte consolidée).
struct MonitorConfig: Decodable, Sendable {
    let anchorHost: String
    let anchorPort: Int
    let anchorTimeoutSeconds: TimeInterval
    /// Fraction de services en échec (ancre OK) au-delà de laquelle on bascule
    /// en alerte consolidée « panne massive » au lieu d'une alerte par service.
    let blindQuorumFraction: Double

    enum CodingKeys: String, CodingKey {
        case anchorHost = "anchor_host"
        case anchorPort = "anchor_port"
        case anchorTimeoutSeconds = "anchor_timeout_seconds"
        case blindQuorumFraction = "blind_quorum_fraction"
    }

    init(anchorHost: String, anchorPort: Int, anchorTimeoutSeconds: TimeInterval, blindQuorumFraction: Double) {
        self.anchorHost = anchorHost
        self.anchorPort = anchorPort
        self.anchorTimeoutSeconds = anchorTimeoutSeconds
        self.blindQuorumFraction = blindQuorumFraction
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.anchorHost = try c.decodeIfPresent(String.self, forKey: .anchorHost) ?? "1.1.1.1"
        self.anchorPort = try c.decodeIfPresent(Int.self, forKey: .anchorPort) ?? 443
        self.anchorTimeoutSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .anchorTimeoutSeconds) ?? 4
        self.blindQuorumFraction = try c.decodeIfPresent(Double.self, forKey: .blindQuorumFraction) ?? 0.5
    }

    static let `default` = MonitorConfig(
        anchorHost: "1.1.1.1", anchorPort: 443, anchorTimeoutSeconds: 4, blindQuorumFraction: 0.5
    )
}

// MARK: - ServiceConfig (entrée du yaml services:[])

/// Une entrée du `services:` array du YAML. C'est la version TYPÉE du dict
/// Python (qui était `list[dict]`). Tous les champs spécifiques à un type
/// (url pour http, host/port pour tcp, container pour ssh-docker) sont
/// Optional et seulement utilisés par le checker correspondant.
public struct ServiceConfig: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let type: ServiceType
    public let critical: Bool
    public let monitoredBy: [String]
    public let description: String?

    // HTTP-specific
    public let url: String?
    public let okCodes: [Int]
    public let timeoutSeconds: TimeInterval

    // TCP-specific
    public let host: String?
    public let port: Int?

    // ssh-docker specific
    public let container: String?

    // ssh-json specific : contrat de santé JSON lu par SSH (cf HealthFile).
    /// Chemin ABSOLU du fichier sur l'hôte distant (`host`, alias SSH).
    public let path: String?
    /// Sonde à extraire dans `checks`. nil = entrée « agrégateur » : elle ne juge
    /// aucun contenu, elle porte la fraîcheur + la joignabilité (propriétaire
    /// unique de l'alerte, pour ne pas sonner N fois sur une seule cause racine).
    public let checkKey: String?
    /// Âge au-delà duquel le contrat est périmé. Défaut 900 s (l'agrégateur
    /// atelier-ops réécrit toutes les 5 min → 3 cycles ratés avant de crier).
    public let maxAgeSeconds: TimeInterval

    // plex-remote specific : identifiant machine du serveur Plex (Preferences.xml
    // ProcessedMachineIdentifier) → pour retrouver le serveur dans plex.tv/resources.
    public let machineId: String?

    // URL d'accès à un WebUI (optionnel, indépendant du type). Sert au bouton
    // "Ouvrir" dans la menubar — distinct de `url` qui sert au check HTTP.
    public let webUrl: String?

    // Provenance (manual vs npm) — informatif, sert pas pour le checking
    public let source: String?

    // Auto-restart (optionnel) — quand le service est confirmé DOWN, déclencher
    // un `ssh <host> docker start <container>`. Géré par DockerRestarter.
    public let autoRestart: AutoRestartConfig?

    /// OUVERT depuis P2f : `http`, `tcp`, `json` au cœur, les autres inscrits par un module (cf `TypeDeService`).
    public typealias ServiceType = TypeDeService

    enum CodingKeys: String, CodingKey {
        case id, name, type, critical, description, url, host, port, container, source, path
        case checkKey = "key"
        case maxAgeSeconds = "max_age_seconds"
        case okCodes = "ok_codes"
        case timeoutSeconds = "timeout_seconds"
        case monitoredBy = "monitored_by"
        case autoRestart = "auto_restart"
        case webUrl = "web_url"
        case machineId = "machine_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? self.id
        self.type = try c.decode(ServiceType.self, forKey: .type)
        self.critical = try c.decodeIfPresent(Bool.self, forKey: .critical) ?? false
        self.monitoredBy = try c.decodeIfPresent([String].self, forKey: .monitoredBy) ?? []
        self.description = try c.decodeIfPresent(String.self, forKey: .description)
        self.url = try c.decodeIfPresent(String.self, forKey: .url)
        // Par défaut : on accepte 200/301/302/307/308 — voir Python check_http.
        self.okCodes = try c.decodeIfPresent([Int].self, forKey: .okCodes) ?? [200, 301, 302, 307, 308]
        self.timeoutSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .timeoutSeconds) ?? 10
        self.host = try c.decodeIfPresent(String.self, forKey: .host)
        self.port = try c.decodeIfPresent(Int.self, forKey: .port)
        self.container = try c.decodeIfPresent(String.self, forKey: .container)
        self.path = try c.decodeIfPresent(String.self, forKey: .path)
        self.checkKey = try c.decodeIfPresent(String.self, forKey: .checkKey)
        self.maxAgeSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .maxAgeSeconds) ?? 900
        self.machineId = try c.decodeIfPresent(String.self, forKey: .machineId)
        self.source = try c.decodeIfPresent(String.self, forKey: .source)
        self.autoRestart = try c.decodeIfPresent(AutoRestartConfig.self, forKey: .autoRestart)
        self.webUrl = try c.decodeIfPresent(String.self, forKey: .webUrl)
    }
}

// MARK: - AutoRestartConfig (entrée optionnelle de chaque service)

/// Active le redémarrage automatique via `ssh <host> docker start <container>`
/// quand le service est confirmé DOWN. `host` est un alias SSH (resolu via
/// `~/.ssh/config`). `container` est optionnel : s'il n'est pas fourni, on
/// retombe sur `service.container`. `cooldownSeconds` borne la fréquence des
/// tentatives par conteneur (anti-boucle kill-restart-kill).
public struct AutoRestartConfig: Decodable, Sendable, Hashable {
    let enabled: Bool
    /// L'hôte écrit dans la config, nil s'il n'y en a pas.
    let hoteEcrit: String?
    let container: String?
    let cooldownSeconds: TimeInterval

    /// L'hôte du redémarrage : celui de la config, sinon l'hôte SSH par défaut du module qui redémarre les conteneurs
    /// (dans le produit privé, l'alias du serveur domestique, comme avant P2f), sinon rien (aucun module : `auto_restart` est dit au journal).
    var host: String { hoteEcrit ?? RegistreMoteur.produit.hoteSSHParDefaut ?? "" }

    enum CodingKeys: String, CodingKey {
        case enabled, host, container
        case cooldownSeconds = "cooldown_seconds"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.hoteEcrit = try c.decodeIfPresent(String.self, forKey: .host)
        self.container = try c.decodeIfPresent(String.self, forKey: .container)
        self.cooldownSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .cooldownSeconds) ?? 600
    }
}
