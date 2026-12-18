import SwiftUI

/// Title, progress, transport (±15s, previous, play/pause, next) and the toolbar.
struct PlayerControls: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var director: StageDirector

    var body: some View {
        VStack(spacing: 18) {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: director.elapsed() > 2)) { _ in
                let e = director.elapsed()
                VStack(spacing: 4) {
                    TitleReveal(text: nowPlaying.title, start: director.sameAlbum ? -1 : 0.45, elapsed: e, size: 26, weight: .bold)
                    Text(nowPlaying.artist)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .opacity(director.sameAlbum ? 1 : StageDirector.easeOut(min(1, max(0, (e - 0.75) / 0.4))))
                    if let next = nowPlaying.upNext {
                        Label("Up next  \(next)", systemImage: "text.line.first.and.arrowtriangle.forward")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .padding(.top, 2)
                    }
                }
            }
            .shadow(color: .black.opacity(0.5), radius: 8)

            ProgressScrubber().frame(maxWidth: 620)

            TransportRow(size: 1)

            PlayerToolbar()
        }
        .animation(.easeInOut(duration: 0.4), value: nowPlaying.trackID)
    }
}

struct TransportRow: View {
    @EnvironmentObject private var nowPlaying: NowPlaying
    /// 1 = full player, smaller for the mini player.
    let size: CGFloat

    var body: some View {
        HStack(spacing: 14 * size) {
            RoundIcon(name: "gobackward.15", diameter: 46 * size, help: "Back 15 seconds") { nowPlaying.skip(seconds: -15) }
            RoundIcon(name: "backward.fill", diameter: 54 * size, help: "Previous") { nowPlaying.previous() }
            RoundIcon(name: nowPlaying.isPlaying ? "pause.fill" : "play.fill", diameter: 68 * size, prominent: true,
                      morph: true, help: "Play / Pause (Space)") { nowPlaying.togglePlay() }
            RoundIcon(name: "forward.fill", diameter: 54 * size, help: "Next") { nowPlaying.next() }
            RoundIcon(name: "goforward.15", diameter: 46 * size, help: "Forward 15 seconds") { nowPlaying.skip(seconds: 15) }
        }
    }
}

struct PlayerToolbar: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 12) {
            RoundIcon(name: state.playerMode == .lyrics ? "photo.fill" : "quote.bubble.fill", diameter: 44,
                      active: state.playerMode == .lyrics, help: "Cover / Lyrics (L)") {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
                    state.playerMode = state.playerMode == .lyrics ? .artwork : .lyrics
                }
            }
            Menu {
                Picker("Lyrics look", selection: $settings.lyricsLook) {
                    ForEach(LyricsLook.signature) { Label($0.label, systemImage: $0.icon).tag($0) }
                }
                Picker("Lyric colors", selection: $settings.lyricColorMode) {
                    ForEach(LyricColorMode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Font", selection: $settings.lyricFont) {
                    ForEach(LyricFont.allCases) { Text($0.label).tag($0) }
                }
                Picker("Background", selection: $settings.lyricsBackdrop) {
                    ForEach(LyricsBackdrop.allCases) { Text($0.label).tag($0) }
                }
                Picker("Player layout", selection: $settings.playerLayout) {
                    ForEach(PlayerLayout.allCases) { Text($0.label).tag($0) }
                }
            } label: {
                Image(systemName: "paintpalette.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.black.opacity(0.35)))
                    .overlay(Circle().fill(Color.white.opacity(0.08)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text("Lyrics look, font, background and layout"))
            RoundIcon(name: settings.glowEnabled ? "lightbulb.fill" : "lightbulb", diameter: 44,
                      active: settings.glowEnabled, help: "Edge light on/off") { settings.glowEnabled.toggle() }
            RoundIcon(name: "slider.horizontal.3", diameter: 44, active: state.showLightPanel, help: "Light and color") {
                state.showLightPanel.toggle()
            }
            .popover(isPresented: $state.showLightPanel, arrowEdge: .top) {
                LightPanel(compact: true)
                    .frame(width: 340)
                    .padding(18)
                    .environmentObjects(state)
            }

            VolumeControl().frame(width: 190)

            RoundIcon(name: "pip", diameter: 44, help: "Mini player") { state.showMiniPlayer() }
            RoundIcon(name: state.isPlayerFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                      diameter: 44, help: "Full screen (F)") { state.togglePlayerFullScreen() }
            RoundIcon(name: "gearshape.fill", diameter: 44, help: "Settings") { state.showSettings() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color.black.opacity(0.35)))
        .background(.ultraThinMaterial, in: Capsule())
    }
}

/// Mac output volume (works for AirPods and any output) when Spotify plays on this Mac,
/// otherwise the Spotify device's own volume.
struct VolumeControl: View {
    @EnvironmentObject private var system: SystemVolume
    @EnvironmentObject private var nowPlaying: NowPlaying

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 18)
                .help(nowPlaying.playingOnComputer ? system.deviceName : nowPlaying.deviceName)
            if nowPlaying.playingOnComputer {
                Slider(value: Binding(get: { system.volume }, set: { system.set($0) }), in: 0...1)
                    .disabled(!system.canSetVolume)
            } else {
                Slider(value: Binding(get: { Double(nowPlaying.volume) }, set: { nowPlaying.setVolume(Int($0)) }), in: 0...100)
                    .disabled(!nowPlaying.supportsVolume)
            }
        }
        .tint(.white)
    }

    private var icon: String {
        let name = (nowPlaying.playingOnComputer ? system.deviceName : nowPlaying.deviceName).lowercased()
        if name.contains("airpods max") { return "airpodsmax" }
        if name.contains("airpods pro") { return "airpodspro" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("headphone") || name.contains("beats") { return "headphones" }
        if !nowPlaying.playingOnComputer { return "hifispeaker.fill" }
        return "speaker.wave.2.fill"
    }
}

