// SignatureCatalogue.swift
//
// La signature détachée de l'index (PLAN §5, V5) : `index.json.sig` = les 64 octets d'une signature ed25519 des octets
// EXACTS de `index.json`, écrits en base64 (une ligne ; des blancs autour sont tolérés, rien d'autre). Vérifiée par CryptoKit
// (`Curve25519.Signing.PublicKey.isValidSignature`), sans aucune dépendance.
//
// Une signature vaut si UNE des clés de confiance (`ConfigurationCatalogue.cles`) la vérifie. Aucune clé, ou aucune qui
// passe : l'index n'existe pas pour l'application (ni montré, ni gardé). C'est la parade du risque « index falsifié »
// (PLAN §7) : celui qui sert l'adresse (hébergeur, réseau, DNS) ne peut rien faire accepter sans la clé privée.

import CryptoKit
import Foundation

public enum SignatureCatalogue {
    /// Une signature ne dépasse jamais quelques dizaines d'octets : au-delà, ce n'en est pas une.
    public static let tailleMax = 1024

    /// Les 64 octets d'une signature écrite en base64, ou nil.
    public static func lire(_ fichier: Data) -> Data? {
        guard fichier.count <= tailleMax, let texte = String(data: fichier, encoding: .utf8) else { return nil }
        let nu = texte.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !nu.isEmpty, !nu.contains(where: \.isWhitespace), let octets = Data(base64Encoded: nu), octets.count == 64 else {
            return nil
        }
        return octets
    }

    /// La clé qui a signé ces octets, ou le refus. `signature` : le CONTENU du fichier `.sig` (base64).
    public static func verifier(index: Data, signature: Data, cles: [CleCatalogue]) -> Result<CleCatalogue, ErreurCatalogue> {
        guard let brute = lire(signature) else { return .failure(ErreurCatalogue(.signatureIllisible)) }
        for cle in cles {
            guard let octets = cle.octets, let publique = try? Curve25519.Signing.PublicKey(rawRepresentation: octets) else { continue }
            if publique.isValidSignature(brute, for: index) { return .success(cle) }
        }
        return .failure(ErreurCatalogue(.signatureInvalide))
    }
}
