import AppKit
import CryptoKit
import Foundation
import Network
import Security

/// Stores the Spotify refresh token in the macOS Keychain (never in a plain file).
enum Keychain {
    private static let service = "com.deven.aura.spotify"

    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum AuthError: LocalizedError {
    case notLoggedIn
    case missingClientID
    case tokenFailed(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "Not signed in to Spotify."
        case .missingClientID: return "Add your Spotify Client ID first."
        case .tokenFailed(let body): return "Spotify refused the token request: \(body)"
        }
    }
}

/// Spotify sign-in using Authorization Code + PKCE. No client secret is stored in the app.
@MainActor
final class SpotifyAuth: ObservableObject {
    static let port: UInt16 = 8898
    static let redirectURI = "http://127.0.0.1:8898/callback"
    static let scopes = "user-read-playback-state user-modify-playback-state user-read-currently-playing"

    @Published private(set) var isLoggedIn: Bool
    @Published var lastError: String?
    @Published var clientID: String {
        didSet { UserDefaults.standard.set(clientID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "spotifyClientID") }
    }

    var onLogin: (() -> Void)?

    private var accessToken: String?
    private var expiry: Date = .distantPast
    private var verifier = ""
    private var state = ""
    private var server: CallbackServer?
    private var refreshTask: Task<String, Error>?

    init() {
        clientID = UserDefaults.standard.string(forKey: "spotifyClientID") ?? ""
        isLoggedIn = Keychain.get("refresh_token") != nil
    }

    func login() {
        lastError = nil
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { lastError = AuthError.missingClientID.localizedDescription; return }

        verifier = Self.randomString(length: 64)
        state = Self.randomString(length: 24)

        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: id),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: Self.challenge(for: verifier)),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: Self.scopes),
            // Always show Spotify's consent page so you can pick the right account ("Not you?").
            URLQueryItem(name: "show_dialog", value: "true"),
        ]

        server?.stop()
        let server = CallbackServer(port: Self.port) { [weak self] query in
            Task { @MainActor in await self?.handleCallback(query) }
        }
        do {
            try server.start()
        } catch {
            lastError = "Couldn't open the local sign-in port \(Self.port): \(error.localizedDescription)"
            return
        }
        self.server = server
        if let url = components.url { NSWorkspace.shared.open(url) }
    }

    func logout() {
        Keychain.delete("refresh_token")
        accessToken = nil
        expiry = .distantPast
        isLoggedIn = false
    }

    /// Called by the API layer when Spotify answers 401.
    func invalidateAccessToken() {
        accessToken = nil
        expiry = .distantPast
    }

    func validToken() async throws -> String {
        if let token = accessToken, Date() < expiry { return token }
        if let task = refreshTask { return try await task.value }

        let task = Task { @MainActor () throws -> String in
            defer { self.refreshTask = nil }
            guard let refresh = Keychain.get("refresh_token") else {
                self.isLoggedIn = false
                throw AuthError.notLoggedIn
            }
            do {
                try await self.requestToken([
                    "grant_type": "refresh_token",
                    "refresh_token": refresh,
                    "client_id": self.clientID,
                ])
            } catch AuthError.tokenFailed(let body) {
                // A revoked or expired refresh token means the user has to sign in again.
                if body.contains("invalid_grant") { self.logout() }
                throw AuthError.tokenFailed(body)
            }
            guard let token = self.accessToken else { throw AuthError.notLoggedIn }
            return token
        }
        refreshTask = task
        return try await task.value
    }

    // MARK: - Private

    private func handleCallback(_ query: [String: String]) async {
        server?.stop()
        server = nil
        NSApp.activate(ignoringOtherApps: true)

        guard query["state"] == state else {
            lastError = "Sign-in failed: the response didn't match this request. Try again."
            return
        }
        guard let code = query["code"] else {
            lastError = "Sign-in cancelled (\(query["error"] ?? "no code returned"))."
            return
        }
        do {
            try await requestToken([
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": Self.redirectURI,
                "client_id": clientID,
                "code_verifier": verifier,
            ])
            isLoggedIn = true
            onLogin?()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func requestToken(_ form: [String: String]) async throws {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form
            .map { "\($0.key)=\(Self.formEncode($0.value))" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw AuthError.tokenFailed(String(data: data, encoding: .utf8) ?? "unknown error")
        }

        struct TokenResponse: Decodable {
            let access_token: String
            let expires_in: Int
            let refresh_token: String?
        }
        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        accessToken = token.access_token
        expiry = Date().addingTimeInterval(TimeInterval(max(token.expires_in - 60, 30)))
        if let refresh = token.refresh_token { Keychain.set(refresh, for: "refresh_token") }
    }

    private static func randomString(length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in chars.randomElement(using: &generator)! })
    }

    private static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

/// Tiny HTTP listener on 127.0.0.1 that catches Spotify's redirect after sign-in.
final class CallbackServer {
    private var listener: NWListener?
    private let port: UInt16
    private let onQuery: ([String: String]) -> Void

    init(port: UInt16, onQuery: @escaping ([String: String]) -> Void) {
        self.port = port
        self.onQuery = onQuery
    }

    func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        // Only accept connections from this Mac.
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let listener = try NWListener(using: params)

        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                guard let self, let data, let request = String(data: data, encoding: .utf8) else {
                    connection.cancel()
                    return
                }
                let firstLine = request.components(separatedBy: "\r\n").first ?? ""
                let parts = firstLine.split(separator: " ")
                var query: [String: String] = [:]
                if parts.count >= 2,
                   let components = URLComponents(string: "http://127.0.0.1" + parts[1]),
                   components.path == "/callback" {
                    for item in components.queryItems ?? [] { query[item.name] = item.value }
                }

                let body = """
                <html><body style="font-family:-apple-system;background:#0b0b10;color:#eee;text-align:center;padding-top:90px">
                <h2>Aura is connected to Spotify.</h2><p>You can close this tab.</p></body></html>
                """
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                if !query.isEmpty { self.onQuery(query) }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }
}
