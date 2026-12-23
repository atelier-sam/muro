import XCTest
@testable import AtelierDashboard

/// Le don : ce qui part, et la seule page qui s'ouvre. Aucun réseau.
final class SoutienProduitTests: XCTestCase {
    private let soutien = SoutienProduit(service: URL(string: "https://dons.example.com")!, projet: "essai")

    func testLaDemandeNeDitQueLeMontantEtLeProjet() throws {
        let r = soutien.requete(euros: 5)
        XCTAssertEqual(r.url?.absoluteString, "https://dons.example.com/checkout")
        XCTAssertEqual(r.httpMethod, "POST")
        let corps = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.httpBody)) as? NSDictionary)
        XCTAssertEqual(corps, ["amountCents": 500, "project": "essai", "isPublic": false])
    }

    func testSeuleUnePageDeStripeSOuvre() throws {
        let lire = { (url: String, statut: Int) in try SoutienProduit.page(Data(#"{"url":"\#(url)"}"#.utf8), statut: statut) }
        XCTAssertEqual(try lire("https://checkout.stripe.com/c/pay/x", 200).host(), "checkout.stripe.com")
        for (url, statut) in [("https://checkout.stripe.com.example.com/x", 200), ("http://checkout.stripe.com/x", 200),
                              ("file:///etc/hosts", 200), ("https://checkout.stripe.com/x", 500), ("", 200)] {
            XCTAssertThrowsError(try lire(url, statut), url)
        }
    }

    /// L'app de l'atelier n'en déclare pas : sa page Avancé n'a pas la carte.
    @MainActor func testSansServiceDeclarePasDeCarte() { XCTAssertNil(Soutien.courant) }
}
