#if DEBUG
import Foundation
import os
import Security

/// Un trousseau en mémoire pour les essais, demandé par `TROUSSEAU_DESSAI=memoire`. Par ssh, macOS refuse d'écrire dans le vrai :
/// les cinquante essais qui gardent les jetons ne tournaient alors jamais sur la machine d'essai (24/12). Il n'est compilé
/// qu'en debug ; sans la variable, les essais écrivent dans le vrai trousseau, sous des services fictifs, comme avant.
///
/// Il rend les mêmes statuts que macOS pour ce que `Keychain` lui demande, et rien de plus.
enum TrousseauDEssai {
    static let operations: OperationsTrousseau? =
        ProcessInfo.processInfo.environment["TROUSSEAU_DESSAI"] == "memoire" ? neuf() : nil

    private struct Cle: Hashable { var service: String; var compte: String }
    private struct Element { var valeur: Data; var cree: Date }

    static func neuf() -> OperationsTrousseau {
        let magasin = OSAllocatedUnfairLock(uncheckedState: [Cle: Element]())
        @Sendable func texte(_ q: CFDictionary, _ champ: CFString) -> String? { (q as NSDictionary)[champ as String] as? String }
        @Sendable func valeur(_ q: CFDictionary) -> Data? { (q as NSDictionary)[kSecValueData as String] as? Data }
        @Sendable func demande(_ q: CFDictionary, _ champ: CFString) -> Bool { (q as NSDictionary)[champ as String] as? Bool ?? false }
        /// Sans compte, la requête vise tout le service.
        @Sendable func visees(_ q: CFDictionary, _ elements: [Cle: Element]) -> [Cle] {
            guard let service = texte(q, kSecAttrService) else { return [] }
            let compte = texte(q, kSecAttrAccount)
            return elements.keys.filter { $0.service == service && (compte == nil || $0.compte == compte) }
        }
        return OperationsTrousseau(
            modifier: { q, changement in
                magasin.withLockUnchecked { e in
                    guard let neuve = valeur(changement) else { return errSecParam }
                    let cles = visees(q, e)
                    for c in cles { e[c]?.valeur = neuve }
                    return cles.isEmpty ? errSecItemNotFound : errSecSuccess
                }
            },
            ajouter: { q in
                magasin.withLockUnchecked { e in
                    guard let service = texte(q, kSecAttrService), let compte = texte(q, kSecAttrAccount), let v = valeur(q)
                    else { return errSecParam }
                    let cle = Cle(service: service, compte: compte)
                    guard e[cle] == nil else { return errSecDuplicateItem }
                    e[cle] = Element(valeur: v, cree: Date())
                    return errSecSuccess
                }
            },
            lire: { q, sortie in
                magasin.withLockUnchecked { e in
                    guard let cle = visees(q, e).first, let trouve = e[cle] else { return errSecItemNotFound }
                    if demande(q, kSecReturnData) {
                        sortie?.pointee = trouve.valeur as CFData
                    } else if demande(q, kSecReturnAttributes) {
                        sortie?.pointee = [kSecAttrCreationDate as String: trouve.cree] as CFDictionary
                    }
                    return errSecSuccess
                }
            },
            supprimer: { q in
                magasin.withLockUnchecked { e in
                    let cles = visees(q, e)
                    for c in cles { e[c] = nil }
                    return cles.isEmpty ? errSecItemNotFound : errSecSuccess
                }
            })
    }
}
#endif
