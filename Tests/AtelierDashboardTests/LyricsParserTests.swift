import XCTest
@testable import AtelierDashboard

final class LyricsParserTests: XCTestCase {

    func testTimeCode() {
        XCTAssertEqual(TimeCode.seconds("27.173"), 27.173, accuracy: 1e-3)
        XCTAssertEqual(TimeCode.seconds("3:14.571"), 194.571, accuracy: 1e-3)
        XCTAssertEqual(TimeCode.seconds("1:02:03.5"), 3723.5, accuracy: 1e-3)
    }

    func testTTMLWordLevel() {
        // Extrait réel AMLL (Blinding Lights) : mots timés + une traduction à ignorer.
        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
        <body><div begin="27.173" end="40">
        <p begin="27.173" end="28.516">\
        <span begin="27.173" end="27.407">I've</span> <span begin="27.407" end="27.510">been</span> \
        <span begin="27.510" end="27.899">tryna</span> <span begin="27.899" end="28.516">call</span>\
        <span ttm:role="x-translation" xml:lang="zh-CN">我一直心存向往</span></p>
        </div></body></tt>
        """
        let lines = TTML.parse(Data(ttml.utf8))
        XCTAssertEqual(lines.count, 1)
        let l = lines[0]
        XCTAssertEqual(l.words.count, 4, "4 mots, la traduction est ignorée")
        XCTAssertEqual(l.words.first?.text, "I've ")
        XCTAssertEqual(l.words.last?.text, "call")          // dernier mot : pas d'espace ajouté
        XCTAssertEqual(l.words[0].start, 27.173, accuracy: 1e-3)
        XCTAssertEqual(l.words[3].end, 28.516, accuracy: 1e-3)
        XCTAssertFalse(l.text.contains("心"), "la traduction ne doit pas polluer le texte")
    }

    func testLRCLineLevel() {
        let lrc = """
        [ar: The Weeknd]
        [00:27.17] I've been tryna call
        [00:30.50] I've been here for too long
        [00:34.00]
        """
        let lines = LRC.parse(lrc)
        XCTAssertEqual(lines.count, 2, "les lignes vides (instrumental) sont écartées")
        XCTAssertEqual(lines[0].start, 27.17, accuracy: 1e-2)
        XCTAssertEqual(lines[0].text, "I've been tryna call")
        // la fin de la ligne 0 = début de la suivante
        XCTAssertEqual(lines[0].end, 30.50, accuracy: 1e-2)
    }

    func testIndexAt() {
        let lines = [
            LyricLine(id: 0, start: 10, end: 12, words: []),
            LyricLine(id: 1, start: 12, end: 15, words: []),
        ]
        let ly = Lyrics(lines: lines, wordLevel: false, trackID: "x")
        XCTAssertEqual(ly.index(at: 5), -1)
        XCTAssertEqual(ly.index(at: 11), 0)
        XCTAssertEqual(ly.index(at: 13), 1)
    }
}
