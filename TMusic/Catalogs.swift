import Foundation
import StoreKit

struct StreamSong: Identifiable, Hashable {
    var service = StreamService.apple
    var id: String
    var title: String
    var artist: String
    var album: String
    var disc: Int
    var track: Int
    var duration: Double
    var art: String
}

struct StreamAlbum: Identifiable, Hashable {
    var service = StreamService.apple
    var isPlaylist = false
    var id: String
    var title: String
    var artist: String
    var art: String
    var count: Int
}

enum StreamTarget: Hashable { case song(StreamSong), album(StreamAlbum) }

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

    static func isLink(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return clean.hasPrefix("http://") || clean.hasPrefix("https://") || clean.hasPrefix("music.apple.com")
    }

    static func songs(_ term: String) async throws -> [StreamSong] {
        try await fetch("search", ["media": "music", "entity": "song", "term": term, "country": await country(), "limit": "40"]).compactMap(song)
    }

    static func albums(_ term: String) async throws -> [StreamAlbum] {
        try await fetch("search", ["media": "music", "entity": "album", "term": term, "country": await country(), "limit": "15"]).compactMap(album)
    }

    static func tracks(of album: StreamAlbum) async throws -> [StreamSong] {
        try await fetch("lookup", ["id": album.id, "entity": "song", "country": await country(), "limit": "200"]).compactMap(song)
            .sorted { ($0.disc, $0.track) < ($1.disc, $1.track) }
    }

    static func resolve(_ text: String) async throws -> StreamTarget {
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

    private static func song(_ entry: [String: Any]) -> StreamSong? {
        guard entry["kind"] as? String == "song", entry["isStreamable"] as? Bool != false,
              let id = (entry["trackId"] as? NSNumber)?.stringValue, let title = entry["trackName"] as? String else { return nil }
        return StreamSong(id: id, title: title, artist: entry["artistName"] as? String ?? "",
                         album: entry["collectionName"] as? String ?? "",
                         disc: entry["discNumber"] as? Int ?? 1, track: entry["trackNumber"] as? Int ?? 0,
                         duration: (entry["trackTimeMillis"] as? Double ?? 0) / 1000, art: cover(entry))
    }

    private static func album(_ entry: [String: Any]) -> StreamAlbum? {
        guard entry["wrapperType"] as? String == "collection", let id = (entry["collectionId"] as? NSNumber)?.stringValue,
              let title = entry["collectionName"] as? String else { return nil }
        return StreamAlbum(id: id, title: title, artist: entry["artistName"] as? String ?? "", art: cover(entry),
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

enum SpotifyCatalog {
    static func search(_ term: String) async throws -> (songs: [StreamSong], albums: [StreamAlbum]) {
        var songs: [StreamSong] = [], albums: [StreamAlbum] = []
        // Spotify bir seferde en çok 10 sonuç veriyor.
        for offset in [0, 10] {
            let page = try await Spotify.shared.get("search", ["q": term, "type": "track,album", "limit": "10", "offset": String(offset)])
            songs += rows(page["tracks"]).compactMap { song($0) }
            if offset == 0 { albums = rows(page["albums"]).compactMap { album($0) } }
        }
        var seen = Set<String>()
        return (songs.filter { seen.insert($0.id).inserted }, albums)
    }

    static func playlists() async throws -> [StreamAlbum] {
        rows(try await Spotify.shared.get("me/playlists", ["limit": "50"])).compactMap(playlist)
    }

    static func tracks(of album: StreamAlbum) async throws -> [StreamSong] {
        let path = album.isPlaylist ? "playlists/\(album.id)/items" : "albums/\(album.id)/tracks"
        var found: [StreamSong] = []
        var offset = 0
        while offset < 1000 {
            let page = try await Spotify.shared.get(path, ["limit": "50", "offset": String(offset)])
            let entries = page["items"] as? [Any] ?? []
            for case let entry as [String: Any] in entries {
                if album.isPlaylist {
                    if let track = (entry["item"] ?? entry["track"]) as? [String: Any], let new = song(track) { found.append(new) }
                } else if let new = song(entry, of: album) {
                    found.append(new)
                }
            }
            offset += entries.count
            if entries.isEmpty || page["next"] as? String == nil { break }
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.id).inserted }
    }

    static func isLink(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return clean.hasPrefix("http") && clean.contains("://") || clean.hasPrefix("spotify:") || clean.hasPrefix("open.spotify.com")
    }

    static func resolve(_ text: String) async throws -> StreamTarget {
        var clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.contains("spotify.link/"), let url = URL(string: clean) {
            let (_, response) = try await URLSession.shared.data(from: url)
            clean = response.url?.absoluteString ?? clean
        }
        guard let (kind, id) = parse(clean) else {
            throw RemoteFailure("Bu bir Spotify şarkı, albüm ya da çalma listesi bağlantısı değil.")
        }
        let entry = try await Spotify.shared.get("\(kind)s/\(id)")
        switch kind {
        case "track": if let found = song(entry) { return .song(found) }
        case "album": if let found = album(entry) { return .album(found) }
        default: if let found = playlist(entry) { return .album(found) }
        }
        throw RemoteFailure("Bu bağlantıdaki şarkılar açılamadı.")
    }

    static func parse(_ link: String) -> (kind: String, id: String)? {
        guard link.lowercased().contains("spotify") else { return nil }
        let plain = link.split(separator: "?").first.map(String.init) ?? link
        let parts = plain.split(whereSeparator: { $0 == "/" || $0 == ":" }).map(String.init)
        for (kind, id) in zip(parts, parts.dropFirst()) where ["track", "album", "playlist"].contains(kind) {
            if id.count == 22, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) { return (kind, id) }
        }
        return nil
    }

    private static func rows(_ value: Any?) -> [[String: Any]] {
        ((value as? [String: Any])?["items"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }

    private static func cover(_ entry: [String: Any]?) -> String {
        (entry?["images"] as? [[String: Any]])?.first?["url"] as? String ?? ""
    }

    private static func artists(_ entry: [String: Any]) -> String {
        (entry["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
    }

    static func song(_ entry: [String: Any], of known: StreamAlbum? = nil) -> StreamSong? {
        guard entry["type"] as? String ?? "track" == "track", entry["is_local"] as? Bool != true,
              let id = entry["id"] as? String, let title = entry["name"] as? String else { return nil }
        let own = entry["album"] as? [String: Any]
        return StreamSong(service: .spotify, id: id, title: title, artist: artists(entry), album: known?.title ?? own?["name"] as? String ?? "",
                          disc: entry["disc_number"] as? Int ?? 1, track: entry["track_number"] as? Int ?? 0,
                          duration: (entry["duration_ms"] as? Double ?? 0) / 1000, art: known?.art ?? cover(own))
    }

    static func album(_ entry: [String: Any]) -> StreamAlbum? {
        guard let id = entry["id"] as? String, let title = entry["name"] as? String else { return nil }
        return StreamAlbum(service: .spotify, id: id, title: title, artist: artists(entry), art: cover(entry), count: entry["total_tracks"] as? Int ?? 0)
    }

    static func playlist(_ entry: [String: Any]) -> StreamAlbum? {
        guard let id = entry["id"] as? String, let title = entry["name"] as? String else { return nil }
        let total = (entry["items"] ?? entry["tracks"]) as? [String: Any]
        let owner = (entry["owner"] as? [String: Any])?["display_name"] as? String
        return StreamAlbum(service: .spotify, isPlaylist: true, id: id, title: title, artist: owner ?? "Çalma listesi", art: cover(entry),
                           count: total?["total"] as? Int ?? 0)
    }
}
