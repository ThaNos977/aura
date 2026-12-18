import SwiftUI

// MARK: - Mini player

/// Small floating player: moving cover behind, title, transport, expand button.
struct MiniPlayerView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var nowPlaying: NowPlaying

    var body: some View {
        ZStack {
            MotionArtwork(dim: 0.5, blur: 18)
            HStack(spacing: 14) {
                CoverArt(image: nowPlaying.artwork, glow: nowPlaying.palette.primaryColor, corner: 10)
                    .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(nowPlaying.hasPlayback ? nowPlaying.title : "Nothing playing")
                            .font(.headline).lineLimit(1)
                        Text(nowPlaying.artist).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    MiniProgress()
                    HStack(spacing: 10) {
                        RoundIcon(name: "gobackward.15", diameter: 28) { nowPlaying.skip(seconds: -15) }
                        RoundIcon(name: "backward.fill", diameter: 30) { nowPlaying.previous() }
                        RoundIcon(name: nowPlaying.isPlaying ? "pause.fill" : "play.fill", diameter: 36, prominent: true) {
                            nowPlaying.togglePlay()
                        }
                        RoundIcon(name: "forward.fill", diameter: 30) { nowPlaying.next() }
                        RoundIcon(name: "goforward.15", diameter: 28) { nowPlaying.skip(seconds: 15) }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                RoundIcon(name: "arrow.up.left.and.arrow.down.right", diameter: 24, help: "Open big player") {
                    state.closeMiniPlayer()
                    state.showPlayer()
                }
                RoundIcon(name: "xmark", diameter: 24, help: "Close") { state.closeMiniPlayer() }
            }
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .preferredColorScheme(.dark)
    }
}

private struct MiniProgress: View {
    @EnvironmentObject private var nowPlaying: NowPlaying

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let fraction = Double(nowPlaying.progressMs) / Double(max(1, nowPlaying.durationMs))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: geo.size.width * min(1, fraction))
                }
            }
            .frame(height: 3)
        }
    }
}

// MARK: - Away mode

/// Full-screen now-playing shown after a few idle minutes: the living stage, lyrics, track and controls.
/// No clock: the music is the whole screen. Any mouse movement or key press brings you back.
struct AwayView: View {
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ZStack {
            FluidStage(dim: 0.3)

            VStack(spacing: 0) {
                if settings.awayShowsLyrics && nowPlaying.lyricsStatus == .synced {
                    LyricsScreen(sizeScale: 0.9)
                        .padding(.top, 60)
                        .frame(maxHeight: .infinity)
                } else {
                    Spacer()
                    CoverArt(image: nowPlaying.artwork, glow: nowPlaying.palette.primaryColor, corner: 26, glowStrength: 0.8)
                        .frame(width: 340, height: 340)
                    Spacer()
                }

                HStack(alignment: .bottom, spacing: 20) {
                    CoverArt(image: nowPlaying.artwork, glow: nowPlaying.palette.primaryColor, corner: 14)
                        .frame(width: 110, height: 110)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(nowPlaying.title).font(.system(size: 30, weight: .bold)).lineLimit(1)
                        Text(nowPlaying.artist).font(.system(size: 20, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                    Spacer()
                    TransportRow(size: 0.85)
                }
                .padding(.horizontal, 60)
                .padding(.bottom, 56)
            }

            VStack {
                Spacer()
                Text("Move the mouse or press any key to return")
                    .font(.caption).foregroundStyle(.white.opacity(0.45))
                    .padding(.bottom, 18)
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}
