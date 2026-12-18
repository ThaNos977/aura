import Foundation

/// Where we are inside the lyrics right now, down to the word.
/// When the lyrics carry word tags, those real times are used. Otherwise the line's sung
/// duration is spread across its words, weighted by length.
struct LyricMoment: Equatable {
    var line: Int = -1          // index into lines, -1 before the first line
    var word: Int = -1          // index of the word being sung in that line
    var lineProgress: Double = 0
    var wordProgress: Double = 0
    var words: [String] = []
    var secondsIntoLine: Double = 0
    /// Seconds the current word lasts (long = a held note).
    var wordDuration: Double = 0.3
    /// Progress through an instrumental gap toward the next line (0...1).
    var gapProgress: Double = 0
    /// Background vocals of the current line.
    var backing: String = ""
    /// True when word timing comes from real word tags.
    var exactWords = false

    var isGap: Bool { line < 0 || words.isEmpty }

    /// Fill amount (0...1) of word `i` of the current line.
    func fill(_ i: Int) -> Double {
        if i < word { return 1 }
        if i == word { return wordProgress }
        return 0
    }

    /// How "held" the current word is: 0 for short words, up to 1 for long notes past their first half.
    var heldAmount: Double {
        guard !isGap, wordDuration > 0.75 else { return 0 }
        return min(1, (wordDuration - 0.75) / 1.0) * min(1, max(0, (wordProgress - 0.35) / 0.4))
    }
}

enum LyricTiming {
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    static func lineIndex(in lines: [LyricLine], at t: Double) -> Int {
        guard let first = lines.first, t >= first.time else { return -1 }
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].time <= t { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    static func moment(lines: [LyricLine], at t: Double) -> LyricMoment {
        let i = lineIndex(in: lines, at: t)
        guard i >= 0 else {
            var m = LyricMoment()
            if let first = lines.first, first.time > 0 { m.gapProgress = min(1, max(0, t / first.time)) }
            return m
        }
        let line = lines[i]
        let start = line.time
        let end = i + 1 < lines.count ? lines[i + 1].time : start + 4
        let ws = line.words

        if ws.isEmpty {
            var m = LyricMoment(line: i, word: -1, secondsIntoLine: t - start)
            m.lineProgress = min(1, max(0, (t - start) / max(0.1, end - start)))
            m.gapProgress = m.lineProgress
            return m
        }

        // Real word times.
        if let times = line.wordTimes, times.count == ws.count {
            var k = 0
            while k + 1 < times.count, times[k + 1] <= t { k += 1 }
            let wordEnd = k + 1 < times.count ? times[k + 1] : min(end, times[k] + max(0.4, (end - times[k]) * 0.85))
            let duration = max(0.08, wordEnd - times[k])
            let progress = t < times[k] ? 0 : min(1, (t - times[k]) / duration)
            let last = times.last! + duration
            return LyricMoment(line: i, word: t < times[0] ? -1 : k,
                               lineProgress: min(1, max(0, (t - start) / max(0.1, last - start))),
                               wordProgress: progress, words: ws, secondsIntoLine: t - start,
                               wordDuration: duration, backing: line.backing, exactWords: true)
        }

        // Estimated: spread 88% of the line's time over the words, weighted by length.
        let sung = max(0.4, (end - start) * 0.88)
        let p = min(1, max(0, (t - start) / sung))
        let weights = ws.map { Double($0.count + 2) }
        let total = weights.reduce(0, +)
        var wordIndex = ws.count - 1
        var wordProgress = 1.0
        var wordDuration = sung * weights[ws.count - 1] / total
        var acc = 0.0
        for (k, w) in weights.enumerated() {
            let a = acc / total, b = (acc + w) / total
            if p < b {
                wordIndex = k
                wordProgress = (p - a) / max(0.0001, b - a)
                wordDuration = sung * w / total
                break
            }
            acc += w
        }
        return LyricMoment(line: i, word: wordIndex, lineProgress: p, wordProgress: wordProgress,
                           words: ws, secondsIntoLine: t - start, wordDuration: wordDuration,
                           backing: line.backing, exactWords: false)
    }

    /// Stable pseudo-random number in 0...1 for layout (same input → same output every frame).
    static func hash01(_ a: Int, _ b: Int, _ salt: Int = 0) -> Double {
        var x = UInt64(bitPattern: Int64(a &* 73856093 ^ b &* 19349663 ^ salt &* 83492791))
        x ^= x >> 33; x &*= 0xff51afd7ed558ccd; x ^= x >> 33; x &*= 0xc4ceb9fe1a85ec53; x ^= x >> 33
        return Double(x % 10_000) / 10_000
    }

    /// A stable seed per song, so each song keeps its own look.
    static func seed(_ s: String) -> Int {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return Int(truncatingIfNeeded: h & 0x7FFF_FFFF)
    }
}
