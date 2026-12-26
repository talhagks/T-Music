import Foundation
import UIKit
import UniformTypeIdentifiers

/// Bağlantıdan albüm indirir: doğrudan ses/zip bağlantıları ve archive.org albüm sayfaları.
struct LinkDownload {
    struct Album {
        var name = ""
        var artist = ""
        var cover: UIImage?
        /// İndirilen dosyaların geçici klasörü; içe aktarınca silinmeli.
        var folder: URL
    }

    enum Failure: LocalizedError {
        case badLink, streaming(String), page, status(Int), empty, restricted
        var errorDescription: String? {
            switch self {
            case .badLink: "Bu bir bağlantıya benzemiyor. https:// ile başlayan adresi yapıştır."
            case .streaming(let name): "\(name) bağlantıları dosya vermez, bu yüzden indirilemez. Bandcamp’te satın aldığın albümün zip bağlantısını ya da archive.org albüm sayfasını kullanabilirsin."
            case .page: "Bu bağlantı bir web sayfası, dosya değil. Sayfadaki indirme düğmesine basılı tutup bağlantıyı kopyala."
            case .status(let code): "Site dosyayı vermedi (hata \(code)). Bağlantının süresi dolmuş ya da giriş gerekiyor olabilir."
            case .empty: "Bu sayfada indirilebilir şarkı yok."
            case .restricted: "Bu albüm archive.org’da yalnızca dinlemeye açık, indirilemiyor."
            }
        }
    }

    private static let streaming = [
        "spotify.com": "Spotify", "spotify.link": "Spotify", "music.apple.com": "Apple Music",
        "youtube.com": "YouTube", "youtu.be": "YouTube", "deezer.com": "Deezer", "tidal.com": "Tidal",
    ]

    let progress: @MainActor (Double, String) -> Void

    func fetch(_ text: String) async throws -> Album {
        var clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.lowercased().hasPrefix("http://") { clean = "https://" + clean.dropFirst(7) }
        if !clean.contains("://") { clean = "https://" + clean }
        guard let url = URL(string: clean), url.scheme?.lowercased() == "https",
              let host = url.host()?.lowercased(), host.contains(".") else { throw Failure.badLink }
        for (site, name) in Self.streaming where host == site || host.hasSuffix("." + site) { throw Failure.streaming(name) }

        let folder = FileManager.default.temporaryDirectory.appending(path: "Link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            if host == "archive.org" || host == "www.archive.org" {
                let parts = url.pathComponents
                if parts.count >= 3, parts[1] == "details" || (parts[1] == "download" && parts.count == 3) {
                    return try await archive(parts[2], into: folder)
                }
            }
            return try await file(url, into: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    // MARK: Tek dosya ya da zip

    private func file(_ url: URL, into folder: URL) async throws -> Album {
        await progress(0, "İndiriliyor")
        let (saved, response) = try await download(url) { share in await progress(share, "İndiriliyor") }
        defer { try? FileManager.default.removeItem(at: saved) }
        if response.mimeType == "text/html" { throw Failure.page }
        var name = ((response.suggestedFilename ?? url.lastPathComponent) as NSString).lastPathComponent
        if response.mimeType?.contains("zip") == true, !name.lowercased().hasSuffix(".zip") { name += ".zip" }
        // Uzantısız adreslerde türü sitenin bildirdiğinden al.
        if UTType(filenameExtension: (name as NSString).pathExtension)?.isDynamic != false,
           let type = response.mimeType.flatMap({ UTType(mimeType: $0) }), type.conforms(to: .audiovisualContent),
           let ending = type.preferredFilenameExtension { name += "." + ending }
        try FileManager.default.moveItem(at: saved, to: folder.appending(path: name))
        return Album(name: name.lowercased().hasSuffix(".zip") ? (name as NSString).deletingPathExtension : "", folder: folder)
    }

    // MARK: archive.org

    private func archive(_ id: String, into folder: URL) async throws -> Album {
        await progress(0, "Albüm bilgisi alınıyor")
        let base = URL(string: "https://archive.org")!
        let (data, response) = try await URLSession.shared.data(from: base.appending(path: "metadata").appending(path: id))
        try Self.check(response)
        guard let page = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = page["files"] as? [[String: Any]] else { throw Failure.empty }
        let info = page["metadata"] as? [String: Any] ?? [:]
        if Self.text(info["access-restricted-item"]) == "true" { throw Failure.restricted }

        let songs = Self.songs(files.compactMap { $0["private"] as? String == "true" ? nil : $0["name"] as? String })
        if songs.isEmpty { throw Failure.empty }
        for (i, song) in songs.enumerated() {
            let label = "\(i + 1) / \(songs.count) şarkı"
            let done = Double(i), total = Double(songs.count)
            let address = base.appending(path: "download").appending(path: id).appending(path: song)
            let (saved, _) = try await download(address) { share in await progress((done + share) / total, label) }
            // Sıra korunsun diye adın başına numara konur.
            let name = String(format: "%02d ", i + 1) + (song as NSString).lastPathComponent
            try FileManager.default.moveItem(at: saved, to: folder.appending(path: name))
        }
        var cover: UIImage?
        if let (image, _) = try? await URLSession.shared.data(from: base.appending(path: "services/img").appending(path: id)) {
            cover = UIImage(data: image)
        }
        return Album(name: Self.text(info["title"]), artist: Self.text(info["creator"]), cover: cover, folder: folder)
    }

    /// Aynı şarkının birkaç sürümü olur (64kb, vbr); her birinin en iyi MP3'ü seçilir.
    static func songs(_ names: [String]) -> [String] {
        func pick(_ ext: String) -> [String] {
            var best: [String: (rank: Int, name: String)] = [:]
            for name in names where name.lowercased().hasSuffix("." + ext) {
                var stem = (name as NSString).deletingPathExtension
                var rank = 2
                if stem.hasSuffix("_64kb") {
                    stem.removeLast(5)
                    rank = 0
                } else if stem.hasSuffix("_vbr") {
                    stem.removeLast(4)
                    rank = 1
                }
                if best[stem].map({ $0.rank < rank }) ?? true { best[stem] = (rank, name) }
            }
            return best.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map(\.value.name)
        }
        for ext in ["mp3", "m4a", "flac", "wav"] {
            let found = pick(ext)
            if !found.isEmpty { return found }
        }
        return []
    }

    /// archive.org alanları bazen metin, bazen dizi.
    private static func text(_ value: Any?) -> String {
        (value as? String) ?? (value as? [String])?.joined(separator: ", ") ?? ""
    }

    private static func check(_ response: URLResponse) throws {
        if let code = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(code) { throw Failure.status(code) }
    }

    private func download(_ url: URL, report: @escaping @Sendable (Double) async -> Void) async throws -> (URL, URLResponse) {
        let (saved, response) = try await URLSession.shared.download(from: url, delegate: ProgressWatcher(report))
        do { try Self.check(response) } catch {
            try? FileManager.default.removeItem(at: saved)
            throw error
        }
        return (saved, response)
    }
}

private final class ProgressWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) async -> Void
    private var observation: NSKeyValueObservation?

    init(_ report: @escaping @Sendable (Double) async -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let report = report
        observation = task.progress.observe(\.fractionCompleted) { progress, _ in
            let share = progress.fractionCompleted
            Task { await report(share) }
        }
    }
}
