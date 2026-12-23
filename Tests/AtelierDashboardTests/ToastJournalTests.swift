import XCTest
import OSLog
import MonitorEngine
@testable import AtelierDashboard

/// Un bandeau d'erreur ou d'avertissement laisse une trace relisable après coup (22/11 : l'erreur de « Gestion
/// serveur » avait disparu avant que quiconque puisse la recopier). Preuve par le VRAI journal du processus.
@MainActor
final class ToastJournalTests: XCTestCase {
    private func entreesBandeau(depuis debut: Date) throws -> [String] {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        return try store.getEntries(at: store.position(date: debut))
            .compactMap { $0 as? OSLogEntryLog }
            .filter { $0.subsystem == IdentiteProduit.courante.identifiantPaquet && $0.category == "bandeau" }
            .map(\.composedMessage)
    }

    func testUneErreurEtUnAvertissementSontJournalisesPasUneInfo() throws {
        let debut = Date().addingTimeInterval(-1)
        let jeton = UUID().uuidString
        let centre = ToastCenter()
        centre.show("erreur \(jeton)", style: .error)
        centre.show("avertissement \(jeton)", style: .warning)
        centre.show("info \(jeton)", style: .info)
        centre.show("succès \(jeton)", style: .success)

        let lus = try entreesBandeau(depuis: debut).filter { $0.contains(jeton) }
        XCTAssertTrue(lus.contains("erreur \(jeton)"), "l'erreur doit être relisable dans le journal : \(lus)")
        XCTAssertTrue(lus.contains("avertissement \(jeton)"), "l'avertissement aussi : \(lus)")
        XCTAssertFalse(lus.contains { $0.hasPrefix("info") || $0.hasPrefix("succès") },
                       "une info ou un succès n'encombre pas le journal : \(lus)")
    }
}
