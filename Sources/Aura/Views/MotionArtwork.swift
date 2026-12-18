import SwiftUI

/// Turns any still cover into "motion artwork": the cover fills the space and slowly drifts,
/// zooms and breathes, with a soft light sweep and a gentle pulse on the beat.
/// Works for every album because it animates the image itself, not a pre-made video.
struct MotionArtwork: View {
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var audio: AudioAnalyzer
    @EnvironmentObject private var director: StageDirector

    /// Extra darkening for readability (e.g. behind lyrics).
    var dim: Double = 0
    /// Extra blur, so text on top stays readable on busy or bright covers.
    var blur: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let artwork = nowPlaying.artwork {
                        Layer(image: artwork, size: geo.size, animated: settings.motionArtwork && nowPlaying.isPlaying)
                        .blur(radius: blur)
                        .id(nowPlaying.artwork.map { ObjectIdentifier($0) })
                        .transition(arrival(width: geo.size.width))
                } else {
                    Rectangle().fill(
                        LinearGradient(colors: [nowPlaying.palette.primaryColor.opacity(0.5), .black,
                                                nowPlaying.palette.secondaryColor.opacity(0.4)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                // Subtle readability vignette + bottom fade where the controls sit (kept light so artwork stays vivid).
                RadialGradient(colors: [.clear, .black.opacity(0.28)], center: .center,
                               startRadius: min(geo.size.width, geo.size.height) * 0.45,
                               endRadius: max(geo.size.width, geo.size.height) * 0.9)
                LinearGradient(stops: [.init(color: .clear, location: 0.62),
                                       .init(color: .black.opacity(0.38), location: 0.85),
                                       .init(color: .black.opacity(0.72), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                Color.black.opacity(dim)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .animation(.spring(response: 0.9, dampingFraction: 0.86), value: nowPlaying.artwork.map { ObjectIdentifier($0) })
        }
    }

    /// New covers slide in from the skip direction; the old one shrinks back and fades.
    private func arrival(width: CGFloat) -> AnyTransition {
        guard !director.reduceMotion else { return .opacity }
        let dir: CGFloat = director.direction == .forward ? 1 : -1
        let shift: CGFloat = director.sameAlbum ? 0 : width * 0.08 * dir
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: shift)).combined(with: .scale(scale: 1.06)),
            removal: .opacity.combined(with: .scale(scale: 0.96)))
    }

    private struct Layer: View {
        @EnvironmentObject private var audio: AudioAnalyzer
        let image: NSImage
        let size: CGSize
        let animated: Bool

        var body: some View {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !animated)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                let beat = CGFloat(audio.snapshot().beatPulse)
                let w = size.width, h = size.height

                ZStack {
                    // Ambient layer: same art, huge and soft, so the edges never look cropped.
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: w, height: h)
                        .scaleEffect(1.35 + 0.05 * sin(t * 0.04))
                        .rotationEffect(.degrees(sin(t * 0.02) * 6))
                        .blur(radius: 70)
                        .opacity(0.85)

                    // Mirrored side wings so square covers fill widescreen displays naturally without cropping.
                    let coverSide = min(w, h) * (1.06 + 0.04 * sin(t * 0.06) + beat * 0.012)
                    if w > h * 1.05 {
                        HStack(spacing: 0) {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: coverSide, height: coverSide)
                                .scaleEffect(x: -1, y: 1)
                                .blur(radius: 10)
                                .opacity(0.75)
                            Spacer(minLength: 0)
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: coverSide, height: coverSide)
                                .scaleEffect(x: -1, y: 1)
                                .blur(radius: 10)
                                .opacity(0.75)
                        }
                        .frame(width: w, height: h)
                        .mask(
                            LinearGradient(stops: [
                                .init(color: .black.opacity(0.15), location: 0),
                                .init(color: .black, location: 0.22),
                                .init(color: .black, location: 0.78),
                                .init(color: .black.opacity(0.15), location: 1),
                            ], startPoint: .leading, endPoint: .trailing)
                        )
                    }

                    // Main layer: razor-sharp uncropped cover with gentle drift.
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: w, height: h)
                        .scaleEffect(1.01 + 0.015 * sin(t * 0.06) + beat * 0.008)
                        .offset(x: sin(t * 0.045) * w * 0.008, y: cos(t * 0.05) * h * 0.008)
                        .shadow(color: .black.opacity(0.45), radius: 24)

                    // Slow light sweep across the art.
                    LinearGradient(colors: [.clear, .white.opacity(0.07), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: w * 0.6, height: h * 2)
                        .rotationEffect(.degrees(20))
                        .offset(x: CGFloat((t * 0.03).truncatingRemainder(dividingBy: 1) * 2 - 1) * w * 1.2)
                        .blendMode(.screen)
                }
                .frame(width: w, height: h)
            }
        }
    }
}
