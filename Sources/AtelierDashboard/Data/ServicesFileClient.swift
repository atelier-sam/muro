import Foundation
import MonitorEngine

// Services LIVE en lisant les JSON écrits par le moteur dans son dossier d'état (contrat fichier
// existant) — read-only, AUCUNE modif de la prod. Cf AGENTS.md (invariant).
//   state.json    : {id: {consecutive_failures, history:[[ts,status,msg,latMs]]}}
//   services.json : config {name, critical, ...} par id
// Le parseur est pur → testable.

enum ServicesParser {

    /// - `defautDeSondeIds` : les services (clés de state.json) dont le moteur dit que la sonde n'a PAS pu
    ///   être lancée ce cycle (`system.probe_fault_ids`). Ils sortent « non vérifiables » QUEL QUE SOIT
    ///   leur dernier verdict, vert compris : ce dernier verdict date d'avant le défaut, il ne vaut pas une
    ///   mesure. Les autres services gardent leur verdict : un vrai « en panne » reste une panne.
    static func parse(state stateData: Data, config configData: Data?, now: Date = Date(),
                      defautDeSondeIds: Set<String> = []) -> [ServiceItem] {
        guard let state = (try? JSONSerialization.jsonObject(with: stateData)) as? [String: Any] else { return [] }
        let cfg = configInfo(configData)
        let nowTs = now.timeIntervalSince1970

        var items: [ServiceItem] = []
        for (id, raw) in state {
            guard let entry = raw as? [String: Any] else { continue }
            let history = (entry["history"] as? [[Any]]) ?? []
            guard let last = history.last else { continue }
            let msg = (last.count > 2 ? last[2] as? String : nil) ?? ""
            let lat = (last.count > 3 ? (last[3] as? Int) ?? Int((last[3] as? Double) ?? 0) : 0)

            // FRAÎCHEUR (F1) : âge du dernier check réel (last_check_ts, sinon ts du
            // dernier point d'historique). Sans ça, une entrée figée était rejouée
            // VERTE indéfiniment (24 services « ok » non sondés depuis 12 j → faux all-clear).
            let ts = (entry["last_check_ts"] as? Double) ?? (last.first as? Double) ?? 0
            let age = ts > 0 ? nowTs - ts : 0
            // Orphelin = entrée d'une vieille config qui n'est PLUS sondée (>24 h) → on
            // l'ignore (un service réellement DOWN reste sondé, donc son ts reste frais).
            if age > 86_400 { continue }
            let stale = ts > 0 && age > 300   // pas vérifié depuis >5 min = pas fiable

            // STATUT DÉBOUNCÉ du watchdog (F5) : s'il fournit un `status` top-level
            // (ok / down_pending / down), on s'y FIE — un seul blip ne doit pas crier
            // « incident » alors que le watchdog est en down_pending silencieux (pas
            // encore d'alerte Telegram). Sinon (anciennes entrées/mocks) : repli sur le
            // brut + consecutive_failures.
            let fails = (entry["consecutive_failures"] as? Int) ?? 0
            let isDown: Bool, isPending: Bool
            if let top = entry["status"] as? String {
                isDown = (top == "down"); isPending = (top == "down_pending")
            } else {
                let rawLast = (last.count > 1 ? last[1] as? String : nil) ?? "ok"
                isDown = (rawLast != "ok") || fails > 0; isPending = false
            }

            let recentLats = history.suffix(3).compactMap { row -> Int? in
                guard row.count > 3, (row[1] as? String) == "ok" else { return nil }
                return (row[3] as? Int) ?? Int((row[3] as? Double) ?? 0)
            }
            let sustainedSlow = recentLats.count >= 3 && recentLats.allSatisfy { $0 > 1500 }
            // AMBRE EXPLICITE : un check peut être OK pour le moteur (donc pas
            // d'alerte Telegram) tout en ayant quelque chose à signaler — « nouvelle
            // version en attente », « 1 guide au titre périmé », « état périmé ».
            // Convention : le rawStatus commence par "warn: " (cf HealthFile).
            // Les deux mots-clés historiques (relais/dégradé) restent reconnus.
            let flagged = msg.hasPrefix(Self.warnPrefix)
            let reason = Self.stripWarn(msg)
            let degraded = flagged
                || msg.lowercased().contains("relais") || msg.lowercased().contains("dégradé")

            let st: ServiceItem.Status
            if isDown { st = .down }                  // confirmé (= moment de l'alerte Telegram)
            else if isPending { st = .warn }          // en cours de vérification
            else if stale { st = .warn }              // périmé → jamais vert en aveugle
            else if degraded || sustainedSlow { st = .warn }
            else { st = .ok }

            let meta: String
            switch st {
            case .down: meta = msg.isEmpty ? L("hors-ligne") : msg
            case .warn:
                if isPending { meta = L("vérification…") }
                else if stale { meta = L("non vérifié depuis \(Self.ageLabel(age))") }
                // La RAISON plutôt qu'une latence : « 42 ms ↑ » ne dit rien sur un
                // service dégradé, et rien du tout sur une sonde de contenu.
                // Seulement la tête de phrase : la ligne est en lineLimit(1) sur un
                // écran de 5". Le détail chiffré part dans `log` (vue dépliée).
                else if degraded { meta = Self.headline(reason) }
                else { meta = "\(lat) ms ↑" }
            case .ok:   meta = lat > 0 ? "\(lat) ms" : "OK"
            }

            // log = derniers échecs (pour le bouton « prompt IA »). Pour un service
            // ambre, c'est le détail complet que la ligne n'a pas la place d'afficher.
            let log: String?
            if st == .down {
                log = history.suffix(3).compactMap { row -> String? in
                    guard row.count > 2, let s = row[1] as? String, s != "ok" else { return nil }
                    return "\(row[2])"
                  }.joined(separator: "\n").nilIfEmpty ?? msg
            } else if degraded, reason != Self.headline(reason) {
                log = reason
            } else {
                log = nil
            }

            let info = cfg[id]
            var item = ServiceItem(name: clean(info?.name ?? id), status: st, meta: meta, log: log,
                                   critical: info?.critical ?? true,
                                   container: info?.container, webURL: info?.webURL)
            let debut = (entry["status_since_ts"] as? Double) ?? 0
            if st != .ok, debut > 0 { item.depuis = Date(timeIntervalSince1970: debut) }
            if stale, st != .down, !isPending {
                item.nonVerifie = true
                item.vu = Date(timeIntervalSince1970: ts)
                item.depuis = nil
            }
            items.append(defautDeSondeIds.contains(id) ? item.marqueNonVerifiable() : item)
        }
        // incidents d'abord, puis warnings, puis ok ; nom stable en tie-break
        let rank: (ServiceItem.Status) -> Int = { switch $0 { case .down: 0; case .warn: 1; case .ok: 2 } }
        let sorted = items.sorted { a, b in
            rank(a.status) != rank(b.status) ? rank(a.status) < rank(b.status) : a.name < b.name
        }
        // dédoublonne par nom (le watchdog double souvent container + URL) en
        // gardant le pire statut (déjà en tête après le tri) ; la criticité est
        // OR-ée (si une variante est critique, le service l'est).
        var seen = Set<String>()
        var result: [ServiceItem] = []
        for item in sorted {
            if seen.insert(item.name).inserted { result.append(item) }
            else if item.critical, let i = result.firstIndex(where: { $0.name == item.name }) {
                result[i].critical = true
            }
        }
        return result
    }

