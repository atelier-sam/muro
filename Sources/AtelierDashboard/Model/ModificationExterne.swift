import Foundation
import MonitorEngine

// MARK: - Un fichier de la personne édité DEHORS pendant que le Dashboard tourne
//
// `mur.json` et `raccourcis.json` sont des SOURCES : la personne, un agent ou un script les écrit, le Dashboard les relit au
// relevé (`recharger`). Entre deux relevés, un geste des Réglages écrivait pourtant l'état EN MÉMOIRE par-dessus le
// fichier : toute édition faite dehors dans cet intervalle disparaissait sans un mot (revue Codex du 09/11, MED 3).
//
// La règle, partagée par les deux modèles : AVANT chaque geste (et chaque écriture que le modèle décide seul), on
// compare la signature du fichier à celle de la dernière lecture ou écriture. Si elle a changé :
//   1. la version du dehors est RELUE (comme au relevé) ;
//   2. le geste est REJOUÉ sur cette version : il parle de widgets ou de raccourcis par IDENTITÉ, pas par position
//      d'écran, donc il se rejoue ;
//   3. s'il ne s'applique plus (la case est prise, le raccourci a disparu), il n'est PAS fait, une copie de la
//      version du dehors est gardée à côté (`*.externe`) et la phrase le dit ;
//   4. dans tous les cas la phrase dit que le fichier avait changé : jamais une relecture muette.
//
// Ce qui reste : l'intervalle entre la comparaison et l'écriture atomique (quelques microsecondes, sur le fil
// principal). Un verrou de fichier n'y change rien : l'écrivain du dehors n'est pas tenu de le respecter.

enum ModificationExterne {

    /// Le fichier relu, sans le geste : un relevé de plugins, par exemple, qui récrit le mur.
    static func relu(_ nom: String) -> String {
        L("\(nom) a été modifié ailleurs depuis ta dernière lecture : c'est cette version qui est relue.")
    }

    /// Le fichier relu, puis le geste rejoué dessus.
    static func rejoue(_ nom: String) -> String {
        relu(nom) + L(" Ton geste y est rejoué.")
    }

    /// Le fichier relu, mais le geste ne s'y applique plus : il n'est pas fait. `copie` : où la version du dehors est
    /// gardée (nil si la copie a échoué : le fichier lui-même n'a pas été touché).
    static func conflit(_ nom: String, raison: String, copie: String?) -> String {
        var phrase = relu(nom) + L(" Ton geste ne s'y applique plus (\(raison.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))) : il n'a pas été fait")
        if let copie { phrase += L(" ; une copie de cette version est gardée à côté : \(copie).") } else { phrase += "." }
        return phrase
    }

    /// Copie le fichier du dehors à côté (`copie` remplace une copie précédente). `false` si rien n'a pu être copié.
    @discardableResult
    static func garder(_ fichier: URL, vers copie: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fichier.path) else { return false }
        try? fm.removeItem(at: copie)
        do { try fm.copyItem(at: fichier, to: copie); return true } catch { return false }
    }

    /// Ajoute `phrase` à un avertissement existant.
    static func ajouter(_ phrase: String, a avertissement: String?) -> String {
        [avertissement, phrase].compactMap { $0 }.joined(separator: " ")
    }
}
