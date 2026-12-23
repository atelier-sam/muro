import XCTest
@testable import AtelierDashboard

// Garde des SOURCES contre la fuite de glyphes (tâche #21) : aucun `.contentTransition(.numericText())` brut dans
// `Sources/`, il passe par `chiffreAnime` / `chiffreDefilant` (Design/ChiffreAnime.swift), qui le rastérisent par le
// GPU. Un chiffre brut rouvrirait la fuite (cache de glyphes de CoreGraphics qui grossit à chaque image de la
// transition, 24 Go de RAM le 09/11) sans qu'aucun test d'affichage ne le voie : `FuiteGlyphesTemoinTests` la mesure,
// mais il est long et saute sur un écran éteint ; celui-ci est instantané et tourne toujours.
//
// Il lit les fichiers depuis `#filePath` (aucun chemin de disque en dur) et porte ses propres témoins : une source
// mauvaise fabriquée ici DOIT être refusée, une bonne acceptée, sinon le garde ne garde rien.
final class ChiffreAnimeGardeTests: XCTestCase {

    private static let primitive = "Sources/AtelierDashboard/Design/ChiffreAnime.swift"

    private static var racine: URL { SourceNettoyee.racine }

    /// Le code d'une source, sans commentaires (de ligne, de bloc) ni contenu de chaînes : le nettoyeur est PARTAGÉ
    /// avec `GardeMouvementTests` (`SourceNettoyee`), qui lit le Swift comme le compilateur.
    static func code(_ source: String) -> [String] { SourceNettoyee.code(source) }

    /// Les raisons pour lesquelles une source est refusée (vide = acceptée). `primitive` : le fichier qui DÉFINIT
    /// `chiffreAnime`, seul endroit où `.numericText(` est permis, et où chaque occurrence doit rester rastérisée.
    static func problemes(source: String, fichier: String, estPrimitive: Bool) -> [String] {
        let lignes = code(source)
        let brut = lignes.filter { $0.contains(".numericText(") }
        if !estPrimitive {
            return brut.map { "\(fichier) : « \($0) » : `.numericText()` brut, passer par chiffreAnime / chiffreDefilant" }
        }
        let groupes = lignes.filter { $0.contains(".drawingGroup(") }
        return groupes.count >= brut.count && !brut.isEmpty ? []
            : ["\(fichier) : la primitive doit rastériser chaque `.numericText()` par `.drawingGroup()` (\(brut.count) défilements, \(groupes.count) groupes)"]
    }

    func testAucunNumericTextBrutDansLesSources() throws {
        let sources = Self.racine.appendingPathComponent("Sources")
        let enumerateur = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var fichiers = 0, problemes: [String] = []
        for cas in enumerateur {
            guard let url = cas as? URL, url.pathExtension == "swift" else { continue }
            let relatif = String(url.path.dropFirst(Self.racine.path.count + 1))
            let source = try String(contentsOf: url, encoding: .utf8)
            fichiers += 1
            problemes += Self.problemes(source: source, fichier: relatif, estPrimitive: relatif == Self.primitive)
        }
        XCTAssertGreaterThan(fichiers, 100, "le garde ne lit plus les sources (\(fichiers) fichiers) : il ne garde rien")
        XCTAssertEqual(problemes, [], "chiffre qui défile hors de la primitive : la fuite de glyphes rouvre")
    }

    func testLaPrimitiveExisteEtRastérise() throws {
        let source = try String(contentsOf: Self.racine.appendingPathComponent(Self.primitive), encoding: .utf8)
        XCTAssertEqual(Self.problemes(source: source, fichier: Self.primitive, estPrimitive: true), [])
    }

    // Témoins : le garde refuse ce qu'il doit refuser et accepte le reste.
    func testLesTemoinsDuGarde() {
        let mauvais = "Text(x).contentTransition(.numericText()).animation(.easeInOut, value: x)"
        XCTAssertEqual(Self.problemes(source: mauvais, fichier: "Vue.swift", estPrimitive: false).count, 1)
        XCTAssertEqual(Self.problemes(source: "    \(mauvais)", fichier: "Vue.swift", estPrimitive: false).count, 1)
        // Un commentaire qui cite l'API n'est pas du code.
        XCTAssertEqual(Self.problemes(source: "// jamais .contentTransition(.numericText()) brut", fichier: "Vue.swift", estPrimitive: false), [])
        XCTAssertEqual(Self.problemes(source: "Text(x).chiffreAnime(x) // pas de .numericText( ici", fichier: "Vue.swift", estPrimitive: false), [])
        XCTAssertEqual(Self.problemes(source: "Text(x).contentTransition(.opacity)", fichier: "Vue.swift", estPrimitive: false), [])
        // Le nettoyeur partagé lit aussi les commentaires de bloc et les chaînes (l'ancien ne les voyait pas).
        XCTAssertEqual(Self.problemes(source: "/* .numericText() */ Text(x)", fichier: "Vue.swift", estPrimitive: false), [])
        XCTAssertEqual(Self.problemes(source: "Text(\".numericText( // brut\")", fichier: "Vue.swift", estPrimitive: false), [])
        XCTAssertEqual(Self.problemes(source: "Text(\"a // b\").contentTransition(.numericText())", fichier: "Vue.swift", estPrimitive: false).count, 1,
                       "un `//` dans une chaîne ne cache plus la fin de la ligne")
        // La primitive : rastérisée acceptée, nue refusée, vide refusée (une primitive qui ne défile plus ne garde rien).
        XCTAssertEqual(Self.problemes(source: "x.contentTransition(.numericText())\n.drawingGroup()", fichier: "P.swift", estPrimitive: true), [])
        XCTAssertEqual(Self.problemes(source: "x.contentTransition(.numericText())", fichier: "P.swift", estPrimitive: true).count, 1)
        XCTAssertEqual(Self.problemes(source: "x.drawingGroup()", fichier: "P.swift", estPrimitive: true).count, 1)
    }
}
