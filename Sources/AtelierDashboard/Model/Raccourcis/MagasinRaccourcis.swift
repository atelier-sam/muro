import Foundation
import MonitorEngine

// MARK: - Le fichier des raccourcis : `~/Library/Application Support/AtelierDashboard/raccourcis.json`
//
// Le JSON est la SOURCE (PLAN §2) : la personne, un agent ou les Réglages l'écrivent, l'en-tête le lit. Trois
// garanties :
//  - écriture ATOMIQUE (un fichier écrit à moitié ne remplace jamais le bon) ;
//  - une version de schéma (`versionCourante`) : un fichier plus récent que ce Dashboard n'est pas
//    deviné, il est dit illisible ;
//  - un fichier illisible (JSON cassé, version inconnue, un raccourci refusé) ne plante rien : la rangée
//    reste vide ou garde ce qui se lit, la raison est DITE, et l'ancien fichier est conservé à côté
//    (`raccourcis.json.illisible`) AVANT la première écriture qui l'écraserait.
//
// VERSION 2 (phase R1, D3') : une SEULE liste, `{"version": 2, "raccourcis": [...]}` — la rangée de boutons
// ronds de l'en-tête. La version 1 (P2 et P3) écrivait des TUILES, `{"version": 1, "tuiles": [{"raccourcis":
// [...]}]}`, posées sur le mur : à la lecture elle est migrée (`MigrationRaccourcis`), l'ancien fichier est
// copié en `raccourcis.json.v1` avant d'être réécrit en version 2, et rien n'est perdu.
//
// Le Dashboard n'écrit aucun autre fichier de cette famille.

/// La forme écrite sur disque.
struct FichierRaccourcis: Codable, Equatable, Sendable {
    static let versionCourante = 2

    var version: Int = versionCourante
    var raccourcis: [Raccourci]
    /// Les migrations de CONTENU déjà jouées sur ce fichier (`MigrationRaccourcis.drapeauToutRelancer`…), une
    /// phrase versionnée chacune. Elle vit DANS le fichier, avec la rangée qu'elle a modifiée : une migration qui
    /// ajoute un raccourci ne doit jamais le remettre après que l'utilisateur l'a retiré, et le seul moyen de s'en souvenir
    /// sans second fichier d'état est de l'écrire là où la rangée est écrite. Absente = aucune jouée. Ce n'est
    /// pas la `version` du schéma : ajouter ce champ ne change pas le format que les anciens Dashboard lisent
    /// (ils ignorent la clé qu'ils ne connaissent pas).
    var migrations: [String]

    init(raccourcis: [Raccourci], migrations: [String] = []) {
        self.raccourcis = raccourcis
        self.migrations = migrations
    }

    private enum Cles: String, CodingKey { case version, raccourcis, migrations }

    /// Ce que le décodage a laissé de côté, élément par élément (voir `Collecteur`).
    final class Collecteur: @unchecked Sendable {
        private(set) var phrases: [String] = []
        func noter(_ phrase: String) { phrases.append(phrase) }
    }
    static let cleCollecteur = CodingUserInfoKey(rawValue: "collecteurRaccourcis")!

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Cles.self)
        version = try c.decode(Int.self, forKey: .version)
        guard version == Self.versionCourante else { throw ErreurFichier.versionIncompatible(version) }
        let collecteur = decoder.userInfo[Self.cleCollecteur] as? Collecteur
        var liste = try c.nestedUnkeyedContainer(forKey: .raccourcis)
        raccourcis = Self.lireTolerant(Raccourci.self, dans: &liste, collecteur: collecteur) { L("Un raccourci ignoré : \($0)") }
        // Tolérant : un champ mal formé (écrit à la main) vaut « aucune migration jouée », il ne rend pas
        // illisible une rangée par ailleurs bonne.
        migrations = (try? c.decodeIfPresent([String].self, forKey: .migrations)) ?? []
    }

    /// N'écrit `migrations` que s'il y en a : un fichier sans migration reste identique à ce qu'il était.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Cles.self)
        try c.encode(version, forKey: .version)
        try c.encode(raccourcis, forKey: .raccourcis)
        if !migrations.isEmpty { try c.encode(migrations, forKey: .migrations) }
    }

    /// Lit une liste en laissant de côté les éléments qui ne se décodent pas, chacun avec sa phrase :
    /// UN raccourci refusé (une adresse `file:`) ne vide pas toute la rangée.
    static func lireTolerant<T: Decodable>(_ type: T.Type, dans liste: inout UnkeyedDecodingContainer,
                                           collecteur: Collecteur?, phrase: (String) -> String) -> [T] {
        var lus: [T] = []
        while !liste.isAtEnd {
            do {
                lus.append(try liste.decode(T.self))
            } catch {
                collecteur?.noter(phrase(Self.raison(error)))
                _ = try? liste.decode(Ignore.self)   // un élément en échec n'avance pas le curseur
            }
        }
        return lus
    }

    private struct Ignore: Decodable { init(from decoder: Decoder) throws {} }

    static func raison(_ erreur: Error) -> String {
        if let e = erreur as? ErreurActionRaccourci { return e.phrase }
        if case DecodingError.keyNotFound(let cle, _) = erreur { return L("il manque « \(cle.stringValue) »") }
        if case DecodingError.typeMismatch(_, let ctx) = erreur { return ctx.debugDescription }
        if case DecodingError.dataCorrupted(let ctx) = erreur { return ctx.debugDescription }
        return erreur.localizedDescription
    }

    enum ErreurFichier: Error, Equatable {
        /// Une version que ce décodeur ne lit pas (la 1 passe par `FichierRaccourcisV1`).
        case versionIncompatible(Int)
    }
}

