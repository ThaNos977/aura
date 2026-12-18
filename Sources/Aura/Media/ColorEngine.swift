import AppKit
import SwiftUI

/// Where the light's colors come from.
enum LightSource: String, CaseIterable, Identifiable {
    case auto, solid, gradient, rainbow, section
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Album + Mood"
        case .solid: return "Solid"
        case .gradient: return "Gradient"
        case .rainbow: return "Rainbow"
        case .section: return "Section shift"
        }
    }
    var icon: String {
        switch self {
        case .auto: return "wand.and.stars"
        case .solid: return "circle.fill"
        case .gradient: return "circle.lefthalf.filled"
        case .rainbow: return "rainbow"
        case .section: return "arrow.triangle.2.circlepath"
        }
    }
}

/// Plain copy of the light settings, safe to hand to the render loop.
struct LightConfig {
    var source: LightSource = .auto
    var custom1: NSColor = .systemPurple
    var custom2: NSColor = .systemTeal
    var twoColors = true
    var moodMix: Double = 0.4       // 0 = cover colors only, 1 = mood colors only
    var saturation: Double = 1      // 0.3 ... 1.6
    var speed: Double = 1           // 0.2 ... 3
}

/// One color engine for everything: glow, stage background, lyric glow.
enum ColorEngine {
    /// The two light colors right now.
    static func light(_ c: LightConfig, palette: Palette, mood: MoodEngine.Snapshot,
                      time: Double, section: Int) -> (NSColor, NSColor) {
        var a: NSColor, b: NSColor
        switch c.source {
        case .auto:
            // Light needs vivid color even when the cover is pale or grey.
            a = vivid(mix(palette.primary, mood.primary, c.moodMix))
            b = vivid(mix(palette.secondary, mood.secondary, c.moodMix))
            if !c.twoColors { b = a }
        case .solid:
            a = c.custom1; b = c.custom1
        case .gradient:
            a = c.custom1; b = c.custom2
        case .rainbow:
            let h = (time * 0.04 * c.speed).truncatingRemainder(dividingBy: 1)
            a = NSColor(calibratedHue: CGFloat(h), saturation: 0.9, brightness: 1, alpha: 1)
            b = NSColor(calibratedHue: CGFloat((h + 0.33).truncatingRemainder(dividingBy: 1)), saturation: 0.9, brightness: 1, alpha: 1)
        case .section:
            let base = hue(of: palette.primary)
            let h = (base + 0.618 * Double(section)).truncatingRemainder(dividingBy: 1)
            a = NSColor(calibratedHue: CGFloat(h), saturation: 0.85, brightness: 1, alpha: 1)
            b = NSColor(calibratedHue: CGFloat((h + 0.12).truncatingRemainder(dividingBy: 1)), saturation: 0.85, brightness: 1, alpha: 1)
        }
        return (saturate(a, c.saturation), saturate(b, c.saturation))
    }

    /// Stage colors (background tint): always cover + mood.
    static func stage(palette: Palette, mood: MoodEngine.Snapshot, moodMix: Double) -> (NSColor, NSColor) {
        (mix(palette.primary, mood.primary, moodMix), mix(palette.secondary, mood.secondary, moodMix))
    }

    // MARK: - Color math

    static func srgb(_ c: NSColor) -> NSColor { c.usingColorSpace(.sRGB) ?? c }

    static func components(_ c: NSColor) -> (Double, Double, Double) {
        let s = srgb(c)
        return (Double(s.redComponent), Double(s.greenComponent), Double(s.blueComponent))
    }

    static func mix(_ a: NSColor, _ b: NSColor, _ t: Double) -> NSColor {
        let x = components(a), y = components(b)
        let k = min(1, max(0, t))
        return NSColor(srgbRed: CGFloat(x.0 + (y.0 - x.0) * k), green: CGFloat(x.1 + (y.1 - x.1) * k),
                       blue: CGFloat(x.2 + (y.2 - x.2) * k), alpha: 1)
    }

    static func hue(of c: NSColor) -> Double {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        srgb(c).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return Double(h)
    }

    static func saturate(_ c: NSColor, _ factor: Double) -> NSColor {
        guard abs(factor - 1) > 0.01 else { return c }
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        srgb(c).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return NSColor(calibratedHue: h, saturation: min(1, max(0, s * CGFloat(factor))), brightness: v, alpha: 1)
    }

    /// WCAG relative luminance.
    static func luminance(_ c: NSColor) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let (r, g, b) = components(c)
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// Lightens a color until it keeps at least 4.5:1 contrast against a dark stage
    /// (the stage is dimmed to luminance ≤ ~0.05 behind lyrics).
    static func readable(_ c: NSColor, against background: Double = 0.05) -> NSColor {
        var color = srgb(c)
        var steps = 0
        while (luminance(color) + 0.05) / (background + 0.05) < 4.5, steps < 12 {
            color = mix(color, .white, 0.15)
            steps += 1
        }
        return color
    }

    /// Bright and saturated, for light and decoration (never for body text).
    static func vivid(_ c: NSColor) -> NSColor {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        srgb(c).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return NSColor(calibratedHue: h, saturation: max(s, 0.6), brightness: max(v, 0.9), alpha: 1)
    }

    static func simd(_ c: NSColor) -> SIMD4<Float> {
        let (r, g, b) = components(c)
        return SIMD4<Float>(Float(r), Float(g), Float(b), 1)
    }
}
