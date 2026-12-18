import AppKit
import SwiftUI

@main
struct AuraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObjects(AppState.shared)
        } label: {
            Image(systemName: "sparkles")
        }
        .menuBarExtraStyle(.window)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { AppState.shared.showSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .windowArrangement) {
                Button("Player") { AppState.shared.showPlayer() }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Mini Player") { AppState.shared.showMiniPlayer() }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Lyrics") { AppState.shared.showPlayer(mode: .lyrics) }
                    .keyboardShortcut("3", modifiers: .command)
                Button("Away Mode") { AppState.shared.showAway() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppState.shared.settings.applyDockPolicy()
            AppState.shared.launch()
        }
    }

    /// Clicking the Dock icon opens the player (or setup, if Spotify isn't connected yet).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            if AppState.shared.auth.isLoggedIn {
                AppState.shared.showPlayer()
            } else {
                AppState.shared.showWelcome()
            }
        }
        return true
    }

    /// Closing the player or settings keeps Aura running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
