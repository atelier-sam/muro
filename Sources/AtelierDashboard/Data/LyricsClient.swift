import Foundation
import MonitorEngine

// Paroles synchronisées. Stack 100 % gratuit, zéro auth :
//   1) MOT-PAR-MOT via AMLL TTML DB (par ID Spotify) → effet Apple Music.
//   2) repli LIGNE par ligne via LRCLIB (par métadonnées).
// Modèle commun : une ligne = des mots timés (en repli ligne, 1 mot = la ligne).

struct LyricWord: Sendable, Equatable {
    var text: String
    var start: Double
    var end: Double
}

struct LyricLine: Sendable, Equatable, Identifiable {
    var id: Int
    var start: Double
    var end: Double
    var words: [LyricWord]
    var text: String { words.map(\.text).joined() }
}

struct Lyrics: Sendable, Equatable {
    var lines: [LyricLine]
    var wordLevel: Bool      // true = AMLL (mot), false = LRCLIB (ligne)
    var trackID: String

    /// Index de la ligne active à la position `t` (s), -1 si avant la 1re.
    func index(at t: Double) -> Int {
        var idx = -1
        for (i, l) in lines.enumerated() where l.start <= t { idx = i }
        return idx
    }
}

actor LyricsClient {
    func fetch(trackID: String, artist: String, title: String, album: String, duration: Double) async -> Lyrics? {
        if !trackID.isEmpty, let l = await amll(trackID) { return l }
        return await lrclib(artist: artist, title: title, album: album, duration: duration, trackID: trackID)
    }

    // MARK: AMLL TTML (mot-par-mot)

    private func amll(_ id: String) async -> Lyrics? {
        let s = "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/refs/heads/main/spotify-lyrics/\(id).ttml"
        guard let url = URL(string: s),
              let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let lines = TTML.parse(data)
        return lines.isEmpty ? nil : Lyrics(lines: lines, wordLevel: true, trackID: id)
    }

    // MARK: LRCLIB (ligne par ligne)

    private func lrclib(artist: String, title: String, album: String, duration: Double, trackID: String) async -> Lyrics? {
        // On INTERROGE /search (plusieurs versions) et on retient la version
        // synchronisée dont la DURÉE colle le mieux à ce que Spotify joue : l'écart
        // de durée est la 1re cause de décalage (paroles calées sur un autre master).
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = [.init(name: "track_name", value: title), .init(name: "artist_name", value: artist)]
        guard let url = c.url else { return await lrclibExact(artist, title, album, duration, trackID) }
        var req = URLRequest(url: url); req.timeoutInterval = 8
        // LRCLIB demande un agent qui dit qui appelle : celui du PRODUIT (P4).
        req.setValue(IdentiteProduit.courante.agentHTTP, forHTTPHeaderField: "User-Agent")
        struct R: Decodable { let duration: Double?; let syncedLyrics: String? }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let all = try? JSONDecoder().decode([R].self, from: data) else {
            return await lrclibExact(artist, title, album, duration, trackID)
        }
        let best = all
            .filter { ($0.syncedLyrics?.isEmpty == false) }
            .min { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }
        // Garde-fou : on refuse une version trop éloignée (> 12 s) → repli /get.
        guard let b = best, abs((b.duration ?? 0) - duration) <= 12, let lrc = b.syncedLyrics else {
            return await lrclibExact(artist, title, album, duration, trackID)
        }
        let lines = LRC.parse(lrc)
        return lines.isEmpty ? nil : Lyrics(lines: lines, wordLevel: false, trackID: trackID)
    }

    /// Repli : match strict /get (artiste+titre+album+durée).
    private func lrclibExact(_ artist: String, _ title: String, _ album: String, _ duration: Double, _ trackID: String) async -> Lyrics? {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [
            .init(name: "artist_name", value: artist), .init(name: "track_name", value: title),
            .init(name: "album_name", value: album), .init(name: "duration", value: String(Int(duration.rounded()))),
        ]
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url); req.timeoutInterval = 8
        req.setValue(IdentiteProduit.courante.agentHTTP, forHTTPHeaderField: "User-Agent")
        struct R: Decodable { let syncedLyrics: String? }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let r = try? JSONDecoder().decode(R.self, from: data), let lrc = r.syncedLyrics, !lrc.isEmpty
        else { return nil }
        let lines = LRC.parse(lrc)
        return lines.isEmpty ? nil : Lyrics(lines: lines, wordLevel: false, trackID: trackID)
    }
}

