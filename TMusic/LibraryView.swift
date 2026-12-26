import SwiftUI

struct MusicView: View {
    enum Section: String, CaseIterable, Identifiable {
        case songs = "Şarkılar", albums = "Albümler", artists = "Sanatçılar"
        var id: String { rawValue }
    }

    @Environment(Library.self) private var library
    @Environment(Dialogs.self) private var dialogs
    @AppStorage("sort") private var sort = SortOrder.newest
    @State private var section = Section.songs
    @State private var search = ""

    var body: some View {
        Group {
            if !library.items.contains(where: { $0.kind == .music && $0.listOnly != true }) {
                EmptyLibrary(title: "Henüz müzik yok", text: "Dosyalar uygulamasından MP3’lerini seç.", kinds: [.music])
            } else if section == .songs {
                songs
            } else {
                groups(section == .albums ? library.albums(search: search) : library.artists(search: search))
            }
        }
        .navigationTitle("Müzik")
        .searchable(text: $search, prompt: "Şarkı, sanatçı, albüm")
        .toolbar {
            if section == .songs { ToolbarItem(placement: .topBarTrailing) { SortMenu(sort: $sort) } }
            AddButton(kind: .music, importing: library.isImporting)
        }
        .navigationDestination(for: MediaGroup.self) { GroupView(group: $0) }
    }

    private var chips: some View {
        HStack(spacing: 8) {
            ForEach(Section.allCases) { choice in
                let selected = choice == section
                Button { section = choice } label: {
                    Text(choice.rawValue).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).frame(minHeight: 38)
                        .foregroundStyle(selected ? Color.white : .primary)
                        .background(selected ? Color("Brand") : Color(.secondarySystemFill), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }

    private var songs: some View {
        let list = library.list(.music, search: search, sort: sort)
        return List {
            VStack(alignment: .leading, spacing: 16) {
                chips
                if !list.isEmpty { PlayButtons(items: list) }
            }
            .padding(.vertical, 4)
            .listRowSeparator(.hidden)
            ForEach(list) { item in
                TrackRow(item: item, list: list)
                    .swipeActions(edge: .trailing) {
                        Button("Sil", systemImage: "trash") { dialogs.deleting = item }.tint(.red)
                    }
                    .swipeActions(edge: .leading) {
                        Button("Favori", systemImage: "heart") { library.update(item.id) { $0.favorite.toggle() } }.tint(.pink)
                    }
            }
        }
        .listStyle(.plain)
        .overlay { if list.isEmpty { ContentUnavailableView.search(text: search) } }
    }

    private var newAlbum: some View {
        Button { dialogs.album = AlbumDraft() } label: {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.secondarySystemFill))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { Image(systemName: "plus").font(.largeTitle).foregroundStyle(.secondary) }
                Text("Yeni albüm").font(.subheadline.weight(.medium))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func groups(_ list: [MediaGroup]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                chips
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 18, alignment: .top)], spacing: 24) {
                    if section == .albums, search.isEmpty { newAlbum }
                    ForEach(list) { GroupLink(group: $0) }
                }
            }
            .padding()
        }
        .overlay {
            if list.isEmpty {
                if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if section == .artists {
                    ContentUnavailableView("Sanatçı bilgisi yok", systemImage: "music.mic",
                                           description: Text("Şarkının üç nokta menüsünden Düzenle’ye basıp ekleyebilirsin."))
                }
            }
        }
    }
}

struct SortMenu: View {
    @Binding var sort: SortOrder
    var body: some View {
        Menu("Sırala", systemImage: "arrow.up.arrow.down") {
            Picker("Sırala", selection: $sort) {
                ForEach(SortOrder.allCases) { Text($0.title).tag($0) }
            }
        }
    }
}

struct GroupLink: View {
    let group: MediaGroup

