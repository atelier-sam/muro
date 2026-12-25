import Foundation
import MonitorEngine

// MARK: - Le fichier des exemplaires : `~/Library/Application Support/AtelierDashboard/exemplaires.json`
//
// Les exemplaires de plugins que la personne a créés (V1 §1.1) : le nom, et les valeurs qu'elle a saisies pour les
// réglages que le manifeste déclare.
//
//   { "version": 1,
//     "exemplaires": [ { "plugin": "ha", "id": "salon", "nom": "Salon",
//                        "valeurs": { "serveur": "nas.local:8123", "entite": "light.salon" },
//                        "version_posee": "1.2.0" } ] }
//
// `version_posee` (V1.9, `NoteVersionPosee`) : la version du plugin installée quand ces réglages ont été écrits. Facultative
// (un fichier d'avant la V1.9 n'en a pas, et n'en reçoit une que par un geste sur l'exemplaire). Plus récente que le plugin
// installé : l'exemplaire est fermé (`ExemplairePlugin.Etat.plusRecent`), ses réglages ne sont ni lus ni réécrits, et ce fichier
// les garde tels quels. Le fichier reste en version 1 : un Dashboard d'avant ignore cette clé.
//
// ⚠ JAMAIS UN SECRET ICI. Ce fichier se lit, se copie, se sauvegarde et se range dans un dépôt de dotfiles : il ne
// porte que des réglages (une adresse, un nom d'entité, un nombre). Un jeton va au trousseau (V1 §1.2). Rien ne
// l'empêche à l'écriture (un texte reste un texte) : c'est la FORME du formulaire qui l'empêche, un réglage n'a pas
// de champ masqué, et un secret a le sien.
//
// Mêmes garanties que `mur.json` (`MagasinDispositionMur`) : écriture ATOMIQUE ; un fichier d'une version plus
// récente n'est pas deviné ; un fichier illisible ne plante rien, la liste est vide EN MÉMOIRE, la raison est DITE et
// l'ancien fichier est gardé à côté (`exemplaires.json.illisible`) avant la première écriture qui l'écraserait ;
// un exemplaire qu'on ne comprend pas (identifiant invalide, doublon, trop nombreux) est laissé de côté et dit.

struct MagasinExemplaires: Sendable {
    static let versionCourante = 1

    let fichier: URL

    init(fichier: URL) { self.fichier = fichier }

    static var parDefaut: MagasinExemplaires {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return MagasinExemplaires(fichier: base.appendingPathComponent("\(IdentiteProduit.courante.nomCourt)/exemplaires.json"))
    }

    var fichierIllisible: URL { fichier.appendingPathExtension("illisible") }
    /// Où est copié un fichier lu avec des réserves (exemplaires laissés de côté) avant d'être réécrit.
    var fichierAvantReparation: URL { fichier.appendingPathExtension("avant-reparation") }

    enum Lecture: Equatable, Sendable {
        case absent
        case lu([ExemplairePlugin], avertissements: [String])
        case illisible(raison: String)
    }

    /// Le fichier tel qu'il s'écrit : la version, puis les exemplaires.
    private struct Fichier: Codable {
        var version: Int
        var exemplaires: [ExemplairePlugin]
    }

    func lire() -> Lecture {
        guard FileManager.default.fileExists(atPath: fichier.path) else { return .absent }
        let donnees: Data
        do { donnees = try Data(contentsOf: fichier) } catch {
            return .illisible(raison: L("lecture impossible (\(error.localizedDescription))"))
        }
        guard let racine = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any] else {
            return .illisible(raison: L("ce n'est pas un objet JSON"))
        }
        guard let version = racine["version"] as? Int else { return .illisible(raison: L("il manque « version »")) }
        guard version == Self.versionCourante else {
            return .illisible(raison: L("version \(version) du fichier, cette app lit la version \(Self.versionCourante)"))
        }
        guard let brutes = racine["exemplaires"] as? [Any] else { return .illisible(raison: L("il manque « exemplaires »")) }

