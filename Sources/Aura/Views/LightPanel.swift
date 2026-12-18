import AppKit
import SwiftUI

/// Full RGB control for the light: source, colors (wheel, hex, eyedropper, presets), mood mix,
/// animation, sliders and edge zones. Used in the player popover, Settings and the menu bar.
struct LightPanel: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var mood: MoodEngine

    /// Compact = the player popover / menu bar. Full = Settings.
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Toggle(isOn: $settings.glowEnabled) {
                    Text("Edge light").font(.headline)
                }
                .toggleStyle(.switch)
                Spacer()
                MoodChip()
            }
            LightPreview().frame(height: 26)

            section("Colors") {
                ColorGrid()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                    ForEach(LightSource.allCases) { source in
                        Chip(title: source.label, icon: source.icon, selected: settings.lightSource == source) {
                            settings.lightSource = source
                        }
                    }
                }
                switch settings.lightSource {
                case .auto:
                    HStack(spacing: 10) {
                        Text("Album").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $settings.moodMix, in: 0...1)
                        Text("Mood").font(.caption).foregroundStyle(.secondary)
                    }
                    Picker("Colors", selection: $settings.glowGradient) {
                        ForEach(GlowGradient.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                case .solid:
                    ColorRow(label: "Color", hex: $settings.customColor1)
                    Presets(target: $settings.customColor1)
                case .gradient:
                    ColorRow(label: "Color 1", hex: $settings.customColor1)
                    ColorRow(label: "Color 2", hex: $settings.customColor2)
                    Presets(target: $settings.customColor1)
                case .rainbow:
                    Text("Cycles through every hue. Speed sets how fast.").font(.caption).foregroundStyle(.secondary)
                case .section:
                    Text("Jumps to a new color at each drop Aura hears in the song.").font(.caption).foregroundStyle(.secondary)
                }
            }

            section("Motion") {
                Picker("Animation", selection: $settings.glowAnimation) {
                    ForEach(GlowAnimation.allCases) { Text($0.label).tag($0) }
                }
                if settings.glowAnimation == .strobe {
                    Label("Flashing light. Capped at 3 flashes a second. Avoid if you're sensitive to flashing.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                slider("Brightness", $settings.brightness, 0.1...1)
                slider("Thickness", $settings.thickness, 2...60)
                slider("Glow", $settings.glowRadius, 0...80)
                if !compact {
                    slider("Saturation", $settings.lightSaturation, 0.3...1.6)
                    slider("Speed", $settings.lightSpeed, 0.2...3)
                    slider("Reactivity", $settings.reactivity, 0...2)
                }
            }

            if !compact {
                section("Edges") {
                    ZonePicker()
                }
            }

            if !compact {
                section("Mood") {
                    Picker("Mood", selection: $settings.moodOverride) {
                        Text("Automatic (from the music)").tag("auto")
                        Divider()
                        ForEach(Mood.allCases) { Label($0.label, systemImage: $0.icon).tag($0.rawValue) }
                    }
                    Text("Aura reads energy, tempo and brightness from Spotify's audio on your Mac and places the song on the mood wheel. Pick a mood to override it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title).frame(width: 80, alignment: .leading)
            Slider(value: value, in: range)
        }
    }
}

/// The current mood, with an icon.
struct MoodChip: View {
    @EnvironmentObject private var mood: MoodEngine
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        let c = mood.mood.colors
        Label(mood.mood.label, systemImage: mood.mood.icon)
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(LinearGradient(colors: [Color(nsColor: c.0), Color(nsColor: c.1)],
                                                      startPoint: .leading, endPoint: .trailing).opacity(0.35)))
            .overlay(Capsule().stroke(.white.opacity(0.15)))
            .help(settings.moodChoice != nil ? "Mood set by you" : (mood.measured ? "Mood heard in the music" : "Mood from the cover (play music to measure)"))
            .animation(.easeInOut(duration: 0.6), value: mood.mood)
    }
}

/// Live strip of the light colors as they are right now.
struct LightPreview: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var mood: MoodEngine
    @EnvironmentObject private var audio: AudioAnalyzer

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let colors = ColorEngine.light(settings.lightConfig, palette: nowPlaying.palette, mood: mood.snapshot(),
                                           time: t, section: audio.currentFeatures().sectionCount)
            let share = settings.primaryShare
            RoundedRectangle(cornerRadius: 9)
                .fill(LinearGradient(stops: [
                    .init(color: Color(nsColor: colors.0), location: 0),
                    .init(color: Color(nsColor: colors.0), location: max(0, share - 0.1)),
                    .init(color: Color(nsColor: colors.1), location: min(1, share + 0.1)),
                    .init(color: Color(nsColor: colors.1), location: 1),
                ], startPoint: .leading, endPoint: .trailing))
                .opacity(settings.glowEnabled ? settings.brightness : 0.25)
                .shadow(color: Color(nsColor: colors.0).opacity(0.6), radius: 8)
        }
    }
}

