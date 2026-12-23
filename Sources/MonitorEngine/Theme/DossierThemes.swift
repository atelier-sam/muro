// DossierThemes.swift
//
// Le dossier des thèmes de la personne : `Application Support/AtelierDashboard/themes/`, ses propres fichiers
// `*.theme.json`. Un thème est une DONNÉE (cf. `ThemeJetons`) : lire ce dossier ne lance rien, n'ouvre aucun réseau et
// ne charge aucune police. Trois règles de prudence, parce que le dossier est celui de la personne mais que ses
// fichiers viennent parfois d'ailleurs (un thème trouvé en ligne) :
//   - un fichier n'est lu que s'il est un VRAI fichier du dossier (un lien est refusé : il pourrait désigner n'importe
//     quoi sur le disque) ;
//   - un fichier de plus de 16 Ko n'est pas lu du tout (sa taille vient des attributs, jamais d'une lecture entière) ;
//   - trente-deux fichiers au plus : au-delà, le reste est ignoré et la liste dit combien.
// Un fichier refusé n'est pas caché : il est listé AVEC la phrase de son refus, pour que la personne sache pourquoi son
// thème n'apparaît pas dans le choix.

import Foundation

public enum DossierThemes {
    /// Le suffixe d'un fichier de thème.
    public static let suffixe = ".theme.json"
    /// Combien de fichiers sont lus ; le reste est compté dans `Liste.ignores`.
    public static let maxFichiers = 32

    /// Ce qu'un fichier du dossier est devenu.
    public enum Issue: Equatable, Sendable {
        case theme(ThemeJetons)
        /// La phrase du refus, dite à la personne.
        case refuse(String)
    }

    /// Un fichier du dossier, lu.
    public struct Entree: Equatable, Sendable, Identifiable {
        /// Le nom du fichier sans le suffixe : l'identité stable du thème (c'est ce que Réglages retient).
        public let id: String
        public let issue: Issue

        /// Le fichier, tel que la personne le voit dans le Finder.
        public var fichier: String { id + DossierThemes.suffixe }
        public var theme: ThemeJetons? { if case .theme(let t) = issue { t } else { nil } }
    }

    /// Le dossier lu.
    public struct Liste: Equatable, Sendable {
        public let entrees: [Entree]
        /// Les fichiers au-delà de `maxFichiers`, jamais lus.
        public let ignores: Int

        public init(entrees: [Entree], ignores: Int) { self.entrees = entrees; self.ignores = ignores }

        public static let vide = Liste(entrees: [], ignores: 0)

        /// L'entrée d'un identifiant, valide ou refusée.
        public func entree(_ id: String) -> Entree? { entrees.first { $0.id == id } }
    }

    /// `~/Library/Application Support/AtelierDashboard/themes`. Jamais créé par une lecture : seul le geste « Ouvrir le
    /// dossier » le crée.
    public static func dossierParDefaut(fileManager: FileManager = .default) -> URL {
        let base = (try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false))
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("\(IdentiteProduit.courante.nomCourt)/themes", isDirectory: true)
    }

    /// Lit le dossier. Absent, il est vide : une personne qui n'a jamais posé de thème n'a rien à voir.
    public static func lister(_ dossier: URL, fileManager: FileManager = .default) -> Liste {
        let cles: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let contenu = try? fileManager.contentsOfDirectory(
            at: dossier, includingPropertiesForKeys: cles, options: [.skipsSubdirectoryDescendants]) else { return .vide }
        // Ordre des octets UTF-8 de l'IDENTIFIANT (le nom sans le suffixe, ce que la personne voit) : le même ordre sur
        // tous les Mac, jamais celui du système de fichiers. Trier le nom entier mettrait « a-2.theme.json » avant
        // « a.theme.json », parce que « - » précède « . ».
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
                entrees.append(Entree(id: id, issue: .refuse("Ce fichier est un lien : un thème est un vrai fichier de ce dossier.")))
                continue
            }
            guard valeurs.isRegularFile == true else { continue }   // un sous-dossier nommé « x.theme.json » n'est pas un thème
            if let taille = valeurs.fileSize, taille > ThemeJetons.tailleMax {
                entrees.append(Entree(id: id, issue: .refuse(ErreurThemeJetons.tailleExcessive(taille).phrase)))
                continue
            }
            guard let data = lire(url) else {
                entrees.append(Entree(id: id, issue: .refuse("Le fichier n'a pas pu être lu.")))
                continue
            }
            do { entrees.append(Entree(id: id, issue: .theme(try ThemeJetons.lire(data)))) }
            catch { entrees.append(Entree(id: id, issue: .refuse(error.phrase))) }
        }
        return Liste(entrees: entrees, ignores: max(0, candidats.count - lus.count))
    }

    private static func identifiant(_ url: URL) -> String { String(url.lastPathComponent.dropLast(suffixe.count)) }

    /// Au plus `tailleMax + 1` octets : un fichier qui grossit entre l'attribut et la lecture est refusé par la lecture
    /// du thème (`taille_excessive`), jamais lu en entier.
    private static func lire(_ url: URL) -> Data? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        // Fichier vide : `read` rend nil. Rien à lire, donc rien de lisible : la lecture du thème le dira en phrase.
        return (try? h.read(upToCount: ThemeJetons.tailleMax + 1)) ?? Data()
    }
}
