import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import SpotifyiOS
import UIKit

/// Spotify hesabı ve Web API istekleri. Client ID'yi kullanıcı kendi geliştirici sayfasından alır.
@MainActor @Observable
final class Spotify: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = Spotify()
    nonisolated static let redirect = "tmusic://spotify"

    struct Problem: LocalizedError {
        let status: Int
        let text: String
        var errorDescription: String? {
            switch status {
            case 401: "Spotify bağlantısı kesildi. + > Spotify’dan ekle bölümünden yeniden bağlan."
            case 403: "Spotify izin vermedi (\(text)). Premium hesabınla bağlandığından ve geliştirici sayfasında hesabının ekli olduğundan emin ol."
            case 404: "Spotify bunu bulamadı. Spotify uygulamasını açıp yeniden dene."
            case 429: "Spotify’a çok sık istek gönderildi. Biraz sonra yeniden dene."
            default: "Spotify yanıt vermedi (hata \(status))."
            }
        }
    }

    private struct Tokens: Codable {
        var access: String
        var refresh: String
        var expires: Date
    }

    private(set) var connected = false
    var clientID = UserDefaults.standard.string(forKey: "spotifyClient") ?? "" {
        didSet { UserDefaults.standard.set(clientID, forKey: "spotifyClient") }
    }
    @ObservationIgnored private var tokens: Tokens? {
        didSet {
            connected = tokens != nil
            Keychain.set(tokens.flatMap { try? JSONEncoder().encode($0) }, for: "spotify")
        }
    }
    @ObservationIgnored private var refreshing: Task<String, Error>?
    @ObservationIgnored private var session: ASWebAuthenticationSession?

    private override init() {
        super.init()
        if let data = Keychain.get("spotify"), let saved = try? JSONDecoder().decode(Tokens.self, from: data) {
            tokens = saved
            connected = true
        }
    }

    // MARK: Bağlanma

    func connect() async throws {
        clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let verifier = Self.random()
        let state = Self.random()
        let challenge = Self.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
        var page = URLComponents(string: "https://accounts.spotify.com/authorize")!
        page.queryItems = [
            "client_id": clientID, "response_type": "code", "redirect_uri": Self.redirect, "state": state,
            "code_challenge_method": "S256", "code_challenge": challenge,
            "scope": "user-modify-playback-state user-read-playback-state playlist-read-private playlist-read-collaborative",
        ].map { URLQueryItem(name: $0.key, value: $0.value) }
        let back: URL = try await withCheckedThrowingContinuation { result in
            let session = ASWebAuthenticationSession(url: page.url!, callbackURLScheme: "tmusic") { @Sendable url, error in
                if let url { result.resume(returning: url) } else { result.resume(throwing: error ?? CancellationError()) }
            }
            session.presentationContextProvider = self
            self.session = session
            session.start()
        }
        session = nil
        let answer = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { answer.first { $0.name == name }?.value }
        guard value("state") == state, let code = value("code") else {
            throw RemoteFailure("Spotify bağlantısı onaylanmadı (\(value("error") ?? "yanıt eksik")).")
        }
        try await exchange(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect, "code_verifier": verifier])
    }

    func disconnect() { tokens = nil }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }

    private func exchange(_ fields: [String: String]) async throws {
        var form = URLComponents()
        form.queryItems = fields.merging(["client_id": clientID]) { a, _ in a }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // Form gövdesinde + boşluk demektir.
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let access = answer["access_token"] as? String else {
            if status == 400, answer["error"] as? String == "invalid_grant" { tokens = nil }
            throw status == 400 ? Problem(status: 401, text: "") : Problem(status: status, text: "")
        }
        let refresh = answer["refresh_token"] as? String ?? tokens?.refresh ?? ""
        tokens = Tokens(access: access, refresh: refresh, expires: Date().addingTimeInterval((answer["expires_in"] as? Double ?? 3600) - 60))
    }

    private func access() async throws -> String {
        guard let tokens else { throw Problem(status: 401, text: "") }
        if tokens.expires > Date() { return tokens.access }
        if let refreshing { return try await refreshing.value }
        // Yenileme anahtarı tek kullanımlık olabilir; aynı anda iki kez yenileme.
        let task = Task {
            try await exchange(["grant_type": "refresh_token", "refresh_token": tokens.refresh])
            return self.tokens?.access ?? ""
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private static func random() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return encode(Data(bytes))
    }

    private static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: Uyandırma

    @ObservationIgnored private var waker: SPTAppRemote?

    /// Uyuyan Spotify'ı şarkıyla açar; Spotify ardından T-Music'e kendisi döner. Spotify yüklü değilse false.
    func wake(playing song: String) async -> Bool {
        let settings = SPTConfiguration(clientID: clientID, redirectURL: URL(string: Self.redirect)!)
        let remote = SPTAppRemote(configuration: settings, logLevel: .none)
        waker = remote
        let answer = Once<Bool>()
        remote.authorizeAndPlayURI("spotify:track:\(song)") { answer.finish($0) }
        return await answer.value()
    }

    /// Spotify'dan dönüş adresi mi? Kumanda Web API ile yapıldığı için içeriği gerekmez.
    nonisolated static func isReturn(_ url: URL) -> Bool { url.scheme?.lowercased() == "tmusic" }

    // MARK: İstekler

    func get(_ path: String, _ query: [String: String] = [:]) async throws -> [String: Any] {
        let data = try await request("GET", path, query, nil)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    func send(_ method: String, _ path: String, _ query: [String: String] = [:], _ body: [String: Any]? = nil) async throws {
        _ = try await request(method, path, query, body)
    }

    private func request(_ method: String, _ path: String, _ query: [String: String], _ body: [String: Any]?) async throws -> Data {
        var parts = URLComponents(string: "https://api.spotify.com/v1/\(path)")!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        request.setValue("Bearer \(try await access())", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let text = (answer?["error"] as? [String: Any])?["message"] as? String ?? String(decoding: data.prefix(120), as: UTF8.self)
            throw Problem(status: status, text: text)
        }
        return data
    }
}

private enum Keychain {
    private static func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.talhagks.tmusic", kSecAttrAccount: name]
    }

    static func get(_ name: String) -> Data? {
        var found: CFTypeRef?
        let full = query(name).merging([kSecReturnData: true]) { a, _ in a }
        return SecItemCopyMatching(full as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    static func set(_ data: Data?, for name: String) {
        SecItemDelete(query(name) as CFDictionary)
        guard let data else { return }
        let full = query(name).merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]) { a, _ in a }
        SecItemAdd(full as CFDictionary, nil)
    }
}
