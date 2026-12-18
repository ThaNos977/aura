import SwiftUI

/// The main player (big window or full screen): the stage, cover or lyrics, with controls on top.
struct PlayerView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var director: StageDirector

    var body: some View {
        GeometryReader { geo in
            ZStack {
                backdrop
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard nowPlaying.hasPlayback, state.playerMode == .artwork else { return }
                        if settings.playerLayout == .card {
                            withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
                                settings.playerLayout = .fullBleed
                            }
                            if !state.isPlayerFullScreen { state.togglePlayerFullScreen() }
                        } else {
                            state.togglePlayerFullScreen()
                        }
                    }

                if !nowPlaying.hasPlayback {
                    EmptyPlaybackView()
                } else if state.playerMode == .lyrics {
                    LyricsScreen()
                        .clipped()
                        .padding(.top, 30)
                        .padding(.bottom, state.controlsVisible ? 250 : 40)
                        .animation(.easeInOut(duration: 0.5), value: state.controlsVisible)
                        .transition(.opacity.combined(with: .scale(scale: 1.03)))
                } else if settings.playerLayout == .card {
                    CoverCard()
                        .padding(.top, state.controlsVisible ? 20 : 50)
                        .padding(.bottom, state.controlsVisible ? 230 : 70)
                        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: state.controlsVisible)
                        .transition(.opacity)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
                                settings.playerLayout = .fullBleed
                            }
                            if !state.isPlayerFullScreen { state.togglePlayerFullScreen() }
                        }
                }

                if nowPlaying.hasPlayback {
                    SongLanding(lyricsMode: state.playerMode == .lyrics, controlsVisible: state.controlsVisible)
                        .allowsHitTesting(false)
                }

                VStack {
                    Spacer()
                    PlayerControls()
                        .padding(.horizontal, 40)
                        .padding(.bottom, 28)
                        .opacity(state.controlsVisible && nowPlaying.hasPlayback ? 1 : 0)
                        .offset(y: state.controlsVisible ? 0 : 24)
                        // Hidden controls can't be clicked and don't leave tooltips behind.
                        .allowsHitTesting(state.controlsVisible && nowPlaying.hasPlayback)
                }

                if state.showShortcuts {
                    ShortcutSheet()
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .onContinuousHover { phase in
                state.pokeControls()
                if case .active(let p) = phase, geo.size.width > 0, geo.size.height > 0 {
                    director.pointer = CGPoint(x: p.x / geo.size.width, y: p.y / geo.size.height)
                }
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .animation(.spring(response: 0.7, dampingFraction: 0.85), value: state.playerMode)
        .animation(.spring(response: 0.7, dampingFraction: 0.85), value: settings.playerLayout)
        .onAppear { state.pokeControls() }
        .overlay(alignment: .top) {
            if let message = nowPlaying.message {
                Toast(text: message)
                    .padding(.top, 44)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task {
                        try? await Task.sleep(for: .seconds(4))
                        withAnimation { nowPlaying.message = nil }
                    }
            }
        }
    }

    @ViewBuilder
    private var backdrop: some View {
        if state.playerMode == .lyrics {
            switch settings.lyricsBackdrop {
            case .fluid: FluidStage(dim: 0.42)
            case .artwork: MotionArtwork(dim: 0.5, blur: 6).overlay(PauseVeil())
            case .blurred: MotionArtwork(dim: 0.55, blur: 40).overlay(PauseVeil())
            case .black: Color.black
            }
        } else if settings.playerLayout == .card {
            FluidStage(dim: 0.15)
        } else {
            MotionArtwork().overlay(PauseVeil())
        }
    }
}

/// Dims the stage 25% while paused, like a held breath.
struct PauseVeil: View {
    @EnvironmentObject private var nowPlaying: NowPlaying

    var body: some View {
        Color.black
            .opacity(nowPlaying.isPlaying ? 0 : 0.25)
            .animation(.easeInOut(duration: 0.9), value: nowPlaying.isPlaying)
            .allowsHitTesting(false)
    }
}

/// A short message with an icon, for errors and notices.
struct Toast: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
            Text(text).font(.callout.weight(.medium))
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
    }

    private var icon: String {
        let t = text.lowercased()
        if t.contains("premium") { return "crown.fill" }
        if t.contains("device") || t.contains("open the spotify") { return "hifispeaker.and.homepod" }
        if t.contains("rate limit") { return "hourglass" }
        return "exclamationmark.circle.fill"
    }
}