    /// Drapeaux du bloc `system` de services.json (écrit par le moteur). Une clé ABSENTE vaut false / vide :
    /// un services.json d'avant ce contrat ne doit rien allumer.
    struct SystemFlags: Equatable, Sendable {
        /// Ancre réseau muette : le Mac n'a plus de réseau, le moniteur ne voit rien.
        var blind = false
        /// Mac en veille (attendu, pas une anomalie).
        var asleep = false
        /// Le Mac n'a pas pu LANCER des sondes (plus de flux réseau pour le processus) : `probe_fault > 0`.
        var probeFault = false
        /// Presque tout échoue mais le serveur tourne (gel corrélé, panne massive étouffée).
        var probesSuspect = false
        /// QUELS services n'ont pas pu être sondés (`probe_fault_ids`). Absent = aucun : le mur ne
        /// recolore alors aucun service (il ne devine pas lesquels).
        var probeFaultIds: Set<String> = []
        /// Pourquoi l'app se relancera ou non (`probe_fault_relaunch`), écrit par le moteur. nil = clé
        /// absente (ancien moteur) ou valeur inconnue : le mur ne promet RIEN.
        var probeFaultRelaunch: RaisonDeRelance? = nil
    }

    /// Bloc `system` du services.json : aveuglement réseau, veille, défaut de sonde, sondes suspectes.
    static func systemFlags(_ data: Data?) -> SystemFlags {
        guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sys = obj["system"] as? [String: Any] else { return SystemFlags() }
        return SystemFlags(
            blind: (sys["monitor_blind"] as? Bool) ?? false,
            asleep: (sys["mac_asleep"] as? Bool) ?? false,
            probeFault: ((sys["probe_fault"] as? Int) ?? 0) > 0,
            probesSuspect: (sys["probes_suspect"] as? Bool) ?? false,
            probeFaultIds: Set(((sys["probe_fault_ids"] as? [Any]) ?? []).compactMap { $0 as? String }),
            probeFaultRelaunch: (sys["probe_fault_relaunch"] as? String).flatMap(RaisonDeRelance.init(rawValue:))
        )
    }

