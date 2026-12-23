// Checks+JSON.swift
//
// Check `json` : une réponse au contrat des plugins (un fichier local `path:` ou une adresse `url:`) devient
// un service du moteur — donc une alerte Telegram, par le SEUL émetteur qui existe. Un plugin ne parle jamais à
// Telegram : il écrit son statut, et c'est ce check, déclaré par la personne dans `services.yaml`, qui juge.
//
//   status ok       → OK
//   status warn     → OK + préfixe `warn: ` : ambre au mur, JAMAIS de Telegram (comme `ssh-json`)
//   status unknown  → OK + `warn: ` : « ne sait pas » n'est pas une panne, mais ce n'est pas du vert
//   status fail     → échec : alerte
//   réponse muette (plus vieille que `max_age_seconds`, ou datée du futur) → échec : un plugin mort ne
//                     signale pas sa propre mort, c'est ce check qui le fait
//   lecture impossible / contrat illisible → échec
//   Ce Mac ne peut plus ouvrir de connexion → DÉFAUT DE SONDE (`CheckResult.probeFault`), jamais une alerte
//
//     - id: plugin-sauvegarde
//       name: Sauvegarde (plugin)
//       type: json
//       path: /Users/exemple/Library/Application Support/AtelierDashboard/plugins/sauvegarde/etat.json
//       max_age_seconds: 900
//       timeout_seconds: 5
//       monitored_by: [mac]

import Foundation

enum VerdictJSON {
    /// Pur : la lecture, le seuil et l'heure en arguments.
    static func evaluer(lecture: Result<Data, EchecLecturePlugin>, maxAge: TimeInterval, maintenant: Date) -> HealthOutcome {
        let octets: Data
        switch lecture {
        case .failure(let e):
            return HealthOutcome(ok: false, rawStatus: e.phrase, error: e.phrase)
        case .success(let d):
            octets = d
        }
        let entete: EnteteReponsePlugin
        do { entete = try EnteteReponsePlugin.depuis(json: octets) }
        catch {
            let phrase = EchecLecturePlugin.contrat(error).phrase
            return HealthOutcome(ok: false, rawStatus: phrase, error: phrase)
        }
        let fraicheur = FraicheurPlugin.evaluer(generatedAtEpoch: entete.generatedAtEpoch,
                                                seuilSecondes: Int(maxAge.rounded(.up)),
                                                maintenant: Int(maintenant.timeIntervalSince1970))
        if let phrase = FraicheurPlugin.phrase(fraicheur) {
            return HealthOutcome(ok: false, rawStatus: phrase, error: phrase)
        }
        switch entete.statut {
        case .ok:
            return HealthOutcome(ok: true, rawStatus: entete.message ?? "ok", error: nil)
        case .warn:
            return HealthOutcome(ok: true, rawStatus: HealthOutcome.prefixeAmbre + (entete.message ?? "avertissement"), error: nil)
        case .unknown:
            return HealthOutcome(ok: true, rawStatus: HealthOutcome.prefixeAmbre + (entete.message ?? "état inconnu"), error: nil)
        case .fail:
            let texte = entete.message ?? "le plugin signale une panne"
            return HealthOutcome(ok: false, rawStatus: texte, error: texte)
        }
    }
}

extension Checks {
    static func checkJSON(url: String?, path: String?, maxAge: TimeInterval, timeoutSeconds: TimeInterval,
                          maintenant: Date = Date(),
                          session: URLSession? = nil) async -> CheckResult {
        let debut = Date()
        let lecture: Result<Data, EchecLecturePlugin>
        if let url {
            lecture = await LecteurPlugin.lire(http: url, echeance: timeoutSeconds, session: session)
        } else if let path {
            guard path.hasPrefix("/") else {
                return CheckResult(ok: false, statusCode: nil, latencyMs: 0,
                                   error: "path must be absolute", rawStatus: "config error")
            }
            lecture = LecteurPlugin.lire(fichier: path)
        } else {
            return CheckResult(ok: false, statusCode: nil, latencyMs: 0, error: "missing url or path", rawStatus: "config error")
        }
        let ms = Int(Date().timeIntervalSince(debut) * 1000)
        if case .failure(.defautDeSonde(let code)) = lecture { return .defautDeSonde(code: code, latencyMs: ms) }
        if case .failure(.annule) = lecture {
            return CheckResult(ok: false, statusCode: nil, latencyMs: ms, error: "cancelled", rawStatus: "JSON cancelled")
        }
        let verdict = VerdictJSON.evaluer(lecture: lecture, maxAge: maxAge, maintenant: maintenant)
        return CheckResult(ok: verdict.ok, statusCode: nil, latencyMs: ms, error: verdict.error, rawStatus: verdict.rawStatus)
    }
}