// MARK: - Song landing: the title arrives letter by letter when a song changes

struct SongLanding: View {
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var director: StageDirector

    let lyricsMode: Bool
    let controlsVisible: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
            let e = director.elapsed()
            let end = lyricsMode ? 1.9 : 3.4
            let fadeOut: Double = 1 - StageDirector.easeOut(min(1, max(0, (e - end + 0.5) / 0.5)))
            let visible = e < end && !director.sameAlbum && (lyricsMode || !controlsVisible)
            if visible {
                if lyricsMode {
                    VStack(spacing: 14) {
                        TitleReveal(text: nowPlaying.title, start: 0.55, elapsed: e, size: 64, weight: .heavy)
                        Text(nowPlaying.artist)
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .opacity(StageDirector.easeOut(min(1, max(0, (e - 0.85) / 0.4))))
                            .offset(y: CGFloat(1 - StageDirector.easeOut(min(1, max(0, (e - 0.85) / 0.4)))) * 12)
                    }
                    .padding(.horizontal, 80)
                    .multilineTextAlignment(.center)
                    .opacity(fadeOut)
                    .blur(radius: CGFloat(1 - fadeOut) * 10)
                    .scaleEffect(CGFloat(1 + (1 - fadeOut) * 0.04))
                    .shadow(color: .black.opacity(0.35), radius: 24)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        TitleReveal(text: nowPlaying.title, start: 0.6, elapsed: e, size: 40, weight: .bold)
                        Text(nowPlaying.artist)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                            .opacity(StageDirector.easeOut(min(1, max(0, (e - 0.9) / 0.4))))
                    }
                    .opacity(fadeOut)
                    .shadow(color: .black.opacity(0.5), radius: 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.leading, 64)
                    .padding(.bottom, 70)
                }
            }
        }
    }
}

/// Letters rise in one by one (25 ms apart) from behind a mask.
struct TitleReveal: View {
    let text: String
    let start: Double
    let elapsed: Double
    var size: CGFloat = 26
    var weight: Font.Weight = .bold
    var color: Color = .white

