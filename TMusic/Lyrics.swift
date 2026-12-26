import AVFoundation
import Foundation

/// Şarkı sözleri: önce dosyanın içindeki, yoksa herkese açık LRCLIB arşivindeki.
enum Lyrics {
    /// Sözler varsa döner. Zamanı bilinmeyen satırların başlangıcı -1'dir.
    static func find(title: String, artist: String, album: String, duration: Double, file: URL?) async throws -> [Cue] {
        if let file, let text = try? await AVURLAsset(url: file).load(.lyrics), !text.isEmpty {
            let cues = parse(text)
            if !cues.isEmpty { return cues }
        }
        let name = clean(title)
        // Birden çok sanatçı varsa arşivde çoğunlukla ilki yazılıdır.
        let singer = artist.components(separatedBy: ", ").first ?? artist
        var fallback: [Cue] = []
        for query in [["track_name": name, "artist_name": singer], ["q": "\(singer) \(name)"]] {
            let songs = try await search(query)
            let close = songs.filter { duration <= 0 || abs(($0["duration"] as? Double ?? 0) - duration) < 4 }
            // Yakın uzunluktaki kayıtta zamanlar tutar; değilse yalnızca düz metni kullan.
            if let synced = close.lazy.compactMap({ $0["syncedLyrics"] as? String }).map(parse).first(where: { !$0.isEmpty }) { return synced }
            if fallback.isEmpty, query["track_name"] != nil || !close.isEmpty {
                let pool = close.isEmpty ? songs : close
                fallback = pool.lazy.compactMap { $0["plainLyrics"] as? String }.map(plain).first { !$0.isEmpty } ?? []
            }
        }
        return fallback
    }

    private static func search(_ query: [String: String]) async throws -> [[String: Any]] {
        var parts = URLComponents(string: "https://lrclib.net/api/search")!
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: parts.url!)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw RemoteFailure("Söz arşivi yanıt vermedi (hata \(status)).") }
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
    }

    /// "Come Together (2019 Mix)" ve "Something - Remastered 2009" gibi ekleri atar.
    static func clean(_ title: String) -> String {
        let extra = "(remaster|remix|mix|version|edit|live|feat|ft\\.|with |deluxe|bonus|mono|stereo|anniversary)"
        let short = title
            .replacingOccurrences(of: "\\s*[\\(\\[][^\\)\\]]*\(extra)[^\\)\\]]*[\\)\\]]", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "\\s+-\\s+.*\(extra).*$", with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? title : short
    }

    /// LRC: [01:23.45]satır. Zaman yoksa düz metin olarak okur.
    static func parse(_ text: String) -> [Cue] {
        var cues: [Cue] = []
        for line in text.components(separatedBy: .newlines) {
            var rest = Substring(line), starts: [Double] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let parts = rest[rest.index(after: rest.startIndex)..<close].split(separator: ":")
                if parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) { starts.append(minutes * 60 + seconds) }
                rest = rest[rest.index(after: close)...]
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            for start in starts { cues.append(Cue(start: start, end: start, text: words.isEmpty ? "♪" : words)) }
        }
        guard !cues.isEmpty else { return plain(text) }
        cues.sort { $0.start < $1.start }
        for i in cues.indices { cues[i].end = i + 1 < cues.count ? cues[i + 1].start : cues[i].start + 5 }
        return cues
    }

    private static func plain(_ text: String) -> [Cue] {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .map { Cue(start: -1, end: -1, text: $0) }
    }
}