private struct Chip: View {
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(selected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Color well + hex field + eyedropper.
private struct ColorRow: View {
    let label: String
    @Binding var hex: String

    var body: some View {
        HStack(spacing: 8) {
            Text(label).frame(width: 64, alignment: .leading)
            ColorPicker("", selection: Binding(get: { Color(hex: hex) }, set: { hex = $0.hexString }), supportsOpacity: false)
                .labelsHidden()
            TextField("#RRGGBB", text: Binding(
                get: { hex },
                set: { value in
                    let v = value.trimmingCharacters(in: .whitespaces).uppercased()
                    let body = v.hasPrefix("#") ? String(v.dropFirst()) : v
                    if body.count == 6, body.allSatisfy({ $0.isHexDigit }) { hex = "#" + body }
                }))
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .frame(width: 96)
            Button {
                ColorSampling.pick { hex = $0 }
            } label: {
                Image(systemName: "eyedropper")
            }
            .help("Pick a color from anywhere on screen")
        }
    }
}

/// Always-visible 1-click RGB color grid + custom wheel.
private struct ColorGrid: View {
    @EnvironmentObject private var settings: AppSettings

    private static let swatches = [
        "#FF2E93", "#FF3B30", "#FF6A00", "#FFD23F", "#34C759", "#00E0A4",
        "#1FD1F2", "#0A84FF", "#5E5CE6", "#8E5CFF", "#BF5AF2", "#FFFFFF",
    ]

    var body: some View {
        HStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(Self.swatches, id: \.self) { hex in
                    let active = settings.lightSource == .solid && settings.customColor1.uppercased() == hex
                    Button {
                        settings.customColor1 = hex
                        if settings.lightSource != .solid && settings.lightSource != .gradient {
                            settings.lightSource = .solid
                        }
                    } label: {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(hex: hex))
                            .frame(height: 22)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(.white.opacity(active ? 0.95 : 0.15), lineWidth: active ? 2 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            ColorPicker("", selection: Binding(
                get: { Color(hex: settings.customColor1) },
                set: {
                    settings.customColor1 = $0.hexString
                    if settings.lightSource != .solid && settings.lightSource != .gradient {
                        settings.lightSource = .solid
                    }
                }), supportsOpacity: false)
                .labelsHidden()
                .help("Custom color wheel")
        }
    }
}

/// Saved colors. Click to use, + to save the current one, right-click to remove.
private struct Presets: View {
    @EnvironmentObject private var settings: AppSettings
    @Binding var target: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(settings.colorPresets, id: \.self) { hex in
                Button { target = hex } label: {
                    Circle().fill(Color(hex: hex)).frame(width: 20, height: 20)
                        .overlay(Circle().stroke(.white.opacity(target == hex ? 0.9 : 0.15), lineWidth: target == hex ? 2 : 1))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Remove") { settings.colorPresets.removeAll { $0 == hex } }
                }
            }
            if !settings.colorPresets.contains(target), settings.colorPresets.count < 12 {
                Button { settings.colorPresets.append(target) } label: {
                    Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.primary.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .help("Save this color")
            }
        }
    }
}

/// A little screen with four edges to switch on and off.
private struct ZonePicker: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.4))
                    .frame(width: 96, height: 60)
                edge($settings.zoneTop).frame(width: 80, height: 6).offset(y: -27)
                edge($settings.zoneBottom).frame(width: 80, height: 6).offset(y: 27)
                edge($settings.zoneLeft).frame(width: 6, height: 44).offset(x: -45)
                edge($settings.zoneRight).frame(width: 6, height: 44).offset(x: 45)
            }
            .frame(width: 104, height: 68)
            VStack(alignment: .leading, spacing: 4) {
                Text("Click an edge to switch it on or off.").font(.caption).foregroundStyle(.secondary)
                Button("All edges") {
                    settings.zoneTop = true; settings.zoneBottom = true
                    settings.zoneLeft = true; settings.zoneRight = true
                }
                .controlSize(.small)
            }
        }
    }

    private func edge(_ on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            Capsule().fill(on.wrappedValue ? Color.accentColor : Color.secondary.opacity(0.25))
        }
        .buttonStyle(.plain)
    }
}

/// macOS's system eyedropper.
enum ColorSampling {
    private static var sampler: NSColorSampler?

    @MainActor
    static func pick(_ done: @escaping (String) -> Void) {
        let s = NSColorSampler()
        sampler = s
        s.show { color in
            DispatchQueue.main.async {
                if let color { done(Color(nsColor: color).hexString) }
                sampler = nil
            }
        }
    }
}