    var body: some View {
        let letters = Array(text)
        // Long titles reveal word by word so the whole thing still lands in under half a second.
        let step = letters.count > 28 ? 0.012 : 0.025
        HStack(spacing: 0) {
            ForEach(Array(letters.enumerated()), id: \.offset) { i, ch in
                let p: Double = StageDirector.easeOut(min(1, max(0, (elapsed - start - Double(i) * step) / 0.35)))
                Text(String(ch))
                    .font(.system(size: size, weight: weight))
                    .foregroundStyle(color)
                    .offset(y: CGFloat(1 - p) * size * 0.7)
                    .opacity(p)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .clipped()
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Cover card: drops in from the skip direction with a soft overshoot

struct CoverCard: View {
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var audio: AudioAnalyzer
    @EnvironmentObject private var director: StageDirector
    @EnvironmentObject private var mood: MoodEngine

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.height * 0.62, geo.size.width * 0.42)
            TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                let now = CACurrentMediaTime()
                let t = director.stageTime(now)
                let snap = audio.snapshot()
                let m = mood.snapshot()
                let beat = CGFloat(snap.beatPulse) * CGFloat(m.punch) * CGFloat(director.speedNow)
                let dir: CGFloat = director.direction == .forward ? 1 : -1
                let reduce = director.reduceMotion

                // Exit: while the new cover loads, the old one shrinks and loses color.
                let leaving: CGFloat = director.waitingForArtwork ? CGFloat(StageDirector.easeOut(min(1, director.elapsed(now) / 0.3))) : 0
                // Landing: spring from the skip side (a short pulse within the same album).
                let a: Double = director.artworkElapsed(now)
                let land: CGFloat = reduce ? 1 : CGFloat(StageDirector.springOut(min(1, a / 0.75)))
                let slide: CGFloat = director.sameAlbum ? 0 : (1 - land) * dir * geo.size.width * 0.45
                let landScale: CGFloat = director.sameAlbum ? 1 + 0.04 * CGFloat(max(0, 1 - a / 0.5)) : 0.82 + 0.18 * land
                let bloom: Double = max(0, 1 - a / 1.2)

                // Tilt toward the mouse, plus a slow ambient sway.
                let px: Double = Double(director.pointer.x - 0.5) * 2
                let py: Double = Double(director.pointer.y - 0.5) * 2
                let tiltY: Double = px * 7 + sin(t * 0.4) * 2.5
                let tiltX: Double = -py * 6 + cos(t * 0.33) * 2
                let scale: CGFloat = (1 - leaving * 0.08) * landScale * (1 + beat * 0.02)

                VStack(spacing: 0) {
                    CoverArt(image: nowPlaying.artwork, glow: nowPlaying.palette.primaryColor, corner: 22,
                             glowStrength: 0.5 + bloom * 0.5)
                        .frame(width: side, height: side)
                    // Soft reflection.
                    if let image = nowPlaying.artwork {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: side, height: side * 0.32, alignment: .bottom)
                            .clipped()
                            .scaleEffect(x: 1, y: -1)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .mask(LinearGradient(colors: [.black.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom))
                            .blur(radius: 2)
                            .padding(.top, 10)
                    }
                }
                .scaleEffect(scale, anchor: .top)
                .saturation(Double(1 - leaving * 0.7))
                .opacity(Double(1 - leaving * 0.4))
                .offset(x: slide)
                .rotation3DEffect(.degrees(reduce ? 0 : tiltY), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                .rotation3DEffect(.degrees(reduce ? 0 : tiltX), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
                .frame(width: geo.size.width, height: geo.size.height)
                .offset(y: side * 0.08)
            }
        }
    }
}

struct CoverArt: View {
    let image: NSImage?
    let glow: Color
    var corner: CGFloat = 18
    var glowStrength: Double = 0.5

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.white.opacity(0.08))
                Image(systemName: "music.note").font(.system(size: 28)).foregroundStyle(.white.opacity(0.4))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).stroke(.white.opacity(0.08)))
        .shadow(color: glow.opacity(glowStrength), radius: 30 + 30 * (glowStrength - 0.5))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 12)
    }
}

struct EmptyPlaybackView: View {
    @EnvironmentObject private var auth: SpotifyAuth
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform").font(.system(size: 54)).foregroundStyle(.white.opacity(0.6))
                .symbolEffect(.variableColor.iterative, options: .repeating)
            Text(auth.isLoggedIn ? "Nothing playing" : "Not connected to Spotify")
                .font(.title.bold())
            Text(auth.isLoggedIn ? "Pick up where you left off, or play something in Spotify." : "Connect your Spotify account to start.")
                .foregroundStyle(.white.opacity(0.6))
            if auth.isLoggedIn {
                Button {
                    nowPlaying.resumeSomewhere()
                } label: {
                    Label("Resume playing", systemImage: "play.fill")
                        .font(.headline)
                        .padding(.horizontal, 22).padding(.vertical, 12)
                        .background(Capsule().fill(.white))
                        .foregroundStyle(.black)
                }
                .buttonStyle(PressableStyle())
                .padding(.top, 8)
            } else {
                Button("Connect Spotify…") { state.showWelcome() }
                    .controlSize(.large)
                    .padding(.top, 8)
            }
        }
    }
}

// MARK: - Keyboard shortcuts (press ?)

struct ShortcutSheet: View {
    @EnvironmentObject private var state: AppState

    private let items: [(String, String)] = [
        ("Space", "Play / pause"),
        ("← →", "Previous / next song"),
        ("J  K", "Back / forward 15 seconds"),
        ("L", "Cover / lyrics"),
        ("F", "Full screen"),
        ("M", "Mini player"),
        ("?", "Show or hide this sheet"),
        ("Esc", "Close sheet, leave full screen"),
        ("⌘ ,", "Settings"),
    ]

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .onTapGesture { withAnimation { state.showShortcuts = false } }
            VStack(alignment: .leading, spacing: 14) {
                Text("Keyboard shortcuts").font(.title2.bold())
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 16) {
                        Text(item.0)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .frame(minWidth: 64)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.12)))
                        Text(item.1).font(.system(size: 15))
                    }
                }
            }
            .padding(30)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.black.opacity(0.4)))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.12)))
        }
    }
}
