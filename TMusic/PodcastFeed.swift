import Foundation

struct Show: Codable, Hashable, Identifiable {
    var feed: String
    var title: String
    var author: String
    var art: String
    var id: String { feed }
}

struct Episode: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var url: String
    var type: String
    var date: Date?
    var duration: Double
    var art: String
    /// Yayının verdiği altyazı dosyası.
    var transcript: String?
    var language: String?
    /// Sesli bölümün yanında verilen video (HLS ya da MP4).
    var video: String?

    /// İnmeden izlenebilen video adresi.
    var watchURL: String? { isVideo ? url : video }
    var isVideo: Bool { type.hasPrefix("video") }
    var fileExtension: String {
        let known = ["mp3", "m4a", "aac", "wav", "mp4", "m4v", "mov"]
        let ext = (URL(string: url)?.pathExtension ?? "").lowercased()
        if known.contains(ext) { return ext }
        return isVideo ? "mp4" : type.contains("m4a") || type.contains("mp4") ? "m4a" : "mp3"
    }
}

/// Apple'ın herkese açık podcast dizini ve podcast'lerin kendi RSS yayınları.
enum PodcastService {
    enum Failure: LocalizedError {
        case notFound, noFeed, badFeed, status(Int)
        var errorDescription: String? {
            switch self {
            case .notFound: "Bu bağlantıda podcast bulunamadı."
            case .noFeed: "Bu podcast herkese açık yayın vermiyor, T-Music’e eklenemez."
            case .badFeed: "Podcast’in bölüm listesi okunamadı."
            case .status(let code): "Podcast sunucusu yanıt vermedi (hata \(code))."
            }
        }
    }

    struct Target: Hashable {
        var show: Show
        /// Bağlantı tek bir bölümü gösteriyorsa o bölümün kimliği.
        var episode: String?
    }

    static func isLink(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return clean.hasPrefix("http://") || clean.hasPrefix("https://") || clean.hasPrefix("podcasts.apple.com")
    }

    static func search(_ term: String) async throws -> [Show] {
        try await directory("search", ["media": "podcast", "term": term, "country": "TR", "limit": "30"]).compactMap(show)
    }

    static func resolve(_ text: String) async throws -> Target {
        var clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.contains("://") { clean = "https://" + clean }
        guard let url = URL(string: clean), let host = url.host()?.lowercased() else { throw Failure.notFound }
        guard host == "podcasts.apple.com" || host == "itunes.apple.com" else {
            // Doğrudan RSS adresi olabilir.
            let feed = secure(clean)
            return Target(show: try await load(Show(feed: feed, title: "", author: "", art: "")).show)
        }
        guard let last = url.pathComponents.last(where: { $0.hasPrefix("id") && Int($0.dropFirst(2)) != nil }) else { throw Failure.notFound }
        let id = String(last.dropFirst(2))
        let country = url.pathComponents.dropFirst().first.flatMap { $0.count == 2 ? $0 : nil } ?? "tr"
        let track = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "i" }?.value

        var query = ["id": id, "country": country]
        if track != nil {
            query["entity"] = "podcastEpisode"
            query["limit"] = "200"
        }
        let results = try await directory("lookup", query)
        guard let main = results.first(where: { $0["kind"] as? String == "podcast" }) else { throw Failure.notFound }
        guard let found = show(main) else { throw Failure.noFeed }
        let shared = results.first { ($0["trackId"] as? NSNumber)?.stringValue == track && $0["kind"] as? String == "podcast-episode" }
        return Target(show: found, episode: shared?["episodeGuid"] as? String)
    }

    static func load(_ show: Show) async throws -> (show: Show, episodes: [Episode]) {
        guard let url = URL(string: secure(show.feed)) else { throw Failure.badFeed }
        let (data, response) = try await URLSession.shared.data(from: url)
        try check(response)
        return try await Task.detached { try FeedParser().parse(data, for: show) }.value
    }

    /// iOS şifresiz http bağlantısına izin vermiyor.
    static func secure(_ address: String) -> String {
        address.lowercased().hasPrefix("http://") ? "https://" + address.dropFirst(7) : address
    }

    private static func show(_ entry: [String: Any]) -> Show? {
        guard let feed = entry["feedUrl"] as? String, let title = entry["collectionName"] as? String else { return nil }
        return Show(feed: feed, title: title, author: entry["artistName"] as? String ?? "", art: entry["artworkUrl600"] as? String ?? "")
    }

    private static func directory(_ path: String, _ query: [String: String]) async throws -> [[String: Any]] {
        var parts = URLComponents(string: "https://itunes.apple.com/\(path)")!
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        let (data, response) = try await URLSession.shared.data(from: parts.url!)
        try check(response)
        let page = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return page?["results"] as? [[String: Any]] ?? []
    }

    private static func check(_ response: URLResponse) throws {
        if let code = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(code) { throw Failure.status(code) }
    }
}