// MARK: - La version 1 (tuiles), lue seulement pour être migrée

/// Le fichier de P2 et P3 : des tuiles, chacune avec ses raccourcis. Jamais écrit de nouveau.
struct FichierRaccourcisV1: Decodable, Sendable {
    var tuiles: [TuileV1]

    struct TuileV1: Decodable, Sendable {
        var raccourcis: [Raccourci]

        private enum Cles: String, CodingKey { case raccourcis }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Cles.self)
            let collecteur = decoder.userInfo[FichierRaccourcis.cleCollecteur] as? FichierRaccourcis.Collecteur
            var liste = try c.nestedUnkeyedContainer(forKey: .raccourcis)
            raccourcis = FichierRaccourcis.lireTolerant(Raccourci.self, dans: &liste, collecteur: collecteur) {
                L("Un raccourci ignoré : \($0)")
            }
        }
    }

    private enum Cles: String, CodingKey { case tuiles }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Cles.self)
        let collecteur = decoder.userInfo[FichierRaccourcis.cleCollecteur] as? FichierRaccourcis.Collecteur
        var liste = try c.nestedUnkeyedContainer(forKey: .tuiles)
        tuiles = FichierRaccourcis.lireTolerant(TuileV1.self, dans: &liste, collecteur: collecteur) { L("Une tuile ignorée : \($0)") }
    }
}

/// Les migrations de contenu de la rangée : des fonctions PURES. Le mécanisme (public) n'en porte aucune : chacune nomme
/// une installation particulière et vit dans le module de son unité. Le mécanisme les joue par le registre
/// (`UniteDashboard.migrationsRaccourcis`, `rangeeDepuisTuilesV1`), sans les nommer (P1c).
/// `package` depuis P2d (le type seul) : un module d'unité l'étend de sa migration.
public enum MigrationRaccourcis {
    /// La rangée d'un fichier de TUILES (version 1) : celle de l'unité qui sait la ranger ; sans elle, les raccourcis de
    /// toutes les tuiles dans l'ordre, chacun une fois.
    static func rangeeDepuisTuiles(_ tuiles: [[Raccourci]]) -> [Raccourci] {
        if let rangee = RegistreUnites.toutes.lazy.compactMap({ $0.rangeeDepuisTuilesV1(tuiles) }).first { return rangee }
        var vus = Set<UUID>()
        return tuiles.flatMap { $0 }.filter { vus.insert($0.id).inserted }
    }
}

struct MagasinRaccourcis: Sendable {
    let fichier: URL

    init(fichier: URL) { self.fichier = fichier }

    /// `~/Library/Application Support/AtelierDashboard/raccourcis.json`.
    static var parDefaut: MagasinRaccourcis {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return MagasinRaccourcis(fichier: base.appendingPathComponent("\(IdentiteProduit.courante.nomCourt)/raccourcis.json"))
    }

    /// Où est mis de côté un fichier qu'on ne sait pas relire.
    var fichierIllisible: URL { fichier.appendingPathExtension("illisible") }
    /// Où est copié le fichier en tuiles (version 1) avant d'être réécrit en version 2.
    var fichierV1: URL { fichier.appendingPathExtension("v1") }
    /// Où est gardée la version du dehors quand un geste ne s'y applique plus (`ModificationExterne`).
    var fichierExterne: URL { fichier.appendingPathExtension("externe") }