// MARK: - Parse temps TTML/LRC ("SS.mmm", "M:SS.mmm", "H:MM:SS.mmm")

enum TimeCode {
    static func seconds(_ s: String) -> Double {
        let parts = s.split(separator: ":").map { Double($0.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        switch parts.count {
        case 1: return parts[0]
        case 2: return parts[0] * 60 + parts[1]
        case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
        default: return 0
        }
    }
}

// MARK: - TTML (XMLParser, word-level)

enum TTML {
    static func parse(_ data: Data) -> [LyricLine] {
        let d = Delegate()
        let p = XMLParser(data: data)
        p.delegate = d
        p.parse()
        return d.lines.enumerated().map { i, l in
            LyricLine(id: i, start: l.start, end: l.end, words: l.words)
        }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        struct RawLine { var start = 0.0; var end = 0.0; var words: [LyricWord] = [] }
        var lines: [RawLine] = []
        private var cur: RawLine?
        private var wStart = 0.0, wEnd = 0.0
        private var buf = ""
        private var inWord = false
        private var skip = false   // span de traduction → ignorer

        func parser(_ p: XMLParser, didStartElement el: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String]) {
            switch el {
            case "p":
                cur = RawLine(start: TimeCode.seconds(a["begin"] ?? ""), end: TimeCode.seconds(a["end"] ?? ""))
            case "span":
                if a["ttm:role"] == "x-translation" || a["role"] == "x-translation" { skip = true; return }
                inWord = true; buf = ""
                wStart = TimeCode.seconds(a["begin"] ?? "")
                wEnd = TimeCode.seconds(a["end"] ?? "")
            default: break
            }
        }

        func parser(_ p: XMLParser, foundCharacters s: String) {
            if skip { return }
            if inWord {
                buf += s
            } else if var c = cur, let lastIdx = c.words.indices.last,
                      s.contains(" "), !s.contains("\n"), !c.words[lastIdx].text.hasSuffix(" ") {
                // Texte ENTRE deux spans = séparateur RÉEL : un espace simple sépare des
                // MOTS ; rien (ou aucun nœud) sépare des SYLLABES d'un même mot. On ne
                // colle un espace que pour un vrai espace (pas l'indentation \n du TTML).
                c.words[lastIdx].text += " "
                cur = c
            }
        }

        func parser(_ p: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
            switch el {
            case "span":
                if skip { skip = false; return }
                if inWord, cur != nil, !buf.isEmpty {
                    cur?.words.append(LyricWord(text: buf, start: wStart, end: max(wEnd, wStart)))
                }
                inWord = false
            case "p":
                if let c = cur, !c.words.isEmpty {
                    lines.append(RawLine(start: c.start, end: c.end, words: c.words))
                }
                cur = nil
            default: break
            }
        }
    }
}

// MARK: - LRC (ligne par ligne)

enum LRC {
    static func parse(_ s: String) -> [LyricLine] {
        var out: [(t: Double, text: String)] = []
        for raw in s.split(separator: "\n") {
            let line = String(raw)
            guard let close = line.firstIndex(of: "]"), line.first == "[" else { continue }
            let tag = String(line[line.index(after: line.startIndex)..<close])
            guard tag.first?.isNumber == true else { continue }   // ignore [ar:], [ti:]…
            let text = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            out.append((TimeCode.seconds(tag), text))
        }
        out.sort { $0.t < $1.t }
        // IMPORTANT : on retire les lignes vides (instrumental) PUIS on réindexe les
        // id pour qu'ils == position dans le tableau final (sinon `line.id == index`
        // échoue → aucune ligne marquée active → phrase « grossie » introuvable).
        let raw = out.enumerated().compactMap { i, e -> LyricLine? in
            guard !e.text.isEmpty else { return nil }
            let end = i + 1 < out.count ? out[i + 1].t : e.t + 4
            return LyricLine(id: 0, start: e.t, end: end,
                             words: [LyricWord(text: e.text, start: e.t, end: end)])
        }
        return raw.enumerated().map { i, l in var x = l; x.id = i; return x }   // id == position
    }
}
