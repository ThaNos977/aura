import AppKit
import Foundation

/// The current Spotify playback state, polled from the Web API and interpolated between polls.
@MainActor
final class NowPlaying: ObservableObject {
    @Published private(set) var trackID: String?
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var album = ""
    @Published private(set) var artwork: NSImage?
    @Published private(set) var palette: Palette = .default
    @Published private(set) var isPlaying = false
    @Published private(set) var durationMs = 0
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode = "off"
    @Published private(set) var volume = 50
    @Published private(set) var supportsVolume = true
    @Published private(set) var deviceName = ""
    /// True when Spotify is playing on a computer (this Mac), so the Mac's own volume applies.
    @Published private(set) var playingOnComputer = true
    @Published private(set) var hasPlayback = false
    @Published private(set) var lyrics: [LyricLine] = []
    @Published private(set) var lyricsStatus: LyricsStatus = .none
    @Published var message: String?
    /// "Title · Artist" of the next song in the queue.
    @Published private(set) var upNext: String?

    /// Hooks for the stage: skip direction and seeks.
    var onCommand: ((StageDirector.Direction) -> Void)?
    var onSeek: (() -> Void)?

    private let api: SpotifyAPI
    private var pollTask: Task<Void, Never>?
    private var progressAnchorMs = 0
    private var progressAnchorDate = Date()
    private var holdPollsUntil = Date.distantPast
    private var artworkURL: String?

    init(api: SpotifyAPI) { self.api = api }

    /// Playback position right now, in milliseconds (smoothly interpolated).
    var progressMs: Int {
        guard isPlaying else { return progressAnchorMs }
        let elapsed = Int(Date().timeIntervalSince(progressAnchorDate) * 1000)
        return min(durationMs, progressAnchorMs + elapsed)
    }

    var progressSeconds: Double { Double(progressMs) / 1000 }

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                var delay: Double = 1.5
                do {
                    try await self?.refresh()
                } catch APIError.rateLimited(let seconds) {
                    delay = Double(seconds)
                } catch AuthError.notLoggedIn {
                    delay = 5
                } catch {
                    delay = 4
                }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    func refresh() async throws {
        let state = try await api.playback()
        // Right after a command, Spotify can still report the old state; skip stale polls briefly.
        guard Date() >= holdPollsUntil else { return }
        apply(state)
    }

    /// When nothing is playing: resume on this Mac's Spotify app (or the first available device).
    func resumeSomewhere() {
        Task {
            do {
                let devices = try await api.devices()
                guard let target = devices.first(where: { $0.type == "Computer" && $0.id != nil })
                        ?? devices.first(where: { $0.id != nil }),
                      let id = target.id else {
                    message = "Open the Spotify app first, then try again."
                    return
                }
                try await api.transfer(to: id)
                try? await Task.sleep(for: .milliseconds(800))
                try? await refresh()
            } catch {
                message = error.localizedDescription
            }
        }
    }

    // MARK: - Controls (optimistic UI, then re-sync)

    func togglePlay() {
        let wasPlaying = isPlaying
        anchor(progressMs)
        isPlaying.toggle()
        run { api in
            if wasPlaying { try await api.pause() } else { try await api.play() }
        }
    }

    func next() {
        onCommand?(.forward)
        run { try await $0.next() }
    }
    func previous() {
        if progressMs > 3000 { seek(toMs: 0) } else {
            onCommand?(.backward)
            run { try await $0.previous() }
        }
    }

    func seek(toMs ms: Int) {
        onSeek?()
        anchor(ms)
        run { try await $0.seek(toMs: ms) }
    }

    /// Jump forward or back, e.g. ±15 seconds.
    func skip(seconds: Int) {
        seek(toMs: min(max(0, progressMs + seconds * 1000), max(0, durationMs - 1000)))
    }

    func setVolume(_ percent: Int) {
        volume = percent
        run(debounceKey: "volume") { try await $0.setVolume(percent) }
    }

    func toggleShuffle() {
        shuffle.toggle()
        let value = shuffle
        run { try await $0.setShuffle(value) }
    }

