import Foundation
import Testing
@testable import MonitorEngine

/// Chaque `L("…")` du code public a son anglais, avec les mêmes valeurs, et la table ne garde rien d'orphelin.
struct TableAnglaiseTests {
    private static let racine = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// Les clés des `L("…")` d'un source : une valeur `\(…)`, même avec des parenthèses ou des guillemets dedans, vaut `%@`.
    static func cles(_ source: String) -> [String] {
        var trouvees: [String] = []
        for ligne in source.split(separator: "\n") where !ligne.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
            var reste = ligne[...]
            while let debut = reste.range(of: #"(?<![A-Za-z0-9_])L\(""#, options: .regularExpression) {
                var i = debut.upperBound, cle = ""
                while i < reste.endIndex, reste[i] != "\"" {
                    let c = reste[i]
                    i = reste.index(after: i)
                    guard c == "\\", i < reste.endIndex else { cle.append(c); continue }
                    let suivant = reste[i]
                    i = reste.index(after: i)
                    guard suivant == "(" else { cle.append(suivant == "n" ? "\n" : suivant); continue }
                    var profondeur = 1
                    while i < reste.endIndex, profondeur > 0 {
                        if reste[i] == "(" { profondeur += 1 } else if reste[i] == ")" { profondeur -= 1 }
                        i = reste.index(after: i)
                    }
                    cle += "%@"
                }
                trouvees.append(cle)
                reste = reste[min(i, reste.endIndex)...]
            }
        }
        return trouvees
    }

    private static func clesDuCode() throws -> Set<String> {
        var toutes = Set<String>()
        for cible in ["AtelierDashboard", "MonitorEngine", "MuroApp"] {
            let dossier = racine.appending(path: "Sources/\(cible)")
            let fichiers = try #require(FileManager.default.enumerator(at: dossier, includingPropertiesForKeys: nil))
            for case let f as URL in fichiers where f.pathExtension == "swift" {
                toutes.formUnion(cles(try String(contentsOf: f, encoding: .utf8)))
            }
        }
        return toutes
    }

    @Test func leLecteurDePhrasesComprendLesValeurs() {
        #expect(Self.cles(#"a(L("Il reste \(max(n, f(2))) min"), L("fin"))"#) == ["Il reste %@ min", "fin"])
        #expect(Self.cles(#"// L("commentaire")"#).isEmpty && Self.cles(#"URL("https")"#).isEmpty)
    }

    @Test func chaquePhraseASonAnglaisEtRienDeTrop() throws {
        let table = try #require(Traduction.lire(Self.racine.appending(path: "Sources/AtelierDashboard/Resources/en.strings")))
        let code = try Self.clesDuCode()
        #expect(code.count > 30, "le relevé du code ne doit pas être vide")
        #expect(code.subtracting(table.keys).sorted() == [], "phrases sans anglais")
        #expect(Set(table.keys).subtracting(code).sorted() == [], "phrases de la table que le code n'écrit plus")
        for (francais, anglais) in table {
            let valeurs = (0..<(francais.components(separatedBy: "%@").count - 1)).map { "<\($0)>" }
            let dite = Phrase.remplir(anglais, valeurs)
            #expect(dite != nil, "« \(francais) » : l'anglais n'a pas les mêmes valeurs")
        }
    }

    /// Les dossiers entièrement traduits : une phrase visible écrite sans `L("…")` y resterait en français dans Muro.
    private static let traduits = ["UI/Accueil", "UI/Reglages"]

    /// Écrites pour le développeur, jamais montrées.
    private static let internes: Set = ["la session des Réglages est la leur, sur le même mur"]

    /// Un texte entre guillemets avec un accent, une apostrophe ou une espace entre deux mots, hors commentaire et hors `L(`. Les textes `#"…"#` sont des dessins (SVG).
    static func oubliees(_ source: String) -> [String] {
        source.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") && !$0.contains("#\"") }.flatMap { ligne -> [String] in
            let code = ligne.replacing(#/\s\/\/ .*$/#, with: "")
            return code.matches(of: #/(?<avant>L\()?"(?<texte>[^"\\]*(?:[éèêàùçôîû«…]|[a-z]' ?[a-z]|[a-zé]{2,} [a-zé]{2,})[^"\\]*)"/#)
                .filter { $0.output.avant == nil }.map { String($0.output.texte) }.filter { !internes.contains($0) }
        }
    }

    @Test func unDossierTraduitNOublieAucunePhrase() throws {
        #expect(Self.oubliees(#"Text("Aucun compte connecté.") // "déjà vu""#) == ["Aucun compte connecté."])
        #expect(Self.oubliees(#"Text(L("Aucun compte connecté."))"#).isEmpty)
        for dossier in Self.traduits {
            let d = Self.racine.appending(path: "Sources/AtelierDashboard/\(dossier)")
            let fichiers = try #require(FileManager.default.enumerator(at: d, includingPropertiesForKeys: nil))
            for case let f as URL in fichiers where f.pathExtension == "swift" {
                #expect(Self.oubliees(try String(contentsOf: f, encoding: .utf8)) == [], "\(f.lastPathComponent)")
            }
        }
    }
}
