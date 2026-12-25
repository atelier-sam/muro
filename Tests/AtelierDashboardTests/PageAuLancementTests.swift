import XCTest
@testable import AtelierDashboard

/// La page demandée avant une relance s'ouvre une fois, et seulement si elle est déclarée.
final class PageAuLancementTests: XCTestCase {
    /// Un nom par processus : `swift test --parallel` joue ces essais en même temps, et chacun effaçait le réglage des autres.
    private let suite = "essai.page-au-lancement.\(ProcessInfo.processInfo.processIdentifier)"
    private var reglages: UserDefaults!

    override func setUp() {
        reglages = UserDefaults(suiteName: suite)
        reglages.removePersistentDomain(forName: suite)
    }

    override func tearDown() { reglages.removePersistentDomain(forName: suite) }

    func testSansDemandeRienNeSOuvre() {
        XCTAssertNil(PageAuLancement.prendre(reglages))
    }

    func testUneDemandeSertUneSeuleFois() {
        reglages.set("carteServices", forKey: PageAuLancement.cle)
        XCTAssertEqual(PageAuLancement.prendre(reglages), .carteServices)
        XCTAssertNil(PageAuLancement.prendre(reglages))
    }

    func testUnePageInconnueEstRefuseeEtEffacee() {
        reglages.set("nimporte-quoi", forKey: PageAuLancement.cle)
        XCTAssertNil(PageAuLancement.prendre(reglages))
        XCTAssertNil(reglages.string(forKey: PageAuLancement.cle))
    }
}