    /// Âge lisible (min / h / j) pour « non vérifié depuis X ».
    private static func ageLabel(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        if m < 60 { return "\(m) min" }
        let h = m / 60
        return h < 24 ? "\(h) h" : "\(h / 24) j"
    }

    /// Raccourcit les noms pour l'affichage (strip préfixes techniques).
    /// Préfixe conventionnel d'un statut ambre émis par un check (cf HealthFile).
    static let warnPrefix = "warn: "

    /// Retire le préfixe technique avant affichage (« warn: Agenda lu » → « Agenda lu »).
    private static func stripWarn(_ msg: String) -> String {
        guard msg.hasPrefix(warnPrefix) else { return msg }
        return String(msg.dropFirst(warnPrefix.count))
    }

    /// Tête de phrase d'une raison « résumé · détail » (le détail va dans le log).
    private static func headline(_ reason: String) -> String {
        reason.components(separatedBy: " · ").first ?? reason
    }

    private static func clean(_ n: String) -> String {
        var s = n
        for pre in ["container ", "docker-"] where s.hasPrefix(pre) { s = String(s.dropFirst(pre.count)) }
        return s
    }

    typealias Info = (name: String?, critical: Bool, container: String?, webURL: String?)
    /// services.json : map d'id → config (soit au top, soit sous "services").
    private static func configInfo(_ data: Data?) -> [String: Info] {
        guard let data, let obj = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        let map: [String: Any]
        if let top = obj as? [String: Any], let nested = top["services"] as? [String: Any] { map = nested }
        else if let top = obj as? [String: Any] { map = top }
        else { return [:] }
        var out: [String: Info] = [:]
        for (id, v) in map where (v as? [String: Any]) != nil {
            let d = v as! [String: Any]
            out[id] = (d["name"] as? String, (d["critical"] as? Bool) ?? true,
                       d["container"] as? String, d["web_url"] as? String)
        }
        return out
    }
}

/// Pourquoi l'app se relancera ou non quand ses sondes ne peuvent plus s'ouvrir, TELLE QUE LE MOTEUR
/// L'ÉCRIT (`system.probe_fault_relaunch`). Le mur ne la déduit jamais : il ne voit ni le réglage, ni la
/// pause launchd, ni la date de la dernière relance. Les valeurs brutes sont un contrat avec le moteur
/// (`ProbeFaultRelaunch.Raison`) : épinglées par des littéraux des deux côtés.
enum RaisonDeRelance: String, Equatable, Sendable, CaseIterable {
    case prevue
    case coupee
    case enPause = "en_pause"
    case tropRecente = "trop_recente"
    case partielle
}

extension ServiceItem {
    /// Libellé d'un service dont le verdict ne peut pas être cru.
    static var libelleNonVerifiable: String { L("non vérifiable") }

    /// Le même service, en ambre « non vérifiable » : ni rouge (fausse panne), ni vert (faux « tout va
    /// bien »). Le dernier verdict reste lisible dans le détail, étiqueté non fiable.
    func marqueNonVerifiable() -> ServiceItem {
        var x = self
        x.status = .warn
        x.nonVerifie = true
        x.depuis = nil
        x.log = [L("Dernier verdict (non fiable) : \(meta)"), log].compactMap { $0 }.joined(separator: "\n")
        x.meta = Self.libelleNonVerifiable
        return x
    }
}

