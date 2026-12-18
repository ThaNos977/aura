import AppKit
import SwiftUI

/// Transparent, click-through windows that draw the light around the chosen screens' edges.
@MainActor
final class EdgeGlowController {
    private var windows: [NSWindow] = []

    func show(state: AppState) {
        hide()
        for screen in state.settings.glowScreens {
            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let host = NSHostingView(rootView: EdgeGlowView(geometry: EdgeGeometry(screen: screen, mode: state.settings.notchMode))
                .environmentObjects(state))
            host.layer?.backgroundColor = .clear
            panel.contentView = host
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            windows.append(panel)
        }
    }

    func hide() {
        windows.forEach { $0.close() }
        windows.removeAll()
    }
}

/// Where the light runs on one screen: below the menu bar, straight, or hugging the notch.
struct EdgeGeometry {
    var topInset: CGFloat = 0
    var notch: CGRect?   // in view coordinates (top-left origin)

    init(screen: NSScreen, mode: NotchMode) {
        let menuBar = screen.safeAreaInsets.top
        guard menuBar > 0 else { return }  // no notch on this screen
        switch mode {
        case .ignore:
            break
        case .below:
            topInset = menuBar
        case .hug:
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                let x0 = left.maxX - screen.frame.minX
                let x1 = right.minX - screen.frame.minX
                if x1 > x0 { notch = CGRect(x: x0, y: 0, width: x1 - x0, height: menuBar) }
            } else {
                // Fallback centered MacBook notch when auxiliary areas aren't reported.
                let w: CGFloat = 190
                notch = CGRect(x: (screen.frame.width - w) / 2, y: 0, width: w, height: menuBar)
            }
        }
    }
}

/// A rounded screen border with a cut-out that follows the notch.
struct NotchedBorder: Shape {
    var corner: CGFloat = 12
    var notch: CGRect?
    var notchCorner: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = corner
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        if let n = notch {
            let nr = min(notchCorner, n.height / 2)
            p.addLine(to: CGPoint(x: n.minX - nr, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: n.minX, y: rect.minY + nr), control: CGPoint(x: n.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: n.minX, y: n.maxY - nr))
            p.addQuadCurve(to: CGPoint(x: n.minX + nr, y: n.maxY), control: CGPoint(x: n.minX, y: n.maxY))
            p.addLine(to: CGPoint(x: n.maxX - nr, y: n.maxY))
            p.addQuadCurve(to: CGPoint(x: n.maxX, y: n.maxY - nr), control: CGPoint(x: n.maxX, y: n.maxY))
            p.addLine(to: CGPoint(x: n.maxX, y: rect.minY + nr))
            p.addQuadCurve(to: CGPoint(x: n.maxX + nr, y: rect.minY), control: CGPoint(x: n.maxX, y: rect.minY))
        }
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// Remembers strobe timing so flashes never exceed 3 per second.
final class StrobeGate {
    var lastBeatSeen: CFTimeInterval = 0
    var firedAt: CFTimeInterval = 0
}

struct EdgeGlowView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var audio: AudioAnalyzer
    @EnvironmentObject private var mood: MoodEngine
    @EnvironmentObject private var director: StageDirector

    let geometry: EdgeGeometry
    let gate = StrobeGate()

