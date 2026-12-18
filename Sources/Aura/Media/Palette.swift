import AppKit
import SwiftUI

/// Two glow colors taken from the album art.
struct Palette: Equatable {
    var primary: NSColor
    var secondary: NSColor

    static let `default` = Palette(
        primary: NSColor(calibratedRed: 0.56, green: 0.36, blue: 1.0, alpha: 1),
        secondary: NSColor(calibratedRed: 0.12, green: 0.82, blue: 0.95, alpha: 1)
    )

    var primaryColor: Color { Color(nsColor: primary) }
    var secondaryColor: Color { Color(nsColor: secondary) }
}

enum PaletteExtractor {
    /// Downsamples the image, buckets similar colors, and picks the two most prominent vivid ones.
    static func extract(from image: NSImage) -> Palette {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .default }
        let size = 32
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let drew: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(
                data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard drew else { return .default }

        struct Bucket { var r = 0, g = 0, b = 0, count = 0 }
        var buckets: [Int: Bucket] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            let key = (r >> 5) << 6 | (g >> 5) << 3 | (b >> 5)
            var bucket = buckets[key, default: Bucket()]
            bucket.r += r; bucket.g += g; bucket.b += b; bucket.count += 1
            buckets[key] = bucket
        }

        struct Candidate { let color: NSColor; let hue: CGFloat; let score: CGFloat }
        let candidates: [Candidate] = buckets.values.map { bucket in
            let n = CGFloat(bucket.count)
            let color = NSColor(
                calibratedRed: CGFloat(bucket.r) / n / 255,
                green: CGFloat(bucket.g) / n / 255,
                blue: CGFloat(bucket.b) / n / 255, alpha: 1
            )
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
            color.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
            let usable: CGFloat = (v < 0.12 || (s < 0.12 && v > 0.9)) ? 0.15 : 1
            return Candidate(color: color, hue: h, score: n * (0.25 + s * 1.5) * usable)
        }
        .sorted { $0.score > $1.score }

        guard let first = candidates.first else { return .default }
        let second = candidates.dropFirst().first { hueDistance($0.hue, first.hue) > 0.08 }
            ?? Candidate(color: shiftHue(first.color, by: 0.12), hue: 0, score: 0)
        return Palette(primary: vivid(first.color), secondary: vivid(second.color))
    }

    private static func hueDistance(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let d = abs(a - b)
        return min(d, 1 - d)
    }

    /// Lights need bright, saturated colors even when the cover is dark or muted.
    private static func vivid(_ color: NSColor) -> NSColor {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return NSColor(calibratedHue: h, saturation: s < 0.1 ? s : max(s, 0.55), brightness: max(v, 0.85), alpha: 1)
    }

    private static func shiftHue(_ color: NSColor, by amount: CGFloat) -> NSColor {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return NSColor(calibratedHue: (h + amount).truncatingRemainder(dividingBy: 1), saturation: s, brightness: v, alpha: 1)
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&value)
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }

    var hexString: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        return String(format: "#%02X%02X%02X",
                      Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()))
    }
}
