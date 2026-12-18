import AppKit
import Foundation
import QuartzCore

/// The eight moods of Russell's circumplex model (valence × arousal), the model music–color research uses.
enum Mood: String, CaseIterable, Identifiable {
    case excited, happy, content, calm, sad, depressed, tense, angry

    var id: String { rawValue }

    var label: String {
        switch self {
        case .excited: return "Excited"
        case .happy: return "Happy"
        case .content: return "Content"
        case .calm: return "Calm"
        case .sad: return "Sad"
        case .depressed: return "Low"
        case .tense: return "Tense"
        case .angry: return "Intense"
        }
    }

    var icon: String {
        switch self {
        case .excited: return "flame.fill"
        case .happy: return "sun.max.fill"
        case .content: return "leaf.fill"
        case .calm: return "moon.stars.fill"
        case .sad: return "cloud.rain.fill"
        case .depressed: return "cloud.fill"
        case .tense: return "bolt.fill"
        case .angry: return "burst.fill"
        }
    }

    /// Two colors that carry the mood.
    var colors: (NSColor, NSColor) {
        func hex(_ v: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                    blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
        switch self {
        case .excited: return (hex(0xFF2E93), hex(0xFF8A00))
        case .happy: return (hex(0xFFD23F), hex(0xFF6F59))
        case .content: return (hex(0xFFB38A), hex(0xF48FB1))
        case .calm: return (hex(0x5EE7DF), hex(0xB490FF))
        case .sad: return (hex(0x2F6BFF), hex(0x6C8EBF))
        case .depressed: return (hex(0x4B3F9E), hex(0x7A7F9A))
        case .tense: return (hex(0x00E0A4), hex(0x0FA3B1))
        case .angry: return (hex(0xFF1E1E), hex(0xFF6A00))
        }
    }

    /// How fast ambient motion runs (1 = normal).
    var speed: Double {
        switch self {
        case .excited, .angry: return 1.5
        case .happy, .tense: return 1.2
        case .content: return 0.9
        case .calm: return 0.6
        case .sad: return 0.55
        case .depressed: return 0.45
        }
    }

    /// How hard light and type react to beats (0...1).
    var punch: Double {
        switch self {
        case .excited, .angry: return 1
        case .happy, .tense: return 0.75
        case .content: return 0.5
        case .calm, .sad: return 0.3
        case .depressed: return 0.2
        }
    }

    /// Places a point in the circumplex. Angle 0° = positive valence, 90° = high arousal.
    static func from(arousal: Double, valence: Double) -> Mood {
        let x = valence - 0.5, y = arousal - 0.5
        var angle = atan2(y, x) * 180 / .pi
        if angle < 0 { angle += 360 }
        switch angle {
        case 0..<45: return .happy
        case 45..<90: return .excited
        case 90..<135: return .angry
        case 135..<180: return .tense
        case 180..<225: return .sad
        case 225..<270: return .depressed
        case 270..<315: return .calm
        default: return .content
        }
    }
}

/// Reads the song's mood from Aura's own audio analysis (Spotify no longer gives mood data to new apps).
/// Thread-safe: the render loop reads `snapshot()` every frame; `tick` runs on the main thread twice a second.
final class MoodEngine: ObservableObject {
    struct Snapshot {
        var mood: Mood = .content
        var arousal: Double = 0.5
        var valence: Double = 0.5
        var primary: NSColor = Mood.content.colors.0
        var secondary: NSColor = Mood.content.colors.1
        var speed: Double = 0.9
        var punch: Double = 0.5
        var measured = false
    }

    @Published private(set) var mood: Mood = .content
    @Published private(set) var measured = false

    private let lock = NSLock()
    private var state = Snapshot()
    private var candidate: Mood = .content
    private var candidateTicks = 0

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    /// - paletteWarmth: 0 (cool, dark cover) ... 1 (warm, bright cover)
    /// - override: a mood the user picked, or nil for automatic.
    func tick(features f: AudioAnalyzer.Features, paletteWarmth: Double, override: Mood?) {
        var s = snapshot()

        let targetArousal: Double
        let targetValence: Double
        if f.valid {
            let tempo = f.tempo > 0 ? Double(min(1, max(0, (f.tempo - 70) / 100))) : 0.5
            let onsets = Double(min(1, f.onsetRate / 6))
            targetArousal = min(1, max(0, 0.5 * Double(f.energy) + 0.3 * tempo + 0.2 * onsets
                                       + 0.15 * Double(max(0, f.intensity - 1))))
            let bright = Double(min(1, max(0, (f.brightness - 0.22) / 0.33)))
            targetValence = min(1, max(0, 0.55 * bright + 0.45 * paletteWarmth))
        } else {
            targetArousal = 0.5
            targetValence = paletteWarmth
        }
        // ~3 s smoothing at two ticks per second.
        s.arousal += (targetArousal - s.arousal) * 0.15
        s.valence += (targetValence - s.valence) * 0.15
        s.measured = f.valid

        // Hysteresis: a new mood must hold for 2 s before it takes over.
        let raw = override ?? Mood.from(arousal: s.arousal, valence: s.valence)
        if raw == s.mood {
            candidateTicks = 0
        } else if raw == candidate {
            candidateTicks += 1
            if candidateTicks >= 4 || override != nil { s.mood = raw; candidateTicks = 0 }
        } else {
            candidate = raw
            candidateTicks = 1
            if override != nil { s.mood = raw }
        }

        // Colors drift toward the mood over ~3 s.
        let target = s.mood.colors
        s.primary = ColorEngine.mix(s.primary, target.0, 0.12)
        s.secondary = ColorEngine.mix(s.secondary, target.1, 0.12)
        s.speed += (s.mood.speed - s.speed) * 0.12
        s.punch += (s.mood.punch - s.punch) * 0.12

        lock.lock()
        state = s
        lock.unlock()
        if mood != s.mood { mood = s.mood }
        if measured != s.measured { measured = s.measured }
    }

    /// Warm, bright covers lean positive; cool or dark ones lean negative.
    static func warmth(of palette: Palette) -> Double {
        guard let c = palette.primary.usingColorSpace(.sRGB) else { return 0.5 }
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        let hue = Double(h)
        let warm: Double
        if hue < 0.17 || hue > 0.92 { warm = 1 }
        else if hue < 0.3 { warm = 1 - (hue - 0.17) / 0.13 * 0.6 }
        else if hue < 0.45 { warm = 0.4 - (hue - 0.3) / 0.15 * 0.3 }
        else if hue < 0.75 { warm = 0.1 }
        else { warm = 0.1 + (hue - 0.75) / 0.17 * 0.6 }
        let sat = Double(s)
        return min(1, max(0, 0.5 + (warm - 0.5) * (0.4 + 0.6 * sat)))
    }
}