// Santé du FLUX de surveillance lui-même (pas des services) : le watchdog écrit-il
// encore ? est-il aveugle (réseau du Mac coupé) ? Sert à dire la vérité au lieu de
// peindre du vert périmé, et à NE PAS notifier pendant une perte réseau.
struct FeedHealth: Sendable, Equatable {
    var items: [ServiceItem]
    var stale: Bool            // le watchdog n'écrit plus (state.json OU services.json trop vieux)
    var ageSeconds: TimeInterval
    var monitorBlind: Bool     // watchdog aveugle : le Mac n'a plus de réseau (ancre 1.1.1.1 KO)
    var macAsleep: Bool        // Mac en veille (attendu, pas une anomalie)
    var probeFault: Bool = false      // le Mac n'a pas pu lancer des sondes (flux réseau épuisés)
    var probesSuspect: Bool = false   // presque tout échoue mais le serveur tourne
    var probeFaultRelaunch: RaisonDeRelance? = nil   // écrit par le moteur ; nil = aucune promesse

    /// Les verdicts « en panne » de ce flux ne sont pas fiables : ils viennent de sondes que le Mac n'a
    /// pas pu faire, ou de sondes suspectes. (La cécité et la péremption ont leurs propres bannières
    /// et ne changent pas la couleur des services.)
    var unreliable: Bool { probeFault || probesSuspect }

    /// Au-delà, un fichier du watchdog est considéré mort.
    static let seuilPeremption: TimeInterval = 120
}

struct ServicesFileClient: DashboardSource {
    private var dir: URL {
        IdentiteProduit.courante.dossierEtat
    }
    func fetch() async -> [ServiceItem]? { fetchFeed()?.items.nilIfEmpty }

    /// Lecture enrichie : services + santé du flux (fraîcheur des fichiers + bloc system).
    func fetchFeed(now: Date = Date()) -> FeedHealth? {
        let stateURL = dir.appending(path: "state.json")
        let configURL = dir.appending(path: "services.json")
        guard let state = try? Data(contentsOf: stateURL) else { return nil }
        let config = try? Data(contentsOf: configURL)
        func age(_ url: URL) -> TimeInterval? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate]
                .flatMap { $0 as? Date }.map { now.timeIntervalSince($0) }
        }
        return Self.lire(state: state, config: config, now: now,
                         stateAge: age(stateURL) ?? .greatestFiniteMagnitude,
                         configAge: config == nil ? nil : age(configURL))
    }

    /// Construit la santé du flux à partir des DEUX fichiers et de leur âge. Pur (aucune E/S) : testé.
    ///
    /// Un drapeau lu dans un fichier MORT ne vaut rien. `services.json` est réécrit à CHAQUE cycle du
    /// moteur, cécité et gel compris ; s'il a plus de `seuilPeremption`, le moteur n'écrit plus : on
    /// ignore TOUS ses drapeaux (cécité, défaut de sonde, sondes suspectes, services en défaut, raison de
    /// relance) et le flux est dit périmé, au lieu de peindre « le Mac ne peut plus sonder » ou
    /// « surveillance en pause » comme s'il y avait encore quelqu'un pour le dire.
    ///
    /// Pourquoi l'âge de `services.json` et non celui de `state.json` : le moteur ne réécrit PAS
    /// `state.json` pendant une cécité ou un gel corrélé (jusqu'à 600 s). Se fier à lui ferait afficher
    /// « Watchdog hors-ligne » pendant une vraie cécité, le moteur étant pourtant bien vivant.
    /// `configAge == nil` (fichier absent) : pas de drapeaux, et pas de péremption de ce côté.
    static func lire(state: Data, config: Data?, now: Date, stateAge: TimeInterval,
                     configAge: TimeInterval?) -> FeedHealth {
        let drapeauxMorts = (configAge ?? 0) > FeedHealth.seuilPeremption
        let sys = drapeauxMorts ? ServicesParser.SystemFlags() : ServicesParser.systemFlags(config)
        let items = ServicesParser.parse(state: state, config: config, now: now,
                                         defautDeSondeIds: sys.probeFaultIds)
        return FeedHealth(items: items,
                          stale: stateAge > FeedHealth.seuilPeremption || drapeauxMorts,
                          ageSeconds: max(stateAge, configAge ?? 0),
                          monitorBlind: sys.blind, macAsleep: sys.asleep,
                          probeFault: sys.probeFault, probesSuspect: sys.probesSuspect,
                          probeFaultRelaunch: sys.probeFaultRelaunch)
    }
}

private extension Array where Element == ServiceItem {
    var nilIfEmpty: [ServiceItem]? { isEmpty ? nil : self }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }
