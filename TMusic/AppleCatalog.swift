import Foundation
import StoreKit

struct AppleSong: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var disc: Int
    var track: Int
    var duration: Double
    var art: String
}

struct AppleAlbum: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var art: String
    var count: Int
}

/// Apple'ın herkese açık müzik dizini. Yalnızca Apple Music'te çalınabilen şarkıları döndürür.
enum AppleCatalog {
    enum Failure: LocalizedError {
        case notFound, playlist, busy, status(Int)
        var errorDescription: String? {
            switch self {
            case .notFound: "Bu bağlantıda Apple Music’te çalınabilen bir şarkı ya da albüm bulunamadı."
            case .playlist: "Çalma listesi bağlantıları desteklenmiyor. Şarkı ya da albüm bağlantısı yapıştır."
            case .busy: "Çok sık arama yapıldı. Bir dakika sonra yeniden dene."
            case .status(let code): "Apple’ın dizini yanıt vermedi (hata \(code))."
            }
        }
    }

    enum Target: Hashable { case song(AppleSong), album(AppleAlbum) }

    static func isLink(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return clean.hasPrefix("http://") || clean.hasPrefix("https://") || clean.hasPrefix("music.apple.com")
    }

    static func songs(_ term: String) async throws -> [AppleSong] {
        try await fetch("search", ["media": "music", "entity": "song", "term": term, "country": await country(), "limit": "40"]).compactMap(song)
    }

    static func albums(_ term: String) async throws -> [AppleAlbum] {
        try await fetch("search", ["media": "music", "entity": "album", "term": term, "country": await country(), "limit": "15"]).compactMap(album)
    }

    static func tracks(of album: AppleAlbum) async throws -> [AppleSong] {
        try await fetch("lookup", ["id": album.id, "entity": "song", "country": await country(), "limit": "200"]).compactMap(song)
            .sorted { ($0.disc, $0.track) < ($1.disc, $1.track) }
    }

    static func resolve(_ text: String) async throws -> Target {
        var clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.contains("://") { clean = "https://" + clean }
        guard let url = URL(string: clean), let host = url.host()?.lowercased(),
              host.hasSuffix("music.apple.com") || host == "itunes.apple.com" else { throw Failure.notFound }
        let parts = url.pathComponents
        if parts.contains("playlist") { throw Failure.playlist }
        let single = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "i" }?.value
        let last = parts.last.map { $0.hasPrefix("id") ? String($0.dropFirst(2)) : $0 } ?? ""
        guard let id = single ?? (Int(last) != nil ? last : nil) else { throw Failure.notFound }
        let place = parts.dropFirst().first.flatMap { $0.count == 2 ? $0 : nil }
        let store = if let place { place } else { await country() }
        let results = try await fetch("lookup", ["id": id, "country": store])
        if let found = results.lazy.compactMap(album).first { return .album(found) }
        if let found = results.lazy.compactMap(song).first { return .song(found) }
        throw Failure.notFound
    }

    /// Kullanıcının Apple hesabının ülkesi; öğrenilemezse Türkiye.
    @MainActor private static var savedCountry: String?
    @MainActor static func country() async -> String {
        if let savedCountry { return savedCountry }
        guard SKCloudServiceController.authorizationStatus() == .authorized else { return "tr" }
        let code: String? = await withCheckedContinuation { result in
            SKCloudServiceController().requestStorefrontCountryCode { @Sendable code, _ in result.resume(returning: code) }
        }
        if let code { savedCountry = code }
        return code ?? "tr"
    }

    private static func cover(_ entry: [String: Any]) -> String {
        (entry["artworkUrl100"] as? String ?? "").replacingOccurrences(of: "100x100", with: "900x900")
    }

    private static func song(_ entry: [String: Any]) -> AppleSong? {
        guard entry["kind"] as? String == "song", entry["isStreamable"] as? Bool != false,
              let id = (entry["trackId"] as? NSNumber)?.stringValue, let title = entry["trackName"] as? String else { return nil }
        return AppleSong(id: id, title: title, artist: entry["artistName"] as? String ?? "",
                         album: entry["collectionName"] as? String ?? "",
                         disc: entry["discNumber"] as? Int ?? 1, track: entry["trackNumber"] as? Int ?? 0,
                         duration: (entry["trackTimeMillis"] as? Double ?? 0) / 1000, art: cover(entry))
    }

    private static func album(_ entry: [String: Any]) -> AppleAlbum? {
        guard entry["wrapperType"] as? String == "collection", let id = (entry["collectionId"] as? NSNumber)?.stringValue,
              let title = entry["collectionName"] as? String else { return nil }
        return AppleAlbum(id: id, title: title, artist: entry["artistName"] as? String ?? "", art: cover(entry),
                          count: entry["trackCount"] as? Int ?? 0)
    }

    private static func fetch(_ path: String, _ query: [String: String]) async throws -> [[String: Any]] {
        var parts = URLComponents(string: "https://itunes.apple.com/\(path)")!
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        let (data, response) = try await URLSession.shared.data(from: parts.url!)
        if let code = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(code) {
            throw code == 403 || code == 429 ? Failure.busy : Failure.status(code)
        }
        let page = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return page?["results"] as? [[String: Any]] ?? []
    }
}
