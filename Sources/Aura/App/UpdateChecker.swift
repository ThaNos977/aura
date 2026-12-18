import AppKit
import Foundation

/// Checks the project's GitHub Releases for a newer version.
@MainActor
final class UpdateChecker: ObservableObject {
    /// "owner/repo" of the public GitHub repository.
    static let repository = "ThaNos977/aura"

    enum State: Equatable {
        case idle, checking, upToDate
        case available(version: String, url: URL)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    static var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
    }

    func check(userInitiated: Bool = true) async {
        state = .checking
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Aura/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        struct Release: Decodable { let tag_name: String; let html_url: String }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 {
                state = userInitiated ? .failed("No releases published yet.") : .idle
                return
            }
            guard status == 200 else {
                state = .failed("GitHub answered \(status).")
                return
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if Self.isNewer(latest, than: Self.currentVersion), let url = URL(string: release.html_url) {
                state = .available(version: latest, url: url)
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Daily background check, if the user allows it.
    func startAutomaticChecks(enabled: @escaping () -> Bool) {
        Task {
            while true {
                if enabled() { await check(userInitiated: false) }
                try? await Task.sleep(for: .seconds(60 * 60 * 24))
            }
        }
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
