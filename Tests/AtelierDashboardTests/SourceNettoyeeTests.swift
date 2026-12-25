import XCTest

// Le nettoyeur de sources (`SourceNettoyee`) : le socle de toutes les gardes lexicales. S'il se trompe d'un côté il
// laisse passer du code interdit caché dans un commentaire mal lu ; de l'autre il fait rougir une phrase de doc. Ses
// témoins sont donc des CAS de Swift (chaînes brutes, multilignes, interpolations imbriquées, blocs imbriqués) et un
// invariant mesuré sur les vraies sources : le texte nettoyé garde la longueur et les lignes de l'original, et ses
// accolades et parenthèses restent équilibrées (une chaîne mal fermée par la machine les déséquilibrerait).
final class SourceNettoyeeTests: XCTestCase {

    private func net(_ s: String, garder: Bool = false) -> String { SourceNettoyee.nettoyer(s, garderChaines: garder) }

    func testUnCommentaireDeLigneDisparaitEtLeCodeAvantResteIntact() {
        XCTAssertEqual(net("let a = 1 // withAnimation").trimmingCharacters(in: .whitespaces), "let a = 1")
        XCTAssertEqual(net("/// doc withAnimation\nlet b = 2").trimmingCharacters(in: .whitespacesAndNewlines), "let b = 2")
    }

    func testUnCommentaireDeBlocImbriqueSeRefermeAuBonEndroit() {
        let source = "a /* x /* y */ withAnimation */ b"
        XCTAssertEqual(net(source).split(separator: " ").map(String.init), ["a", "b"])
    }

    func testUnCommentaireDeBlocMultiligneGardeSesLignes() {
        let source = "a\n/* un\n deux\n trois */\nb"
        XCTAssertEqual(net(source).components(separatedBy: "\n").count, 5)
        XCTAssertEqual(SourceNettoyee.code(source), ["a", "b"])
    }

    func testDeuxBarresDansUneChaineNeCommencentPasUnCommentaire() {
        // L'ancien nettoyeur coupait la ligne à ` //` même dans une chaîne.
        let blanc = String(repeating: " ", count: "http://x".count)
        XCTAssertEqual(SourceNettoyee.code("let u = \"http://x\"; foo()"), ["let u = \"\(blanc)\"; foo()"])
    }

    func testLeContenuDUneChaineEstEffaceMaisSesGuillemetsRestent() {
        XCTAssertEqual(net("f(\"abc\")"), "f(\"   \")")
        XCTAssertEqual(net("f(\"\")"), "f(\"\")", "une chaîne vide se distingue d'une chaîne effacée")
        XCTAssertEqual(net("f(\"abc\")", garder: true), "f(\"abc\")")
    }

    func testUneChaineAvecGuillemetEchappeSeFermeAuBonGuillemet() {
        let contenu = "a\\\"b withAnimation"
        let blanc = String(repeating: " ", count: contenu.count)
        XCTAssertEqual(SourceNettoyee.code("f(\"\(contenu)\"); g()"), ["f(\"\(blanc)\"); g()"])
    }

    func testUneInterpolationAvecUneChaineImbriqueeNeCasseNiLaChaineNiLeCode() {
        let source = "let s = \"\\(ok ? \"withAnimation\" : \"y\") fin\"; h()"
        let propre = net(source)
        XCTAssertFalse(propre.contains("withAnimation"))
        XCTAssertTrue(propre.hasSuffix("; h()"), "le code après la chaîne reste lu comme du code : \(propre)")
        XCTAssertEqual(propre.utf16.count, source.utf16.count)
    }

    func testUneChaineBruteSeFermeSurSonDelimiteur() {
        let source = "let s = #\"a \"b\" \\(c) withAnimation\"#; k()"
        let propre = net(source)
        XCTAssertFalse(propre.contains("withAnimation"))
        XCTAssertTrue(propre.hasSuffix("; k()"), propre)
    }

    func testUneExpressionReguliereNEstPasDuCode() {
        let source = "let s = a.replacing(#/\\{[^}\"]*\\}/#, with: b); k()"
        let propre = net(source)
        XCTAssertFalse(propre.contains("}"), propre)
        XCTAssertTrue(propre.hasSuffix(", with: b); k()"), propre)
        XCTAssertEqual(propre.utf16.count, source.utf16.count)
    }

    func testUneChaineMultiligneSeFermeSurSesTroisGuillemets() {
        let source = "let s = \"\"\"\n  withAnimation \"quoi\"\n  \"\"\"\nlet t = 1"
        let propre = net(source)
        XCTAssertFalse(propre.contains("withAnimation"))
        XCTAssertTrue(propre.hasSuffix("let t = 1"))
        XCTAssertEqual(propre.components(separatedBy: "\n").count, 4)
    }

    func testUnEmojiLaisseAutantDEspacesQueDUnitesUTF16() {
        let source = "let s = \"🤖 ok\" // 🤖 withAnimation"
        XCTAssertEqual(net(source).utf16.count, source.utf16.count, "les positions du texte nettoyé sont celles de la source")
        XCTAssertEqual(net(source, garder: true).utf16.count, source.utf16.count)
    }

    func testUneDirectiveDeCompilationNEstPasUneChaineBrute() {
        XCTAssertEqual(SourceNettoyee.code("#if DEBUG\nlet a = 1\n#endif"), ["#if DEBUG", "let a = 1", "#endif"])
    }

    // MARK: Les vraies sources

    func testLeNettoyeurConserveLongueurEtLignesSurToutLeDepot() throws {
        let sources = try SourceNettoyee.sources()
        XCTAssertGreaterThan(sources.count, 100)
        for (relatif, contenu) in sources {
            for garder in [false, true] {
                let propre = net(contenu, garder: garder)
                XCTAssertEqual(propre.utf16.count, contenu.utf16.count, "\(relatif) : la longueur change")
                XCTAssertEqual(propre.components(separatedBy: "\n").count, contenu.components(separatedBy: "\n").count,
                               "\(relatif) : le nombre de lignes change")
            }
        }
    }

    func testLesAccoladesEtParenthesesDuCodeNettoyeSontEquilibrees() throws {
        for (relatif, contenu) in try SourceNettoyee.sources() {
            let propre = net(contenu)
            for (ouvrant, fermant) in [("{", "}"), ("(", ")"), ("[", "]")] {
                XCTAssertEqual(propre.components(separatedBy: ouvrant).count, propre.components(separatedBy: fermant).count,
                               "\(relatif) : « \(ouvrant) » et « \(fermant) » déséquilibrés dans le code nettoyé (chaîne ou commentaire mal lu ?)")
            }
        }
    }
}