struct ProgressScrubber: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var director: StageDirector

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let duration = max(1, Double(nowPlaying.durationMs))
            let current = state.scrubbing ?? Double(nowPlaying.progressMs)
            HStack(spacing: 12) {
                Text(format(current)).monospacedDigit().font(.caption).foregroundStyle(.white.opacity(0.7))
                GeometryReader { geo in
                    let fraction = min(1, current / duration)
                    ZStack(alignment: .leading) {
                        // Loudness of the song so far: you can see where the drop was.
                        EnergyTrace(values: director.trace, fraction: fraction)
                            .frame(height: 14)
                            .offset(y: -13)
                        Capsule().fill(.white.opacity(0.22))
                            .frame(height: state.scrubbing == nil ? 4 : 7)
                        Capsule().fill(.white)
                            .frame(width: geo.size.width * fraction, height: state.scrubbing == nil ? 4 : 7)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            state.scrubbing = min(max(0, value.location.x / geo.size.width), 1) * duration
                        }
                        .onEnded { _ in
                            if let target = state.scrubbing { nowPlaying.seek(toMs: Int(target)) }
                            state.scrubbing = nil
                        })
                }
                .frame(height: 16)
                Text(format(duration)).monospacedDigit().font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            .animation(.easeOut(duration: 0.15), value: state.scrubbing == nil)
        }
    }

    private func format(_ ms: Double) -> String {
        let total = Int(ms / 1000)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// A thin area chart of the song's loudness, brighter up to the playhead.
struct EnergyTrace: View {
    let values: [Float]
    let fraction: Double

    var body: some View {
        Canvas { ctx, size in
            guard values.count > 1 else { return }
            let peak = max(0.05, values.max() ?? 0.05)
            let step = size.width / CGFloat(values.count - 1)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            for (i, v) in values.enumerated() {
                path.addLine(to: CGPoint(x: CGFloat(i) * step, y: size.height * (1 - CGFloat(v / peak))))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            ctx.fill(path, with: .color(.white.opacity(0.08)))
            ctx.clip(to: Path(CGRect(x: 0, y: 0, width: size.width * CGFloat(fraction), height: size.height)))
            ctx.fill(path, with: .color(.white.opacity(0.28)))
        }
        .allowsHitTesting(false)
    }
}

/// Round glassy icon button used across the player.
struct RoundIcon: View {
    let name: String
    let diameter: CGFloat
    var prominent = false
    var active = false
    /// Animate between symbols (play ⇄ pause).
    var morph = false
    var help: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: name)
                .contentTransition(morph ? .symbolEffect(.replace.downUp) : .identity)
                .font(.system(size: diameter * (prominent ? 0.36 : 0.34), weight: .semibold))
                .foregroundStyle(prominent ? Color.black : (active ? Color.white : Color.white.opacity(0.85)))
                .frame(width: diameter, height: diameter)
                .background(
                    Circle().fill(prominent ? AnyShapeStyle(Color.white)
                                            : AnyShapeStyle(Color.black.opacity(active ? 0.25 : 0.35)))
                )
                .overlay(Circle().fill(prominent ? Color.clear : Color.white.opacity(active ? 0.25 : 0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        // No tooltips: they'd linger on screen after the controls fade out.
        .accessibilityLabel(Text(help))
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
