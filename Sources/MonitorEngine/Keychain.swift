import Foundation
import Security

// Stockage sécurisé des secrets de l'app (Keychain macOS). C'est ICI que vont
// les tokens saisis dans Réglages — pas dans un fichier en clair.
//
// `service` : par défaut celui de l'app (les clés `SecretKey` du cœur et des modules liés, cf `RegistreSecrets`). Les JETONS DE PLUGIN (V1 §1.2) vivent
// chacun sous leur propre service, `<identifiant du produit>.plugin.<plugin>.<exemplaire>` (`JetonsPlugin`), compte =
// nom du jeton : même primitive, jamais une seconde implémentation, et un exemplaire se vide d'un coup sans toucher
// aux secrets de l'app ni à ceux d'un autre exemplaire.
/// Les quatre opérations du trousseau, séparées pour qu'un essai les remplace : par des faux qui échouent à volonté (le
/// trousseau réel ne se laisse pas refuser une écriture sur commande), ou toutes par `TrousseauDEssai`.
struct OperationsTrousseau: Sendable {
    /// `SecItemUpdate` : (requête, attributs à changer) → statut.
    var modifier: @Sendable (CFDictionary, CFDictionary) -> OSStatus
    /// `SecItemAdd` : (attributs de l'élément) → statut.
    var ajouter: @Sendable (CFDictionary) -> OSStatus

    /// `SecItemCopyMatching` : (requête, où écrire la réponse) → statut.
    var lire: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = { SecItemCopyMatching($0, $1) }
    /// `SecItemDelete` : (requête) → statut.
    var supprimer: @Sendable (CFDictionary) -> OSStatus = { SecItemDelete($0) }

    static let systeme = OperationsTrousseau(modifier: { SecItemUpdate($0, $1) }, ajouter: { SecItemAdd($0, nil) })

    /// Le vrai trousseau, toujours, dans une app publiée : le trousseau d'essai n'y est pas compilé.
    static var enService: OperationsTrousseau {
        #if DEBUG
        TrousseauDEssai.operations ?? systeme
        #else
        systeme
        #endif
    }
}

enum Keychain {
    /// Celui du PRODUIT (P4) : le produit public ne lit ni n'écrit jamais les secrets de l'atelier.
    static let service = IdentiteProduit.courante.identifiantPaquet

    /// Pose (ou, pour `nil` ou vide, efface). Rend `false` si le trousseau a refusé l'écriture : l'appelant qui a besoin
    /// de le dire à la personne le lit, les autres l'ignorent comme avant.
    ///
    /// Remplacer ne supprime JAMAIS d'abord (re-revue Codex de 19e6b1d) : « supprimer puis ajouter » perdait l'ancien
    /// secret dès que l'ajout échouait. La valeur d'un élément qui existe se MODIFIE sur place (`SecItemUpdate`, sur le
    /// seul `kSecValueData` : aucun attribut d'accès n'est touché, l'élément garde ses autorisations et sa date de
    /// création) ; l'ajout n'a lieu que si le trousseau répond « introuvable ». Un refus laisse l'ancienne valeur en place.
    @discardableResult
    static func set(_ value: String?, account: String, service: String = Keychain.service,
                    operations: OperationsTrousseau = .enService) -> Bool {
        guard let value, let data = value.data(using: .utf8), !value.isEmpty else {
            // Effacer est le sens même de « nil » ou du vide : ici, et seulement ici, une suppression est voulue.
            delete(account, service: service)
            return true
        }
        let cle: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let changement: [String: Any] = [kSecValueData as String: data]
        switch operations.modifier(cle as CFDictionary, changement as CFDictionary) {
        case errSecSuccess: return true
        case errSecItemNotFound: break
        default: return false
        }
        var neuf = cle
        neuf[kSecValueData as String] = data
        switch operations.ajouter(neuf as CFDictionary) {
        case errSecSuccess: return true
        case errSecDuplicateItem:
            // Un autre écrivain l'a posé entre notre modification et notre ajout : on la refait, une fois.
            return operations.modifier(cle as CFDictionary, changement as CFDictionary) == errSecSuccess
        default: return false
        }
    }

