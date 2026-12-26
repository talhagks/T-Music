import SwiftUI

struct HomeView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        Group {
            if library.items.isEmpty {
                EmptyLibrary(title: "Müziğin burada başlasın",
                             text: "MP3’lerini ve video podcast’lerini Dosyalar’dan ekle.",
                             kinds: [.music, .podcast])
            } else {
                content
            }
        }
        .navigationTitle(greeting)
        .toolbar { AddButton(kind: .music, importing: library.isImporting) }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: "Günaydın"
        case 12..<18: "İyi günler"
        case 18..<23: "İyi akşamlar"
        default: "İyi geceler"
        }
    }

    private var content: some View {
        let recent = library.recentlyPlayed
        let added = library.items.filter { $0.listOnly != true }.sorted { $0.added > $1.added }
        let tiles = Array((recent + added.filter { $0.lastPlayed == nil }).prefix(width == .regular ? 8 : 6))
        let albums = library.albums()
        let artists = library.artists()
        return ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: width == .regular ? 4 : 2), spacing: 10) {
                    ForEach(tiles) { tile($0, recent: tiles) }
                }
                .padding(.horizontal)

                if !library.continuing.isEmpty {
                    Shelf(title: "Kaldığın yerden devam et") {
                        ForEach(library.continuing.prefix(10)) { ShelfCard(item: $0, list: [$0]) }
                    }
                }
                Shelf(title: "Yeni eklenenler") {
                    ForEach(added.prefix(15)) { ShelfCard(item: $0, list: added) }
                }
                if !albums.isEmpty {
                    Shelf(title: "Albümler") {
                        ForEach(albums.prefix(15)) { album in GroupLink(group: album).frame(width: 156) }
                    }
                }
                if !artists.isEmpty {
                    Shelf(title: "Sanatçılar") {
                        ForEach(artists.prefix(15)) { artist in GroupLink(group: artist).frame(width: 132) }
                    }
                }
                if !library.favorites.isEmpty {
                    Shelf(title: "Favorilerin") {
                        ForEach(library.favorites.prefix(15)) { ShelfCard(item: $0, list: library.favorites) }
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [Color("Brand").opacity(0.32), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 380).ignoresSafeArea()
        }
        .navigationDestination(for: MediaGroup.self) { GroupView(group: $0) }
    }

    private func tile(_ item: MediaItem, recent: [MediaItem]) -> some View {
        Button { player.open(item, from: item.kind == .podcast ? [item] : recent.filter { $0.kind == .music }) } label: {
            HStack(spacing: 10) {
                Artwork(item: item, radius: 0).frame(width: 56, height: 56)
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    .foregroundStyle(player.currentID == item.id ? Color.accentColor : .primary)
                Spacer(minLength: 0)
            }
            .padding(.trailing, 8)
            .background(Color(.secondarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { ItemActions(item: item) }
    }
}
