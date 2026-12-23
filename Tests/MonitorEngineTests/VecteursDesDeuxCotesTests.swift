// VecteursDesDeuxCotesTests.swift
//
// Chaque fichier de `plugin-sdk/vecteurs/` est lu PAR LES DEUX CÔTÉS (Rust et Swift), jamais par un seul : le contrat
// n'est prouvé que si les deux lecteurs rendent le même verdict sur le même document. Un fichier que seul un côté
// lit prouve la moitié du contrat en ayant l'air de la prouver toute. La liste vient du DOSSIER (pas d'une constante
// qu'on oublierait de tenir à jour) ; la lecture se prouve par le nom du fichier cité ENTRE GUILLEMETS dans les
// sources de chaque côté. Les fichiers de ces gardes (celui-ci et `vecteurs_deux_cotes.rs`) ne comptent pas comme
// lecteurs : ils citent des noms d'exemple. Le jumeau Rust tient le même garde : si l'un des deux est retiré,
// l'autre tient encore.

import Foundation
import Testing

@Suite("Vecteurs d'or : lus par les deux côtés")
struct VecteursDesDeuxCotesTests {

    /// `<racine>` depuis `#filePath` : aucun chemin de disque écrit en dur.
    private static let racine: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Le contenu des sources `suffixe` sous `dossier`, sans entrer dans `target`, `.build` ni les dossiers cachés, et
    /// SANS les deux gardes « deux côtés ».
    static func lire(_ dossier: URL, suffixe: String) -> [String] {
        let exclus: Set<String> = ["vecteurs_deux_cotes.rs", "VecteursDesDeuxCotesTests.swift"]
        guard let it = FileManager.default.enumerator(
            at: dossier, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var textes: [String] = []
        for case let url as URL in it {
            let nom = url.lastPathComponent
            let estDossier = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if estDossier {
                if nom == "target" || nom == ".build" { it.skipDescendants() }
                continue
            }
            guard nom.hasSuffix(suffixe), !exclus.contains(nom),
                  let texte = try? String(contentsOf: url, encoding: .utf8) else { continue }
            textes.append(texte)
        }
        return textes
    }

    /// Les vecteurs dont le nom n'apparaît, comme chaîne entre guillemets (`"x.json"` ou `".../x.json"`), dans AUCUNE
    /// des sources données. Un nom en commentaire ne compte pas. Pur : testé sans disque.
    static func nonCites(_ vecteurs: [String], dans sources: [String]) -> [String] {
        vecteurs.filter { v in
            let seul = "\"\(v)\"", enChemin = "/\(v)\""
            return !sources.contains { $0.contains(seul) || $0.contains(enChemin) }
        }
    }

    static func fichiersDeVecteurs() throws -> [String] {
        let dossier = racine.appendingPathComponent("plugin-sdk/vecteurs", isDirectory: true)
        return try FileManager.default.contentsOfDirectory(atPath: dossier.path)
            .filter { $0.hasSuffix(".json") }.sorted()
    }

    @Test("le contrôle positif voit un vecteur que personne ne cite")
    func controlePositif() {
        let sources = [#"let cas = cas("a.json")"#, "// b.json, en commentaire seulement"]
        #expect(Self.nonCites(["a.json", "b.json"], dans: sources) == ["b.json"], "un nom hors guillemets ne compte pas")
        #expect(Self.nonCites(["a.json", "b.json"], dans: [#"cas("a.json") cas("b.json")"#]).isEmpty)
        // Le chemin entier (`vecteurs/b.json`) compte aussi, mais pas un nom qui n'en est que la fin d'un autre.
        #expect(Self.nonCites(["a.json", "b.json"], dans: [#"cas("a.json") lire("vecteurs/b.json")"#]).isEmpty)
        #expect(Self.nonCites(["b.json"], dans: [#"cas("ab.json")"#]) == ["b.json"])
    }

    @Test("le dossier des vecteurs n'est pas vide")
    func dossierNonVide() throws {
        // Sans cela, un dossier introuvable ferait passer les deux gardes ci-dessous à vide.
        let noms = try Self.fichiersDeVecteurs()
        #expect(noms.count >= 9, "vecteurs : \(noms)")
    }

    @Test("chaque fichier de vecteurs est lu côté Swift")
    func luCoteSwift() throws {
        let swift = Self.lire(Self.racine.appendingPathComponent("Tests", isDirectory: true), suffixe: ".swift")
        #expect(!swift.isEmpty, "aucune source Swift trouvée : le chemin est faux")
        let manquants = Self.nonCites(try Self.fichiersDeVecteurs(), dans: swift)
        #expect(manquants.isEmpty, "vecteurs que le Swift ne lit pas : \(manquants)")
    }

    @Test("chaque fichier de vecteurs est lu côté Rust")
    func luCoteRust() throws {
        let rust = Self.lire(Self.racine.appendingPathComponent("plugin-sdk/crates", isDirectory: true), suffixe: ".rs")
        #expect(!rust.isEmpty, "aucune source Rust trouvée : le chemin est faux")
        let manquants = Self.nonCites(try Self.fichiersDeVecteurs(), dans: rust)
        #expect(manquants.isEmpty, "vecteurs que le Rust ne lit pas : \(manquants)")
    }
}
