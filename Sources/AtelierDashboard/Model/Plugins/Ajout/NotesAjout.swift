import Foundation
import MonitorEngine

// MARK: - L'ajout en cours, noté sur le disque
//
// L'accord d'un plugin s'écrit au milieu du parcours : l'app quittée juste après laisserait tourner un plugin que la personne n'a pas fini
// d'ajouter. La note est écrite AVANT l'accord, effacée quand le parcours finit ou s'arrête. Une note trouvée au lancement est un parcours
// que personne n'a fini : `ModelePlugins` le défait avant que rien ne tourne.
//
// UN FICHIER PAR PLUGIN, nommé par lui : une note abîmée dit encore de quel plugin elle parle. ⚠ Jamais une saisie ici, ni une clé ni une
// adresse : des noms seulement.

struct NoteAjout: Codable, Equatable, Sendable {
    enum Accord: String, Codable, Sendable {
        /// Il n'y en avait pas : le défaire est l'oublier.
        case neuf
        /// Il y en avait un, éteint, que le parcours a rallumé.
        case rallume
        /// Une mise à jour, ou un plugin déjà accepté : l'accord reste.
        case garde
    }

    var version = 1
    let plugin: String
    let accord: Accord
    var exemplaire = ExemplairePlugin.principal
    /// L'exemplaire est né dans ce parcours.
    var exemplaireNeuf = false
    /// Les jetons que le trousseau n'avait pas avant : les connexions à refermer, les clés collées à effacer. Des NOMS.
    var connexions: [String] = []
    var jetons: [String] = []
}

struct MagasinNotesAjout: Sendable {
    let dossier: URL

    private func fichier(_ plugin: String) -> URL { dossier.appendingPathComponent("\(plugin).json") }

    func ecrire(_ n: NoteAjout) throws {
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(n).write(to: fichier(n.plugin), options: .atomic)
    }

    func effacer(_ plugin: String) { try? FileManager.default.removeItem(at: fichier(plugin)) }

    /// Les notes restées là, par plugin. Valeur `nil` : elle ne se lit pas.
    func lire() -> [String: NoteAjout?] {
        let noms = (try? FileManager.default.contentsOfDirectory(atPath: dossier.path)) ?? []
        var notes: [String: NoteAjout?] = [:]
        for nom in noms where nom.hasSuffix(".json") {
            let id = String(nom.dropLast(".json".count))
            guard ManifestePlugin.idValide(id) else { continue }
            let lue = (try? Data(contentsOf: fichier(id))).flatMap { try? JSONDecoder().decode(NoteAjout.self, from: $0) }
            notes.updateValue(lue.flatMap { $0.version == 1 && $0.plugin == id ? $0 : nil }, forKey: id)
        }
        return notes
    }
}
