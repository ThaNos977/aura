import Foundation

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double     // seconds from track start
    let text: String     // empty = instrumental gap (time tags removed)
    /// Main vocal words (text in parentheses is a background vocal and is left out).
    let words: [String]
    /// Real start time of each main word, when the lyrics carry word tags ("enhanced LRC").
    let wordTimes: [Double]?
    /// Background vocals: the text that was in parentheses.
    let backing: String

    init(id: Int, time: Double, text: String) {
        self = LyricLine.parse(id: id, time: time, raw: text)
    }

    private init(id: Int, time: Double, text: String, words: [String], wordTimes: [Double]?, backing: String) {
        self.id = id
        self.time = time
        self.text = text
        self.words = words
        self.wordTimes = wordTimes
        self.backing = backing
    }

    /// Splits "<00:12.30>I <00:12.80>want (want it) <00:13.40>it" into timed main words and backing vocals.
    static func parse(id: Int, time: Double, raw: String) -> LyricLine {
        struct Token { var word: String; var time: Double?; var inParens: Bool }
        var tokens: [Token] = []
        var pendingTime: Double?
        var depth = 0
        var current = ""
        var currentParens = false
        var clean = ""
        var hadTags = false

        func flush() {
            let w = current.trimmingCharacters(in: .whitespaces)
            if !w.isEmpty {
                tokens.append(Token(word: w, time: pendingTime, inParens: currentParens))
                pendingTime = nil
            }
            current = ""
        }

        var i = raw.startIndex
        while i < raw.endIndex {
            let ch = raw[i]
            if ch == "<", let close = raw[i...].firstIndex(of: ">"),
               let t = LyricsService.timestamp(raw[raw.index(after: i)..<close]) {
                flush()
                pendingTime = t
                hadTags = true
                i = raw.index(after: close)
                continue
            }
            if ch == "(" {
                flush(); depth += 1; clean.append(ch); i = raw.index(after: i); continue
            }
            if ch == ")" {
                flush(); depth = max(0, depth - 1); clean.append(ch); i = raw.index(after: i); continue
            }
            if ch.isWhitespace {
                flush()
            } else {
                if current.isEmpty { currentParens = depth > 0 }
                current.append(ch)
            }
            clean.append(ch)
            i = raw.index(after: i)
        }
        flush()

        let text = clean.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        var main = tokens.filter { !$0.inParens }
        let backing = tokens.filter(\.inParens).map(\.word).joined(separator: " ")
        // A line that is entirely in parentheses is sung as the main line.
        if main.isEmpty { main = tokens.map { Token(word: $0.word, time: $0.time, inParens: false) } }

        var times: [Double]?
        if hadTags, main.contains(where: { $0.time != nil }) {
            // Fill words without their own tag by spacing them between their neighbours.
            var filled = main.map { $0.time }
            if filled[0] == nil { filled[0] = time }
            var k = 0
            while k < filled.count {
                if filled[k] == nil {
                    let start = filled[k - 1]!
                    var j = k
                    while j < filled.count, filled[j] == nil { j += 1 }
                    let end = j < filled.count ? filled[j]! : start + 0.35 * Double(j - k + 1)
                    let step = (end - start) / Double(j - k + 1)
                    for m in k..<j { filled[m] = start + step * Double(m - k + 1) }
                    k = j
                } else { k += 1 }
            }
            times = filled.map { $0! }
        }
        return LyricLine(id: id, time: time, text: text, words: main.map(\.word), wordTimes: times, backing: backing)
    }
}

enum LyricsStatus: Equatable {
    case none, loading, synced, plain, instrumental, notFound
}

struct LyricsResult {
    var lines: [LyricLine]
    var status: LyricsStatus
}

/// Fetches lyrics from LRCLIB (https://lrclib.net), a free community database of time-synced lyrics.
/// Lyrics are fetched at runtime for the song you're playing and are never bundled with the app.
enum LyricsService {
    private struct LrcResult: Decodable {
        let syncedLyrics: String?
        let plainLyrics: String?
        let instrumental: Bool?
        let duration: Double?
    }

    private static let cache = NSCache<NSString, LyricsBox>()
    private final class LyricsBox { let value: LyricsResult; init(_ v: LyricsResult) { value = v } }

