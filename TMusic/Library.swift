import AVFoundation
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Dosyalar Belgeler klasöründe durur (Dosyalar uygulamasında da görünür);
/// bilgileri library.json içinde tutulur.
@MainActor @Observable
final class Library {
    static let shared = Library()

    private(set) var items: [MediaItem] = []
    var playlists: [Playlist] = [] {
        didSet {
            save()
            Task { dropOrphans() }
        }
    }
    /// Takip edilen podcast'ler.
    var shows: [Show] = [] { didSet { save() } }
    private(set) var isImporting = false
    var message: String?
    /// Kapak değişince artar; kapak gösteren görünümler yenilenir.
    private var artVersion = 0

    nonisolated static let documents = URL.documentsDirectory
    nonisolated static let support = URL.applicationSupportDirectory
    nonisolated static let artFolder = support.appending(path: "Art")

    @ObservationIgnored private let artCache = NSCache<NSString, UIImage>()
    @ObservationIgnored private var tints: [UUID: Color] = [:]
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var importsRunning = 0
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var kindHints: [String: MediaKind] = [:]
    private static let index = support.appending(path: "library.json")

    private struct Stored: Codable {
        var items: [MediaItem]
        var playlists: [Playlist]
        var shows: [Show]?
    }

    private init() {
        try? FileManager.default.createDirectory(at: Self.artFolder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: Self.index) {
            if let stored = try? JSONDecoder().decode(Stored.self, from: data) {
                items = stored.items
                playlists = stored.playlists
                shows = stored.shows ?? []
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
            let data = try JSONEncoder().encode(Stored(items: items, playlists: playlists, shows: shows))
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
        items.filter { $0.kind == kind && $0.listOnly != true && Self.matches($0, search) }.sorted { a, b in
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

    func url(_ item: MediaItem) -> URL { item.stream.flatMap { URL(string: $0) } ?? Self.documents.appending(path: item.file) }

    func art(_ item: MediaItem) -> UIImage? {
        _ = artVersion
        let key = item.id.uuidString as NSString
        if let image = artCache.object(forKey: key) { return image }
        guard let image = UIImage(contentsOfFile: Self.artURL(item.id).path) else { return nil }
        artCache.setObject(image, forKey: key)
        return image
    }

    /// Kapağın baskın rengi; üstüne beyaz yazı okunacak kadar koyulaştırılır.
    func tint(_ item: MediaItem) -> Color {
        if let color = tints[item.id] { return color }
        let base = art(item).flatMap(Self.average) ?? UIColor(Artwork.colors(item).0)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        let color = Color(hue: h, saturation: min(0.85, s * 1.3), brightness: min(0.46, max(0.26, b)))
        tints[item.id] = color
        return color
    }

    private static func average(_ image: UIImage) -> UIColor? {
        guard let source = image.cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn = pixel.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(source, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return nil }
        return UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
    }

    // MARK: Gruplar

    var recentlyPlayed: [MediaItem] {
        items.filter { $0.lastPlayed != nil }.sorted { $0.lastPlayed! > $1.lastPlayed! }
    }

    var favorites: [MediaItem] { items.filter(\.favorite) }

    var continuing: [MediaItem] { recentlyPlayed.filter(\.inProgress) }

    func albums(search: String = "") -> [MediaGroup] {
        groups(search: search, by: \.album, prefix: "album") { items in
            let artists = Set(items.map(\.artist))
            return artists.count == 1 ? artists.first! : "Çeşitli sanatçılar"
        }
    }

    func artists(search: String = "") -> [MediaGroup] {
        groups(search: search, by: \.artist, prefix: "artist") { "\($0.count) şarkı" }
    }

    private func groups(search: String, by key: KeyPath<MediaItem, String>, prefix: String,
                        subtitle: ([MediaItem]) -> String) -> [MediaGroup] {
        let music = items.filter { $0.kind == .music && $0.listOnly != true && !$0[keyPath: key].isEmpty && Self.matches($0, search) }
        return Dictionary(grouping: music) { $0[keyPath: key] }
            .map { name, items in
                // Albüm sırası çoğunlukla dosya adındaki numaradadır.
                let sorted = items.sorted { $0.file.localizedStandardCompare($1.file) == .orderedAscending }
                return MediaGroup(id: "\(prefix):\(name)", title: name, subtitle: subtitle(sorted), items: sorted)
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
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
            if item.stream == nil { try FileManager.default.removeItem(at: url(item)) }
        } catch {
            if FileManager.default.fileExists(atPath: url(item).path) {
                message = "“\(item.title)” silinemedi: \(error.localizedDescription)"
                return
            }
        }
        forget([item.id])
    }

    /// Spotify'dan eklenen her şeyi ve kayıtlı bağlantıyı kaldırır.
    func removeSpotify() {
        let gone = Set(items.filter { $0.service == .spotify }.map(\.id))
        if let current = Player.shared.currentID, gone.contains(current) { Player.shared.pause() }
        // Çalan en son çıkarılır ki sıradaki Spotify şarkısı başlamasın.
        for id in gone where id != Player.shared.currentID { Player.shared.remove(id) }
        gone.forEach { Player.shared.remove($0) }
        // Yalnızca bu şarkılardan oluşan liste de boş kalmasın.
        let emptied = Set(playlists.filter { !$0.items.isEmpty && gone.isSuperset(of: $0.items) }.map(\.id))
        forget(gone)
        playlists.removeAll { emptied.contains($0.id) }
        Spotify.shared.disconnect()
    }

    private func forget(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
        for i in playlists.indices { playlists[i].items.removeAll { ids.contains($0) } }
        for id in ids {
            try? FileManager.default.removeItem(at: Self.artURL(id))
            Subtitles.shared.remove(id)
        }
        save()
    }

    func add(_ item: MediaItem, to playlist: Playlist) {
        guard let i = playlists.firstIndex(where: { $0.id == playlist.id }),
              !playlists[i].items.contains(item.id) else { return }
        playlists[i].items.append(item.id)
    }

    /// Albüm oluşturur ya da düzenler. `replacing`: albümün önceki şarkıları; seçimi kaldırılanlar albümden çıkar.
    func saveAlbum(name: String, artist: String, songs: Set<UUID>, replacing: [UUID], cover: UIImage?) {
        for i in items.indices {
            if songs.contains(items[i].id) {
                items[i].album = name
                if !artist.isEmpty { items[i].artist = artist }
            } else if replacing.contains(items[i].id) {
                items[i].album = ""
            }
        }
        save()
        guard let cover else { return Player.shared.updateNowPlaying() }
        Task { await setArt(cover, for: Array(songs)) }
    }

    func setArt(_ cover: UIImage, for ids: [UUID]) async {
        await Self.saveArt(cover, for: ids)
        for id in ids {
            artCache.removeObject(forKey: id.uuidString as NSString)
            tints[id] = nil
        }
        artVersion += 1
        Player.shared.updateNowPlaying()
    }

    /// Apple Music ya da Spotify şarkılarını ekler; zaten ekli olanları atlar.
    /// `playlist` verilirse şarkılar yalnızca o listede görünür.
    func addStream(_ songs: [StreamSong], playlist: String? = nil) async {
        var covers: [String: [UUID]] = [:]
        for song in songs {
            if let i = items.firstIndex(where: { $0.service == song.service && $0.remoteID == song.id }) {
                // Listeden bilinen şarkı şimdi ayrıca eklendi.
                if playlist == nil { items[i].listOnly = nil }
                continue
            }
            // Dosya adı yerine geçen sıra, albüm sıralamasını sağlar.
            var item = MediaItem(file: String(format: "%d-%03d ", song.disc, song.track) + "\(song.service.rawValue):\(song.id)", title: song.title)
            item.artist = song.artist
            item.album = song.album
            item.duration = song.duration
            item.service = song.service
            item.remoteID = song.id
            if playlist != nil { item.listOnly = true }
            items.append(item)
            covers[song.art, default: []].append(item.id)
        }
        if let playlist {
            let ids = songs.compactMap { song in items.first { $0.service == song.service && $0.remoteID == song.id }?.id }
            if let i = playlists.firstIndex(where: { $0.name == playlist }) {
                playlists[i].items += ids.filter { !playlists[i].items.contains($0) }
            } else {
                playlists.append(Playlist(name: playlist, items: ids))
            }
        }
        save()
        for (address, ids) in covers {
            if let url = URL(string: address), let (data, _) = try? await URLSession.shared.data(from: url), let image = UIImage(data: data) {
                await setArt(image, for: ids)
            }
        }
    }

    func setListOnly(_ on: Bool, for playlist: Playlist) {
        for i in items.indices where playlist.items.contains(items[i].id) { items[i].listOnly = on ? true : nil }
        save()
    }

    /// Hiçbir listede kalmayan gizli parça ortada kaybolmasın: Spotify şarkısı kaldırılır, dosyası ya da kalbi olan yeniden görünür.
    private func dropOrphans() {
        let listed = Set(playlists.flatMap(\.items))
        let orphans = items.filter { $0.listOnly == true && !listed.contains($0.id) }
        guard !orphans.isEmpty else { return }
        let gone = Set(orphans.filter { $0.service != nil && !$0.favorite }.map(\.id))
        for i in items.indices where items[i].listOnly == true && !listed.contains(items[i].id) { items[i].listOnly = nil }
        gone.forEach { Player.shared.remove($0) }
        if gone.isEmpty { save() } else { forget(gone) }
    }

    // MARK: Video podcast

    /// Bölümün videosunu izlenecekler arasına koyar; kalınan yer hatırlanır.
    func watch(_ episode: Episode, of show: Show) -> MediaItem? {
        guard let address = episode.watchURL.map(PodcastService.secure), URL(string: address) != nil else { return nil }
        let key = episode.id + "#video"
        if let i = items.firstIndex(where: { $0.episode == key }) {
            // Yayıncı adresi değiştirmiş olabilir.
            items[i].stream = address
            save()
            return items[i]
        }
        var item = MediaItem(file: "video:" + key, title: episode.title)
        item.artist = show.title
        item.duration = episode.duration
        item.isVideo = true
        item.kind = .podcast
        item.episode = key
        item.stream = address
        items.append(item)
        save()
        let id = item.id
        Task {
            await Subtitles.shared.prepare(id, episode: episode)
            let art = episode.art.isEmpty ? show.art : episode.art
            if let url = URL(string: PodcastService.secure(art)), let (data, _) = try? await URLSession.shared.data(from: url),
               let image = UIImage(data: data) { await setArt(image, for: [id]) }
        }
        return item
    }

    // MARK: Videodan şarkı

    /// Videoların sesini M4A şarkı olarak kitaplığa ekler. Videolar değişmez.
    func extractAudio(_ videos: [URL], like original: MediaItem? = nil) async {
        importsRunning += 1
        isImporting = true
        defer {
            importsRunning -= 1
            isImporting = importsRunning > 0
        }
        var problems: [String] = []
        for video in videos {
            let folder = FileManager.default.temporaryDirectory.appending(path: "Audio-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appending(path: video.deletingPathExtension().lastPathComponent + ".m4a")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await Self.exportAudio(video, to: file)
                guard let id = await importFiles([file], as: .music).first else { continue }
                if let original {
                    update(id) {
                        $0.title = original.title
                        $0.artist = original.artist
                    }
                    if let cover = art(original) { await setArt(cover, for: [id]) }
                }
            } catch {
                problems.append("\(video.lastPathComponent): \(error.localizedDescription)")
            }
        }
        message = problems.isEmpty ? "Hazır. Şarkıyı Müzik bölümünde bulabilirsin." : "Dönüştürülemeyenler:\n" + problems.joined(separator: "\n")
    }

    nonisolated private static func exportAudio(_ video: URL, to file: URL) async throws {
        let scoped = video.startAccessingSecurityScopedResource()
        defer { if scoped { video.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: video)
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw RemoteFailure("Bu videoda ses yok.") }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw CocoaError(.fileWriteUnknown) }
        session.outputURL = file
        session.outputFileType = .m4a
        await session.export()
        if session.status != .completed { throw session.error ?? CocoaError(.fileWriteUnknown) }
    }

    // MARK: Dosya ekleme

    /// `kind`: ses dosyaları hangi bölüme eklensin. Videolar her zaman podcast olur.
    /// Klasör seçilirse içindeki bütün ses ve videolar eklenir. Eklenen parçaların kimliklerini döndürür.
    @discardableResult
    func importFiles(_ urls: [URL], as kind: MediaKind) async -> [UUID] {
        importsRunning += 1
        isImporting = true
        defer {
            importsRunning -= 1
            isImporting = importsRunning > 0
        }
        var problems: [String] = []
        var names: Set<String> = []
        for url in urls {
            let result = await Task.detached { Self.copyAll(url) }.value
            for name in result.names {
                names.insert(name)
                if !items.contains(where: { $0.file == name }) { kindHints[name] = kind }
            }
            problems += result.problems
        }
        await scan()
        if !problems.isEmpty { message = "Eklenemeyenler:\n" + problems.joined(separator: "\n") }
        return items.filter { names.contains($0.file) }.map(\.id)
    }

    nonisolated private static func copyAll(_ source: URL) -> (names: [String], problems: [String]) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        if source.pathExtension.lowercased() == "zip" { return copyZip(source) }
        var files = [source]
        if (try? source.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            let found = FileManager.default.enumerator(at: source, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            files = (found?.allObjects as? [URL] ?? []).filter { isMedia($0.pathExtension) || $0.pathExtension.lowercased() == "zip" }
            if files.isEmpty { return ([], ["\(source.lastPathComponent): klasörde ses ya da video yok"]) }
        }
        var names: [String] = [], problems: [String] = []
        for file in files {
            if file != source, file.pathExtension.lowercased() == "zip" {
                let inner = copyZip(file)
                names += inner.names
                problems += inner.problems
                continue
            }
            do { names.append(try copyIn(file)) } catch { problems.append("\(file.lastPathComponent): \(error.localizedDescription)") }
        }
        return (names, problems)
    }

    nonisolated private static func copyZip(_ zip: URL) -> (names: [String], problems: [String]) {
        let temp = FileManager.default.temporaryDirectory.appending(path: "Zip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            var files: [URL] = []
            var coordination: NSError?
            var failure: Error?
            NSFileCoordinator().coordinate(readingItemAt: zip, error: &coordination) { readable in
                do { files = try Unzip.extract(readable, to: temp) { isMedia(($0 as NSString).pathExtension) } } catch { failure = error }
            }
            if let error = coordination ?? failure { throw error }
            if files.isEmpty { return ([], ["\(zip.lastPathComponent): zip içinde ses ya da video yok"]) }
            return (try files.map { try copyIn($0) }, [])
        } catch {
            return ([], ["\(zip.lastPathComponent): \(error.localizedDescription)"])
        }
    }

    nonisolated private static func isMedia(_ ext: String) -> Bool {
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .audio) || type.conforms(to: .movie)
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
        let gone = Set(items.filter { $0.service == nil && $0.stream == nil && !files.contains($0.file) }.map(\.id))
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
            !path.split(separator: "/").contains { $0.hasPrefix(".") } && isMedia((path as NSString).pathExtension)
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
        if let cover { await saveArt(cover, for: [item.id]) }
        return item
    }

    nonisolated private static func saveArt(_ cover: UIImage, for ids: [UUID]) async {
        if cover.size.width > 0, cover.size.height > 0 {
            let scale = min(1, 900 / max(cover.size.width, cover.size.height))
            let size = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
            let small = await cover.byPreparingThumbnail(ofSize: size) ?? cover
            guard let data = small.jpegData(compressionQuality: 0.85) else { return }
            for id in ids {
                try? data.write(to: artURL(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }
}
