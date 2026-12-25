// TelegramClient.swift
//
// Port de src/telegram.py. Trois responsabilités :
//   1. POST sur api.telegram.org/bot.../sendMessage avec format HTML
//   2. Le cooldown des alertes, lu et noté dans le MAGASIN du produit (`MagasinCooldown`) : produit privé, le state.json
//      DISTANT du serveur, partagé avec son watchdog (module du moteur privé, P2f) ; sans module, en mémoire
//   3. format_down_message / format_recovery_message — strings identiques
//      au Python pour cohérence visuelle dans le chan Telegram
//
// Secrets : lus depuis env vars TELEGRAM_BOT_TOKEN + TELEGRAM_CHAT_ID
// (idem launchd plist Python).

import Foundation

// `package` (lot L7, 17/12) : les modules de l'atelier qui alertent (la synchro des cookies) passent par cette porte et son
// cooldown partagé, jamais par un second écrivain du state.json.
public enum TelegramClient {

    private static let apiHost = "https://api.telegram.org"

    /// Le magasin du cooldown du produit (cf `RegistreMoteur`).
    public static var magasin: any MagasinCooldown { RegistreMoteur.produit.magasin }

    /// L'envoi réel, que les bancs remplacent (aucun bancs n'envoie à Telegram).
    public typealias Poster = @Sendable (String) async -> Bool
    public static let posterReel: Poster = { await postRaw(text: $0) }

    // MARK: - Format messages

    // TOUT ce qui vient d'ailleurs est échappé (nom, statut brut, source, ancre) : l'API lit le message en HTML et refuse
    // en entier celui qui porte un « < » nu. L'alerte n'arrivait alors jamais, rejouée en échec à chaque cycle.

    static func formatDownMessage(serviceName: String, rawStatus: String, source: String) -> String {
        """
        🚨 <b>\(echapper(serviceName))</b> — injoignable
        📡 <code>\(echapper(rawStatus))</code>
        🔭 détecté par <i>\(echapper(source))</i>
        """
    }

    static func formatRecoveryMessage(serviceName: String, rawStatus: String, source: String) -> String {
        """
        🟢 <b>\(echapper(serviceName))</b> — rétabli
        📡 <code>\(echapper(rawStatus))</code>
        🔭 détecté par <i>\(echapper(source))</i>
        """
    }

    // MARK: - Format messages consolidés (disjoncteur Backend)

    /// Alerte unique « panne massive » : l'ancre réseau répond mais une
    /// grosse fraction des services échoue (serveur réellement tombé).
    /// Remplace ~N alertes individuelles par un seul message.
    static func formatMassOutageMessage(downServiceNames: [String], total: Int) -> String {
        let listed = downServiceNames.prefix(15).map { "• \(echapper($0))" }.joined(separator: "\n")
        let extra = downServiceNames.count > 15 ? "\n… +\(downServiceNames.count - 15) autres" : ""
        return """
        ⚠️ <b>Panne massive</b> — \(downServiceNames.count)/\(total) services injoignables
        🔭 ancre réseau OK → la panne est réelle
        \(listed)\(extra)
        """
    }

    // MARK: - Format messages groupés (panne commune sous le quorum, cf `PlanAlertes`)

    /// UN message pour des services tombés ensemble (au moins `ReglagesAlertes.seuilGroupe`) : leur nombre, leur
    /// cause commune si une domine, la liste, et les statuts bruts les plus fréquents (au plus trois).
    static func formatGroupedDownMessage(services: [(nom: String, rawStatus: String)], cause: String?,
                                         source: String) -> String {
        let n = services.count
        let entete = "⚠️ <b>\(n) services ne répondent plus</b>" + (cause.map { " (\(echapper($0)))" } ?? "")
        let liste = services.prefix(15).map { "• \(echapper($0.nom))" }.joined(separator: "\n")
            + (n > 15 ? "\n… +\(n - 15) autres" : "")
        var comptes: [String: Int] = [:]
        for s in services where !s.rawStatus.isEmpty { comptes[s.rawStatus, default: 0] += 1 }
        let statuts = comptes.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(3)
            .map { "<code>\(echapper($0.key))</code>" + ($0.value > 1 ? " ×\($0.value)" : "") }
            .joined(separator: " · ")
        return entete + "\n" + liste
            + (statuts.isEmpty ? "" : "\n📡 \(statuts)")
            + "\n🔭 détecté par <i>\(echapper(source))</i>"
    }

