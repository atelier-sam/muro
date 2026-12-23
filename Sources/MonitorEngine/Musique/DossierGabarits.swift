// DossierGabarits.swift
//
// Le dossier des gabarits de musique : `Application Support/AtelierDashboard/gabarits-musique/`, ses fichiers
// `*.gabarit.json`. Un gabarit est une DONNÉE (cf. `GabaritMusique`) : lire ce dossier ne lance rien et n'ouvre aucun
// réseau. Mêmes règles de prudence que le dossier des thèmes (`DossierThemes`), parce que les fichiers viennent parfois
// d'ailleurs (le gabarit qu'un plugin livre) :
//   - un fichier n'est lu que s'il est un VRAI fichier du dossier (un lien est refusé) ;
//   - un fichier de plus de 16 Ko n'est pas lu du tout (sa taille vient des attributs) ;
//   - trente-deux fichiers au plus : au-delà, le reste est ignoré et la liste dit combien.
// Un fichier refusé n'est pas caché : il est listé AVEC la phrase de son refus.

import Foundation

public enum DossierGabarits {
    public static let suffixe = ".gabarit.json"
    public static let maxFichiers = 32

    public enum Issue: Equatable, Sendable {
        case gabarit(GabaritMusique)
        /// La phrase du refus, dite à la personne.
        case refuse(String)
    }

    public struct Entree: Equatable, Sendable, Identifiable {
        /// Le nom du fichier sans le suffixe : l'identité stable du gabarit (c'est ce que Réglages retient).
        public let id: String
        public let issue: Issue

        public init(id: String, issue: Issue) { self.id = id; self.issue = issue }

        public var fichier: String { id + DossierGabarits.suffixe }
        public var gabarit: GabaritMusique? { if case .gabarit(let g) = issue { g } else { nil } }
        /// Le nom que la personne lit : celui du document, sinon le nom du fichier (un gabarit refusé n'a pas de nom lu).
        public var libelle: String { gabarit?.nom ?? id }
    }

    public struct Liste: Equatable, Sendable {
        public let entrees: [Entree]
        /// Les fichiers au-delà de `maxFichiers`, jamais lus.
        public let ignores: Int

        public init(entrees: [Entree], ignores: Int = 0) { self.entrees = entrees; self.ignores = ignores }

        public static let vide = Liste(entrees: [], ignores: 0)

        public func entree(_ id: String) -> Entree? { entrees.first { $0.id == id } }
    }

    /// `~/Library/Application Support/AtelierDashboard/gabarits-musique`. Jamais créé par une lecture.
    public static func dossierParDefaut(fileManager: FileManager = .default) -> URL {
        let base = (try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false))
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("\(IdentiteProduit.courante.nomCourt)/gabarits-musique", isDirectory: true)
    }

    /// Lit le dossier. Absent, il est vide : une personne qui n'a jamais posé de gabarit n'a rien à voir.
    public static func lister(_ dossier: URL, fileManager: FileManager = .default) -> Liste {
        let cles: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let contenu = try? fileManager.contentsOfDirectory(
            at: dossier, includingPropertiesForKeys: cles, options: [.skipsSubdirectoryDescendants]) else { return .vide }
        // Ordre des octets UTF-8 de l'IDENTIFIANT : le même ordre sur tous les Mac, jamais celui du système de fichiers.
        let candidats = contenu
            .filter { $0.lastPathComponent.hasSuffix(suffixe) && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { Array(identifiant($0).utf8).lexicographicallyPrecedes(Array(identifiant($1).utf8)) }
        let lus = candidats.prefix(maxFichiers)
        var entrees: [Entree] = []
        for url in lus {
            let id = identifiant(url)
            guard !id.isEmpty else { continue }
            guard let valeurs = try? url.resourceValues(forKeys: Set(cles)) else {
                entrees.append(Entree(id: id, issue: .refuse("Le fichier n'a pas pu être lu.")))
                continue
            }
            if valeurs.isSymbolicLink == true {
                entrees.append(Entree(id: id, issue: .refuse("Ce fichier est un lien : un gabarit est un vrai fichier de ce dossier.")))
                continue
            }
            guard valeurs.isRegularFile == true else { continue }
            if let taille = valeurs.fileSize, taille > GabaritMusique.tailleMax {
                entrees.append(Entree(id: id, issue: .refuse(ErreurGabaritMusique.tailleExcessive(taille).phrase)))
                continue
            }
            guard let data = lire(url) else {
                entrees.append(Entree(id: id, issue: .refuse("Le fichier n'a pas pu être lu.")))
                continue
            }
            do { entrees.append(Entree(id: id, issue: .gabarit(try GabaritMusique.lire(data)))) }
            catch { entrees.append(Entree(id: id, issue: .refuse(error.phrase))) }
        }
        return Liste(entrees: entrees, ignores: max(0, candidats.count - lus.count))
    }

    private static func identifiant(_ url: URL) -> String { String(url.lastPathComponent.dropLast(suffixe.count)) }

    /// Au plus `tailleMax + 1` octets : un fichier qui grossit entre l'attribut et la lecture est refusé par la lecture.
    private static func lire(_ url: URL) -> Data? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        return (try? h.read(upToCount: GabaritMusique.tailleMax + 1)) ?? Data()
    }
}