    /// Ce que la lecture a trouvé.
    enum Lecture: Equatable, Sendable {
        /// Pas de fichier : premier lancement (ou fichier supprimé à la main).
        case absent
        /// Lu. `avertissements` : ce qui a été laissé de côté (un raccourci refusé…), en phrases.
        /// `migre` : c'était un fichier de tuiles (version 1), la rangée en est tirée.
        case lu(raccourcis: [Raccourci], avertissements: [String], migre: Bool)
        /// Ni JSON, ni version connue : rien n'est repris. La phrase dit pourquoi.
        case illisible(raison: String)
    }

    func lire() -> Lecture { lireDetaille().lecture }

    /// La lecture, et avec elle les migrations de contenu que le fichier dit avoir déjà jouées
    /// (`FichierRaccourcis.migrations`). Vide pour un fichier absent, illisible ou en tuiles (version 1, qui n'en
    /// portait pas). `Lecture` garde sa forme : ses consommateurs n'ont pas à connaître ce champ.
    func lireDetaille() -> (lecture: Lecture, migrations: [String]) {
        guard FileManager.default.fileExists(atPath: fichier.path) else { return (.absent, []) }
        let donnees: Data
        do { donnees = try Data(contentsOf: fichier) } catch {
            return (.illisible(raison: L("lecture impossible (\(error.localizedDescription))")), [])
        }
        guard let version = Self.versionEcrite(donnees) else {
            return (.illisible(raison: L("il manque « version »")), [])
        }
        let collecteur = FichierRaccourcis.Collecteur()
        let decodeur = JSONDecoder()
        decodeur.userInfo[FichierRaccourcis.cleCollecteur] = collecteur
        do {
            switch version {
            case 1:
                let v1 = try decodeur.decode(FichierRaccourcisV1.self, from: donnees)
                return (.lu(raccourcis: MigrationRaccourcis.rangeeDepuisTuiles(v1.tuiles.map(\.raccourcis)),
                            avertissements: collecteur.phrases, migre: true), [])
            case FichierRaccourcis.versionCourante:
                let lu = try decodeur.decode(FichierRaccourcis.self, from: donnees)
                return (.lu(raccourcis: lu.raccourcis, avertissements: collecteur.phrases, migre: false), lu.migrations)
            case let v where v > FichierRaccourcis.versionCourante:
                return (.illisible(raison: L("version \(v) du fichier, plus récente que cette app (\(FichierRaccourcis.versionCourante))")), [])
            default:
                return (.illisible(raison: L("version \(version) du fichier inconnue")), [])
            }
        } catch {
            return (.illisible(raison: FichierRaccourcis.raison(error)), [])
        }
    }

    /// La version annoncée par le fichier, sans rien décoder d'autre.
    private static func versionEcrite(_ donnees: Data) -> Int? {
        guard let racine = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any] else { return nil }
        return racine["version"] as? Int
    }

    /// Écrit le fichier, atomiquement. Avant d'écraser, copie l'ancien à côté si `copierAvant` le demande :
    /// `fichierIllisible` (fichier lu avec des réserves) ou `fichierV1` (fichier de tuiles migré).
    ///
    /// `migrations` : les migrations de contenu déjà jouées, réécrites avec la rangée (`FichierRaccourcis.migrations`).
    /// Qui écrit la rangée sans les repasser les EFFACE du fichier, et la migration se rejouerait une fois.
    func ecrire(_ raccourcis: [Raccourci], migrations: [String] = [], copierAvant: URL? = nil) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let copie = copierAvant, fm.fileExists(atPath: fichier.path) {
            try? fm.removeItem(at: copie)
            try fm.copyItem(at: fichier, to: copie)
        }
        let encodeur = JSONEncoder()
        // Trié et indenté : le fichier se relit, se corrige et se compare à la main.
        encodeur.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let donnees = try encodeur.encode(FichierRaccourcis(raccourcis: raccourcis, migrations: migrations))
        try donnees.write(to: fichier, options: .atomic)
    }

    /// Signature du fichier pour savoir s'il a changé (date de modification + taille), sans le relire.
    func signature() -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: fichier.path) else { return nil }
        let date = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let taille = (a[.size] as? NSNumber)?.intValue ?? 0
        return "\(date)/\(taille)"
    }
}