    var body: some View {
        let share = min(0.8, max(0.2, settings.primaryShare))
        let active = nowPlaying.isPlaying || !settings.dimWhenPaused
        let config = settings.lightConfig
        let animation = settings.glowAnimation

        // Rests completely (no redraws) when nothing is playing and dimming is on.
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active || (animation == .still && config.source != .rainbow))) { context in
            let now = CACurrentMediaTime()
            let t = context.date.timeIntervalSinceReferenceDate
            let snap = audio.snapshot()
            let m = mood.snapshot()
            let features = audio.currentFeatures()
            let colors = ColorEngine.light(config, palette: nowPlaying.palette, mood: m, time: t, section: features.sectionCount)
            let c1 = Color(nsColor: colors.0)
            let c2 = Color(nsColor: colors.1)
            let driven = drive(t: t, now: now, s: snap, mood: m)
            let flash = director.firstBeatFlash(beatTime: snap.beatTime, now: now)
            let intensity = min(1, driven.0 + flash * 0.5)
            let width = driven.1 * (1 + flash * 0.5)
            let spinSpeed: Double = animation == .wave ? 95 : (animation == .chase ? 65 : 18)
            let spin = animation == .still ? 0 : (t * spinSpeed * settings.lightSpeed * (config.source == .auto ? m.speed : 1))
            let trace = min(1, max(0, (now - director.introStart) / 1.6))

            // Primary takes `share` of the edge, secondary the rest; the pair slowly travels around.
            let gradient = AngularGradient(
                stops: animation == .wave
                    ? [
                        .init(color: c1, location: 0),
                        .init(color: c2, location: 0.25),
                        .init(color: c1, location: 0.5),
                        .init(color: c2, location: 0.75),
                        .init(color: c1, location: 1),
                    ]
                    : [
                        .init(color: c1, location: 0),
                        .init(color: c1, location: share - 0.12),
                        .init(color: c2, location: share + 0.04),
                        .init(color: c2, location: 0.92),
                        .init(color: c1, location: 1),
                    ],
                center: .center,
                angle: .degrees(spin.truncatingRemainder(dividingBy: 360)))
            let border = NotchedBorder(notch: geometry.notch)
            let introTo = CGFloat(StageDirector.easeOut(trace))

            // Stroke is centred on the edge; keep the inner core crisp so the notch outline pops.
            ZStack {
                if animation == .chase {
                    let head = (t * 0.38 * settings.lightSpeed).truncatingRemainder(dividingBy: 1)
                    let tail: Double = 0.24
                    let oppHead = (head + 0.5).truncatingRemainder(dividingBy: 1)

                    // Subtle base frame around the notch and edges.
                    border.trim(from: 0, to: introTo)
                        .stroke(gradient, style: StrokeStyle(lineWidth: width * 1.3, lineCap: .round, lineJoin: .round))
                        .blur(radius: max(1.2, settings.glowRadius * 0.15))
                        .opacity(intensity * 0.22)

                    // Primary running beam + opposite runner.
                    runningArc(border: border, start: head, length: tail * Double(introTo))
                        .stroke(gradient, style: StrokeStyle(lineWidth: width * 4.4, lineCap: .round, lineJoin: .round))
                        .blur(radius: settings.glowRadius)
                        .opacity(intensity)
                    runningArc(border: border, start: head, length: tail * Double(introTo))
                        .stroke(gradient, style: StrokeStyle(lineWidth: width * 2.1, lineCap: .round, lineJoin: .round))
                        .blur(radius: 1.5)
                        .opacity(min(1, intensity * 1.15))

                    runningArc(border: border, start: oppHead, length: 0.14 * Double(introTo))
                        .stroke(gradient, style: StrokeStyle(lineWidth: width * 3.2, lineCap: .round, lineJoin: .round))
                        .blur(radius: settings.glowRadius * 0.8)
                        .opacity(intensity * 0.75)
                } else {
                    let shape = border.trim(from: 0, to: introTo)
                    shape
                        .stroke(gradient, style: StrokeStyle(lineWidth: width * 4.4, lineCap: .round, lineJoin: .round))
                        .blur(radius: settings.glowRadius)
                        .opacity(intensity * 0.9)
                    shape
                        .stroke(gradient, style: StrokeStyle(lineWidth: width * 1.8, lineCap: .round, lineJoin: .round))
                        .blur(radius: 1.5)
                        .opacity(intensity)
                }
            }
            .compositingGroup()
            .mask(ZoneMask(top: settings.zoneTop, bottom: settings.zoneBottom, left: settings.zoneLeft, right: settings.zoneRight))
            .padding(.top, geometry.topInset)
        }
        .opacity(active ? settings.brightness : settings.brightness * 0.12)
        .animation(.easeInOut(duration: 0.8), value: active)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    /// Draws a trimmed segment of `NotchedBorder`, wrapping cleanly past 1.0.
    private func runningArc(border: NotchedBorder, start: Double, length: Double) -> WrappingTrimShape<NotchedBorder> {
        WrappingTrimShape(base: border, start: start, length: length)
    }

    /// (intensity 0...1, stroke width) for this frame.
    private func drive(t: Double, now: CFTimeInterval, s: AudioAnalyzer.Snapshot, mood m: MoodEngine.Snapshot) -> (Double, Double) {
        let base = settings.thickness
        let react = settings.reactivity * (settings.lightSource == .auto ? 0.4 + 0.6 * m.punch : 1)
        let speed = settings.lightSpeed
        switch settings.glowAnimation {
        case .music, .chase, .wave:
            let intensity = 0.4 + react * (0.35 * Double(s.level) + 0.45 * Double(s.beatPulse))
            let width = base * (0.65 + react * (0.55 * Double(s.bass) + 0.45 * Double(s.beatPulse)))
            return (min(1, intensity), width)
        case .bassPulse:
            let b = pow(Double(s.bass), 1.5)
            return (min(1, 0.2 + react * 0.8 * b), base * (0.45 + react * 1.2 * b))
        case .strobe:
            // Fire on beats, never more than 3 flashes per second.
            if s.beatTime > gate.lastBeatSeen {
                gate.lastBeatSeen = s.beatTime
                if s.beatTime - gate.firedAt >= 1.0 / 3.0 { gate.firedAt = s.beatTime }
            }
            let since = now - gate.firedAt
            return since < 0.09 ? (1, base * 1.3) : (0.06, base * 0.8)
        case .breathe:
            let wave = (sin(t * 0.9 * speed) + 1) / 2
            return (0.55 + 0.4 * wave, base * (0.8 + 0.4 * wave))
        case .still:
            return (0.9, base)
        }
    }
}

/// Trims a shape across the 0/1 seam without breaking continuous running animations.
struct WrappingTrimShape<S: Shape>: Shape {
    let base: S
    let start: Double
    let length: Double

    func path(in rect: CGRect) -> Path {
        let full = base.path(in: rect)
        let s = start.truncatingRemainder(dividingBy: 1)
        let e = s + max(0, min(1, length))
        if e <= 1 {
            return full.trimmedPath(from: CGFloat(s), to: CGFloat(e))
        }
        var p = full.trimmedPath(from: CGFloat(s), to: 1)
        p.addPath(full.trimmedPath(from: 0, to: CGFloat(e - 1)))
        return p
    }
}

/// Shows the light only on the chosen edges.
struct ZoneMask: View {
    let top: Bool
    let bottom: Bool
    let left: Bool
    let right: Bool

    var body: some View {
        GeometryReader { g in
            if top && bottom && left && right {
                Rectangle()
            } else {
                let k = min(g.size.width, g.size.height) * 0.3
                ZStack {
                    if top { Rectangle().frame(height: k).frame(maxHeight: .infinity, alignment: .top) }
                    if bottom { Rectangle().frame(height: k).frame(maxHeight: .infinity, alignment: .bottom) }
                    if left { Rectangle().frame(width: k).frame(maxWidth: .infinity, alignment: .leading) }
                    if right { Rectangle().frame(width: k).frame(maxWidth: .infinity, alignment: .trailing) }
                }
            }
        }
    }
}
