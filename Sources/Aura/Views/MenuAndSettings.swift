import SwiftUI

// MARK: - Menu bar popover

struct MenuContent: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var nowPlaying: NowPlaying
    @EnvironmentObject private var auth: SpotifyAuth
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var audio: AudioAnalyzer
    @EnvironmentObject private var updates: UpdateChecker

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !auth.isLoggedIn {
                Text("Connect Spotify to get started.").font(.headline)
                Button("Set up Spotify…") { state.showWelcome() }
            } else if nowPlaying.hasPlayback {
                HStack(spacing: 12) {
                    CoverArt(image: nowPlaying.artwork, glow: nowPlaying.palette.primaryColor, corner: 8)
                        .frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(nowPlaying.title).font(.headline).lineLimit(1)
                        Text(nowPlaying.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                HStack {
                    Spacer()
                    TransportRow(size: 0.6)
                    Spacer()
                }
                VolumeControl()
            } else {
                HStack {
                    Text("Nothing playing in Spotify").foregroundStyle(.secondary)
                    Spacer()
                    Button("Resume") { nowPlaying.resumeSomewhere() }
                }
            }

            if let message = nowPlaying.message {
                Text(message).font(.caption).foregroundStyle(.orange)
            }
            if case .waitingForSpotify = audio.status, settings.glowAnimation.usesAudio {
                Text("Beat sync starts when the Spotify app is open.").font(.caption).foregroundStyle(.secondary)
            }
            if case .available(let version, let url) = updates.state {
                Button("Aura \(version) is available, download…") { NSWorkspace.shared.open(url) }
                    .font(.caption)
            }

            Divider()

            HStack(spacing: 8) {
                menuButton("Player", "rectangle.inset.filled") { state.showPlayer(mode: .artwork) }
                menuButton("Lyrics", "quote.bubble") { state.showPlayer(mode: .lyrics) }
                menuButton("Mini", "pip") { state.showMiniPlayer() }
                menuButton("Full", "arrow.up.left.and.arrow.down.right") { state.showPlayer(fullScreen: true) }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Toggle("Edge light", isOn: $settings.glowEnabled).toggleStyle(.switch)
                    Spacer()
                    MoodChip()
                }
                LightPreview().frame(height: 16)
                HStack(spacing: 8) {
                    Picker("Colors", selection: $settings.lightSource) {
                        ForEach(LightSource.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    Picker("Motion", selection: $settings.glowAnimation) {
                        ForEach(GlowAnimation.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                }
                HStack(spacing: 8) {
                    Image(systemName: "sun.min").foregroundStyle(.secondary)
                    Slider(value: $settings.brightness, in: 0.1...1)
                    Image(systemName: "sun.max").foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack {
                Button("Settings…") { state.showSettings() }
                Spacer()
                Button("Quit Aura") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 320)
    }

    private func menuButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 15))
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Welcome / Spotify setup

struct WelcomeView: View {
    @EnvironmentObject private var auth: SpotifyAuth

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connect Spotify").font(.largeTitle.bold())
            Text("Aura talks to Spotify through your own free Spotify developer app. One-time setup:")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                step(1, "Open developer.spotify.com/dashboard and sign in.")
                step(2, "Create app → any name, tick “Web API”.")
                step(3, "Add this Redirect URI exactly:")
                HStack {
                    Text(SpotifyAuth.redirectURI).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(SpotifyAuth.redirectURI, forType: .string)
                    }
                }
                .padding(.leading, 26)
                step(4, "Save, then copy the app's Client ID and paste it below.")
            }

            Button("Open Spotify Dashboard") {
                NSWorkspace.shared.open(URL(string: "https://developer.spotify.com/dashboard")!)
            }

            TextField("Client ID", text: $auth.clientID)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

            Button {
                auth.login()
            } label: {
                Text(auth.isLoggedIn ? "Connected ✓" : "Sign in with Spotify").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .disabled(auth.clientID.trimmingCharacters(in: .whitespaces).isEmpty)

            if let error = auth.lastError {
                Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            Spacer()
        }
        .padding(28)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.callout.bold()).frame(width: 18, height: 18)
                .background(Circle().fill(.tint.opacity(0.25)))
            Text(text)
        }
    }
}

