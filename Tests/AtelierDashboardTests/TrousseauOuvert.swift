import Foundation
import Security
import XCTest

/// Par ssh, le trousseau de la session est verrouillé : une épreuve qui y pose un jeton continuait sans lui, lisait une liste vide
/// et tuait le processus. Toutes les suites d'après ne tournaient pas, sans que rien le dise (24/12).
///
/// La sonde parle au trousseau SANS passer par le code de l'app : s'il est ouvert et que l'app n'arrive pas à y écrire,
/// l'épreuve échoue comme avant, elle n'est pas sautée.
enum TrousseauOuvert {
    static func exiger() throws {
        // Le trousseau en mémoire (`TrousseauDEssai`) est toujours ouvert.
        guard ProcessInfo.processInfo.environment["TROUSSEAU_DESSAI"] != "memoire" else { return }
        let element: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "essai.sonde-\(UUID().uuidString)",
            kSecAttrAccount as String: "sonde",
        ]
        let code = SecItemAdd(element.merging([kSecValueData as String: Data("x".utf8)]) { $1 } as CFDictionary, nil)
        SecItemDelete(element as CFDictionary)
        try XCTSkipUnless(code == errSecSuccess, "trousseau fermé (code \(code)) : à jouer dans une session ouverte, pas par ssh")
    }
}
