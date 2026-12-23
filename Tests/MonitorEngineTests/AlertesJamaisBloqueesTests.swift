import Foundation
import Testing
@testable import MonitorEngine

// Une alerte ne se perd pas pour une question de forme (22/12, défauts trouvés en portant les règles en Rust).
@Suite("Alertes jamais bloquées, état et journal bornés")
struct AlertesJamaisBloqueesTests {

    /// Les seules balises d'un message : les siennes. Tout le reste est échappé.
    private func sansBalises(_ texte: String) -> String {
        ["<b>", "</b>", "<code>", "</code>", "<i>", "</i>"].reduce(texte) { $0.replacingOccurrences(of: $1, with: "") }
    }

    @Test("aucun « < » venu d'ailleurs n'arrive nu dans un message")
    func echappement() {
        let sale = "<html> & <b>x"
        let messages = [
            TelegramClient.formatDownMessage(serviceName: sale, rawStatus: sale, source: sale),
            TelegramClient.formatRecoveryMessage(serviceName: sale, rawStatus: sale, source: sale),
            TelegramClient.formatMassOutageMessage(downServiceNames: [sale], total: 3),
            TelegramClient.formatBlindMessage(anchor: sale),
        ]
        for m in messages {
            #expect(!sansBalises(m).contains("<") && m.contains("&lt;html&gt; &amp; &lt;b&gt;x"), "\(m)")
        }
        #expect(TelegramClient.echapper("<\u{301}&\u{20DD}") == "&lt;\u{301}&amp;\u{20DD}")
    }

    @Test("59 min 40 s se dit « 1 h 00 »")
    func duree() {
        #expect(TelegramClient.formatDuree(3569) == "59 min")
        #expect(TelegramClient.formatDuree(3580) == "1 h 00")
        #expect(TelegramClient.formatDuree(3600) == "1 h 00")
    }

    @Test("un service illisible dans state.json ne vide pas les autres")
    func etatPartiel() throws {
        let json = #"{"bon":{"status":"down","down_alert_sent":true},"casse":{"status":42},"autre":{"status":"ok"}}"#
        let store = try JSONDecoder().decode(RuntimeStore.self, from: Data(json.utf8))
        #expect(Set(store.states.keys) == ["bon", "autre"])
        #expect(store.states["bon"]?.status == "down" && store.states["bon"]?.downAlertSent == true)
    }

    @Test("le journal tourne passé sa borne, et ne garde qu'un ancien")
    func journal() throws {
        let dossier = FileManager.default.temporaryDirectory.appending(path: "journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let url = dossier.appending(path: "engine.log"), ancien = dossier.appending(path: "engine.log.1")
        try Data("dix octets".utf8).write(to: url)
        JournalMoteur.tourner(url, borne: 10)
        #expect(!FileManager.default.fileExists(atPath: ancien.path), "à la borne, rien ne bouge")
        try Data("onze octets".utf8).write(to: url)
        try Data("vieux".utf8).write(to: ancien)
        JournalMoteur.tourner(url, borne: 10)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try String(contentsOf: ancien, encoding: .utf8) == "onze octets")
    }
}
