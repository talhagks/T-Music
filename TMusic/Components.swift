import SwiftUI

/// Kapak resmi; yoksa parçaya göre renk alan bir plak çizer.
struct Artwork: View {
    @Environment(Library.self) private var library
    let item: MediaItem
    var radius: CGFloat = 8

    private static let palette: [(Color, Color)] = [
        (Color(red: 0.84, green: 0.23, blue: 0.13), Color(red: 1.0, green: 0.80, blue: 0.82)),
        (Color(red: 0.97, green: 0.71, blue: 0.20), Color(red: 0.52, green: 0.12, blue: 0.16)),
        (Color(red: 0.95, green: 0.62, blue: 0.68), Color(red: 0.78, green: 0.17, blue: 0.12)),
        (Color(red: 0.45, green: 0.10, blue: 0.18), Color(red: 0.98, green: 0.66, blue: 0.32)),
        (Color(red: 0.16, green: 0.42, blue: 0.52), Color(red: 0.98, green: 0.80, blue: 0.60)),
    ]

    static func colors(_ item: MediaItem) -> (Color, Color) { palette[Int(item.id.uuid.0) % palette.count] }

    var body: some View {
        // Boyutu dışarısı belirler; resim taşarsa kırpılır.
        Color.clear
            .overlay {
                if let image = library.art(item) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Record(colors: Self.colors(item))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct Record: View {
    let colors: (Color, Color)

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                colors.0
                ZStack {
                    Circle().fill(Color(white: 0.09))
                    ForEach([0.86, 0.72, 0.58], id: \.self) { ring in
                        Circle().stroke(.white.opacity(0.13), lineWidth: max(0.5, size * 0.006)).scaleEffect(ring)
                    }
                    Circle().fill(colors.1).scaleEffect(0.38)
                    Circle().fill(colors.0).scaleEffect(0.07)
                }
                .frame(width: size * 0.8, height: size * 0.8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// Liste kapağı: dört farklı parça varsa dörtlü, yoksa tek kapak.
struct Mosaic: View {
    let items: [MediaItem]
    var radius: CGFloat = 10

    var body: some View {
        Group {
            if items.count >= 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { Artwork(item: items[0], radius: 0); Artwork(item: items[1], radius: 0) }
                    HStack(spacing: 0) { Artwork(item: items[2], radius: 0); Artwork(item: items[3], radius: 0) }
                }
            } else if let first = items.first {
                Artwork(item: first, radius: 0)
            } else {
                ZStack {
                    Color(.secondarySystemFill)
                    Image(systemName: "music.note.list").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct ItemActions: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(Dialogs.self) private var dialogs
    let item: MediaItem

    var body: some View {
        Button("Sıradaki olarak çal", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(item) }
        Button(item.favorite ? "Favorilerden çıkar" : "Favorilere ekle", systemImage: item.favorite ? "heart.slash" : "heart") {
            library.update(item.id) { $0.favorite.toggle() }
        }
        Menu("Listeye ekle", systemImage: "text.badge.plus") {
            ForEach(library.playlists) { list in
                Button(list.name) { library.add(item, to: list) }
            }
            Button("Yeni liste", systemImage: "plus") {
                library.playlists.append(Playlist(name: "Liste \(library.playlists.count + 1)", items: [item.id]))
            }
        }
        if item.isVideo, item.stream == nil {
            Button("Şarkıya dönüştür", systemImage: "waveform") { Task { await library.extractAudio([library.url(item)], like: item) } }
                .disabled(library.isImporting)
        }
        if item.kind == .podcast {
            Button(item.finished ? "Bitmedi olarak işaretle" : "Bitti olarak işaretle", systemImage: "checkmark.circle") {
                library.update(item.id) {
                    $0.finished.toggle()
                    $0.position = 0
                }
            }
        }
        if let service = item.service {
            if let url = service.link(item.remoteID ?? "") { ShareLink("Paylaş", item: url) }
        } else {
            ShareLink("Paylaş", item: library.url(item))
        }
        Button("Düzenle", systemImage: "pencil") { dialogs.editing = item }
        Divider()
        Button("Sil", systemImage: "trash", role: .destructive) { dialogs.deleting = item }
    }
}

struct TrackRow: View {
    @Environment(Player.self) private var player
    let item: MediaItem
    let list: [MediaItem]
    var album = false

    var body: some View {
        let isCurrent = player.currentID == item.id
        HStack(spacing: 4) {
            Button {
                if isCurrent { player.showPlayer = true } else { player.play(item, from: list, album: album) }
            } label: {
                HStack(spacing: 12) {
                    Artwork(item: item, radius: 6)
                        .frame(width: 50, height: 50)
                        .overlay {
                            if isCurrent {
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.black.opacity(0.5))
                                Image(systemName: "waveform").foregroundStyle(.white)
                                    .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                            }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).foregroundStyle(isCurrent ? Color.accentColor : .primary)
                        HStack(spacing: 5) {
                            if item.favorite {
                                Image(systemName: "heart.fill").font(.caption2).foregroundStyle(Color.accentColor).accessibilityLabel("Favori")
                            }
                            if let service = item.service {
                                Image(systemName: service.icon).font(.caption2).foregroundStyle(.secondary).accessibilityLabel(service.title)
                            }
                            Text(item.artist.isEmpty ? "Bilinmeyen sanatçı" : item.artist).foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(timeText(item.duration)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu { ItemActions(item: item) } label: {
                Image(systemName: "ellipsis").frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel("\(item.title) seçenekleri")
        }
        .contextMenu { ItemActions(item: item) }
    }
}

struct PlayButtons: View {
    @Environment(Player.self) private var player
    let items: [MediaItem]
    var album = false

    var body: some View {
        HStack(spacing: 12) {
            Button { player.playAll(items, shuffled: false, album: album) } label: {
                label(album ? "Plağı çal" : "Çal", album ? "opticaldisc" : "play.fill").foregroundStyle(.white).background(Color("Brand"), in: Capsule())
            }
            Button { player.playAll(items, shuffled: true, album: album) } label: {
                label("Karışık", "shuffle").foregroundStyle(.primary).background(Color(.secondarySystemFill), in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 460)
        .disabled(items.isEmpty)
        .opacity(items.isEmpty ? 0.4 : 1)
    }

    private func label(_ text: String, _ icon: String) -> some View {
        HStack(spacing: 8) { Image(systemName: icon); Text(text) }
            .font(.headline).frame(maxWidth: .infinity, minHeight: 50).contentShape(Capsule())
    }
}

/// Yatay kayan kapak sırası.
struct Shelf<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold()).padding(.horizontal).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) { content }
                    .scrollTargetLayout()
                    .padding(.horizontal)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

struct ShelfCard: View {
    @Environment(Player.self) private var player
    let item: MediaItem
    let list: [MediaItem]

    var body: some View {
        // Yükseklik hep aynı: sıra, ilk kartın boyuna göre kesiliyor.
        let width: CGFloat = item.isVideo ? 277 : 156
        Button { player.open(item, from: list) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Artwork(item: item, radius: 10)
                    .frame(width: width, height: 156)
                    .overlay(alignment: .bottom) {
                        if item.inProgress { ProgressView(value: item.progress).tint(.white).padding(10) }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.subheadline.weight(.medium))
                    Text(item.artist.isEmpty ? item.kind.title : item.artist).font(.subheadline).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { ItemActions(item: item) }
    }
}

struct AddButton: ToolbarContent {
    let kind: MediaKind
    let importing: Bool
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if importing {
                ProgressView().accessibilityLabel("Dosyalar ekleniyor")
            } else if kind == .podcast {
                Menu("Ekle", systemImage: "plus") {
                    Button("Podcast ara veya bağlantı yapıştır", systemImage: "magnifyingglass") { Dialogs.shared.findPodcast = PodcastQuery() }
                    Button("Dosyalar’dan ekle", systemImage: "folder") { Dialogs.shared.pick(.podcast) }
                }
            } else {
                Menu("Ekle", systemImage: "plus") {
                    Button("Müzik ekle", systemImage: "music.note") { Dialogs.shared.pick(.music) }
                    Button("Apple Music’ten ekle", systemImage: StreamService.apple.icon) { Dialogs.shared.stream = .apple }
                    Button("Albüm ekle", systemImage: "square.stack") { Dialogs.shared.album = AlbumDraft() }
                    Button("Bağlantıdan albüm ekle", systemImage: "link") { Dialogs.shared.album = AlbumDraft(fromLink: true) }
                    Button("iTunes’tan aldıklarımı ekle", systemImage: "bag") { Dialogs.shared.purchases = true }
                    Button("Videoyu şarkıya dönüştür", systemImage: "waveform") { Dialogs.shared.pick(.music, converting: true) }
                    Button("Podcast ara veya bağlantı yapıştır", systemImage: "magnifyingglass") { Dialogs.shared.findPodcast = PodcastQuery() }
                    Button("Dosyalar’dan podcast ekle", systemImage: "play.rectangle") { Dialogs.shared.pick(.podcast) }
                    if Library.shared.items.contains(where: { $0.service == .spotify }) {
                        Button("Spotify şarkılarını sil", systemImage: "trash", role: .destructive) { Dialogs.shared.removingSpotify = true }
                    }
                }
            }
        }
    }
}

/// Boş kitaplık: üst üste binen plak kapakları ve ekleme düğmeleri.
struct EmptyLibrary: View {
    @Environment(Library.self) private var library
    @Environment(Dialogs.self) private var dialogs
    let title: String
    let text: String
    let kinds: [MediaKind]

    var body: some View {
        VStack(spacing: 28) {
            ZStack {
                cover(Color(red: 0.16, green: 0.42, blue: 0.52), Color(red: 0.98, green: 0.80, blue: 0.60), 130).rotationEffect(.degrees(-12)).offset(x: -82, y: 12)
                cover(Color(red: 0.97, green: 0.71, blue: 0.20), Color(red: 0.52, green: 0.12, blue: 0.16), 130).rotationEffect(.degrees(12)).offset(x: 82, y: 12)
                cover(Color(red: 0.84, green: 0.23, blue: 0.13), Color(red: 1.0, green: 0.80, blue: 0.82), 164)
            }
            .frame(height: 190)
            .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(title).font(.title2.bold())
                Text(text).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            if library.isImporting {
                ProgressView("Dosyalar ekleniyor").frame(minHeight: 50)
            } else {
                HStack(spacing: 12) {
                    ForEach(kinds) { kind in
                        Button { dialogs.pick(kind) } label: {
                            Text("\(kind.title) ekle").font(.headline).padding(.horizontal, 24).frame(minHeight: 50)
                                .foregroundStyle(kind == kinds.first ? Color.white : Color.primary)
                                .background(kind == kinds.first ? Color("Brand") : Color(.secondarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                if kinds.contains(.music) {
                    Button("Apple Music’ten ekle", systemImage: StreamService.apple.icon) { dialogs.stream = .apple }.font(.headline)
                }
                if kinds.contains(.podcast) {
                    Button("Podcast ara", systemImage: "magnifyingglass") { dialogs.findPodcast = PodcastQuery() }.font(.headline)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cover(_ a: Color, _ b: Color, _ size: CGFloat) -> some View {
        Record(colors: (a, b)).frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
    }
}
