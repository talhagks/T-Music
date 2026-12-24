import AVFoundation
import MediaPlayer
import SwiftUI

/// iTunes Store'dan satın alınıp cihaza indirilen (şifresiz) şarkıları kitaplığa kopyalar.
struct PurchasesView: View {
    private struct Album: Identifiable {
        let id: UInt64
        let title: String
        let artist: String
        let cover: UIImage?
        let songs: [MPMediaItem]
        /// Yalnızca buluttaki ya da abonelikle inen, kopyalanamayan şarkı sayısı.
        let blocked: Int
    }

    private enum Phase { case loading, denied, ready }

    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.loading
    @State private var albums: [Album] = []
    @State private var blockedTotal = 0
    @State private var adding: UInt64?
    @State private var status = ""
    @State private var added: Set<UInt64> = []

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Satın aldıklarım")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Bitti") { dismiss() }.disabled(adding != nil) } }
        }
        .tint(Color.accentColor)
        .interactiveDismissDisabled(adding != nil)
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            ProgressView()
        case .denied:
            ContentUnavailableView {
                Label("Müzik kitaplığına izin yok", systemImage: "lock")
            } description: {
                Text("Ayarlar’da T-Music için Medya ve Apple Music iznini aç. Ekran Süresi kısıtlıyorsa izin açılamaz.")
            } actions: {
                Button("Ayarları aç") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        case .ready:
            if albums.isEmpty {
                ContentUnavailableView {
                    Label("Eklenebilecek şarkı yok", systemImage: "music.note")
                } description: {
                    Text(blockedTotal > 0
                         ? "\(blockedTotal) şarkı bulundu ama hiçbiri kopyalanamıyor: ya cihaza indirilmemiş ya da Apple Music aboneliğiyle eklenmiş."
                         : "iTunes Store’dan satın aldığın şarkıları önce bu cihaza indir.")
                } actions: {
                    Button("Yenile") { Task { await load() } }
                }
            } else {
                List {
                    Section {
                        ForEach(albums) { row($0) }
                    } footer: {
                        Text("Yalnızca satın alınıp cihaza indirilen şarkılar eklenebilir. Apple Music aboneliğiyle inenler şifrelidir.")
                    }
                }
                .refreshable { await load() }
            }
        }
    }

    private func row(_ album: Album) -> some View {
        HStack(spacing: 12) {
            Group {
                if let cover = album.cover { Image(uiImage: cover).resizable().scaledToFill() } else { Color(.secondarySystemFill) }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title)
                Text(album.artist).font(.subheadline).foregroundStyle(.secondary)
                Text(adding == album.id ? status : detail(album)).font(.footnote).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if adding == album.id {
                ProgressView()
            } else if added.contains(album.id) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Eklendi")
            } else {
                Button("Ekle") { Task { await add(album) } }.buttonStyle(.bordered).disabled(adding != nil)
            }
        }
    }

    private func detail(_ album: Album) -> String {
        album.blocked == 0 ? "\(album.songs.count) şarkı" : "\(album.songs.count) şarkı eklenebilir, \(album.blocked) şarkı eklenemez"
    }

    private func load() async {
        guard await MPMediaLibrary.requestAuthorization() == .authorized else {
            phase = .denied
            return
        }
        var blockedCount = 0
        albums = (MPMediaQuery.albums().collections ?? []).compactMap { collection in
            let songs = collection.items.filter { $0.assetURL != nil && !$0.hasProtectedAsset }
            blockedCount += collection.items.count - songs.count
            guard let first = songs.first else { return nil }
            return Album(id: first.albumPersistentID,
                         title: first.albumTitle ?? "Albümsüz",
                         artist: first.albumArtist ?? first.artist ?? "",
                         cover: first.artwork?.image(at: CGSize(width: 900, height: 900)),
                         songs: songs, blocked: collection.items.count - songs.count)
        }
        blockedTotal = blockedCount
        phase = .ready
    }

    private func add(_ album: Album) async {
        adding = album.id
        UIApplication.shared.isIdleTimerDisabled = true
        let folder = FileManager.default.temporaryDirectory.appending(path: "Purchases-\(UUID().uuidString)")
        defer {
            adding = nil
            UIApplication.shared.isIdleTimerDisabled = false
            try? FileManager.default.removeItem(at: folder)
        }
        var ids: Set<UUID> = []
        var failed: [String] = []
        let name = album.songs.first?.albumTitle ?? ""
        for (i, song) in album.songs.enumerated() {
            status = "\(i + 1) / \(album.songs.count) kopyalanıyor"
            let title = song.title ?? "Şarkı \(i + 1)"
            let artist = song.artist ?? ""
            if let same = library.items.first(where: { $0.title == title && $0.artist == artist && $0.album == name }) {
                ids.insert(same.id)
                continue
            }
            guard let source = song.assetURL else { continue }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let clean = title.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
                let file = folder.appending(path: String(format: "%d-%02d ", max(1, song.discNumber), song.albumTrackNumber) + clean + ".m4a")
                try await Self.export(source, to: file)
                guard let id = await library.importFiles([file], as: .music).first else {
                    failed.append(title)
                    continue
                }
                library.update(id) {
                    $0.title = title
                    $0.artist = artist
                    $0.album = name
                }
                ids.insert(id)
            } catch {
                failed.append(title)
            }
        }
        if !ids.isEmpty, !name.isEmpty { library.saveAlbum(name: name, artist: "", songs: ids, replacing: [], cover: album.cover) }
        if failed.isEmpty { added.insert(album.id) } else { library.message = "Kopyalanamayanlar:\n" + failed.joined(separator: "\n") }
    }

    /// Önce kayıpsız kopya; biçim uymazsa (ör. MP3) AAC'ye çevir.
    private static func export(_ source: URL, to file: URL) async throws {
        let asset = AVURLAsset(url: source)
        var lastError: Error?
        for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
            guard let session = AVAssetExportSession(asset: asset, presetName: preset),
                  session.supportedFileTypes.contains(.m4a) else { continue }
            try? FileManager.default.removeItem(at: file)
            session.outputURL = file
            session.outputFileType = .m4a
            await session.export()
            if session.status == .completed { return }
            lastError = session.error
        }
        throw lastError ?? CocoaError(.fileWriteUnknown)
    }
}