    /// UN message de retour pour des services prévenus revenus ensemble. « Tout est revenu » seulement si plus aucun
    /// service dont l'utilisateur a reçu l'alerte n'est en panne ; sinon le compte, et ce qui reste en panne, nommé.
    static func formatGroupedRecoveryMessage(nombre: Int, dureeSecondes: TimeInterval?, encoreEnPanne: [String],
                                             source: String) -> String {
        let duree = dureeSecondes.map { "panne de \(formatDuree($0))" }
        let signature = "\n🔭 détecté par <i>\(echapper(source))</i>"
        if encoreEnPanne.isEmpty {
            return "✅ <b>Tout est revenu</b> (\(nombre) services" + (duree.map { ", \($0)" } ?? "") + ")" + signature
        }
        let restants = encoreEnPanne.prefix(10).map(echapper).joined(separator: ", ")
            + (encoreEnPanne.count > 10 ? " … +\(encoreEnPanne.count - 10)" : "")
        return "🟢 <b>\(nombre) services sont revenus</b>" + (duree.map { " (\($0))" } ?? "")
            + "\n⚠️ toujours en panne : \(restants)" + signature
    }

    /// « moins d'une minute », « 3 min », « 1 h 05 ».
    static func formatDuree(_ secondes: TimeInterval) -> String {
        let s = max(0, Int(secondes.rounded()))
        if s < 60 { return "moins d'une minute" }
        // Arrondi AVANT de choisir la forme : 59 min 40 s se dit « 1 h 00 », jamais « 60 min ».
        let minutes = s < 3600 ? Int((Double(s) / 60).rounded()) : s / 60
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h " + String(format: "%02d", minutes % 60)
    }

    /// Échappement HTML de l'API Telegram (`parse_mode=HTML`) : &, <, >.
    static func echapper(_ texte: String) -> String {
        // `.literal` : sans elle, un « < » suivi d'un accent combinant est vu comme un autre caractère et passe nu.
        texte.replacingOccurrences(of: "&", with: "&amp;", options: .literal)
            .replacingOccurrences(of: "<", with: "&lt;", options: .literal)
            .replacingOccurrences(of: ">", with: "&gt;", options: .literal)
    }

    /// Rétablissement consolidé après une panne massive.
    static func formatMassRecoveryMessage(total: Int) -> String {
        """
        🟢 <b>Panne massive résolue</b> — les services répondent à nouveau (\(total) surveillés)
        """
    }

    /// Avis throttlé : le watchdog a perdu le réseau, surveillance suspendue.
    /// Évite de confondre « tout est tombé » avec « je ne vois plus rien ».
    static func formatBlindMessage(anchor: String) -> String {
        """
        🟠 <b>Surveillance en pause</b>
        Le watchdog ne joint plus le réseau (ancre <code>\(echapper(anchor))</code> injoignable).
        Aucune alerte service tant que la connectivité n'est pas revenue.
        """
    }

    /// Reprise de la surveillance après une cécité réseau.
    static func formatBlindRecoveryMessage() -> String {
        """
        🟢 <b>Surveillance reprise</b> — le watchdog a retrouvé le réseau.
        """
    }

    /// Avis UNIQUE (throttlé 1/h par le Backend) : les sondes du Mac échouent parce que SON processus
    /// ne peut plus ouvrir de connexion (ENOMEM/ENOBUFS/EMFILE/ENFILE), pas parce que les services
    /// sont tombés. Jamais un message par service : 30 sondes en défaut = 1 avis, pas 30 alertes.
    static func formatProbeFaultMessage(count: Int, total: Int, errno: Int?, relaunch: Bool) -> String {
        let code = errno.map { " (errno \($0))" } ?? ""
        let suite = relaunch
            ? "L'app va se relancer d'elle-même si cela dure."
            : "Relance l'app pour retrouver des sondes."
        return """
        🟠 <b>Sondes du Mac en défaut</b>
        Le Mac ne peut plus ouvrir de connexion réseau\(code) : \(count)/\(total) sondes ne mesurent plus.
        Ce n'est pas une panne des services — aucune alerte service tant que cela dure.
        \(suite)
        """
    }

