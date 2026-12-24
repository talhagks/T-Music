import AVFoundation
import Observation
import UIKit
import UniformTypeIdentifiers

/// Dosyalar Belgeler klasöründe durur (Dosyalar uygulamasında da görünür);
/// bilgileri library.json içinde tutulur.
@MainActor @Observable
final class Library {
    static let shared = Library()

    private(set) var items: [MediaItem] = []
    var playlists: [Playlist] = [] { didSet { save() } }
    private(set) var isImporting = false
    var message: String?

    nonisolated static let documents = URL.documentsDirectory
    nonisolated static let support = URL.applicationSupportDirectory
    nonisolated static let artFolder = support.appending(path: "Art")

    @ObservationIgnored private let artCache = NSCache<NSString, UIImage>()
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var importsRunning = 0
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var kindHints: [String: MediaKind] = [:]
    private static let index = support.appending(path: "library.json")

    private struct Stored: Codable {
        var items: [MediaItem]
        var playlists: [Playlist]
    }

    private init() {
        try? FileManager.default.createDirectory(at: Self.artFolder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: Self.index) {
            if let stored = try? JSONDecoder().decode(Stored.self, from: data) {
                items = stored.items
                playlists = stored.playlists
            } else {
                // Bozuk dizinin üzerine yazmadan önce bir kopyasını sakla.
                try? data.write(to: Self.support.appending(path: "library-bozuk.json"))
            }
        }
        ready = true
    }