private final class FeedParser: NSObject, XMLParserDelegate {
    private var show = Show(feed: "", title: "", author: "", art: "")
    private var episodes: [Episode] = []
    private var path: [String] = []
    private var text = ""
    private var item: [String: String]?
    private var sawChannel = false
    private var language: String?
    /// Okunan ek kaynağın sırası; 0 ise video değil.
    private var extraRank = 0

    private let formats: [DateFormatter] = ["EEE, d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss zzz", "d MMM yyyy HH:mm:ss Z"].map {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = $0
        return formatter
    }

    func parse(_ data: Data, for known: Show) throws -> (show: Show, episodes: [Episode]) {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        // Yayının sonundaki küçük bir hata okunan bölümleri çöpe atmasın.
        guard sawChannel, !episodes.isEmpty || parser.parserError == nil else { throw PodcastService.Failure.badFeed }
        show.feed = known.feed
        if !known.title.isEmpty { show.title = known.title }
        if !known.author.isEmpty { show.author = known.author }
        if !known.art.isEmpty { show.art = known.art }
        return (show, episodes)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        path.append(name)
        text = ""
        switch name {
        case "channel": sawChannel = true
        case "item": item = [:]
        case "enclosure":
            item?["url"] = attributes["url"]
            item?["type"] = attributes["type"]
        case "podcast:alternateEnclosure":
            let type = (attributes["type"] ?? "").lowercased()
            let height = Int(attributes["height"] ?? "") ?? 0
            // HLS bağlantı hızına göre kaliteyi kendisi seçer, bu yüzden önce o.
            extraRank = type.hasPrefix("application/") && type.contains("mpegurl") ? 10_000
                : type.hasPrefix("video") ? 1 + (height <= 1080 ? height : 0) : 0
        case "podcast:source":
            if extraRank > Int(item?["videoRank"] ?? "0") ?? 0, let address = attributes["uri"], address.lowercased().hasPrefix("http") {
                item?["videoRank"] = String(extraRank)
                item?["video"] = address
            }
        case "podcast:transcript":
            let type = (attributes["type"] ?? "").lowercased()
            // En kolay okunan biçimi seç; düz HTML'de zaman bilgisi yok.
            let rank = type.contains("vtt") ? 3 : type.contains("srt") || type.contains("subrip") ? 2 : type.contains("json") ? 1 : 0
            if rank > Int(item?["rank"] ?? "0") ?? 0, let url = attributes["url"] {
                item?["rank"] = String(rank)
                item?["transcript"] = url
            }
        case "itunes:image":
            if item != nil { item?["art"] = attributes["href"] } else if show.art.isEmpty { show.art = attributes["href"] ?? "" }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        path.removeLast()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        if name == "podcast:alternateEnclosure" { extraRank = 0 }
        if name == "item" {
            finishItem()
        } else if path.last == "item" {
            if ["title", "guid", "pubDate", "itunes:duration"].contains(name) { item?[name] = value }
        } else if path.last == "channel" {
            if name == "title" { show.title = value }
            if name == "language", !value.isEmpty { language = value }
            if name == "itunes:author" { show.author = value }
        }
    }

    private func finishItem() {
        defer { item = nil }
        guard let item, let url = item["url"], !url.isEmpty else { return }
        let type = item["type"] ?? ""
        guard type.isEmpty || type.hasPrefix("audio") || type.hasPrefix("video") else { return }
        let stamp = item["pubDate"] ?? ""
        let guid = item["guid"] ?? ""
        episodes.append(Episode(
            id: guid.isEmpty ? url : guid,
            title: item["title"] ?? "Bölüm", url: url, type: type,
            date: formats.lazy.compactMap { $0.date(from: stamp) }.first,
            duration: Self.seconds(item["itunes:duration"] ?? ""), art: item["art"] ?? "",
            transcript: item["transcript"], language: language, video: item["video"]))
    }

    private static func seconds(_ text: String) -> Double {
        text.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
    }
}