    static func fetch(title: String, artist: String, album: String, duration: Double) async -> LyricsResult {
        let key = "\(artist)|\(title)" as NSString
        if let cached = cache.object(forKey: key) { return cached.value }

        var result = LyricsResult(lines: [], status: .notFound)

        // 1) Exact match on title + artist + album + duration.
        var exact = URLComponents(string: "https://lrclib.net/api/get")!
        exact.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "album_name", value: album),
            URLQueryItem(name: "duration", value: String(Int(duration.rounded()))),
        ]
        if let hit: LrcResult = await get(exact.url!) {
            result = convert(hit)
        }

        // 2) Fallback: search and take the closest-duration entry with synced lyrics.
        if result.status == .notFound || result.status == .plain {
            var search = URLComponents(string: "https://lrclib.net/api/search")!
            search.queryItems = [
                URLQueryItem(name: "track_name", value: cleanTitle(title)),
                URLQueryItem(name: "artist_name", value: artist),
            ]
            if let hits: [LrcResult] = await get(search.url!) {
                let best = hits
                    .filter { $0.syncedLyrics?.isEmpty == false }
                    .min { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }
                if let best, abs((best.duration ?? duration) - duration) < 8 {
                    result = convert(best)
                } else if result.status == .notFound, let first = hits.first {
                    result = convert(first)
                }
            }
        }

        // 3) Broad fallback: free-text query when artist formatting differs (e.g. "&" vs "feat.").
        if result.status == .notFound || result.status == .plain {
            var broad = URLComponents(string: "https://lrclib.net/api/search")!
            broad.queryItems = [URLQueryItem(name: "q", value: "\(cleanTitle(title)) \(artist)")]
            if let hits: [LrcResult] = await get(broad.url!) {
                let best = hits
                    .filter { $0.syncedLyrics?.isEmpty == false }
                    .min { abs(($0.duration ?? 0) - duration) < abs(($1.duration ?? 0) - duration) }
                if let best, abs((best.duration ?? duration) - duration) < 10 {
                    result = convert(best)
                } else if result.status == .notFound, let first = hits.first {
                    result = convert(first)
                }
            }
        }

        cache.setObject(LyricsBox(result), forKey: key)
        return result
    }

    /// Parses LRC text like "[01:23.45] line" (a line may carry several time tags).
    static func parseLRC(_ text: String) -> [LyricLine] {
        var entries: [(Double, String)] = []
        for raw in text.components(separatedBy: .newlines) {
            var line = Substring(raw)
            var times: [Double] = []
            while line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let tag = line[line.index(after: line.startIndex)..<close]
                guard let t = parseTimestamp(tag) else { break }
                times.append(t)
                line = line[line.index(after: close)...]
            }
            guard !times.isEmpty else { continue }  // metadata like [ar:...] or blank lines
            let lyric = line.trimmingCharacters(in: .whitespaces)
            for t in times { entries.append((t, lyric)) }
        }
        return entries
            .sorted { $0.0 < $1.0 }
            .enumerated()
            .map { LyricLine.parse(id: $0.offset, time: $0.element.0, raw: $0.element.1) }
    }

    // MARK: - Private

    private static func convert(_ r: LrcResult) -> LyricsResult {
        if r.instrumental == true { return LyricsResult(lines: [], status: .instrumental) }
        if let synced = r.syncedLyrics, !synced.isEmpty {
            let lines = parseLRC(synced)
            if !lines.isEmpty { return LyricsResult(lines: lines, status: .synced) }
        }
        if let plain = r.plainLyrics, !plain.isEmpty {
            let lines = plain.components(separatedBy: .newlines).enumerated().map {
                LyricLine(id: $0.offset, time: 0, text: $0.element)
            }
            return LyricsResult(lines: lines, status: .plain)
        }
        return LyricsResult(lines: [], status: .notFound)
    }

    static func timestamp(_ tag: Substring) -> Double? { parseTimestamp(tag) }

    private static func parseTimestamp(_ tag: Substring) -> Double? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
        return minutes * 60 + seconds
    }

    /// "Song - Remastered 2011" / "Song (feat. X)" -> "Song", for better search hits.
    private static func cleanTitle(_ title: String) -> String {
        var t = title
        if let r = t.range(of: " - ") { t = String(t[..<r.lowerBound]) }
        if let r = t.range(of: " (feat") { t = String(t[..<r.lowerBound]) }
        return t
    }

    private static func get<T: Decodable>(_ url: URL) async -> T? {
        var request = URLRequest(url: url)
        request.setValue("Aura/0.1 (personal project)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: result.0)
    }
}
