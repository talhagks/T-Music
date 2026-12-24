import SwiftUI

struct PlaylistsView: View {
    @Environment(Library.self) private var library
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        List {
            NavigationLink {
                TracksView(title: "Favoriler", items: library.items.filter(\.favorite))
            } label: {
                row("Favoriler", "heart.fill", library.items.filter(\.favorite).count)
            }
            ForEach(library.playlists) { list in
                NavigationLink { PlaylistView(id: list.id) } label: {
                    row(list.name, "music.note.list", list.items.count)
                }
            }
            .onDelete { library.playlists.remove(atOffsets: $0) }
            .onMove { library.playlists.move(fromOffsets: $0, toOffset: $1) }
        }
        .navigationTitle("Listeler")
        .toolbar {
            Button("Yeni liste", systemImage: "plus") {
                name = ""
                naming = true
            }
        }
        .alert("Yeni liste", isPresented: $naming) {
            TextField("Liste adı", text: $name)
            Button("Oluştur") {
                let clean = name.trimmingCharacters(in: .whitespaces)
                if !clean.isEmpty { library.playlists.append(Playlist(name: clean)) }
            }
            Button("Vazgeç", role: .cancel) {}
        }
    }

    private func row(_ title: String, _ icon: String, _ count: Int) -> some View {
        Label { Text(title).badge(count) } icon: { Image(systemName: icon).foregroundStyle(.tint) }
            .padding(.vertical, 6)
    }
}

struct PlaylistView: View {
    @Environment(Library.self) private var library
    let id: UUID
    @State private var renaming = false
    @State private var name = ""

    var body: some View {
        if let i = library.playlists.firstIndex(where: { $0.id == id }) {
            let list = library.playlists[i]
            TracksView(
                title: list.name,
                items: list.items.compactMap { library.item($0) },
                remove: { library.playlists[i].items.remove(atOffsets: $0) },
                move: { library.playlists[i].items.move(fromOffsets: $0, toOffset: $1) }
            )
            .toolbar {
                Button("Yeniden adlandır", systemImage: "pencil") {
                    name = list.name
                    renaming = true
                }
                EditButton()
            }
            .alert("Yeniden adlandır", isPresented: $renaming) {
                TextField("Liste adı", text: $name)
                Button("Kaydet") {
                    let clean = name.trimmingCharacters(in: .whitespaces)
                    if !clean.isEmpty { library.playlists[i].name = clean }
                }
                Button("Vazgeç", role: .cancel) {}
            }
        }
    }
}

struct TracksView: View {
    let title: String
    let items: [MediaItem]
    var remove: ((IndexSet) -> Void)?
    var move: ((IndexSet, Int) -> Void)?
    @State private var editing: MediaItem?
    @State private var deleting: MediaItem?

    var body: some View {
        List {
            ForEach(items) { TrackRow(item: $0, list: items, editing: $editing, deleting: $deleting) }
                .onDelete(perform: remove)
                .onMove(perform: move)
        }
        .listStyle(.plain)
        .overlay {
            if items.isEmpty {
                ContentUnavailableView("Burası boş", systemImage: "music.note.list",
                                       description: Text("Bir parçanın üç nokta menüsünden buraya ekleyebilirsin."))
            }
        }
        .navigationTitle(title)
        .modifier(ItemDialogs(editing: $editing, deleting: $deleting))
    }
}