    static func get(_ account: String, service: String = Keychain.service) -> String? {
        let (statut, donnees) = copier(account, service: service)
        guard statut == errSecSuccess, let donnees else { return nil }
        return String(data: donnees, encoding: .utf8)
    }

    /// La réponse brute du trousseau, pour qui doit distinguer un élément absent d'une lecture refusée.
    static func copier(_ account: String, service: String = Keychain.service) -> (statut: OSStatus, donnees: Data?) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let statut = OperationsTrousseau.enService.lire(q as CFDictionary, &item)
        return (statut, item as? Data)
    }

    /// L'entrée existe-t-elle ? Une requête d'ATTRIBUTS seulement : la valeur n'est pas lue, donc jamais d'invite.
    static func exists(_ account: String, service: String = Keychain.service) -> Bool {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        return OperationsTrousseau.enService.lire(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String, service: String = Keychain.service) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        _ = OperationsTrousseau.enService.supprimer(q as CFDictionary)
    }

    /// Les passes au plus d'un `deleteAll` : bien plus que les jetons qu'un exemplaire peut déclarer.
    static let passesDeleteAll = 64

    /// Efface TOUTES les entrées d'un service, quel que soit leur compte : un exemplaire de plugin retiré emporte aussi les
    /// jetons qu'une version précédente de son manifeste déclarait (revue Codex du 25/11/2026 : ne vider que les noms
    /// déclarés AUJOURD'HUI laissait au trousseau un jeton dont plus rien ne parle). Jamais le service de l'app : ses
    /// secrets se vident un par un (`SecretKey`).
    ///
    /// Répété jusqu'à « rien trouvé », dans une borne : sur le trousseau de fichier de macOS, une suppression sans compte
    /// n'emporte pas toujours toutes les entrées d'un coup. Rend `true` quand plus rien ne reste, `false` si le trousseau
    /// a refusé de supprimer OU si la borne de passes est atteinte avec des entrées encore là : l'appelant qui annonce
    /// un retrait le sait alors, et le dit (re-revue Codex de 19e6b1d : l'issue était jetée, le retrait annoncé net).
    ///
    /// `supprimer` : `SecItemDelete`, remplaçable par un essai.
    @discardableResult
    static func deleteAll(service: String,
                          supprimer: (CFDictionary) -> OSStatus = { OperationsTrousseau.enService.supprimer($0) }) -> Bool {
        precondition(service != Keychain.service, "les secrets de l'app ne se vident pas en bloc")
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        for _ in 0..<passesDeleteAll {
            switch supprimer(q as CFDictionary) {
            case errSecSuccess: continue
            case errSecItemNotFound: return true
            default: return false
            }
        }
        return false
    }
}

/// Le trousseau pour ce que le produit garde lui-même et que personne ne saisit (l'essai et la licence d'un produit vendu).
public enum TrousseauDuProduit {
    /// « Rien n'est rangé » et « macOS n'a pas voulu répondre » sont deux choses : après un refus, écrire effacerait peut-être
    /// ce qu'on n'a pas pu lire.
    public enum Lecture: Equatable, Sendable { case absent, refusee, texte(String) }

    public static func lire(_ compte: String) -> Lecture {
        let (statut, donnees) = Keychain.copier(compte)
        return lecture(statut: statut, donnees: donnees)
    }

    static func lecture(statut: OSStatus, donnees: Data?) -> Lecture {
        switch statut {
        case errSecSuccess: donnees.flatMap { String(data: $0, encoding: .utf8) }.map(Lecture.texte) ?? .refusee
        case errSecItemNotFound: .absent
        default: .refusee
        }
    }

    @discardableResult public static func ecrire(_ valeur: String, compte: String) -> Bool { Keychain.set(valeur, account: compte) }
}