    /// Avis de relance automatique, envoyé AVANT `exit(0)` (le processus ne peut pas le dire après).
    static func formatProbeFaultRelaunchMessage(cycles: Int) -> String {
        """
        🔄 <b>Relance de l'app</b> — ses sondes sont aveugles depuis \(cycles) cycles de suite.
        Elle se relance pour retrouver des connexions réseau.
        """
    }

    static func formatProbeFaultRecoveryMessage() -> String {
        """
        🟢 <b>Sondes rétablies</b> — le Mac mesure de nouveau ses services.
        """
    }

    // MARK: - POST Telegram

    /// POST gaté par le toggle de l'event. Si l'event est désactivé côté
    /// Paramètres → Notifications, retourne `false` sans envoyer.
    /// Utilise `postRaw` en interne — le test manuel passe par celui-là.
    static func post(text: String, event: TelegramEvent) async -> Bool {
        if !TelegramSettings.isEnabledStatic(event) {
            FileHandle.standardError.write(Data(
                "[telegram] skip \(event.rawValue): event désactivé (Paramètres)\n".utf8
            ))
            return false
        }
        return await postRaw(text: text)
    }

    /// POST low-level — sans gating event. Utilisé par le bouton « test »
    /// des Paramètres et indirectement par `post(text:event:)`. True si HTTP 200.
    static func postRaw(text: String) async -> Bool {
        let token = await TelegramSettings.lireBotToken()
        let chatId = await TelegramSettings.lireChatId()
        guard !token.isEmpty, !chatId.isEmpty else {
            FileHandle.standardError.write(Data("[telegram] TELEGRAM_BOT_TOKEN/CHAT_ID manquant\n".utf8))
            return false
        }

        guard let url = URL(string: "\(apiHost)/bot\(token)/sendMessage") else { return false }

        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "chat_id", value: chatId),
            URLQueryItem(name: "text", value: text),
            URLQueryItem(name: "parse_mode", value: "HTML"),
            URLQueryItem(name: "disable_web_page_preview", value: "true"),
        ]
        let bodyString = components.query ?? ""
        let bodyData = bodyString.data(using: .utf8) ?? Data()

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                return true
            }
            return false
        } catch {
            FileHandle.standardError.write(Data("[telegram] POST failed: \(error)\n".utf8))
            return false
        }
    }

    // MARK: - Alerte avec cooldown partagé

    /// Tente d'envoyer un message Telegram, en respectant le cooldown du magasin
    /// du produit (dans le produit privé, le state.json distant du serveur). Cooldown=0 force l'envoi (cas recovery).
    /// Résultat d'un envoi : distingue l'ÉCHEC réseau (à rejouer, anti alerte perdue T1)
    /// du skip VOLONTAIRE (cooldown anti-flap / event désactivé → ne PAS rejouer).
    public enum AlertOutcome: Sendable, Equatable { case sent, skippedCooldown, skippedDisabled, failedToSend }

    /// - Parameter localFloorTs: plancher de cooldown LOCAL (epoch) connu de
    ///   l'appelant (le backend, qui possède le state local). La cooldown vit
    ///   normalement dans le state.json DISTANT (serveur) pour être partagée
    ///   Mac↔serveur ; mais ce store est illisible précisément quand le serveur est
    ///   en panne (il l'héberge) → le magasin revient vide → cooldown=0
    ///   → re-spam à chaque redémarrage du watchdog. Ce plancher local (qui,
    ///   lui, survit) borne la cooldown vers le bas. STRICTEMENT conservateur :
    ///   il ne fait qu'AUGMENTER `lastAlertTs`, donc ne peut jamais provoquer un
    ///   envoi qui n'aurait pas eu lieu — seulement en supprimer un déjà couvert.
    @discardableResult
    public static func sendAlertWithCooldown(
        serviceId: String,
        text: String,
        cooldownSeconds: TimeInterval,
        source: String,
        event: TelegramEvent,
        localFloorTs: TimeInterval = 0,
        magasin: any MagasinCooldown = TelegramClient.magasin,
        poster: Poster = TelegramClient.posterReel
    ) async -> AlertOutcome {
        // Gate event : si l'utilisateur a désactivé ce type, on ne fait rien.
        if !TelegramSettings.isEnabledStatic(event) {
            FileHandle.standardError.write(Data(
                "[telegram] skip \(serviceId)/\(event.rawValue): event désactivé\n".utf8
            ))
            return .skippedDisabled
        }
        var store = await magasin.lire()
        var state = store.get(serviceId)
        // Plancher local : si le store distant est plus vieux (ou vide car SSH KO),
        // on retient le dernier envoi connu localement.
        if localFloorTs > state.lastAlertTs {
            state.lastAlertTs = localFloorTs
        }

        if cooldownSeconds > 0, inCooldown(state: state, cooldownSeconds: cooldownSeconds) {
            let remaining = Int(cooldownSeconds - (Date().timeIntervalSince1970 - state.lastAlertTs))
            FileHandle.standardError.write(Data(
                "[telegram] skip \(serviceId): cooldown actif (\(remaining)s restants, dernier par \(state.lastAlertSource))\n".utf8
            ))
            return .skippedCooldown
        }

        // Échec d'ENVOI (réseau) → l'appelant doit rejouer (sinon alerte perdue, T1).
        if !(await poster(text)) {
            return .failedToSend
        }

        state.lastAlertTs = Date().timeIntervalSince1970
        state.lastAlertSource = source
        store.set(serviceId, state)
        if await !magasin.ecrire(store) {
            FileHandle.standardError.write(Data(
                "[telegram] WARN: alert sent but cooldown store update failed for \(serviceId)\n".utf8
            ))
        }
        return .sent
    }

    // MARK: - Alertes par service, seules ou groupées (cf `PlanAlertes`)

    /// Les services de `ids` dont l'alerte down tomberait dans le cooldown partagé. UNE lecture du state.json
    /// distant pour tout le lot (au lieu d'une par service), plancher local compris (cf `sendAlertWithCooldown`).
    static func servicesEnCooldown(_ ids: [String], cooldownSeconds: TimeInterval,
                                   planchersLocaux: [String: TimeInterval],
                                   magasin: any MagasinCooldown = TelegramClient.magasin) async -> [String: TimeInterval] {
        guard cooldownSeconds > 0, !ids.isEmpty else { return [:] }
        let distant = await magasin.lire()
        let enCooldown = PlanAlertes.enCooldown(
            ids,
            dernierEnvoi: { max(distant.states[$0]?.lastAlertTs ?? 0, planchersLocaux[$0] ?? 0) },
            cooldownSecondes: cooldownSeconds,
            maintenant: Date().timeIntervalSince1970)
        for id in ids where enCooldown[id] != nil {
            FileHandle.standardError.write(Data("[telegram] skip \(id): cooldown actif\n".utf8))
        }
        return enCooldown
    }

    /// Envoie un message qui parle de `ids` (un service, ou un groupe) : le cooldown a DÉJÀ été jugé
    /// (`servicesEnCooldown`). Gate de l'event, puis POST, puis `lastAlertTs` de chaque service dans le state.json
    /// distant, en UNE écriture : le partage du cooldown avec le serveur reste celui d'avant, service par service.
    static func envoyer(texte: String, ids: [String], source: String, event: TelegramEvent,
                        magasin: any MagasinCooldown = TelegramClient.magasin,
                        poster: Poster = TelegramClient.posterReel) async -> AlertOutcome {
        if !TelegramSettings.isEnabledStatic(event) {
            FileHandle.standardError.write(Data(
                "[telegram] skip \(ids.joined(separator: ","))/\(event.rawValue): event désactivé\n".utf8
            ))
            return .skippedDisabled
        }
        if !(await poster(texte)) { return .failedToSend }
        var store = await magasin.lire()
        let maintenant = Date().timeIntervalSince1970
        for id in ids {
            var state = store.get(id)
            state.lastAlertTs = maintenant
            state.lastAlertSource = source
            store.set(id, state)
        }
        if await !magasin.ecrire(store) {
            FileHandle.standardError.write(Data(
                "[telegram] WARN: alert sent but cooldown store update failed for \(ids.joined(separator: ","))\n".utf8
            ))
        }
        return .sent
    }
}
