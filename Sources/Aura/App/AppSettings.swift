import AppKit
import ServiceManagement
import SwiftUI

enum GlowGradient: String, CaseIterable, Identifiable {
    case one, two
    var id: String { rawValue }
    var label: String { self == .one ? "1 color" : "2 colors" }
}

enum GlowAnimation: String, CaseIterable, Identifiable {
    case music, chase, wave, bassPulse, strobe, breathe, still
    var id: String { rawValue }
    var label: String {
        switch self {
        case .music: return "Beat sync"
        case .chase: return "Running light"
        case .wave: return "Running wave"
        case .bassPulse: return "Bass pulse"
        case .strobe: return "Beat strobe"
        case .breathe: return "Breathe"
        case .still: return "Still"
        }
    }
    /// Needs the Spotify audio tap.
    var usesAudio: Bool { self == .music || self == .chase || self == .wave || self == .bassPulse || self == .strobe }
}

enum LyricsLook: String, CaseIterable, Identifiable {
    // Signature looks
    case stage, poster, liquid, neon, echo
    // Extras (earlier looks)
    case focus, depth, constellation, kinetic, messages, stack, code, mix

    var id: String { rawValue }
    var label: String {
        switch self {
        case .stage: return "Stage"
        case .poster: return "Kinetic Poster"
        case .liquid: return "Liquid"
        case .neon: return "Neon Synth"
        case .echo: return "Echo"
        case .focus: return "Focus"
        case .depth: return "Depth"
        case .constellation: return "Constellation"
        case .kinetic: return "3D Kinetic"
        case .messages: return "Messages"
        case .stack: return "Word Stack"
        case .code: return "Code"
        case .mix: return "Mix (switches looks)"
        }
    }
    var icon: String {
        switch self {
        case .stage: return "text.alignleft"
        case .poster: return "textformat.size.larger"
        case .liquid: return "drop.fill"
        case .neon: return "lightbulb.max"
        case .echo: return "dot.radiowaves.left.and.right"
        case .focus: return "text.aligncenter"
        case .depth: return "water.waves"
        case .constellation: return "sparkles"
        case .kinetic: return "cube.transparent"
        case .messages: return "bubble.left.and.bubble.right"
        case .stack: return "textformat.size"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .mix: return "shuffle"
        }
    }
    var isExtra: Bool { !Self.signature.contains(self) }
    static let signature: [LyricsLook] = [.kinetic, .messages, .constellation, .poster, .stage, .mix]
    static let extras: [LyricsLook] = []
    /// Looks used by Mix, in rotation.
    static let mixable: [LyricsLook] = [.kinetic, .messages, .constellation, .poster, .stage]
}

enum LyricColorMode: String, CaseIterable, Identifiable {
    case album, mood, mono, custom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .album: return "Album"
        case .mood: return "Mood"
        case .mono: return "Mono"
        case .custom: return "Custom"
        }
    }
}

enum PerformanceMode: String, CaseIterable, Identifiable {
    case auto, quality, saver
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Auto"
        case .quality: return "Best quality"
        case .saver: return "Battery saver"
        }
    }
}

enum LyricFont: String, CaseIterable, Identifiable {
    case sfPro, rounded, newYork, helvetica, avenir, futura, didot
    var id: String { rawValue }
    var label: String {
        switch self {
        case .sfPro: return "SF Pro"
        case .rounded: return "SF Rounded"
        case .newYork: return "New York"
        case .helvetica: return "Helvetica Neue"
        case .avenir: return "Avenir Next"
        case .futura: return "Futura"
        case .didot: return "Didot"
        }
    }

    func font(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        switch self {
        case .sfPro: return .system(size: size, weight: weight)
        case .rounded: return .system(size: size, weight: weight, design: .rounded)
        case .newYork: return .system(size: size, weight: weight, design: .serif)
        case .helvetica: return .custom("Helvetica Neue", size: size).weight(weight)
        case .avenir: return .custom("Avenir Next", size: size).weight(weight)
        case .futura: return .custom("Futura", size: size).weight(weight)
        case .didot: return .custom("Didot", size: size).weight(weight)
        }
    }
}