    var body: some View {
        NavigationLink(value: group) {
            VStack(alignment: group.isArtist ? .center : .leading, spacing: 8) {
                if let first = group.items.first {
                    Artwork(item: first, radius: group.isArtist ? 400 : 10).aspectRatio(1, contentMode: .fit)
                }
                VStack(alignment: group.isArtist ? .center : .leading, spacing: 1) {
                    Text(group.title).font(.subheadline.weight(.medium))
                    Text(group.subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Albüm ya da sanatçı sayfası. Parçalar güncel kalsın diye kitaplıktan yeniden okunur.
struct GroupView: View {
    @Environment(Library.self) private var library
    @Environment(Dialogs.self) private var dialogs
    let group: MediaGroup

    var body: some View {
        let live = current
        TracksPage(title: live.title, subtitle: group.isArtist ? "Sanatçı" : live.subtitle, items: live.items, album: !group.isArtist) {
            if let first = live.items.first {
                if group.isArtist { Artwork(item: first, radius: 400) } else { Sleeve(item: first, ids: live.items.map(\.id)) }
            }
        }
        .toolbar {
            if !group.isArtist {
                Button("Albümü düzenle", systemImage: "pencil") {
                    let artists = Set(live.items.map(\.artist))
                    dialogs.album = AlbumDraft(name: live.title, artist: artists.count == 1 ? artists.first! : "", songs: live.items.map(\.id))
                }
            }
        }
    }

    /// Ad ya da şarkılar değişmiş olabilir: gruptaki parçaların bugünkü albümünü bul.
    private var current: MediaGroup {
        let all = group.isArtist ? library.artists() : library.albums()
        if let same = all.first(where: { $0.id == group.id }) { return same }
        let ids = Set(group.items.map(\.id))
        if let renamed = all.first(where: { $0.items.contains { ids.contains($0.id) } }) { return renamed }
        var empty = group
        empty.items = []
        return empty
    }
}

/// Büyük kapaklı ortak sayfa: albüm, sanatçı, liste, favoriler.
struct TracksPage<Cover: View>: View {
    @Environment(Library.self) private var library
    let title: String
    let subtitle: String
    let items: [MediaItem]
    var album = false
    var remove: ((IndexSet) -> Void)?
    var move: ((IndexSet, Int) -> Void)?
    @ViewBuilder let cover: Cover

    var body: some View {
        let tint = items.first.map { library.tint($0) } ?? Color("Brand")
        List {
            VStack(spacing: 16) {
                cover.frame(width: 220, height: 220).shadow(color: .black.opacity(0.3), radius: 18, y: 10)
                VStack(spacing: 4) {
                    Text(title).font(.title.bold()).multilineTextAlignment(.center)
                    Text(subtitle).foregroundStyle(.secondary)
                    Text("\(items.count) parça, \(lengthText)").font(.subheadline).foregroundStyle(.secondary)
                }
                PlayButtons(items: items, album: album)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            ForEach(items) { TrackRow(item: $0, list: items, album: album).listRowBackground(Color.clear) }
                .onDelete(perform: remove)
                .onMove(perform: move)
            if items.isEmpty {
                Text("Bir parçanın üç nokta menüsünden buraya ekleyebilirsin.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(alignment: .top) {
            LinearGradient(colors: [tint.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 460).ignoresSafeArea()
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var lengthText: String {
        let minutes = Int(items.reduce(0) { $0 + $1.duration } / 60)
        return minutes >= 60 ? "\(minutes / 60) sa \(minutes % 60) dk" : "\(max(minutes, items.isEmpty ? 0 : 1)) dk"
    }
}

struct PodcastsView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @AppStorage("sort") private var sort = SortOrder.newest
    @State private var search = ""

    var body: some View {
        let list = library.list(.podcast, search: search, sort: sort)
        Group {
            if !list.isEmpty || (search.isEmpty && !library.shows.isEmpty) {
                content(list)
            } else if search.isEmpty {
                EmptyLibrary(title: "Henüz podcast yok", text: "Podcast ara ya da Dosyalar’dan video ve ses ekle.", kinds: [.podcast])
            } else {
                ContentUnavailableView.search(text: search)
            }
        }
        .navigationTitle("Podcast")
        .searchable(text: $search, prompt: "Podcast ara")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { SortMenu(sort: $sort) }
            AddButton(kind: .podcast, importing: library.isImporting)
        }
    }

    private func content(_ list: [MediaItem]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let recent = library.continuing.first, search.isEmpty { hero(recent, list) }
                if search.isEmpty, !library.shows.isEmpty { followed }
                if list.isEmpty {
                    Text("Bir podcast’e dokunup dinlemek istediğin bölümü indir.").foregroundStyle(.secondary)
                } else if !library.shows.isEmpty {
                    Text("İndirilenler").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 20, alignment: .top)], spacing: 28) {
                    ForEach(list) { PodcastCard(item: $0, list: list) }
                }
            }
            .padding()
        }
    }

    private var followed: some View {
        Shelf(title: "Takip ettiklerin") {
            ForEach(library.shows) { show in
                NavigationLink { ShowView(show: show) } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        RemoteArt(address: show.art).frame(width: 140, height: 140)
                        Text(show.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    }
                    .frame(width: 140).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Takibi bırak", systemImage: "minus.circle", role: .destructive) { library.shows.removeAll { $0.feed == show.feed } }
                }
            }
        }
        .padding(.horizontal, -16)
    }

    private func hero(_ item: MediaItem, _ list: [MediaItem]) -> some View {
        Button { player.open(item, from: list) } label: {
            HStack(spacing: 16) {
                Artwork(item: item, radius: 10).frame(width: 128, height: 72)
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    ProgressView(value: item.progress).tint(.white)
                    Text("\(timeText(item.duration - item.position)) kaldı").font(.subheadline).opacity(0.85)
                }
                Image(systemName: "play.circle.fill").font(.system(size: 40))
            }
            .foregroundStyle(.white)
            .padding(16)
            .background(library.tint(item).gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title), kaldığın yerden devam et")
    }
}

struct PodcastCard: View {
    @Environment(Player.self) private var player
    let item: MediaItem
    let list: [MediaItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { player.open(item, from: list) } label: {
                Artwork(item: item, radius: 14)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay(alignment: .bottomTrailing) {
                        Text(timeText(item.duration))
                            .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                            .padding(10)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.title), oynat")
            if item.inProgress { ProgressView(value: item.progress).accessibilityLabel("İzlenen") }
            HStack(alignment: .top) {
                Button { player.open(item, from: list) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                            .foregroundStyle(player.currentID == item.id ? Color.accentColor : .primary)
                        Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Menu { ItemActions(item: item) } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 36).contentShape(Rectangle())
                }
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(item.title) seçenekleri")
            }
        }
        .contextMenu { ItemActions(item: item) }
    }

    private var detail: String {
        let state = item.finished ? "Bitti"
            : item.inProgress ? "\(timeText(item.duration - item.position)) kaldı"
            : item.isVideo ? "Video" : "Ses"
        return item.artist.isEmpty ? state : "\(item.artist), \(state)"
    }
}
