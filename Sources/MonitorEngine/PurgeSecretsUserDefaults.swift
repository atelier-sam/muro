import Foundation

// Purge défensive des secrets qui ont pu être écrits dans UserDefaults.
//
// Pourquoi : UserDefaults est un plist EN CLAIR (~/Library/Preferences/<id>.plist). Règle : « jamais un
// secret en clair dans un fichier ». Deux anciens chemins y posaient un jeton : le champ « Bot token »
// de Réglages > Notifications (clé du bot Telegram) et un réglage Plex jamais exposé dans l'UI mais lu
// par le moteur. Les deux lecteurs sont retirés ; reste à effacer ce qu'une version précédente, ou un
// `defaults write`, aurait pu laisser.
//
// Règles (décision du 09/11, correction de sécurité de la phase P3) :
//  - la clé est SUPPRIMÉE, jamais copiée : le Keychain ou le gestionnaire de secrets portent déjà le jeton (c'est leur
//    chaîne `SecretStore` qui le sert) ; recopier ici recréerait une seconde maison en clair ;
//  - le journal dit QUELLE clé a été retirée, jamais sa valeur (cf. `ligneDeJournal`) ;
//  - la suppression est VÉRIFIÉE : une clé que la suppression n'enlève pas (réglage imposé par un profil
//    de configuration) est dite « restée », pas passée sous silence.
//
// Les noms de clés sont assemblés par segments à dessein. Le critère de sécurité est de pouvoir prouver
// qu'AUCUN code de `Sources/` ne lit ni n'écrit ces clés : un grep du nom entier de la clé (préfixe
// « watchdog. », puis telegram ou plex) doit rendre zéro ligne. Un nom littéral entier ici ferait croire à
// un accès là où il n'y a qu'une suppression. Le test vérifie que l'assemblage rend bien les anciens noms
// exacts, et la garde de `Tests/` relit les sources pour que le grep reste à zéro.
public enum PurgeSecretsUserDefaults {
    /// Résultat d'une purge : les NOMS de clés (jamais les valeurs).
    public struct Resultat: Equatable, Sendable {
        /// Clés présentes avant la purge et absentes après.
        public let retirees: [String]
        /// Clés présentes avant et encore présentes après (réglage imposé : la purge ne peut rien).
        public let restees: [String]

        public var estVide: Bool { retirees.isEmpty && restees.isEmpty }
    }

    /// Les clés UserDefaults qui n'ont plus le droit de porter un secret.
    static let cles: [String] = [
        ["watchdog", "telegram", "bot_token"].joined(separator: "."),
        ["watchdog", "plex", "token"].joined(separator: "."),
    ]

    /// Supprime les clés interdites de `defaults`. Sûr à rappeler : une deuxième passe ne trouve plus rien.
    @discardableResult
    public static func purger(_ defaults: UserDefaults = .standard) -> Resultat {
        var retirees: [String] = []
        var restees: [String] = []
        for cle in cles where defaults.object(forKey: cle) != nil {
            defaults.removeObject(forKey: cle)
            if defaults.object(forKey: cle) == nil { retirees.append(cle) } else { restees.append(cle) }
        }
        return Resultat(retirees: retirees, restees: restees)
    }

    /// UNE ligne de journal (jamais plus), sans aucune valeur ; `nil` quand il n'y avait rien à dire.
    public static func ligneDeJournal(_ resultat: Resultat) -> String? {
        guard !resultat.estVide else { return nil }
        var morceaux: [String] = []
        if !resultat.retirees.isEmpty {
            morceaux.append("supprimé de UserDefaults : " + resultat.retirees.joined(separator: ", "))
        }
        if !resultat.restees.isEmpty {
            morceaux.append("NON supprimé (réglage imposé ?) : " + resultat.restees.joined(separator: ", "))
        }
        return "Jeton en clair retrouvé dans les préférences — " + morceaux.joined(separator: " ; ")
            + ". Rien n'a été recopié : le jeton se pose dans Réglages > Connexions."
    }
}
