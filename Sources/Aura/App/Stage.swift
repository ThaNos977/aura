import AppKit
import IOKit.ps
import QuartzCore
import SwiftUI

/// Choreographs the "stage": song-change scenes, the slowed-down clock while paused,
/// seek blur, the app-open intro and the per-song energy trace.
/// Used from the main thread only. Values the render loop reads every frame are plain
/// (unpublished) so reading them never triggers a SwiftUI update.
final class StageDirector: ObservableObject {
    enum Direction { case forward, backward }

    /// Changes on every song change, so views can re-key themselves.
    @Published private(set) var sceneID = 0

    private(set) var sceneStart: CFTimeInterval = CACurrentMediaTime()
    private(set) var direction: Direction = .forward
    private(set) var sameAlbum = false
    private(set) var introStart: CFTimeInterval = CACurrentMediaTime()
    private(set) var seekAt: CFTimeInterval = 0
    /// When the current cover image arrived (it loads a moment after the song changes).
    private(set) var artworkAt: CFTimeInterval = 0
    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Normalized mouse position in the player (0...1), for the cover tilt.
    var pointer = CGPoint(x: 0.5, y: 0.5)

    private var pendingDirection: Direction?
    private var pendingAt: CFTimeInterval = 0
    private var lastAlbum = ""

    // MARK: Scene

    func noteCommand(_ d: Direction) {
        pendingDirection = d
        pendingAt = CACurrentMediaTime()
    }

    func noteSeek() { seekAt = CACurrentMediaTime() }

    func trackChanged(album: String) {
        let now = CACurrentMediaTime()
        if let d = pendingDirection, now - pendingAt < 4 { direction = d } else { direction = .forward }
        pendingDirection = nil
        sameAlbum = !album.isEmpty && album == lastAlbum
        lastAlbum = album
        sceneStart = now
        flashedScene = -1
        trace = [Float](repeating: 0, count: Self.traceBins)
        sceneID += 1
    }

    func restartIntro() { introStart = CACurrentMediaTime() }

    func artworkChanged() { artworkAt = CACurrentMediaTime() }

    /// True between a song change and its cover arriving: the old cover is on its way out.
    var waitingForArtwork: Bool { artworkAt < sceneStart }

    /// Seconds since the new cover arrived.
    func artworkElapsed(_ now: CFTimeInterval = CACurrentMediaTime()) -> Double { now - artworkAt }

    /// Seconds since the current song's scene began.
    func elapsed(_ now: CFTimeInterval = CACurrentMediaTime()) -> Double { now - sceneStart }

    /// 0...1 progress through a window of the scene, eased.
    func phase(_ start: Double, _ end: Double, now: CFTimeInterval = CACurrentMediaTime()) -> Double {
        let t = (elapsed(now) - start) / max(0.001, end - start)
        return Self.easeOut(min(1, max(0, t)))
    }

    static func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }

    /// A spring with slight overshoot (≈8%), for the cover landing.
    static func springOut(_ t: Double) -> Double {
        guard t < 1 else { return 1 }
        let x = max(0, t)
        return 1 - exp(-6 * x) * cos(7.5 * x)
    }

    // MARK: Stage clock (slows to 30% while paused)

    var targetSpeed: Double = 1
    private var clockReal = CACurrentMediaTime()
    private var clockValue: Double = 0
    private var clockSpeed: Double = 1

    /// Time that keeps flowing, slower while paused. Every view reads the same clock.
    func stageTime(_ now: CFTimeInterval = CACurrentMediaTime()) -> Double {
        let dt = min(0.25, max(0, now - clockReal))
        clockReal = now
        clockSpeed += (targetSpeed - clockSpeed) * min(1, dt * 2.5)
        clockValue += dt * clockSpeed
        return clockValue
    }

    var speedNow: Double { clockSpeed }

    // MARK: Glow flash on the first beat of a new song

    private var flashedScene = -1
    private var flashAt: CFTimeInterval = 0

    /// 1 right after the first beat that lands ≥0.8 s into a new song, then fades.
    func firstBeatFlash(beatTime: CFTimeInterval, now: CFTimeInterval = CACurrentMediaTime()) -> Double {
        if flashedScene != sceneID, beatTime >= sceneStart + 0.8, beatTime <= sceneStart + 6 {
            flashedScene = sceneID
            flashAt = beatTime
        }
        guard flashedScene == sceneID else { return 0 }
        let since = now - flashAt
        return since < 0 ? 0 : max(0, 1 - since / 0.9)
    }

    // MARK: Energy trace (loudness across the song, drawn above the progress bar)

    static let traceBins = 120
    private(set) var trace = [Float](repeating: 0, count: StageDirector.traceBins)

    func record(progress: Double, level: Float) {
        guard progress >= 0, progress <= 1 else { return }
        let i = min(Self.traceBins - 1, Int(progress * Double(Self.traceBins)))
        trace[i] = max(trace[i] * 0.6, level)
    }
}

/// Is this Mac running on battery?
enum PowerState {
    static var onBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return false }
        return type == kIOPSBatteryPowerValue
    }
}