    func cycleRepeat() {
        repeatMode = ["off": "context", "context": "track", "track": "off"][repeatMode] ?? "off"
        let mode = repeatMode
        run { try await $0.setRepeat(mode) }
    }

    // MARK: - Private

    private var debounceTasks: [String: Task<Void, Never>] = [:]

    private func run(debounceKey: String? = nil, _ action: @escaping (SpotifyAPI) async throws -> Void) {
        holdPollsUntil = Date().addingTimeInterval(1.2)
        let work: () async -> Void = { [weak self] in
            guard let self else { return }
            do {
                try await action(self.api)
                try? await Task.sleep(for: .milliseconds(450))
                self.holdPollsUntil = .distantPast
                try? await self.refresh()
            } catch {
                self.holdPollsUntil = .distantPast
                self.message = error.localizedDescription
                try? await self.refresh()
            }
        }
        if let key = debounceKey {
            debounceTasks[key]?.cancel()
            debounceTasks[key] = Task {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                await work()
                self.debounceTasks[key] = nil
            }
        } else {
            Task { await work() }
        }
    }

    private func anchor(_ ms: Int) {
        progressAnchorMs = ms
        progressAnchorDate = Date()
    }

    private func apply(_ state: PlaybackState?) {
        guard let state, let item = state.item else {
            hasPlayback = false
            isPlaying = false
            return
        }
        hasPlayback = true
        isPlaying = state.is_playing
        shuffle = state.shuffle_state ?? false
        repeatMode = state.repeat_state ?? "off"
        deviceName = state.device?.name ?? ""
        playingOnComputer = (state.device?.type ?? "Computer").caseInsensitiveCompare("Computer") == .orderedSame
        supportsVolume = state.device?.supports_volume ?? true
        if debounceTasks["volume"] == nil, let v = state.device?.volume_percent { volume = v }
        durationMs = item.duration_ms

        // Only re-anchor when the reported position drifts, so animation stays smooth.
        let reported = state.progress_ms ?? 0
        if abs(reported - progressMs) > 400 || !state.is_playing { anchor(reported) }

        let id = item.id ?? "\(item.name)|\(item.duration_ms)"
        guard id != trackID else { return }

        trackID = id
        title = item.name
        artist = item.artists?.map(\.name).joined(separator: ", ") ?? item.show?.name ?? ""
        album = item.album?.name ?? item.show?.name ?? ""

        let images = item.album?.images ?? item.images ?? []
        let best = images.max { ($0.width ?? 0) < ($1.width ?? 0) }
        loadArtwork(best?.url)
        loadLyrics(title: item.name, artist: item.artists?.first?.name ?? artist, album: album,
                    duration: Double(item.duration_ms) / 1000, isEpisode: item.artists == nil)
        loadUpNext()
    }

    private func loadUpNext() {
        let requestedID = trackID
        Task {
            // Spotify updates the queue a moment after the track changes.
            try? await Task.sleep(for: .milliseconds(1200))
            guard let item = try? await api.upNext(), self.trackID == requestedID else {
                if self.trackID == requestedID { self.upNext = nil }
                return
            }
            let who = item.artists?.map(\.name).joined(separator: ", ") ?? item.show?.name ?? ""
            self.upNext = who.isEmpty ? item.name : "\(item.name) · \(who)"
        }
    }

    private func loadArtwork(_ urlString: String?) {
        artworkURL = urlString
        guard let urlString, let url = URL(string: urlString) else {
            artwork = nil
            palette = .default
            return
        }
        Task {
            guard let result = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: result.0),
                  self.artworkURL == urlString else { return }
            let palette = await Task.detached(priority: .userInitiated) { PaletteExtractor.extract(from: image) }.value
            self.artwork = image
            self.palette = palette
        }
    }

    private func loadLyrics(title: String, artist: String, album: String, duration: Double, isEpisode: Bool) {
        lyrics = []
        guard !isEpisode else { lyricsStatus = .notFound; return }
        lyricsStatus = .loading
        let requestedID = trackID
        Task {
            let result = await LyricsService.fetch(title: title, artist: artist, album: album, duration: duration)
            guard self.trackID == requestedID else { return }
            self.lyrics = result.lines
            self.lyricsStatus = result.status
        }
    }
}
