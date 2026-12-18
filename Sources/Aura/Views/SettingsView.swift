import SwiftUI

/// Aura's settings in four tabs: Look · Light · Lyrics · Spotify.
struct SettingsView: View {
    var body: some View {
        TabView {
            LookSettings().tabItem { Label("Look", systemImage: "sparkles.tv") }
            LightSettings().tabItem { Label("Light", systemImage: "lightbulb.max") }
            LyricsSettings().tabItem { Label("Lyrics", systemImage: "quote.bubble") }
            SpotifySettings().tabItem { Label("Spotify", systemImage: "music.note") }
        }
        .padding(.top, 8)
    }
}

// MARK: - Look: player, away mode, performance, app

private struct LookSettings: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section("Player") {
                Picker("Layout", selection: $settings.playerLayout) {
                    ForEach(PlayerLayout.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Motion artwork", isOn: $settings.motionArtwork)
                Toggle("Keep the screen awake while music plays", isOn: $settings.keepAwakeWhilePlaying)
                Toggle("Mini player stays on top", isOn: $settings.miniPlayerOnTop)
                Text("Press ? in the player to see every keyboard shortcut.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Away mode") {
                Toggle("Away mode", isOn: $settings.awayModeEnabled)
                if settings.awayModeEnabled {
                    LabeledContent("Start after") {
                        HStack {
                            Slider(value: $settings.awayAfterMinutes, in: 1...15, step: 1)
                            Text("\(Int(settings.awayAfterMinutes)) min").monospacedDigit().frame(width: 50)
                        }
                    }
                    Toggle("Show lyrics in Away mode", isOn: $settings.awayShowsLyrics)
                    Button("Preview away mode") { state.showAway() }
                }
            }

            Section("Performance") {
                Picker("Mode", selection: $settings.performanceMode) {
                    ForEach(PerformanceMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("Auto switches to battery saver (lower frame rate, lighter background) on battery or in Low Power Mode. Aura also follows Reduce Motion.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("App") {
                Toggle("Show Aura in the Dock", isOn: $settings.showInDock)
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
                if let error = settings.loginItemError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Light

private struct LightSettings: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var audio: AudioAnalyzer

    var body: some View {
        Form {
            Section {
                LightPanel(compact: false)
                    .padding(.vertical, 6)
            }
            Section("Shape") {
                Picker("Notch", selection: $settings.notchMode) {
                    ForEach(NotchMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                if settings.glowGradient == .two || settings.lightSource != .solid {
                    LabeledContent("Balance") {
                        HStack {
                            Text("\(Int(settings.primaryShare * 100))%").monospacedDigit().font(.caption)
                            Slider(value: $settings.primaryShare, in: 0.2...0.8, step: 0.05)
                            Text("\(100 - Int(settings.primaryShare * 100))%").monospacedDigit().font(.caption)
                        }
                    }
                }
                Toggle("Rest when nothing is playing", isOn: $settings.dimWhenPaused)
                audioStatus
            }
            Section("Displays") {
                ForEach(NSScreen.screens, id: \.self) { screen in
                    Button {
                        settings.toggleDisplay(screen)
                    } label: {
                        HStack {
                            Image(systemName: screen.safeAreaInsets.top > 0 ? "laptopcomputer" : "display")
                            Text(screen.localizedName)
                            Spacer()
                            if settings.isDisplaySelected(screen) {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text("Pick one or more screens to light up.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var audioStatus: some View {
        switch audio.status {
        case .running:
            Label("Listening to Spotify only", systemImage: "waveform").foregroundStyle(.green)
        case .waitingForSpotify:
            Label("Waiting for the Spotify app", systemImage: "hourglass").foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon").foregroundStyle(.red)
        case .idle:
            EmptyView()
        }
    }
}

// MARK: - Lyrics

private struct LyricsSettings: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var mood: MoodEngine

    var body: some View {
        Form {
            Section("Look") {
                LookGrid(looks: LyricsLook.signature)
            }
            Section("Type") {
                Picker("Font", selection: $settings.lyricFont) {
                    ForEach(LyricFont.allCases) { Text($0.label).font($0.font(13, weight: .semibold)).tag($0) }
                }
                LabeledContent("Text size") { Slider(value: $settings.lyricsSize, in: 32...110) }
                Picker("Background", selection: $settings.lyricsBackdrop) {
                    ForEach(LyricsBackdrop.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Colors") {
                Picker("Lyric colors", selection: $settings.lyricColorMode) {
                    ForEach(LyricColorMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                if settings.lyricColorMode == .custom {
                    ColorPicker("Text", selection: Binding(
                        get: { Color(hex: settings.lyricTextColor) },
                        set: { settings.lyricTextColor = $0.hexString }), supportsOpacity: false)
                    ColorPicker("Fill and glow", selection: Binding(
                        get: { Color(hex: settings.lyricHighlightColor) },
                        set: { settings.lyricHighlightColor = $0.hexString }), supportsOpacity: false)
                    ColorPicker("Upcoming words", selection: Binding(
                        get: { Color(hex: settings.lyricSecondaryColor) },
                        set: { settings.lyricSecondaryColor = $0.hexString }), supportsOpacity: false)
                    Button("Reset colors") {
                        settings.lyricTextColor = "#FFFFFF"
                        settings.lyricHighlightColor = "#FFD60A"
                        settings.lyricSecondaryColor = "#8E8E93"
                    }
                }
                LyricColorPreview()
                Text("Colors are kept readable: Aura lightens any color too dark to read on the stage.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Timing") {
                LabeledContent("Sync offset") {
                    HStack {
                        Slider(value: $settings.lyricsOffset, in: -1.5...1.5, step: 0.05)
                        Text(String(format: "%+.2fs", settings.lyricsOffset)).monospacedDigit().frame(width: 60)
                    }
                }
                Text("Lyrics come from LRCLIB, a free community database. When a song has word timing, Aura uses it; otherwise it estimates each word within the line.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Tiles for picking a lyric look.
private struct LookGrid: View {
    @EnvironmentObject private var settings: AppSettings
    let looks: [LyricsLook]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(looks) { look in
                Button {
                    settings.lyricsLook = look
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: look.icon).font(.system(size: 18, weight: .semibold))
                        Text(look.label).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 10)
                        .fill(settings.lyricsLook == look ? Color.accentColor.opacity(0.3) : Color.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(settings.lyricsLook == look ? Color.accentColor : .clear, lineWidth: 1.5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A sample line drawn with the current lyric colors on a dark stage.
private struct LyricColorPreview: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var mood: MoodEngine

    var body: some View {
        let c = settings.lyricColors(palette: nowPlaying.palette, mood: mood.snapshot())
        HStack(spacing: 8) {
            FilledWord(word: "Every", fill: 1, font: settings.lyricFont.font(22, weight: .heavy), base: c.secondary, lit: c.text)
            FilledWord(word: "word", fill: 0.55, font: settings.lyricFont.font(22, weight: .heavy), base: c.secondary, lit: c.text,
                       glow: c.highlight, glowAmount: 0.5, lift: 0)
            FilledWord(word: "fills", fill: 0, font: settings.lyricFont.font(22, weight: .heavy), base: c.secondary, lit: c.text)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.85)))
    }
}

// MARK: - Spotify and updates

private struct SpotifySettings: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var auth: SpotifyAuth
    @EnvironmentObject private var updates: UpdateChecker

    var body: some View {
        Form {
            Section("Spotify") {
                if auth.isLoggedIn {
                    LabeledContent("Status", value: "Connected")
                    Button("Sign out", role: .destructive) { auth.logout() }
                } else {
                    Button("Connect Spotify…") { state.showWelcome() }
                }
                Text("Aura hears only Spotify's audio, never your screen, and nothing is recorded or saved.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Updates") {
                LabeledContent("Version") {
                    HStack {
                        Text("\(UpdateChecker.currentVersion) (\(UpdateChecker.currentBuild))").foregroundStyle(.secondary)
                        Button("Check for Updates…") { Task { await updates.check() } }
                    }
                }
                updateStatus
                Toggle("Check for updates automatically", isOn: $settings.autoCheckUpdates)
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var updateStatus: some View {
        switch updates.state {
        case .checking:
            Text("Checking…").font(.caption).foregroundStyle(.secondary)
        case .upToDate:
            Text("You're on the latest version.").font(.caption).foregroundStyle(.secondary)
        case .available(let version, let url):
            Button("Aura \(version) is available, open download page") { NSWorkspace.shared.open(url) }
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.orange)
        case .idle:
            EmptyView()
        }
    }
}
