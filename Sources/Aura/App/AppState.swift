import AppKit
import Combine
import IOKit.pwr_mgt
import SwiftUI

enum PlayerMode: String {
    case artwork, lyrics
}

/// Owns every long-lived object and all of Aura's windows.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    let settings = AppSettings()
    let auth: SpotifyAuth
    let api: SpotifyAPI
    let nowPlaying: NowPlaying
    let audio = AudioAnalyzer()
    let systemVolume = SystemVolume()
    let updates = UpdateChecker()
    let mood = MoodEngine()
    let director = StageDirector()

    @Published var playerMode: PlayerMode = .artwork
    @Published private(set) var isPlayerFullScreen = false

    // View state kept here instead of SwiftUI @State (which needs Xcode's macro plugin).
    @Published var controlsVisible = true
    @Published var scrubbing: Double?
    @Published var lyricIndex = -1
    @Published var showShortcuts = false
    @Published var showLightPanel = false

    private let glow = EdgeGlowController()
    private var playerWindow: NSWindow?
    private var miniWindow: NSPanel?
    private var awayWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private var monitors: [Any] = []
    private var awayMonitors: [Any] = []
    private var awayShownAt = Date.distantPast
    private var sleepAssertion: IOPMAssertionID = 0
    private var hideControlsTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    private init() {
        auth = SpotifyAuth()
        api = SpotifyAPI(auth: auth)
        nowPlaying = NowPlaying(api: api)
    }

    func launch() {
        auth.onLogin = { [weak self] in
            self?.nowPlaying.start()
            self?.welcomeWindow?.close()
        }
        if auth.isLoggedIn {
            nowPlaying.start()
        } else {
            showWelcome()
        }

        // Edge glow follows its toggle, chosen displays and screen changes.
        settings.$glowEnabled
            .combineLatest(settings.$selectedDisplays, settings.$notchMode)
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled, _, _ in self?.updateGlow(enabled: enabled) }
            .store(in: &cancellables)
        settings.$glowAnimation
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateAudio() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.updateGlow(enabled: self?.settings.glowEnabled ?? false) }
            .store(in: &cancellables)

        // Keep the display awake while music plays (if enabled) or a player is up.
        nowPlaying.$isPlaying
            .combineLatest(settings.$keepAwakeWhilePlaying)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in self?.updateSleepAssertion() }
            .store(in: &cancellables)

        // Stage: song changes, skip direction, seeks, pause "breath".
        nowPlaying.onCommand = { [weak self] d in self?.director.noteCommand(d) }
        nowPlaying.onSeek = { [weak self] in self?.director.noteSeek() }
        nowPlaying.$trackID
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.director.trackChanged(album: self.nowPlaying.album)
                self.audio.resetSong()
            }
            .store(in: &cancellables)
        nowPlaying.$artwork
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.director.artworkChanged() }
            .store(in: &cancellables)
        nowPlaying.$isPlaying
            .sink { [weak self] playing in self?.director.targetSpeed = playing ? 1 : 0.3 }
            .store(in: &cancellables)
        settings.$lightSource
            .combineLatest(settings.$moodMix.map { $0 > 0.01 }.removeDuplicates())
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in self?.updateAudio() }
            .store(in: &cancellables)
        startMoodLoop()

        startAwayWatcher()
        updates.startAutomaticChecks { [weak self] in self?.settings.autoCheckUpdates ?? false }
    }

    // MARK: - Edge glow & audio

    private func updateGlow(enabled: Bool) {
        if enabled { glow.show(state: self) } else { glow.hide() }
        updateAudio()
    }

    /// Twice a second: update the mood from the audio features and record the energy trace.
    private func startMoodLoop() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                self.mood.tick(features: self.audio.currentFeatures(),
                               paletteWarmth: MoodEngine.warmth(of: self.nowPlaying.palette),
                               override: self.settings.moodChoice)
                if self.nowPlaying.isPlaying, self.nowPlaying.durationMs > 0 {
                    self.director.record(progress: Double(self.nowPlaying.progressMs) / Double(self.nowPlaying.durationMs),
                                         level: self.audio.snapshot().level)
                }
            }
        }
    }

    /// The Spotify-only audio tap runs only while something visible uses the beat or the mood.
    func updateAudio() {
        let glowNeeds = settings.glowAnimation.usesAudio || (settings.lightSource == .auto && settings.moodMix > 0.01)
        let needed = (settings.glowEnabled && glowNeeds)
            || playerWindow != nil || miniWindow != nil || awayWindow != nil
        Task {
            if needed { await audio.start() } else { await audio.stop() }
        }
    }

    // MARK: - Big / full-screen player

    func showPlayer(mode: PlayerMode? = nil, fullScreen: Bool = false) {
        if let mode { playerMode = mode }
        if let window = playerWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if fullScreen && !isPlayerFullScreen { window.toggleFullScreen(nil) }
            return
        }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let size = NSSize(width: min(1180, screen.visibleFrame.width * 0.8),
                          height: min(780, screen.visibleFrame.height * 0.85))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Aura"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.acceptsMouseMovedEvents = true
        window.backgroundColor = .black
        window.minSize = NSSize(width: 760, height: 520)
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("AuraPlayer")
        window.contentView = NSHostingView(rootView: PlayerView().environmentObjects(self))
        if !window.setFrameUsingName("AuraPlayer") { window.center() }
        playerWindow = window

        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.playerClosed() }
        }
        center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isPlayerFullScreen = true }
        }
        center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.isPlayerFullScreen = false }
        }

        installKeyMonitor()
        director.restartIntro()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if fullScreen { window.toggleFullScreen(nil) }
        updateSleepAssertion()
        updateAudio()
    }

    func togglePlayerFullScreen() {
        if playerWindow == nil { showPlayer(fullScreen: true) } else { playerWindow?.toggleFullScreen(nil) }
    }

    func closePlayer() {
        if isPlayerFullScreen { playerWindow?.toggleFullScreen(nil) }
        playerWindow?.close()
    }

    private func playerClosed() {
        playerWindow = nil
        isPlayerFullScreen = false
        removeKeyMonitor()
        updateSleepAssertion()
        updateAudio()
    }

    /// Controls fade out after 2.5 seconds without mouse movement; the cursor hides with them.
    func pokeControls() {
        if !controlsVisible {
            withAnimation(.easeOut(duration: 0.25)) { controlsVisible = true }
        }
        NSCursor.unhide()
        hideControlsTask?.cancel()
        hideControlsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled, let self else { return }
            // Keep the controls while the light popover or the shortcut sheet is open.
            if self.showLightPanel || self.showShortcuts { self.pokeControls(); return }
            withAnimation(.easeInOut(duration: 0.6)) { self.controlsVisible = false }
            if self.isPlayerFullScreen { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }

    private func installKeyMonitor() {
        guard monitors.isEmpty else { return }
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.playerWindow else { return event }
            return self.handlePlayerKey(event) ? nil : event
        }
        if let monitor { monitors.append(monitor) }
        // Mouse movement anywhere in the player brings the controls back (SwiftUI hover is unreliable in full screen).
        let mouse = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .scrollWheel]) { [weak self] event in
            if let self, event.window === self.playerWindow { self.pokeControls() }
            return event
        }
        if let mouse { monitors.append(mouse) }
    }

    private func removeKeyMonitor() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    /// Space play/pause · ←/→ previous/next · J/K ∓15s · L lyrics · F full screen · M mini · ? shortcuts · Esc.
    private func handlePlayerKey(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) { return false }
        if event.characters == "?" || (event.keyCode == 44 && event.modifierFlags.contains(.shift)) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showShortcuts.toggle() }
            return true
        }
        switch event.keyCode {
        case 53:
            if showLightPanel {
                showLightPanel = false
            } else if showShortcuts {
                withAnimation(.easeOut(duration: 0.2)) { showShortcuts = false }
            } else if isPlayerFullScreen { playerWindow?.toggleFullScreen(nil) } else { closePlayer() }
            return true
        case 49: nowPlaying.togglePlay(); return true
        case 123: nowPlaying.previous(); return true
        case 124: nowPlaying.next(); return true
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "l":
            withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
                playerMode = playerMode == .lyrics ? .artwork : .lyrics
            }
            return true
        case "f": togglePlayerFullScreen(); return true
        case "m": showMiniPlayer(); return true
        case "j": nowPlaying.skip(seconds: -15); return true
        case "k": nowPlaying.skip(seconds: 15); return true
        default: return false
        }
    }

    // MARK: - Mini player

    func showMiniPlayer() {
        if let miniWindow {
            miniWindow.orderFrontRegardless()
            return
        }
        let size = NSSize(width: 410, height: 140)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: false)
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = settings.miniPlayerOnTop ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: MiniPlayerView().environmentObjects(self))
        panel.setFrameAutosaveName("AuraMini2")
        let restored = panel.setFrameUsingName("AuraMini2")
        // Never let it sit under the Dock or off screen.
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.setContentSize(size)
            if !restored || !visible.contains(panel.frame) {
                panel.setFrameOrigin(NSPoint(x: visible.maxX - size.width - 24, y: visible.minY + 24))
            }
        }
        panel.orderFrontRegardless()
        miniWindow = panel
        if isPlayerFullScreen { closePlayer() }
        updateAudio()
    }

    func closeMiniPlayer() {
        miniWindow?.close()
        miniWindow = nil
        updateAudio()
    }

    // MARK: - Away mode

    private func startAwayWatcher() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.checkAway()
            }
        }
    }

    private func checkAway() {
        guard settings.awayModeEnabled, awayWindow == nil, nowPlaying.isPlaying, !isPlayerFullScreen else { return }
        let anyInput = CGEventType(rawValue: ~UInt32(0))!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        if idle >= settings.awayAfterMinutes * 60 { showAway() }
    }

    func showAway() {
        guard awayWindow == nil, let screen = NSScreen.main else { return }
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .statusBar
        window.backgroundColor = .black
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        window.contentView = NSHostingView(rootView: AwayView().environmentObjects(self))
        window.setFrame(screen.frame, display: true)
        window.alphaValue = 0
        window.orderFrontRegardless()
        window.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 1.2
            window.animator().alphaValue = 1
        }
        awayWindow = window
        awayShownAt = Date()
        NSCursor.setHiddenUntilMouseMoves(true)

        // Any input (after a short grace period) dismisses it.
        let events: NSEvent.EventTypeMask = [.mouseMoved, .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            guard let self else { return event }
            if Date().timeIntervalSince(self.awayShownAt) > 1.0 { self.dismissAway() }
            return event
        }) { awayMonitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            Task { @MainActor in
                guard let self, Date().timeIntervalSince(self.awayShownAt) > 1.0 else { return }
                self.dismissAway()
            }
        }) { awayMonitors.append(global) }

        updateSleepAssertion()
        updateAudio()
    }

    func dismissAway() {
        guard let window = awayWindow else { return }
        awayMonitors.forEach { NSEvent.removeMonitor($0) }
        awayMonitors.removeAll()
        awayWindow = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.35
            window.animator().alphaValue = 0
        }, completionHandler: {
            window.close()
        })
        updateSleepAssertion()
        updateAudio()
    }

    // MARK: - Settings & welcome

    func showSettings() {
        settingsWindow = present(settingsWindow, title: "Aura Settings", size: NSSize(width: 640, height: 720)) {
            AnyView(SettingsView().environmentObjects(self))
        }
    }

    func showWelcome() {
        welcomeWindow = present(welcomeWindow, title: "Welcome to Aura", size: NSSize(width: 520, height: 560)) {
            AnyView(WelcomeView().environmentObjects(self))
        }
    }

    private func present(_ existing: NSWindow?, title: String, size: NSSize, content: () -> AnyView) -> NSWindow {
        if let existing {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return existing
        }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content())
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    // MARK: - Display sleep

    private func updateSleepAssertion() {
        let wanted = playerWindow != nil || awayWindow != nil
            || (settings.keepAwakeWhilePlaying && nowPlaying.isPlaying)
        if wanted, sleepAssertion == 0 {
            IOPMAssertionCreateWithName(
                kIOPMAssertionTypeNoDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Aura is showing your music" as CFString,
                &sleepAssertion)
        } else if !wanted, sleepAssertion != 0 {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertion = 0
        }
    }
}

extension View {
    @MainActor
    func environmentObjects(_ state: AppState) -> some View {
        self
            .environmentObject(state)
            .environmentObject(state.settings)
            .environmentObject(state.auth)
            .environmentObject(state.nowPlaying)
            .environmentObject(state.audio)
            .environmentObject(state.systemVolume)
            .environmentObject(state.updates)
            .environmentObject(state.mood)
            .environmentObject(state.director)
    }
}