        var lus: [ExemplairePlugin] = []
        var phrases: [String] = []
        var vus = Set<String>()
        var parPlugin: [String: Int] = [:]
        for brut in brutes {
            guard let objet = brut as? [String: Any], JSONSerialization.isValidJSONObject(objet),
                  let d = try? JSONSerialization.data(withJSONObject: objet),
                  let e = try? JSONDecoder().decode(ExemplairePlugin.self, from: d) else {
                phrases.append(L("Un exemplaire de plugin est ignoré : il est mal écrit."))
                continue
            }
            guard ManifestePlugin.idValide(e.plugin), ExemplairePlugin.idValide(e.id) else {
                phrases.append(L("Un exemplaire de plugin est ignoré : son identifiant n'est pas valable."))
                continue
            }
            guard vus.insert(e.cle).inserted else {
                phrases.append(L("L'exemplaire « \(e.cle) » est écrit deux fois : le premier est gardé."))
                continue
            }
            guard parPlugin[e.plugin, default: 0] < ExemplairePlugin.maxParPlugin else {
                phrases.append(L("« \(e.plugin) » a plus de \(ExemplairePlugin.maxParPlugin) exemplaires : « \(e.id) » est ignoré."))
                continue
            }
            if let note = e.versionPosee, VersionSemVer.lireOuNil(note) == nil {
                // Ni lue ni corrigée : l'exemplaire est lu comme avant, sa note est gardée telle quelle (seul un geste sur lui la
                // remplace), et la phrase le dit.
                phrases.append(L("L'exemplaire « \(e.cle) » note une version posée qui n'est pas du SemVer (« \(TextePlugin.assainir(note, max: 40)) ») : ")
                               + L("elle est gardée telle quelle et ne compte pas."))
            }
            parPlugin[e.plugin, default: 0] += 1
            lus.append(e)
        }
        return .lu(lus, avertissements: phrases)
    }

    /// Écrit le fichier, atomiquement ; `copierAvant` : où copier l'ancien fichier avant de l'écraser.
    func ecrire(_ exemplaires: [ExemplairePlugin], copierAvant: URL? = nil) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let copie = copierAvant, fm.fileExists(atPath: fichier.path) {
            try? fm.removeItem(at: copie)
            try fm.copyItem(at: fichier, to: copie)
        }
        let encodeur = JSONEncoder()
        encodeur.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encodeur.encode(Fichier(version: Self.versionCourante, exemplaires: exemplaires))
            .write(to: fichier, options: .atomic)
    }
}

// MARK: - La liste en mémoire (pure) : ajouter, remplacer, retirer

/// Les exemplaires que le modèle porte, et les gestes qui les changent. Pure : testée sans disque.
struct ListeExemplaires: Equatable, Sendable {
    private(set) var tous: [ExemplairePlugin]

    init(_ tous: [ExemplairePlugin] = []) { self.tous = tous }

    func de(plugin: String) -> [ExemplairePlugin] { tous.filter { $0.plugin == plugin } }

    func identifiants(plugin: String) -> Set<String> { Set(de(plugin: plugin).map(\.id)) }

    enum Refus: Error, Equatable {
        case tropNombreux
        case dejaPris

        var phrase: String {
            switch self {
            case .tropNombreux: L("Huit exemplaires au plus par plugin.")
            case .dejaPris: L("Cet identifiant est déjà pris par un autre exemplaire.")
            }
        }
    }

    /// Ajoute un exemplaire neuf (l'identifiant ne doit pas exister).
    mutating func ajouter(_ e: ExemplairePlugin) throws(Refus) {
        guard !tous.contains(where: { $0.cle == e.cle }) else { throw .dejaPris }
        guard de(plugin: e.plugin).count < ExemplairePlugin.maxParPlugin else { throw .tropNombreux }
        tous.append(e)
    }

    /// Remplace l'exemplaire de même clé, ou l'ajoute (le « principal » que la personne règle pour la première fois).
    mutating func remplacer(_ e: ExemplairePlugin) throws(Refus) {
        if let i = tous.firstIndex(where: { $0.cle == e.cle }) { tous[i] = e } else { try ajouter(e) }
    }

    /// Retire un exemplaire. `false` s'il n'existait pas.
    @discardableResult
    mutating func retirer(plugin: String, id: String) -> Bool {
        let avant = tous.count
        tous.removeAll { $0.plugin == plugin && $0.id == id }
        return tous.count != avant
    }
}
