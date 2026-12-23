// TelegramSettings.swift
//
// Source de vérité pour les réglages Telegram NON secrets : chat ID et un toggle
// par type d'événement (down, recovery, mass-outage, etc.).
//
// Persistance : UserDefaults (un plist EN CLAIR) — donc jamais le token du bot.
// Le token n'a qu'UNE maison : la ligne secrète « Telegram » de Réglages > Connexions,
// chaîne `SecretStore` (Keychain → env → source de secrets). Ce fichier ne l'écrit plus jamais et ne le
// lit plus qu'à travers cette chaîne (plus la variable d'environnement historique du LaunchAgent).
// Un reste éventuel dans UserDefaults est SUPPRIMÉ au lancement (`PurgeSecretsUserDefaults`).
//
// Le store est observé par la vue Notifications (Paramètres). Les méthodes
// statiques nonisolated permettent au TelegramClient et au Backend (appelés
// depuis n'importe quel thread) de lire les valeurs sans détour MainActor.

import Foundation
import Observation

public enum TelegramEvent: String, CaseIterable, Identifiable, Sendable {
    case down              // 🚨 service confirmé down
    case recovery          // 🟢 service rétabli
    case massOutage        // ⚠️ panne massive consolidée
    case massRecovery      // 🟢 panne massive résolue
    case blind             // 🟠 watchdog ne joint plus le réseau
    case blindRecovery     // 🟢 watchdog a retrouvé le réseau
    case autoRestart       // 🔄 auto-restart d'un container
    case cookieSync        // 🍪 erreur du module CookieSync
    case probeFault        // 🟠 le Mac ne peut plus ouvrir de connexion : ses sondes ne valent rien
    case probeFaultRecovery // 🟢 les sondes du Mac mesurent de nouveau

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .down:           return L("Service injoignable")
        case .recovery:       return L("Service rétabli")
        case .massOutage:     return L("Panne massive")
        case .massRecovery:  return L("Panne massive résolue")
        case .blind:          return L("Le Mac ne voit plus le réseau")
        case .blindRecovery:  return L("Le Mac voit de nouveau le réseau")
        case .autoRestart:    return L("Conteneur relancé tout seul")
        case .cookieSync:     return L("Échec de la synchronisation des cookies")
        case .probeFault:         return L("Sondes du Mac en défaut")
        case .probeFaultRecovery: return L("Sondes du Mac rétablies")
        }
    }

    public var emoji: String {
        switch self {
        case .down: return "🚨"
        case .recovery: return "🟢"
        case .massOutage: return "⚠️"
        case .massRecovery: return "🟢"
        case .blind: return "🟠"
        case .blindRecovery: return "🟢"
        case .autoRestart: return "🔄"
        case .cookieSync: return "🍪"
        case .probeFault: return "🟠"
        case .probeFaultRecovery: return "🟢"
        }
    }
}

@Observable
@MainActor
public final class TelegramSettings {
    public static let shared = TelegramSettings()

    /// Compteur incrémenté à chaque écriture, force re-render des vues qui
    /// l'observent. UserDefaults n'est pas tracké par @Observable.
    public private(set) var version: Int = 0

    // MARK: - Chat ID (UserDefaults > env var > source de secrets). Le token, lui, n'a pas de propriété ici :
    // un secret ne s'écrit pas dans un plist en clair (cf. l'en-tête).

    public var chatId: String {
        get { TelegramSettings.readChatId() }
        set {
            UserDefaults.standard.set(newValue, forKey: "watchdog.telegram.chat_id")
            version &+= 1
        }
    }

    /// Lecture thread-safe (utilisée par la propriété `chatId` depuis le fil principal).
    /// Lecture SYNCHRONE (repli sur le gestionnaire de secrets, bloquant si le cache est froid) : jamais depuis une vue ni le
    /// fil principal en dehors de ce getter, préférer `lireChatId()`.
    nonisolated static func readChatId() -> String {
        chatIdLocal() ?? SecretStore.value(.telegramChatId) ?? ""
    }

    /// Lecture ASYNCHRONE du token, sans jamais bloquer le fil appelant sur le gestionnaire de secrets (chantier CPU du 06/11).
    /// Variable d'environnement historique du LaunchAgent d'abord, puis la couche secrets unifiée
    /// (Keychain → env ATELIER_* → gestionnaire de secrets, jeton du bot Telegram du serveur) = la ligne « Telegram » de Connexions,
    /// même source que le dashboard : un seul bot, un seul token (M1).
    nonisolated public static func lireBotToken() async -> String {
        if let local = botTokenLocal() { return local }
        return await SecretStore.valeur(.telegramToken) ?? ""
    }

    nonisolated public static func lireChatId() async -> String {
        if let local = chatIdLocal() { return local }
        return await SecretStore.valeur(.telegramChatId) ?? ""
    }

    /// La variable d'environnement SEULE ; nil si absente ou vide. Jamais UserDefaults : un plist en clair
    /// n'est pas un gestionnaire de secrets (règle, « jamais un secret en clair dans un fichier »).
    private nonisolated static func botTokenLocal() -> String? {
        if let env = ProcessInfo.processInfo.environment["TELEGRAM_BOT_TOKEN"], !env.isEmpty { return env }
        return nil
    }

    private nonisolated static func chatIdLocal() -> String? {
        let ud = UserDefaults.standard.string(forKey: "watchdog.telegram.chat_id") ?? ""
        if !ud.isEmpty { return ud }
        if let env = ProcessInfo.processInfo.environment["TELEGRAM_CHAT_ID"], !env.isEmpty { return env }
        return nil
    }

    // MARK: - Events ON/OFF (défaut true partout)

    private func eventKey(_ event: TelegramEvent) -> String {
        "watchdog.telegram.event.\(event.rawValue)"
    }

    public func isEnabled(_ event: TelegramEvent) -> Bool {
        Self.isEnabledStatic(event)
    }

    public func setEnabled(_ event: TelegramEvent, _ value: Bool) {
        UserDefaults.standard.set(value, forKey: "watchdog.telegram.event.\(event.rawValue)")
        version &+= 1
    }

    /// Variante thread-safe utilisée par le Backend/Client.
    nonisolated static func isEnabledStatic(_ event: TelegramEvent) -> Bool {
        UserDefaults.standard.object(forKey: "watchdog.telegram.event.\(event.rawValue)")
            as? Bool ?? true
    }

    // MARK: - Test : envoyer un message de validation

    /// Envoie un message-test pour valider la config courante (bot + chat).
    /// Retourne (succès, message à afficher).
    @MainActor
    public func sendTestMessage() async -> (Bool, String) {
        let ok = await TelegramClient.postRaw(
            text: "✅ <b>Test depuis le Watchdog</b>\n"
                + "Configuration Telegram OK — \(Date().formatted(date: .abbreviated, time: .standard))"
        )
        return (ok,
                ok ? "Message envoyé sur Telegram."
                   : "Échec : vérifie le bot token, le chat ID et la connexion réseau.")
    }
}
