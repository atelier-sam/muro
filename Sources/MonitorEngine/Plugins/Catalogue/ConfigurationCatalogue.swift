// ConfigurationCatalogue.swift
//
// LE fichier du catalogue public des plugins (PLAN §5, V5) : l'ADRESSE de l'index signé, que le produit déclare
// (`CatalogueDuProduit`), et la ou les CLÉS PUBLIQUES qui ont le droit de le signer. Un produit sans adresse dit « Le catalogue
// n'est pas encore publié. » et ne télécharge rien, jamais.
//
// Pourquoi des clés embarquées et pas lues d'un fichier ou d'une préférence : la clé EST la confiance. Une clé qu'un
// fichier de l'utilisateur (ou un programme qui tourne avec ses droits) pourrait ajouter ferait accepter n'importe quel
// index. Seule une nouvelle version de l'application peut en ajouter une. Plusieurs clés : pour la ROTATION (l'ancienne et
// la nouvelle le temps d'une version), jamais pour « plusieurs catalogues ».
//
// Les tests construisent leur propre configuration (clé de TEST générée dans le test) : rien ici n'a de valeur de test.

import Foundation

/// Une clé publique ed25519 de confiance : 32 octets bruts, écrits en base64 (ce que `dashboard-plugin catalogue signer`
/// imprime).
public struct CleCatalogue: Equatable, Sendable {
    /// Un nom pour la personne et pour les journaux (« clé 2027 ») : jamais une valeur secrète.
    public let nom: String
    /// Les 32 octets de la clé publique, en base64 standard.
    public let base64: String

    public init(nom: String, base64: String) {
        self.nom = nom; self.base64 = base64
    }

    /// Les 32 octets, ou nil si l'écriture ne donne pas une clé ed25519 (une clé mal recopiée ne vaut rien : elle ne fait
    /// passer aucune signature).
    public var octets: Data? {
        guard let d = Data(base64Encoded: base64), d.count == 32 else { return nil }
        return d
    }
}

public struct ConfigurationCatalogue: Equatable, Sendable {
    /// Le nom montré en tête de la galerie (« Catalogue de <nom> ») ; nil = « Catalogue ».
    public let nom: String?
    /// L'adresse `https` de `index.json` ; la signature est à la même adresse suivie de `.sig`. nil = pas publié.
    public let adresse: URL?
    /// Les clés qui ont le droit de signer l'index. Vide = pas publié (un index ne peut être cru de personne).
    public let cles: [CleCatalogue]

    public init(nom: String?, adresse: URL?, cles: [CleCatalogue]) {
        self.nom = nom; self.adresse = adresse; self.cles = cles
    }

    /// Le catalogue n'existe pour l'application que s'il a une adresse `https` ET au moins une clé lisible. Sinon : aucune
    /// requête, aucune copie relue, la phrase « pas encore publié ».
    public var estPublie: Bool {
        guard let a = adresse, a.scheme?.lowercased() == "https", a.host?.isEmpty == false else { return false }
        return cles.contains { $0.octets != nil }
    }

    /// L'adresse de la signature détachée : celle de l'index suivie de `.sig`.
    public var adresseSignature: URL? {
        adresse.flatMap { URL(string: $0.absoluteString + ".sig") }
    }

    /// La bibliothèque du produit lié, ou aucune.
    public static let officielle = ConfigurationCatalogue(
        nom: nil,
        adresse: ((ProduitMoteur.self as Any.Type) as? any CatalogueDuProduit.Type)?.adresseDuCatalogue.flatMap(URL.init(string:)),
        cles: clesOfficielles)

    /// Les clés publiques de la bibliothèque. La clé privée de chacune reste dans le gestionnaire de secrets, jamais dans un dépôt.
    static let clesOfficielles = [CleCatalogue(nom: "clé 2026", base64: "8KQ+/S7QTUzwlN8b23QijZf8TDX5hDjyKzRVQuAbTdM=")]
}

/// Ce que l'exécutable fournit : l'adresse `https` de l'index signé de la bibliothèque. L'adresse porte le nom de l'éditeur, que
/// le cœur ne connaît pas ; la clé, elle, est la même pour tous.
public protocol CatalogueDuProduit {
    static var adresseDuCatalogue: String? { get }
}
