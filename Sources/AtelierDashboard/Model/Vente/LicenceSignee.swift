// LicenceSignee.swift
//
// Ce que le service de vente a signé, relu SANS réseau : `base64url(charge) + "." + base64url(signature ed25519)`. La signature
// porte sur les octets reçus, jamais sur un JSON réécrit. Le vrai identifiant du Mac ne quitte pas le Mac : seule son empreinte
// (SHA-256 de « produit:identifiant ») est dans la licence.

import CryptoKit
import Foundation
import IOKit

struct LicenceSignee: Equatable, Sendable {
    private struct Charge: Decodable {
        let v: Int
        let produit, cle, appareil: String
        let places: Int?
    }

    let jeton: String
    /// Les derniers caractères de la clé, pour la reconnaître.
    let finDeCle: String
    /// Sur combien de Mac la clé marche. Une licence qui ne le dit pas : trois, l'offre vendue.
    let places: Int

    /// La licence si tout concorde, sinon `nil`. `appareil` nil = ce Mac ne sait pas dire son identifiant : on ne punit pas une
    /// panne, la signature et le produit suffisent alors.
    static func lire(_ jeton: String, vente: VenteProduit, appareil: String?) -> LicenceSignee? {
        let morceaux = jeton.split(separator: ".", omittingEmptySubsequences: false)
        guard jeton.utf8.count < 4096, morceaux.count == 2,
              let octets = base64url(morceaux[0]), let signature = base64url(morceaux[1]), signature.count == 64,
              let cle = try? Curve25519.Signing.PublicKey(rawRepresentation: vente.clePublique),
              cle.isValidSignature(signature, for: octets),
              let charge = try? JSONDecoder().decode(Charge.self, from: octets),
              charge.v == 1, charge.produit == vente.produit, appareil == nil || charge.appareil == appareil else { return nil }
        return LicenceSignee(jeton: jeton, finDeCle: String(charge.cle.suffix(5)), places: max(1, charge.places ?? 3))
    }

    static func base64url(_ texte: Substring) -> Data? {
        guard texte.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 })
        else { return nil }
        let standard = texte.replacing("-", with: "+").replacing("_", with: "/")
        return Data(base64Encoded: standard + String(repeating: "=", count: (4 - standard.count % 4) % 4))
    }
}

enum AppareilDeVente {
    static func empreinte(produit: String, materiel: String) -> String {
        SHA256.hash(data: Data("\(produit):\(materiel)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// L'identifiant matériel du Mac, `nil` si macOS ne le donne pas.
    static func materiel() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
    }
}

/// La clé que la personne reçoit, achetée ou offerte : `MURO-` et quatre groupes de cinq caractères de Crockford. Même lecture que le
/// service (`cles.ts`) : casse, espaces et tirets manquants passent ; O se lit 0, I et L se lisent 1.
enum CleLicence {
    static let prefixe = "MURO-"

    static func lire(_ texte: String) -> String? {
        guard texte.utf8.count <= 240 else { return nil }
        let brut = texte.uppercased().filter { !$0.isWhitespace && !"-\u{2010}\u{2011}\u{2012}\u{2013}\u{2014}\u{2015}".contains($0) }
        guard brut.hasPrefix(prefixe.dropLast()) else { return nil }
        let lettres = brut.dropFirst(prefixe.count - 1).map { $0 == "O" ? "0" : $0 == "I" || $0 == "L" ? "1" : $0 }
        guard lettres.count == 20, lettres.allSatisfy({ "0123456789ABCDEFGHJKMNPQRSTVWXYZ".contains($0) }) else { return nil }
        return prefixe + stride(from: 0, to: 20, by: 5).map { String(lettres[$0..<$0 + 5]) }.joined(separator: "-")
    }

    /// La clé d'un lien `muro://licence?cle=…`. Tout autre lien, ou une clé mal formée : `nil`. Le lien ne fait que REMPLIR le
    /// champ : une page web ne doit pas pouvoir activer, libérer ni remplacer une licence.
    static func duLien(_ url: URL, schema: String) -> String? {
        guard url.absoluteString.utf8.count < 200, url.scheme?.lowercased() == schema, url.host()?.lowercased() == "licence",
              url.path().isEmpty || url.path() == "/",
              let elements = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              elements.count == 1, elements[0].name == "cle" else { return nil }
        return elements[0].value.flatMap(lire)
    }
}