    func save() {
        guard ready else { return }
        do {
            let data = try JSONEncoder().encode(Stored(items: items, playlists: playlists))
            // Ekran kilitliyken çalan podcast'in konumu da kaydedilebilsin.
            try data.write(to: Self.index, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            message = "Kitaplık kaydedilemedi: \(error.localizedDescription)"
        }
    }

    // MARK: Okuma

    func item(_ id: UUID?) -> MediaItem? {
        guard let id else { return nil }
        return items.first { $0.id == id }
    }

    func list(_ kind: MediaKind, search: String, sort: SortOrder) -> [MediaItem] {
        items.filter { $0.kind == kind && Self.matches($0, search) }.sorted { a, b in
            switch sort {
            case .newest: return a.added > b.added
            case .title: return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .artist:
                let order = a.artist.localizedStandardCompare(b.artist)
                return order == .orderedSame
                    ? a.title.localizedStandardCompare(b.title) == .orderedAscending
                    : order == .orderedAscending
            }
        }
    }

    private static func matches(_ item: MediaItem, _ search: String) -> Bool {
        search.isEmpty || [item.title, item.artist, item.album].contains { $0.localizedStandardContains(search) }
    }

    func url(_ item: MediaItem) -> URL { Self.documents.appending(path: item.file) }

    func art(_ item: MediaItem) -> UIImage? {
        let key = item.id.uuidString as NSString
        if let image = artCache.object(forKey: key) { return image }
        guard let image = UIImage(contentsOfFile: Self.artURL(item.id).path) else { return nil }
        artCache.setObject(image, forKey: key)
        return image
    }

    nonisolated private static func artURL(_ id: UUID) -> URL {
        artFolder.appending(path: "\(id.uuidString).jpg")
    }

    // MARK: Değiştirme

    func update(_ id: UUID, _ change: (inout MediaItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        save()
    }

    func delete(_ item: MediaItem) {
        Player.shared.remove(item.id)
        do {
            try FileManager.default.removeItem(at: url(item))
        } catch {
            if FileManager.default.fileExists(atPath: url(item).path) {
                message = "“\(item.title)” silinemedi: \(error.localizedDescription)"
                return
            }
        }
        forget([item.id])
    }

    private func forget(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
        for i in playlists.indices { playlists[i].items.removeAll { ids.contains($0) } }
        for id in ids { try? FileManager.default.removeItem(at: Self.artURL(id)) }
        save()
    }

    func add(_ item: MediaItem, to playlist: Playlist) {
        guard let i = playlists.firstIndex(where: { $0.id == playlist.id }),
              !playlists[i].items.contains(item.id) else { return }
        playlists[i].items.append(item.id)
    }

    // MARK: Dosya ekleme

    /// `kind`: ses dosyaları hangi bölüme eklensin. Videolar her zaman podcast olur.
    func importFiles(_ urls: [URL], as kind: MediaKind) async {
        importsRunning += 1
        isImporting = true
        defer {
            importsRunning -= 1
            isImporting = importsRunning > 0
        }
        var problems: [String] = []
        for url in urls {
            do {
                let name = try await Task.detached { try Self.copyIn(url) }.value
                kindHints[name] = kind
            } catch {
                problems.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        await scan()
        if !problems.isEmpty { message = "Eklenemeyenler:\n" + problems.joined(separator: "\n") }
    }

    nonisolated private static func copyIn(_ source: URL) throws -> String {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default

        // Dosya zaten uygulamanın klasöründeyse kopyalama.
        let root = documents.resolvingSymlinksInPath().path + "/"
        let path = source.resolvingSymlinksInPath().path
        if path.hasPrefix(root) { return String(path.dropFirst(root.count)) }

        // Yarım kopyayı tarama görmesin diye önce geçici yere kopyala, sonra taşı.
        let temp = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        var coordination: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, error: &coordination) { readable in
            do { try fm.copyItem(at: readable, to: temp) } catch { failure = error }
        }
        if let error = coordination ?? failure { throw error }

        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var name = source.lastPathComponent
        var n = 2
        while fm.fileExists(atPath: documents.appending(path: name).path) {
            if fm.contentsEqual(atPath: temp.path, andPath: documents.appending(path: name).path) { return name }
            name = "\(base) \(n).\(ext)"
            n += 1
        }
        try fm.moveItem(at: temp, to: documents.appending(path: name))
        return name
    }

    /// Belgeler klasörünü kitaplıkla eşitler. Taramalar sırayla çalışır.
    func scan() async {
        let previous = scanTask
        let task = Task {
            await previous?.value
            await self.performScan()
        }
        scanTask = task
        await task.value
    }

    private func performScan() async {
        guard let files = await Task.detached(operation: { Self.mediaFiles() }).value else { return }
        let gone = Set(items.filter { !files.contains($0.file) }.map(\.id))
        if !gone.isEmpty {
            gone.forEach { Player.shared.remove($0) }
            forget(gone)
        }
        let known = Set(items.map(\.file))
        var unplayable: [String] = []
        for file in files.subtracting(known).sorted() {
            if var item = await Self.probe(file) {
                if !item.isVideo { item.kind = kindHints[file] ?? .music }
                items.append(item)
                save()
            } else if kindHints[file] != nil {
                // Yalnızca bizim kopyaladığımız dosyayı temizle.
                unplayable.append(file)
                try? FileManager.default.removeItem(at: Self.documents.appending(path: file))
            }
            kindHints[file] = nil
        }
        if !unplayable.isEmpty {
            message = "iPhone ve iPad bu dosyaları oynatamıyor:\n" + unplayable.joined(separator: "\n")
                + "\n\nMP3, M4A, WAV, FLAC, MP4 ve MOV kullanabilirsin."
        }
    }

    nonisolated private static func mediaFiles() -> Set<String>? {
        guard let paths = try? FileManager.default.subpathsOfDirectory(atPath: documents.path) else { return nil }
        return Set(paths.filter { path in
            guard !path.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
                  let type = UTType(filenameExtension: (path as NSString).pathExtension) else { return false }
            return type.conforms(to: .audio) || type.conforms(to: .movie)
        })
    }

    nonisolated private static func probe(_ file: String) async -> MediaItem? {
        let asset = AVURLAsset(url: documents.appending(path: file))
        guard (try? await asset.load(.isPlayable)) == true else { return nil }
        let name = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
        var item = MediaItem(file: file, title: name)
        item.duration = (try? await asset.load(.duration))?.seconds ?? 0
        if !item.duration.isFinite { item.duration = 0 }
        item.isVideo = !((try? await asset.loadTracks(withMediaType: .video)) ?? []).isEmpty
        item.kind = item.isVideo ? .podcast : .music

        // Etiket yoksa "Sanatçı - Şarkı" biçimindeki dosya adını kullan.
        if let dash = name.range(of: " - ") {
            item.artist = String(name[..<dash.lowerBound])
            item.title = String(name[dash.upperBound...])
        }
        var cover: UIImage?
        for tag in (try? await asset.load(.commonMetadata)) ?? [] {
            if tag.commonKey == .commonKeyArtwork {
                if let data = try? await tag.load(.dataValue) { cover = UIImage(data: data) }
                continue
            }
            guard let text = try? await tag.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            switch tag.commonKey {
            case .commonKeyTitle: item.title = text
            case .commonKeyArtist: item.artist = text
            case .commonKeyAlbumName: item.album = text
            default: break
            }
        }
        if cover == nil, item.isVideo {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 900, height: 900)
            let at = CMTime(seconds: min(item.duration * 0.1, 20), preferredTimescale: 600)
            if let frame = try? await generator.image(at: at).image { cover = UIImage(cgImage: frame) }
        }
        if let cover, cover.size.width > 0, cover.size.height > 0 {
            let scale = min(1, 900 / max(cover.size.width, cover.size.height))
            let size = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
            let small = await cover.byPreparingThumbnail(ofSize: size) ?? cover
            try? small.jpegData(compressionQuality: 0.85)?
                .write(to: artURL(item.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        return item
    }
}