enum LyricsBackdrop: String, CaseIterable, Identifiable {
    case fluid, artwork, blurred, black
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fluid: return "Living stage"
        case .artwork: return "Motion artwork"
        case .blurred: return "Blurred"
        case .black: return "Black"
        }
    }
}

enum NotchMode: String, CaseIterable, Identifiable {
    case hug, below, ignore
    var id: String { rawValue }
    var label: String {
        switch self {
        case .hug: return "Hug the notch"
        case .below: return "Below menu bar"
        case .ignore: return "Straight edge"
        }
    }
}

enum PlayerLayout: String, CaseIterable, Identifiable {
    case fullBleed, card
    var id: String { rawValue }
    var label: String { self == .fullBleed ? "Full artwork" : "Cover card" }
}

/// Every user setting, saved to UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    // Light
    @Published var glowEnabled: Bool { didSet { save(glowEnabled, "glowEnabled") } }
    @Published var glowGradient: GlowGradient { didSet { save(glowGradient.rawValue, "glowGradient") } }
    @Published var glowAnimation: GlowAnimation { didSet { save(glowAnimation.rawValue, "glowAnimation") } }
    @Published var notchMode: NotchMode { didSet { save(notchMode.rawValue, "notchMode") } }
    @Published var thickness: Double { didSet { save(thickness, "thickness") } }
    @Published var glowRadius: Double { didSet { save(glowRadius, "glowRadius") } }
    @Published var brightness: Double { didSet { save(brightness, "brightness") } }
    @Published var dimWhenPaused: Bool { didSet { save(dimWhenPaused, "dimWhenPaused") } }

    // Colors
    @Published var lightSource: LightSource { didSet { save(lightSource.rawValue, "lightSource") } }
    @Published var customColor1: String { didSet { save(customColor1, "customColor1") } }
    @Published var customColor2: String { didSet { save(customColor2, "customColor2") } }
    @Published var moodMix: Double { didSet { save(moodMix, "moodMix") } }
    @Published var lightSaturation: Double { didSet { save(lightSaturation, "lightSaturation") } }
    @Published var lightSpeed: Double { didSet { save(lightSpeed, "lightSpeed") } }
    @Published var reactivity: Double { didSet { save(reactivity, "reactivity") } }
    @Published var zoneTop: Bool { didSet { save(zoneTop, "zoneTop") } }
    @Published var zoneBottom: Bool { didSet { save(zoneBottom, "zoneBottom") } }
    @Published var zoneLeft: Bool { didSet { save(zoneLeft, "zoneLeft") } }
    @Published var zoneRight: Bool { didSet { save(zoneRight, "zoneRight") } }
    @Published var colorPresets: [String] { didSet { save(colorPresets, "colorPresets") } }
    /// "auto" or a Mood raw value the user picked.
    @Published var moodOverride: String { didSet { save(moodOverride, "moodOverride") } }
    /// Share of the edge taken by the primary color, 0.2...0.8.
    @Published var primaryShare: Double { didSet { save(primaryShare, "primaryShare") } }

    // Displays: CGDirectDisplayIDs as strings. Empty = main display only.
    @Published var selectedDisplays: [String] { didSet { save(selectedDisplays, "selectedDisplays") } }

    // Lyrics
    @Published var lyricsLook: LyricsLook { didSet { save(lyricsLook.rawValue, "lyricsLook") } }
    @Published var lyricFont: LyricFont { didSet { save(lyricFont.rawValue, "lyricFont") } }
    @Published var lyricsBackdrop: LyricsBackdrop { didSet { save(lyricsBackdrop.rawValue, "lyricsBackdrop") } }
    @Published var lyricColorMode: LyricColorMode { didSet { save(lyricColorMode.rawValue, "lyricColorMode") } }
    @Published var lyricTextColor: String { didSet { save(lyricTextColor, "lyricTextColor") } }
    @Published var lyricHighlightColor: String { didSet { save(lyricHighlightColor, "lyricHighlightColor") } }
    @Published var lyricSecondaryColor: String { didSet { save(lyricSecondaryColor, "lyricSecondaryColor") } }
    @Published var awayShowsLyrics: Bool { didSet { save(awayShowsLyrics, "awayShowsLyrics") } }
    @Published var playerLayout: PlayerLayout { didSet { save(playerLayout.rawValue, "playerLayout") } }
    @Published var lyricsSize: Double { didSet { save(lyricsSize, "lyricsSize") } }
    @Published var lyricsOffset: Double { didSet { save(lyricsOffset, "lyricsOffset") } }

    // Player & away mode
    @Published var motionArtwork: Bool { didSet { save(motionArtwork, "motionArtwork") } }
    @Published var awayModeEnabled: Bool { didSet { save(awayModeEnabled, "awayModeEnabled") } }
    @Published var awayAfterMinutes: Double { didSet { save(awayAfterMinutes, "awayAfterMinutes") } }
    @Published var keepAwakeWhilePlaying: Bool { didSet { save(keepAwakeWhilePlaying, "keepAwakeWhilePlaying") } }
    @Published var miniPlayerOnTop: Bool { didSet { save(miniPlayerOnTop, "miniPlayerOnTop") } }
    @Published var performanceMode: PerformanceMode { didSet { save(performanceMode.rawValue, "performanceMode") } }

    // App
    @Published var showInDock: Bool {
        didSet {
            save(showInDock, "showInDock")
            applyDockPolicy()
        }
    }
    @Published var autoCheckUpdates: Bool { didSet { save(autoCheckUpdates, "autoCheckUpdates") } }
    /// Mirrors macOS's own login-item state (System Settings → General → Login Items).
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginItemError = nil
            } catch {
                loginItemError = error.localizedDescription
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }
    @Published var loginItemError: String?

    init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "glowEnabled": true,
            "glowGradient": GlowGradient.two.rawValue,
            "glowAnimation": GlowAnimation.music.rawValue,
            "notchMode": NotchMode.hug.rawValue,
            "thickness": 14.0,
            "glowRadius": 22.0,
            "brightness": 0.9,
            "dimWhenPaused": true,
            "lightSource": LightSource.auto.rawValue,
            "customColor1": "#8E5CFF",
            "customColor2": "#1FD1F2",
            "moodMix": 0.4,
            "lightSaturation": 1.0,
            "lightSpeed": 1.0,
            "reactivity": 1.0,
            "zoneTop": true,
            "zoneBottom": true,
            "zoneLeft": true,
            "zoneRight": true,
            "colorPresets": ["#8E5CFF", "#1FD1F2", "#FF2E93", "#FFD23F", "#00E0A4", "#FF6A00"],
            "moodOverride": "auto",
            "performanceMode": PerformanceMode.auto.rawValue,
            "primaryShare": 0.6,
            "selectedDisplays": [String](),
            "lyricsLook": LyricsLook.poster.rawValue,
            "lyricFont": LyricFont.sfPro.rawValue,
            "lyricsBackdrop": LyricsBackdrop.fluid.rawValue,
            "lyricColorMode": LyricColorMode.album.rawValue,
            "lyricTextColor": "#FFFFFF",
            "lyricHighlightColor": "#FFD60A",
            "lyricSecondaryColor": "#8E8E93",
            "awayShowsLyrics": true,
            "playerLayout": PlayerLayout.fullBleed.rawValue,
            "lyricsSize": 56.0,
            "lyricsOffset": 0.25,
            "motionArtwork": true,
            "awayModeEnabled": true,
            "awayAfterMinutes": 3.0,
            "keepAwakeWhilePlaying": false,
            "miniPlayerOnTop": true,
            "showInDock": true,
            "autoCheckUpdates": true,
        ])
        glowEnabled = d.bool(forKey: "glowEnabled")
        glowGradient = GlowGradient(rawValue: d.string(forKey: "glowGradient") ?? "") ?? .two
        glowAnimation = GlowAnimation(rawValue: d.string(forKey: "glowAnimation") ?? "") ?? .music
        notchMode = NotchMode(rawValue: d.string(forKey: "notchMode") ?? "") ?? .hug
        thickness = d.double(forKey: "thickness")
        glowRadius = d.double(forKey: "glowRadius")
        brightness = d.double(forKey: "brightness")
        dimWhenPaused = d.bool(forKey: "dimWhenPaused")
        lightSource = LightSource(rawValue: d.string(forKey: "lightSource") ?? "") ?? .auto
        customColor1 = d.string(forKey: "customColor1") ?? "#8E5CFF"
        customColor2 = d.string(forKey: "customColor2") ?? "#1FD1F2"
        moodMix = d.double(forKey: "moodMix")
        lightSaturation = d.double(forKey: "lightSaturation")
        lightSpeed = d.double(forKey: "lightSpeed")
        reactivity = d.double(forKey: "reactivity")
        zoneTop = d.bool(forKey: "zoneTop")
        zoneBottom = d.bool(forKey: "zoneBottom")
        zoneLeft = d.bool(forKey: "zoneLeft")
        zoneRight = d.bool(forKey: "zoneRight")
        colorPresets = d.stringArray(forKey: "colorPresets") ?? []
        moodOverride = d.string(forKey: "moodOverride") ?? "auto"
        primaryShare = d.double(forKey: "primaryShare")
        selectedDisplays = d.stringArray(forKey: "selectedDisplays") ?? []
        lyricsLook = LyricsLook(rawValue: d.string(forKey: "lyricsLook") ?? "") ?? .poster
        lyricFont = LyricFont(rawValue: d.string(forKey: "lyricFont") ?? "") ?? .sfPro
        lyricsBackdrop = LyricsBackdrop(rawValue: d.string(forKey: "lyricsBackdrop") ?? "") ?? .fluid
        lyricColorMode = LyricColorMode(rawValue: d.string(forKey: "lyricColorMode") ?? "") ?? .album
        lyricTextColor = d.string(forKey: "lyricTextColor") ?? "#FFFFFF"
        lyricHighlightColor = d.string(forKey: "lyricHighlightColor") ?? "#FFD60A"
        lyricSecondaryColor = d.string(forKey: "lyricSecondaryColor") ?? "#8E8E93"
        awayShowsLyrics = d.bool(forKey: "awayShowsLyrics")
        playerLayout = PlayerLayout(rawValue: d.string(forKey: "playerLayout") ?? "") ?? .fullBleed
        lyricsSize = d.double(forKey: "lyricsSize")
        lyricsOffset = d.double(forKey: "lyricsOffset")
        motionArtwork = d.bool(forKey: "motionArtwork")
        awayModeEnabled = d.bool(forKey: "awayModeEnabled")
        awayAfterMinutes = d.double(forKey: "awayAfterMinutes")
        keepAwakeWhilePlaying = d.bool(forKey: "keepAwakeWhilePlaying")
        miniPlayerOnTop = d.bool(forKey: "miniPlayerOnTop")
        performanceMode = PerformanceMode(rawValue: d.string(forKey: "performanceMode") ?? "") ?? .auto
        showInDock = d.bool(forKey: "showInDock")
        autoCheckUpdates = d.bool(forKey: "autoCheckUpdates")
        migrate()
    }

    /// One-time move to the v2 defaults: Kinetic Poster lyrics on the living stage.
    private func migrate() {
        let d = UserDefaults.standard
        guard d.integer(forKey: "settingsVersion") < 2 else { return }
        lyricsLook = .poster
        lyricsBackdrop = .fluid
        if d.string(forKey: "colorMode") == "custom" { lightSource = .gradient }
        if d.object(forKey: "lyricColorsAuto") != nil, !d.bool(forKey: "lyricColorsAuto") { lyricColorMode = .custom }
        // Save explicitly (property observers don't run during init).
        d.set(lyricsLook.rawValue, forKey: "lyricsLook")
        d.set(lyricsBackdrop.rawValue, forKey: "lyricsBackdrop")
        d.set(lightSource.rawValue, forKey: "lightSource")
        d.set(lyricColorMode.rawValue, forKey: "lyricColorMode")
        d.set(2, forKey: "settingsVersion")
    }

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }

    func applyDockPolicy() {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
    }

    var lightConfig: LightConfig {
        LightConfig(source: lightSource,
                    custom1: NSColor(Color(hex: customColor1)),
                    custom2: NSColor(Color(hex: customColor2)),
                    twoColors: glowGradient == .two,
                    moodMix: moodMix,
                    saturation: lightSaturation,
                    speed: lightSpeed)
    }

    var moodChoice: Mood? { Mood(rawValue: moodOverride) }

    /// Lyric colors: text, highlight (the word being sung), secondary (everything else), accent.
    /// Always kept readable against the dark stage.
    func lyricColors(palette: Palette, mood: MoodEngine.Snapshot) -> LyricColors {
        switch lyricColorMode {
        case .album:
            let hi = ColorEngine.readable(ColorEngine.mix(palette.primary, mood.primary, moodMix * 0.5))
            return LyricColors(text: .white, highlight: Color(nsColor: hi), secondary: .white.opacity(0.45),
                               accent: Color(nsColor: ColorEngine.readable(palette.secondary)))
        case .mood:
            return LyricColors(text: .white, highlight: Color(nsColor: ColorEngine.readable(mood.primary)),
                               secondary: .white.opacity(0.45), accent: Color(nsColor: ColorEngine.readable(mood.secondary)))
        case .mono:
            return LyricColors(text: .white, highlight: .white, secondary: .white.opacity(0.4), accent: .white.opacity(0.8))
        case .custom:
            let hi = ColorEngine.readable(NSColor(Color(hex: lyricHighlightColor)))
            return LyricColors(text: Color(nsColor: ColorEngine.readable(NSColor(Color(hex: lyricTextColor)))),
                               highlight: Color(nsColor: hi),
                               secondary: Color(hex: lyricSecondaryColor), accent: Color(nsColor: hi))
        }
    }

    /// Battery saver when asked, or automatically on battery / Low Power Mode.
    var isSavingPower: Bool {
        switch performanceMode {
        case .quality: return false
        case .saver: return true
        case .auto: return PowerState.onBattery || ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    // MARK: - Displays

    static func displayID(of screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number.map { "\($0.uint32Value)" } ?? screen.localizedName
    }

    /// Screens the glow should light. Falls back to the main screen.
    var glowScreens: [NSScreen] {
        let chosen = NSScreen.screens.filter { selectedDisplays.contains(Self.displayID(of: $0)) }
        if !chosen.isEmpty { return chosen }
        return [NSScreen.main ?? NSScreen.screens[0]]
    }

    func isDisplaySelected(_ screen: NSScreen) -> Bool {
        glowScreens.contains { Self.displayID(of: $0) == Self.displayID(of: screen) }
    }

    func toggleDisplay(_ screen: NSScreen) {
        var current = glowScreens.map(Self.displayID(of:))
        let id = Self.displayID(of: screen)
        if current.contains(id) {
            guard current.count > 1 else { return }  // always keep at least one
            current.removeAll { $0 == id }
        } else {
            current.append(id)
        }
        selectedDisplays = current
    }
}


struct LyricColors {
    var text: Color
    var highlight: Color
    var secondary: Color
    var accent: Color
}
