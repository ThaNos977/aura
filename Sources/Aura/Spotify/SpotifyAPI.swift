import Foundation

struct PlaybackState: Decodable {
    let is_playing: Bool
    let progress_ms: Int?
    let shuffle_state: Bool?
    let repeat_state: String?
    let device: Device?
    let item: Item?

    struct Device: Decodable {
        let id: String?
        let name: String
        let type: String?
        let volume_percent: Int?
        let supports_volume: Bool?
    }

    /// A track or a podcast episode.
    struct Item: Decodable {
        let id: String?
        let name: String
        let duration_ms: Int
        let artists: [Artist]?
        let album: Album?
        let images: [Image]?   // episodes
        let show: Show?        // episodes
    }

    struct Artist: Decodable { let name: String }
    struct Album: Decodable { let name: String; let images: [Image] }
    struct Show: Decodable { let name: String; let publisher: String? }
    struct Image: Decodable { let url: String; let width: Int?; let height: Int? }
}

enum APIError: LocalizedError {
    case rateLimited(retryAfter: Int)
    case premiumRequired
    case noActiveDevice
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .rateLimited(let s): return "Spotify rate limit hit, retrying in \(s)s."
        case .premiumRequired: return "Playback control needs Spotify Premium."
        case .noActiveDevice: return "No active Spotify device. Start playing something in Spotify first."
        case .http(let code, let body): return "Spotify error \(code): \(body)"
        }
    }
}

/// Thin wrapper over the Spotify Web API player endpoints.
@MainActor
final class SpotifyAPI {
    private let auth: SpotifyAuth
    private let base = "https://api.spotify.com/v1"

    init(auth: SpotifyAuth) { self.auth = auth }

    /// Returns nil when nothing is playing on any device.
    func playback() async throws -> PlaybackState? {
        let (data, status) = try await send("GET", "/me/player?additional_types=track,episode")
        if status == 204 || data.isEmpty { return nil }
        return try JSONDecoder().decode(PlaybackState.self, from: data)
    }

    func play() async throws { try await command("PUT", "/me/player/play") }

    struct DeviceList: Decodable {
        struct Device: Decodable { let id: String?; let name: String; let type: String; let is_active: Bool }
        let devices: [Device]
    }

    func devices() async throws -> [DeviceList.Device] {
        let (data, status) = try await send("GET", "/me/player/devices")
        guard status == 200 else { return [] }
        return (try? JSONDecoder().decode(DeviceList.self, from: data).devices) ?? []
    }

    /// Moves playback to a device and starts playing there.
    func transfer(to deviceID: String) async throws {
        let token = try await auth.validToken()
        var request = URLRequest(url: URL(string: base + "/me/player")!)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["device_ids": [deviceID], "play": true])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }
    struct Queue: Decodable {
        let queue: [PlaybackState.Item]
    }

    /// The next item in the user's queue, if any.
    func upNext() async throws -> PlaybackState.Item? {
        let (data, status) = try await send("GET", "/me/player/queue")
        guard status == 200 else { return nil }
        return (try? JSONDecoder().decode(Queue.self, from: data))?.queue.first
    }

    func pause() async throws { try await command("PUT", "/me/player/pause") }
    func next() async throws { try await command("POST", "/me/player/next") }
    func previous() async throws { try await command("POST", "/me/player/previous") }
    func seek(toMs ms: Int) async throws { try await command("PUT", "/me/player/seek?position_ms=\(max(0, ms))") }
    func setVolume(_ percent: Int) async throws {
        try await command("PUT", "/me/player/volume?volume_percent=\(min(100, max(0, percent)))")
    }
    func setShuffle(_ on: Bool) async throws { try await command("PUT", "/me/player/shuffle?state=\(on)") }
    /// mode: "off", "context" or "track"
    func setRepeat(_ mode: String) async throws { try await command("PUT", "/me/player/repeat?state=\(mode)") }

    // MARK: - Private

    private func command(_ method: String, _ path: String) async throws {
        let (data, status) = try await send(method, path)
        guard (200..<300).contains(status) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            if status == 403 && body.localizedCaseInsensitiveContains("premium") { throw APIError.premiumRequired }
            if status == 404 { throw APIError.noActiveDevice }
            throw APIError.http(status, body)
        }
    }

    private func send(_ method: String, _ path: String, retried: Bool = false) async throws -> (Data, Int) {
        let token = try await auth.validToken()
        var request = URLRequest(url: URL(string: base + path)!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if method != "GET" { request.httpBody = Data() }  // Spotify wants Content-Length on empty PUT/POST

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 401 && !retried {
            auth.invalidateAccessToken()
            return try await send(method, path, retried: true)
        }
        if status == 429 {
            let wait = Int((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 5
            throw APIError.rateLimited(retryAfter: wait)
        }
        return (data, status)
    }
}
